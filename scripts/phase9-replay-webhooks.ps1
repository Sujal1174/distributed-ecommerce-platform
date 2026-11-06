# Local, controlled replay of existing genuine sandbox events. No new payments.
param([Parameter(Mandatory=$true)][guid]$PaidOrderId, [Parameter(Mandatory=$true)][guid]$CancelledOrderId)
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$paid = $PaidOrderId.ToString()
$cancelled = $CancelledOrderId.ToString()
$inventoryProbe = @'
const {PrismaClient}=require('@prisma/client');
const db=new PrismaClient();
(async()=>{
  const ids=process.argv.slice(2);
  const rows=await db.inventoryReservation.findMany({where:{orderId:{in:ids}},orderBy:{orderId:'asc'},include:{items:{orderBy:{productId:'asc'},include:{product:{select:{id:true,stock:true,version:true}}}}}});
  if(rows.length!==2||rows.find(r=>r.orderId===ids[0])?.state!=='reserved'||rows.find(r=>r.orderId===ids[1])?.state!=='released')throw Error('Expected paid retained and cancelled released reservations');
  console.log(JSON.stringify(rows));
})().catch(e=>{console.error('Inventory snapshot failed');process.exitCode=1}).finally(()=>db.$disconnect());
'@
function InventorySnapshot {
    $out = $inventoryProbe | & kubectl --context docker-desktop -n $ns exec -i deployment/product-service -- node - $paid $cancelled
    if ($LASTEXITCODE -ne 0) { throw 'Inventory snapshot failed' }
    return ($out -join '')
}
try {
    if ($paid -eq $cancelled) { throw 'Use two distinct synthetic order IDs' }
    $before = InventorySnapshot
    Write-Host 'PASS: baseline paid allocation retained and cancelled allocation released'
    $replay = @'
const {PrismaClient}=require('@prisma/client');
const {stripe,webhookSecret,matchesOrder}=require('./dist/utils/stripeCheckout');
const db=new PrismaClient();
const [paidId,cancelId]=process.argv.slice(2);
const check=(ok,message)=>{if(!ok)throw Error(message)};
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function getOrder(id){
  const o=await db.order.findUnique({where:{id}});
  check(o&&o.paymentMethod==='stripe'&&/@example\.com$/i.test(o.customerEmail||'')&&o.checkoutSessionId,'Expected existing synthetic Stripe order');
  return o;
}
async function countMail(o){
  const r=await fetch('http://mailhog:8025/api/v2/search?kind=to&query='+encodeURIComponent(o.customerEmail)+'&limit=100',{signal:AbortSignal.timeout(5000)});
  check(r.ok,'MailHog query failed');
  const data=await r.json();
  return (data.items||[]).filter(m=>(m.Content.Headers.Subject||[]).join(' ').includes('Payment Confirmed - #'+o.id)).length;
}
async function findEvent(o,type){
  const events=await stripe.events.list({type,created:{gte:Math.floor(o.createdAt.getTime()/1000)-5},limit:100});
  const event=events.data.find(e=>e.livemode===false&&e.data.object.id===o.checkoutSessionId&&e.data.object.metadata?.orderId===o.id);
  check(event,'Genuine matching sandbox event not found: '+type);
  const session=await stripe.checkout.sessions.retrieve(o.checkoutSessionId);
  check(matchesOrder(session,o),'Provider session mismatch');
  check(type==='checkout.session.completed' ? session.status==='complete'&&session.payment_status==='paid'&&session.payment_intent===o.paymentIntentId : session.status==='expired'&&session.payment_status==='unpaid','Unexpected provider session state');
  return event;
}
async function replay(event){
  const payload=JSON.stringify(event);
  const signature=stripe.webhooks.generateTestHeaderString({payload,secret:webhookSecret});
  const response=await fetch('http://api-gateway/api/order/webhook/stripe',{method:'POST',headers:{'Content-Type':'application/json','Stripe-Signature':signature},body:payload,signal:AbortSignal.timeout(45000)});
  check(response.status===200,'Replay HTTP status '+response.status);
  const ack=await response.json();
  check(ack.received===true,'Missing replay acknowledgment');
}
(async()=>{
  check(stripe&&webhookSecret,'Stripe sandbox is not configured');
  const paid=await getOrder(paidId),cancelled=await getOrder(cancelId);
  check(paid.status==='confirmed'&&paid.paidAt&&cancelled.status==='cancelled'&&!cancelled.paidAt,'Orders not in expected terminal payment states');
  check(await countMail(paid)===1&&await countMail(cancelled)===0,'Unexpected baseline payment confirmation email count');
  const completed=await findEvent(paid,'checkout.session.completed');
  const expired=await findEvent(cancelled,'checkout.session.expired');
  for(let i=0;i<2;i++){await replay(completed);await replay(expired);}
  console.log('PASS: 2 completed and 2 expired event replays acknowledged by Nginx/order-service');
  console.log('=== Observe notification side effects for 60 seconds ===');
  for(let i=0;i<12;i++){
    await sleep(5000);
    check(await countMail(paid)===1&&await countMail(cancelled)===0,'Unexpected payment confirmation email after replay');
  }
  const paidAfter=await getOrder(paidId),cancelAfter=await getOrder(cancelId);
  check(JSON.stringify(paid)===JSON.stringify(paidAfter)&&JSON.stringify(cancelled)===JSON.stringify(cancelAfter),'Order fields changed on duplicate event');
  console.log('PASS: paid/cancelled order fields and original paidAt unchanged');
  console.log('PASS: no additional payment confirmation emails observed in 60-second window');
})().catch(e=>{console.error(e.type?'Stripe provider lookup/signing failed':e.message);process.exitCode=1}).finally(()=>db.$disconnect());
'@
    $replay | & kubectl --context docker-desktop -n $ns exec -i deployment/order-service -- node - $paid $cancelled
    if ($LASTEXITCODE -ne 0) { throw 'Webhook replay verification failed' }
    $after = InventorySnapshot
    if ($before -cne $after) { throw 'Inventory reservation/stock/version snapshot changed after replay' }
    Write-Host 'PASS: both inventory reservations and all involved product stock/version values unchanged'
    Write-Host 'PASS: controlled duplicate webhook verification completed'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
