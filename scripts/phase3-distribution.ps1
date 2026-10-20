# Read-only, sequential catalog requests via Nginx. No fixture creation.
param(
    [ValidateRange(1,20)][int]$ExpectedReplicas = 3,
    [ValidateRange(1,200)][int]$Requests = 30,
    [ValidateRange(1,180)][int]$WaitSeconds = 90
)

$ErrorActionPreference = 'Stop'
$deadline = (Get-Date).AddSeconds($WaitSeconds)
$ids = @()
do {
    $ids = @(docker compose ps -q product-service | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect running product replicas' }
    $healthy = 0
    foreach ($id in $ids) {
        $state = docker inspect --format '{{.State.Health.Status}}' $id
        if ($LASTEXITCODE -ne 0) { throw "Unable to inspect $id" }
        if ($state -eq 'healthy') { $healthy++ }
    }
    if ($ids.Count -eq $ExpectedReplicas -and $healthy -eq $ExpectedReplicas) { break }
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $deadline)
if ($ids.Count -ne $ExpectedReplicas -or $healthy -ne $ExpectedReplicas) { throw "Expected $ExpectedReplicas healthy running replicas; found $($ids.Count) running, $healthy healthy" }

$replicas = @{}
foreach ($id in $ids) {
    $name = docker inspect --format '{{.Name}}' $id
    $ip = docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' $id
    if ($LASTEXITCODE -ne 0 -or !$ip) { throw "Unable to find replica IP for $id" }
    $replicas["${ip}:3002"] = $name.TrimStart('/')
}

# The proxy must be the only published application API endpoint.
foreach ($service in @('auth-service','product-service','order-service')) {
    $serviceIds = @(docker compose ps -q $service | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0 -or !$serviceIds.Count) { throw "No running $service containers" }
    foreach ($id in $serviceIds) {
        $bindings = docker inspect --format '{{json .HostConfig.PortBindings}}' $id
        if ($LASTEXITCODE -ne 0) { throw "Cannot inspect port bindings for $service" }
        if ($bindings -and $bindings -notin @('null','{}')) { throw "$service still publishes a host port: $bindings" }
    }
}
Write-Host 'PASS: No direct application API host ports published'

# Allow DNS discovery to observe the current running replica set.
Start-Sleep -Seconds 7
$counts = @{}
$retries = 0
$recoveries = 0
$failures = @()
for ($i = 1; $i -le $Requests; $i++) {
    try {
        $r = Invoke-WebRequest -Uri 'http://127.0.0.1:8080/api/catalog/products?page=1&limit=3' -UseBasicParsing -TimeoutSec 15 -Headers @{'Cache-Control'='no-cache'}
        $data = ConvertFrom-Json -InputObject $r.Content
        if ([int]$r.StatusCode -ne 200 -or $data.products.Count -ne 3 -or $data.pagination.total -lt 80) { throw 'Unexpected catalog response' }
        # Nginx separates upstream groups after an internal redirect with ' : '.
        $addresses = @(([string]$r.Headers['X-Upstream-Addr']) -split ',\s*|\s+:\s+' | Where-Object { $_ })
        if (!$addresses.Count) { throw 'Missing X-Upstream-Addr diagnostic header' }
        $address = $addresses[-1].Trim()
        if (!$replicas.ContainsKey($address)) { throw "Request reached an unexpected upstream: $address" }
        if ($addresses.Count -gt 1) { $retries++ }
        if ($r.Headers['X-Catalog-Recovery'] -eq '1') { $recoveries++ }
        if (!$counts.ContainsKey($address)) { $counts[$address] = 0 }
        $counts[$address]++
    } catch { $failures += "Request ${i}: $($_.Exception.Message)" }
}

Write-Host "`n=== Product replica distribution ==="
$replicas.Keys | Sort-Object | ForEach-Object {
    [pscustomobject]@{ Replica=$replicas[$_]; Upstream=$_; SuccessfulRequests=[int]$counts[$_] }
} | Format-Table -AutoSize | Out-Host
Write-Host "Successful: $($Requests - $failures.Count)/$Requests; upstream retries: $retries; recovery-path responses: $recoveries; distinct replicas: $($counts.Count)/$ExpectedReplicas"
if ($failures.Count) { $failures | ForEach-Object { Write-Host $_ }; exit 1 }
if ($counts.Count -ne $ExpectedReplicas) { Write-Host 'FAIL: not every replica received a request'; exit 1 }
Write-Host 'PASS: all requests succeeded and every expected replica received traffic'
exit 0
