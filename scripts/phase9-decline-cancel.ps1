# Synthetic order only; uses existing Ingress and Stripe CLI listener.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$base = 'http://127.0.0.1:8080/api'
$orderId = $null
$token = $null
$done = $false
function Check([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
    Write-Host "PASS: $Message"
}
function Api($Method, $Url, $Expected, $Body = $null, $Jwt = '') {
    $params = @{Method=$Method;Uri=$Url;UseBasicParsing=$true;TimeoutSec=45;ErrorAction='Stop'}
    if ($null -ne $Body) { $params.ContentType='application/json'; $params.Body=ConvertTo-Json -InputObject $Body -Depth 8 -Compress }
    if ($Jwt) { $params.Headers=@{Authorization="Bearer $Jwt"} }
    try { $r=Invoke-WebRequest @params; $status=[int]$r.StatusCode }
    catch { if (!$_.Exception.Response) { throw }; $status=[int]$_.Exception.Response.StatusCode; $r=$null }
    if ($status -ne $Expected) { throw "$Method $Url expected $Expected, got $status" }
    if ($r -and $r.Content) { return (ConvertFrom-Json $r.Content) }
}
function New-TestToken {
    $email="stripe-negative-$([guid]::NewGuid().ToString('N'))@example.com"
    $password="Demo-$([guid]::NewGuid().ToString('N'))!"
    $null=Api POST "$base/auth/register" 201 @{name='Stripe negative test';email=$email;password=$password}
    $login=Api POST "$base/auth/login" 200 @{email=$email;password=$password}
    return $login.accessToken
}
try {
    $config=Api GET "$base/order/checkout/config" 200
    Check ($config.mode -eq 'stripe') 'Stripe test mode active through loopback Ingress'
    & kubectl --context docker-desktop -n $ns exec deployment/notification-service -- node -e "process.exit(process.env.EMAIL_TRANSPORT === 'smtp' && process.env.SMTP_HOST === 'mailhog' ? 0 : 1)"
    if ($LASTEXITCODE -ne 0) { throw 'MailHog transport preflight failed' }
    $token=New-TestToken
    $other=New-TestToken
    $list=Api GET "$base/catalog/products?page=1&limit=12" 200
    $p=$list.products | Where-Object stock -ge 1 | Select-Object -First 1
    if (!$p) { throw 'No stocked product found' }
    $before=Api GET "$base/catalog/products/$($p.id)/checkout" 200
    $created=Api POST "$base/order/orders" 201 @{items=@(@{productId=$before.id;name=$before.name;price=$before.price;quantity=1});shippingAddress=@{street='Test Street';city='Test City';state='CA';zip='90210';country='US'};paymentMethod='stripe'} $token
    $orderId=$created.order.id
    Write-Host "Synthetic order: $orderId"
    Check ($created.order.status -eq 'pending' -and !$created.order.paidAt -and $created.order.checkoutSessionId -like 'cs_test_*') 'New order pending with test Checkout Session'
    $allocated=Api GET "$base/catalog/products/$($p.id)/checkout" 200
    Check ($allocated.stock -eq ($before.stock-1) -and $allocated.version -eq ($before.version+1)) 'One unit reserved exactly once'
    $null=Api POST "$base/order/orders/$orderId/payment" 403 @{} $other
    $null=Api POST "$base/order/orders/$orderId/payment/cancel" 403 @{} $other
    Check $true 'Other authenticated user cannot resume or cancel payment'
    $resumed=Api POST "$base/order/orders/$orderId/payment" 200 @{} $token
    Check ($resumed.checkoutUrl -eq $created.checkoutUrl -and $resumed.checkoutUrl.StartsWith('https://checkout.stripe.com/')) 'Owner resume returns the same test Checkout URL'
    Write-Host '=== Browser: use decline card 4000 0000 0000 0002, expiry 12/34, CVC 123 ==='
    Write-Host 'Click Pay, wait for decline, then return here. Do not retry with a successful card.'
    Start-Process -FilePath $resumed.checkoutUrl
    $null=Read-Host 'Press Enter after the hosted page reports the card was declined'
    $declineProbe=@'
const { PrismaClient }=require('@prisma/client');
const {stripe,matchesOrder}=require('./dist/utils/stripeCheckout');
const db=new PrismaClient(); const id=process.argv[2];
(async()=>{
  const o=await db.order.findUnique({where:{id}});
  if(!stripe||!o||o.status!=='pending'||o.paidAt||!/@example\.com$/i.test(o.customerEmail||'')) throw Error('Expected unpaid synthetic pending order');
  const session=await stripe.checkout.sessions.retrieve(o.checkoutSessionId);
  if(!matchesOrder(session,o)||session.status!=='open'||session.payment_status!=='unpaid') throw Error('Checkout is no longer open and unpaid');
  const until=Date.now()+30000;
  do {
    const events=await stripe.events.list({type:'payment_intent.payment_failed',created:{gte:Math.floor(o.createdAt.getTime()/1000)-5},limit:100});
    const hit=events.data.find(e=>e.livemode===false&&e.data.object.metadata?.orderId===id&&e.data.object.amount_received===0&&e.data.object.last_payment_error?.code==='card_declined');
    if(hit){console.log('PASS: provider payment_intent.payment_failed event confirms test card decline and zero received');return;}
    await new Promise(r=>setTimeout(r,3000));
  }while(Date.now()<until);
  throw Error('No matching Stripe decline event found');
})().catch(e=>{console.error(e.type?'Stripe lookup failed':e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $declineProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/order-service -- node - $orderId
    if ($LASTEXITCODE -ne 0) { throw 'Decline verification failed' }
    $still=Api GET "$base/catalog/products/$($p.id)/checkout" 200
    Check ($still.stock -eq $allocated.stock -and $still.version -eq $allocated.version) 'Decline retains reservation until cancellation'
    $cancelled=Api POST "$base/order/orders/$orderId/payment/cancel" 200 @{} $token
    Check ($cancelled.status -eq 'cancelled' -and !$cancelled.paidAt) 'Unpaid order explicitly cancelled'
    $released=Api GET "$base/catalog/products/$($p.id)/checkout" 200
    Check ($released.stock -eq $before.stock -and $released.version -eq ($before.version+2)) 'Stock restored and version incremented once on release'
    $null=Api POST "$base/order/orders/$orderId/payment/cancel" 200 @{} $token
    Start-Sleep -Seconds 5
    $again=Api GET "$base/catalog/products/$($p.id)/checkout" 200
    Check ($again.stock -eq $released.stock -and $again.version -eq $released.version) 'Repeated cancellation does not restore stock twice'
    $null=Api POST "$base/order/orders/$orderId/payment" 409 @{} $token
    Check $true 'Cancelled order cannot resume payment'
    $expiredProbe=@'
const {PrismaClient}=require('@prisma/client');const {stripe,matchesOrder}=require('./dist/utils/stripeCheckout');const db=new PrismaClient();
(async()=>{const o=await db.order.findUnique({where:{id:process.argv[2]}});if(!stripe||!o||o.status!=='cancelled'||o.paidAt)throw Error('Expected cancelled unpaid order');const s=await stripe.checkout.sessions.retrieve(o.checkoutSessionId);if(!matchesOrder(s,o)||s.status!=='expired'||s.payment_status!=='unpaid')throw Error('Provider session is not expired and unpaid');console.log('PASS: Stripe Checkout Session expired and unpaid');})().catch(e=>{console.error(e.type?'Stripe lookup failed':e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $expiredProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/order-service -- node - $orderId
    if ($LASTEXITCODE -ne 0) { throw 'Provider expiration verification failed' }
    $reservationProbe=@'
const {PrismaClient}=require('@prisma/client');const db=new PrismaClient();(async()=>{const r=await db.inventoryReservation.findUnique({where:{orderId:process.argv[2]}});if(!r||r.state!=='released')throw Error('Expected released reservation');console.log('PASS: inventory reservation persisted as released');})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $reservationProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/product-service -- node - $orderId
    if ($LASTEXITCODE -ne 0) { throw 'Reservation verification failed' }
    $done=$true
    Write-Host 'PASS: decline, ownership, resume, cancellation and inventory restoration verified'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if (!$done -and $orderId -and $token) {
        try { $null=Api POST "$base/order/orders/$orderId/payment/cancel" 200 @{} $token; Write-Host 'Synthetic unpaid order cancelled during cleanup' }
        catch { Write-Host "Cleanup not confirmed; inspect synthetic order $orderId (do not create another blindly)" }
    }
}
