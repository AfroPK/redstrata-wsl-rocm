#!/usr/bin/env bash
# Build librocdxg + matching libhsa-runtime64 from ROCm/rocm-systems for RDNA2 under WSL2.
# Fixes the stock ROCm hang on RDNA2 WDDM by enabling AqlEmulationPm4.
# Run as root inside WSL2 Ubuntu: sudo bash scripts/build-rocdxg-rdna2.sh
set -euo pipefail

SRC_DIR="${SRC_DIR:-/root/src/rocm-systems}"
INSTALL_PREFIX="${INSTALL_PREFIX:-/opt/rocdxg-rdna2}"
ROCM_PATH="${ROCM_PATH:-/opt/rocm}"
# Default: Navi 22 (RX 6750 XT / 6700 XT, gfx1031). Override for other RDNA2 cards.
PCI_DID_LINE="${PCI_DID_LINE:-0x73DF,10,3,1   # Navi22 RX 6750 XT / 6700 XT, gfx1031 (RDNA2)}"
JOBS="${JOBS:-$(nproc)}"

# Auto-detect the newest Windows 10/11 SDK shared include directory mounted under /mnt/c
if [[ -z "${WIN_SDK:-}" ]]; then
  WIN_SDK="$(ls -d "/mnt/c/Program Files (x86)/Windows Kits/10/Include/"*/shared 2>/dev/null | sort -V | tail -n 1 || true)"
fi
if [[ -z "${WIN_SDK:-}" || ! -d "$WIN_SDK" ]]; then
  echo "ERROR: Windows SDK headers not found under '/mnt/c/Program Files (x86)/Windows Kits/10/Include/*/shared'." >&2
  echo "Install the Windows 10/11 SDK on Windows or pass WIN_SDK=/path/to/shared." >&2
  exit 1
fi
echo "[rocdxg-rdna2] Using WIN_SDK=$WIN_SDK"

if [[ ! -d "$ROCM_PATH" ]]; then
  echo "ERROR: $ROCM_PATH not found. Install ROCm 7.13 packages first." >&2
  exit 1
fi

apt-get update -qq
apt-get install -y -qq git curl cmake build-essential pkg-config libelf-dev libnuma-dev libdrm-dev xxd

mkdir -p "$(dirname "$SRC_DIR")"
if [[ ! -d "$SRC_DIR/.git" ]]; then
  git clone --depth 1 --filter=blob:none --sparse https://github.com/ROCm/rocm-systems "$SRC_DIR"
fi
cd "$SRC_DIR"
git sparse-checkout set projects/rocr-runtime shared/amdgpu-windows-interop .dvc

# Fetch the closed WKMI static library referenced by DVC pointer
WKMI_LIB="shared/amdgpu-windows-interop/wkmi/lnx/lib/libwkmi.a"
WKMI_DVC="${WKMI_LIB}.dvc"
if [[ -f "$WKMI_DVC" ]]; then
  MD5="$(awk '/md5:/ {print $2; exit}' "$WKMI_DVC")"
else
  # Tested fallback MD5 from ROCm/rocm-systems commit 35f5680
  MD5="b0c8ce26ed507807da637046d33a3dd8"
fi
echo "[rocdxg-rdna2] Fetching libwkmi.a (md5=$MD5)..."
mkdir -p "$(dirname "$WKMI_LIB")"
curl -fL -o "$WKMI_LIB" "https://therock-dvc.s3.amazonaws.com/rocm-systems/files/md5/${MD5:0:2}/${MD5:2}"

echo "[rocdxg-rdna2] Building libhsakmt / librocdxg..."
mkdir -p "$SRC_DIR/projects/rocr-runtime/libhsakmt/build"
cd "$SRC_DIR/projects/rocr-runtime/libhsakmt/build"
cmake .. \
  -DWIN_SDK="$WIN_SDK" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX"
make -j"$JOBS"

echo "[rocdxg-rdna2] Building matching libhsa-runtime64..."
mkdir -p "$SRC_DIR/projects/rocr-runtime/build"
cd "$SRC_DIR/projects/rocr-runtime/build"
cmake .. \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH="${ROCM_PATH};${ROCM_PATH}/llvm" \
  -DROCM_PATH="$ROCM_PATH" \
  -DIMAGE_SUPPORT=OFF \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX"
make -j"$JOBS"

echo "[rocdxg-rdna2] Installing libraries into $INSTALL_PREFIX..."
mkdir -p "$INSTALL_PREFIX/lib" "$INSTALL_PREFIX/share/rocdxg"
cp -a "$SRC_DIR/projects/rocr-runtime/libhsakmt/build/librocdxg.so"* "$INSTALL_PREFIX/lib/"
cp -a "$SRC_DIR/projects/rocr-runtime/build/libhsa-runtime64.so"* "$INSTALL_PREFIX/lib/"

cat > "$INSTALL_PREFIX/share/rocdxg/dids.conf" <<EOF
# One entry per line: device_id,major,minor,stepping  (decimal or 0x hex; max 256)
#
# 0x7480,11,0,2    # Radeon RX 7600 XT, gfx1102 (hex)
# 29824,11,0,2     # same entry in decimal
${PCI_DID_LINE}
EOF

# Also mirror dids.conf into /opt/rocm/share/rocdxg if that directory exists
if [[ -d "${ROCM_PATH}/share/rocdxg" ]]; then
  cp -f "$INSTALL_PREFIX/share/rocdxg/dids.conf" "${ROCM_PATH}/share/rocdxg/dids.conf"
fi

cat > /etc/profile.d/rocdxg-rdna2.sh <<EOF
# RDNA2 under WSL2: librocdxg + hsa-runtime built from ROCm/rocm-systems (AQL-over-PM4)
export LD_LIBRARY_PATH=${INSTALL_PREFIX}/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
export PATH=${ROCM_PATH}/bin:\$PATH
EOF
chmod 644 /etc/profile.d/rocdxg-rdna2.sh

echo "[rocdxg-rdna2] Done. Start a login shell (bash -l) and run scripts/verify-rocm.sh"
