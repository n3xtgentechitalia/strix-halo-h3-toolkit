#!/usr/bin/env bash
# Step 3/4 - Run INSIDE WSL2 Ubuntu-24.04, after 02-install-docker-and-rocm.sh.
#
# Installs ROCDXG (the library that bridges ROCm's HSA/KFD runtime to the
# Windows AMD driver over /dev/dxg) and runs a first GPU sanity check with
# the official rocm/pytorch image.
#
# As of ROCm 7.2.4, ROCDXG is NOT yet in AMD's apt repo - only in GitHub
# releases as standalone .deb files. This script tries apt first (in case
# a future ROCm release ships it), then falls back to the verified-working
# GitHub release .deb install.

set -euo pipefail

ROCDXG_VERSION="v1.2.2"
ROCDXG_BASE_URL="https://github.com/ROCm/librocdxg/releases/download/${ROCDXG_VERSION}"

echo "=== 1. Try apt package first ==="
if sudo apt install -y rocm-dxg 2>/dev/null || dpkg -l | grep -qi rocdxg; then
  echo "ROCDXG available via apt."
else
  echo "Not in apt. Installing prebuilt .deb packages from the GitHub release instead"
  echo "(no need to build from source / no Windows SDK required)."

  mkdir -p ~/rocdxg-install && cd ~/rocdxg-install
  wget -q "${ROCDXG_BASE_URL}/rocdxg-roct_1.2.2_amd64.deb"
  wget -q "${ROCDXG_BASE_URL}/rocdxg-amd-smi-lib_1.2.2_amd64.deb"

  sudo dpkg -i rocdxg-roct_1.2.2_amd64.deb rocdxg-amd-smi-lib_1.2.2_amd64.deb || sudo apt -f install -y
  sudo ldconfig
fi

echo "=== 2. rocminfo on the WSL host (before touching Docker) ==="
export HSA_ENABLE_DXG_DETECTION=1
export PATH=/opt/rocm/bin:$PATH
rocminfo | grep -A6 "gfx" || echo "No gfx agent found by host rocminfo - check the steps above."

echo "=== 3. Pull rocm/pytorch:latest (first real GPU test) ==="
docker pull rocm/pytorch:latest

echo "=== 4. Run the test container ==="
DXCORE_LIB=/usr/lib/wsl/lib/libdxcore.so
ROCDXG_LIB=/opt/rocm/lib/librocdxg.so
DIDS_CONF=/opt/rocm/share/rocdxg/dids.conf

MOUNTS=(-v "${DXCORE_LIB}:/usr/lib/libdxcore.so")
[ -f "$ROCDXG_LIB" ] && MOUNTS+=(-v "${ROCDXG_LIB}:/usr/lib/librocdxg.so")
[ -f "$DIDS_CONF" ] && MOUNTS+=(-v "${DIDS_CONF}:/usr/share/rocdxg/dids.conf")

docker run --rm \
  "${MOUNTS[@]}" \
  --device=/dev/dxg \
  --cap-add=SYS_PTRACE \
  --security-opt seccomp=unconfined \
  --ipc=host \
  --shm-size=16G \
  -e HSA_ENABLE_DXG_DETECTION=1 \
  rocm/pytorch:latest bash -c '
    echo "--- rocminfo (container) ---"
    rocminfo | grep -A10 "gfx" || echo "NO gfx agent found - ROCDXG is not seeing the GPU."
    echo "--- torch check ---"
    python - <<PY
import torch
print("PyTorch:", torch.__version__)
print("ROCm/HIP:", torch.version.hip)
print("GPU available:", torch.cuda.is_available())
if torch.cuda.is_available():
    print("GPU:", torch.cuda.get_device_name(0))
    print("Device capability:", torch.cuda.get_device_capability(0))
    print("Free/total memory:", torch.cuda.mem_get_info())
PY
'

echo ""
echo "=== DONE: ROCDXG test complete ==="
echo "Look for 'gfx1151' (or your APU's gfx target) in the output above."
echo "If it's missing, ROCDXG is not bridging to your iGPU - do NOT proceed"
echo "to downloading MiniMax H3 (step 04) until this passes."
echo "If you see the gfx target and 'GPU available: True', you're good to go."
