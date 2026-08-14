<#
.SYNOPSIS
  Generates a MiniMax H3 (Turbo) video+audio clip on ComfyUI via its HTTP
  API - no clicking through the UI - and copies the finished file into
  <Desktop>\strix-halo-video\video by default.

.DESCRIPTION
  Prerequisites: start-comfyui.ps1 must already be running and ready.

  The prompt-writing approach follows both:
   - the workflow author's own guidance (a timestamped shot-by-shot
     "Timeline", hard cuts only, a separate "Audio:" line - H3 generates
     native synchronized audio, not a silent video with audio bolted on)
   - general community best practice for video models: explicit camera
     direction, explicit lighting/color grade, and negative constraints
     for common failure modes (morphing limbs, extra fingers, unwanted
     on-screen text).

  Default parameter values match the smallest quantized MiniMax H3 weight
  set documented in scripts/setup/04-download-h3-weights.sh. If you
  downloaded different variants, override -UnetName/-ClipName/etc.

.PARAMETER Prompt
  The video/audio description. Defaults to a short example prompt
  demonstrating the timeline + audio-line structure above.

.PARAMETER Seconds
  Target clip length in seconds. Gets snapped up to MiniMax H3's required
  frame grid (17k+5 frames at 24fps) - see Get-H3FrameLength below.

.PARAMETER Steps
  Sampler steps. The Turbo LoRA supports 4-8 (useful range); going past 8
  stops helping and can introduce over-sharp artifacts.

.PARAMETER Width / Height
  Output resolution, must be multiples of 32. 864x480 (~0.4 MP, 16:9) is a
  good fast default; see the ComfyUI example workflow's reference table
  (in workflows/minimax_h3_t2v_turbo_template.json) for other 16:9 presets
  up to 1920x1088.

.PARAMETER FilenamePrefix
  ComfyUI SaveVideo filename_prefix, e.g. "video/MyClip". Files land under
  ~/comfy-output/<prefix>_00001_.mp4 inside WSL.

.PARAMETER Seed
  RNG seed. 0 (default) picks a random seed each run.

