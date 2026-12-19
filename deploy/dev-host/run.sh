#!/usr/bin/env bash
# Axiom editor dev (deploy/README.md, "The dev editor"): start the dev host's current editor on its
# own checkout of `main`. Started by axiom-dev.service; update.sh builds the binary and moves
# `current`. Loopback only: the host's edge puts the names in front of it. The editor has no
# login, so the edge admits the owner's devices only.
set -euo pipefail
umask 077
home="${AXIOM_DEV_HOME:-$HOME/.local/share/dotnaos/axiom-dev}"
port="${PORT:-18351}"
[[ -x "$home/current" ]] || { echo "no binary yet: run update.sh" >&2; exit 1; }
hosts=()
if [[ -n "${AXIOM_DEV_NAMES:-}" ]]; then
  read -r -a names <<< "$AXIOM_DEV_NAMES"
  for name in "${names[@]}"; do hosts+=(--allow-host "$name"); done
fi
exec "$home/current" serve "$home/src" --bind 127.0.0.1 --port "$port" "${hosts[@]}"
