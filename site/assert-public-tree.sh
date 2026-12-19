#!/usr/bin/env bash
# Check the exact tree Git would publish, not just the current diff.
set -euo pipefail
pages=$1
manifest=$2
tree=$(git -C "$pages" write-tree)
git -C "$pages" ls-tree -rz --full-tree "$tree" | (
  bad=0
while IFS= read -r -d '' entry; do
  name=${entry#*$'\t'}
  meta=${entry%%$'\t'*}
  case "$meta" in '100644 blob '*) ;; *)
    printf 'Refusing to publish non-regular site path: %s\n' "$name" >&2
    bad=1
    continue
  esac
  case "$name" in
    get|*/get|get/*|*/get/*|install.sh|*/install.sh|*.vsix|*.VSIX|*.sha256|*/axiom-darwin-*|axiom-darwin-*|*/axiom-linux-*|axiom-linux-*)
      printf 'Refusing to publish native download: %s\n' "$name" >&2
      bad=1 ;;
    README.md|LICENSE|CNAME|.nojekyll) ;;
    *)
      if ! grep -Fqx -- "$name" "$manifest"; then
        printf 'Refusing to publish unlisted site path: %s\n' "$name" >&2
        bad=1
      fi ;;
  esac
done
[ "$bad" -eq 0 ]
)
