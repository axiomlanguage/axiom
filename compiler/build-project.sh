#!/usr/bin/env bash
# Rebuild directly from statements.ax. Axiom discovers and checks the graph.
# AXIOMC_SEED overrides the bundled Axiom module. To cross-test, set
# AXIOM_TARGET, CC and AXIOM_RUNNER for the generated stages only.
set -euo pipefail
if [[ $# != 1 ]]; then
    echo "usage: AXIOMC_SEED=axiomc $0 output-directory" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
dest=$(cd "$1" && pwd)
dir=$(mktemp -d "$dest/project.XXXXXXXX")
export TMPDIR="$dir"
seed=${AXIOMC_SEED:-}
target=()
flags=()
kind=s
case "${AXIOM_TARGET:-}" in
    arm64-macos) flags=(-arch arm64) ;;
    x86_64-macos) flags=(-arch x86_64) ;;
    aarch64-linux-elf|x86_64-linux-elf) kind=elf ;;
esac
if [[ -n ${AXIOM_TARGET:-} ]]; then target=(--target "$AXIOM_TARGET"); fi
outputs=(axiomc)
if [[ $kind == s ]]; then outputs+=(axiomc.s); fi
for file in "${outputs[@]}"; do
    if [[ -d $dest/$file || -L $dest/$file || $dest/$file -ef $seed ]]; then
        echo "Refusing to replace a directory, link or seed at $dest/$file" >&2
        exit 1
    fi
done
case "$seed" in
    *.s)
        "${HOST_CC:-cc}" "$seed" -o "$dir/seed"
        seed="$dir/seed"
        ;;
esac
echo "Building the Axiom project in $dir"
if [[ -z $seed || $seed == *.wasm ]]; then
    node "$here/build-portable.mjs" --project > "$dir/first.$kind"
else
    "$seed" compile ${target[@]+"${target[@]}"} --project "$here" statements.ax > "$dir/first.$kind" || {
        head -n 3 "$dir/first.$kind" >&2
        exit 1
    }
fi
for stage in 1 2; do
    if [[ $stage == 1 ]]; then input=first; else input=again; fi
    if [[ $kind == elf ]]; then
        cp "$dir/$input.elf" "$dir/compiler-$stage"
        chmod +x "$dir/compiler-$stage"
    else
        "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$input.s" -o "$dir/compiler-$stage"
    fi
    if [[ $stage == 1 ]]; then output=again; else output=final; fi
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/compiler-$stage" compile ${target[@]+"${target[@]}"} --project "$here" statements.ax > "$dir/$output.$kind" || {
        head -n 3 "$dir/$output.$kind" >&2
        exit 1
    }
    cmp "$dir/first.$kind" "$dir/$output.$kind"
done
mv "$dir/compiler-2" "$dest/axiomc"
if [[ $kind == s ]]; then mv "$dir/final.s" "$dest/axiomc.s"; fi
echo "Three identical project builds from statements.ax. Native compiler at $dest/axiomc."
