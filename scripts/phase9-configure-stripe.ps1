# Docker Desktop sandbox only. Never print credentials or write them to files.
param()
$ErrorActionPreference = 'Stop'
$ns = 'ecommerce-k8s'
$key = $null
$signing = $null
$manifest = $null
$account = $null
$keyAccount = $null
$secure = $null
function Kube {
    & kubectl --context docker-desktop -n $ns @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl $($args[0]) failed" }
}
try {
    $null = Kube get deployment order-service -o name
    $null = Get-Command stripe -ErrorAction Stop
    Write-Host '=== Check selected Stripe CLI account (sandbox only) ==='
    $accountJson = & stripe get /v1/account
    if ($LASTEXITCODE -ne 0) { throw 'Stripe CLI account check failed; sign in to your sandbox first' }
    $account = ($accountJson -join "`n") | ConvertFrom-Json
    if ($account.id -notmatch '^acct_[A-Za-z0-9]+$') { throw 'Cannot identify selected Stripe CLI account' }
    Write-Host '=== Paste sandbox secret key at the hidden prompt ==='
    $secure = Read-Host 'Stripe sandbox secret key (sk_test_...)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($key -cnotmatch '^sk_test_[A-Za-z0-9]+$' -or $key -like '*placeholder*') { throw 'Only a valid-looking sk_test_ sandbox secret key is accepted' }
    try {
        $keyAccount = Invoke-RestMethod -Method Get -Uri 'https://api.stripe.com/v1/account' -Headers @{Authorization="Bearer $key"} -TimeoutSec 20
    } catch { throw 'Stripe could not authenticate the sandbox key; check the key and internet access' }
    if ($keyAccount.id -ne $account.id) { throw 'Sandbox key belongs to a different account than the Stripe CLI login' }
    Write-Host 'PASS: sandbox key authenticated for the selected Stripe CLI account'
    Write-Host '=== Obtain CLI webhook signing secret without displaying it ==='
    $signingOutput = & stripe listen --events 'checkout.session.completed,checkout.session.expired' --print-secret
    if ($LASTEXITCODE -ne 0) { throw 'Stripe CLI could not obtain webhook signing secret' }
    $match = [regex]::Match(($signingOutput -join "`n"), 'whsec_[A-Za-z0-9]+')
    if (!$match.Success -or $match.Value -like '*placeholder*') { throw 'No valid CLI signing secret returned' }
    $signing = $match.Value
    $manifest = @{
        apiVersion='v1'; kind='Secret'; metadata=@{name='ecommerce-stripe-test'; namespace=$ns}; type='Opaque';
        data=@{
            STRIPE_SECRET_KEY=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($key));
            STRIPE_WEBHOOK_SECRET=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($signing));
        }
    } | ConvertTo-Json -Depth 6 -Compress
    # stdin rather than command-line arguments or a temporary file. Server-side
    # apply avoids the client-side last-applied annotation containing the data.
    $manifest | & kubectl --context docker-desktop -n $ns apply --server-side --field-manager=phase9-stripe -f - 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Unable to store dedicated Kubernetes Stripe Secret' }
    Write-Host 'PASS: dedicated Kubernetes Secret stored (values not displayed)'
    Kube patch deployment order-service --type=strategic --patch-file k8s/stripe-test-deployment-patch.yaml
    Kube rollout status deployment/order-service --timeout=180s
    Write-Host 'PASS: order service configured for Stripe test mode; no images rebuilt'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($secure) { $secure.Dispose() }
    $key = $null; $signing = $null; $signingOutput = $null; $match = $null; $manifest = $null; $account = $null; $keyAccount = $null; $accountJson = $null
}
