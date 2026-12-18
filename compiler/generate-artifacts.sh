#!/usr/bin/env bash
# The Axiom inventory supplies the recipes. Pass arguments as data.
set -euo pipefail
if [[ $# != 2 && ( $# != 3 || $3 != --flat-rust ) ]]; then
    echo "usage: $0 axiomc new-directory [--flat-rust]" >&2
    exit 2
fi
export LC_ALL=C
compiler=$1
out=$2
case "$compiler" in /*) ;; */*) compiler="$PWD/$compiler" ;; esac
case ${AXIOM_RUNNER:-} in /*) ;; */*) AXIOM_RUNNER="$PWD/$AXIOM_RUNNER" ;; esac
case "$out" in /*) ;; *) out="$PWD/$out" ;; esac
if [[ -e "$out" || -L "$out" ]]; then
    echo "Output already exists: $out" >&2
    exit 1
fi
tmp=$(mktemp -d "$(dirname "$out")/.axiom-build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/tree"
cd "$(dirname "$0")/.."
run() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
run render --project . compiler/artifacts.axiom editor > "$tmp/recipes"
count=0
while read -r -a recipe; do
    path=${recipe[0]:-}
    # Names with dots include package manifests and the skill mirrors.
    # Only known hidden directories and ordinary relative segments qualify.
    case "$path" in
        .gitignore|.gitattributes|.devcontainer/Dockerfile|deploy/Containerfile|project.yaml) ;;
        compiler/seed.sha256|compiler/unicode-data.sha256) ;;
        .devcontainer/vsixignore|.vscodeignore|desktop/.gitignore|research/problem-model/.gitignore|proofs/lean-toolchain) ;;
        *)
        if [[ ! $path =~ ^(\.(agents|claude-plugin|devcontainer|vscode)/)?([a-zA-Z0-9_-][a-zA-Z0-9_.-]*/)*[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.(rs|cpp|ts|html|css|md|mdx|toml|json|plist|txt|dockerignore)$ ]]; then
            echo "Invalid artifact path: $path" >&2
            exit 1
        fi ;;
    esac
    case ${recipe[1]:-} in gen|render) ;; *) echo "Invalid recipe for $path" >&2; exit 1 ;; esac
    if [[ ${3:-} == --flat-rust ]]; then
        [[ $path == *.rs ]] || continue
        path=${path##*/}
    fi
    file="$tmp/tree/$path"
    mkdir -p "$(dirname "$file")"
    if [[ -e "$file" ]]; then
        echo "Duplicate output: $path" >&2
        exit 1
    fi
    if ! run "${recipe[@]:1}" </dev/null > "$file"; then
        echo "Could not generate $path" >&2
        head -c 512 "$file" >&2
        exit 1
    fi
    count=$((count + 1))
done < "$tmp/recipes"
(( count > 0 ))
mkdir -- "$out"
cp -R "$tmp/tree/." "$out/"
