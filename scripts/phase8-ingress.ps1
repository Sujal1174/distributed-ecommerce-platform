# Local Ingress: only the port-forward exposes it on this computer.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$base = 'http://127.0.0.1:8080'
$forward = $null
$exitCode = 0
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
function Test-Port {
    $client = New-Object Net.Sockets.TcpClient
    try { $client.Connect('127.0.0.1',8080); return $true }
    catch { return $false }
    finally { $client.Dispose() }
}
function Get-Response($Path,$Expected) {
    try { $response = Invoke-WebRequest "$base$Path" -UseBasicParsing -TimeoutSec 10; $status = [int]$response.StatusCode }
    catch { if (!$_.Exception.Response) { throw }; $status = [int]$_.Exception.Response.StatusCode; $response = $null }
    if ($status -ne $Expected) { throw "Ingress $Path expected HTTP $Expected; got $status" }
    Write-Host "PASS: $Path -> HTTP $status"
    if ($response -and $response.Headers['Content-Type'] -like '*json*') { return ConvertFrom-Json $response.Content }
}
try {
    if (Test-Port) { throw 'Port 8080 occupied; close existing port forward before testing Ingress' }
    Write-Host '=== Deploy namespace-scoped Ingress controller and routes ==='
    Kube apply -f k8s/ingress.yaml
    Kube rollout status deployment/ingress-controller --timeout=300s
    Kube get ingress ecommerce -o wide
    Kube get svc ingress-controller
    $stem = Join-Path $env:TEMP "ecommerce-ingress-$([guid]::NewGuid().ToString('N'))"
    $forward = Start-Process -FilePath (Get-Command kubectl).Source -ArgumentList @('--context','docker-desktop','-n',$ns,'port-forward','svc/ingress-controller','8080:80','--address','127.0.0.1') -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stem.out" -RedirectStandardError "$stem.err"
    $deadline = (Get-Date).AddSeconds(30)
    $ready = $false
    do {
        $forward.Refresh()
        if ($forward.HasExited) { throw 'Ingress port forward exited' }
        try {
            $health = Invoke-RestMethod "$base/health" -TimeoutSec 3
            $ready = $health.status -eq 'ok'
        } catch { $ready = $false }
        if (!$ready) { Start-Sleep -Seconds 2 }
    } until ($ready -or (Get-Date) -ge $deadline)
    if (!$ready) { throw 'Ingress did not route /health to Nginx' }
    Write-Host 'PASS: Ingress forwards /health to Nginx gateway'
    $null = Get-Response '/' 200
    $catalog = Get-Response '/api/catalog/products?page=1&limit=3' 200
    if ($catalog.pagination.total -lt 80 -or $catalog.products.Count -ne 3) { throw 'Ingress returned incorrect catalog' }
    $categories = Get-Response '/api/catalog/categories' 200
    if (@($categories).Count -ne 8) { throw 'Ingress returned incorrect categories' }
    $null = Get-Response '/api/auth/me' 401
    $null = Get-Response '/api/order/orders' 401
    $config = Get-Response '/api/order/checkout/config' 200
    if ($config.mode -ne 'demo') { throw 'Not in demo mode' }
    $null = Get-Response '/api/catalog/metrics' 404
    $null = Get-Response '/api/auth/metrics' 404
    $null = Get-Response '/api/order/metrics' 404
    $null = Get-Response '/api/catalog/reservations/not-a-public-route' 404
    $null = Get-Response '/api/unknown/test' 404
    Write-Host 'PASS: Single local Ingress endpoint serves frontend and gateway APIs; backend-only ports remain private'
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    if ($stem -and (Test-Path -LiteralPath "$stem.err")) { Get-Content -LiteralPath "$stem.err" -Tail 10 | Out-Host }
    kubectl --context docker-desktop -n $ns logs deployment/ingress-controller --tail=30
    $exitCode = 1
} finally {
    if ($forward) {
        $forward.Refresh()
        if (!$forward.HasExited) { $forward.Kill(); $forward.WaitForExit() }
        $forward.Dispose()
    }
}
exit $exitCode
