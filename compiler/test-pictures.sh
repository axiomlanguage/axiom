#!/usr/bin/env bash
# Project icons participate in normal name and type checking. Exercise
# assembly and rendering independently. test-svg.sh covers standalone SVG.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
case "$2" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-pictures.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
p="$dir/project"
mkdir "$p"
echo "Project pictures on $platform in $dir"
checks=0

execute() {
    local entry=$1 expected=$2 status=0
    "$compiler" check --project "$p" "$entry" > "$dir/check" || { head -3 "$dir/check" >&2; exit 1; }
    "$compiler" compile --target "$platform" --project "$p" "$entry" > "$dir/code.s" || {
        head -3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || status=$?
    if [[ $status != "$expected" || -s "$dir/output" ]]; then
        echo "$entry expected silent exit $expected, got $status" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

draw() {
    "$compiler" render --project "$p" "$1" > "$dir/rendered" || { head -3 "$dir/rendered" >&2; exit 1; }
    diff -u "$dir/expected" "$dir/rendered"
    checks=$((checks + 1))
}

# The same bad declaration must stop every consumer before any output.
reject() {
    local entry=$1 reason=$2 command status
    for command in check compile render; do
        status=0
        "$compiler" "$command" --project "$p" "$entry" > "$dir/$command.error" || status=$?
        if [[ $status != 1 || $(wc -l < "$dir/$command.error") -ne 1 ]] ||
           ! grep -Eq '^(svg: |[^ ]+ axiomc [0-9]+:[0-9]+  ).+' "$dir/$command.error" ||
           ! grep -Fq "$reason" "$dir/$command.error"; then
            echo "$command $entry expected a single rejection containing $reason, got $status" >&2
            head -c 250 "$dir/$command.error" >&2
            exit 1
        fi
        if [[ $command != check ]]; then cmp "$dir/check.error" "$dir/$command.error"; fi
    done
    checks=$((checks + 1))
}

# Keep the original compass unmodified. A file-local drawing with the
# same name, a bare icon and a same-spelling enum remain distinct.
cp "$repo/examples/icon.axiom" "$p/icon.axiom"
cat > "$p/other.ax" <<'AX'
Icon compass {
    shape = copy
    copy = dot
    Circle2 dot { x = 3, y = 5, radius = 2 }
    Rect2 unused { width = 4, height = 8 }
}
AX
cat > "$p/symbols.ax" <<'AX'
import { compass as north } from "./icon.axiom"
Mode = {none, compass}
Icon none
Symbol { glyph: Icon = none, state: Mode = compass }
Preview { glyph: Icon = north }
AX
cat > "$p/main.ax" <<'AX'
import { Symbol, Preview, Mode, none } from "./symbols.ax"
import { compass as north } from "./icon.axiom"
import { compass as dot } from "./other.ax"
selected: Icon -> Integer ! {} = { north => 20 none => 1 dot => 21 }
state: Mode -> Integer ! {} = { none => 0 compass => 1 }
main: Integer -> Integer ! {} = {
    n => {
        let image = Symbol(glyph: dot)
        if state(image.state) != 1 or selected(Symbol().glyph) != 1 { return 2 }
        return selected(image.glyph) + selected(Preview().glyph) + selected(none)
    }
}
AX
execute main.ax 42

# Each emitted occurrence has private ids, including href and url(#mask)
# references. The empty default emits no bytes and consumes no serial.
cat > "$p/page.ax" <<'AX'
import { Symbol, Preview } from "./symbols.ax"
import { compass as north } from "./icon.axiom"
import * as Other from "./other.ax"
import { Destination } from "axiom:render"
Page
Destination Html {
    Page = "<body>$children</body>"
    Symbol = "<span>$glyph</span>"
    Preview = "<span>$glyph</span>"
}
Page "test" {
    Symbol "A" { glyph = north }
    Symbol "B" {}
    Symbol "C" { glyph = Other.compass }
    Preview "D" {}
}
AX
"$compiler" svg "$repo/examples/icon.axiom" > "$dir/compass"
"$compiler" svg --project "$p" icon.axiom compass | cmp - "$dir/compass"
grep -Fq '<mask id="ax-m2"' "$dir/compass"
grep -Fq 'fill="#2685d7"' "$dir/compass"
"$compiler" svg "$p/other.ax" > "$dir/dot"
grep -Fq '<circle cx="3" cy="5" r="2"/>' "$dir/dot"
if grep -Fq '<rect ' "$dir/dot"; then exit 1; fi
checks=$((checks + 1))
inline_picture() {
    printf '<span>'
    local prefix=compass
    if [[ "$2" != 1 ]]; then prefix="compass-$2"; fi
    sed "s/ax-s/ax-$prefix-s/g;s/ax-m/ax-$prefix-m/g" "$dir/$1" |
        awk '{ if (NR > 1) printf "\n"; printf "%s", $0 }'
    printf '</span>'
}
{
    printf '<body>'
    inline_picture compass 1
    printf '\n<span></span>\n'
    inline_picture dot 2
    printf '\n'
    inline_picture compass 3
    printf '</body>\n'
} > "$dir/expected"
draw page.ax

# An ordinary user record named Icon keeps its own identity. Within
# its namespace the drawing name does not capture the record value.
cat > "$p/scopes.ax" <<'AX'
import { compass } from "./icon.axiom"
namespace Local {
    Icon { code: Integer }
    Icon compass { code = 7 }
    score: Icon -> Integer ! {} = { item => item.code }
}
score: Icon -> Integer ! {} = { compass => 35 }
main: Integer -> Integer ! {} = { n => score(compass) + Local.score(Local.compass) }
AX
execute scopes.ax 42
sed 's/score(compass) +/score(Local.compass) +/' "$p/scopes.ax" > "$p/wrong.ax"
reject wrong.ax 'Incompatible'
sed 's/compass as dot/compass as north/' "$p/main.ax" > "$p/conflict.ax"
reject conflict.ax 'Duplicate'
# The alias reserves only its new spelling. Neither a missing name
# nor a visible but unrelated enum label can select an icon by accident.
sed 's/glyph = north/glyph = compass/' "$p/page.ax" > "$p/missing.ax"
reject missing.ax 'Expected a valid field'
{ echo 'import { compass } from "./symbols.ax"'; cat "$p/missing.ax"; } > "$p/unrelated.ax"
reject unrelated.ax 'Expected a valid field'

# Even an unselected or unreachable shape must be a complete drawing.
# Reject partial, unknown, ambiguous and skipped subexpressions alike.
bad_drawing() {
    printf '%s\n' 'Icon bad {' "$1" '}' 'main: Integer -> Integer ! {} = { n => n }' > "$p/bad.ax"
    reject bad.ax 'svg: '
}
dot='shape = mark
Circle2 mark { radius = 1 }'
bad_drawing "$dot
extra = 1"
bad_drawing "$dot
Path2 unused { d = \"M 1\" }"
bad_drawing "$dot
Circle2 unused { radius = 3, color = 4 }"
bad_drawing "$dot
Rect2 unused { width = 1, height = 1, radius = 1 }"
bad_drawing "$dot
unused()"
bad_drawing "$dot
shape = mark"
bad_drawing 'shape = a | b
a = b
b = a'
bad_drawing 'shape = mark
Circle2 mark { radius = 1 } extra'
bad_drawing 'shape = mark
Circle2 mark { radius = 1, }'
bad_drawing 'shape = mark
Triangle2 mark { radius = 1 }'
# Reject a malformed icon anywhere in a reachable file, even if the
# caller uses only an unrelated constant from that module.
cat > "$p/dependency.ax" <<'AX'
value: Integer = 42
Icon broken { shape = missing }
AX
cat > "$p/client.ax" <<'AX'
import { value } from "./dependency.ax"
main: Integer -> Integer ! {} = { n => value }
AX
reject client.ax 'svg: '

# One hidden finite domain per project. Use the last possible bit in
# dispatch, then make the 63rd member exceed the directory limit.
awk 'BEGIN {
    for (i = 0; i < 62; ++i) print "Icon slot" i
    print "select: Icon -> Integer ! {} = {"
    for (i = 0; i < 62; ++i) print "    slot" i " => " i
    print "}"
    print "main: Integer -> Integer ! {} = { n => select(slot61) }"
}' > "$p/limit.ax"
execute limit.ax 61
echo 'Icon overflow' >> "$p/limit.ax"
reject limit.ax 'More than 62 icons'

# The standard Color is a union with a finite and a pattern alternative.
# Event defaults name another field, never an executable Event value.
cp "$repo/lib/values.axiom" "$p/values.axiom"
cat > "$p/data.ax" <<'AX'
import { Color, ColorName, Hex, gray, blue } from "./values.axiom"
import { Event } from "axiom:render"
Input { change: Event = value, value: Text = "" }
Swatch { color: Color = gray }
choose: ColorName -> Integer ! {} = { c => { if c == gray { return 40 }; if c == blue { return 2 }; return 0 } }
score: Color -> Integer ! {} = {
    c in ColorName => choose(c)
    h in Hex => 0
}
Swatch second { color = blue }
main: Integer -> Integer ! {} = { n => score(Swatch().color) + score(second.color) }
AX
execute data.ax 42
# A link to another field supplies no executable event value.
sed 's/score(Swatch().color) + score(second.color)/count(Input().value)/' "$p/data.ax" > "$p/no-event.ax"
reject no-event.ax 'Incompatible'
cat > "$p/document.ax" <<'AX'
import { Color } from "./values.axiom"
import { Event, Destination } from "axiom:render"
Swatch { color: Color = gray }
Input { change: Event = value, value: Text = "default" }
Page
Destination Display {
    Page = "$children"
    Swatch = "$name:$color"
    Input = "$name:$value$change"
}
Page "body" {
    Swatch "first" {}
    Swatch "second" { color = blue }
    Input "third" {}
}
AX
printf 'first:gray\nsecond:blue\nthird:default\n' > "$dir/expected"
draw document.ax
for target in missing change; do
    sed "s/Event = value/Event = $target/" "$p/data.ax" > "$p/bad.ax"
    reject bad.ax 'Incompatible'
done
sed 's/Event = value, value: Text = ""/Event = value, value: List(Integer)/' "$p/data.ax" > "$p/bad.ax"
reject bad.ax 'Incompatible'
sed 's/Color = gray/Color = nowhere/' "$p/data.ax" > "$p/bad.ax"
reject bad.ax 'Incompatible'
cat > "$p/ambiguous.ax" <<'AX'
One = {same, left}
Two = {same, right}
Either = One | Two
Item { side: Either = same }
main: Integer -> Integer ! {} = { n => n }
AX
reject ambiguous.ax 'Incompatible'
echo "Passed $checks project picture and field checks."
