# strix-halo-h3-toolkit

### MiniMax H3 on ComfyUI, ROCm, and WSL2 (AMD Strix Halo / Ryzen AI Max+ 395)

Run [MiniMax H3](https://www.minimax.io/blog/minimax-h3) - MiniMax's
omni-modal model that generates video with **native synchronized audio** -
locally on an AMD Ryzen AI Max+ 395 ("Strix Halo") laptop or mini-PC,
entirely inside Docker on WSL2. Windows stays untouched: no dual boot, no
Docker Desktop, no host-level driver hacks - everything lives in a
disposable container you can delete at any time.

Built and verified end-to-end on a 128GB Ryzen AI Max+ 395 / Radeon 8060S
(gfx1151) machine in August 2026, using AMD's then-newly-production
[ROCDXG](https://github.com/ROCm/librocdxg) WSL bridge.

```
Windows 11
   |
   +-- AMD Adrenalin driver (>= 26.2.2, for ROCDXG)
   |
   +-- WSL2
        |
        +-- Ubuntu 24.04
             |
             +-- ROCDXG            /dev/dxg -> Radeon iGPU (gfx1151)
             |
             +-- Docker Engine (native, NOT Docker Desktop)
                    |
                    +-- ComfyUI + ROCm + MiniMax H3
```

## Why this hardware

On a normal laptop, the GPU has its own dedicated memory, small and
physically separate from system RAM - 16-24GB even on flagship discrete
cards, connected to the CPU/RAM over a comparatively slow PCIe bus. When a
model's weights don't all fit at once, software like ComfyUI "offloads"
the unused parts to system RAM and copies them back over that bus when
needed - trading time for capacity.

Strix Halo doesn't have that separation: the iGPU and CPU share the same
physical memory. There's no small dedicated VRAM pool and no bus to cross.
With 128GB of system RAM installed, the GPU addresses upward of 100GB of
it directly as its own - confirmed in this repo's own test logs
(`Total VRAM 105211 MB` reported by PyTorch on a 128GB machine; see
[*How long does a generation actually take?*](#how-long-does-a-generation-actually-take)
below for more from the same runs).

That's what makes a model like MiniMax H3 - a 32-billion-parameter text
encoder plus a multi-tens-of-GB diffusion model - practical on a laptop at
all: not raw speed (a discrete GPU wins on FLOPs), but not having to fight
a small, separate memory pool to fit it in the first place.

## Why this approach

- **Docker Engine inside WSL2, not Docker Desktop.** Fewer moving parts,
  and `/dev/dxg` passes straight through to the container.
- **A community ComfyUI image** ([`kyuz0/amd-strix-halo-comfyui`](https://hub.docker.com/r/kyuz0/amd-strix-halo-comfyui))
  built and tested specifically for Strix Halo, with a MiniMax H3 Turbo
  LoRA node preinstalled - adapted here for WSL2 (it originally targets
  native Linux's `/dev/kfd`/`/dev/dri`).
- **Only the smallest quantized model weights** needed for text-to-video
  and image-to-video (~43GB, not the ~465GB of every variant in the
  upstream repo).

## Requirements

- Windows 11 with an AMD Ryzen AI 300 "Strix Point" or Ryzen AI Max "Strix
  Halo" APU (this was built/tested on gfx1151).
- AMD Adrenalin driver **26.2.2 or newer** (required by ROCDXG).
- 64GB+ RAM recommended; 128GB gives real headroom. See
  [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) for why WSL2's
  default RAM ceiling is usually too low for this workload.
- ~50GB free disk space for ROCm + the container image + the minimal
  MiniMax H3 weight set.
- Administrator access (only needed once, for the initial WSL install).

## Tested configuration

Every script in this repo was run for real (not just written and assumed to
work) on the exact setup below, over 2026-08-13/14:

| Component | Version / detail |
|---|---|
| Laptop | ASUS ROG Flow Z13 "Kojima" (2026), 128GB unified RAM |
| CPU/APU | AMD Ryzen AI Max+ 395 w/ Radeon 8060S, 16C/32T |
| iGPU | Radeon 8060S, `gfx1151` |
| AMD driver | 32.0.31021.5001 (Adrenalin, dated 2026-06-28) |
| OS | Windows 11 Home, build 26200 (10.0.26200.8875) |
| WSL | 2.7.3.0, kernel 6.6.114.1-1, WSLg 1.0.73 |
| WSL distro | Ubuntu 24.04 LTS |
| Docker | 29.6.2, native Engine (not Docker Desktop) |
| ROCm (WSL host, apt) | 7.2.4 |
| ROCDXG | 1.2.2 (GitHub release `.deb`, not yet in AMD's apt repo at time of testing) |
| ROCm (in `rocm/pytorch` container) | 7.14.0, PyTorch 2.13.0 |
| ROCm (in `kyuz0/amd-strix-halo-comfyui:dev`) | 7.15.0a20260721 (pip `rocm-sdk` build), PyTorch 2.14.0a0 |

If you're on different driver/ROCm/WSL versions, it'll likely still work -
just treat any mismatch as the first thing to check if something in
[`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) doesn't match your
symptoms.

### How long does a generation actually take?

Measured end-to-end on the setup above (`generate-video.ps1`, request to
finished `.mp4`), 4 steps, 864x480, Turbo LoRA:

| Run | Clip length | Wall time |
|---|---|---|
| **Cold** - first job after `start-comfyui.ps1` (loads the 15GB text encoder + 20GB diffusion model, plus one-time Triton/HIP kernel compilation) | 73 frames (~3.0s) | **7m01s** |
| **Warm** - second job in the same still-running container (models already resident in VRAM) | 39 frames (~1.6s) | **2m06s** |

Model loading + first-run kernel compilation is the fixed cost, roughly
independent of clip length; sampling itself scales with steps and frame
count. Keep the container running between generations (skip
`stop-comfyui.ps1` until you're actually done) to stay on the warm path.

## Quick start

All commands below assume you cloned this repo to `C:\dev\strix-halo-h3-toolkit`
(adjust the path in step 1's reminder if yours differs) and are running
PowerShell from the repo root unless noted otherwise.

Two phases: steps 1-4 are **one-time setup** (installs WSL, Docker, ROCm,
ROCDXG, and downloads the model weights - do this once per machine). Steps
5-7 are what you run **every time** you actually want to generate a clip.

### One-time setup

### 1. Install WSL2 + Ubuntu

```powershell
# Run as Administrator
.\scripts\setup\01-install-wsl-distro.ps1
```

Open "Ubuntu-24.04" from the Start menu once and create your Linux
username/password (this one step is unavoidably interactive).

### 2. Install Docker Engine + ROCm inside WSL

```powershell
wsl -d Ubuntu-24.04 -- bash -c "cp -r /mnt/c/dev/strix-halo-h3-toolkit/scripts ~/ && chmod +x ~/scripts/setup/*.sh ~/scripts/diagnostics/*.sh"
wsl -d Ubuntu-24.04
```
Then inside the Ubuntu shell:
```bash
~/scripts/setup/02-install-docker-and-rocm.sh
```

### 3. Install ROCDXG and verify the GPU is visible

```bash
~/scripts/setup/03-install-rocdxg.sh
```

Look for `gfx1151` (or your APU's gfx target) and `GPU available: True` in
the output. **Do not continue past this point if that check fails** -
see [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md).

### 4. Download the MiniMax H3 weights (~43GB)

```bash
~/scripts/setup/04-download-h3-weights.sh
```

Resumable (safe to re-run if your connection drops). See the script's
comments for what each file is and where to get other quantization/R2V
variants if you want them instead.

### Every time you want to generate something

This is the actual day-to-day loop. Steps 1-4 above run once; from here on
it's just three commands per session: start, then either 6a or 6b
depending on how you generated, then stop. Step 5 is where you'll spend
your time - 6 and 7 are one line each.

### 5. Start ComfyUI

```powershell
.\scripts\run\start-comfyui.ps1
```

Wait for it to report ready - it opens your browser at
`http://localhost:8188` automatically. **This is a normal ComfyUI
instance**: load `workflows/minimax_h3_t2v_turbo_template.json` (or any
other workflow), edit the prompt/resolution/whatever directly in the node
graph, hit Queue, watch it run. Nothing MiniMax-H3-specific about the UI
itself - use it exactly like you would any local ComfyUI install.

If you'd rather skip the UI entirely and drive generation from a script
instead (useful for batching or automation), `generate-video.ps1` submits
the same H3 Turbo workflow over ComfyUI's HTTP API and copies its own
result out automatically - see step 6b below. You don't need both; pick
whichever fits what you're doing.

### 6a. Get your file out (if you used the web UI)

ComfyUI's output folder deliberately isn't shared live with Windows (see
*Design notes* below), so files made through the UI stay inside WSL until
you pull them out:

```powershell
.\scripts\run\sync-output.ps1
```

Copies everything new from ComfyUI's output folder into
`<Desktop>\strix-halo-video\` by default (pass `-OutputDir` to send it
somewhere else, e.g. inside this repo). Safe to run as many times as you
want, e.g. once per session.

### 6b. Or generate via the API instead of the UI

```powershell
.\scripts\run\generate-video.ps1
```

Submits the MiniMax H3 Turbo workflow directly, waits for it, and copies
the finished `.mp4` (with synchronized audio) into
`<Desktop>\strix-halo-video\video\` itself - no need to run
`sync-output.ps1` afterward for this path. Run
`Get-Help .\scripts\run\generate-video.ps1 -Full` for every parameter
(custom prompt, resolution, steps, seed, duration, output location,
alternate model files).

### 7. When you're done

```powershell
.\scripts\run\stop-comfyui.ps1
```

This also shuts down the WSL VM to release the RAM reserved for it in
`.wslconfig` back to Windows. Pass `-KeepWslAlive` if you're about to run
another generation shortly.

## Repository structure

```
scripts/
  setup/            One-time installation, run in order (01 -> 04)
  run/              Day-to-day usage: start, sync-output, generate, stop
  diagnostics/       Sanity checks and the WSL keepalive stability test
workflows/
  minimax_h3_t2v_turbo_template.json   For manual use in the ComfyUI web UI
docs/
  TROUBLESHOOTING.md  Everything that went wrong while building this, and why
```

Generated videos do **not** land inside this repo by default - both
`generate-video.ps1` and `sync-output.ps1` write to
`<Desktop>\strix-halo-video\` unless you override `-OutputDir`.

## Design notes / non-obvious decisions

A few things below look arbitrary but exist because the naive version was
tested and failed. See [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md)
for the full story on each.

- **Model and output folders live on WSL's native filesystem**
  (`~/comfy-models`, `~/comfy-output`), never bind-mounted from `/mnt/c/...`.
  A live `/mnt/c` mount under sustained ComfyUI+ROCm load was observed to
  destabilize the WSL VM. Finished videos reach Windows through a one-shot
  copy taken *after* generation completes, not a continuous mount -
  `generate-video.ps1` does this for its own job, `sync-output.ps1` does it
  for anything made through the web UI instead.
- **`start-comfyui.ps1` keeps a hidden `wsl.exe -- sleep infinity` process
  alive** for as long as the container should keep running. Without it,
  WSL2 tears down the whole distro - and your background container with
  it - within roughly a minute of the launching `wsl.exe` call returning
  (a known WSL2+systemd behavior, not specific to this project).
- **`generate-video.ps1`'s workflow JSON was built against ComfyUI's
  `/object_info/<ClassName>` API**, not hand-transcribed from the example
  workflow's positional `widgets_values` array - the latter is easy to get
  subtly wrong for custom nodes and silently sends the wrong parameter.
- **Model filenames default to the smallest quantized variants**
  (`*_pruned_int8_convrot`, `*_nvfp4_awq`) that still produce good T2V/I2V
  output on this hardware, to keep the download and VRAM footprint down.

## Model weights and licensing

The MiniMax H3 weights and Turbo LoRA are distributed separately by
[Comfy-Org](https://huggingface.co/Comfy-Org/MiniMax-H3) and
[larryvrh](https://huggingface.co/larryvrh/MiniMax-H3-Turbo-Lora) under
their own licenses - review those before any commercial use. This repo's
own scripts/docs/workflow-template are MIT licensed (see `LICENSE`); that
does not extend to the model weights or third-party container images it
downloads/references.

## Credits

- [AMD ROCDXG](https://github.com/ROCm/librocdxg) - the WSL2/DXG bridge
  that makes any of this possible.
- [kyuz0/amd-strix-halo-comfyui-toolboxes](https://github.com/kyuz0/amd-strix-halo-comfyui-toolboxes) -
  the base ComfyUI+ROCm image for Strix Halo, adapted here for WSL2.
- [Comfy-Org](https://huggingface.co/Comfy-Org/MiniMax-H3) - MiniMax H3
  ComfyUI weights and the reference example workflow this repo's template
  is based on.
- [larryvrh/ComfyUI-MiniMax-H3-Turbo](https://github.com/larryvrh/ComfyUI-MiniMax-H3-Turbo) -
  the Turbo LoRA and sampler nodes.
- [MiniMax](https://www.minimax.io/blog/minimax-h3) - the H3 model itself.
