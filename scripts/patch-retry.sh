#!/usr/bin/env bash
# Make RedStrata's "engine died" errors retryable for clients like the Pi coding agent.
# Pi only auto-retries errors whose text matches transient patterns (e.g. 503 / service unavailable).
# Idempotent: safe to run on every server start so RedStrata git updates are re-patched automatically.
set -euo pipefail

REDSTRATA_DIR="${REDSTRATA_DIR:-$HOME/RedStrata}"
cd "$REDSTRATA_DIR/serve" || exit 0
[ -f server.py.orig ] || cp server.py server.py.orig

python3 - <<'PY'
import ast

p = "server.py"
s = open(p, encoding="utf-8").read()
old = '; the next request restarts it"'
new = '; the next request restarts it (503 service unavailable: retry)"'
n = s.count(old)
if n:
    out = s.replace(old, new)
    ast.parse(out)
    open(p, "w", encoding="utf-8").write(out)
    print(f"[patch-retry] made {n} engine-died messages retryable")
elif new not in s:
    print("[patch-retry] WARNING: message not found - RedStrata changed; clients will not auto-retry crashes")
PY
