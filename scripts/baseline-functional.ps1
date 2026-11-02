# Phase 1: catalog and authenticated API tests.
# -VerifyDemoCheckout adds one demo order and a second synthetic user; no real payment.
param([int]$TimeoutSeconds = 10, [switch]$CreateTestUser, [switch]$VerifyOrderSafety, [switch]$VerifyDemoCheckout, [switch]$VerifyAdmin, [switch]$ViaGateway = $true, [switch]$VerifyInventory)

$ErrorActionPreference = 'Stop'
if ($VerifyInventory -and !($VerifyAdmin -and $VerifyDemoCheckout -and $VerifyOrderSafety -and $CreateTestUser -and $ViaGateway)) {
    throw '-VerifyInventory requires all demo, order safety, test user, admin and gateway checks'
}
$results = New-Object 'System.Collections.Generic.List[object]'
$auth = 'http://127.0.0.1:3004'
$products = 'http://127.0.0.1:3002'
$orders = 'http://127.0.0.1:3003'
if ($ViaGateway) {
    $auth = 'http://127.0.0.1:8080/api/auth'
    $products = 'http://127.0.0.1:8080/api/catalog'
    $orders = 'http://127.0.0.1:8080/api/order'
}

function Invoke-Api($Method, $Url, $Body = $null, $Token = '') {
    $params = @{ Method = $Method; Uri = $Url; UseBasicParsing = $true; TimeoutSec = $TimeoutSeconds; ErrorAction = 'Stop' }
    if ($null -ne $Body) { $params.ContentType = 'application/json'; $params.Body = ConvertTo-Json -InputObject $Body -Depth 8 -Compress }
    if ($Token) { $params.Headers = @{ Authorization = "Bearer $Token" } }
    try {
        $response = Invoke-WebRequest @params
    } catch {
        if ($null -eq $_.Exception.Response) { throw "Transport failure for $Method ${Url}: $($_.Exception.Message)" }
        return @{ Status = [int]$_.Exception.Response.StatusCode; Data = $null }
    }
    $data = $null
    if ($response.Content) { $data = ConvertFrom-Json -InputObject $response.Content }
    @{ Status = [int]$response.StatusCode; Data = $data }
}

function Assert-That($Condition, $Message) { if (!$Condition) { throw $Message } }
function Assert-Status($Response, $Expected) { Assert-That ($Response.Status -eq $Expected) "Expected HTTP $Expected; got $($Response.Status)" }
function Record-Skip($Name, $Detail) { $results.Add([pscustomobject]@{Check=$Name; Status='SKIP'; Detail=$Detail}) }
function Run-Test($Name, [scriptblock]$Test) {
    try {
        $detail = & $Test
        $results.Add([pscustomobject]@{ Check=$Name; Status='PASS'; Detail=($detail -join '; ') })
    } catch {
        $status = if ($_.Exception.Message -like 'Transport failure*') { 'BLOCKED' } else { 'FAIL' }
        $results.Add([pscustomobject]@{Check=$Name; Status=$status; Detail=$_.Exception.Message})
    }
}

$script:sample = $null
Run-Test 'Catalog page and pagination' {
    $a = Invoke-Api GET "$products/products?page=1&limit=5&sort=name"
    $b = Invoke-Api GET "$products/products?page=2&limit=5&sort=name"
    Assert-Status $a 200; Assert-Status $b 200
    Assert-That ($a.Data.products.Count -eq 5 -and $b.Data.products.Count -eq 5) 'Expected five products on each page'
    Assert-That ($a.Data.pagination.page -eq 1 -and $b.Data.pagination.page -eq 2) 'Incorrect page metadata'
    Assert-That ($a.Data.pagination.total -eq $b.Data.pagination.total) 'Inconsistent total'
    $overlap = @($a.Data.products | Where-Object { $_.id -in $b.Data.products.id })
    Assert-That ($overlap.Count -eq 0) 'Duplicate products across pages'
    $script:sample = $a.Data.products[0]
    "total=$($a.Data.pagination.total); page sizes=5/5"
}
if ($script:sample) {
    Run-Test 'Product detail and reviews' {
        $r = Invoke-Api GET "$products/products/$($script:sample.id)"
        Assert-Status $r 200
        Assert-That ($r.Data.id -eq $script:sample.id -and $r.Data.name -eq $script:sample.name) 'Product detail mismatch'
        Assert-That ($r.Data.PSObject.Properties.Name -contains 'reviews') 'Missing reviews field'
        'Product detail matches catalog'
    }
    Run-Test 'Search by product name' {
        $query = [uri]::EscapeDataString($script:sample.name)
        $r = Invoke-Api GET "$products/products?search=$query&limit=100"
        Assert-Status $r 200
        Assert-That ($script:sample.id -in $r.Data.products.id) 'Known product missing from search'
        "matches=$($r.Data.pagination.total)"
    }
    Run-Test 'Category filter' {
        $slug = [uri]::EscapeDataString($script:sample.category.slug)
        $r = Invoke-Api GET "$products/products?category=$slug&limit=100"
        Assert-Status $r 200
        Assert-That ($script:sample.id -in $r.Data.products.id) 'Known product missing from category'
        Assert-That (@($r.Data.products | Where-Object { $_.category.slug -ne $script:sample.category.slug }).Count -eq 0) 'Results include another category'
        "category=$($script:sample.category.slug); total=$($r.Data.pagination.total)"
    }
} else {
    foreach ($name in @('Product detail and reviews','Search by product name','Category filter')) { Record-Skip $name 'Catalog setup failed' }
}
Run-Test 'Price sorting' {
    $r = Invoke-Api GET "$products/products?sort=price_asc&limit=12"
    Assert-Status $r 200
    $p = @($r.Data.products)
    Assert-That ($p.Count -ge 2) 'Not enough products to check sorting'
    for ($i=1; $i -lt $p.Count; $i++) { Assert-That ([double]$p[$i-1].price -le [double]$p[$i].price) 'Prices not ascending' }
    "checked=$($p.Count)"
}
Run-Test 'Invalid token rejected' {
    $r = Invoke-Api GET "$auth/me" $null 'baseline-invalid-token'
    Assert-Status $r 401
    'HTTP 401'
}

