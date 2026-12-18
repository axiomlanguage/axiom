#!/usr/bin/env bash
# The fixtures bind a literal key to a path. The two never have to agree.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-modules.XXXXXXXX")
export TMPDIR="$dir"
echo "Module test files in $dir"
checks=0

expect_values() {
    local checked=$1 unresolved=$2
    shift 2
    if ! "$compiler" values "$@" > "$dir/result"; then
        head -n 4 "$dir/result" >&2
        exit 1
    fi
    printf 'scalar assignments only: checked %d, open %d, invalid 0\n' \
        "$checked" "$unresolved" | diff -u - "$dir/result"
    checks=$((checks + 1))
}

# The dependency's own invalid value is deliberately unused. Only the
# root contributes diagnostics and counts. Names can resolve forward or
# through another dependency's own declaration.
palette="$dir/palette file.ax"
chart="$dir/graph.ax"
cat > "$palette" <<'AX'
Color = {black, white}
Gear = 2..10 by 2
Panel {
    color: Color
    width: Gear
}
standard: Gear = 4
unused: Gear = 3
AX
cat > "$chart" <<'AX'
import { Color, Gear, Panel } from "palette"
Box {
    fill: Color
    width: Gear
}
Imported = Gear
AX
cat > "$dir/root.ax" <<'AX'
import {
    Color as Ink, Panel as Container,
    standard
} from "palette"
import * as Ma from "palette"
import { Box, Imported } from "./chart.ax"
Container card { color = white, width = 8 }
Ma.Panel panel { color = "black", width = 6 }
ink: Ink = "white"
copy: Ma.Gear = -> standard
album: Imported = 10
Box label { fill = "white", width = 2 }
missing: Other = 9
local {
    Ink = {blue}
    onlyHere: Ink = "blue"
}
AX
expect_values 10 1 "$dir/root.ax" palette "$palette" ./chart.ax "$chart"
expect_values 10 1 ./chart.ax "$chart" palette "$palette" < "$dir/root.ax"
expect_values 1 10 < "$dir/root.ax"
expect_values 1 10 ./chart.ax "$chart" < "$dir/root.ax"
expect_values 7 4 palette "$palette" chart.ax "$chart" < "$dir/root.ax"
expect_values 1 10 palette "$palette" palette "$palette" ./chart.ax "$chart" < "$dir/root.ax"

# The final names can be the same and still denote different domains.
# A local head stops lexical ascent even if the requested child is missing.
printf 'Scope { Grade = {red}; Width = 1..4 }\n' > "$dir/choice.ax"
expect_values 3 1 choice "$dir/choice.ax" <<'AX'
import { Scope as G } from "choice"
import * as All from "choice"
outer: G.Grade = red
wide: All.Scope.Width = 3
Block {
    G { Grade = {blue} }
    inner: G.Grade = blue
    hidden: G.Width = 2
}
AX

# An imported name is local to the file that imported it. A name it
# declares itself, even through an alias, can be imported normally.
expect_values 1 4 palette "$palette" ./chart.ax "$chart" <<'AX'
import { Color, Gear } from "./chart.ax"
import * as Chart from "./chart.ax"
direct: Color = "blue"
indirect: Chart.Color = "blue"
width: Gear = 13
private: Panel = 12
nested: Chart.Imported = 4
AX
expect_values 0 1 palette "$palette" <<'AX'
import { Color as Ink } from "palette"
Ink = {green}
choice: Ink = "blue"
AX
expect_values 0 1 palette "$palette" <<'AX'
import { Color as Ink, bad as } from "palette"
choice: Ink = "blue"
AX
expect_values 0 1 palette "$palette" <<'AX'
import Palette from "palette"
choice: Palette.Color = "blue"
AX
printf '@draft\nName = {red}\n]' > "$dir/draft.ax"
expect_values 0 1 other "$dir/draft.ax" <<'AX'
import { Name } from "other"
choice: Name = "blue"
AX

# The key below happens to be a real path. Its text must never open it.
printf 'import { Gear } from "%s"\nnumber: Gear = 1\n' "$palette" > "$dir/path.ax"
expect_values 0 1 unrelated "$palette" < "$dir/path.ax"

actual=0
"$compiler" values palette "$palette" > "$dir/errors" <<'AX' || actual=$?
import * as M from "palette"
import { Gear as Speed } from "palette"
M.Panel panel { color = "blue", width = 7 }
bad: Speed = 12
AX
[[ $actual == 1 ]] || exit 1
diff -u - "$dir/errors" <<'OUT'
invalid-value at byte 93 for color
invalid-value at byte 109 for width
invalid-value at byte 126 for bad
scalar assignments only: checked 0, open 0, invalid 3
OUT
checks=$((checks + 1))

# The real CSS contract gives Rule and Face their field types. Vars is
# deliberately unconstrained and its assignments must remain open.
check_sheet() {
    local sheet=$1 key=$2
    "$compiler" values "$key" "$root/lib/css.axiom" < "$root/$sheet" > "$dir/sheet"
    local untyped
    untyped=$(awk '
        /^[[:space:]]*Vars[[:space:]]/ { inside = 1; next }
        inside && /^[[:space:]]*}/ { inside = 0; next }
        inside && /=/ { n++ }
        END { print n + 0 }
    ' "$root/$sheet")
    awk -v expected="$untyped" '
        /^scalar assignments only: checked [0-9]+, open [0-9]+, invalid 0$/ {
            if ($5 + 0 > 0 && $7 + 0 == expected) ok = 1
        }
        END { if (!ok || NR != 1) exit 1 }
    ' "$dir/sheet"
    printf '%s: ' "$sheet"
    cat "$dir/sheet"
    checks=$((checks + 1))
}
check_sheet web/style.axiom axiom:css
check_sheet lib/ui-sheet.axiom ./css.axiom
printf '%s module checks passed\n' "$checks"
