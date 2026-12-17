# Creates .env: asks for the login username and password, and generates every other secret.
# Usage: .\setup.ps1   (run from the searxngmonitor folder)
# If PowerShell blocks the script, run:
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1
$ErrorActionPreference = 'Stop'

Set-Location -LiteralPath $PSScriptRoot

$Example = Join-Path $PSScriptRoot '.env.example'
$Target  = Join-Path $PSScriptRoot '.env'

if (-not (Test-Path -LiteralPath $Example)) {
    Write-Error ".env.example not found. Run this script from the searxngmonitor folder."
    exit 1
}

# Random string of letters and digits from a cryptographic RNG (safe in .env without quoting).
function New-RandomString([int]$Length) {
    $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $result = New-Object System.Text.StringBuilder
    $buf = New-Object byte[] 1
    while ($result.Length -lt $Length) {
        $rng.GetBytes($buf)
        # 248 = 62 * 4: discard higher bytes so every character is equally likely
        if ($buf[0] -lt 248) { [void]$result.Append($chars[$buf[0] % 62]) }
    }
    $rng.Dispose()
    return $result.ToString()
}

# Read KEY's value from a .env file (empty if missing).
function Get-EnvValue([string]$Key, [string]$Path) {
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match "^$Key=(.*)$") { return $Matches[1] }
    }
    return ''
}

# Letters, digits and . _ - @ + only, up to 150 characters (Django's username rules).
function Test-Username([string]$Value) {
    return $Value -match '\A[A-Za-z0-9._@+-]{1,150}\z'
}

# Quote a value for .env if it has characters Docker Compose would interpret.
function ConvertTo-EnvValue([string]$Value) {
    if ($Value -match '^[A-Za-z0-9_.@%+=:,/-]+$') { return $Value }
    return "'$Value'"
}

function ConvertFrom-SecureToPlain([System.Security.SecureString]$Secure) {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

# ---- Existing .env?
$ExistingPgPassword = ''
$DefaultUser = 'admin'
if (Test-Path -LiteralPath $Target) {
    Write-Host "A .env file already exists."
    $answer = Read-Host "Overwrite it? A backup will be kept. [y/N]"
    if ($answer -notmatch '^(y|yes)$') {
        Write-Host "Nothing changed."
        exit 0
    }
    $ExistingPgPassword = Get-EnvValue 'POSTGRES_PASSWORD' $Target
    $ExistingUser = Get-EnvValue 'ADMIN_USER' $Target
    if (Test-Username $ExistingUser) { $DefaultUser = $ExistingUser }
    $Backup = "$Target.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $Target -Destination $Backup
    Write-Host "Backed up the old file to $(Split-Path $Backup -Leaf)"
}

# ---- Admin username
Write-Host ""
Write-Host "Choose the username you will log in to the app with."
while ($true) {
    $AdminUser = Read-Host "Admin username [$DefaultUser]"
    if ($AdminUser -eq '') { $AdminUser = $DefaultUser }
    if (Test-Username $AdminUser) { break }
    Write-Host "Use only letters, digits and . _ - @ + (no spaces, at most 150 characters)."
}

# ---- Admin password
Write-Host ""
Write-Host "Choose the password for $AdminUser."
Write-Host "Press Enter without typing anything to generate a random one."
$GeneratedAdmin = $false
while ($true) {
    $pw1 = ConvertFrom-SecureToPlain (Read-Host "Admin password" -AsSecureString)
    if ($pw1 -eq '') {
        $AdminPassword = New-RandomString 20
        $GeneratedAdmin = $true
        break
    }
    if ($pw1.Length -lt 8) { Write-Host "Use at least 8 characters."; continue }
    if ($pw1 -match "[\s']") { Write-Host "Don't use spaces or single quotes (')."; continue }
    if ($pw1 -eq 'change-me') { Write-Host "Pick something other than change-me."; continue }
    $pw2 = ConvertFrom-SecureToPlain (Read-Host "Type it again" -AsSecureString)
    if ($pw1 -cne $pw2) { Write-Host "The passwords don't match. Try again."; continue }
    $AdminPassword = $pw1
    break
}

# ---- Database password: keep the existing one, so a database that's already been created still works.
if ($ExistingPgPassword -ne '' -and $ExistingPgPassword -ne 'change-me') {
    $PostgresPassword = $ExistingPgPassword
    $PgNote = 'kept from your old .env'
} else {
    $PostgresPassword = New-RandomString 32
    $PgNote = 'generated'
}

$Values = [ordered]@{
    'ADMIN_USER'        = $AdminUser
    'ADMIN_PASSWORD'    = ConvertTo-EnvValue $AdminPassword
    'POSTGRES_PASSWORD' = $PostgresPassword
    'DJANGO_SECRET_KEY' = New-RandomString 50
    'SEARXNG_SECRET'    = New-RandomString 48
}

# ---- Write .env: replace each KEY= line, keep everything else from the example.
$out = foreach ($line in Get-Content -LiteralPath $Example) {
    $replaced = $false
    foreach ($key in $Values.Keys) {
        if ($line.StartsWith("$key=")) {
            "$key=$($Values[$key])"
            $replaced = $true
            break
        }
    }
    if (-not $replaced) { $line }
}
# UTF-8 without BOM and LF line endings, which Docker Compose reads reliably.
$text = ($out -join "`n") + "`n"
[System.IO.File]::WriteAllText($Target, $text, (New-Object System.Text.UTF8Encoding($false)))

# ---- Summary
Write-Host ""
Write-Host "Created .env"
Write-Host "  Login user:        $AdminUser"
if ($GeneratedAdmin) {
    Write-Host "  Login password:    $AdminPassword   (generated - write it down)"
} else {
    Write-Host "  Login password:    the one you typed"
}
Write-Host "  Database password: $PgNote"
Write-Host "  Django and SearXNG secrets: generated"
Write-Host ""
Write-Host "You can see or change the login password later in .env (ADMIN_PASSWORD)."
Write-Host "Next step: docker compose up -d --build"
