<p align="center">
  <img src=".github/assets/header.png" alt="REDSTRATA WSL ROCM: rdna2 on windows · wsl2 hip · inkling + dspark" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/%7B%20guide%20%7D-D6246E?style=for-the-badge&labelColor=0B0608" alt="{ guide }">
  <img src="https://img.shields.io/badge/WSL2%20%C2%B7%20ROCm%207.13-0B0608?style=for-the-badge&labelColor=0B0608" alt="WSL2 · ROCm 7.13">
  <img src="https://img.shields.io/badge/AMD%20RDNA2%20%C2%B7%20HIP-0B0608?style=for-the-badge&labelColor=0B0608" alt="AMD RDNA2 · HIP">
  <img src="https://img.shields.io/badge/status-verified-D6246E?style=for-the-badge&labelColor=0B0608" alt="status: verified">
</p>

<p><img src=".github/assets/section-about.png" alt="01 About" width="100%"></p>

**`{ redstrata-wsl-rocm }`**: End-to-end guide and scripts to run [0FL01/RedStrata](https://github.com/0FL01/RedStrata) (`strata-poly`) on Windows 11 with an AMD RDNA2 GPU through WSL2 ROCm.

I put this together after getting ROCm working in WSL2 on my RX 6750 XT (`gfx1031`) without dual-booting Linux. Stock WSL ROCm packages detect RDNA2 cards and then hang forever on the first kernel dispatch; this guide builds the fixed `librocdxg` + `libhsa-runtime64` pair, compiles RedStrata with HIP, converts the DSpark drafter heads to F16, and wires everything into `llama-swap`. Every phase has an explicit verification gate so either a human or a coding agent can follow it start to finish.

> [!NOTE]
> Tested on Windows 11 (26200) · AMD Adrenalin 26.11.2 (driver `32.0.21045.29003`) · RX 6750 XT 12 GB (`gfx1031`, PCI ID `0x73DF`) · Ryzen 7 5700X · 32 GB RAM · WSL2 `Ubuntu` 26.04 (kernel `6.18.58.1-microsoft-standard-WSL2`) · ROCm 7.13 · RedStrata `cd831df1`.

### Measured speed (RX 6750 XT 12 GB, greedy, thinking low, tok/s)

| Metric | RedStrata WSL (`Q4_0`) | RedStrata WSL (`Q4_0` + DSpark) | `llama.cpp` Windows (`IQ2_XXS` + DSpark) |
|---|---:|---:|---:|
| Decode · short code / prose | 38.1 / 39.8 | 43.6 / 46.1 | 64.6 / 64.3 |
| 16K prompt · prompt reading | 443 | 509 | 184 |
| 16K prompt · decode | 33.3 | 39.8 | 65.9 |

RedStrata reads long prompts **2.4–2.8× faster** on a much larger quant (`Q4_0`, 14.5 GiB vs 7.9 GiB) while decoding at ~60–70% of native `llama.cpp` + DSpark. WSL2 routes RDNA2 queues through `AqlEmulationPm4`, which accounts for the gap vs native Linux numbers.

<p><img src=".github/assets/section-prerequisites.png" alt="02 Prerequisites" width="100%"></p>

**Needs:** Windows 11 · AMD RDNA2 GPU (12 GB+ recommended for `Q4_0`) · Adrenalin driver with WSL support · WSL2 Ubuntu 26.04 · Windows 10/11 SDK (`d3dkmthk.h`) · 24+ GB system RAM (32 GB recommended).

### 1. Windows-side requirements

1. **AMD Adrenalin driver** — install a current Adrenalin release (tested with `26.11.2`).
2. **WSL2 Ubuntu** — install Ubuntu in WSL2 (`wsl --install -d Ubuntu`) and confirm `wsl --version` reports WSL 2 / 3 with a `6.x` kernel.
3. **Windows 10 or 11 SDK** — `libhsakmt` needs the WDDM D3DKMT headers (`d3dkmthk.h`) from Windows. Install the Windows SDK (via Visual Studio Installer or standalone Windows SDK installer) and confirm this folder exists in PowerShell:

```powershell
Get-ChildItem "C:\Program Files (x86)\Windows Kits\10\Include\*\shared\d3dkmthk.h"
```

4. **Increase WSL2 memory limit** — copy [`configs/wslconfig.example`](configs/wslconfig.example) to `C:\Users\<YourWindowsUser>\.wslconfig` (adjust `memory=26GB` to ~80% of your host RAM, leaving at least 6 GB for Windows), then restart WSL:

```ini
[wsl2]
memory=26GB

[experimental]
hostAddressLoopback=true
```

```powershell
wsl --shutdown
```

> [!TIP]
> Put `hostAddressLoopback=true` under `[experimental]`, not `[wsl2]`, or WSL will print an `Unknown key` warning on every invocation.

<p><img src=".github/assets/section-rocm-wsl-fix.png" alt="03 ROCm WSL fix" width="100%"></p>

### Why stock ROCm hangs on RDNA2 in WSL2

Stock `rocdxg-roct` + ROCm 7.13 packages will list `gfx1031` in `rocminfo` once `0x73DF,10,3,1` is added to `dids.conf`, **but any HIP kernel launch or memory copy hangs forever** (with `Warning: Windows driver is old` from the closed thunk proxy).

RDNA2 lacks the hardware compute scheduler expected by the WDDM path. Newer `librocdxg` inside [`ROCm/rocm-systems`](https://github.com/ROCm/rocm-systems) (`projects/rocr-runtime/libhsakmt/src/dxg`) enables `AqlEmulationPm4` when the KMD reports no compute HWS. That newer `librocdxg` **must** be paired with a matching `libhsa-runtime64` built from the same checkout (mixing it with ROCm 7.13's stock `libhsa-runtime64` crashes with `malloc(): invalid size`).

### 1. Install ROCm 7.13 base packages in WSL2 Ubuntu

Inside WSL2 Ubuntu:

```bash
# Add AMD's ROCm Ubuntu 26.04 apt repository
sudo mkdir -p /etc/apt/keyrings
wget -qO- https://repo.amd.com/rocm/rocm.gpg.key | gpg --dearmor | sudo tee /etc/apt/keyrings/rocm.gpg >/dev/null
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/rocm.gpg] https://repo.amd.com/rocm/packages/ubuntu2604/ stable main" \
  | sudo tee /etc/apt/sources.list.d/rocm.list

sudo apt-get update
sudo apt-get install -y \
  amdrocm-base7.13 amdrocm-core7.13-gfx103x amdrocm-core-dev7.13-gfx103x \
  amdrocm-runtime7.13 amdrocm-runtime-dev7.13 \
  amdrocm-llvm7.13 amdrocm-llvm-dev7.13 \
  amdrocm-blas7.13-gfx103x amdrocm-blas-dev7.13-gfx103x \
  amdrocm-hipblas-common-dev7.13-gfx103x \
  amdrocm-developer-tools7.13 amdrocm-sysdeps7.13
```

### 2. Build and install the RDNA2 `librocdxg` + `libhsa-runtime64` override

Clone this repo inside WSL (or access it via `/mnt/...`) and run [`scripts/build-rocdxg-rdna2.sh`](scripts/build-rocdxg-rdna2.sh) as root. System ROCm in `/opt/rocm` is left untouched — the built libraries go into `/opt/rocdxg-rdna2/lib` and `/etc/profile.d/rocdxg-rdna2.sh` prepends them to `LD_LIBRARY_PATH` in login shells (`bash -l`). Delete `/etc/profile.d/rocdxg-rdna2.sh` at any time to revert.

```bash
sudo bash scripts/build-rocdxg-rdna2.sh
```

**Using a different RDNA2 card?** Find your PCI device ID in Windows PowerShell:

```powershell
Get-PnpDevice -Class Display | Get-PnpDeviceProperty -KeyName DEVPKEY_Device_HardwareIds | Select-Object -ExpandProperty Data
```

Look for `DEV_XXXX` (for example `DEV_73DF` → `0x73DF`) and pass `PCI_DID_LINE` before running the script:

| Card family | PCI ID | `gfx` arch | `PCI_DID_LINE` |
|---|---|---|---|
| RX 6750 XT / 6700 XT (Navi 22) | `0x73DF` | `gfx1031` | `0x73DF,10,3,1` *(default)* |
| RX 6800 / 6800 XT / 6900 XT (Navi 21) | `0x73BF` | `gfx1030` | `0x73BF,10,3,0` |
| RX 6600 / 6600 XT (Navi 23) | `0x73FF` | `gfx1032` | `0x73FF,10,3,2` |
| RX 6650 XT (Navi 23) | `0x73EF` | `gfx1032` | `0x73EF,10,3,2` |

```bash
# Example for RX 6800 XT:
sudo PCI_DID_LINE="0x73BF,10,3,0" bash scripts/build-rocdxg-rdna2.sh
```

### 3. Verify GPU dispatch (mandatory gate)

Open a **login shell** (`bash -l`) and run [`scripts/verify-rocm.sh`](scripts/verify-rocm.sh):

```bash
bash -l scripts/verify-rocm.sh
# Override GPU_ARCH if not gfx1031:
# GPU_ARCH=gfx1030 bash -l scripts/verify-rocm.sh
```

**Expected result:**
- `rocminfo` prints your GPU marketing name (e.g. `AMD Radeon RX 6750 XT`) and `gfx1031`.
- `HIP vadd: PASS` completes within a few seconds and prints memory bandwidth (e.g. `~340 GB/s` on RX 6750 XT).
- If `vadd` hangs for >30 s, `/opt/rocdxg-rdna2/lib` is not first in `LD_LIBRARY_PATH` — check `echo $LD_LIBRARY_PATH` and make sure you used `bash -l`.

<p><img src=".github/assets/section-redstrata-build.png" alt="04 RedStrata build" width="100%"></p>

Run [`scripts/build-redstrata.sh`](scripts/build-redstrata.sh) inside a login shell. It:
1. Clones `0FL01/RedStrata` to `~/RedStrata`.
2. Shallow-clones `ggml-org/llama.cpp` to `~/RedStrata/third_party_llamacpp` so CMake's `FetchContent` does not pull the full git history.
3. Creates `~/RedStrata/.venv`, installs `requirements.txt` plus `gguf`.
4. Builds `build-inkling/strata-poly` with HIP enabled (`-DSTRATA_ENABLE_HIP=ON`, `-DSTRATA_ENABLE_CUDA=OFF`, `-DCMAKE_HIP_COMPILER=/opt/rocm/llvm/bin/clang++`).

```bash
# Default GPU_ARCH=gfx1031
bash -l scripts/build-redstrata.sh

# Or specify your architecture:
GPU_ARCH=gfx1030 bash -l scripts/build-redstrata.sh
```

**Expected result:** `~/RedStrata/build-inkling/strata-poly` exists (~30+ MB executable) and exits cleanly on `--help`.

<p><img src=".github/assets/section-models-and-dspark.png" alt="05 Models and DSpark" width="100%"></p>

### 1. Download the base model

Store models on the **WSL native ext4 filesystem** (`~/models/`), not `/mnt/c/` — 9p cross-FS reads are drastically slower during load and expert swaps.

Download `Inkling-2-Mini-Q4_0.gguf` (bartowski's quant, ~14.5 GiB) into `~/models/Inkling-2-Mini-Q4_0.gguf`.

### 2. Download and convert the DSpark drafter (optional, +15% decode speed)

> [!IMPORTANT]
> Unsloth's newer `dspark-Inkling-2-Mini-Q8_0.gguf` uses a different tensor layout that `strata-poly` rejects. Use the **`_Old`** Q8_0 file (`dspark-Inkling-2-Mini-Q8_0_Old.gguf`), which has the right tensor layout — then convert its three `BF16` head tensors (`markov_w1`) to `F16` because `strata-poly` requires `F16` heads.

Run [`scripts/convert-dspark-f16.py`](scripts/convert-dspark-f16.py) using RedStrata's venv:

```bash
~/RedStrata/.venv/bin/python scripts/convert-dspark-f16.py \
  ~/models/dspark-Inkling-2-Mini-Q8_0_Old.gguf \
  ~/models/dspark-Inkling-2-Mini-Q8_0-F16-head.gguf
```

**Expected result:** prints `F16:` for the converted `BF16` tensors, passes finite/range assertions (`|x| < 65504`), and writes `~/models/dspark-Inkling-2-Mini-Q8_0-F16-head.gguf` (~384 MB).

### 3. Install the RedStrata config JSON

Copy either [`configs/strata-inkling-2-mini-dspark.json`](configs/strata-inkling-2-mini-dspark.json) (recommended) or [`configs/strata-inkling-2-mini.json`](configs/strata-inkling-2-mini.json) into `~/RedStrata/` and replace `YOUR_USER` with your WSL username:

```bash
cp configs/strata-inkling-2-mini-dspark.json ~/RedStrata/
sed -i "s|YOUR_USER|$USER|g" ~/RedStrata/strata-inkling-2-mini-dspark.json
```

Key flags in the config (tuned for a 12 GB RDNA2 card):
- `--max-context 200000 --kv q8_0` — 200K context window with Q8_0 KV cache.
- `--vram-reserve-mib 2048` — leaves 2 GiB VRAM headroom for WDDM + Windows desktop compositor.
- `--expert-swaps 64 --conversation-cache-mib 0` — keeps MoE expert swapping fast without ballooning RAM.
- `STRATA_INKLING_DECODE_CHUNKS=160` + `DEBUG_HIP_DYNAMIC_QUEUES=0` — stable RDNA2 decode attention.
- `"log": "/home/<user>/RedStrata/engine-swap.log"` — writes engine stderr/diagnostics to a dedicated log file.

<p><img src=".github/assets/section-serve-and-integrate.png" alt="06 Serve and integrate" width="100%"></p>

### Option A: Run standalone (OpenAI-compatible API on Windows `127.0.0.1:8091`)

From WSL2 (`bash -l`):

```bash
cd ~/RedStrata && source .venv/bin/activate
python -m serve.server \
  --engine strata \
  --config strata-inkling-2-mini-dspark.json \
  --host 127.0.0.1 --port 8091
```

From Windows (PowerShell or Git Bash), test the endpoint:

```bash
curl -s http://127.0.0.1:8091/v1/models
```

### Option B: Wire into `llama-swap` on Windows (recommended)

1. Copy the launcher, stopper, and retry patch into `~/RedStrata/`:

```bash
cp scripts/serve-swap.sh scripts/stop-swap.sh scripts/patch-retry.sh ~/RedStrata/
chmod +x ~/RedStrata/serve-swap.sh ~/RedStrata/stop-swap.sh ~/RedStrata/patch-retry.sh
```

2. Add the model entry from [`configs/llama-swap-entry.yaml`](configs/llama-swap-entry.yaml) to `C:\llama-swap\config.yaml` (replace `YOUR_USER` with your WSL username):

```yaml
  "inkling2-mini-redstrata":
    name: "Inkling 2 Mini Q4_0 (RedStrata WSL + DSpark)"
    cmd: C:\Windows\System32\wsl.exe -d Ubuntu -u YOUR_USER -- bash -l /home/YOUR_USER/RedStrata/serve-swap.sh ${PORT}
    cmdStop: C:\Windows\System32\wsl.exe -d Ubuntu -u YOUR_USER -- bash /home/YOUR_USER/RedStrata/stop-swap.sh
    checkEndpoint: /v1/models
```

3. **Auto-retry patch for coding agents (Pi, etc.):** If `strata-poly` ever aborts mid-turn (`SIGABRT`, exit `-6`), RedStrata restarts it automatically on the next request — but its default error string (`"...; the next request restarts it"`) is not recognized as transient by clients like Pi. `serve-swap.sh` runs `patch-retry.sh` on every start (idempotently), appending `(503 service unavailable: retry)` to those messages so clients retry cleanly and finish the turn. If you also use Pi, you can raise `retry.maxRetries` to `5` in `~/.pi/agent/settings.json`.

<p><img src=".github/assets/section-agent-checklist.png" alt="07 Agent checklist" width="100%"></p>

If you are an **autonomous coding agent** executing this setup on a user's Windows PC, follow these gates in order and do not skip a failing gate:

| Gate | Command | Pass condition |
|---|---|---|
| **G1 · Windows SDK** | `powershell -NoProfile -Command "Test-Path 'C:\Program Files (x86)\Windows Kits\10\Include\*\shared\d3dkmthk.h'"` | Returns `True` |
| **G2 · WSL2 memory** | `wsl.exe -d Ubuntu -- free -g` | Total RAM ≥ 24 GiB (for 14.5 GiB `Q4_0` model) |
| **G3 · ROCm + RDNA2 fix** | `wsl.exe -d Ubuntu -- bash -l /path/to/scripts/verify-rocm.sh` | `rocminfo` shows `gfx103x` AND `HIP vadd: PASS` within 30 s |
| **G4 · RedStrata binary** | `wsl.exe -d Ubuntu -- test -x ~/RedStrata/build-inkling/strata-poly` | Exit code `0` |
| **G5 · Models present** | `wsl.exe -d Ubuntu -- ls -lh ~/models/Inkling-2-Mini-Q4_0.gguf ~/models/dspark-Inkling-2-Mini-Q8_0-F16-head.gguf` | Both files exist (~15G and ~384M) |
| **G6 · Live inference** | `curl -s http://127.0.0.1:<PORT>/v1/chat/completions -H "Content-Type: application/json" -d '{"model":"inkling-2-mini","messages":[{"role":"user","content":"Reply with OK"}],"max_tokens":16}'` | HTTP 200 with non-empty completion |

### Fast troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `rocminfo` works, HIP kernel hangs forever | Stock `librocdxg` loaded instead of `/opt/rocdxg-rdna2/lib` | Always invoke WSL commands with `bash -l` so `/etc/profile.d/rocdxg-rdna2.sh` runs |
| `malloc(): invalid size` on HIP init | New `librocdxg` mixed with stock ROCm 7.13 `libhsa-runtime64` | Ensure both `librocdxg.so*` and `libhsa-runtime64.so*` are in `/opt/rocdxg-rdna2/lib` |
| `SetTrapHandler ... rejected by KMD` in `engine-swap.log` | Normal on WSL2 WDDM | Harmless — GPU faults fall back to stall detection |
| DSpark draft model rejected at load | Wrong GGUF layout or BF16 head tensors | Use `_Old` Q8_0 file and run `scripts/convert-dspark-f16.py` |
| `git pull` in `~/RedStrata` fails on `serve/server.py` | `patch-retry.sh` modified `serve/server.py` | Run `git checkout serve/server.py && git pull`; next `serve-swap.sh` start re-applies the patch |
| Git Bash mangles `/home/...` when calling `wsl.exe` | MSYS path conversion | Prefix commands with `MSYS_NO_PATHCONV=1` |

<p><img src=".github/assets/section-notes.png" alt="08 Notes" width="100%"></p>

- **Windows path note:** when launching `wsl.exe` from Git Bash on Windows, always set `MSYS_NO_PATHCONV=1` so Git Bash does not rewrite Linux paths like `/home/...` or `/opt/...`.
- **Reverting ROCm override:** `/opt/rocm` is never overwritten. Delete `/etc/profile.d/rocdxg-rdna2.sh` and `/opt/rocdxg-rdna2` to return to stock ROCm 7.13.
- **Updating RedStrata:** `cd ~/RedStrata && git checkout serve/server.py && git pull`, then rebuild with `cmake --build build-inkling --target strata-poly -j$(nproc)`.
- **Credits & license:** RedStrata by [0FL01](https://github.com/0FL01/RedStrata) · ROCm WSL interop by [ROCm/rocm-systems](https://github.com/ROCm/rocm-systems) · `llama-swap` by [mostlygeek](https://github.com/mostlygeek/llama-swap) · Guide & scripts released under the [MIT License](LICENSE).

<p align="center">
  <img src=".github/assets/footer.png" alt="play games · make games" width="100%">
</p>
