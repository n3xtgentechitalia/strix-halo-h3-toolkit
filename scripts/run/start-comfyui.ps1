<#
.SYNOPSIS
  Starts (or reuses) the ComfyUI + ROCm + ROCDXG container on WSL2/gfx1151.

.DESCRIPTION
  IMPORTANT - two things this script works around, both found the hard way:

  1. Output/model folders live on the NATIVE WSL filesystem (~/comfy-models,
     ~/comfy-output), never under /mnt/c/... . A live bind-mount of a
     /mnt/c path (9P/drvfs) under sustained ComfyUI+ROCm load was observed
     to destabilize things unpredictably. Finished videos are copied out to
     Windows by generate-video.ps1 as a one-shot `cp` after the job
     completes, not via a continuous mount.

  2. WSL2 + systemd has a known behavior (microsoft/WSL issues #8854, #9667,
     #13435): when the LAST `wsl.exe` session exits, the whole distro is
     torn down - including any `docker run -d` background container, which
     then shows as "Exited (255)". This script keeps a hidden
     `wsl.exe -- sleep infinity` process alive for the whole distro
     lifetime so the VM (and your container) doesn't get shut down under
     you mid-generation. Use stop-comfyui.ps1 to clean it up when you're
     done - it holds the WSL VM (and its configured RAM ceiling) resident.

.PARAMETER Distro
  WSL distro name. Default: Ubuntu-24.04

.PARAMETER ContainerName
  Docker container name. Default: strix-comfyui

.PARAMETER Image
  Docker image to run. Default: kyuz0/amd-strix-halo-comfyui:dev
  (see https://hub.docker.com/r/kyuz0/amd-strix-halo-comfyui/tags for other
  tags - "dev" tracks the most actively updated build).

.PARAMETER Port
  Host port to publish ComfyUI on. Default: 8188

.PARAMETER RocmVersionPath
  Path to the ROCm install under /opt on the WSL host, as reported by
  `update-alternatives` during setup (e.g. /opt/rocm-7.2.4). Check with:
  `wsl -d <Distro> -- readlink -f /opt/rocm`
#>

param(
    [string]$Distro = "Ubuntu-24.04",
    [string]$ContainerName = "strix-comfyui",
    [string]$Image = "kyuz0/amd-strix-halo-comfyui:dev",
    [int]$Port = 8188,
    [string]$RocmVersionPath = "/opt/rocm-7.2.4"
)

$ErrorActionPreference = "Stop"
$KeepAlivePidFile = Join-Path $PSScriptRoot ".keepalive-$Distro.pid"

# --- 1. Make sure a WSL session stays open for the VM's whole lifetime ---
Write-Host "=== Checking WSL keepalive ===" -ForegroundColor Cyan
$needsKeepAlive = $true
if (Test-Path $KeepAlivePidFile) {
    $existingPid = Get-Content $KeepAlivePidFile -ErrorAction SilentlyContinue
    if ($existingPid -and (Get-Process -Id $existingPid -ErrorAction SilentlyContinue)) {
        $needsKeepAlive = $false
        Write-Host "Keepalive already running (PID $existingPid)." -ForegroundColor Green
    }
}

if ($needsKeepAlive) {
    $p = Start-Process -FilePath "wsl.exe" -ArgumentList "-d", $Distro, "--", "sleep", "infinity" `
        -WindowStyle Hidden -PassThru
    Set-Content -Path $KeepAlivePidFile -Value $p.Id
    Write-Host "Started keepalive (PID $($p.Id)). Stop it later with stop-comfyui.ps1." -ForegroundColor Green
    Start-Sleep -Seconds 2
}

# --- 2. (Re)create the container if it isn't already running ---
Write-Host "`n=== Is the container already running? ===" -ForegroundColor Cyan
$runningName = wsl -d $Distro -- docker ps --filter "name=$ContainerName" --format "{{.Names}}" 2>$null
$isRunning = ($null -ne $runningName) -and ($runningName -join "").Trim() -eq $ContainerName

if ($isRunning) {
    Write-Host "ComfyUI is already running: http://localhost:$Port" -ForegroundColor Green
} else {
    Write-Host "`n=== (Re)creating container '$ContainerName' ===" -ForegroundColor Cyan

    $dockerCmd = @"
mkdir -p ~/comfy-models ~/comfy-output
docker rm -f $ContainerName >/dev/null 2>&1
docker run -d --name $ContainerName \
  -v /usr/lib/wsl:/usr/lib/wsl:ro \
  -v ${RocmVersionPath}:${RocmVersionPath}:ro \
  -v ~/comfy-models:/opt/ComfyUI/models \
  -v ~/comfy-output:/opt/ComfyUI/output \
  --device=/dev/dxg \
  --cap-add=SYS_PTRACE \
  --security-opt seccomp=unconfined \
  --ipc=host \
  --shm-size=16G \
  -e HSA_ENABLE_DXG_DETECTION=1 \
  -e LD_LIBRARY_PATH=/usr/lib/wsl/lib:${RocmVersionPath}/lib \
  -p ${Port}:8188 \
  $Image \
  bash -c "cd /opt/ComfyUI && python3 main.py --listen 0.0.0.0 --port 8188"
"@

    wsl -d $Distro -- bash -c $dockerCmd

    Write-Host "`n=== Waiting for the server to respond (up to 90s) ===" -ForegroundColor Cyan
    $ok = $false
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 3
        try {
            $r = Invoke-WebRequest -Uri "http://localhost:$Port" -TimeoutSec 3 -UseBasicParsing
            if ($r.StatusCode -eq 200) { $ok = $true; break }
        } catch {}
    }

    if ($ok) {
        Write-Host "ComfyUI is ready at http://localhost:$Port" -ForegroundColor Green
    } else {
        Write-Host "Server didn't respond in time. Check logs with:" -ForegroundColor Yellow
        Write-Host "  wsl -d $Distro -- docker logs $ContainerName --tail 60"
    }
}

Write-Host "`nOpening browser..." -ForegroundColor Cyan
Start-Process "http://localhost:$Port"
