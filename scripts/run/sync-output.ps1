<#
.SYNOPSIS
  Copies everything ComfyUI has generated (via the web UI or otherwise)
  from WSL's native filesystem into <Desktop>\strix-halo-video by default.

.DESCRIPTION
  ComfyUI's output folder is intentionally NOT bind-mounted from /mnt/c
  (see start-comfyui.ps1 for why - it destabilizes the WSL VM under load).
  That's transparent when you generate through generate-video.ps1, which
  copies its own result out automatically. If you used the ComfyUI web UI
  directly instead (any workflow, not just MiniMax H3), your files are
  sitting in ~/comfy-output inside WSL until you run this.

  Only copies files newer than what's already at the destination (safe to
  run repeatedly / after every UI session).

.PARAMETER Distro
  WSL distro name. Default: Ubuntu-24.04

.PARAMETER OutputDir
  Where to copy everything to. Defaults to <Desktop>\strix-halo-video.
  Pass e.g. "$PSScriptRoot\..\..\output" to keep it inside the repo instead.
#>

param(
    [string]$Distro = "Ubuntu-24.04",
    [string]$OutputDir = (Join-Path ([Environment]::GetFolderPath('Desktop')) "strix-halo-video")
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }

$wslHome = (wsl -d $Distro -- bash -lc 'echo $HOME' | Out-String).Trim().TrimStart('/')
$srcUnc = "\\wsl$\$Distro\$($wslHome -replace '/','\')\comfy-output"

if (-not (Test-Path $srcUnc)) {
    Write-Host "Can't reach $srcUnc - is WSL running? Try start-comfyui.ps1 first." -ForegroundColor Red
    exit 1
}

Write-Host "Syncing $srcUnc -> $OutputDir ..." -ForegroundColor Cyan
# robocopy /XO = exclude older files already at the destination, so this
# is safe and fast to run after every UI session.
robocopy $srcUnc $OutputDir /E /XO /NFL /NDL /NJH | Out-Null

# robocopy's exit codes are a bitmask where 0-7 all mean "success" (e.g. 1 =
# files copied OK); only 8+ indicates a real error. Normalize so callers
# (and $LASTEXITCODE) don't see a false failure on the common case.
if ($LASTEXITCODE -ge 8) {
    Write-Host "robocopy reported an error (exit code $LASTEXITCODE)." -ForegroundColor Red
    exit 1
}
$global:LASTEXITCODE = 0

Write-Host "Done. Current contents of ${OutputDir}:" -ForegroundColor Green
Get-ChildItem -Recurse -File $OutputDir | Select-Object FullName, @{N='MB';E={[math]::Round($_.Length/1MB,2)}}, LastWriteTime |
    Sort-Object LastWriteTime -Descending | Select-Object -First 15 | Format-Table -AutoSize
