# Build only the two modified applications. Keep the Kubernetes demo mode.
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
    if ($mode.value -ne 'demo') { throw 'Expected existing demo checkout mode' }
    Write-Host '=== Build updated order service and storefront only ==='
    docker compose build order-service frontend
    if ($LASTEXITCODE -ne 0) { throw 'Application build failed' }
    docker run --rm --entrypoint node ecommerce-microservices-order-service:latest --test tests/stripe-checkout.test.cjs
    if ($LASTEXITCODE -ne 0) { throw 'Stripe validation unit tests failed' }
    foreach ($name in @('order-service','frontend')) {
        Kube rollout restart "deployment/$name"
        Kube rollout status "deployment/$name" --timeout=180s
    }
    Write-Host 'PASS: new storefront and payment cancellation endpoint deployed in demo mode'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
