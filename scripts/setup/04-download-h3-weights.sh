#!/usr/bin/env bash
# Step 4/4 (optional, ~43 GB download) - Run INSIDE WSL2 Ubuntu-24.04.
#
# Downloads the smallest quantized set of MiniMax H3 weights that still
# works for both T2V and I2V (the "fl2va" checkpoint), plus the Turbo LoRA.
# This is a small subset of the full ~465 GB Comfy-Org/MiniMax-H3 repo,
# which also hosts bf16/fp8/int8 variants and the separate "ref2va" (R2V)
# checkpoint if you want those instead/as well.
#
# Files land in ~/comfy-models/... which start-comfyui.ps1 mounts into the
# ComfyUI container. Idempotent: safe to re-run, wget resumes partial files.

set -euo pipefail

BASE=~/comfy-models
mkdir -p "$BASE/diffusion_models" "$BASE/text_encoders" "$BASE/vae" "$BASE/loras"

declare -A FILES=(
  # ~21 GB - int8 quantized, pruned. T2V/I2V. Swap for ref2va_pruned_int8_convrot if you need R2V instead.
  ["$BASE/diffusion_models/minimax_h3_fl2va_pruned_int8_convrot.safetensors"]="https://huggingface.co/Comfy-Org/MiniMax-H3/resolve/main/diffusion_models/minimax_h3_fl2va_pruned_int8_convrot.safetensors"
  # ~15.7 GB - smallest (nvfp4) quantization of the 32B-param Qwen3VL text encoder
  ["$BASE/text_encoders/qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors"]="https://huggingface.co/Comfy-Org/MiniMax-H3/resolve/main/text_encoders/qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors"
  # ~5.2 GB
  ["$BASE/vae/minimax_h3_video_vae_fp16.safetensors"]="https://huggingface.co/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_video_vae_fp16.safetensors"
  # ~0.6 GB
  ["$BASE/vae/minimax_h3_audio_vae_fp32.safetensors"]="https://huggingface.co/Comfy-Org/MiniMax-H3/resolve/main/vae/minimax_h3_audio_vae_fp32.safetensors"
  # ~0.78 GB - Turbo LoRA (4-8 step sampling instead of ~20). v4-600 is the
  # author's current general recommendation; see the LoRA repo README for
  # the v1-850 alternative if you hit motion-smear at exactly 4 steps.
  ["$BASE/loras/minimax_h3_turbo_v4_step600_ema.safetensors"]="https://huggingface.co/larryvrh/MiniMax-H3-Turbo-Lora/resolve/main/minimax_h3_turbo_v4_step600_ema.safetensors"
)

for dest in "${!FILES[@]}"; do
  url="${FILES[$dest]}"
  echo "=== $(date '+%H:%M:%S') Downloading: $dest ==="
  wget -c --tries=5 --timeout=60 -O "$dest" "$url"
  echo "=== $(date '+%H:%M:%S') OK: $dest ($(du -h "$dest" | cut -f1)) ==="
done

echo "=== ALL DOWNLOADS COMPLETE ==="
du -sh "$BASE"
