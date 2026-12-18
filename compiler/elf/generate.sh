#!/usr/bin/env bash
# Recreate linux-code.ax with a native Axiom compiler and Clang's
# integrated assembler. Neither tool is called by an ELF output.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 axiomc scratch-directory" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")/.." && pwd)
d=$(mktemp -d "$2/linux-fragments.XXXXXXXX")
mkdir -p "$d/src/elf"
# The backend depends on the statement reader. Use the maintenance
# entry point and a stand-in for the output, even on a cold checkout.
while IFS= read -r file; do
    case "$file" in
        statements.ax) sed 's/^main: /originalMain: /' "$here/$file" > "$d/src/$file" ;;
        linux-code.ax) echo 'linuxFragments: Integer -> Text ! {} = { cpu => "" }' > "$d/src/$file" ;;
        *) cp "$here/$file" "$d/src/$file" ;;
    esac
done < "$here/units.txt"
for tool in templates pack; do
    cp "$here/elf/$tool.ax" "$d/src/elf/"
    "$1" compile --project "$d/src" "elf/$tool.ax" > "$d/$tool.s" || {
        head -n 2 "$d/$tool.s" >&2
        exit 1
    }
    "${CC:-cc}" "$d/$tool.s" -o "$d/$tool"
done
objects=()
for cpu in 1 2; do
    target=x86_64
    if [[ $cpu == 2 ]]; then target=aarch64; fi
    for group in 0 1 2 3 4; do
        name="$d/$cpu-$group"
        "$d/templates" "$cpu" "$group" > "$name.s"
        "${CLANG:-clang}" -target "$target-unknown-linux-gnu" -c "$name.s" -o "$name.o"
        objects+=("$name.o")
    done
done
"$d/pack" "${objects[@]}" > "$d/result.ax"
cat "$d/result.ax"
