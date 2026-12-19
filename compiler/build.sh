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

combine_units() {
    local mode=$1 unit seen=0
    for unit in "${units[@]}"; do
        if [[ $unit == "$here/host.ax" ]]; then
            cat "$unit"
        elif [[ $mode == stdin && $unit == "$here/embedded.ax" ]]; then
            sed '/^import /d' "$here/upgrade-library.ax"
            seen=$((seen + 1))
        elif [[ $mode == stdin && ( $unit == "$here/compact-read.ax" || $unit == "$here/compact-write.ax" ||
                                    $unit == "$here/cpp-source.ax" || $unit == "$here/swift-source.ax" || $unit == "$here/swift-expressions.ax" ||
                                    $unit == "$here/wasm.ax" || $unit == "$here"/wasm-*.ax ||
                                    $unit == "$here"/linux-*.ax || $unit == "$here"/rust-*.ax ||
                                    $unit == "$here"/domain-*.ax || $unit == "$here/navigation-words.ax" ||
                                    $unit == "$here/navigation-values.ax" || $unit == "$here/navigation-ranges.ax" ||
                                    $unit == "$here/navigation-arithmetic.ax" || $unit == "$here/navigation-sets.ax" ||
                                    $unit == "$here"/body-*.ax || $unit == "$here/structure-report.ax" ) ]]; then
            # This stage accepts only a host digit and ordinary source.
            # Keep its control-flow table within the 16,665-label store.
            continue
        else
            sed '/^import /d' "$unit"
        fi
    done
    if [[ $mode == stdin && $seen != 1 ]]; then
        echo "Expected one embedded library in the compiler" >&2
        return 1
    fi
}
combine_units full > "$dir/compiler.ax"
{ printf '%s' "$host"; cat "$dir/compiler.ax"; } > "$dir/input"

# A previous seed can compile the current functions before it knows how
# to grant them 16 MiB. Probe the allocation emitted for AxCells only.
storage_bytes() {
    awk '
        /^\.zerofill __DATA,__bss,AxCells,[0-9]+,3$/ {
            split($0, fields, ",")
            bytes = fields[4]
            found++
        }
        /^AxCells:$/ {
            if (getline == 1 && $1 == ".zero" && NF == 2) {
                bytes = $2
                found++
            }
        }
        END { if (found != 1) exit 1; print bytes }
    ' "$1"
}

# Both upgrade steps are stdin-only. The first uses the old store. The
# second can load the full source with the library from the new store.
# Neither can enter --units or load a project. Require every change once.
legacy_source() {
    LC_ALL=C awk -v host="$host" -v layout="$1" '
        function change(fn, line, old, new, key) {
            key = fn " " line
            sub(old, new, line)
            edits[key] = line
        }
        BEGIN {
            edits["main let request = command(0)"] = "if argumentByte(1, 0) != -2 { return stop(2) }\n" \
                "        let request = get(0) - 48\n" \
                "        if request != " host " { return stop(2) }"
            if (layout == "old") old_layout()
        }
        function old_layout() {
            change("sourceByte", "if offset > 1941021 {", 1941021, 941021)
            change("sourceByte", "let word = load(1552000 + quotient(offset - 1024, 5))", 1552000, 1024)
            change("readSource", "if first > 1941020 {", 1941020, 941020)
            change("readSource", "if cursor >= 1941020 {", 1941020, 941020)
            change("readSource", "let cell = 1552000 + quotient(cursor - 1024, 5)", 1552000, 1024)
            change("instruction", "if at < 400000 or at > 1551997 {", 1551997, 1048573)
            change("mergeEdge", "let slot = 2048 + 3 * label", 2048, 350000)
            change("verifyCode", "if load(8) <= 400000 or load(8) > 1552000 or (load(8) - 400000) % 3 != 0 {", 1552000, 1048576)
            change("verifyCode", "if load(6) < 0 or load(6) > 62324 {", 62324, 16665)
        }
        /^[A-Za-z_][A-Za-z_0-9]*: / { fn = $1; sub(/:$/, "", fn) }
        /^}/ { fn = "" }
        {
            body = $0
            sub(/^ +/, "", body)
            key = fn " " body
            if (key in edits) {
                hits[key]++
                $0 = substr($0, 1, length($0) - length(body)) edits[key]
            }
            sub(/^ +/, "")
            # Comments in this temporary input cannot occur in text blocks.
            if (substr($0, 1, 2) != "//") print
        }
        END {
            for (key in edits) if (hits[key] != 1) {
                print "Expected exactly one bootstrap statement: " key > "/dev/stderr"
                exit 1
            }
        }
    ' "$dir/compact.ax"
}

