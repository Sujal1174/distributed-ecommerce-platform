# Docker Desktop local only. No application data is changed.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$job = $null
function Cluster {
    & kubectl --context docker-desktop @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
function Get-HpaState {
    $h = Kube get hpa product-service -o json | ConvertFrom-Json
    $d = Kube get deployment product-service -o json | ConvertFrom-Json
    $metric = $h.status.currentMetrics | Where-Object { $_.type -eq 'Resource' -and $_.resource.name -eq 'cpu' } | Select-Object -First 1
    [pscustomobject]@{
        CPU = $metric.resource.current.averageUtilization
        Desired = [int]$h.status.desiredReplicas
        Current = [int]$h.status.currentReplicas
        Ready = [int]$d.status.readyReplicas
        Requested = [int]$d.spec.replicas
    }
}
function Print-State($State) {
    $cpu = if ($null -eq $State.CPU) { 'unknown' } else { "$($State.CPU)%" }
    Write-Host "$(Get-Date -Format HH:mm:ss) CPU=$cpu (target 50%); desired=$($State.Desired); current=$($State.Current); ready=$($State.Ready)"
}
try {
    $node = Cluster get node docker-desktop -o json | ConvertFrom-Json
    if (!($node.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' })) {
        throw 'Docker Desktop local node not Ready'
    }
    Write-Host '=== Ensure resource metrics API (allow up to 3 minutes) ==='
    $metricsApi = Cluster get apiservice v1beta1.metrics.k8s.io --ignore-not-found -o name
    if (!$metricsApi) {
        Cluster apply -f 'https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.8.1/components.yaml'
    }
    # Only patch this known version on Docker Desktop, where the local kubelet
    # serving certificate may not be trusted by Metrics Server.
    $msJson = Cluster -n kube-system get deployment metrics-server --ignore-not-found -o json
    if ($msJson) {
        $ms = $msJson | ConvertFrom-Json
        $container = $ms.spec.template.spec.containers[0]
        if ($container.image -eq 'registry.k8s.io/metrics-server/metrics-server:v0.8.1' -and '--kubelet-insecure-tls' -notin $container.args) {
            Cluster -n kube-system patch deployment metrics-server --type=json --patch-file k8s/metrics-server-local-patch.json
        }
    }
    Cluster wait --for=condition=Available apiservice/v1beta1.metrics.k8s.io --timeout=180s
    Write-Host '=== Configure CPU-based HPA: 3-5 replicas, target 50% ==='
    Kube apply -f k8s/hpa.yaml
    $deadline = (Get-Date).AddSeconds(150)
    $state = $null
    do {
        $state = Get-HpaState
        Print-State $state
        if ($null -ne $state.CPU -and $state.Ready -eq 3 -and $state.Desired -eq 3 -and $state.Requested -eq 3) { break }
        Start-Sleep -Seconds 10
    } until ((Get-Date) -ge $deadline)
    if ($null -eq $state.CPU -or $state.Ready -ne 3 -or $state.Desired -ne 3 -or $state.Requested -ne 3) {
        throw 'HPA did not reach three replicas with available CPU metrics at baseline'
    }
    Kube top pods -l app=product-service
    Write-Host 'PASS: CPU metrics available; HPA started at minimum 3 replicas'

    $manifest = kubectl --context docker-desktop -n $ns create configmap hpa-load-script --from-file=load.js=k8s/hpa-load.js --dry-run=client -o yaml
    if ($LASTEXITCODE -ne 0) { throw 'Cannot generate load-test ConfigMap' }
    $manifest | kubectl --context docker-desktop -n $ns apply -f -
    if ($LASTEXITCODE -ne 0) { throw 'Cannot apply load-test ConfigMap' }
    Write-Host '=== Start bounded 120-second catalog load; observe autoscaling ==='
    $job = Kube create -f k8s/hpa-load-job.yaml -o name
    Write-Host "Load Job: $job"
    $maxDesired = 3
    $maxReady = 3
    $peakCPU = 0
    $deadline = (Get-Date).AddSeconds(250)
    $finished = $false
    do {
        $state = Get-HpaState
        Print-State $state
        $maxDesired = [Math]::Max($maxDesired,$state.Desired)
        $maxReady = [Math]::Max($maxReady,$state.Ready)
        if ($null -ne $state.CPU) { $peakCPU = [Math]::Max($peakCPU,[int]$state.CPU) }
        $j = Kube get $job -o json | ConvertFrom-Json
        if ($j.status.conditions | Where-Object { $_.type -eq 'Failed' -and $_.status -eq 'True' }) {
            throw 'Bounded k6 load Job failed'
        }
        $finished = [bool]($j.status.conditions | Where-Object { $_.type -eq 'Complete' -and $_.status -eq 'True' })
        if (!$finished) { Start-Sleep -Seconds 5 }
    } until ($finished -or (Get-Date) -ge $deadline)
    if (!$finished) { throw 'Load Job did not finish within its bounded timeout' }
    Kube logs $job
    Write-Host "Observed peak CPU utilization: $peakCPU%; maximum desired replicas: $maxDesired; maximum ready replicas: $maxReady"
    if ($maxDesired -le 3 -or $maxReady -le 3) { throw 'HPA did not automatically add a ready replica during the load trial' }
    Write-Host "PASS: HPA autonomously increased product replicas from 3 to $maxReady"

    Write-Host '=== Wait for automatic scale-down (up to 3 minutes) ==='
    $deadline = (Get-Date).AddSeconds(180)
    do {
        $state = Get-HpaState
        Print-State $state
        if ($state.Ready -eq 3 -and $state.Desired -eq 3 -and $state.Requested -eq 3) { break }
        Start-Sleep -Seconds 10
    } until ((Get-Date) -ge $deadline)
    if ($state.Ready -ne 3 -or $state.Desired -ne 3 -or $state.Requested -ne 3) { throw 'HPA did not return to 3 replicas within the local test window' }
    Kube get hpa product-service
    Kube describe hpa product-service
    Kube get pods -l app=product-service -o wide
    Write-Host 'PASS: HPA automatically returned to 3 ready product replicas after load ended'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    if ($job) { kubectl --context docker-desktop -n $ns logs $job --tail=30 }
    kubectl --context docker-desktop -n $ns get hpa
    kubectl --context docker-desktop -n kube-system get pods -l k8s-app=metrics-server
    exit 1
}
