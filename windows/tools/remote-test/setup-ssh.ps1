<#
 Perch remote test setup: turns on the Windows OpenSSH server so a test machine can be driven from the Mac, with key login only,
 reachable only from your own network. Run it ONCE in an ADMINISTRATOR PowerShell:

   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\setup-ssh.ps1 -PublicKey "ssh-ed25519 AAAA... claude-perch-test-..."

 To undo everything it did:   .\setup-ssh.ps1 -Remove

 What it does (and nothing else):
   1. Installs the "OpenSSH Server" optional feature if it is missing and sets the sshd service to start automatically.
   2. Adds ONE firewall rule, "Perch remote test (SSH)", for port 22, TCP, Private and Domain networks, from the LOCAL SUBNET only.
   3. Adds your public key so the Mac can log in without a password. The key line is limited with from="<your subnet>" when -AllowFrom is given.
   4. Turns off password login for SSH (keys only). A backup of sshd_config is kept next to it.
 It never reads, prints or changes any password, and it does not touch Perch.
#>
[CmdletBinding()]
param(
    [string]$PublicKey,
    [string]$PublicKeyFile,
    [string]$AllowFrom = "",          # for example 192.168.1.0/24 ; blank means the firewall rule's LocalSubnet only
    [switch]$Remove
)

$ErrorActionPreference = "Stop"
$ruleName = "Perch remote test (SSH)"
$sshdConfig = Join-Path $env:ProgramData "ssh\sshd_config"
$marker = "# perch-remote-test"

function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
if (-not (Test-Admin)) { throw "Run this in an Administrator PowerShell (right-click PowerShell, Run as administrator)." }

function Get-KeyFiles {
    # Members of Administrators use a shared file; everyone else uses their own .ssh folder.
    $isAdminUser = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $files = @()
    $files += (Join-Path $env:ProgramData "ssh\administrators_authorized_keys")
    $files += (Join-Path $env:USERPROFILE ".ssh\authorized_keys")
    return $files
}

if ($Remove) {
    Write-Host "Removing the Perch remote test setup..."
    Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    foreach ($f in Get-KeyFiles) {
        if (Test-Path $f) {
            $kept = Get-Content $f | Where-Object { $_ -notmatch "claude-perch-test" }
            if ($kept) { Set-Content -Path $f -Value $kept -Encoding ascii } else { Remove-Item $f -Force }
        }
    }
    $backup = "$sshdConfig.perch-backup"
    if (Test-Path $backup) { Copy-Item $backup $sshdConfig -Force; Remove-Item $backup -Force }   # the config as it was before this script
    Stop-Service sshd -ErrorAction SilentlyContinue
    Set-Service sshd -StartupType Manual -ErrorAction SilentlyContinue
    Write-Host "Done. SSH is stopped and set to manual, the firewall rule and the test key are gone. (The OpenSSH Server feature itself is left installed; remove it in Settings > Optional features if you want.)"
    return
}

if (-not $PublicKey -and $PublicKeyFile) { $PublicKey = (Get-Content $PublicKeyFile -Raw).Trim() }
if (-not $PublicKey -or $PublicKey -notmatch "^ssh-(ed25519|rsa) ") { throw "Give the public key with -PublicKey ""ssh-ed25519 AAAA..."" (the contents of the .pub file)." }
if ($PublicKey -notmatch "claude-perch-test") { $PublicKey = $PublicKey.Trim() + " claude-perch-test" }

# 1. The OpenSSH server
$cap = Get-WindowsCapability -Online -Name "OpenSSH.Server*" | Select-Object -First 1
if ($cap.State -ne "Installed") { Write-Host "Installing OpenSSH Server..."; Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
Set-Service sshd -StartupType Automatic
if (-not (Test-Path $sshdConfig)) { Start-Service sshd; Stop-Service sshd }   # first start writes the default config

# 2. The firewall rule: this network only
Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
$remote = "LocalSubnet"
if ($AllowFrom) { $remote = $AllowFrom }
New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Private,Domain -RemoteAddress $remote | Out-Null

# 3. The key
$line = $PublicKey
if ($AllowFrom) { $line = "from=""$AllowFrom"" $PublicKey" }
foreach ($f in Get-KeyFiles) {
    $dir = Split-Path $f
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    $existing = @()
    if (Test-Path $f) { $existing = @(Get-Content $f | Where-Object { $_ -notmatch "claude-perch-test" }) }
    Set-Content -Path $f -Value ($existing + $line) -Encoding ascii
}
# The shared administrators file must be owned by SYSTEM and Administrators only, or sshd ignores it.
$adminFile = Join-Path $env:ProgramData "ssh\administrators_authorized_keys"
icacls $adminFile /inheritance:r | Out-Null
icacls $adminFile /grant "SYSTEM:(F)" | Out-Null
icacls $adminFile /grant "BUILTIN\Administrators:(F)" | Out-Null

# 4. Keys only
$backup = "$sshdConfig.perch-backup"
if (-not (Test-Path $backup)) { Copy-Item $sshdConfig $backup }
# sshd uses the first value it meets and "Match" blocks end the global part, so the two lines go before the first Match line.
$lines = @(Get-Content $sshdConfig | Where-Object { $_ -notmatch [regex]::Escape($marker) -and $_ -notmatch "^\s*(PasswordAuthentication|PubkeyAuthentication)\s" })
$at = 0
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^\s*Match\s") { $at = $i; break } ; $at = $i + 1 }
$block = @($marker, "PasswordAuthentication no", "PubkeyAuthentication yes")
$head = @(); if ($at -gt 0) { $head = @($lines[0..($at - 1)]) }
$tail = @(); if ($at -lt $lines.Count) { $tail = @($lines[$at..($lines.Count - 1)]) }
$conf = $head + $block + $tail
Set-Content -Path $sshdConfig -Value $conf -Encoding ascii

Restart-Service sshd
Start-Service sshd

$addr = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch "^(127\.|169\.254\.)" -and $_.PrefixOrigin -ne "WellKnown" } | Select-Object -ExpandProperty IPAddress
Write-Host ""
Write-Host "SSH is on. This PC's address(es): $($addr -join ', ')"
Write-Host "User name to log in as: $env:USERNAME"
Write-Host "Tell Claude the address and the user name. To undo all of this later: .\setup-ssh.ps1 -Remove"
