#!/usr/bin/env bash
# Lightweight GPU sanity check: rocminfo + a real matmul on the GPU via
# rocm/pytorch, without sudo and without touching apt. Useful to quickly
# confirm ROCDXG is still bridging to the GPU after a reboot, driver
# update, or when troubleshooting - much faster than spinning up the full
# ComfyUI container.

set -euo pipefail
export HSA_ENABLE_DXG_DETECTION=1
export PATH=/opt/rocm/bin:$PATH

echo "=== rocminfo (WSL host, no sudo) ==="
rocminfo | grep -A6 gfx || echo "NO_GFX_FOUND_ON_HOST"

echo "=== docker run rocm/pytorch quick check (no sudo, assumes image already pulled) ==="
docker run --rm \
  -v /usr/lib/wsl/lib/libdxcore.so:/usr/lib/libdxcore.so \
  -v /opt/rocm/lib/librocdxg.so:/usr/lib/librocdxg.so \
  -v /opt/rocm/share/rocdxg/dids.conf:/usr/share/rocdxg/dids.conf \
  --device=/dev/dxg \
  --cap-add=SYS_PTRACE \
  --security-opt seccomp=unconfined \
  --ipc=host \
  --shm-size=8G \
  -e HSA_ENABLE_DXG_DETECTION=1 \
  rocm/pytorch:latest python3 -c "
import torch
print('GPU available:', torch.cuda.is_available())
if torch.cuda.is_available():
    print('GPU:', torch.cuda.get_device_name(0))
    x = torch.randn(4096, 4096, device='cuda')
    y = x @ x
    torch.cuda.synchronize()
    print('Matmul OK, sum=', y.sum().item())
"
echo "=== DONE ==="
