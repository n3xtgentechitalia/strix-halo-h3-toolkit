#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Step 1/4 - Installs the Ubuntu-24.04 WSL2 distro (if not already present).

.DESCRIPTION
  Run this in an elevated PowerShell (Run as Administrator).

  NOTE: on first launch, Ubuntu will interactively ask you to create a Linux
  username and password. This script cannot automate that step - after it
  runs, open "Ubuntu-24.04" from the Start menu and complete the account
  creation by hand.

.PARAMETER Distro
  WSL distro name to install. Default: Ubuntu-24.04
#>

param(
    [string]$Distro = "Ubuntu-24.04"
)

$ErrorActionPreference = "Stop"

Write-Host "=== Ensuring WSL2 is the default version ===" -ForegroundColor Cyan
wsl --set-default-version 2

Write-Host "`n=== Currently installed distros ===" -ForegroundColor Cyan
$installed = wsl -l -q 2>&1
Write-Host $installed

if ($installed -match [regex]::Escape($Distro)) {
    Write-Host "`n$Distro is already installed. Nothing to do here." -ForegroundColor Yellow
} else {
    Write-Host "`n=== Installing $Distro ===" -ForegroundColor Cyan
    wsl --install -d $Distro
    Write-Host "`nInstallation started. Open '$Distro' from the Start menu to finish account creation (Linux username/password)." -ForegroundColor Green
}

Write-Host "`n=== Next steps ===" -ForegroundColor Cyan
Write-Host "1) Open $Distro from the Start menu and create the Linux user."
Write-Host "2) Copy this repo's scripts/setup folder into WSL and run 02, then 03, then (optionally) 04."
Write-Host "   Example, if you cloned this repo to C:\dev\strix-halo-h3:"
Write-Host "     wsl -d $Distro -- bash -c ""cp -r /mnt/c/dev/strix-halo-h3/scripts ~/ && chmod +x ~/scripts/setup/*.sh"""
Write-Host "   Then inside Ubuntu:"
Write-Host "     ~/scripts/setup/02-install-docker-and-rocm.sh"
