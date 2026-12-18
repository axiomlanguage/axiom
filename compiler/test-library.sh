#!/usr/bin/env bash
# Verify a self-contained copy of every standard library module. The
# generator is an ordinary Axiom program built by the compiler under test.
set -euo pipefail
export LC_ALL=C
d=$(mktemp -d "$2/axiom-library.XXXXXXXX")
export TMPDIR="$d"
root=$(cd "$(dirname "$0")/.." && pwd)
"$1" compile "$root/compiler/library-source.ax" > "$d/generator.s"
"${CC:-cc}" "$d/generator.s" -o "$d/generator"
"$d/generator" "$root"/lib/*.axiom > "$d/embedded.ax"
cmp "$root/compiler/embedded.ax" "$d/embedded.ax"
for file in "$root"/lib/*.axiom; do
    "$1" library "axiom:$(basename "$file" .axiom)" | cmp - "$file"
done
echo "Rebuilt the snapshot and recovered every original library file."

# The entry point here is the real decoder, independent of the packer.
# Check both ends of the workspace and reject references into a prefix
# belonging to a different module, even if the source cells exist.
sed -n '/^expandLibrary: /,/^}/p' "$root/compiler/workspace.ax" > "$d/expand.ax"
cat >> "$d/expand.ax" <<'AX'
effect ExtendedStorage
main: Integer -> Integer ! {Terminal, Storage, ExtendedStorage} = {
    n => {
        store(100, 99)
        if expandLibrary("~(((", 101, false) != 0 or load(100) != 99 { return 1 }
        if expandLibrary("~", 1, false) != 0 or expandLibrary("~((", 1, false) != 0 { return 2 }
        if expandLibrary("z~(('", 1, false) != 0 or expandLibrary("z~((h", 1, false) != 0 { return 3 }
        if expandLibrary("z~'((", 1, false) != 0 or expandLibrary("z~(h(", 1, false) != 0 { return 4 }
        if expandLibrary("~~", 1, false) != 2 or load(1) != 126 { return 5 }
        if expandLibrary("~(((", 1, true) != 5 or load(4) != 40 { return 6 }
        if expandLibrary("", 0, false) != 0 or expandLibrary("", 1939998, false) != 0 { return 7 }
        store(1939997, 72)
        if expandLibrary("x~((g", 1939928, false) != 1939997 { return 8 }
        for i in 1939928..1939996 { if load(i) != 120 { return 9 } }
        if expandLibrary("x~((g", 1939929, false) != 0 or load(1939997) != 72 { return 10 }
        if expandLibrary("xx", 1939996, false) != 0 or load(1939997) != 72 { return 11 }
        return 0
    }
}
AX
"$1" compile "$d/expand.ax" > "$d/expand.s" || { head -n 1 "$d/expand.s"; exit 1; }
"${CC:-cc}" "$d/expand.s" -o "$d/expand"
"$d/expand"
echo "Library distances, overlap, truncation and workspace bounds checked."

# The two shell entry points are checked-in outputs of one Axiom model.
"$1" compile --project "$root" compiler/targets/applications.ax > "$d/applications.s"
"${CC:-cc}" "$d/applications.s" -o "$d/applications"
"$d/applications" canvas | cmp - "$root/examples/apps/canvas/build.sh"
"$d/applications" installer | cmp - "$root/apps/installer/build.sh"
echo "Both application launchers match applications.ax."

# The same compact source feeds both the SwiftUI template and native code.
gallery="$root/compiler/targets/gallery.ax"
"$1" gen "$gallery" --to swift --from compact > "$d/Gallery.swift"
awk '/^        galleryRules = """$/ { inside=1; next }
     inside && /^        """$/ { exit }
     inside { sub(/^        /, ""); print }' "$root/lib/swiftui.axiom" | cmp - "$d/Gallery.swift"
if command -v sha256sum >/dev/null; then
    digest=$(sha256sum "$gallery")
else
    digest=$(shasum -a 256 "$gallery")
fi
grep -Fq "sha256:${digest%% *}" "$d/Gallery.swift"

cat "$gallery" > "$d/gallery.ax"
cat >> "$d/gallery.ax" <<'AX'

main(unused: Integer) -> Integer ! {} = {
    let low = -9223372036854775808
    let high = 9223372036854775807
    if galleryIndex(low, high, 0) != -1 { return 1 }
    if galleryIndex(-1, 1, 5) != 1 { return 2 }
    if galleryIndex(high, low, 461168601842738791) != 65 { return 3 }
    if galleryIndex(low, high, 461168601842738792) != 461168601842738587 { return 4 }
    if galleryIndex(low, high, high) != 9223372036854775800 { return 5 }
    if gallerySeed(low) != 1808 { return 6 }
    if galleryFull(2.0, 15.0, 6.0, 2.0) { return 7 }
    if galleryHeight(0.0, 15.0, 6.0, 2.0) != 6.0 { return 8 }
    return 0
}
AX
"$1" compile --from compact "$d/gallery.ax" > "$d/gallery.s"
"${CC:-cc}" "$d/gallery.s" -o "$d/gallery"
"$d/gallery"
echo "Swift gallery rules match their source. Native boundary checks passed."
