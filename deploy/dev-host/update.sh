#!/usr/bin/env bash
# Axiom editor dev (deploy/README.md, "The dev editor"): bring the dev host's editor to the newest
# `main`. Runs from the systemd user timer axiom-dev-update.timer. Fetches the branch into the host's
# own checkout, builds the page and the binary there, and restarts axiom-dev.service only when a
# new binary was built. A build that fails, or a binary that does not answer, keeps or restores the
# previous one, so a broken commit never takes the dev editor down. The checkout is also the folder
# the dev editor serves: it always equals the fetched commit, so an edit made there lasts until
# `main` moves.
#
# Env: AXIOM_DEV_HOME (default ~/.local/share/dotnaos/axiom-dev), AXIOM_DEV_REPO (default
# https://github.com/DotNaos/axiom.git; Git uses the host's own credential helper),
# AXIOM_DEV_BRANCH (default main), PORT (default 18351), AXIOM_DEV_JOBS (default 2: the host does
# other work). Tools: `cargo` and `npm` on the path, else a shell from nixpkgs with rustup, nodejs
# and gcc (packages from the cache; the toolchain with the wasm32 target is in ~/.rustup).
set -euo pipefail
umask 077
home="${AXIOM_DEV_HOME:-$HOME/.local/share/dotnaos/axiom-dev}"
repo="${AXIOM_DEV_REPO:-https://github.com/DotNaos/axiom.git}"
branch="${AXIOM_DEV_BRANCH:-main}"
port="${PORT:-18351}"
src="$home/src" releases="$home/releases"
mkdir -p "$releases" "$home/target" "$home/tmp"
exec 9>"$home/update.lock"
flock -n 9 || { echo "update already running"; exit 0; }

if [[ ! -d "$src/.git" ]]; then git clone --quiet --branch "$branch" --single-branch "$repo" "$src"; fi
git -C "$src" fetch --quiet origin "+refs/heads/$branch:refs/remotes/origin/$branch"
target="$(git -C "$src" rev-parse "origin/$branch")"
[[ "$target" =~ ^[0-9a-f]{40}$ ]] || { echo "bad revision" >&2; exit 1; }
current="$(readlink "$home/current" 2>/dev/null || true)"

# The checkout belongs to this host alone: the served files always equal the fetched commit.
if [[ "$(git -C "$src" rev-parse HEAD)" != "$target" ]]; then
  git -C "$src" checkout --quiet --force --detach "$target"
  git -C "$src" clean --quiet -fdx -e node_modules
fi

if [[ "$current" == "releases/$target" && -x "$releases/$target" ]]; then exit 0; fi
# A commit that did not build is not tried again until the branch moves.
if [[ "$(cat "$home/failed" 2>/dev/null || true)" == "$target" ]]; then exit 0; fi

healthy() { # the editor answers /healthz within 20 s
  for _ in $(seq 1 40); do
    if curl -fs -o /dev/null --max-time 2 "http://127.0.0.1:$port/healthz"; then return 0; fi
    sleep 0.5
  done
  return 1
}

export CARGO_TARGET_DIR="$home/target" CARGO_BUILD_JOBS="${AXIOM_DEV_JOBS:-2}" TMPDIR="$home/tmp"
steps='npm ci --no-audit --no-fund --silent && npm run build --silent && cargo build --locked --release -p axiom-cli'
build() {
  cd "$src"
  if command -v cargo > /dev/null && command -v npm > /dev/null; then
    nice -n 15 bash -c "$steps"
  else
    nice -n 15 nix shell nixpkgs#rustup nixpkgs#nodejs nixpkgs#gcc --command bash -c "$steps"
  fi
}
if ! (build) > "$home/build.log" 2>&1; then
  printf '%s\n' "$target" > "$home/failed"
  echo "axiom-dev: ${target:0:12} did not build, see $home/build.log; the editor stays on ${current#releases/}" >&2
  exit 1
fi
install -m 0700 "$CARGO_TARGET_DIR/release/axiom" "$releases/$target.tmp"
mv -f "$releases/$target.tmp" "$releases/$target"

ln -sfn "releases/$target" "$home/current.tmp" && mv -Tf "$home/current.tmp" "$home/current"
printf '%s\n' "$target" > "$home/revision"
systemctl --user restart axiom-dev.service
if ! healthy; then
  echo "axiom-dev did not become healthy on ${target:0:12}" >&2
  printf '%s\n' "$target" > "$home/failed"
  if [[ -n "$current" ]]; then
    ln -sfn "$current" "$home/current.tmp" && mv -Tf "$home/current.tmp" "$home/current"
    basename "$current" > "$home/revision"
    systemctl --user restart axiom-dev.service
  fi
  exit 1
fi
echo "axiom-dev now runs ${target:0:12}"

# Keep the three newest binaries: the running one and two to go back to.
ls -1t "$releases" | tail -n +4 | while read -r old; do
  [[ "releases/$old" == "$(readlink "$home/current")" ]] || rm -f -- "$releases/$old"
done
