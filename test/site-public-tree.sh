#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
temp=$(mktemp -d)
trap 'rm -rf -- "$temp"' EXIT
repo=$temp/site
git init -q "$repo"
git -C "$repo" config user.name Test
git -C "$repo" config user.email test@example.invalid
mkdir -p "$repo/docs" "$repo/play"
for f in index.html docs/index.html play/index.html axiom_core.wasm README.md LICENSE CNAME .nojekyll; do
  printf '%s\n' test > "$repo/$f"
done
printf '%s\n' index.html docs/index.html play/index.html axiom_core.wasm > "$temp/site.files"
git -C "$repo" add .
git -C "$repo" commit -qm 'Public website only'
bash "$here/site/assert-public-tree.sh" "$repo" "$temp/site.files"
for leak in get/build docs/leak.vsix install.sh private.txt; do
  mkdir -p "$(dirname "$repo/$leak")"
  printf '%s\n' synthetic > "$repo/$leak"
  git -C "$repo" add -- "$leak"
  git -C "$repo" commit -qm 'Track synthetic file'
  [ -z "$(git -C "$repo" status --porcelain)" ]
  if bash "$here/site/assert-public-tree.sh" "$repo" "$temp/site.files" > "$temp/report" 2>&1; then
    printf 'Gate allowed tracked path: %s\n' "$leak" >&2
    exit 1
  fi
  grep -Fq -- "$leak" "$temp/report"
  git -C "$repo" rm -q -- "$leak"
  git -C "$repo" commit -qm 'Remove synthetic file'
done
printf '%s\n' 'Public tree: clean site accepted; four tracked non-site paths refused.'
