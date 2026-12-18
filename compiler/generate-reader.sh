#!/usr/bin/env bash
# Both clients compile the same Axiom reader. The editor supplies only
# the snapshot operations. Their native bodies depend on platform I/O.
set -euo pipefail
case ${1:-} in
    doc-scanner|source-scanner) input=doc-input ;;
    word-reader) input=word-input ;;
    layout) input=format-input ;;
    resolution) input=resolution-input ;;
    domain-reader) input=domain-input ;;
    body-reader) input=body-input ;;
    import-reader) input=import-input ;;
    declaration-shapes|document-walk) input=declaration-input ;;
    *) echo "usage: $0 source-scanner|doc-scanner|word-reader|layout|resolution|domain-reader|body-reader|import-reader|declaration-shapes [axiom [scratch-directory]]" >&2; exit 2 ;;
esac
if (( $# > 3 )); then exit 2; fi
reader=$1
if [[ $reader == declaration-shapes ]]; then reader=document-walk; fi
if [[ $reader == doc-scanner ]]; then reader=source-scanner; fi
axiom=${2:-${AXIOM:-axiom}}
case "$axiom" in
    /*) ;;
    */*) axiom="$PWD/$axiom" ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
scratch=${3:-${TMPDIR:-$PWD}}
dir=$(mktemp -d "$scratch/axiom-$reader.XXXXXXXX")
cleanup() {
    rm -f "$dir/$reader.ax" "$dir/host.ax" "$dir/$input.ax" "$dir/resolution-types.ax" "$dir/doc-scanner.ax" "$dir/import-types.ax" "$dir/body-types.ax" "$dir/expression-order.ax" "$dir/declaration-types.ax" "$dir/declaration-shapes.ax"
    rmdir "$dir"
}
trap cleanup EXIT
cp "$here/$reader.ax" "$here/host.ax" "$dir/"
if [[ $reader == source-scanner ]]; then cp "$here/doc-scanner.ax" "$dir/"; fi
if [[ $reader == resolution ]]; then cp "$here/resolution-types.ax" "$dir/"; fi
expected=5
if [[ $reader == word-reader ]]; then expected=6; fi
if [[ $reader == domain-reader ]]; then expected=13; fi
if [[ $reader == layout ]]; then expected=3; fi
if [[ $reader == resolution ]]; then expected=6; fi
if [[ $reader == body-reader ]]; then cp "$here/expression-order.ax" "$here/body-types.ax" "$dir/"; expected=8; fi
if [[ $reader == import-reader ]]; then cp "$here/import-types.ax" "$dir/"; expected=17; fi
if [[ $reader == document-walk ]]; then
    cp "$here/declaration-types.ax" "$here/declaration-shapes.ax" "$dir/"
    expected=25
fi
awk -v expected="$expected" '
    /^import [{] (Terminal|Storage|NameLink|ClauseNames, ClauseLeaf, ClauseFrame|WalkScope, WrittenFields) [}]/ { print }
    /^(doc|word|lookup|decl|layout|clause|body|domain)[A-Za-z]*: .* = [{]$/ { sub(/ = [{]$/, ""); print; contracts++ }
    END { if (contracts != expected) exit 1 }
' "$here/$input.ax" > "$dir/$input.ax"
(cd "$dir" && "$axiom" gen "$reader.ax" --to rust)
