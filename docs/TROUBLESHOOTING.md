# Troubleshooting

This stack is genuinely new (AMD only announced production ROCDXG support for
Strix Halo on WSL2 in 2026), so most of this document is failure modes that
were actually hit and root-caused while building this repo, in case you run
into the same thing.

## "Exited (255)" a bit after `docker run -d ...` succeeds, no error in `docker logs`

**Symptom:** you start the ComfyUI container in the background, it logs
`Starting server` / `To see the GUI go to: http://0.0.0.0:8188`, everything
looks fine - then anywhere from ~15s to a few minutes later,
`docker ps -a` shows `Exited (255)`, with no Python traceback, no OOM
message, nothing actionable in the container's own logs.

**Root cause:** this is *not* a crash of ComfyUI, ROCm, or your GPU. It's a
known WSL2 + systemd behavior: when the **last** `wsl.exe` session exits,
the whole distro is torn down, taking every background process - including
`docker run -d` containers - down with it. Tracked upstream:

- [microsoft/WSL#8854](https://github.com/microsoft/WSL/issues/8854)
- [microsoft/WSL#9667](https://github.com/microsoft/WSL/issues/9667)
- [microsoft/WSL#13435](https://github.com/microsoft/WSL/issues/13435)

You can confirm this is what's happening by checking systemd's own log
right before the exit timestamp:

```bash
wsl -d Ubuntu-24.04 -- journalctl -b -1 --no-pager | grep -i "powering down"
```

If you see `System is powering down.` / `The system will power off now!`
a few seconds before your container's exit time, this is it.

**Fix:** keep at least one `wsl.exe` session open for as long as you want
the container to keep running. `start-comfyui.ps1` in this repo does this
automatically (a hidden `wsl.exe -d Ubuntu-24.04 -- sleep infinity`
process). If you're scripting your own flow instead of using these scripts,
add the same thing before your `docker run -d`, and clean it up afterward
(`stop-comfyui.ps1`, or just kill the `wsl.exe` process) so the VM - and the
RAM ceiling reserved for it in `.wslconfig` - gets released back to Windows
when you're done.

Verify on your own machine (and verify the fix) with:

```powershell
.\scripts\diagnostics\test-idle-stability.ps1                  # reproduces the failure
.\scripts\diagnostics\test-idle-stability.ps1 -UseKeepAlive     # confirms the fix
```

## `torch.cuda.is_available()` is `False`, or `rocminfo` shows no `gfx*` agent

Check in this order:

1. **Driver version.** ROCDXG requires Adrenalin ≥26.2.2 on the Windows
   side. Check `Get-CimInstance Win32_VideoController | Select DriverVersion,
   DriverDate` in PowerShell; if it predates Feb 2026, update the AMD driver
   first.
2. **ROCDXG actually installed.** `wsl -d Ubuntu-24.04 -- rocminfo` should
   show a `gfx1151` (or your APU's target) entry even *outside* Docker. If
   it doesn't, re-run `scripts/setup/03-install-rocdxg.sh` and check its
   output for errors.
3. **Wrong library mount paths.** Different container images expect
   different conventions:
   - `rocm/pytorch` and similar apt-based ROCm images want
     `libdxcore.so`/`librocdxg.so` remapped to `/usr/lib/...` inside the
     container (see `scripts/diagnostics/quick-gpu-check.sh`).
   - `kyuz0/amd-strix-halo-comfyui` (pip `rocm-sdk` build) wants an
     **identity mount** instead: `-v /usr/lib/wsl:/usr/lib/wsl:ro` and
     `-v /opt/rocm-X.Y.Z:/opt/rocm-X.Y.Z:ro` plus
     `LD_LIBRARY_PATH=/usr/lib/wsl/lib:/opt/rocm-X.Y.Z/lib`. Mounting it
     the first way silently fails with `dlopen(libdxcore.so) failed` deep
     in the logs.

   If you're not sure which convention an image needs, check its own
   `rocm-smi`/`rocminfo` binary's location and try both.
4. **Multi-GPU laptops (iGPU + dGPU).** ROCDXG's `dids.conf` is a device-ID
   allowlist specifically meant to handle this: it filters to AMD device
   IDs, so an NVIDIA/Intel discrete GPU exposed alongside the APU via
   `/dev/dxg` shouldn't cause ambiguity. If you do see a wrong device
   selected, check `dids.conf` at `/opt/rocm*/share/rocdxg/dids.conf`.

## `ERROR:root:Driver not initialized (amdgpu not found in modules)` from `rocm-smi`

This is expected and harmless under ROCDXG - there genuinely is no
`amdgpu` kernel module in the WSL2 guest (the real driver lives on the
Windows host side; ROCDXG bridges to it via `/dev/dxg`).`rocm-smi`
specifically doesn't know how to read GPU stats through that bridge and
just errors out; it does **not** indicate ROCm/HIP itself is broken. Use
`rocminfo` or a real `torch.cuda` check instead to verify GPU access.

## WSL2 only sees ~50% of your physical RAM

WSL2 defaults to roughly half the host's RAM (or 8GB, whichever is larger)
when no `.wslconfig` exists. Check what your guest actually sees:

```bash
wsl -d Ubuntu-24.04 -- free -h
```

MiniMax H3's peak memory usage (text encoder + diffusion model + video/audio
VAE + attention/activation buffers during actual sampling, not just the
static loaded weights) can comfortably exceed that default ceiling on a
128GB machine. Create/edit `%USERPROFILE%\.wslconfig`:

```ini
[wsl2]
memory=112GB
```

(Leave a few GB of headroom for Windows itself - don't set this to your
full physical RAM.) Then `wsl --shutdown` and restart for it to take
effect. Note this alone does **not** fix the idle-shutdown issue above -
they're two separate problems that happened to surface around the same
time while building this repo.

## First generation after starting the container takes several extra minutes

The image JIT-compiles Triton/HIP kernels on first use per container
lifetime (visible in `docker logs` as gcc/clang warnings about
`hip_utils.c`). Subsequent generations in the same running container are
much faster. This is normal, not a hang - `generate-video.ps1` will keep
polling and report elapsed time.

## Docker Desktop is still installed and confusing things

This repo intentionally uses a **native Docker Engine** installed inside
WSL2 (`scripts/setup/02-install-docker-and-rocm.sh`), not Docker Desktop.
If Docker Desktop is also installed, two things to watch for:

- `command -v docker` inside WSL can resolve to Windows' `docker.exe` via
  WSL interop (which Docker Desktop exposes on the Windows `PATH`), even
  when no real Linux `docker-ce` package is installed. Check with
  `dpkg -s docker-ce`, not `command -v docker`.
- If you ever open Docker Desktop's settings, do **not** enable "WSL
  integration" for the distro this repo uses - it will fight with the
  native `docker.service` for the same socket/containers.
