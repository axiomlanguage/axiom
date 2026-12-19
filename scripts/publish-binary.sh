#!/usr/bin/env bash
# Builds the `axiom` command for this machine from one commit and, with
# --upload, attaches it to the release `build-<commit>` of the repository, so
# get.sh can install it without a build. There is no CI: run it by hand on
# each kind of machine that should get a ready binary.
#
#   scripts/publish-binary.sh [--commit <sha>] [--out <dir>] [--upload] [--no-extension]
#
# The binary carries the editor page. Next to it the VS Code extension is
# packed as axiom.vsix, which is the same for every machine: build it on one
# and pass --no-extension on the others; the core as axiom_core.wasm rides with
# it the same way. Needs: git, node/npm, cargo with the
# target wasm32-unknown-unknown, tar; gh signed in for --upload. On Linux it
# builds a static binary when the target x86_64-unknown-linux-musl (or
# aarch64-unknown-linux-musl) is installed.
set -euo pipefail

commit=""
out=""
upload=0
with_extension=1
while [ $# -gt 0 ]; do
  case "$1" in
    --commit) commit="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --upload) upload=1; shift ;;
    --no-extension) with_extension=0; shift ;;
    -h | --help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

here="$(cd "$(dirname "$0")/.." && pwd)"
commit="$(git -C "$here" rev-parse "${commit:-HEAD}^{commit}")"
short="${commit:0:12}"

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform="darwin-arm64"; target="" ;;
  Darwin-x86_64) platform="darwin-x86_64"; target="" ;;
  Linux-x86_64) platform="linux-x86_64"; target="x86_64-unknown-linux-musl" ;;
  Linux-aarch64 | Linux-arm64) platform="linux-aarch64"; target="aarch64-unknown-linux-musl" ;;
  *) echo "no platform name for $(uname -s)-$(uname -m)" >&2; exit 1 ;;
esac
if [ -n "$target" ] && ! rustc --print target-libdir --target "$target" 2>/dev/null | xargs -I{} sh -c 'ls {}/libcore-*.rlib >/dev/null 2>&1'; then
  echo "target $target is not installed; building for the host (not static)" >&2
  target=""
fi

out="${out:-$(mktemp -d "${TMPDIR:-/tmp}/axiom-binary.XXXXXX")}"
mkdir -p "$out/src"
# Exactly this commit: nothing uncommitted reaches the binary.
git -C "$here" archive "$commit" | tar -x -C "$out/src"

export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$out/target}"
# The archive has no .git: the core learns its commit from here (crates/axiom-core/build.rs).
export AXIOM_COMMIT="$commit"
(cd "$out/src" && npm ci --no-audit --no-fund && npm run build)
if [ -n "$target" ]; then
  (cd "$out/src" && cargo build --locked --release -p axiom-cli --target "$target")
  binary="$CARGO_TARGET_DIR/$target/release/axiom"
else
  (cd "$out/src" && cargo build --locked --release -p axiom-cli)
  binary="$CARGO_TARGET_DIR/release/axiom"
fi

# Smoke: it verifies the project's own description and carries the page.
"$binary" verify "$out/src/README.axiom" > /dev/null
grep -q "trace-cables" "$binary" || { echo "the binary does not carry the editor page" >&2; exit 1; }

asset="$out/axiom-$platform"
cp "$binary" "$asset"
if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum "$asset" | cut -d' ' -f1)"
else sum="$(shasum -a 256 "$asset" | cut -d' ' -f1)"
fi
printf '%s  axiom-%s\n' "$sum" "$platform" > "$asset.sha256"
echo "built $asset ($sum) from $short"
files=("$asset" "$asset.sha256")

# The VS Code extension of the same commit, from the build that is already there.
if [ "$with_extension" = 1 ]; then
  vsix="$out/axiom.vsix"
  (cd "$out/src" && npm run package -- --out "$vsix")
  [ -s "$vsix" ] || { echo "packing gave no axiom.vsix" >&2; exit 1; }
  if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum "$vsix" | cut -d' ' -f1)"
  else sum="$(shasum -a 256 "$vsix" | cut -d' ' -f1)"
  fi
  printf '%s  axiom.vsix\n' "$sum" > "$vsix.sha256"
  echo "packed $vsix ($sum) from $short"
  files+=("$vsix" "$vsix.sha256")
  # The portable WebAssembly core reports its own revision through `version`.
  wasm="$out/axiom_core.wasm"
  cp "$out/src/out/src/axiom_core.wasm" "$wasm"
  if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum "$wasm" | cut -d" " -f1)"
  else sum="$(shasum -a 256 "$wasm" | cut -d" " -f1)"
  fi
  printf "%s  axiom_core.wasm\n" "$sum" > "$wasm.sha256"
  files+=("$wasm" "$wasm.sha256")
fi

if [ "$upload" = 1 ]; then
  repository="$(gh repo view "$(git -C "$here" remote get-url origin)" --json nameWithOwner --jq .nameWithOwner)"
  gh api "repos/$repository/commits/$commit" --jq .sha > /dev/null \
    || { echo "$short is not on $repository; push it first" >&2; exit 1; }
  tag="build-$short"
  gh release view "$tag" --repo "$repository" > /dev/null 2>&1 \
    || gh release create "$tag" --repo "$repository" --target "$commit" --prerelease \
      --title "axiom build $short" \
      --notes "Binaries of the axiom command built from $commit by scripts/publish-binary.sh, for get.sh. Not a version of the language."
  gh release upload "$tag" --repo "$repository" --clobber "${files[@]}"
  echo "attached ${files[*]##*/} to $repository release $tag"
fi
