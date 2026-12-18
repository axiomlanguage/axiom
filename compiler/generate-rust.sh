#!/usr/bin/env bash
# Preserve the flat Rust-only output used by existing builds.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "usage: $0 axiomc new-directory" >&2
    exit 2
fi
exec "$(dirname "$0")/generate-artifacts.sh" "$1" "$2" --flat-rust
