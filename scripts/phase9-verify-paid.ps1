# Read-only verification of a synthetic order placed via the storefront.
param([string]$OrderId)
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
try {
    if (!$OrderId) { $OrderId = Read-Host 'Order ID (full UUID from the returned order page URL)' }
    if ($OrderId -notmatch '^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$') { throw 'Enter only the full order UUID, not a Checkout URL' }
    $orderProbe = @'
const { PrismaClient } = require('@prisma/client');
const { stripe, matchesOrder } = require('./dist/utils/stripeCheckout');
const db = new PrismaClient();
const id = process.argv[2];
const check = (ok, message) => { if (!ok) throw new Error(message); };
(async () => {
  const order = await db.order.findUnique({where:{id},include:{items:true}});
  check(order && /@example\.com$/i.test(order.customerEmail || ''), 'Expected synthetic example.com order');
  check(order.paymentMethod === 'stripe' && order.status === 'confirmed' && order.paidAt && order.inventoryReserved, 'Order not yet confirmed and paid; check listener and retry');
  check(stripe && order.checkoutSessionId && order.paymentIntentId, 'Test session or payment intent unavailable');
  const session = await stripe.checkout.sessions.retrieve(order.checkoutSessionId);
  check(matchesOrder(session, order) && session.status === 'complete' && session.payment_status === 'paid' && session.payment_intent === order.paymentIntentId, 'Provider session not matching paid order');
  const intent = await stripe.paymentIntents.retrieve(order.paymentIntentId);
  check(intent.livemode === false && intent.status === 'succeeded' && intent.currency === 'usd' && intent.amount_received === Math.round(order.total*100) && intent.metadata.orderId === id, 'Payment intent/amount mismatch');
  console.log(JSON.stringify({items:order.items.map(i=>({productId:i.productId,quantity:i.quantity})),total:order.total,paidAt:order.paidAt}));
})().catch(e=>{console.error(e.type ? 'Stripe provider lookup failed' : e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $result = $orderProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/order-service -- node - $OrderId
    if ($LASTEXITCODE -ne 0) { throw 'Paid order/provider verification failed' }
    $paid = ($result -join '') | ConvertFrom-Json
    Write-Host "PASS: local order confirmed; Stripe test session and succeeded PaymentIntent match USD $($paid.total)"
    Write-Host "PASS: paidAt persisted ($($paid.paidAt))"

    $inventoryProbe = @'
const { PrismaClient } = require('@prisma/client');
const db = new PrismaClient();
(async()=>{
  const r=await db.inventoryReservation.findUnique({where:{orderId:process.argv[2]},include:{items:true}});
  if (!r || r.state!=='reserved') throw new Error('Expected retained inventory allocation');
  console.log(JSON.stringify(r.items.map(i=>({productId:i.productId,quantity:i.quantity}))));
})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $result = $inventoryProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/product-service -- node - $OrderId
    if ($LASTEXITCODE -ne 0) { throw 'Inventory reservation verification failed' }
    $reservation = @((($result -join '') | ConvertFrom-Json))
    $expected = @($paid.items | ForEach-Object { "$($_.productId):$($_.quantity)" } | Sort-Object)
    $actual = @($reservation | ForEach-Object { "$($_.productId):$($_.quantity)" } | Sort-Object)
    if (($expected -join ',') -ne ($actual -join ',')) { throw 'Reservation quantities do not match paid order' }
    Write-Host 'PASS: retained inventory reservation exactly matches order items'

    Write-Host '=== Wait for local payment confirmation email (up to 90 seconds) ==='
    $mailProbe = @'
const { PrismaClient } = require('@prisma/client');
const db = new PrismaClient();
(async()=>{
  const id=process.argv[2];
  const o=await db.order.findUnique({where:{id}});
  if(!o || !/@example\.com$/i.test(o.customerEmail||'')) throw new Error('Expected synthetic order');
  const until=Date.now()+90000;
  do {
    const url='http://mailhog:8025/api/v2/search?kind=to&query='+encodeURIComponent(o.customerEmail)+'&limit=100';
    const r=await fetch(url,{signal:AbortSignal.timeout(5000)});
    if(!r.ok) throw new Error('MailHog lookup failed');
    const data=await r.json();
    const matches=(data.items||[]).filter(m=>(m.Content.Headers.Subject||[]).join(' ').includes('Payment Confirmed - #'+id));
    if(matches.length){ if(matches.length!==1) throw new Error('Duplicate payment confirmation email observed'); console.log('PASS: one matching payment confirmation email found in MailHog'); return; }
    await new Promise(resolve=>setTimeout(resolve,2000));
  } while(Date.now()<until);
  throw new Error('Payment confirmation email not observed within 90 seconds');
})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $mailProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/order-service -- node - $OrderId
    if ($LASTEXITCODE -ne 0) { throw 'Notification verification failed' }
    Write-Host 'PASS: successful Stripe sandbox payment verified end-to-end'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
