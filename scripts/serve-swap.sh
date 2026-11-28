#!/usr/bin/env bash
# llama-swap launcher for RedStrata strata-poly + DSpark on the port passed as $1.
# Invoke with `bash -l` so /etc/profile.d/rocdxg-rdna2.sh puts /opt/rocdxg-rdna2/lib first in LD_LIBRARY_PATH.
set -euo pipefail

REDSTRATA_DIR="${REDSTRATA_DIR:-$HOME/RedStrata}"
CONFIG="${STRATA_CONFIG:-strata-inkling-2-mini-dspark.json}"
PORT="${1:?port required}"

cd "$REDSTRATA_DIR"
# shellcheck disable=SC1091
source .venv/bin/activate

if [[ -f ./patch-retry.sh ]]; then
  bash ./patch-retry.sh >> server-swap.log 2>&1
fi

exec python -m serve.server \
  --engine strata \
  --config "$CONFIG" \
  --host 127.0.0.1 \
  --port "$PORT" >> server-swap.log 2>&1
