# Local Kubernetes only. Preserve existing database data and demo checkout.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
try {
    $deployment = Kube get deployment order-service -o json | ConvertFrom-Json
    $mode = $deployment.spec.template.spec.containers[0].env | Where-Object name -eq 'CHECKOUT_MODE'
    if ($mode.value -ne 'demo') { throw 'Expected existing demo checkout mode. Stop before changing the active payment configuration.' }
    Write-Host '=== Build only order-service; allow several minutes ==='
    docker compose build order-service
    if ($LASTEXITCODE -ne 0) { throw 'Order image build failed' }
    docker run --rm --entrypoint node ecommerce-microservices-order-service:latest --test tests/stripe-checkout.test.cjs
    if ($LASTEXITCODE -ne 0) { throw 'Stripe validation unit tests failed' }
    Write-Host '=== Apply additive order schema (no force reset or accept-data-loss) ==='
    $job = Kube create -f k8s/stripe-order-schema-job.yaml -o name
    Kube wait --for=condition=complete $job --timeout=180s
    Kube logs $job
    Write-Host '=== Restart only order-service ==='
    Kube rollout restart deployment/order-service
    Kube rollout status deployment/order-service --timeout=180s
    Write-Host 'PASS: backend built, unit-tested, and deployed in demo mode'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    if ($job) { kubectl --context docker-desktop -n $ns logs $job --tail=35 }
    exit 1
}
