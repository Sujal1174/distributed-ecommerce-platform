# Local catalog-only benchmark. Restore three cached replicas even on failure.
# Run from the repository root after building the Phase 5 product image and pulling k6.
param(
    [switch]$Pilot,
    [ValidateRange(10,60)][int]$DurationSeconds = 15,
    [ValidateRange(1,3)][int]$Repetitions = 2
)

$ErrorActionPreference = 'Stop'
$runName = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $(if ($Pilot) { 'pilot' } else { 'matrix' }) + '-' + ([guid]::NewGuid().ToString('N').Substring(0,6))
$outputDir = Join-Path (Join-Path $PSScriptRoot '..\benchmarks\results') $runName
$null = New-Item -ItemType Directory -Path $outputDir -Force
$results = New-Object 'System.Collections.Generic.List[object]'
$priorCache = $env:CATALOG_CACHE_ENABLED
$gatewayStarted = $false

function Wait-ProductReplicas([int]$Replicas, [string]$Mode) {
    $deadline = (Get-Date).AddSeconds(120)
    $expectedFlag = if ($Mode -eq 'warm') { 'true' } else { 'false' }
    do {
        $ids = @(docker compose ps -q product-service | Where-Object { $_ })
        if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect product replicas' }
        $ready = 0
        foreach ($id in $ids) {
            $health = docker inspect --format '{{.State.Health.Status}}' $id
            if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect product health' }
            $flag = @((docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' $id) | Where-Object { $_ -eq "CATALOG_CACHE_ENABLED=$expectedFlag" })
            if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect product cache mode' }
            if ($health -eq 'healthy' -and $flag.Count -eq 1) { $ready++ }
        }
        if ($ids.Count -eq $Replicas -and $ready -eq $Replicas) { Start-Sleep -Seconds 7; return }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "Expected $Replicas healthy replicas in $Mode mode; found $ready ready"
}

function Set-BenchmarkConfiguration([int]$Replicas, [string]$Mode) {
    $env:CATALOG_CACHE_ENABLED = if ($Mode -eq 'warm') { 'true' } else { 'false' }
    Write-Host "`n=== Configure $Replicas product replica(s), mode=$Mode ==="
    docker compose up -d --no-deps --no-build --pull never --scale "product-service=$Replicas" product-service | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Product scaling/configuration failed' }
    Wait-ProductReplicas $Replicas $Mode
}

function Invoke-Benchmark([int]$Replicas, [string]$Mode, [int]$Vus, [int]$Seconds, [int]$Round) {
    $name = "r${Round}_${Replicas}rep_${Mode}_${Vus}vu"
    $file = Join-Path $outputDir "$name.json"
    Write-Host "`n=== k6 $name ($Seconds seconds) ==="
    docker compose --profile benchmark run --rm -T --no-deps -e "BENCH_LABEL=$name" -e "BENCH_REPLICAS=$Replicas" -e "CACHE_MODE=$Mode" -e "BENCH_VUS=$Vus" -e "BENCH_SECONDS=$Seconds" -e "BENCH_RESULT_FILE=/results/$runName/$name.json" k6 run /benchmarks/catalog.js | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "k6 failed for $name" }
    if (!(Test-Path -LiteralPath $file)) { throw "Missing summary JSON: $file" }
    $r = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    if ($r.label -ne $name -or $r.replicas -ne $Replicas -or $r.cache_mode -ne $Mode -or $r.vus -ne $Vus -or $r.attempts -lt 1) { throw "Invalid summary for $name" }
    $results.Add($r)
    $results | Export-Csv -LiteralPath (Join-Path $outputDir 'summary.csv') -NoTypeInformation -Encoding UTF8
    if ($r.http_429 -gt 0 -or $r.unexpected_cache -gt 0) { throw "Invalid benchmark configuration: unexpected 429 or cache mode in $name" }
    if ($Pilot -and ($r.errors -ne 0 -or ($Mode -eq 'warm' -and $r.cache_hit_pct -lt 95))) { throw "Pilot failed response/cache checks for $name" }
    Start-Sleep -Seconds 3
}

try {
    $hostInfo = docker info --format 'Docker CPUs={{.NCPU}}; memory bytes={{.MemTotal}}; engine={{.ServerVersion}}'
    if ($LASTEXITCODE -ne 0) { throw 'Docker Engine unavailable' }
    Write-Host $hostInfo
    @("Run: $runName", $hostInfo, 'k6 image: grafana/k6:1.5.0', 'Read-only four catalog pages; constant VUs; separate internal Nginx gateway') | Set-Content -LiteralPath (Join-Path $outputDir 'environment.txt') -Encoding UTF8
    docker compose --profile benchmark up -d --no-deps --pull never benchmark-gateway | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Benchmark gateway failed to start' }
    $gatewayStarted = $true
    docker compose --profile benchmark exec -T benchmark-gateway nginx -t | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Benchmark gateway syntax check failed' }
    if ($Pilot) {
        Set-BenchmarkConfiguration 3 'warm'
        Invoke-Benchmark 3 'warm' 2 5 1
        Set-BenchmarkConfiguration 1 'bypass'
        Invoke-Benchmark 1 'bypass' 2 5 1
    } else {
        $cells = @(@{Replicas=1; Mode='warm'}, @{Replicas=3; Mode='warm'}, @{Replicas=3; Mode='bypass'}, @{Replicas=1; Mode='bypass'})
        for ($round=1; $round -le $Repetitions; $round++) {
            $order = if ($round % 2 -eq 1) { $cells } else { @($cells[3],$cells[2],$cells[1],$cells[0]) }
            foreach ($cell in $order) {
                Set-BenchmarkConfiguration $cell.Replicas $cell.Mode
                foreach ($vus in @(10,30)) { Invoke-Benchmark $cell.Replicas $cell.Mode $vus $DurationSeconds $round }
            }
        }
    }
} finally {
    Write-Host "`n=== Restore normal application configuration ==="
    try {
        Set-BenchmarkConfiguration 3 'warm'
    } finally {
        if ($gatewayStarted) {
            docker compose --profile benchmark stop benchmark-gateway | Out-Host
            if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not stop benchmark-gateway; run docker compose --profile benchmark stop benchmark-gateway' }
        }
        if ($null -eq $priorCache) { Remove-Item Env:CATALOG_CACHE_ENABLED -ErrorAction SilentlyContinue }
        else { $env:CATALOG_CACHE_ENABLED = $priorCache }
    }
}

Write-Host "`n=== Benchmark summary ($runName) ==="
$results | Select-Object label,replicas,cache_mode,vus,attempts,errors,@{n='success_rps';e={[math]::Round($_.successful_rps,1)}},@{n='p50_ms';e={$_.p50_ms}},@{n='p95_ms';e={$_.p95_ms}},@{n='p99_ms';e={$_.p99_ms}},http_429,cache_hit_pct | Format-Table -AutoSize | Out-Host
Write-Host "Saved results: $outputDir"
