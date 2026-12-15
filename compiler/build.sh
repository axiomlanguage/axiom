#!/usr/bin/env bash
# Start with the bundled Axiom module or an explicitly trusted compiler.
# Each stage reads the same Axiom text. Compare assembly before publishing.
set -euo pipefail
portable=false
if [[ ${1:-} == --wasm-seed ]]; then
    portable=true
    shift
fi
if [[ $# != 1 ]]; then
    echo "usage: [AXIOMC_SEED=previous-compiler] $0 [--wasm-seed] output-directory" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
dest=$(cd "$1" && pwd)
dir=$(mktemp -d "$dest/build.XXXXXXXX")
export TMPDIR="$dir"
echo "Building in $dir"
if [[ $portable == true ]]; then
    if [[ -d $dest/seed.wasm || -L $dest/seed.wasm || $dest -ef $here ||
          $dest/seed.wasm -ef ${AXIOMC_SEED:-} ]]; then
        echo "Use a separate directory for the rebuilt module" >&2
        exit 1
    fi
    if [[ ${AXIOMC_SEED:-} == *.s ]]; then
        "${HOST_CC:-cc}" "$AXIOMC_SEED" -o "$dir/stage0"
        export AXIOMC_SEED="$dir/stage0"
    fi
    node "$here/build-portable.mjs" --module > "$dir/seed.wasm"
    mv "$dir/seed.wasm" "$dest/seed.wasm"
    exit 0
fi
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) host=1 ;;
    Linux-aarch64) host=2 ;;
    Darwin-x86_64) host=3 ;;
    Darwin-arm64) host=4 ;;
    *) echo "Unsupported build host" >&2; exit 2 ;;
esac
units=()
while IFS= read -r unit; do
    units+=("$here/$unit")
done < "$here/units.txt"

# Axiom decides which bytes and declarations belong to each stage. This
# host supplies streams and tools, and compares independent compilations.
case "${AXIOMC_SEED:-}" in
    ""|*.wasm) parent=(node "$here/build-portable.mjs" --stdin) ;;
    *.s)
        "${CC:-cc}" "$AXIOMC_SEED" -o "$dir/stage0"
        parent=("$dir/stage0")
        ;;
    *) parent=("$AXIOMC_SEED") ;;
esac

# The packer itself requests ExtendedStorage. Inspect the actual grant
# before it is used to choose a layout for the first compiler.
{ printf '%s' "$host"; cat "$here/pack.ax"; } | "${parent[@]}" > "$dir/pack.s" || {
    head -n 2 "$dir/pack.s" >&2
    exit 1
}
pack="$dir/pack"
"${CC:-cc}" "$dir/pack.s" -o "$pack"
layout=$("$pack" allocation < "$dir/pack.s") || {
    echo "Unknown seed storage layout" >&2
    exit 1
}

# A source file cannot contain NUL. Preserve file boundaries until
# the Axiom header reader has seen the end of each import group.
for unit in "${units[@]}"; do
    cat "$unit"
    printf '\0'
done | "$pack" join > "$dir/compiler.ax"
{ printf '%s' "$host"; cat "$dir/compiler.ax"; } > "$dir/input"

stream_input() {
    printf '%s' "$host"
    { cat "$dir/compiler.ax"; printf '\0'; cat "$here/stream-entry.ax"; } | "$pack" "$1"
}

if [[ $layout == 8388608 ]]; then
    echo "Bootstrapping from an 8 MiB seed using the stdin-only layout"
    stream_input small > "$dir/upgrade.input"
    stream_input extended > "$dir/extended.input"
elif [[ $layout == 16777216 ]]; then
    # A native parent may grant the larger store before knowing all
    # file operations. In that case teach it through the stream entry.
    if [[ ${#parent[@]} == 1 ]] && ! "${parent[@]}" check < "$dir/compiler.ax" > "$dir/probe.log"; then
        stream_input extended > "$dir/upgrade.input"
    else
        cp "$dir/input" "$dir/upgrade.input"
    fi
else
    echo "Unknown seed storage layout" >&2
    exit 1
fi
"${parent[@]}" < "$dir/upgrade.input" > "$dir/upgrade.s" || {
    head -n 2 "$dir/upgrade.s" >&2
    exit 1
}
seed="$dir/upgrade"
"${CC:-cc}" "$dir/upgrade.s" -o "$seed"
if [[ $layout == 8388608 ]]; then
    "$seed" < "$dir/extended.input" > "$dir/extended.s" || {
        head -n 2 "$dir/extended.s" >&2
        exit 1
    }
    if [[ $("$pack" allocation < "$dir/extended.s") != 16777216 ]]; then
        echo "Upgrade did not select the extended store" >&2
        exit 1
    fi
    seed="$dir/extended"
    "${CC:-cc}" "$dir/extended.s" -o "$seed"
fi
for stage in 1 2 3; do
    "$seed" < "$dir/input" > "$dir/$stage.s" || {
        head -n 2 "$dir/$stage.s" >&2
        exit 1
    }
    if [[ $stage != 1 ]]; then
        cmp "$dir/1.s" "$dir/$stage.s"
    fi
    if [[ $stage != 3 ]]; then
        seed="$dir/stage$stage"
        "${CC:-cc}" "$dir/$stage.s" -o "$seed"
    fi
done
# Verify a separate build from the unmodified .ax files. This path uses
# only Axiom's own reader. It consumes no temporary combined source.
"$dir/stage2" compile --units "${units[@]}" > "$dir/units.s" || {
    head -n 2 "$dir/units.s" >&2
    exit 1
}
cmp "$dir/1.s" "$dir/units.s"
for file in compiler.ax axiomc.s axiomc; do
    if [[ -d $dest/$file || -L $dest/$file || $dest/$file -ef ${AXIOMC_SEED:-} ]]; then
        echo "Refusing to replace directory, symbolic link or seed $dest/$file" >&2
        exit 1
    fi
done
mv "$dir/compiler.ax" "$dest/compiler.ax"
mv "$dir/2.s" "$dest/axiomc.s"
mv "$dir/stage2" "$dest/axiomc"
echo "Three identical assembly outputs. Native compiler at $dest/axiomc."
