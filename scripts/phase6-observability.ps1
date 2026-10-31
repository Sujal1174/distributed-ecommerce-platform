# Run from repo root. Read-only except for normal catalog cache population.
param(
    [ValidateRange(1,20)][int]$ExpectedProductReplicas = 3,
    [switch]$VerifyNotifications
)
$ErrorActionPreference = 'Stop'
$prometheus = 'http://127.0.0.1:9090'
$grafana = 'http://127.0.0.1:3001'
$gateway = 'http://127.0.0.1:8080'

function Query-Metric([string]$Expression) {
    $uri = "$prometheus/api/v1/query?query=" + [uri]::EscapeDataString($Expression)
    $result = Invoke-RestMethod -Uri $uri -TimeoutSec 10
    if ($result.status -ne 'success') { throw "Prometheus query failed: $Expression" }
    @($result.data.result)
}
function Metric-Sum([string]$Expression) {
    $rows = @(Query-Metric $Expression)
    if ($rows.Count -eq 0) { return 0 }
    $sum = 0.0
    foreach ($row in $rows) {
        $sum += [double]::Parse($row.value[1], [Globalization.CultureInfo]::InvariantCulture)
    }
    $sum
}
function Check([bool]$Condition, [string]$Name) {
    if (!$Condition) { throw "FAIL: $Name" }
    Write-Host "PASS: $Name"
}
function Test-Status([string]$Url, [int]$Expected) {
    try {
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10
        $status = [int]$response.StatusCode
    } catch {
        if (!$_.Exception.Response) { throw }
        $status = [int]$_.Exception.Response.StatusCode
    }
    Check ($status -eq $Expected) "$Url returned expected HTTP $Expected (actual $status)"
}

try {
    Write-Host '=== Wait for Prometheus targets (up to 90 seconds) ==='
    $expected = @{ auth = 1; product = $ExpectedProductReplicas; order = 1; notification = 1; nginx = 1 }
    $deadline = (Get-Date).AddSeconds(90)
    $ready = $false
    do {
        try {
            $targets = @((Invoke-RestMethod "$prometheus/api/v1/targets" -TimeoutSec 5).data.activeTargets)
            $ready = $true
            foreach ($job in $expected.Keys) {
                $matched = @($targets | Where-Object { $_.labels.job -eq $job })
                if ($matched.Count -ne $expected[$job] -or @($matched | Where-Object health -ne 'up').Count -ne 0) {
                    $ready = $false
                }
            }
            if ($ready -and (Metric-Sum 'nginx_up') -ne 1) { $ready = $false }
        } catch { $ready = $false }
        if (!$ready) { Start-Sleep -Seconds 3 }
    } until ($ready -or (Get-Date) -gt $deadline)
    if ($targets) {
        $targets | Select-Object @{n='Job';e={$_.labels.job}}, scrapeUrl, health, lastError | Format-Table -AutoSize | Out-Host
    }
    Check $ready "All expected targets healthy, including $ExpectedProductReplicas distinct product replicas"
    Check ((Metric-Sum 'nginx_up') -eq 1) 'Exporter can reach Nginx stub_status'

    Write-Host '=== Generate low-rate sample traffic ==='
    $catalog = 'http_requests_total{job="product",route="/products",status_code="200"}'
    $auth = 'http_requests_total{job="auth",route="/me",status_code="401"}'
    $order = 'http_requests_total{job="order",route="/checkout/config",status_code="200"}'
    $cache = 'catalog_cache_requests_total{job="product",result="hit"}'
    $beforeCatalog = Metric-Sum $catalog
    $beforeAuth = Metric-Sum $auth
    $beforeOrder = Metric-Sum $order
    $beforeCache = Metric-Sum $cache
    for ($i = 1; $i -le 12; $i++) {
        Test-Status "$gateway/api/catalog/products?page=1&limit=3" 200
    }
    Test-Status "$gateway/api/auth/me" 401
    Test-Status "$gateway/api/order/checkout/config" 200
    foreach ($prefix in @('','/api/auth','/api/catalog','/api/order')) {
        Test-Status "$gateway$prefix/metrics" 404
    }
    Test-Status "$gateway/stub_status" 404
    Start-Sleep -Seconds 12

    Write-Host '=== Check metric samples ==='
    Check (((Metric-Sum $catalog) - $beforeCatalog) -ge 12) 'Catalog HTTP counter increased by at least 12'
    Check (((Metric-Sum $auth) - $beforeAuth) -ge 1) 'Authentication HTTP 401 counter increased'
    Check (((Metric-Sum $order) - $beforeOrder) -ge 1) 'Order checkout HTTP 200 counter increased'
    Check (((Metric-Sum $cache) - $beforeCache) -ge 1) 'Catalog cache HIT counter increased'
    Check ((Metric-Sum 'http_request_duration_seconds_count{job="product",route="/products"}') -ge 12) 'Catalog latency histogram recorded observations'
    Check (@(Query-Metric $catalog).Count -eq $ExpectedProductReplicas) 'Catalog traffic recorded on every product replica'
    $nodeCount = $ExpectedProductReplicas + 3
    Check (@(Query-Metric 'process_resident_memory_bytes{job=~"auth|product|order|notification"}').Count -eq $nodeCount) 'Node memory samples available for each backend process'
    Check (@(Query-Metric 'process_cpu_seconds_total{job=~"auth|product|order|notification"}').Count -eq $nodeCount) 'Node CPU samples available for each backend process'
    Check (@(Query-Metric 'notification_events_total{event="order.created",outcome="ack"}').Count -eq 1) 'RabbitMQ event counter exported'
    Check (@(Query-Metric 'notification_email_deliveries_total{event="order.created",result="sent"}').Count -eq 1) 'Email outcome counter exported'
    if ($VerifyNotifications) {
        Check ((Metric-Sum 'notification_events_total{event="order.created",outcome="ack"}') -gt 0) 'Order-created message acknowledged since worker startup'
        Check ((Metric-Sum 'notification_email_deliveries_total{event="order.created",result="sent"}') -gt 0) 'Order-created email transport succeeded since worker startup'
    }
    Check ((Metric-Sum 'nginx_http_requests_total') -gt 0) 'Nginx request counter available'

    $health = Invoke-RestMethod "$grafana/api/health" -TimeoutSec 10
    Check ($health.database -eq 'ok') 'Grafana database healthy'
    $password = $env:GRAFANA_ADMIN_PASSWORD
    if (!$password) { $password = 'local-grafana-admin' }
    $credential = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("admin:${password}"))
    $headers = @{ Authorization = "Basic $credential" }
    $dashboard = Invoke-RestMethod "$grafana/api/dashboards/uid/ecommerce-observability" -Headers $headers -TimeoutSec 10
    Check ($dashboard.dashboard.uid -eq 'ecommerce-observability' -and $dashboard.dashboard.panels.Count -ge 10) 'Preprovisioned dashboard available'
    $datasource = Invoke-RestMethod "$grafana/api/datasources/uid/prometheus" -Headers $headers -TimeoutSec 10
    Check ($datasource.url -eq 'http://prometheus:9090') 'Grafana Prometheus datasource configured'
    Write-Host 'PASS: Observability verification completed'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
