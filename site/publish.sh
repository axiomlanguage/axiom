#!/usr/bin/env bash
# Puts the public page of one commit (homepage, docs, playground) into its
# public repository, whose pages answer at https://axlang.dev/. The page is
# built here, from a clean copy of that commit (scripts/build-site.mjs): no CI.
# Only what is listed below leaves this repository. Of the language itself that
# is one file, the compiled core axiom_core.wasm, which the playground runs in
# the browser (2026-12-07); of the editor, the compiled node canvas and
# Model view with their rules (2026-12-08). No source, no command, no extension.
#
#   site/publish.sh [--commit <sha>] [--pages <checkout>] [--push]
#
# --pages  a checkout of os-spaces/axlang-site; left out, a fresh clone below
#          ~/.cache/axiom-site (or XDG_CACHE_HOME)
# --push   commit there and push its main; without it the files are only
#          written, so the result can be looked at first
#
# Needs: git, tar, node, cargo with the wasm32-unknown-unknown target, and the
# packages of this checkout (`npm ci`); a GitHub sign-in that may push to the
# pages for --push.
set -euo pipefail

pages_repository="https://github.com/os-spaces/axlang-site.git"
domain="axlang.dev"
# What this script writes there and nothing else; README.md and LICENSE of
# that repository are its own.
written=(index.html docs play site.css docs.css site.js play.js core.js draw.js nodes.js canvas.js workflow.js canvas.css solids.js ui.js solid.js model.js model-embeds.js model.css roadmap.js read.js logo.js engine.js mark.svg axiom_core.wasm fonts vendor CNAME .nojekyll)
commit=""
pages=""
push=0
while [ $# -gt 0 ]; do
  case "$1" in
    --commit) commit="$2"; shift 2 ;;
    --pages) pages="$2"; shift 2 ;;
    --push) push=1; shift ;;
    -h | --help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

here="$(cd "$(dirname "$0")/.." && pwd)"
commit="$(git -C "$here" rev-parse "${commit:-HEAD}^{commit}")"
short="${commit:0:12}"

if [ -z "$pages" ]; then
  pages="${XDG_CACHE_HOME:-$HOME/.cache}/axiom-site/axlang-site"
  if [ -d "$pages/.git" ]; then
    git -C "$pages" fetch --quiet origin main
    git -C "$pages" checkout --quiet main
    git -C "$pages" reset --quiet --hard origin/main
  else
    mkdir -p "$(dirname "$pages")"
    git clone --quiet "$pages_repository" "$pages"
  fi
fi
if [ "$push" -eq 1 ]; then
  case "$(git -C "$pages" remote get-url --push origin)" in
    https://github.com/os-spaces/axlang-site.git|https://github.com/os-spaces/axlang-site|git@github.com:os-spaces/axlang-site.git|git@github.com:os-spaces/axlang-site) ;;
    *) echo "Refusing to deploy the public website to another repo." >&2; exit 1 ;;
  esac
fi
[ -d "$pages/.git" ] || { echo "$pages is not a checkout of the pages" >&2; exit 1; }
# Anything there besides this script's own files must be committed first.
others=(.)
for name in "${written[@]}"; do others+=(":(exclude)$name"); done
[ -z "$(git -C "$pages" status --porcelain -- "${others[@]}")" ] || { echo "$pages has changes of its own; refusing to mix them in" >&2; exit 1; }

# Exactly this commit: nothing uncommitted reaches the page. The commit is
# copied out and built there; the packages are the checkout's, which must be
# the ones the commit pins.
[ -d "$here/node_modules/@mdx-js/mdx" ] || { echo "the packages are missing; run \`npm ci\` in $here" >&2; exit 1; }
git -C "$here" show "$commit:package-lock.json" | cmp -s - "$here/package-lock.json" || { echo "package-lock.json of $short differs from the checkout's; run \`npm ci\` at that commit" >&2; exit 1; }
scratch="${XDG_CACHE_HOME:-$HOME/.cache}/axiom-site"
mkdir -p "$scratch"
work="$(mktemp -d "$scratch/build.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
git -C "$here" archive "$commit" | tar -x -C "$work"
ln -s "$here/node_modules" "$work/node_modules"
(
  cd "$work"
  export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$here/target}"
  node scripts/build-core.cjs
  # The node editor of the page is the editor's own canvas: its TypeScript is compiled here (out/web/canvas.js, workflow.js).
  node node_modules/typescript/bin/tsc -p web
  node scripts/build-site.mjs
)
[ -s "$work/out/site.files" ] || { echo "the build wrote no list of files" >&2; exit 1; }
# No file of the page names a folder of this machine or of whoever built it: not
# the compiled core, and not the modules compiled from the editor.
for folder in "$HOME" "$work" "$here"; do
  named="$(LC_ALL=C grep -r -l -a -F -- "$folder" "$work/out/site" | head -n 3 || true)"
  [ -z "$named" ] || { echo "these files name $folder and must not be published like this:" >&2; echo "$named" >&2; exit 1; }
done

for name in "${written[@]}"; do
  git -C "$pages" rm -r --quiet --ignore-unmatch -- "$name" > /dev/null
  rm -rf -- "${pages:?}/$name"
done
# The build's list, and of it only what is listed above.
while IFS= read -r name; do
  [ -n "$name" ] || continue
  case "$name" in /* | *..*) echo "the build names $name, which is no path below the page" >&2; exit 1 ;; esac
  top="${name%%/*}"
  listed=0
  for allowed in "${written[@]}"; do [ "$allowed" = "$top" ] && listed=1; done
  [ "$listed" = 1 ] || { echo "the build wrote $name, which this script does not list" >&2; exit 1; }
  mkdir -p "$pages/$(dirname "$name")"
  install -m 644 "$work/out/site/$name" "$pages/$name"
done < "$work/out/site.files"
printf '%s\n' "$domain" > "$pages/CNAME"
: > "$pages/.nojekyll"

# Every file a page names is there. A name is taken from the root of the page
# when it starts with a slash, else from the folder of the page that names it.
while IFS= read -r page; do
  case "$page" in *.html) ;; *) continue ;; esac
  folder="$(dirname "$page")"
  for name in $(grep -oE '(href|src)="[^"#:]+"' "$pages/$page" | cut -d'"' -f2); do
    case "$name" in /*) target="${name#/}" ;; *) target="$folder/$name" ;; esac
    target="${target#./}"
    case "$target" in "" | */) target="${target}index.html" ;; esac
    [ -s "$pages/$target" ] || { echo "$page names $name, which is not published" >&2; exit 1; }
  done
done < "$work/out/site.files"
for name in fonts/JetBrainsMono-Variable.woff2 vendor/three.min.js axiom_core.wasm; do
  [ -s "$pages/$name" ] || { echo "$name is not published" >&2; exit 1; }
done

git -C "$pages" add -- "${written[@]}"
bash "$here/site/assert-public-tree.sh" "$pages" "$work/out/site.files"
if git -C "$pages" diff --cached --quiet; then
  echo "the pages already hold the page of $short"
  exit 0
fi
echo "wrote $pages from $short"
git -C "$pages" diff --cached --stat
if [ "$push" = 1 ]; then
  git -C "$pages" commit --quiet -m "The page of DotNaos/axiom at $short"
  git -C "$pages" push --quiet origin HEAD:main
  echo "pushed; https://$domain/ follows within a minute or two"
else
  git -C "$pages" reset --quiet
  echo "not pushed (run again with --push)"
fi
