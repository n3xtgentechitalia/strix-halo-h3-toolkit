#!/usr/bin/env bash
# Step 2/4 - Run INSIDE the WSL2 Ubuntu-24.04 distro (after completing
# 01-install-wsl-distro.ps1 and creating the Linux user on first boot).
#
# Installs: native Docker Engine (NOT Docker Desktop) + ROCm from AMD's repo.
# Does NOT install ROCDXG yet - that's step 03 - and does NOT download the
# MiniMax H3 weights - that's step 04 (tens of GB, opt-in).

set -euo pipefail

echo "=== 0. Sanity check: are we really in WSL2? ==="
if ! grep -qi microsoft /proc/version; then
  echo "This doesn't look like a WSL2 kernel. Aborting." >&2
  exit 1
fi

echo "=== 1. Base packages ==="
sudo apt update
sudo apt install -y ca-certificates curl wget gpg lsb-release

echo "=== 2. Native Docker Engine (official Docker repo, NOT Docker Desktop) ==="
# NOTE: 'command -v docker' can resolve to Windows' docker.exe via WSL
# interop (exposed by Docker Desktop) even when no real Linux docker is
# installed. Check the dpkg package instead.
if ! dpkg -s docker-ce &>/dev/null; then
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  sudo chmod a+r /etc/apt/keyrings/docker.gpg
  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
    $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
    sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
  sudo apt update
  sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  sudo usermod -aG docker "$USER"
  echo "Docker Engine installed. If you see permission errors below, log out and back into this WSL shell."
else
  echo "Docker already present: $(docker --version)"
fi

if ! sudo service docker status &>/dev/null; then
  sudo service docker start
fi

echo "=== 3. Official ROCm repo (tracking 'latest', not pinned to one version) ==="
sudo mkdir --parents --mode=0755 /etc/apt/keyrings
wget -q https://repo.radeon.com/rocm/rocm.gpg.key -O - | \
  gpg --dearmor | sudo tee /etc/apt/keyrings/rocm.gpg > /dev/null

sudo tee /etc/apt/sources.list.d/rocm.list > /dev/null <<EOF
deb [arch=amd64 signed-by=/etc/apt/keyrings/rocm.gpg] https://repo.radeon.com/rocm/apt/latest noble main
deb [arch=amd64 signed-by=/etc/apt/keyrings/rocm.gpg] https://repo.radeon.com/graphics/latest/ubuntu noble main
EOF

sudo tee /etc/apt/preferences.d/rocm-pin-600 > /dev/null <<EOF
Package: *
Pin: release o=repo.radeon.com
Pin-Priority: 600
EOF

sudo apt update
sudo apt install -y rocm

echo "=== 4. ROCDXG env vars (persisted in .bashrc) ==="
if ! grep -q HSA_ENABLE_DXG_DETECTION ~/.bashrc; then
  {
    echo 'export HSA_ENABLE_DXG_DETECTION=1'
    echo 'export PATH=/opt/rocm/bin:$PATH'
  } >> ~/.bashrc
fi
export HSA_ENABLE_DXG_DETECTION=1
export PATH=/opt/rocm/bin:$PATH

echo ""
echo "=== DONE: Docker + ROCm installed ==="
echo "Next: run 03-install-rocdxg.sh to install the WSL/DXG bridge library"
echo "and run the first GPU sanity check."
