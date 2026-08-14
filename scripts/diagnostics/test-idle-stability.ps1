<#
.SYNOPSIS
  Verifies whether the WSL2 "distro shuts down when the last wsl.exe
  session exits" behavior (microsoft/WSL #8854, #9667, #13435) affects
  your machine, and whether start-comfyui.ps1's keepalive actually
  prevents it.

.DESCRIPTION
  Run WITHOUT -UseKeepAlive first to reproduce the failure: it starts a
  background container via a single `wsl.exe` call (which then exits,
  as start-comfyui.ps1 would if it didn't hold a session open), then
  polls docker ps every 5s for up to 3 minutes. On affected systems the
  container dies within ~15-90s of the wsl.exe call returning, well
  before any real workload would finish.

  Then run again WITH -UseKeepAlive to confirm the fix holds.

.PARAMETER Distro
  WSL distro name. Default: Ubuntu-24.04

.PARAMETER UseKeepAlive
  Hold a background `wsl.exe -- sleep infinity` session open for the
  duration of the test.
#>

param(
    [string]$Distro = "Ubuntu-24.04",
    [switch]$UseKeepAlive
)

$ErrorActionPreference = "Stop"
$TestContainer = "wsl-idle-stability-test"

if ($UseKeepAlive) {
    Write-Host "Starting keepalive..." -ForegroundColor Cyan
    $keepAlive = Start-Process -FilePath "wsl.exe" -ArgumentList "-d", $Distro, "--", "sleep", "300" `
        -WindowStyle Hidden -PassThru
    Start-Sleep -Seconds 2
}

Write-Host "Starting a throwaway background container (a single wsl.exe call, like a naive script would do)..." -ForegroundColor Cyan
wsl -d $Distro -- docker run -d --rm --name $TestContainer alpine sleep 300 | Out-Null

Write-Host "Polling every 5s for 3 minutes..." -ForegroundColor Cyan
$crashed = $false
for ($i = 1; $i -le 36; $i++) {
    Start-Sleep -Seconds 5
    $status = wsl -d $Distro -- docker ps -a --filter "name=$TestContainer" --format "{{.Status}}" 2>$null
    $elapsed = $i * 5
    if ($status -match "Exited") {
        Write-Host "[$elapsed s] CRASHED: $status" -ForegroundColor Red
        $crashed = $true
        break
    } else {
        Write-Host "[$elapsed s] $status"
    }
}

if (-not $crashed) {
    Write-Host "`nSURVIVED 180s without dying." -ForegroundColor Green
    if (-not $UseKeepAlive) {
        Write-Host "Your system doesn't appear to be affected by the WSL idle-shutdown issue -" -ForegroundColor Yellow
        Write-Host "or your machine happens to keep another wsl.exe session open already." -ForegroundColor Yellow
    }
} else {
    if ($UseKeepAlive) {
        Write-Host "`nUnexpected: crashed even WITH keepalive active. Something else is going on -" -ForegroundColor Red
        Write-Host "check 'wsl -d $Distro -- dmesg | tail -60' for clues." -ForegroundColor Red
    } else {
        Write-Host "`nThis confirms the issue on your machine. start-comfyui.ps1's built-in" -ForegroundColor Yellow
        Write-Host "keepalive is required - re-run this script with -UseKeepAlive to verify the fix." -ForegroundColor Yellow
    }
}

wsl -d $Distro -- docker rm -f $TestContainer 2>$null | Out-Null
if ($UseKeepAlive -and $keepAlive) { Stop-Process -Id $keepAlive.Id -Force -ErrorAction SilentlyContinue }
