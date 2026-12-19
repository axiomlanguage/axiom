#!/usr/bin/env bash
# Puts one build of the `axiom` command into the folder get/ of the public
# pages, so https://axlang.dev/get holds it and the install command of the
# homepage installs without a GitHub account (2026-12-10). The build
# is a release `build-<commit>` of this repository made by
# scripts/publish-binary.sh; nothing is built here.
#
#   scripts/publish-get.sh --release build-<commit> [--pages <checkout>] [--push]
#
# get/ then holds, and nothing else:
#   build                       the commit of the build, on one line
#   get.sh                      get.sh of that commit
#   axiom-<platform>, .sha256   each binary the release carries
#   axiom.vsix, .sha256         the VS Code extension
#
# --pages  a checkout of os-spaces/axlang.dev; left out, the one site/publish.sh
#          keeps below ~/.cache/axiom-site (or XDG_CACHE_HOME)
# --push   commit there and push its main; without it the files are only
#          written, so the result can be looked at first. Pushing makes the
#          command public: only on the owner's approval that the repository is public.
#
# Needs: git, gh signed in (it reads the release), tar.
set -euo pipefail

pages_repository="https://github.com/os-spaces/axlang.dev.git"
domain="axlang.dev"
release=""
pages=""
push=0
while [ $# -gt 0 ]; do
  case "$1" in
    --release) release="$2"; shift 2 ;;
    --pages) pages="$2"; shift 2 ;;
    --push) push=1; shift ;;
    -h | --help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
if [ "$push" -eq 1 ]; then
  echo "Native downloads are private; publishing them to GitHub Pages is disabled." >&2
  exit 1
fi
[[ "$release" =~ ^build-[0-9a-f]{12}$ ]] || { echo "--release build-<12 hex> is needed" >&2; exit 2; }

here="$(cd "$(dirname "$0")/.." && pwd)"
repository="$(gh repo view "$(git -C "$here" remote get-url origin)" --json nameWithOwner --jq .nameWithOwner)"
commit="$(gh release view "$release" --repo "$repository" --json targetCommitish --jq .targetCommitish)"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || { echo "$release names no commit (target: $commit)" >&2; exit 1; }
[ "${commit:0:12}" = "${release#build-}" ] || { echo "$release was made from ${commit:0:12}" >&2; exit 1; }
git -C "$here" cat-file -e "$commit^{commit}" 2>/dev/null || { echo "${commit:0:12} is not in this checkout; fetch it first" >&2; exit 1; }
# Only a build whose get.sh and setup know the downloads can be put there.
git -C "$here" show "$commit:get.sh" | grep -q INSTALL_BASE \
  && git -C "$here" show "$commit:crates/axiom-cli/src/setup.rs" | grep -q INSTALL_BASE \
  || { echo "$release is older than the downloads: its get.sh or axiom setup takes everything from GitHub" >&2; exit 1; }

if [ -z "$pages" ]; then
  pages="${XDG_CACHE_HOME:-$HOME/.cache}/axiom-site/$domain"
  if [ -d "$pages/.git" ]; then
    git -C "$pages" fetch --quiet origin main
    git -C "$pages" checkout --quiet main
    git -C "$pages" reset --quiet --hard origin/main
  else
    mkdir -p "$(dirname "$pages")"
    git clone --quiet "$pages_repository" "$pages"
  fi
fi
[ -d "$pages/.git" ] || { echo "$pages is not a checkout of the pages" >&2; exit 1; }
[ -z "$(git -C "$pages" status --porcelain)" ] || { echo "$pages has changes of its own; refusing to mix them in" >&2; exit 1; }

work="$(mktemp -d "${TMPDIR:-/tmp}/axiom-get.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
gh release download "$release" --repo "$repository" --dir "$work" \
  --pattern 'axiom-*' --pattern 'axiom.vsix' --pattern 'axiom.vsix.sha256'
sum() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1
  fi
}
files=()
for file in "$work"/axiom-* "$work"/axiom.vsix; do
  name="$(basename "$file")"
  case "$name" in *.sha256) continue ;; esac
  case "$name" in axiom.vsix | axiom-darwin-arm64 | axiom-darwin-x86_64 | axiom-linux-x86_64 | axiom-linux-aarch64) ;;
    *) echo "$release carries $name, which is not a file of the downloads" >&2; exit 1 ;; esac
  [ -s "$file.sha256" ] || { echo "$name has no checksum in $release" >&2; exit 1; }
  [ "$(cut -d' ' -f1 < "$file.sha256")" = "$(sum "$file")" ] || { echo "$name does not match its checksum" >&2; exit 1; }
  files+=("$name" "$name.sha256")
done
[ -s "$work/axiom.vsix" ] || { echo "$release carries no axiom.vsix" >&2; exit 1; }
[ "${#files[@]}" -gt 2 ] || { echo "$release carries no binary" >&2; exit 1; }

git -C "$pages" rm -r --quiet --ignore-unmatch -- get > /dev/null
rm -rf -- "${pages:?}/get"
mkdir -p "$pages/get"
for name in "${files[@]}"; do install -m 644 "$work/$name" "$pages/get/$name"; done
git -C "$here" show "$commit:get.sh" > "$pages/get/get.sh"
printf '%s\n' "$commit" > "$pages/get/build"

git -C "$pages" add -- get
if git -C "$pages" diff --cached --quiet; then
  echo "the pages already hold $release in get/"
  exit 0
fi
echo "wrote $pages/get from $release"
git -C "$pages" diff --cached --stat
if [ "$push" = 1 ]; then
  git -C "$pages" commit --quiet -m "get/: the axiom command of DotNaos/axiom at ${commit:0:12}"
  git -C "$pages" push --quiet origin HEAD:main
  echo "pushed; https://$domain/get follows within a minute or two"
else
  git -C "$pages" reset --quiet
  echo "not pushed (run again with --push)"
fi
