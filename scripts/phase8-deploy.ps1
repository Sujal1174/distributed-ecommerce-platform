# Local Docker Desktop only. No Compose volume or Kubernetes PVC is removed.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'

function Invoke-Kube {
    & kubectl --context docker-desktop @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed (exit $LASTEXITCODE)" }
}
function New-LocalSecret { [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N') }

try {
    $node = Invoke-Kube get node docker-desktop -o json | ConvertFrom-Json
    if (!($node.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' })) {
        throw 'Docker Desktop Kubernetes node is not Ready'
    }
    $running = @(docker compose ps --status running -q)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect Docker Compose' }
    if ($running.Count) { throw 'Pause the Compose stack with docker compose stop before deploying Kubernetes (data is retained).' }

    Write-Host '=== Verify existing local application images ==='
    foreach ($name in @('auth-service','product-service','order-service','notification-service','frontend')) {
        docker image inspect "ecommerce-microservices-${name}:latest" --format '{{.Id}}' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Missing local image: ecommerce-microservices-${name}:latest; build it with Docker Compose first." }
    }
    Invoke-Kube apply -f k8s/namespace.yaml
    $existing = Invoke-Kube -n $ns get secret ecommerce-secrets --ignore-not-found -o name
    if (!$existing) {
        $pg = New-LocalSecret
        $mongo = New-LocalSecret
        $rabbit = New-LocalSecret
        $jwt = New-LocalSecret
        $refresh = New-LocalSecret
        $inventory = New-LocalSecret
        Invoke-Kube -n $ns create secret generic ecommerce-secrets `
            "--from-literal=POSTGRES_PASSWORD=$pg" `
            "--from-literal=MONGO_INITDB_ROOT_PASSWORD=$mongo" `
            "--from-literal=RABBITMQ_DEFAULT_PASS=$rabbit" `
            "--from-literal=AUTH_DATABASE_URL=postgresql://ecommerce:${pg}@postgres:5432/ecommerce_auth" `
            "--from-literal=PRODUCT_DATABASE_URL=postgresql://ecommerce:${pg}@postgres:5432/ecommerce_products" `
            "--from-literal=ORDER_DATABASE_URL=postgresql://ecommerce:${pg}@postgres:5432/ecommerce_orders" `
            "--from-literal=MONGODB_URI=mongodb://ecommerce:${mongo}@mongodb:27017/ecommerce?authSource=admin" `
            "--from-literal=RABBITMQ_URL=amqp://ecommerce:${rabbit}@rabbitmq:5672" `
            "--from-literal=JWT_SECRET=$jwt" "--from-literal=JWT_REFRESH_SECRET=$refresh" `
            "--from-literal=INVENTORY_INTERNAL_TOKEN=$inventory"
    } else {
        Write-Host 'Reusing existing Kubernetes Secret so persistent database credentials do not change.'
    }

    Write-Host '=== Deploy isolated infrastructure (allow several minutes) ==='
    Invoke-Kube -n $ns apply -f k8s/infrastructure.yaml
    foreach ($name in @('postgres','mongodb','redis','rabbitmq','mailhog')) {
        Invoke-Kube -n $ns rollout status "deployment/$name" --timeout=300s
    }
    Write-Host '=== Initialize service schemas (one Job per database) ==='
    Invoke-Kube -n $ns apply -f k8s/schema-jobs.yaml
    Invoke-Kube -n $ns wait --for=condition=complete job/auth-schema job/product-schema job/order-schema --timeout=300s
    Write-Host '=== Seed Kubernetes catalog once ==='
    Invoke-Kube -n $ns apply -f k8s/seed-job.yaml
    Invoke-Kube -n $ns wait --for=condition=complete job/product-seed --timeout=300s

    Write-Host '=== Deploy applications and gateway ==='
    Invoke-Kube apply -k k8s/apps
    foreach ($name in @('auth-service','product-service','order-service','notification-service','frontend','api-gateway')) {
        Invoke-Kube -n $ns rollout status "deployment/$name" --timeout=300s
    }
    # Quote the comma-separated types; otherwise PowerShell expands them into
    # separate arguments when calling the wrapper function.
    Invoke-Kube -n $ns get 'pods,svc,pvc,jobs' -o wide
    Write-Host 'PASS: core Kubernetes deployments and schema/seed Jobs ready'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    kubectl --context docker-desktop -n $ns get pods,pvc,jobs
    exit 1
}
