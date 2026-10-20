# Controlled local fault injection: stops one healthy product replica, then restores it.
# No database or image changes. Run only against the local Compose installation.
param([ValidateRange(1,100)][int]$ImmediateRequests = 20)

$ErrorActionPreference = 'Stop'
$distribution = Join-Path $PSScriptRoot 'phase3-distribution.ps1'
$ids = @(docker compose ps -q product-service | Where-Object { $_ })
if ($LASTEXITCODE -ne 0 -or $ids.Count -ne 3) { throw 'Expected exactly three running product replicas before fault injection' }

$replicas = @{}
foreach ($id in $ids) {
    $health = docker inspect --format '{{.State.Health.Status}}' $id
    if ($LASTEXITCODE -ne 0 -or $health -ne 'healthy') { throw "Replica $id is not healthy; no replica was stopped" }
    $name = docker inspect --format '{{.Name}}' $id
    if ($LASTEXITCODE -ne 0) { throw "Cannot inspect replica $id" }
    $ip = docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $id
    if ($LASTEXITCODE -ne 0 -or !$ip) { throw "Cannot determine replica $id address" }
    $replicas[$id] = @{ Name=$name.TrimStart('/'); Address="${ip}:3002" }
}
$target = @($ids | Sort-Object { $replicas[$_].Name })[-1]
$targetName = $replicas[$target].Name
$survivors = @($ids | Where-Object { $_ -ne $target } | ForEach-Object { $replicas[$_].Address })
$failures = New-Object 'System.Collections.Generic.List[string]'
$counts = @{}
$retries = 0
$recoveries = 0
$success = 0
$restored = $false

Write-Host "=== Controlled replica stop: $targetName ==="
try {
    docker stop --timeout 10 $target | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'docker stop failed' }
    $running = docker inspect --format '{{.State.Running}}' $target
    if ($LASTEXITCODE -ne 0 -or $running -ne 'false') { throw 'Target replica is not confirmed stopped' }

    # Start requests immediately after the stop: deliberately do not wait for DNS refresh.
    for ($i=1; $i -le $ImmediateRequests; $i++) {
        try {
            $r = Invoke-WebRequest -Uri 'http://127.0.0.1:8080/api/catalog/products?page=1&limit=3' -UseBasicParsing -TimeoutSec 15 -Headers @{'Cache-Control'='no-cache'}
            $data = ConvertFrom-Json -InputObject $r.Content
            if ([int]$r.StatusCode -ne 200 -or $data.products.Count -ne 3 -or $data.pagination.total -lt 80) { throw 'Unexpected catalog response' }
            $addresses = @(([string]$r.Headers['X-Upstream-Addr']) -split ',\s*|\s+:\s+' | Where-Object { $_ })
            if (!$addresses.Count) { throw 'Missing X-Upstream-Addr diagnostic header' }
            $address = $addresses[-1].Trim()
            if ($address -notin $survivors) { throw "Unexpected responding upstream: $address" }
            if ($addresses.Count -gt 1) { $retries++ }
            if ($r.Headers['X-Catalog-Recovery'] -eq '1') { $recoveries++ }
            if (!$counts.ContainsKey($address)) { $counts[$address] = 0 }
            $counts[$address]++
            $success++
        } catch {
            $detail = $_.Exception.Message
            if ($null -ne $_.Exception.Response) {
                $upstream = $_.Exception.Response.Headers['X-Upstream-Addr']
                if ($upstream) { $detail += "; upstream attempts: $upstream" }
            }
            $failures.Add("Immediate request ${i}: $detail")
        }
        Start-Sleep -Milliseconds 250
    }
    Write-Host "Immediate post-stop success: $success/$ImmediateRequests; upstream retries: $retries; recovery-path responses: $recoveries"
    $counts.GetEnumerator() | Sort-Object Name | Format-Table Name, Value -AutoSize | Out-Host

    Write-Host "`n=== Steady-state with one replica stopped ==="
    powershell -NoProfile -ExecutionPolicy Bypass -File $distribution -ExpectedReplicas 2 -Requests 20
    if ($LASTEXITCODE -ne 0) { $failures.Add('Two-replica distribution test failed') }
} catch {
    $failures.Add($_.Exception.Message)
} finally {
    Write-Host "`n=== Restore $targetName ==="
    try {
        docker start $target | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'docker start failed' }
        $restored = $true
    } catch { $failures.Add("Restore failed: $($_.Exception.Message). Manually run: docker start $targetName") }
}

if ($restored) {
    Write-Host "`n=== Verify restored three-replica distribution ==="
    powershell -NoProfile -ExecutionPolicy Bypass -File $distribution -ExpectedReplicas 3 -Requests 30
    if ($LASTEXITCODE -ne 0) { $failures.Add('Restored three-replica distribution test failed') }
}

if ($failures.Count) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" }
    exit 1
}
Write-Host 'PASS: catalog remained available in observed requests after replica stop; restored replica rejoined the pool'
exit 0
