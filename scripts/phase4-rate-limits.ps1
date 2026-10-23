# Local bounded rate-limit tests. Invalid login bodies and read-only catalog/order GETs only.
param([ValidateRange(160,400)][int]$BurstRequests = 240)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http
[System.Net.ServicePointManager]::DefaultConnectionLimit = $BurstRequests
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.UseProxy = $false
$handler.MaxConnectionsPerServer = $BurstRequests
$client = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromSeconds(25)
$base = 'http://127.0.0.1:8080'
$storefrontOrigin = 'http://localhost:3000'

function New-ApiRequest($Method, $Path, $Origin = $storefrontOrigin, $Spoof = '') {
    $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::new($Method), "$base$Path")
    if ($Origin) { $null = $request.Headers.TryAddWithoutValidation('Origin', $Origin) }
    if ($Method -eq 'POST') {
        $request.Content = New-Object System.Net.Http.StringContent('{}', [System.Text.Encoding]::UTF8, 'application/json')
    }
    if ($Method -eq 'OPTIONS') {
        $null = $request.Headers.TryAddWithoutValidation('Access-Control-Request-Method', 'POST')
        $null = $request.Headers.TryAddWithoutValidation('Access-Control-Request-Headers', 'content-type,authorization')
    }
    if ($Spoof) {
        $null = $request.Headers.TryAddWithoutValidation('X-Forwarded-For', $Spoof)
        $null = $request.Headers.TryAddWithoutValidation('X-Real-IP', $Spoof)
        $null = $request.Headers.TryAddWithoutValidation('Forwarded', "for=$Spoof")
    }
    return $request
}

function Invoke-ApiRequest($Method, $Path, $Origin = $storefrontOrigin, $Spoof = '') {
    $request = New-ApiRequest $Method $Path $Origin $Spoof
    try { return $client.SendAsync($request).GetAwaiter().GetResult() }
    finally { $request.Dispose() }
}

function Assert-Limited($Response, [bool]$AllowedOrigin = $true) {
    if ([int]$Response.StatusCode -ne 429) { throw "Expected HTTP 429; got $([int]$Response.StatusCode)" }
    $body = $Response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
    if ($Response.Content.Headers.ContentType.MediaType -ne 'application/json' -or $body.error -notmatch 'Too many requests') { throw 'Invalid rate-limit response body' }
    if (!$Response.Headers.RetryAfter -or !$Response.Headers.RetryAfter.Delta -or $Response.Headers.RetryAfter.Delta.TotalSeconds -le 0) { throw 'Missing positive Retry-After' }
    if ($AllowedOrigin) {
        if (!$Response.Headers.Contains('Access-Control-Allow-Origin') -or @($Response.Headers.GetValues('Access-Control-Allow-Origin'))[0] -ne $storefrontOrigin) { throw 'Rate-limit response did not preserve storefront CORS' }
        if (!$Response.Headers.Contains('Access-Control-Expose-Headers') -or (@($Response.Headers.GetValues('Access-Control-Expose-Headers')) -join ',') -notmatch 'Retry-After') { throw 'Retry-After not exposed to browser' }
    } elseif ($Response.Headers.Contains('Access-Control-Allow-Origin')) { throw 'Untrusted origin received access-control permission' }
}