$script:testUser = $null
$script:access = $null
$script:refresh = $null
if ($CreateTestUser) {
    $email = "baseline-$([guid]::NewGuid().ToString('N'))@example.com"
    $password = "Test-$([guid]::NewGuid().ToString('N'))!"
    Run-Test 'Register synthetic user' {
        $r = Invoke-Api POST "$auth/register" @{ name='Baseline Test'; email=$email; password=$password }
        Assert-Status $r 201
        Assert-That ($r.Data.user.id -and $r.Data.user.email -eq $email -and $r.Data.user.role -eq 'USER') 'Unexpected user data or role'
        Assert-That ($r.Data.accessToken -and $r.Data.refreshToken) 'Missing JWT tokens'
        $script:testUser = $r.Data.user
        $script:access = $r.Data.accessToken
        $script:refresh = $r.Data.refreshToken
        "Synthetic account: $email"
    }
    if ($script:testUser) {
        Run-Test 'Login' {
            $r = Invoke-Api POST "$auth/login" @{email=$email;password=$password}
            Assert-Status $r 200
            Assert-That ($r.Data.user.id -eq $script:testUser.id -and $r.Data.accessToken -and $r.Data.refreshToken) 'Login returned incorrect user/tokens'
            $script:access = $r.Data.accessToken; $script:refresh = $r.Data.refreshToken
            'HTTP 200; tokens received'
        }
        Run-Test 'Authenticated profile' {
            $r = Invoke-Api GET "$auth/me" $null $script:access
            Assert-Status $r 200
            Assert-That ($r.Data.id -eq $script:testUser.id -and $r.Data.role -eq 'USER') 'Unexpected user identity or role'
            Assert-That ($r.Data.PSObject.Properties.Name -notcontains 'password') 'Password exposed'
            'Identity and public profile fields verified'
        }
        Run-Test 'Update synthetic profile' {
            $r = Invoke-Api PUT "$auth/profile" @{name='Baseline Test Updated'} $script:access
            Assert-Status $r 200
            $me = Invoke-Api GET "$auth/me" $null $script:access
            Assert-Status $me 200
            Assert-That ($me.Data.id -eq $script:testUser.id -and $me.Data.name -eq 'Baseline Test Updated' -and $me.Data.role -eq 'USER') 'Profile change not persisted correctly'
            'Updated name persisted'
        }
        Run-Test 'Profile rejects protected fields' {
            # Test a protected field using the account's current role; never grant privileges.
            $r = Invoke-Api PUT "$auth/profile" @{role='USER'} $script:access
            Assert-Status $r 400
            'Protected profile field rejected'
        }
        Run-Test 'Profile rejects invalid field types' {
            $r = Invoke-Api PUT "$auth/profile" @{phone=@{invalid='object'}} $script:access
            Assert-Status $r 400
            'Invalid profile field rejected'
        }
        Run-Test 'Wrong password rejected' {
            $r = Invoke-Api POST "$auth/login" @{email=$email;password="${password}-wrong"}
            Assert-Status $r 401
            'HTTP 401'
        }
        Run-Test 'Duplicate registration rejected' {
            $r = Invoke-Api POST "$auth/register" @{name='Baseline Test';email=$email;password=$password}
            Assert-Status $r 409
            'HTTP 409'
        }
        Run-Test 'Invalid refresh token rejected' {
            $r = Invoke-Api POST "$auth/refresh-token" @{refreshToken='baseline-invalid-token'}
            Assert-Status $r 401
            'HTTP 401'
        }
        Run-Test 'Refresh token' {
            $r = Invoke-Api POST "$auth/refresh-token" @{refreshToken=$script:refresh}
            Assert-Status $r 200
            Assert-That ($r.Data.accessToken -and $r.Data.refreshToken) 'Missing refreshed tokens'
            $script:access = $r.Data.accessToken; $script:refresh = $r.Data.refreshToken
            $me = Invoke-Api GET "$auth/me" $null $script:access
            Assert-Status $me 200
            Assert-That ($me.Data.id -eq $script:testUser.id) 'Refreshed token identity mismatch'
            'Refreshed access token accepted'
        }
        if ($VerifyOrderSafety) {
            $script:checkoutProduct = $null
            if ($script:sample) {
                Run-Test 'Fresh checkout product lookup' {
                    $r = Invoke-Api GET "$products/products/$($script:sample.id)/checkout"
                    Assert-Status $r 200
                    Assert-That ($r.Data.id -eq $script:sample.id -and $null -ne $r.Data.price -and $null -ne $r.Data.stock) 'Missing checkout product data'
                    $script:checkoutProduct = $r.Data
                    'Fresh price and stock returned'
                }
            } else { Record-Skip 'Fresh checkout product lookup' 'Catalog setup failed' }
            $address = @{street='Test Street';city='Test City';state='Test State';zip='00000';country='US'}
            # None of these cases should create an order. Use a non-Stripe method so
            # even an unexpected acceptance does not request a real payment intent.
            Run-Test 'Empty order rejected' {
                $r = Invoke-Api POST "$orders/orders" @{items=@();shippingAddress=$address;paymentMethod='demo'} $script:access
                Assert-Status $r 400
                'HTTP 400'
            }
            Run-Test 'Unknown checkout product rejected' {
                $r = Invoke-Api POST "$orders/orders" @{items=@(@{productId=[guid]::NewGuid().ToString();name='Missing';price=1;quantity=1});shippingAddress=$address;paymentMethod='demo'} $script:access
                Assert-Status $r 404
                'HTTP 404'
            }
            if ($script:checkoutProduct) {
                Run-Test 'Invalid order quantity rejected' {
                    $p = $script:checkoutProduct
                    $r = Invoke-Api POST "$orders/orders" @{items=@(@{productId=$p.id;name=$p.name;price=$p.price;quantity=0});shippingAddress=$address;paymentMethod='demo'} $script:access
                    Assert-Status $r 400
                    'HTTP 400'
                }
                Run-Test 'Above-stock order rejected' {
                    $p = $script:checkoutProduct
                    Assert-That ($p.stock -lt 10000) 'Test product stock exceeds supported test range'
                    $r = Invoke-Api POST "$orders/orders" @{items=@(@{productId=$p.id;name=$p.name;price=$p.price;quantity=([int]$p.stock+1)});shippingAddress=$address;paymentMethod='demo'} $script:access
                    Assert-Status $r 409
                    'HTTP 409'
                }
                Run-Test 'Incorrect client price rejected' {
                    $p = $script:checkoutProduct
                    Assert-That ($p.stock -ge 1) 'Test product must be in stock'
                    $r = Invoke-Api POST "$orders/orders" @{items=@(@{productId=$p.id;name=$p.name;price=([double]$p.price+1);quantity=1});shippingAddress=$address;paymentMethod='demo'} $script:access
                    Assert-Status $r 409
                    'HTTP 409'
                }
            } else {
                foreach ($name in @('Invalid order quantity rejected','Above-stock order rejected','Incorrect client price rejected')) { Record-Skip $name 'Fresh product lookup failed' }
            }
        }
        Run-Test 'Authenticated cross-service order list' {
            $r = Invoke-Api GET "$orders/orders" $null $script:access
            Assert-Status $r 200
            Assert-That ($r.Data.PSObject.Properties.Name -contains 'orders') 'Missing orders field'
            Assert-That ($r.Data.orders.Count -eq 0 -and $r.Data.pagination.total -eq 0) 'New test user should have no orders'
            'JWT accepted by order service; no orders'
        }
        Run-Test 'Non-admin order status denied' {
            # This random ID cannot refer to an existing test order. No order is created or changed.
            $id = [guid]::NewGuid().ToString()
            $r = Invoke-Api PUT "$orders/orders/$id/status" @{status='confirmed'} $script:access
            Assert-Status $r 403
            'HTTP 403'
        }
        if ($VerifyDemoCheckout) {
            $script:demoReady = $false
            Run-Test 'Demo and MailHog safety preflight' {
                $r = Invoke-Api GET "$orders/checkout/config"
                Assert-Status $r 200
                Assert-That ($r.Data.mode -eq 'demo') 'Checkout is not in demo mode'
                $null = docker compose exec -T notification-service node -e "process.exit(process.env.EMAIL_TRANSPORT === 'smtp' && process.env.SMTP_HOST === 'mailhog' && process.env.SMTP_PORT === '1025' ? 0 : 1)"
                Assert-That ($LASTEXITCODE -eq 0) 'Notification container is not configured exclusively for MailHog'
                $null = Invoke-RestMethod -Uri 'http://127.0.0.1:8025/api/v2/messages?limit=1' -TimeoutSec $TimeoutSeconds
                $script:demoReady = $true
                'Demo mode and local email capture verified'
            }
            $script:demoOrder = $null
            if ($script:demoReady -and $script:checkoutProduct) {
                Run-Test 'Create unpaid demo order' {
                    $p = $script:checkoutProduct
                    Assert-That ($p.stock -ge 1) 'Test product must be in stock'
                    $r = Invoke-Api POST "$orders/orders" @{items=@(@{productId=$p.id;name=$p.name;price=$p.price;quantity=1});shippingAddress=$address;paymentMethod='demo'} $script:access
                    Assert-Status $r 201
                    Assert-That ($r.Data.paymentMode -eq 'demo' -and $r.Data.order.status -eq 'pending' -and !$r.Data.order.paymentIntentId -and !$r.Data.order.paidAt) 'Order must remain unpaid in demo mode'
                    Assert-That ($r.Data.order.id -and $r.Data.order.customerEmail -eq $email -and $r.Data.order.userId -eq $script:testUser.id) 'Incorrect order identity'
                      $script:demoOrder = $r.Data.order
                      $remaining = Invoke-Api GET "$products/products/$($p.id)/checkout"
                      Assert-Status $remaining 200
                      Assert-That ($r.Data.order.inventoryReserved -and $remaining.Data.stock -eq ($p.stock - 1) -and $remaining.Data.version -eq ($p.version + 1)) 'Demo allocation did not decrement stock and increment version'
                      "Order $($script:demoOrder.id); unpaid; one unit allocated"
                }
            } else { Record-Skip 'Create unpaid demo order' 'Safety preflight or fresh product lookup failed' }
            if ($script:demoOrder) {
                $id = $script:demoOrder.id
                Run-Test 'Owner order detail and list' {
                    $r = Invoke-Api GET "$orders/orders/$id" $null $script:access
                    Assert-Status $r 200
                    Assert-That ($r.Data.id -eq $id -and $r.Data.items[0].productId -eq $script:checkoutProduct.id) 'Order item mismatch'
                    $list = Invoke-Api GET "$orders/orders" $null $script:access
                    Assert-Status $list 200
                    Assert-That ($id -in $list.Data.orders.id) 'Order missing from account'
                    'Order persisted and visible to owner'
                }
                Run-Test 'Owner tracking' {
                    $r = Invoke-Api GET "$orders/orders/$id/tracking" $null $script:access
                    Assert-Status $r 200
                    Assert-That ($r.Data.id -eq $id -and $r.Data.status -eq 'pending') 'Unexpected tracking data'
                    'Pending order visible'
                }
                Run-Test 'Owner invoice PDF' {
                    $r = Invoke-WebRequest -Uri "$orders/orders/$id/invoice" -Headers @{Authorization="Bearer $script:access"} -UseBasicParsing -TimeoutSec $TimeoutSeconds
                    Assert-That ([int]$r.StatusCode -eq 200 -and "$($r.Headers['Content-Type'])" -like 'application/pdf*' -and $r.RawContentStream.Length -gt 100) 'Invalid invoice response'
                    'PDF invoice returned'
                }
                Run-Test 'Other user denied order access' {
                    $otherEmail = "baseline-$([guid]::NewGuid().ToString('N'))@example.com"
                    $other = Invoke-Api POST "$auth/register" @{name='Baseline Other User';email=$otherEmail;password="Test-$([guid]::NewGuid().ToString('N'))!"}
                    Assert-Status $other 201
                    foreach ($suffix in @('', '/tracking', '/invoice')) {
                        $r = Invoke-Api GET "$orders/orders/$id$suffix" $null $other.Data.accessToken
                        Assert-Status $r 403
                    }
                    'Details, tracking and invoice denied'
                }
                Run-Test 'RabbitMQ notification delivered to MailHog' {
                    $found = $false
                    for ($attempt=0; $attempt -lt 15 -and !$found; $attempt++) {
                        $mail = Invoke-RestMethod -Uri 'http://127.0.0.1:8025/api/v2/messages?limit=100' -TimeoutSec $TimeoutSeconds
                        $matching = @($mail.items | Where-Object {
                            ($_.Content.Headers.Subject -join ' ') -like "*$id*" -and
                            ($_.Content.Headers.To -join ' ') -like "*$email*"
                        })
                        if ($matching.Count) { $found = $true } else { Start-Sleep -Seconds 2 }
                    }
                    Assert-That $found 'Matching order email did not arrive in MailHog'
                    'Order event reached correct synthetic recipient locally'
                }
            } else {
                foreach ($name in @('Owner order detail and list','Owner tracking','Owner invoice PDF','Other user denied order access','RabbitMQ notification delivered to MailHog')) { Record-Skip $name 'Demo order not created' }
            }
        }
    } else {
        foreach ($name in @('Login','Authenticated profile','Update synthetic profile','Profile rejects protected fields','Profile rejects invalid field types','Wrong password rejected','Duplicate registration rejected','Invalid refresh token rejected','Refresh token','Authenticated cross-service order list','Non-admin order status denied')) { Record-Skip $name 'Registration failed' }
    }
} else { Record-Skip 'Authenticated flows' 'Use -CreateTestUser to opt in to one synthetic account' }

