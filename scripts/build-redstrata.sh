#!/usr/bin/env bash
# Clone and build 0FL01/RedStrata (strata-poly) for ROCm HIP inside WSL2.
# Run inside a login shell: bash -l scripts/build-redstrata.sh
set -euo pipefail

REDSTRATA_DIR="${REDSTRATA_DIR:-$HOME/RedStrata}"
GPU_ARCH="${GPU_ARCH:-gfx1031}"
ROCM_PATH="${ROCM_PATH:-/opt/rocm}"
JOBS="${JOBS:-$(nproc)}"

if [[ ! -d "$REDSTRATA_DIR/.git" ]]; then
  git clone https://github.com/0FL01/RedStrata "$REDSTRATA_DIR"
fi
cd "$REDSTRATA_DIR"

# Shallow-clone llama.cpp so CMake FetchContent does not download full git history
if [[ ! -d "$REDSTRATA_DIR/third_party_llamacpp/.git" ]]; then
  git clone --depth 1 https://github.com/ggml-org/llama.cpp "$REDSTRATA_DIR/third_party_llamacpp"
fi

# Create Python venv and install RedStrata + GGUF helper dependencies
if [[ ! -d "$REDSTRATA_DIR/.venv" ]]; then
  python3 -m venv "$REDSTRATA_DIR/.venv"
fi
# shellcheck disable=SC1091
source "$REDSTRATA_DIR/.venv/bin/activate"
pip install --upgrade pip
if [[ -f requirements.txt ]]; then
  pip install -r requirements.txt
fi
pip install gguf

# Configure and build strata-poly with HIP
cmake -S . -B build-inkling \
  -DCMAKE_BUILD_TYPE=Release \
  -DSTRATA_ENABLE_HIP=ON \
  -DSTRATA_ENABLE_CUDA=OFF \
  -DCMAKE_HIP_ARCHITECTURES="$GPU_ARCH" \
  -DCMAKE_HIP_COMPILER="${ROCM_PATH}/llvm/bin/clang++" \
  -DCMAKE_PREFIX_PATH="$ROCM_PATH" \
  -DSTRATA_GGML_DIR="$REDSTRATA_DIR/third_party_llamacpp"

cmake --build build-inkling --target strata-poly -j"$JOBS"
ls -lh "$REDSTRATA_DIR/build-inkling/strata-poly"
echo "[build-redstrata] Built $REDSTRATA_DIR/build-inkling/strata-poly for $GPU_ARCH"