$pending = New-Object 'System.Collections.Generic.List[object]'
try {
    Write-Host '=== Authentication POST budget (30/min, burst 12) ==='
    $allowed = 0; $limited = 0
    for ($i=1; $i -le 30; $i++) {
        $r = Invoke-ApiRequest POST '/api/auth/login' $storefrontOrigin "192.0.2.$i"
        try {
            switch ([int]$r.StatusCode) {
                400 { $allowed++ }
                429 { Assert-Limited $r; $limited++ }
                default { throw "Unexpected login response: $([int]$r.StatusCode)" }
            }
        } finally { $r.Dispose() }
    }
    if ($allowed -eq 0 -or $limited -eq 0) { throw "Expected accepted invalid requests and 429s; got $allowed HTTP 400, $limited HTTP 429" }
    Write-Host "PASS: $allowed invalid attempts reached validation; $limited rate limited despite varying spoofed forwarding headers"

    # Same POST bucket for alternative route spellings and other sensitive paths.
    foreach ($path in @('/api/auth/LOGIN/','/api/auth/register','/api/auth/refresh-token','/api/auth/forgot-password','/api/auth/reset-password')) {
        $r = Invoke-ApiRequest POST $path $storefrontOrigin '198.51.100.42'
        try { Assert-Limited $r; Write-Host "PASS: $path shares the authentication POST limit" } finally { $r.Dispose() }
    }
    $r = Invoke-ApiRequest POST '/api/auth/login' 'https://example.invalid' '203.0.113.42'
    try { Assert-Limited $r $false; Write-Host 'PASS: untrusted origin not allowed on rate-limit response' } finally { $r.Dispose() }

    $r = Invoke-ApiRequest OPTIONS '/api/auth/login'
    try {
        if ([int]$r.StatusCode -ne 204 -or !$r.Headers.Contains('Access-Control-Allow-Origin') -or @($r.Headers.GetValues('Access-Control-Allow-Origin'))[0] -ne $storefrontOrigin) { throw 'Auth preflight failed under auth POST throttling' }
        Write-Host 'PASS: allowed browser preflight still succeeds'
    } finally { $r.Dispose() }

    $r = Invoke-ApiRequest GET '/api/catalog/products?limit=1'
    try { if ([int]$r.StatusCode -ne 200) { throw 'Catalog unexpectedly blocked by auth-specific limiter' }; Write-Host 'PASS: catalog remains available while auth POSTs are throttled' } finally { $r.Dispose() }
    $r = Invoke-ApiRequest GET '/api/order/orders'
    try { if ([int]$r.StatusCode -ne 401) { throw 'Order authentication boundary changed' }; Write-Host 'PASS: unauthenticated order request still returns 401' } finally { $r.Dispose() }

    Write-Host "`n=== Shared API budget (60/sec, burst 80; $BurstRequests concurrent read requests) ==="
    Start-Sleep -Seconds 2
    for ($i=1; $i -le $BurstRequests; $i++) {
        $path = if ($i % 2 -eq 0) { '/api/catalog/products?limit=1' } else { '/api/order/checkout/config' }
        $request = New-ApiRequest GET $path
        $pending.Add(@{Request=$request; Task=$client.SendAsync($request); Path=$path})
    }
    $apiAllowed = 0; $apiLimited = 0
    foreach ($item in $pending) {
        $r = $item.Task.GetAwaiter().GetResult()
        try {
            switch ([int]$r.StatusCode) {
                200 { $apiAllowed++ }
                429 { Assert-Limited $r; $apiLimited++ }
                default { throw "Unexpected $($item.Path) burst response: $([int]$r.StatusCode)" }
            }
        } finally { $r.Dispose() }
    }
    if ($apiAllowed -eq 0 -or $apiLimited -eq 0) { throw "Expected both HTTP 200 and HTTP 429; got $apiAllowed and $apiLimited. Burst may not have exceeded configured capacity." }
    Write-Host "PASS: $apiAllowed HTTP 200; $apiLimited HTTP 429; no other status codes"

    Write-Host "`n=== Recovery after cooldown ==="
    Start-Sleep -Seconds 28
    $r = Invoke-ApiRequest POST '/api/auth/login' $storefrontOrigin
    try { if ([int]$r.StatusCode -ne 400) { throw 'Authentication budget did not recover' }; Write-Host 'PASS: invalid login reaches backend again after cooldown' } finally { $r.Dispose() }
    $r = Invoke-ApiRequest GET '/api/catalog/products?limit=1'
    try { if ([int]$r.StatusCode -ne 200) { throw 'General API budget did not recover' }; Write-Host 'PASS: catalog responds normally again' } finally { $r.Dispose() }
    Write-Host 'PASS: rate-limit verification completed'
} finally {
    foreach ($item in $pending) { $item.Request.Dispose() }
    $client.Dispose()
}
