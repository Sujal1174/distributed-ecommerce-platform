# Private EC2 sandbox setup. Forward secrets over SSH stdin, never arguments or local files.
param(
    [Parameter(Mandatory=$true)][string]$Ec2Host,
    [string]$KeyPath = (Join-Path $HOME 'Downloads\ecommerce-ec2.pem')
)
$ErrorActionPreference = 'Stop'
$key = $null
$signing = $null
$secure = $null
try {
    if ($Ec2Host -notmatch '^[A-Za-z0-9.:-]+$' -or $Ec2Host.StartsWith('-')) { throw 'Invalid EC2 host' }
    if (!(Test-Path -LiteralPath $KeyPath -PathType Leaf)) { throw 'SSH key file not found' }
    $null = Get-Command stripe -ErrorAction Stop
    $cliAccount = & stripe get /v1/account
    if ($LASTEXITCODE -ne 0) { throw 'Sign into Stripe CLI sandbox first' }
    $account = ($cliAccount -join "`n") | ConvertFrom-Json
    if ($account.id -notmatch '^acct_[A-Za-z0-9]+$') { throw 'Unable to identify Stripe CLI account' }
    $secure = Read-Host 'Paste Stripe sandbox secret key (sk_test_...)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($key -cnotmatch '^sk_test_[A-Za-z0-9]+$' -or $key -like '*placeholder*') { throw 'Only Stripe sandbox secret keys are allowed' }
    try {
        $verified = Invoke-RestMethod -Method Get -Uri 'https://api.stripe.com/v1/account' -Headers @{Authorization="Bearer $key"} -TimeoutSec 20
    } catch { throw 'Stripe could not authenticate the key' }
    if ($verified.id -ne $account.id) { throw 'Stripe key does not match the selected CLI account' }
    Write-Host 'PASS: Sandbox key matches selected CLI account'
    $output = & stripe listen --events 'checkout.session.completed,checkout.session.expired' --print-secret
    if ($LASTEXITCODE -ne 0) { throw 'Could not retrieve CLI signing secret' }
    $match = [regex]::Match(($output -join "`n"),'whsec_[A-Za-z0-9]+')
    if (!$match.Success -or $match.Value -like '*placeholder*') { throw 'Invalid CLI signing secret' }
    $signing = $match.Value
    # Windows PowerShell pipelines use CRLF. Strip CR on Linux before reading.
    @($key,$signing) | & ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -i $KeyPath "ubuntu@$Ec2Host" "cd ~/ecommerce-microservices && tr -d '\r' | bash scripts/cloud-init-stripe.sh"
    if ($LASTEXITCODE -ne 0) { throw 'EC2 credential setup failed; no service restarted' }
    Write-Host 'PASS: Sandbox credentials transferred to EC2; values not displayed'
    exit 0
} catch {
    Write-Host "FAIL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($secure) { $secure.Dispose() }
    $key=$null; $signing=$null; $output=$null; $match=$null; $cliAccount=$null; $account=$null; $verified=$null
}
