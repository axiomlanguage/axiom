#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
package="$PWD/target/axiom-workspace.vsix"
case "${1:-}" in
  build)
    npm ci --ignore-scripts --no-fund --no-audit
    cargo build --locked -p axiom-cli
    npm run package -- --ignoreFile .devcontainer/vsixignore --out "$package"
    ;;
  attach)
    if ! command -v code >/dev/null; then
      echo "Install the local VSIX from $package when VS Code connects."
      exit 0
    fi
    stamp="$package.sha256"
    if [[ -f "$stamp" ]] && sha256sum --check --status "$stamp" && code --list-extensions | grep -Fxi 'dotnaos.axiom' >/dev/null; then
      exit 0
    fi
    code --install-extension "$package" --force
    sha256sum "$package" > "$stamp"
    ;;
  *) echo 'Usage: bash .devcontainer/setup.sh build|attach' >&2; exit 2 ;;
esac
