#!/usr/bin/env bash
# llama-swap stop hook for RedStrata strata-poly.
CONFIG="${STRATA_CONFIG:-strata-inkling-2-mini-dspark.json}"
pkill -f "serve.server --engine strata --config ${CONFIG}" || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -f build-inkling/strata-poly >/dev/null || exit 0
  sleep 1
done
pkill -9 -f build-inkling/strata-poly || true
exit 0
