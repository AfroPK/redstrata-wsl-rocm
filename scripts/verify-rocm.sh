#!/usr/bin/env bash
# Verify that WSL2 ROCm sees the RDNA2 GPU and actually completes a HIP kernel dispatch without hanging.
# Run inside a login shell: bash -l scripts/verify-rocm.sh
set -euo pipefail

GPU_ARCH="${GPU_ARCH:-gfx1031}"

echo "=== 1. Check LD_LIBRARY_PATH ==="
echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-<unset>}"
if [[ "${LD_LIBRARY_PATH:-}" != *"/opt/rocdxg-rdna2/lib"* ]]; then
  echo "WARNING: /opt/rocdxg-rdna2/lib is not in LD_LIBRARY_PATH. Run inside a login shell (bash -l)." >&2
fi

echo "=== 2. Check rocminfo ==="
rocminfo | grep -E "Name:|Marketing Name:" | head -n 12

echo "=== 3. Compile and run HIP vector-add smoke test (${GPU_ARCH}) ==="
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/vadd.hip" <<'EOF'
#include <hip/hip_runtime.h>
#include <cstdio>
#include <vector>

__global__ void vadd(const float* a, const float* b, float* c, int n) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  if (i < n) c[i] = a[i] + b[i];
}

#define HIP_CHECK(call) do { \
  hipError_t err = (call); \
  if (err != hipSuccess) { \
    fprintf(stderr, "HIP error %d (%s) at line %d\n", int(err), hipGetErrorString(err), __LINE__); \
    return 1; \
  } \
} while (0)

int main() {
  const int N = 16 * 1024 * 1024;
  const size_t bytes = size_t(N) * sizeof(float);
  std::vector<float> ha(N, 1.5f), hb(N, 2.5f), hc(N, 0.0f);
  float *da = nullptr, *db = nullptr, *dc = nullptr;
  HIP_CHECK(hipMalloc(&da, bytes));
  HIP_CHECK(hipMalloc(&db, bytes));
  HIP_CHECK(hipMalloc(&dc, bytes));
  HIP_CHECK(hipMemcpy(da, ha.data(), bytes, hipMemcpyHostToDevice));
  HIP_CHECK(hipMemcpy(db, hb.data(), bytes, hipMemcpyHostToDevice));

  hipEvent_t s, e;
  HIP_CHECK(hipEventCreate(&s));
  HIP_CHECK(hipEventCreate(&e));
  HIP_CHECK(hipEventRecord(s));
  hipLaunchKernelGGL(vadd, dim3((N + 255) / 256), dim3(256), 0, 0, da, db, dc, N);
  HIP_CHECK(hipGetLastError());
  HIP_CHECK(hipEventRecord(e));
  HIP_CHECK(hipEventSynchronize(e));

  float ms = 0.0f;
  HIP_CHECK(hipEventElapsedTime(&ms, s, e));
  HIP_CHECK(hipMemcpy(hc.data(), dc, bytes, hipMemcpyDeviceToHost));

  int bad = 0;
  for (int i = 0; i < N; i += 4099) if (hc[i] != 4.0f) bad++;
  double gbps = (3.0 * double(bytes)) / (double(ms) * 1e6);
  printf("HIP vadd: %s (%.2f ms, %.1f GB/s)\n", bad == 0 ? "PASS" : "FAIL", ms, gbps);

  HIP_CHECK(hipEventDestroy(s));
  HIP_CHECK(hipEventDestroy(e));
  HIP_CHECK(hipFree(da));
  HIP_CHECK(hipFree(db));
  HIP_CHECK(hipFree(dc));
  return bad == 0 ? 0 : 1;
}
EOF

hipcc -O3 --offload-arch="$GPU_ARCH" "$TMP_DIR/vadd.hip" -o "$TMP_DIR/vadd"
timeout 30 "$TMP_DIR/vadd"