if [[ -n ${AXIOMC_SEED:-} && $AXIOMC_SEED != *.wasm ]]; then
    case "$AXIOMC_SEED" in
        *.s)
            seed="$dir/stage0"
            "${CC:-cc}" "$AXIOMC_SEED" -o "$seed"
            ;;
        *) seed=$AXIOMC_SEED ;;
    esac
    # An older seed can use different labels and instruction selection.
    # Run today's source once before the three byte comparisons below.
    printf '%s\n' 'effect ExtendedStorage' \
        'main: Integer -> Integer ! {Storage, ExtendedStorage} = { n => load(n) }' |
        "$seed" compile > "$dir/storage.s" || {
            echo "Seed could not compile the storage probe" >&2
            exit 1
        }
    layout=$(storage_bytes "$dir/storage.s")
    case "$layout" in
        16777216) cp "$dir/input" "$dir/upgrade.input" ;;
        8388608)
            echo "Bootstrapping from an 8 MiB seed using the stdin-only layout"
            # Omit indentation and standalone comments in temporary input.
            # The final compiler always sees the complete, original source.
            combine_units stdin > "$dir/compact.ax"
            if grep -Fq -e '"""' -e "'''" "$dir/compact.ax"; then
                echo "Multiline delimiters require a full-size seed" >&2
                exit 1
            fi
            { printf '%s' "$host"; legacy_source old; } > "$dir/upgrade.input"
            { printf '%s' "$host"; legacy_source new; } > "$dir/extended.input"
            ;;
        *) echo "Unknown seed storage layout" >&2; exit 1 ;;
    esac
    # The previous release can teach itself the new Files primitive
    # using a bootstrap-only replacement. It may only read stdin here.
    probe='main: Integer -> Integer ! {Terminal, Storage, Process, Files} = { n => workspaceInput(n, 0, 1) }'
    if ! printf '%s\n' "$probe" | "$seed" check > "$dir/probe.log"; then
        sed '/^import /d' "$here/upgrade.ax" >> "$dir/upgrade.input"
    fi
    probe='main: Integer -> Integer ! {Terminal, Storage, Process, Files} = { n => workspaceDirectory(n, 0, 1) }'
    if ! printf '%s\n' "$probe" | "$seed" check > "$dir/directory-probe.log"; then
        sed '/^import /d' "$here/upgrade-directory.ax" >> "$dir/upgrade.input"
    fi
    # The host digit is a protocol byte, separate from the source limit.
    if [[ $layout == 8388608 ]] &&
       (( $(wc -c < "$dir/extended.input") > 939997 || $(wc -c < "$dir/upgrade.input") > 939997 )); then
        echo "Compiler source exceeds the 939996-byte legacy input limit. Use a 16 MiB seed." >&2
        exit 1
    fi
    "$seed" < "$dir/upgrade.input" > "$dir/upgrade.s" || {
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
        if [[ $(storage_bytes "$dir/extended.s") != 16777216 ]]; then
            echo "Upgrade did not select the extended store" >&2
            exit 1
        fi
        seed="$dir/extended"
        "${CC:-cc}" "$dir/extended.s" -o "$seed"
    fi
else
    # The portable seed runs the normal raw-input protocol. This
    # compiler is the first executable built from the current source.
    node "$here/build-portable.mjs" --stdin < "$dir/input" > "$dir/upgrade.s"
    seed="$dir/upgrade"
    "${CC:-cc}" "$dir/upgrade.s" -o "$seed"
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
