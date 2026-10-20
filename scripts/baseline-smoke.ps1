# Read-only baseline checks for the existing Docker Compose application.
# Run from the repository root using PowerShell 5.1 or later.
param(
    [int]$TimeoutSeconds = 5,
    [switch]$ExpectSeed,
    [switch]$ViaGateway = $true,
    [ValidateRange(1,20)][int]$ExpectedProductReplicas = 3
)

$ErrorActionPreference = 'Stop'
$results = New-Object 'System.Collections.Generic.List[object]'
$base = 'http://127.0.0.1'
$auth = "${base}:3004"
$products = "${base}:3002"
$orders = "${base}:3003"
$gateway = "${base}:8080"
if ($ViaGateway) {
    $auth = "$gateway/api/auth"
    $products = "$gateway/api/catalog"
    $orders = "$gateway/api/order"
}

function Add-Result($Name, $Status, $Detail) {
    $results.Add([pscustomobject]@{ Check = $Name; Status = $Status; Detail = $Detail })
}

function Test-Get($Name, $Url, $ExpectedStatus, [scriptblock]$Validate) {
    try {
        $response = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSeconds -ErrorAction Stop
        $status = [int]$response.StatusCode
    } catch {
        if ($null -eq $_.Exception.Response) {
            Add-Result $Name 'BLOCKED' $_.Exception.Message
            return
        }
        $status = [int]$_.Exception.Response.StatusCode
        $response = $null
    }
    if ($status -ne $ExpectedStatus) {
        Add-Result $Name 'FAIL' "Expected HTTP $ExpectedStatus; got $status"
        return
    }
    try {
        if ($Validate) {
            $data = ConvertFrom-Json -InputObject $response.Content -ErrorAction Stop
            $data = & $Validate $data
            Add-Result $Name 'PASS' "HTTP $status; $data"
        } else {
            Add-Result $Name 'PASS' "HTTP $status"
        }
    } catch {
        Add-Result $Name 'FAIL' $_.Exception.Message
    }
}

Write-Host '=== Docker container status (read-only) ==='
if (Get-Command docker -ErrorAction SilentlyContinue) {
    # Native command stderr is informational, even when Docker is inaccessible.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $containerJson = docker compose ps -a --format json
        if ($LASTEXITCODE -ne 0) {
            Add-Result 'Docker Compose' 'BLOCKED' "Exit code $LASTEXITCODE"
        } else {
            $containers = @()
            foreach ($line in $containerJson) {
                if ($line) { $containers += @(ConvertFrom-Json -InputObject $line) }
            }
            $containers | Select-Object Service, State, Health | Format-Table -AutoSize | Out-Host
            $expected = @('postgres','mongodb','redis','rabbitmq','mailhog','auth-service','product-service','order-service','notification-service','frontend')
            if ($ViaGateway) { $expected += 'api-gateway' }
            $unready = @($expected | Where-Object {
                $serviceName = $_
                !($containers | Where-Object {
                    $_.Service -eq $serviceName -and $_.State -eq 'running' -and $_.Health -notin @('unhealthy','starting')
                })
            })
            if ($unready.Count) { Add-Result 'Docker Compose' 'FAIL' "Missing or unready: $($unready -join ', ')" }
            else { Add-Result 'Docker Compose' 'PASS' "All $($expected.Count) expected services running" }
            if ($ViaGateway) {
                $replicas = @($containers | Where-Object { $_.Service -eq 'product-service' })
                $healthy = @($replicas | Where-Object { $_.State -eq 'running' -and $_.Health -eq 'healthy' })
                if ($replicas.Count -eq $ExpectedProductReplicas -and $healthy.Count -eq $ExpectedProductReplicas) { Add-Result 'Product replicas' 'PASS' "$($healthy.Count) healthy replicas" }
                else { Add-Result 'Product replicas' 'FAIL' "Expected $ExpectedProductReplicas; found $($replicas.Count), healthy $($healthy.Count)" }
                $schema = @($containers | Where-Object { $_.Service -eq 'product-schema' -and $_.State -eq 'exited' -and $_.ExitCode -eq 0 })
                if ($schema.Count -eq 1) { Add-Result 'Schema initialization' 'PASS' 'One-time product schema job exited successfully' }
                else { Add-Result 'Schema initialization' 'FAIL' 'Expected one successfully completed product-schema container' }
            }
        }
    } catch { Add-Result 'Docker Compose' 'BLOCKED' $_.Exception.Message }
    finally { $ErrorActionPreference = $previousPreference }
} else { Add-Result 'Docker Compose' 'BLOCKED' 'Docker CLI not found' }

