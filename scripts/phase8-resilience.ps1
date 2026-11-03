# Controlled product-Pod experiment only; no database Pods/PVCs are deleted.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$base = 'http://127.0.0.1:8080'
$prom = 'http://127.0.0.1:9090'
$forwarders = @()
$logs = @()
$exitCode = 0
$scaled = $false
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
function Check([bool]$Condition,[string]$Message) {
    if (!$Condition) { throw $Message }
    Write-Host "PASS: $Message"
}
function Test-LocalPort([int]$Port) {
    $client = New-Object Net.Sockets.TcpClient
    try { $client.Connect('127.0.0.1', $Port); return $true }
    catch { return $false }
    finally { $client.Dispose() }
}
function Get-ReadyPods {
    $pods = (Kube get pods -l app=product-service -o json | ConvertFrom-Json).items
    $pods | Where-Object {
        !$_.metadata.deletionTimestamp -and ($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' })
    }
}
function Test-Ready([int]$Count) {
    $d = Kube get deployment product-service -o json | ConvertFrom-Json
    if ($d.spec.replicas -ne $Count -or $d.status.readyReplicas -ne $Count -or
        $d.status.updatedReplicas -ne $Count -or $d.status.observedGeneration -lt $d.metadata.generation) { return $false }
    $pods = @(Get-ReadyPods)
    $slices = (Kube get endpointslices -l 'kubernetes.io/service-name=product-service' -o json | ConvertFrom-Json).items
    $endpoints = @($slices | ForEach-Object { $_.endpoints } | Where-Object { $_.conditions.ready -eq $true })
    $pods.Count -eq $Count -and $endpoints.Count -eq $Count
}
function Test-ProductTargets([int]$Count) {
    $deadline = (Get-Date).AddSeconds(90)
    do {
        try {
            $targets = @((Invoke-RestMethod "$prom/api/v1/targets" -TimeoutSec 5).data.activeTargets |
                Where-Object { $_.labels.job -eq 'product' })
            $ips = @(Get-ReadyPods | ForEach-Object { $_.status.podIP })
            $healthy = $targets.Count -eq $Count -and @($targets | Where-Object health -ne 'up').Count -eq 0
            $matching = @($targets | Where-Object { ([uri]$_.scrapeUrl).Host -in $ips }).Count -eq $Count
            if ($healthy -and $matching -and $ips.Count -eq $Count) {
                Write-Host "PASS: Prometheus discovered $Count current healthy product Pods"
                return
            }
        } catch { }
        Start-Sleep -Seconds 3
    } until ((Get-Date) -ge $deadline)
    throw "Prometheus did not discover $Count healthy current product targets"
}
function Wait-Transition([string]$Name,[scriptblock]$Ready) {
    $deadline = (Get-Date).AddSeconds(180)
    $checks = 0
    $success = 0
    $failures = @()
    $done = $false
    Write-Host "=== $Name (catalog probes during transition) ==="
    do {
        $checks++
        try {
            $response = Invoke-WebRequest "$base/api/catalog/products?page=1&limit=3" -UseBasicParsing -TimeoutSec 5
            $body = ConvertFrom-Json $response.Content
            if ([int]$response.StatusCode -ne 200 -or $body.products.Count -ne 3 -or $body.pagination.total -lt 80) {
                throw 'Invalid catalog response'
            }
            $success++
        } catch { $failures += $_.Exception.Message }
        $done = & $Ready
        if ($done -and $checks -ge 10) { break }
        Start-Sleep -Milliseconds 500
    } until ((Get-Date) -ge $deadline)
    Write-Host "Catalog probes: $success/$checks successful"
    if ($failures.Count) { $failures | ForEach-Object { Write-Host "Observed transient failure: $_" } }
    Check $done "$Name completed"
    Check ($failures.Count -eq 0) "${Name}: no failed catalog probes in this trial"
}
try {
    $hpa = Kube get hpa -o json | ConvertFrom-Json
    Check (@($hpa.items).Count -eq 0) 'No HPA interfering with manual replica experiment'
    Check (Test-Ready 3) 'Three healthy initial product Pods and endpoints'
    $maps = @(@{service='api-gateway';local=8080;remote=80},@{service='prometheus';local=9090;remote=9090})
    foreach ($map in $maps) {
        if (Test-LocalPort $map.local) { throw "Port $($map.local) occupied; close prior port forwards" }
    }
    $kubectlPath = (Get-Command kubectl -ErrorAction Stop).Source
    foreach ($map in $maps) {
        $stem = Join-Path $env:TEMP "ecommerce-resilience-$($map.service)-$([guid]::NewGuid().ToString('N'))"
        $logs += "$stem.err"
        $forwarders += Start-Process -FilePath $kubectlPath -ArgumentList @('--context','docker-desktop','-n',$ns,'port-forward',"svc/$($map.service)","$($map.local):$($map.remote)",'--address','127.0.0.1') -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stem.out" -RedirectStandardError "$stem.err"
    }
    $deadline = (Get-Date).AddSeconds(20)
    do {
        foreach ($process in $forwarders) { $process.Refresh(); if ($process.HasExited) { throw 'Port forward exited' } }
        $allReady = @($maps | Where-Object { !(Test-LocalPort $_.local) }).Count -eq 0
        if (!$allReady) { Start-Sleep -Seconds 1 }
    } until ($allReady -or (Get-Date) -ge $deadline)
    Check $allReady 'Temporary gateway and Prometheus port forwards ready'
    Test-ProductTargets 3

    $scaled = $true
    Kube scale deployment/product-service --replicas=5
    Wait-Transition 'Horizontal scale 3 -> 5' { Test-Ready 5 }
    Test-ProductTargets 5

    $original = @(Get-ReadyPods)
    $victim = $original[0]
    Write-Host "Deleting only stateless product Pod: $($victim.metadata.name)"
    Kube delete pod $victim.metadata.name --wait=false
    Wait-Transition 'Self-healing replacement' {
        if (!(Test-Ready 5)) { return $false }
        $current = @(Get-ReadyPods)
        $new = @($current | Where-Object { $_.metadata.uid -notin $original.metadata.uid })
        $new.Count -ge 1 -and $victim.metadata.uid -notin $current.metadata.uid
    }
    Test-ProductTargets 5
    Write-Host 'Replacement Pod:'
    Get-ReadyPods | Where-Object { $_.metadata.uid -notin $original.metadata.uid } |
        ForEach-Object { Write-Host "$($_.metadata.name) $($_.status.podIP)" }

    $beforeRollout = @(Get-ReadyPods)
    Kube rollout restart deployment/product-service
    Wait-Transition 'Kubernetes rolling restart (same image)' {
        if (!(Test-Ready 5)) { return $false }
        $current = @(Get-ReadyPods)
        @($current | Where-Object { $_.metadata.uid -in $beforeRollout.metadata.uid }).Count -eq 0
    }
    Test-ProductTargets 5
    Kube rollout status deployment/product-service --timeout=90s
    Kube scale deployment/product-service --replicas=3
    Wait-Transition 'Horizontal scale 5 -> 3' { Test-Ready 3 }
    Test-ProductTargets 3
    $scaled = $false
    Kube get pods -l app=product-service -o wide
    Write-Host 'PASS: Kubernetes scaling, Pod replacement and rolling restart verified'
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    foreach ($log in $logs) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 10 | Out-Host } }
    $exitCode = 1
} finally {
    if ($scaled) {
        try {
            Write-Host 'Restoring original three product replicas after experiment'
            Kube scale deployment/product-service --replicas=3
            Kube rollout status deployment/product-service --timeout=180s
        } catch { Write-Host "FAIL: restore replicas: $($_.Exception.Message)"; $exitCode = 1 }
    }
    foreach ($process in $forwarders) {
        $process.Refresh()
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}
exit $exitCode