.PARAMETER OutputDir
  Where finished clips land (inside a \video subfolder, mirroring
  ComfyUI's own output layout). Defaults to
  <Desktop>\strix-halo-video. Pass e.g. "$PSScriptRoot\..\..\output" to
  keep everything inside the repo instead.

.EXAMPLE
  .\generate-video.ps1
  Runs with the built-in example prompt, 3s, 4 steps, 864x480. Saves to
  Desktop\strix-halo-video\video\.

.EXAMPLE
  .\generate-video.ps1 -Prompt "..." -Seconds 5 -Steps 8 -Width 1152 -Height 640
#>

param(
    [string]$Prompt = @'
Mission: Impossible spy-thriller style: moody blue-teal color grade, hard directional lighting, sharp suit silhouette, tense atmosphere, shallow depth of field, anamorphic lens flare.

Timeline:
[0s-1.5s] A silhouetted agent in a black tactical suit sprints through a server room corridor lined with red laser tripwires, camera tracking laterally at hip height, sparks glinting off the lasers as he narrowly ducks under one.
[1.5s-3s] Hard cut to a close-up of his gloved hand slamming a keycard onto a biometric scanner, the scanner flashes green, quick whip-pan up to his focused eyes as an alarm light begins to strobe red in the background.

Hard cuts only, no dissolves, no push-ins beyond the described tracking and whip-pan.

Audio: propulsive orchestral spy-thriller score with driving strings and brass stabs synced to the two cuts, a sharp electronic alarm beep entering in the final half second, tense low sub-bass throughout.

Motion must stay fast but physically coherent: no morphing limbs, no extra fingers, no on-screen text, no subtitles.
'@,
    [double]$Seconds = 3,
    [int]$Steps = 4,
    [int]$Width = 864,
    [int]$Height = 480,
    [string]$FilenamePrefix = "video/H3_Turbo",
    [long]$Seed = 0,
    [string]$Distro = "Ubuntu-24.04",
    [string]$ComfyUrl = "http://localhost:8188",
    [string]$UnetName = "minimax_h3_fl2va_pruned_int8_convrot.safetensors",
    [string]$ClipName = "qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors",
    [string]$VideoVaeName = "minimax_h3_video_vae_fp16.safetensors",
    [string]$AudioVaeName = "minimax_h3_audio_vae_fp32.safetensors",
    [string]$LoraName = "minimax_h3_turbo_v4_step600_ema.safetensors",
    [double]$LoraStrength = 1.0,
    [int]$TimeoutMinutes = 15,
    [string]$OutputDir = (Join-Path ([Environment]::GetFolderPath('Desktop')) "strix-halo-video")
)

$ErrorActionPreference = "Stop"

# H3 requires frame counts on a 17k+5 grid at 24fps (e.g. 124 frames = ~5s).
# This mirrors the ComfyMathExpression node in the official example workflow:
#   max(5, round(seconds*24)) + (5 - (... % 17)) % 17
function Get-H3FrameLength([double]$Seconds) {
    $base = [Math]::Max(5, [Math]::Round($Seconds * 24))
    $rem = $base % 17
    $delta = ((5 - $rem) % 17 + 17) % 17   # emulate Python's always-positive modulo
    return [int]($base + $delta)
}

Write-Host "=== Checking ComfyUI is reachable ===" -ForegroundColor Cyan
try {
    Invoke-WebRequest -Uri $ComfyUrl -TimeoutSec 5 -UseBasicParsing | Out-Null
} catch {
    Write-Host "ComfyUI isn't responding at $ComfyUrl. Run start-comfyui.ps1 first." -ForegroundColor Red
    exit 1
}

$length = Get-H3FrameLength -Seconds $Seconds
$seedValue = if ($Seed -eq 0) { Get-Random -Minimum 0 -Maximum 999999999999 } else { $Seed }

Write-Host "Resolved: ${length} frames @24fps (~$([Math]::Round($length/24,2))s), seed=$seedValue" -ForegroundColor DarkGray

# API-format workflow (class_type + inputs). Built and verified against the
# real node schemas via ComfyUI's own /object_info/<ClassName> endpoint -
# NOT hand-guessed from the UI-format example workflow's positional
# widgets_values, which is easy to get subtly wrong for custom nodes.
$workflow = @{
    "119" = @{ class_type = "VAELoader"; inputs = @{ vae_name = $VideoVaeName } }
    "120" = @{ class_type = "VAELoader"; inputs = @{ vae_name = $AudioVaeName } }
    "127" = @{ class_type = "UNETLoader"; inputs = @{ unet_name = $UnetName; weight_dtype = "default" } }
    "128" = @{ class_type = "CLIPLoader"; inputs = @{ clip_name = $ClipName; type = "minimax"; device = "default" } }
    "134" = @{ class_type = "MiniMaxH3TurboLoRA"; inputs = @{ model = @("127", 0); lora_name = $LoraName; strength = $LoraStrength; low_vram = $false } }
    "129" = @{ class_type = "RandomNoise"; inputs = @{ noise_seed = $seedValue } }
    "131" = @{ class_type = "MiniMaxH3ImageToVideo"; inputs = @{ clip = @("128", 0); vae = @("119", 0); prompt = $Prompt; width = $Width; height = $Height; length = $length } }
    "126" = @{ class_type = "BasicGuider"; inputs = @{ model = @("134", 0); conditioning = @("131", 0) } }
    "124" = @{ class_type = "BasicScheduler"; inputs = @{ model = @("134", 0); scheduler = "simple"; steps = $Steps; denoise = 1.0 } }
    "135" = @{ class_type = "MiniMaxH3TurboSampler"; inputs = @{} }
    "125" = @{ class_type = "SamplerCustomAdvanced"; inputs = @{ noise = @("129", 0); guider = @("126", 0); sampler = @("135", 0); sigmas = @("124", 0); latent_image = @("131", 1) } }
    "122" = @{ class_type = "VAEDecode"; inputs = @{ samples = @("125", 0); vae = @("119", 0) } }
    "121" = @{ class_type = "VAEDecodeAudio"; inputs = @{ samples = @("125", 0); vae = @("120", 0) } }
    "130" = @{ class_type = "CreateVideo"; inputs = @{ images = @("122", 0); audio = @("121", 0); fps = 24.0; bit_depth = 8 } }
    "92"  = @{ class_type = "SaveVideo"; inputs = @{ video = @("130", 0); filename_prefix = $FilenamePrefix; format = "auto"; codec = "auto" } }
}

$body = @{ prompt = $workflow } | ConvertTo-Json -Depth 20

Write-Host "=== Submitting job to ComfyUI ===" -ForegroundColor Cyan
$resp = Invoke-RestMethod -Uri "$ComfyUrl/prompt" -Method Post -Body $body -ContentType "application/json"

if (-not $resp.prompt_id) {
    Write-Host "Error submitting the job:" -ForegroundColor Red
    $resp | ConvertTo-Json -Depth 10
    exit 1
}

$promptId = $resp.prompt_id
Write-Host "Job accepted, prompt_id = $promptId" -ForegroundColor Green
Write-Host "Generating ($Steps steps, ${Width}x${Height}, ~$([Math]::Round($length/24,1))s) - the first run of a session can take a few extra minutes for Triton kernel compilation..." -ForegroundColor Cyan

$done = $false
$start = Get-Date
while (-not $done) {
    Start-Sleep -Seconds 5
    $hist = Invoke-RestMethod -Uri "$ComfyUrl/history/$promptId" -TimeoutSec 10
    if ($hist.$promptId) {
        $status = $hist.$promptId.status
        if ($status.completed -eq $true) { $done = $true }
        elseif ($status.status_str -eq "error") {
            Write-Host "ComfyUI reported an error:" -ForegroundColor Red
            $status | ConvertTo-Json -Depth 10
            exit 1
        }
    }
    $elapsed = [int]((Get-Date) - $start).TotalSeconds
    Write-Host "  ... running for ${elapsed}s" -ForegroundColor DarkGray
    if ($elapsed -gt ($TimeoutMinutes * 60)) {
        Write-Host "Timeout (${TimeoutMinutes}m) without completion. Check logs:" -ForegroundColor Yellow
        Write-Host "  wsl -d $Distro -- docker logs strix-comfyui --tail 80"
        exit 1
    }
}

Write-Host "`n=== Generation complete ===" -ForegroundColor Green

# ComfyUI's output lives on the native WSL filesystem (~/comfy-output), not
# under /mnt/c - see start-comfyui.ps1 for why. Copy the finished file into
# $OutputDir with a single one-shot `cp`-equivalent, now that the job is
# done (not a continuous live mount).
$outDir = Join-Path $OutputDir "video"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

Write-Host "Copying the video from WSL's native filesystem to $outDir..." -ForegroundColor Cyan
$prefixBase = Split-Path $FilenamePrefix -Leaf
$latestName = (wsl -d $Distro -- bash -lc "ls -t ~/comfy-output/$(Split-Path $FilenamePrefix -Parent)/${prefixBase}* 2>/dev/null | head -1 | xargs -r basename" | Out-String).Trim()

$copiedName = $null
if ($latestName) {
    $wslHome = (wsl -d $Distro -- bash -lc 'echo $HOME' | Out-String).Trim().TrimStart('/')
    $srcUnc = "\\wsl$\$Distro\$($wslHome -replace '/','\')\comfy-output\$(Split-Path $FilenamePrefix -Parent)\$latestName"
    if (Test-Path $srcUnc) {
        Copy-Item -Path $srcUnc -Destination $outDir -Force
        $copiedName = $latestName
    }
}

if ($copiedName) {
    $finalPath = Join-Path $outDir $copiedName
    Write-Host "Video saved to: $finalPath" -ForegroundColor Green
} else {
    Write-Host "Job completed but couldn't locate/copy the file automatically. Check manually:" -ForegroundColor Yellow
    Write-Host "  wsl -d $Distro -- ls -la ~/comfy-output/$(Split-Path $FilenamePrefix -Parent)/"
}
