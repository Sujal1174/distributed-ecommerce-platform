# Read-only baseline checks for the existing Docker Compose application.
# Run from the repository root using PowerShell 5.1 or later.
param(
    [int]$TimeoutSeconds = 5,
    [switch]$ExpectSeed
)

$ErrorActionPreference = 'Stop'
$results = New-Object 'System.Collections.Generic.List[object]'
$base = 'http://127.0.0.1'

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
            $unready = @($expected | Where-Object {
                $serviceName = $_
                !($containers | Where-Object {
                    $_.Service -eq $serviceName -and $_.State -eq 'running' -and $_.Health -notin @('unhealthy','starting')
                })
            })
            if ($unready.Count) { Add-Result 'Docker Compose' 'FAIL' "Missing or unready: $($unready -join ', ')" }
            else { Add-Result 'Docker Compose' 'PASS' 'All 10 expected services running' }
        }
    } catch { Add-Result 'Docker Compose' 'BLOCKED' $_.Exception.Message }
    finally { $ErrorActionPreference = $previousPreference }
} else { Add-Result 'Docker Compose' 'BLOCKED' 'Docker CLI not found' }

Test-Get 'Frontend' "${base}:3000/" 200
Test-Get 'Catalog' "${base}:3002/products?limit=12" 200 {
    param($data)
    if ($null -eq $data.products -or $null -eq $data.pagination.total) { throw 'Missing products or pagination' }
    if ($data.products.Count -eq 0) { throw 'Catalog is empty' }
    if ($data.products.Count -gt 12) { throw 'Pagination limit not respected' }
    if ($ExpectSeed -and $data.pagination.total -lt 80) { throw "Expected at least 80 products; got $($data.pagination.total)" }
    "products=$($data.pagination.total); returned=$($data.products.Count)"
}
Test-Get 'Categories' "${base}:3002/categories" 200 {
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
Test-Get 'Unknown product' "${base}:3002/products/baseline-nonexistent-product" 404
Test-Get 'Auth requires token' "${base}:3004/me" 401
Test-Get 'Orders require token' "${base}:3003/orders" 401
Test-Get 'MailHog UI' "${base}:8025/" 200

Write-Host "`n=== Baseline smoke results ==="
$results | Format-Table -AutoSize -Wrap | Out-Host
if (@($results | Where-Object { $_.Status -ne 'PASS' }).Count -gt 0) { exit 1 }
exit 0
