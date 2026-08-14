<#
.SYNOPSIS
  Stops the ComfyUI container and (by default) the WSL keepalive process.

.DESCRIPTION
  Freeing the keepalive lets the WSL2 VM shut down normally, releasing the
  RAM ceiling reserved for it in .wslconfig back to Windows. Use
  -KeepWslAlive if you're about to run another job shortly and don't want
  to pay WSL's ~10-30s cold-start cost again.

.PARAMETER Distro
  WSL distro name. Default: Ubuntu-24.04

.PARAMETER ContainerName
  Docker container name. Default: strix-comfyui

.PARAMETER KeepWslAlive
  If set, leaves the keepalive process (and thus the WSL VM) running.
#>

param(
    [string]$Distro = "Ubuntu-24.04",
    [string]$ContainerName = "strix-comfyui",
    [switch]$KeepWslAlive
)

$ErrorActionPreference = "Continue"
$KeepAlivePidFile = Join-Path $PSScriptRoot ".keepalive-$Distro.pid"

Write-Host "=== Stopping container '$ContainerName' ===" -ForegroundColor Cyan
wsl -d $Distro -- docker rm -f $ContainerName 2>$null | Out-Null

if (-not $KeepWslAlive) {
    if (Test-Path $KeepAlivePidFile) {
        $existingPid = Get-Content $KeepAlivePidFile -ErrorAction SilentlyContinue
        if ($existingPid) {
            Stop-Process -Id $existingPid -Force -ErrorAction SilentlyContinue
            Write-Host "Stopped keepalive (PID $existingPid)." -ForegroundColor Green
        }
        Remove-Item $KeepAlivePidFile -ErrorAction SilentlyContinue
    }
    Write-Host "Shutting down the WSL VM to release its reserved RAM..." -ForegroundColor Cyan
    wsl --terminate $Distro 2>$null
} else {
    Write-Host "Keepalive left running (-KeepWslAlive)." -ForegroundColor Yellow
}

Write-Host "Done." -ForegroundColor Green
