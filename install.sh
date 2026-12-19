#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf 'Axiom install: %s\n' "$*" >&2
  exit 1
}

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

cli_only="${AXIOM_CLI_ONLY:-0}"
if [[ "${1:-}" == "--cli-only" ]]; then cli_only=1; shift; fi
(( $# == 0 )) || fail "Usage: ./install.sh [--cli-only]"
[[ "$cli_only" == 0 || "$cli_only" == 1 ]] || fail "AXIOM_CLI_ONLY must be 0 or 1."
command -v cargo >/dev/null 2>&1 || fail "Rust/Cargo is required to build native axiom. Install Rust, then retry."

command -v rustc >/dev/null 2>&1 || fail "rustc is required to determine the native host target."
native_target=""
while IFS= read -r line; do
  case "$line" in 'host: '*) native_target="${line#host: }" ;; esac
done < <(rustc -vV)
[[ "$native_target" =~ ^[A-Za-z0-9_.-]+$ ]] || fail "Could not determine the native Rust host target."
bin_dir="${AXIOM_BIN_DIR:-${HOME}/.local/bin}"
[[ ! -d "$bin_dir/axiom" ]] || fail "Native destination '$bin_dir/axiom' is a directory; refusing to replace it."

code_cmd=""
if [[ "$cli_only" == 0 ]]; then
  if [[ -n "${AXIOM_CODE:-}" ]]; then
    code_cmd="$AXIOM_CODE"
    command -v "$code_cmd" >/dev/null 2>&1 || fail "VS Code CLI '$code_cmd' was not found."
  elif command -v code-insiders >/dev/null 2>&1; then code_cmd="code-insiders"
  elif command -v code >/dev/null 2>&1; then code_cmd="code"
  fi
fi
if [[ -n "$code_cmd" ]]; then
  command -v node >/dev/null 2>&1 || fail "Node.js 22+ is required to build the extension. Use --cli-only for native axiom."
  command -v npm >/dev/null 2>&1 || fail "npm is required to build the extension."
  node_major="$(node -p 'Number(process.versions.node.split(".")[0])')"
  [[ "$node_major" =~ ^[0-9]+$ ]] || fail "Could not determine the Node.js version."
  (( node_major >= 22 )) || fail "Node.js 22+ is required; found $(node --version)."
  wasm_libdir="$(rustc --print target-libdir --target wasm32-unknown-unknown)" || fail "Could not inspect the wasm32-unknown-unknown Rust target."
  if ! compgen -G "$wasm_libdir/libcore-*.rlib" >/dev/null; then
    command -v rustup >/dev/null 2>&1 || fail "Install the wasm32-unknown-unknown Rust target (rustup target add wasm32-unknown-unknown), or use --cli-only."
    rustup target add wasm32-unknown-unknown || fail "Could not install wasm32-unknown-unknown. Install that Rust target and retry, or use --cli-only."
    compgen -G "$wasm_libdir/libcore-*.rlib" >/dev/null || fail "wasm32-unknown-unknown remains unavailable; install it for this rustc toolchain, or use --cli-only."
  fi
  case "$(basename "$code_cmd")" in
    *insiders*) vscode_scheme="vscode-insiders" ;;
    *) vscode_scheme="vscode" ;;
  esac
fi

# The editor page of `axiom serve` is built into the binary whenever the
# extension is built, or with AXIOM_EDITOR=1 (which needs Node.js 22+ and the
# wasm32 Rust target). Without it `serve` still offers its HTTP interface.
with_editor="${AXIOM_EDITOR:-0}"
[[ "$with_editor" == 0 || "$with_editor" == 1 ]] || fail "AXIOM_EDITOR must be 0 or 1."
[[ -z "$code_cmd" ]] || with_editor=1

tmp="$(mktemp -d "${TMPDIR:-/tmp}/axiom-install.XXXXXX")"
cleanup() {
  rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM

if [[ "$with_editor" == 1 ]]; then
  printf 'Building the editor page...\n'
  (
    cd "$script_dir"
    npm ci --no-audit --no-fund
    npm run build
  )
else
  printf 'axiom serve is built without its editor page (set AXIOM_EDITOR=1 to build it in).\n'
fi
printf 'Building native axiom...\n'
(
  cd "$script_dir"
  cargo build --locked --release -p axiom-cli --target "$native_target" --target-dir "$tmp/target"
)
# Finish every requested build before replacing a previously installed native CLI.
if [[ -n "$code_cmd" ]]; then
  vsix="$tmp/axiom.vsix"
  printf 'Building Axiom VS Code extension...\n'
  (
    cd "$script_dir"
    npm ci --no-audit --no-fund
    npm run package -- --out "$vsix"
  )
fi
[[ ! -d "$bin_dir/axiom" ]] || fail "Native destination '$bin_dir/axiom' is a directory; refusing to replace it."
mkdir -p -- "$bin_dir"
# Stage in the destination filesystem, then atomically replace the executable.
native_stage="$(mktemp "$bin_dir/.axiom-install.XXXXXX")"
trap 'rm -f -- "$native_stage"; cleanup' EXIT HUP INT TERM
native_name=axiom
case "$native_target" in *windows*) native_name=axiom.exe ;; esac
install -m 755 "$tmp/target/$native_target/release/$native_name" "$native_stage"
# Check again immediately before mv: never interpret a directory as an output folder.
[[ ! -d "$bin_dir/axiom" ]] || fail "Native destination '$bin_dir/axiom' became a directory."
mv -f -- "$native_stage" "$bin_dir/axiom"
printf 'Native axiom installed: %s/axiom\n' "$bin_dir"
case ":$PATH:" in *":$bin_dir:"*) ;; *) printf 'Add %s to PATH to run axiom.\n' "$bin_dir" ;; esac
if [[ "$with_editor" == 1 && "${AXIOM_LOCAL_EDITOR:-1}" != 0 ]]; then
  "$bin_dir/axiom" setup --local-editor || printf 'Local editor was not started. The command is installed.\n' >&2
fi

if [[ -z "$code_cmd" ]]; then
  printf 'Standalone installation complete. Native axiom needs neither Node.js nor VS Code at runtime.\n'
  exit 0
fi
printf 'Installing Axiom VS Code extension...\n'
"$code_cmd" --install-extension "$vsix" --force
printf 'Opening Axiom Agent Plugin installation...\n'
plugin_url="${vscode_scheme}://chat-plugin/install?source=DotNaos/axiom"
if [[ -n "${VSCODE_IPC_HOOK_CLI:-}" ]]; then
  # Remote CLI does not support --open-url and treats its argument as a file.
  "$code_cmd" --openExternal -- "$plugin_url"
elif [[ -n "${WSL_DISTRO_NAME:-}" || -n "${WSL_INTEROP:-}" ]]; then
  # Outside an integrated terminal, dispatch to the Windows protocol handler.
  command -v powershell.exe >/dev/null 2>&1 || fail "Cannot open the plugin URL: powershell.exe is not available in WSL."
  powershell.exe -NoProfile -NonInteractive -Command "\$ErrorActionPreference = 'Stop'; Start-Process -FilePath '$plugin_url'"
elif [[ "$(uname -s)" == Darwin ]]; then
  open "$plugin_url"
else
  "$code_cmd" --open-url -- "$plugin_url"
fi
printf '\nAxiom CLI and extension installed. Confirm the Agent Plugin trust/install prompt in VS Code if it appears.\n'
