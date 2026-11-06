# Kubernetes-specific verification. Optional demo writes only to Kubernetes storage.
param([switch]$CreateTestOrder, [switch]$ExpectStripe, [ValidateRange(1,20)][int]$ExpectedReplicas = 3)
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$gateway = 'http://127.0.0.1:8080'
$catalog = "$gateway/api/catalog"
$auth = "$gateway/api/auth"
$orders = "$gateway/api/order"
$forwarders = @()
$logs = @()
$exitCode = 0
function Check([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
    Write-Host "PASS: $Message"
}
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
function Api($Method, $Url, $Expected, $Body = $null, $Token = '') {
    $params = @{Method=$Method;Uri=$Url;UseBasicParsing=$true;TimeoutSec=15;ErrorAction='Stop'}
    if ($null -ne $Body) { $params.ContentType = 'application/json'; $params.Body = ConvertTo-Json -InputObject $Body -Depth 8 -Compress }
    if ($Token) { $params.Headers = @{Authorization="Bearer $Token"} }
    try { $response = Invoke-WebRequest @params; $status = [int]$response.StatusCode }
    catch { if (!$_.Exception.Response) { throw }; $status = [int]$_.Exception.Response.StatusCode; $response = $null }
    if ($status -ne $Expected) { throw "$Method $Url expected HTTP $Expected; got $status" }
    if ($response -and $response.Headers['Content-Type'] -like '*json*') { return ConvertFrom-Json $response.Content }
    return $null
}
function Get-ProductCounters($Ips) {
    $code = @'
const ips = process.argv.slice(2);
Promise.all(ips.map(async ip => {
  const r = await fetch('http://' + ip + ':9464/metrics', { signal: AbortSignal.timeout(5000) });
  if (!r.ok) throw Error('Metrics HTTP ' + r.status);
  const total = (await r.text()).split('\n').filter(l =>
    l.startsWith('http_requests_total{') && l.includes('method="GET"') &&
    l.includes('route="/products"') && l.includes('status_code="200"')
  ).reduce((sum,l)=>sum+Number(l.trim().split(/\s+/).pop()),0);
  return { ip, total };
})).then(rows=>console.log(JSON.stringify(rows))).catch(e=>{console.error(e.message);process.exitCode=1});
'@
    $json = $code | kubectl --context docker-desktop -n $ns exec -i deployment/product-service -- node - @Ips
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read product Pod counters' }
    @(ConvertFrom-Json ($json -join ''))
}
try {
    if ($ExpectStripe -and $CreateTestOrder) { throw 'Demo order creation is not supported with -ExpectStripe' }
    $pods = (Kube get pods -l app=product-service -o json | ConvertFrom-Json).items
    $ready = @($pods | Where-Object { $_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' } })
    Check ($ready.Count -eq $ExpectedReplicas) "$ExpectedReplicas ready product Pods"
    $slices = (Kube get endpointslices -l 'kubernetes.io/service-name=product-service' -o json | ConvertFrom-Json).items
    $endpoints = @($slices | ForEach-Object { $_.endpoints } | Where-Object { $_.conditions.ready -eq $true })
    Check ($endpoints.Count -eq $ExpectedReplicas) 'Product Service has one ready endpoint per replica'
    $services = (Kube get svc -o json | ConvertFrom-Json).items
    Check (@($services | Where-Object { $_.spec.type -ne 'ClusterIP' }).Count -eq 0) 'All core application and infrastructure Services are ClusterIP'

    Write-Host '=== Open temporary loopback-only port forwards ==='
    $maps = @(@{service='api-gateway';local=8080;remote=80},@{service='frontend';local=3000;remote=3000},@{service='mailhog';local=8025;remote=8025})
    foreach ($map in $maps) {
        if (Test-LocalPort $map.local) { throw "Port $($map.local) is occupied; stop Compose or other port forwards first" }
    }
    $kubectlPath = (Get-Command kubectl -ErrorAction Stop).Source
    foreach ($map in $maps) {
        $stem = Join-Path $env:TEMP "ecommerce-k8s-$($map.service)-$([guid]::NewGuid().ToString('N'))"
        $logs += "$stem.err"
        $forwarders += Start-Process -FilePath $kubectlPath -ArgumentList @('--context','docker-desktop','-n',$ns,'port-forward',"svc/$($map.service)","$($map.local):$($map.remote)",'--address','127.0.0.1') -PassThru -WindowStyle Hidden -RedirectStandardOutput "$stem.out" -RedirectStandardError "$stem.err"
    }
    $deadline = (Get-Date).AddSeconds(20)
    do {
        foreach ($process in $forwarders) { $process.Refresh(); if ($process.HasExited) { throw 'Port forward exited before verification' } }
        $allReady = @($maps | Where-Object { !(Test-LocalPort $_.local) }).Count -eq 0
        if (!$allReady) { Start-Sleep -Seconds 1 }
    } until ($allReady -or (Get-Date) -ge $deadline)
    Check $allReady 'All three local port forwards ready'

    $null = Api GET 'http://127.0.0.1:3000/' 200
    Check $true 'Next.js frontend responds HTTP 200'
    $health = Api GET "$gateway/health" 200
    Check ($health.status -eq 'ok') 'Nginx gateway healthy'
    $list = Api GET "$catalog/products?page=1&limit=12" 200
    Check ($list.pagination.total -ge 80 -and $list.products.Count -eq 12) "Seeded catalog: $($list.pagination.total) products"
    # Windows PowerShell 5.1 emits a JSON array as a single pipeline object.
    # Assign first, then count its elements (rather than wrapping the pipeline).
    $categories = Api GET "$catalog/categories" 200
    Check (@($categories).Count -eq 8) "Eight seed categories (received $(@($categories).Count))"
    $null = Api GET "$auth/me" 401
    $null = Api GET "$orders/orders" 401
    $null = Api GET "$catalog/products/unknown-kubernetes-test" 404
    $null = Api GET "$catalog/metrics" 404
    $null = Api GET "$gateway/stub_status" 404
    $null = Api POST "$catalog/reservations/$([guid]::NewGuid())" 404 @{items=@()}
    Check $true 'Auth, missing product and private route protections'
    $mode = Api GET "$orders/checkout/config" 200
    if ($ExpectStripe) {
        Check ($mode.mode -eq 'stripe') 'Stripe test checkout mode enabled'
        $null = Api POST "$orders/webhook/stripe" 400 @{type='checkout.session.completed'}
        Check $true 'Unsigned Stripe webhook rejected'
        $null = Api POST "$orders/orders/unknown/payment" 401 @{}
        $null = Api POST "$orders/orders/unknown/payment/cancel" 401 @{}
        Check $true 'Payment resume and cancellation require authentication'
    } else {
        Check ($mode.mode -eq 'demo') 'Unpaid demo checkout mode'
    }
    $null = Invoke-RestMethod 'http://127.0.0.1:8025/api/v2/messages?limit=1' -TimeoutSec 10
    Check $true 'MailHog accessible'

    $ips = @($ready | ForEach-Object { $_.status.podIP })
    $before = Get-ProductCounters $ips
    for ($i=1; $i -le 30; $i++) { $null = Api GET "$catalog/products?page=1&limit=3" 200 }
    $after = Get-ProductCounters $ips
    $rows = foreach ($pod in $ready) {
        $ip = $pod.status.podIP
        $delta = ($after | Where-Object ip -eq $ip).total - ($before | Where-Object ip -eq $ip).total
        [pscustomobject]@{Pod=$pod.metadata.name;IP=$ip;Requests=$delta}
    }
    $rows | Format-Table -AutoSize | Out-Host
    Check (@($rows | Where-Object Requests -le 0).Count -eq 0 -and ($rows | Measure-Object Requests -Sum).Sum -eq 30) '30/30 catalog requests reached all expected Pods via the Kubernetes Service'

    if ($CreateTestOrder) {
        # Use the native command directly: PowerShell function invocation can
        # consume the -- separator intended for kubectl exec.
        & kubectl --context docker-desktop -n $ns exec deployment/notification-service -- node -e "process.exit(process.env.EMAIL_TRANSPORT === 'smtp' && process.env.SMTP_HOST === 'mailhog' && process.env.SMTP_PORT === '1025' ? 0 : 1)"
        if ($LASTEXITCODE -ne 0) { throw 'Notification service must use local MailHog before creating test order' }
        $email = "k8s-baseline-$([guid]::NewGuid().ToString('N'))@example.com"
        $password = "Demo-$([guid]::NewGuid().ToString('N'))!"
        $user = Api POST "$auth/register" 201 @{name='Kubernetes Smoke';email=$email;password=$password}
        $login = Api POST "$auth/login" 200 @{email=$email;password=$password}
        $token = $login.accessToken
        $me = Api GET "$auth/me" 200 $null $token
        Check ($me.id -eq $user.user.id -and $me.email -eq $email) 'Synthetic user registered, logged in and authenticated'
        $p = $list.products | Where-Object stock -ge 1 | Select-Object -First 1
        if (!$p) { throw 'No stocked catalog product available' }
        $fresh = Api GET "$catalog/products/$($p.id)/checkout" 200
        $order = Api POST "$orders/orders" 201 @{items=@(@{productId=$fresh.id;name=$fresh.name;price=$fresh.price;quantity=1});shippingAddress=@{street='Test Street';city='Test City';state='Test';zip='00000';country='US'};paymentMethod='demo'} $token
        Check ($order.order.inventoryReserved -and !$order.order.paidAt -and $order.order.status -eq 'pending') 'Demo order persisted and allocated, not paid'
        $current = Api GET "$catalog/products/$($p.id)/checkout" 200
        Check ($current.stock -eq ($fresh.stock - 1) -and $current.version -eq ($fresh.version + 1)) 'One unit allocated with version increment'
        $detail = Api GET "$orders/orders/$($order.order.id)" 200 $null $token
        Check ($detail.id -eq $order.order.id -and $detail.userId -eq $me.id) 'Cross-service JWT and owner order lookup'
        $found = $false
        # Kubernetes SMTP delivery took just over 30 seconds in the initial
        # trial. Allow 90 seconds rather than failing at the old 30s boundary.
        for ($i=0; $i -lt 45 -and !$found; $i++) {
            $mail = Invoke-RestMethod 'http://127.0.0.1:8025/api/v2/messages?limit=100' -TimeoutSec 10
            $found = @($mail.items | Where-Object { ($_.Content.Headers.Subject -join ' ') -like "*$($order.order.id)*" -and ($_.Content.Headers.To -join ' ') -like "*$email*" }).Count -gt 0
            if (!$found) { Start-Sleep -Seconds 2 }
        }
        Check $found 'RabbitMQ order-created event reached MailHog for synthetic recipient'
    }
    Write-Host 'PASS: Kubernetes core smoke verification completed'
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    foreach ($log in $logs) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 10 | Out-Host } }
    $exitCode = 1
} finally {
    # Stop only the port-forward processes started by this script.
    foreach ($process in $forwarders) {
        $process.Refresh()
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}
exit $exitCode
