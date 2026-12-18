#!/usr/bin/env bash
# A component is resolved and checked before the renderer starts writing.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-components.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
echo "Component tests in $dir"
checks=0
invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
reject() {
    local status=0
    invoke "$@" > "$dir/error" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/error") -ne 1 ]] ||
       ! grep -Eq '^[^ ]+ axiomc [0-9]+:[0-9]+  .+' "$dir/error"; then
        echo "Expected one diagnostic for $*" >&2
        head -c 220 "$dir/error" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
digest() {
    if command -v sha256sum >/dev/null; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}
# An open output can receive the same key on alternative paths only.
cat > "$dir/open.ax" <<'AX'
Destination
Mode = {light, dark}
Theme { mode: Mode = dark }
Vars
colors: Theme -> Vars ! {} = {
    p in Theme => {
        return Vars "root" {
            if p.mode == dark {
                ink = "white"
            } else {
                "ink" = "black"
            }
            "--scheme" = p.mode
        }
    }
}
Destination Css { Vars = "$fields" }
Theme page {}
AX
invoke render --project "$dir" open.ax > "$dir/colors"
grep -Fq 'ink: white' "$dir/colors"
grep -Fq -- '--scheme: dark' "$dir/colors"
checks=$((checks + 2))
sed 's/"--scheme"/"ink"/' "$dir/open.ax" > "$dir/duplicate.ax"
reject render --project "$dir" duplicate.ax
grep -Fq 'Expected a fresh identifier' "$dir/error"

# Full output captured independently with the repository's Rust renderer.
invoke render --project "$repo" examples/ui/components.axiom > "$dir/gallery"
[[ $(digest "$dir/gallery") == 0770b823291ae081ae339523c008d93796b7895c1a54b767e2caf7061cf39281 ]]
checks=$((checks + 1))

cat > "$dir/radio.ax" <<'AX'
import { RadioGroup, Radio } from "axiom:ui"
RadioGroup "Title" {
    description = "Pick"
    Radio "One" { selected = on }
    Radio "Two" { }
}
AX
invoke render --project "$dir" radio.ax > "$dir/radio"
for part in 'ax-border-accent ax-stroke-thick' 'ax-fill-accent ax-border-none' \
    'ax-border-quiet ax-stroke-thick' 'ax-fill-none ax-border-none' '>One</span>' '>Two</span>'; do
    [[ $(grep -Fc "$part" "$dir/radio") -eq 1 ]]
    checks=$((checks + 1))
done

cat > "$dir/switch.ax" <<'AX'
Destination
Flag = {on, off}
Ink = {quiet, loud}
Switch { selected: Flag = off, tone: Ink = loud, value: Text = "default", length: Integer = 12 }
paint: Switch -> Ink ! {} = {
    s in Switch => {
        if s.selected != off { return s.tone }
        return quiet
    }
}
component: Switch -> Label ! {} = {
    s in Switch => {
        return Label "label" {
            tone = paint(s)
            if s.selected == on {
                caption = "$s.name/$s.value:$s.length $USD"
            } else {
                caption = s.value
            }
            s.children
        }
    }
}
Label { tone: Ink, caption: Text }
Line
Destination Painted {
    frame = "$name[$children]"
    Label = "$tone:$caption($children)"
    Line = "$name"
}
Destination Direct {
    Switch = "$name/$value:$selected$children"
    Line = "<$name>"
}
Switch "Door" {
    selected = on
    value = "A$s.name"
    Line "inside" {}
}
AX
draw() {
    invoke render --project "$dir" switch.ax --to switch.ax "$1" > "$dir/out" || { head -3 "$dir/out" >&2; exit 1; }
    printf '%s\n' "$2" | cmp - "$dir/out"
    checks=$((checks + 1))
}
draw Painted 'Door[loud:Door/A$s.name:12 $USD(inside)]'
draw Direct 'Door/A$s.name:on<inside>'
reject render --project "$dir" switch.ax
sed 's/selected = on/selected = off/' "$dir/switch.ax" > "$dir/unselected.ax"
invoke render --project "$dir" unselected.ax --to unselected.ax Painted > "$dir/out"
printf '%s\n' 'Door[quiet:A$s.name(inside)]' | cmp - "$dir/out"
checks=$((checks + 1))
# Bad mappings and frames are rejected even when selecting the other
# destination. There is no executable or untyped fallback.
for change in \
    's/\$s.value/\$s.unknown/' \
    's/tone = paint(s)/tone = s.selected/' \
    's/paint: Switch -> Ink ! {}/paint: Switch -> Ink ! {Terminal}/' \
    's/frame = .*/frame = "$children$children"/' \
    's/frame = .*/frame = "$missing"/' \
    's/return Label "label"/return Line "label"/' \
    's/selected = on/selected = missing/'; do
    sed "$change" "$dir/switch.ax" > "$dir/bad.ax"
    reject check --project "$dir" bad.ax
    reject render --project "$dir" bad.ax --to bad.ax Direct
done
sed 's/s\.children/s.children; s.children/' "$dir/switch.ax" > "$dir/reuse.ax"
reject render --project "$dir" reuse.ax --to reuse.ax Painted
cat > "$dir/ambiguous.ax" <<'AX'
Destination
Subject { body: Text = "one" }
Other
first: Subject -> Other ! {} = { s => { return Other "first" { s.children } } }
second: Subject -> Other ! {} = { s => { return Other "second" { s.children } } }
Destination Out { Other = "$name" }
Subject "test" {}
AX
reject render --project "$dir" ambiguous.ax
cat > "$dir/cycle.ax" <<'AX'
Destination
One
Two
Other
one: One -> Two ! {} = { s => { return Two "a" { s.children } } }
two: Two -> One ! {} = { s => { return One "b" { s.children } } }
Destination Out { Other = "$name" }
One "test" {}
AX
reject render --project "$dir" cycle.ax
# A dynamic empty span may start and end at offset zero. A failed
# prefix comparison used to match every key at this offset.
cat > "$dir/empty.ax" <<'AX'
Destination
Words
Flag = {on, off}
Input { title: Text = "", enabled: Flag = on }
Output { caption: Text = "default" }
make: Input -> Output ! {} = {
    s in Input => {
        return Output "out" {
            caption = "$s.title"
        }
    }
}
Destination Print {
    Output = "[$caption]"
    Words caption { "abc" = "MATCH" }
}
Input "test" {}
AX
sed 's/"abc" =/"" = "EMPTY", "abc" =/' "$dir/empty.ax" > "$dir/empty-key.ax"
invoke render --project "$dir" empty.ax > "$dir/out"
printf '[]\n' | cmp - "$dir/out"
invoke render --project "$dir" empty-key.ax > "$dir/out"
printf '[EMPTY]\n' | cmp - "$dir/out"
checks=$((checks + 2))
# The branches in switch.ax write the same property in opposite arms.
# A write before or after a branch overlaps it, even for a default.
for value in \
    'caption = "first"; if s.enabled == on { caption = "second" }' \
    'if s.enabled == on { caption = "first" }; caption = "second"' \
    'if s.enabled == on { caption = "first"; if s.enabled == on { caption = "second" } }'; do
    sed "s/^            caption = .*/            $value/" "$dir/empty.ax" > "$dir/dup.ax"
    reject check --project "$dir" dup.ax
    reject render --project "$dir" dup.ax
done
# A private settings read can use the same record addresses and type
# names as the actual page. Even its event paths must stay identical.
page="$dir/private"
mkdir "$page"
cat > "$page/main.ax" <<'AX'
import { Column, Button } from "axiom:ui"
caption: Text = "ok"
Column Page {
    Button { press { caption = "a" } }
    Button { press { caption = "b" } }
}
AX
invoke render --project "$page" main.ax > "$page/expected"
for i in 1 2; do grep -Fq "data-ax-press=\"Page.Button $i\"" "$page/expected"; done
for name in axiom.ax axiom.axiom; do
    printf '%s\n' Column Button 'caption: Text = "ok"' 'Column Page {' '    Button' '    Button' '}' > "$page/$name"
    invoke render --project "$page" main.ax | cmp - "$page/expected"
    checks=$((checks + 1))
done
# Only known capitalized types in the current file can omit a title.
# A name from a sibling or a different file cannot create that role.
cat > "$dir/unnamed.ax" <<'AX'
Destination
Column
Row
Destination Out {
    Column = "[$name:$children]"
    Row = "<$name>"
}
Column Page {
    Row
    Row Title
    Column {
        Row
        Row "x"
    }
    Row
}
AX
invoke render --project "$dir" unnamed.ax > "$dir/out"
printf '%s\n' '[Page:<>' '<Title>' '[:<>' '<x>]' '<>]' | cmp - "$dir/out"
checks=$((checks + 1))
sed 's/Row/row/g' "$dir/unnamed.ax" > "$dir/lower.ax"
reject render --project "$dir" lower.ax
sed 's/^    Row$/    Row { bad = 1 }/' "$dir/unnamed.ax" > "$dir/invalid.ax"
reject render --project "$dir" invalid.ax
sed 's/^    Row$/    Row {} extra/' "$dir/unnamed.ax" > "$dir/junk.ax"
reject render --project "$dir" junk.ax
# Nested arguments select templates by identity. Both Row and Cell
# need the same helper. The title alone cannot select the other one.
cat > "$dir/needs.ax" <<'AX'
import { Destination, Words, Requires } from "axiom:render"
Panel
Cell
Symbol
Theme = {plain, bold}
Size = Theme | 0..9
Shape = Cell | Deferred
Deferred
Row { shape: Shape, padding: Size }
Decor = {palette, library}
box: Panel -> Row ! {} = {
    item in Panel => {
        return Row {
            shape = Cell item.name
            padding = 9
        }
    }
}
Panel "Symbol $library" {}
Destination Textual {
    frame = """
    $children
    $palette
    $library
    """
    Row = "[$shape $padding]"
    Cell = "<$name>"
    Symbol = "unused"
    Requires palette { Row, Cell }
    Requires library { Symbol }
    Words Decor {
        palette = """
        $name stays literal
        """
        library = """
        Unexpected
        """
    }
}
AX
invoke render --project "$dir" needs.ax > "$dir/out"
printf '%s\n' '[<Symbol $library> 9]' '$name stays literal' '' > "$dir/expected"
cmp "$dir/expected" "$dir/out"
checks=$((checks + 1))
for edit in \
    's/Cell item.name/Symbol item.name/' \
    's/padding = 9/padding = 10/' \
    's/padding = 9/padding = 9, padding = 8/' \
    's/Shape = Cell | Deferred/Shape = Cell | Unknown/' \
    's/Shape = Cell | Deferred/Shape = Cell | Deferred | Deferred/' \
    's/Row, Cell/Cell, Cell/' \
    's/{ Symbol }/{ Cell, Panel }/' \
    's/Requires palette/Requires unknown/' \
    's/^    \$library$/    $palette/' \
    '/^    \$library$/d' \
    's/^    \$children$/    $early/;s/^    \$library$/    $children/;s/^    \$early$/    $library/'
do
    sed "$edit" "$dir/needs.ax" > "$dir/bad.ax"
    reject render --project "$dir" bad.ax
done

cat > "$dir/edits.ax" <<'AX'
import { Column, Button, Input, Label } from "axiom:ui"
first: Text = "left"
second: Text = "right"
x: Number = 3
Column Probe {
    Input Name {
        text = first
        edit { second = first }
    }
    Button Swap {
        press {
            first = second
            second = first
            x = x + 2 * (7 - 3)
        }
    }
    Label "$first, $second"
}
AX
invoke render --project "$dir" edits.ax --to axiom:swiftui > "$dir/edits"
grep -Fq 'let axNext0 = newValue; let axNext1 = app.first; app.first = axNext0; app.second = axNext1' "$dir/edits"
grep -Fq 'let axNext0 = app.second; let axNext1 = app.first; let axNext2 = (app.x + (2.0 * (7.0 - 3.0)))' "$dir/edits"
checks=$((checks + 1))
for edit in 's/second = first }/first = second }/' 's/second = first }/second = x }/'
do
    sed "$edit" "$dir/edits.ax" > "$dir/bad.ax"
    reject render --project "$dir" bad.ax --to axiom:swiftui
done

for file in examples/ui/{counter,settings,components}.axiom apps/installer/installer.axiom examples/apps/canvas/canvas.axiom
do
    invoke render --project "$repo" "$file" --to axiom:swiftui > "$dir/host"
    case "$file" in
        *installer.axiom) grep -Fq 'struct AxProcess:' "$dir/host" ;;
        *canvas.axiom)
            grep -Fq 'struct AxGallery:' "$dir/host"
            grep -Fq 'public func galleryIndex(' "$dir/host" ;;
        *settings.axiom)
            grep -Fq 'newValue in app.name = newValue' "$dir/host"
            grep -Fq 'Button(action: { app.view = "Code" })' "$dir/host"
            grep -Fq '.disabled(false)' "$dir/host"
            if grep -Fq 'struct AxTab:' "$dir/host"; then exit 1; fi ;;
        *components.axiom)
            grep -Fq 'struct AxButton:' "$dir/host"
            [[ $(grep -Fc 'AxiomIcon(encoded: "%3Csvg' "$dir/host") -eq 5 ]]
            if grep -Eq '<svg[[:space:]]|^[[:space:]]*none$' "$dir/host"; then exit 1; fi
            awk '/Text\("Archive"\)/ { found=1 }
                 found && /[.]disabled\(/ { disabled = /[.]disabled\(true\)/; exit }
                 END { if (!disabled) exit 1 }' "$dir/host" ;;
        *) grep -Fq 'struct AxButton:' "$dir/host" ;;
    esac
    if [[ "$file" != *installer.axiom ]] && grep -Fq 'struct AxProcess:' "$dir/host"; then exit 1; fi
    if [[ "$file" != *canvas.axiom ]] && grep -Eq 'class AxLibrary:|public func galleryIndex' "$dir/host"; then exit 1; fi
    checks=$((checks + 1))
done
echo "Passed $checks component checks."