Test-Get 'Frontend' "${base}:3000/" 200
Test-Get 'Catalog' "$products/products?limit=12" 200 {
    param($data)
    if ($null -eq $data.products -or $null -eq $data.pagination.total) { throw 'Missing products or pagination' }
    if ($data.products.Count -eq 0) { throw 'Catalog is empty' }
    if ($data.products.Count -gt 12) { throw 'Pagination limit not respected' }
    if ($ExpectSeed -and $data.pagination.total -lt 80) { throw "Expected at least 80 products; got $($data.pagination.total)" }
    "products=$($data.pagination.total); returned=$($data.products.Count)"
}
Test-Get 'Categories' "$products/categories" 200 {
    param($data)
    $categories = @($data)
    if ($categories.Count -eq 0 -or !$categories[0].slug) { throw 'No categories returned' }
    if ($ExpectSeed) {
        foreach ($slug in @('electronics','clothing','footwear','accessories','home-and-kitchen','sports','beauty','books')) {
            $category = $categories | Where-Object { $_.slug -eq $slug }
            if (!$category -or $category._count.products -lt 10) { throw "Missing seed category or fewer than 10 products: $slug" }
        }
    }
    "categories=$($categories.Count)"
}
Test-Get 'Unknown product' "$products/products/baseline-nonexistent-product" 404
Test-Get 'Auth requires token' "$auth/me" 401
Test-Get 'Orders require token' "$orders/orders" 401
Test-Get 'MailHog UI' "${base}:8025/" 200

if ($ViaGateway) {
    Test-Get 'Gateway health' "$gateway/health" 200 {
        param($data)
        if ($data.status -ne 'ok') { throw 'Unexpected gateway health response' }
        'status=ok'
    }
    Test-Get 'Unknown gateway route' "$gateway/api/unknown/test" 404
    Test-Get 'Gateway query forwarding' "$products/products?page=2&limit=3" 200 {
        param($data)
        if ($data.pagination.page -ne 2 -or $data.products.Count -ne 3) { throw 'Query parameters were not preserved' }
        'page=2; returned=3'
    }
    Test-Get 'Gateway checkout config' "$orders/checkout/config" 200
    foreach ($target in @(@{Name='Auth'; Url="$auth/login"}, @{Name='Catalog'; Url="$products/products"}, @{Name='Order'; Url="$orders/orders"})) {
        try {
            $headers = @{ Origin='http://localhost:3000'; 'Access-Control-Request-Method'='POST'; 'Access-Control-Request-Headers'='authorization,content-type' }
            $r = Invoke-WebRequest -Uri $target.Url -Method Options -Headers $headers -UseBasicParsing -TimeoutSec $TimeoutSeconds
            if ([int]$r.StatusCode -ne 204 -or $r.Headers['Access-Control-Allow-Origin'] -ne 'http://localhost:3000' -or $r.Headers['Access-Control-Allow-Headers'] -notmatch 'authorization' -or $r.Headers['Access-Control-Allow-Headers'] -notmatch 'content-type' -or $r.Headers['Access-Control-Allow-Methods'] -notmatch 'POST') { throw 'Unexpected CORS preflight response' }
            Add-Result "Gateway CORS: $($target.Name)" 'PASS' 'HTTP 204; origin, method and headers allowed'
        } catch { Add-Result "Gateway CORS: $($target.Name)" 'FAIL' $_.Exception.Message }
    }
}

Write-Host "`n=== Baseline smoke results ==="
$results | Format-Table -AutoSize -Wrap | Out-Host
if (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -gt 0) { exit 1 }
exit 0