if ($VerifyAdmin) {
    # Explicit opt-in: create a synthetic account and temporarily provision its role
    # locally via the existing auth database, never through a public admin endpoint.
    function Set-TestAdminRole($Id, $Email, $Role) {
        $code = @'
const { PrismaClient } = require('@prisma/client');
const db = new PrismaClient();
(async () => {
  const [id, email, role] = process.argv.slice(2);
  if (!/^baseline-admin-[a-f0-9]{32}@example\.com$/.test(email) || !['ADMIN','USER'].includes(role)) throw new Error('Not a synthetic admin');
  const result = await db.user.updateMany({where: {id, email, name: 'Baseline Admin'}, data: {role, refreshToken: null}});
  if (result.count !== 1) throw new Error('Expected exactly one synthetic account');
})().catch(e => { console.error(e.message); process.exitCode=1; }).finally(() => db.$disconnect());
'@
        $null = $code | docker compose exec -T auth-service node - $Id $Email $Role
        Assert-That ($LASTEXITCODE -eq 0) "Synthetic admin role update to $Role failed"
    }
    $script:adminId = $null
    $script:adminToken = $null
    $adminEmail = "baseline-admin-$([guid]::NewGuid().ToString('N'))@example.com"
    $adminPassword = "Test-$([guid]::NewGuid().ToString('N'))!"
    $script:adminProduct = $null
    try {
        Run-Test 'Provision temporary synthetic admin' {
            $r = Invoke-Api POST "$auth/register" @{name='Baseline Admin';email=$adminEmail;password=$adminPassword}
            Assert-Status $r 201
            Assert-That ($r.Data.user.role -eq 'USER' -and $r.Data.user.email -eq $adminEmail) 'Invalid synthetic account'
            $script:adminId = $r.Data.user.id
            Set-TestAdminRole $script:adminId $adminEmail 'ADMIN'
            $login = Invoke-Api POST "$auth/login" @{email=$adminEmail;password=$adminPassword}
            Assert-Status $login 200
            Assert-That ($login.Data.user.role -eq 'ADMIN' -and $login.Data.accessToken) 'Admin login failed'
            $script:adminToken = $login.Data.accessToken
            'Local synthetic administrator provisioned'
        }
        if ($script:adminToken -and $script:sample -and $script:sample.category.id) {
            $slug = "baseline-fixture-$([guid]::NewGuid().ToString('N'))"
            $fixture = @{ name="ZZZ Baseline Fixture $slug";slug=$slug;description='Synthetic admin regression fixture';price=19.99;stock=0;featured=$false;categoryId=$script:sample.category.id }
            Run-Test 'Normal user cannot create products' {
                $r = Invoke-Api POST "$products/products" $fixture $script:access
                Assert-Status $r 403
                'HTTP 403'
            }
            Run-Test 'Admin invalid product rejected' {
                $r = Invoke-Api POST "$products/products" @{name='Invalid'} $script:adminToken
                Assert-Status $r 400
                'HTTP 400'
            }
            Run-Test 'Admin create synthetic product' {
                $r = Invoke-Api POST "$products/products" $fixture $script:adminToken
                Assert-Status $r 201
                Assert-That ($r.Data.slug -eq $slug -and $r.Data.id -and $r.Data.stock -eq 0) 'Product creation mismatch'
                $script:adminProduct = $r.Data
                "Fixture $slug; out of stock"
            }
            if ($script:adminProduct) {
                $productId = $script:adminProduct.id
                Run-Test 'Duplicate product slug rejected' {
                    $r = Invoke-Api POST "$products/products" $fixture $script:adminToken
                    Assert-Status $r 409
                    'HTTP 409'
                }
                Run-Test 'Admin edit and cache invalidation' {
                    $before = Invoke-Api GET "$products/products/$productId"
                    Assert-Status $before 200
                    Assert-That ($null -ne $before.Data.version) 'Missing product version'
                    $firstEdit = Invoke-Api PUT "$products/products/$productId" @{stock=1;featured=$true;expectedVersion=$before.Data.version} $script:adminToken
                    Assert-Status $firstEdit 200
                    Assert-That ($firstEdit.Data.stock -eq 1 -and $firstEdit.Data.featured) 'Nonzero stock or featured flag not saved'
                    Assert-That ($firstEdit.Data.version -eq ($before.Data.version + 1)) 'Version did not increment'
                    $r = Invoke-Api PUT "$products/products/$productId" @{price=21.49;stock=0;featured=$false;expectedVersion=$firstEdit.Data.version} $script:adminToken
                    Assert-Status $r 200
                    $after = Invoke-Api GET "$products/products/$productId"
                    Assert-Status $after 200
                    Assert-That ($after.Data.price -eq 21.49 -and $after.Data.stock -eq 0 -and !$after.Data.featured -and $after.Data.version -eq ($firstEdit.Data.version + 1)) 'Updated product/version not returned from catalog'
                    'Updated values visible immediately'
                }
                Run-Test 'Admin negative stock rejected' {
                    $fresh = Invoke-Api GET "$products/products/$productId/checkout"
                    Assert-Status $fresh 200
                    $r = Invoke-Api PUT "$products/products/$productId" @{stock=-1;expectedVersion=$fresh.Data.version} $script:adminToken
                    Assert-Status $r 400
                    'HTTP 400'
                }
                Run-Test 'Admin update requires expected version' {
                    $r = Invoke-Api PUT "$products/products/$productId" @{stock=0} $script:adminToken
                    Assert-Status $r 400
                    'HTTP 400'
                }
                Run-Test 'Concurrent versioned product updates' {
                    $fresh = Invoke-Api GET "$products/products/$productId/checkout"
                    Assert-Status $fresh 200
                    $v = $fresh.Data.version
                    Assert-That ($null -ne $v) 'Missing authoritative version'
                    Add-Type -AssemblyName System.Net.Http
                    $handler = New-Object System.Net.Http.HttpClientHandler
                    $handler.UseProxy = $false
                    $handler.MaxConnectionsPerServer = 6
                    $client = New-Object System.Net.Http.HttpClient($handler)
                    $client.Timeout = [TimeSpan]::FromSeconds(20)
                    $client.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $script:adminToken)
                    $pending = @()
                    $accepted = @()
                    $statuses = @()
                    $upstreams = @()
                    try {
                        foreach ($n in 1..6) {
                            $body = ConvertTo-Json @{stock=$n;expectedVersion=$v} -Compress
                            $content = New-Object System.Net.Http.StringContent($body, [Text.Encoding]::UTF8, 'application/json')
                            $pending += @{ Content=$content; Task=$client.PutAsync("$products/products/$productId", $content) }
                        }
                        foreach ($item in $pending) {
                            $response = $item.Task.GetAwaiter().GetResult()
                            try {
                                $statuses += [int]$response.StatusCode
                                if ($response.Headers.Contains('X-Upstream-Addr')) {
                                    $upstreams += @($response.Headers.GetValues('X-Upstream-Addr'))
                                }
                                if ([int]$response.StatusCode -eq 200) {
                                    $accepted += ConvertFrom-Json ($response.Content.ReadAsStringAsync().GetAwaiter().GetResult())
                                }
                            } finally { $response.Dispose() }
                        }
                    } finally {
                        foreach ($item in $pending) { $item.Content.Dispose() }
                        $client.Dispose()
                    }
                    Assert-That ($accepted.Count -eq 1 -and @($statuses | Where-Object { $_ -eq 409 }).Count -eq 5) "Expected one winner and five conflicts; got $($statuses -join ',')"
                    $after = Invoke-Api GET "$products/products/$productId/checkout"
                    Assert-Status $after 200
                    Assert-That ($after.Data.version -eq ($v + 1) -and $after.Data.stock -eq $accepted[0].stock) 'Stock/version did not match the single successful update'
                    $stale = Invoke-Api PUT "$products/products/$productId" @{stock=99;expectedVersion=$v} $script:adminToken
                    Assert-Status $stale 409
                    $final = Invoke-Api GET "$products/products/$productId/checkout"
                    Assert-Status $final 200
                    Assert-That ($final.Data.version -eq $after.Data.version -and $final.Data.stock -eq $after.Data.stock) 'Stale update changed state'
                    $replicas = @($upstreams | Sort-Object -Unique).Count
                    if ($ViaGateway) { Assert-That ($replicas -ge 2) "Expected contention across replicas, observed $replicas" }
                    "1 HTTP 200, 5 HTTP 409; version $v -> $($after.Data.version); $replicas upstreams; stale retry rejected"
                }
                if ($VerifyInventory) {
                    Run-Test 'Transactional inventory and idempotent internal operations' {
                        Assert-That $script:demoReady 'Demo safety preflight must pass'
                        $otherSlug = "baseline-inventory-$([guid]::NewGuid().ToString('N'))"
                        $other = Invoke-Api POST "$products/products" @{name="ZZZ Inventory Fixture $otherSlug";slug=$otherSlug;description='Synthetic inventory fixture';price=12.50;stock=0;featured=$false;categoryId=$script:sample.category.id} $script:adminToken
                        Assert-Status $other 201
                        $script:inventoryFixture = $other.Data
                        $ids = @($productId, $other.Data.id) | Sort-Object
                        $script:inventoryTestId = $ids[0]
                        for ($n=0; $n -lt 2; $n++) {
                            $id = $ids[$n]
                            $fresh = Invoke-Api GET "$products/products/$id/checkout"
                            Assert-Status $fresh 200
                            $stock = if ($n -eq 0) { 2 } else { 0 }
                            $edit = Invoke-Api PUT "$products/products/$id" @{stock=$stock;expectedVersion=$fresh.Data.version} $script:adminToken
                            Assert-Status $edit 200
                        }
                        $probe = Get-Content -Raw .\scripts\phase7-inventory-probe.cjs | docker compose exec -T order-service node - $ids[0] $ids[1]
                        Assert-That ($LASTEXITCODE -eq 0) "Internal inventory probe failed: $($probe -join '; ')"
                        $probe -join '; '
                    }
                    Run-Test 'Concurrent demo checkout cannot oversell' {
                        Assert-That ($script:demoReady -and $script:inventoryTestId) 'Inventory fixture or demo preflight missing'
                        $id = $script:inventoryTestId
                        $fresh = Invoke-Api GET "$products/products/$id/checkout"
                        Assert-Status $fresh 200
                        Assert-That ($fresh.Data.stock -eq 2) 'Expected two units of synthetic inventory'
                        $body = ConvertTo-Json @{items=@(@{productId=$id;name=$fresh.Data.name;price=$fresh.Data.price;quantity=1});shippingAddress=$address;paymentMethod='demo'} -Depth 8 -Compress
                        Add-Type -AssemblyName System.Net.Http
                        $handler = New-Object System.Net.Http.HttpClientHandler
                        $handler.UseProxy = $false
                        $handler.MaxConnectionsPerServer = 6
                        $client = New-Object System.Net.Http.HttpClient($handler)
                        $client.Timeout = [TimeSpan]::FromSeconds(30)
                        $client.DefaultRequestHeaders.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $script:access)
                        $pending = @()
                        $statuses = @()
                        $script:inventoryOrders = @()
                        try {
                            foreach ($n in 1..6) {
                                $content = New-Object System.Net.Http.StringContent($body, [Text.Encoding]::UTF8, 'application/json')
                                $pending += @{Content=$content;Task=$client.PostAsync("$orders/orders", $content)}
                            }
                            foreach ($item in $pending) {
                                $response = $item.Task.GetAwaiter().GetResult()
                                try {
                                    $statuses += [int]$response.StatusCode
                                    if ([int]$response.StatusCode -eq 201) {
                                        $result = ConvertFrom-Json ($response.Content.ReadAsStringAsync().GetAwaiter().GetResult())
                                        $script:inventoryOrders += $result.order.id
                                        Assert-That ($result.order.inventoryReserved -and !$result.order.paidAt) 'Expected unpaid allocated order'
                                    }
                                } finally { $response.Dispose() }
                            }
                        } finally {
                            foreach ($item in $pending) { $item.Content.Dispose() }
                            $client.Dispose()
                        }
                        Assert-That ($script:inventoryOrders.Count -eq 2 -and @($statuses | Where-Object { $_ -eq 409 }).Count -eq 4) "Expected two orders and four conflicts; actual $($statuses -join ',')"
                        $remaining = Invoke-Api GET "$products/products/$id/checkout"
                        Assert-Status $remaining 200
                        Assert-That ($remaining.Data.stock -eq 0 -and $remaining.Data.version -eq ($fresh.Data.version + 2)) 'Inventory balance or version incorrect'
                        $list = Invoke-Api GET "$orders/orders?limit=100" $null $script:access
                        Assert-Status $list 200
                        $forProduct = @($list.Data.orders | Where-Object { $id -in $_.items.productId })
                        Assert-That ($forProduct.Count -eq 2) 'Expected exactly two persisted orders for synthetic product'
                        '6 simultaneous orders for 2 units: 2 HTTP 201, 4 HTTP 409; stock=0; exactly 2 persisted orders'
                    }
                    Run-Test 'Cancellation restores inventory exactly once' {
                        Assert-That ($script:inventoryOrders.Count -eq 2) 'Expected two successful orders'
                        $id = $script:inventoryTestId
                        $before = Invoke-Api GET "$products/products/$id/checkout"
                        Assert-Status $before 200
                        foreach ($orderId in $script:inventoryOrders) {
                            foreach ($attempt in 1..2) {
                                $cancelled = Invoke-Api PUT "$orders/orders/$orderId/status" @{status='cancelled'} $script:adminToken
                                Assert-Status $cancelled 200
                                Assert-That ($cancelled.Data.status -eq 'cancelled') 'Order not cancelled'
                            }
                        }
                        $after = Invoke-Api GET "$products/products/$id/checkout"
                        Assert-Status $after 200
                        Assert-That ($after.Data.stock -eq 2 -and $after.Data.version -eq ($before.Data.version + 2)) 'Duplicate cancellation changed stock more than once'
                        'Two cancelled orders restored exactly 2 units despite repeated cancellation'
                    }
                    Run-Test 'Inventory allocation is not a public route' {
                        $r = Invoke-Api POST "$products/reservations/$([guid]::NewGuid())" @{items=@()} $script:access
                        Assert-Status $r 404
                        'HTTP 404'
                    }
                }
            }
            if ($script:demoOrder) {
                Run-Test 'Admin order fulfillment without payment' {
                    $id = $script:demoOrder.id
                    $invalid = Invoke-Api PUT "$orders/orders/$id/status" @{status='delivered'} $script:adminToken
                    Assert-Status $invalid 400
                    foreach ($status in @('confirmed','processing','shipped','delivered')) {
                        $r = Invoke-Api PUT "$orders/orders/$id/status" @{status=$status} $script:adminToken
                        Assert-Status $r 200
                        Assert-That ($r.Data.status -eq $status -and !$r.Data.paidAt) 'Fulfillment state or unpaid status incorrect'
                    }
                    $tracking = Invoke-Api GET "$orders/orders/$id/tracking" $null $script:access
                    Assert-Status $tracking 200
                    Assert-That ($tracking.Data.status -eq 'delivered' -and $tracking.Data.trackingNumber) 'Tracking state not updated'
                    'Invalid transition rejected; demo order delivered and still unpaid'
                }
            } else { Record-Skip 'Admin order fulfillment without payment' 'Demo order not available' }
        } else { Record-Skip 'Admin product checks' 'Admin setup or product category unavailable' }
    } finally {
        if ($script:inventoryFixture -and $script:adminToken) {
            Run-Test 'Retain second inventory fixture out of stock' {
                $id = $script:inventoryFixture.id
                $fresh = Invoke-Api GET "$products/products/$id/checkout"
                Assert-Status $fresh 200
                $r = Invoke-Api PUT "$products/products/$id" @{stock=0;featured=$false;expectedVersion=$fresh.Data.version} $script:adminToken
                Assert-Status $r 200
                Assert-That ($r.Data.stock -eq 0) 'Inventory fixture cleanup failed'
                'Fixture retained, not purchasable'
            }
        }
        if ($script:adminProduct -and $script:adminToken) {
            Run-Test 'Leave synthetic product out of stock' {
                $id = $script:adminProduct.id
                $fresh = Invoke-Api GET "$products/products/$id/checkout"
                Assert-Status $fresh 200
                $r = Invoke-Api PUT "$products/products/$id" @{stock=0;featured=$false;expectedVersion=$fresh.Data.version} $script:adminToken
                Assert-Status $r 200
                Assert-That ($r.Data.stock -eq 0 -and !$r.Data.featured) 'Fixture cleanup failed'
                'Fixture retained, not purchasable'
            }
        }
        if ($script:adminId) {
            Run-Test 'Revoke synthetic admin role' {
                Set-TestAdminRole $script:adminId $adminEmail 'USER'
                'Role demoted and refresh token revoked'
            }
        }
        $script:adminToken = $null
    }
}

Write-Host '=== Phase 1 functional API results ==='
$results | Format-Table -AutoSize -Wrap | Out-Host
if (@($results | Where-Object { $_.Status -in @('FAIL','BLOCKED') }).Count) { exit 1 }
exit 0
