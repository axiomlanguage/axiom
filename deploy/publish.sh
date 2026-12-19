#!/usr/bin/env bash
# Builds the Axiom editor image from one commit and, with --push, pushes it to
# the Zot registry. The same steps as deploy/Containerfile, without BuildKit:
# the image is one static binary on an empty base, so the layer is written
# directly and the OCI layout is assembled here. The digest is known before the
# push; the cluster pins that digest (build once, promote).
#
#   deploy/publish.sh [--commit <sha>] [--out <dir>] [--push]
#
# Needs: git, node/npm, cargo with the targets wasm32-unknown-unknown and
# x86_64-unknown-linux-musl, tar, gzip, sha256sum, jq; crane for --push.
# Set AXIOM_REGISTRY to the registry host and optional port for --push.
# --push expects crane to be logged in to the registry already (see
# deploy/README.md for the publisher identity and its login).
set -euo pipefail

registry="${AXIOM_REGISTRY:-}"
repository="dotnaos/axiom/axiom-editor"
commit=""
out=""
push=0
while [ $# -gt 0 ]; do
  case "$1" in
    --commit) commit="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --push) push=1; : "${AXIOM_REGISTRY:?Set the private registry host and port before pushing}"; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$push" = 1 ] && [ -z "$registry" ]; then
  echo "Set AXIOM_REGISTRY to the registry host and optional port before --push" >&2
  exit 2
fi

here="$(cd "$(dirname "$0")/.." && pwd)"
commit="$(git -C "$here" rev-parse "${commit:-HEAD}^{commit}")"
out="${out:-${XDG_CACHE_HOME:-$HOME/.cache}/axiom-editor-publish/$commit}"
src="$out/src"
layout="$out/oci"

# A clean checkout of exactly this commit: nothing uncommitted reaches the image.
rm -rf "$src" "$layout" "$out/root"
mkdir -p "$out"
git -C "$here" worktree prune
git clone --quiet --no-local --no-checkout "$here" "$src"
git -C "$src" checkout --quiet --detach "$commit"
epoch="$(git -C "$src" log -1 --format=%ct "$commit")"
created="$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ)"

# The page and the core as WebAssembly, then the checks, then the static binary.
export CARGO_TARGET_DIR="$out/target"
export AXIOM_COMMIT="$commit"   # the version the image says (crates/axiom-core/build.rs)
(cd "$src" && npm ci --no-audit --no-fund && npm run build)
(cd "$src" && cargo test --locked --workspace)
(cd "$src" && cargo build --locked --release --target x86_64-unknown-linux-musl -p axiom-cli)
binary="$CARGO_TARGET_DIR/x86_64-unknown-linux-musl/release/axiom"

# Smoke: the binary carries the page and answers.
"$binary" show "$src/README.axiom" --as lines > /dev/null
port=$((20000 + RANDOM % 20000))
"$binary" serve "$src" --port "$port" > "$out/smoke.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in $(seq 50); do
  if node -e "fetch('http://127.0.0.1:$port/').then(r=>r.text()).then(t=>process.exit(t.includes('app.js')?0:1),()=>process.exit(1))"; then
    smoke=ok; break
  fi
  sleep 0.1
done
kill "$server" 2>/dev/null || true
trap - EXIT
[ "${smoke:-}" = ok ] || { echo "smoke test failed, see $out/smoke.log" >&2; exit 1; }

# One layer: /axiom (root, 0755) and /data (10001, 0755), fixed times and order.
mkdir -p "$out/root/data"
install -m 0755 "$binary" "$out/root/axiom"
chmod 0755 "$out/root/data"
common=(--format=posix --pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime
        --mtime="@$epoch" --numeric-owner --sort=name -C "$out/root")
tar -cf "$out/layer.tar" "${common[@]}" --owner=0 --group=0 axiom
tar -rf "$out/layer.tar" "${common[@]}" --owner=10001 --group=10001 data
gzip -n -9 -c "$out/layer.tar" > "$out/layer.tar.gz"

sha() { sha256sum "$1" | cut -d' ' -f1; }
size() { stat -c %s "$1"; }
mkdir -p "$layout/blobs/sha256"
diff_id="$(sha "$out/layer.tar")"
layer="$(sha "$out/layer.tar.gz")"
cp "$out/layer.tar.gz" "$layout/blobs/sha256/$layer"

labels="$(jq -cn --arg rev "$commit" '{
  "org.opencontainers.image.source": "https://github.com/DotNaos/axiom",
  "org.opencontainers.image.revision": $rev,
  "org.opencontainers.image.licenses": "MIT"}')"
jq -cjn --arg created "$created" --arg diff "sha256:$diff_id" --argjson labels "$labels" '{
  architecture: "amd64", os: "linux", created: $created,
  config: {
    User: "10001:10001",
    ExposedPorts: {"4870/tcp": {}},
    Entrypoint: ["/axiom", "serve"],
    Cmd: ["/data", "--bind", "0.0.0.0", "--port", "4870"],
    Labels: $labels
  },
  rootfs: {type: "layers", diff_ids: [$diff]},
  history: [{created: $created, created_by: "deploy/publish.sh"}]
}' > "$out/config.json"
config="$(sha "$out/config.json")"
cp "$out/config.json" "$layout/blobs/sha256/$config"

jq -cjn --arg config "sha256:$config" --argjson csize "$(size "$out/config.json")" \
      --arg layer "sha256:$layer" --argjson lsize "$(size "$out/layer.tar.gz")" \
      --argjson labels "$labels" '{
  schemaVersion: 2,
  mediaType: "application/vnd.oci.image.manifest.v1+json",
  config: {mediaType: "application/vnd.oci.image.config.v1+json", digest: $config, size: $csize},
  layers: [{mediaType: "application/vnd.oci.image.layer.v1.tar+gzip", digest: $layer, size: $lsize}],
  annotations: $labels
}' > "$out/manifest.json"
manifest="$(sha "$out/manifest.json")"
cp "$out/manifest.json" "$layout/blobs/sha256/$manifest"

printf '{"imageLayoutVersion":"1.0.0"}' > "$layout/oci-layout"
jq -cjn --arg digest "sha256:$manifest" --argjson size "$(size "$out/manifest.json")" '{
  schemaVersion: 2,
  manifests: [{mediaType: "application/vnd.oci.image.manifest.v1+json", digest: $digest, size: $size,
               platform: {architecture: "amd64", os: "linux"}}]
}' > "$layout/index.json"

reference="${registry:+$registry/}$repository:sha-$commit"
echo "image   $reference"
echo "digest  sha256:$manifest"
echo "layout  $layout"
if [ "$push" = 1 ]; then
  crane push "$layout" "$reference"
  pushed="$(crane digest "$reference")"
  [ "$pushed" = "sha256:$manifest" ] || { echo "registry digest $pushed differs" >&2; exit 1; }
  echo "pushed  $registry/$repository@$pushed"
fi
