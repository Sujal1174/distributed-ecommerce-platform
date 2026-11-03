# Deploy locally and reuse the verified Phase 6 observability suite.
param([switch]$VerifyNotifications, [ValidateRange(1,20)][int]$ExpectedProductReplicas = 3)
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$forwarders = @()
$logs = @()
$exitCode = 0
$previousPassword = $env:GRAFANA_ADMIN_PASSWORD
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
function Test-LocalPort([int]$Port) {
    $client = New-Object Net.Sockets.TcpClient
    try { $client.Connect('127.0.0.1', $Port); return $true }
    catch { return $false }
    finally { $client.Dispose() }
}
try {
    $maps = @(@{service='prometheus';local=9090;remote=9090},@{service='grafana';local=3001;remote=3000},@{service='api-gateway';local=8080;remote=80})
    foreach ($map in $maps) {
        if (Test-LocalPort $map.local) { throw "Port $($map.local) already occupied; close existing port forwards and keep Compose stopped" }
    }
    $existing = Kube get secret grafana-credentials --ignore-not-found -o name
    if (!$existing) {
        $password = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
        Kube create secret generic grafana-credentials "--from-literal=password=$password"
    }
    Write-Host '=== Deploy Kubernetes monitoring ==='
    # Permit reading the existing repository dashboard/provisioning files rather
    # than keeping a second divergent copy inside k8s/.
    $manifest = kubectl kustomize k8s/monitoring --load-restrictor LoadRestrictionsNone
    if ($LASTEXITCODE -ne 0) { throw 'Kustomize monitoring render failed' }
    $manifest | kubectl --context docker-desktop -n $ns apply -f -
    if ($LASTEXITCODE -ne 0) { throw 'Monitoring manifest apply failed' }
    foreach ($name in @('prometheus','grafana','nginx-exporter')) {
        Kube rollout status "deployment/$name" --timeout=300s
    }
    & kubectl --context docker-desktop -n $ns exec deployment/prometheus -- promtool check config /etc/prometheus/prometheus.yml
    if ($LASTEXITCODE -ne 0) { throw 'Prometheus config validation failed' }
    Kube get 'pods,pvc,svc' -o wide

    Write-Host '=== Open temporary local monitoring port forwards ==='
    $kubectlPath = (Get-Command kubectl -ErrorAction Stop).Source
    foreach ($map in $maps) {
        $stem = Join-Path $env:TEMP "ecommerce-monitor-$($map.service)-$([guid]::NewGuid().ToString('N'))"
        $logs += "$stem.err"
        $forwarders += Start-Process -FilePath $kubectlPath -ArgumentList @('--context','docker-desktop','-n',$ns,'port-forward',"svc/$($map.service)","$($map.local):$($map.remote)",'--address','127.0.0.1') -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stem.out" -RedirectStandardError "$stem.err"
    }
    $deadline = (Get-Date).AddSeconds(20)
    do {
        foreach ($process in $forwarders) { $process.Refresh(); if ($process.HasExited) { throw 'Port forward exited before verification' } }
        $allReady = @($maps | Where-Object { !(Test-LocalPort $_.local) }).Count -eq 0
        if (!$allReady) { Start-Sleep -Seconds 1 }
    } until ($allReady -or (Get-Date) -ge $deadline)
    if (!$allReady) { throw 'Monitoring port forwards did not become ready' }
    $secret = Kube get secret grafana-credentials -o json | ConvertFrom-Json
    $env:GRAFANA_ADMIN_PASSWORD = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($secret.data.password))
    $verifyArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File','./scripts/phase6-observability.ps1','-ExpectedProductReplicas',$ExpectedProductReplicas)
    if ($VerifyNotifications) { $verifyArgs += '-VerifyNotifications' }
    & powershell @verifyArgs
    if ($LASTEXITCODE -ne 0) { throw 'Observability verification failed' }
    Write-Host 'PASS: Kubernetes monitoring deployment and observability verified'
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    foreach ($log in $logs) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 10 | Out-Host } }
    $exitCode = 1
} finally {
    $env:GRAFANA_ADMIN_PASSWORD = $previousPassword
    foreach ($process in $forwarders) {
        $process.Refresh()
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}
exit $exitCode
