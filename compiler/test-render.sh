#!/usr/bin/env bash
# No source program runs during rendering. Run the compiler itself under
# AXIOM_RUNNER when checking a translated target.
set -euo pipefail
compiler=$1
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-render.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
checks=0

invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
draw() {
    invoke render --project "$dir" "$1" > "$dir/out" || { head -2 "$dir/out" >&2; exit 1; }
    cmp "$dir/want" "$dir/out"
    checks=$((checks + 1))
}
reject() {
    local status=0
    invoke "$@" > "$dir/errors" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/errors") -ne 1 ]] ||
       ! grep -Eq '^[^ ]+ axiomc [0-9]+:[0-9]+  .+$' "$dir/errors"; then
        echo "Expected one diagnostic before any output for $*" >&2
        head -c 260 "$dir/errors" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
reject_input() {
    reject check --project "$dir" bad.ax
    reject render --project "$dir" bad.ax
    reject compile --project "$dir" bad.ax
}
invoke render --project "$root" web/style.axiom > "$dir/editor.css"
cmp "$dir/editor.css" "$root/web/style.css"
invoke render --project "$root" lib/ui-sheet.axiom > "$dir/kit.css"
grep -Fq '.ax-column {' "$dir/kit.css"
grep -Fq 'content: "\2713";' "$dir/kit.css"
checks=$((checks + 2))
sed 's/"font-family" = /"font-familyy" = /' "$root/web/style.axiom" > "$dir/bad.ax"
reject_input

cat > "$dir/names.ax" <<'AX'
Destination
Reihe
Eintrag { größe: Text }
Destination Liste {
    Reihe = "$children"
    Eintrag = "$name = $größe"
}
Reihe Tafel {
    Eintrag seite { größe = "12" }
}
AX
printf 'seite = 12\n' > "$dir/want"
draw names.ax

cat > "$dir/example.ax" <<'AX'
Destination
Container
Chip { "my-label": Text, width: Text }
Destination Lines {
    Container = "$children"
    Chip = "$name <$fields> $$"
    Field = "$name=$value"
}
Container menu {
    Chip "New" { "my-label" = 'a "b" $name' }
    Chip "Second" { "my-label" = "Bye" }
}
main: Integer -> Integer ! {Terminal} = { n => line("never") }
AX
cat > "$dir/want" <<'EXPECTED'
New <my-label=a "b" $name> $
Second <my-label=Bye> $
EXPECTED
draw example.ax
# Numeric set construction borrows temporary cells during declaration.
# It must never select a different command or suppress rendering.
{ echo 'Numbers = {1, 2}'; cat "$dir/example.ax"; } > "$dir/numbers.ax"
draw numbers.ax
printf 'Numbers = {1, 2}\nPage\nPage sample { x = "ok" }\n' > "$dir/numbers.ax"
reject render --project "$dir" numbers.ax
sed 's/^    Chip = .*/    Chip = "$name\/$fields"/' "$dir/example.ax" > "$dir/other.ax"
cat > "$dir/want" <<'EXPECTED'
New/my-label=a "b" $name
Second/my-label=Bye
EXPECTED
draw other.ax
cat > "$dir/alias.ax" <<'AX'
Destination
Page
Alias = Page
Item
Elem = Item
Destination Out {
    Alias = "$children"
    Elem = "hello $name"
}
Alias card {
    Item one {}
    Elem two
}
AX
printf 'hello one\nhello two\n' > "$dir/want"
draw alias.ax
sed 's/Alias = "$children"/Alias = "static"/; /    Item one/d; /    Elem two/d' "$dir/alias.ax" > "$dir/static.ax"
printf 'static\n' > "$dir/want"
draw static.ax
sed 's/Alias = "$children"/Alias = "$children" Elem = "$name"/; /    Elem = "hello/d' "$dir/alias.ax" > "$dir/bad.ax"
reject_input

cat > "$dir/keys.ax" <<'AX'
Sample { "x-value": Integer, "width": Integer, "from": Integer }
Sample top { "x-value" = 5, width = 4, from = 1 }
main: Integer -> Integer ! {} = {
    n => {
        let data = Sample { "x-value" = top."x-value", width = 3, from = 7 }
        return data."x-value" + data."width" + data.from
    }
}
AX
invoke compile --project "$dir" keys.ax > "$dir/keys.s"
grep -q '\.text' "$dir/keys.s"
checks=$((checks + 1))
cat > "$dir/script.ax" <<'AX'
import { Program } from "axiom:ui-script"
Program data { value = "{}" }
AX
invoke render --project "$dir" script.ax > "$dir/script.txt"
grep -Fq 'const page = {};' "$dir/script.txt"
checks=$((checks + 1))

for change in \
    's/width: Text/"my-label": Text/' \
    's/width: Text/"": Text/' \
    's/width: Text/"bad\\tname": Text/' \
    's/width: Text/"width": Text, width: Text/' \
    's/width: Text/"width": Text, "width": Text/' \
    's/"Bye"/"Bye", width = "1", "width" = "2"/' \
    's/"Bye"/"Bye", width = "1", width = "2"/' \
    's/"Bye"/"Bye", bad = "2"/' \
    's/"Bye"/7/' \
    's/"Bye"/get(0)/' \
    's/"Bye"/"bad\\q"/' \
    's/"Bye"/"Bye", Chip nested { height = "1" }/' \
    's/Chip "Second"/Missing "Second"/' \
    's/Chip = /Unknown = /' \
    's/Container = "$children"/Container = "$fields$children"/' \
    's/Field = "$name=$value"/Field = "$children"/' \
    's/Field = "$name=$value"/Field = "$unknown"/' \
    's/Chip = /Chip = "$name", Chip = /'; do
    sed "$change" "$dir/example.ax" > "$dir/bad.ax"
    reject_input
done
for change in \
    's/"Bye"/"Bye", Chip nested { width = "1" }/' \
    '/Chip = /d' \
    '/Container = /d' \
    's/Container = "$children"/Container = "$fields"/' \
    's/Chip = .*/Chip = "$name"/' \
    's/Chip = .*/Chip = "$value"/'; do
    sed "$change" "$dir/example.ax" > "$dir/bad.ax"
    reject render --project "$dir" bad.ax
done
cp "$dir/example.ax" "$dir/bad.ax"
echo 'Destination More { Container = "$children" }' >> "$dir/bad.ax"
reject render --project "$dir" bad.ax
cp "$dir/example.ax" "$dir/bad.ax"
echo 'Container other {}' >> "$dir/bad.ax"
reject render --project "$dir" bad.ax

cp "$dir/example.ax" "$dir/bad.ax"
echo 'Chip singleton { "my-label" = "y", width = "1" }' >> "$dir/bad.ax"
reject render --project "$dir" bad.ax
# The largest transportable value has 31 fields. Wider flat text
# schemas still have a typed field directory, including at width 32.
for width in 31 32 33; do
    awk -v n="$width" 'BEGIN {
        print "Box {"
        for (i = 1; i <= n; i++) print "  f" i ": Text"
        print "}"
        print "Destination"
        print "Destination Plain { Box = \"$fields\" }"
        print "Box root {"
        for (i = 1; i <= n; i++) print "  f" i " = \"x\""
        print "}"
    }' > "$dir/boundary.ax"
    awk -v n="$width" 'BEGIN { for (i = 1; i <= n; i++) print "f" i ": x" }' > "$dir/want"
    draw boundary.ax
done
awk 'BEGIN {
    print "Wide {"
    for (i = 1; i <= 150; i++) print "  field" i ": Text"
    print "}"
    print "Destination"
    print "Destination Out { Wide = \"$fields\" }"
    print "Wide root { field149 = \"ok\", field1 = \"next\" }"
}' > "$dir/wide.ax"
printf 'field149: ok\nfield1: next\n' > "$dir/want"
draw wide.ax
for bad in 'wrong: Wide' 'main: Integer -> Integer ! {} = { n => root.field1 }' \
    'main: Integer -> Integer ! {} = { n => { let x = Wide(); return n } }'; do
    cp "$dir/wide.ax" "$dir/bad.ax"
    echo "$bad" >> "$dir/bad.ax"
    reject_input
done
# The last allowed byte is the closing newline. A failure at that
# boundary must leave all 539,999 preceding bytes unpublished.
for n in 539999 540000; do
    {
        printf 'Destination\nPage\nDestination Plain { Page = "'
        printf '%*s' "$n" '' | tr ' ' A
        printf '$children" }\nPage root {}\n'
    } > "$dir/full.ax"
    if [[ $n == 539999 ]]; then
        { printf '%*s' "$n" '' | tr ' ' A; printf '\n'; } > "$dir/want"
        draw full.ax
    else
        reject render --project "$dir" full.ax
        grep -q 'output limit' "$dir/errors"
    fi
done
# The editor pages include finite defaults, typed containers, hidden
# metadata and one component named Files. Compare the tracked output.
invoke render --project "$root" web/shell.axiom > "$dir/shell.html"
cmp "$dir/shell.html" "$root/web/index.html"
invoke render --project "$root" web/features.axiom > "$dir/features.html"
cmp "$dir/features.html" "$root/web/features.html"
checks=$((checks + 2))

# Reference hashes from axiom render, once with the imported destination,
# once with --to examples/ui/swiftui.axiom. Confirm equivalent file keys
# and explicit selection, including an already imported file.
digest() {
    if command -v sha256sum >/dev/null; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}
invoke render --project "$root" examples/ui/inline-labels.axiom Receipt > "$dir/receipt"
for text in 'Hello Alex' 'Temperature: 21 °C' 'Price: 42 CHF'; do
    grep -Fq ">$text</span>" "$dir/receipt"
done
cat > "$dir/label.ax" <<'AX'
import { Column, Label, Html } from "axiom:ui"
User { name: Text }
Order { buyer: User }
User user { name = "<&$price>" }
Order order { buyer = user }
price: Number = -42
Column Receipt {
    Label order.buyer.name "" " " price " " order.buyer.name
    Label "a" "a" "" "b"
}
AX
invoke render --project "$dir" label.ax Receipt > "$dir/label"
grep -Fq '>&lt;&amp;$price&gt; -42 &lt;&amp;$price&gt;</span>' "$dir/label"
grep -Fq '>aab</span>' "$dir/label"
for path in order order.buyer order.bad order.buyer.name.bad; do
    sed "s/order.buyer.name/$path/g" "$dir/label.ax" > "$dir/bad.ax"
    reject render --project "$dir" bad.ax Receipt
done
checks=$((checks + 5))
invoke render --project "$root" examples/ui/board.axiom > "$dir/board"
[[ $(digest "$dir/board") == bdedab61971eeb19799a181fa7b392ae7e1380f2c20a824c19366155a2c943f5 ]]
invoke render --project "$root" examples/ui/board.axiom --to ./examples/ui/html.axiom Html | cmp - "$dir/board"
invoke render --project "$root" examples/ui/board.axiom --to examples/ui/swiftui.axiom > "$dir/swift"
[[ $(digest "$dir/swift") == 05eeb89c6d8e84b7f78cfd7365897477b5a98529355ee7aea23f146507ead464 ]]
invoke render --project "$root" examples/ui/board.axiom --to examples/ui/swiftui.axiom SwiftUI | cmp - "$dir/swift"
checks=$((checks + 4))
reject render --project "$root" examples/ui/board.axiom --to examples/ui/html.axiom SwiftUI
reject render --project "$root" examples/ui/board.axiom --to examples/ui/board.axiom Html

cat > "$dir/palette.ax" <<'AX'
Shade = {low, high}
Page
Group { label: Text = "<default>", tint: Shade = low }
Leaf { shade: Shade = high, label: Text }
Destination
Words
AX
cat > "$dir/ink.ax" <<'AX'
import { Destination, Words } from "./palette.ax"
Destination Ink {
    Page = "$name / $children"
    Group = "$tint $children | $label / $tint"
    Leaf = "$label/$shade"
    Words Shade { low = "<L>", high = "<H>" }
    Words tint { low = "group" }
    Words label { "id" = "$literal" }
    Words escape {
        "&" = "&amp;", "<" = "&lt;", ">" = "&gt;"
        "AB" = "&", "A" = "B", "B" = "", "\"" = "'"
        "\\" = "/", "\n" = "!", "🐝" = "bee"
    }
}
AX
cat > "$dir/mixed.ax" <<'AX'
import { Page, Group, Leaf } from "./palette.ax"
import { Ink } from "./ink.ax"
Page "A&B <AB> \"\\\n🐝" {
    Group top {
        Leaf x { label = "id" }
        Leaf y { shade = low, label = "id + &AB$name" }
    }
    Group next {
        Leaf z { label = "x" }
        tint = high
        label = "after"
    }
}
AX
cat > "$dir/want" <<'EXPECTED'
B&amp; &lt;&&gt; '/!bee / group $literal/<H>
id + &amp;&$name/<L> | &lt;default&gt; / group
<H> x/<H> | after / <H>
EXPECTED
draw mixed.ax

# A quoted title is data. It is not an importable value. With multiple
# destinations the file alone no longer disambiguates the request.
cat > "$dir/two.ax" <<'AX'
Destination
Page
Destination A { Page = "$name A" }
Destination B { Page = "$name B" }
Page 'A $title' {}
AX
reject render --project "$dir" two.ax
reject render --project "$dir" two.ax --to two.ax
reject render --project "$dir" two.ax --to two.ax C
for name in A B; do
    invoke render --project "$dir" two.ax --to ./two.ax "$name" > "$dir/out"
    printf 'A $title %s\n' "$name" | cmp - "$dir/out"
    checks=$((checks + 1))
done
cp "$dir/two.ax" "$dir/bad.ax"
echo 'Page "other" {}' >> "$dir/bad.ax"
reject render --project "$dir" bad.ax --to bad.ax A
sed 's/Destination A {/Destination "A" {/' "$dir/two.ax" > "$dir/bad.ax"
reject_input
for change in \
    's/shade = low/shade = cold/' \
    's/shade = low/shade = "low"/' \
    's/tint = high/tint = 1/' \
    's/tint = high/tint = low, tint = high/' \
    's/label = "after"/label = high/' \
    's/label = "after"/title = "after"/' \
    's/Leaf z/Unknown z/'; do
    sed "$change" "$dir/mixed.ax" > "$dir/bad.ax"
    reject_input
done
sed 's/Leaf z { label = "x" }/Leaf z/' "$dir/mixed.ax" > "$dir/bad.ax"
reject render --project "$dir" bad.ax
for change in \
    's/Words escape {/Words escape { "" = "x",/' \
    's/Words escape {/Words escape { "A" = "x",/' \
    's/Words escape {/Words tint { high = "x" }\n    Words escape {/' \
    's/Words label {/Words label { id = "x",/' \
    's/Words label {/Words label { bad = get(0),/' \
    's/Leaf = "$label/Leaf = "$missing/'; do
    sed "$change" "$dir/ink.ax" > "$dir/invalid.ax"
    sed 's/ink.ax/invalid.ax/' "$dir/mixed.ax" > "$dir/bad.ax"
    reject_input
done

# The second root follows the same path and import rules as the entry.
# A file with no destination must never borrow one from its dependencies.
printf 'import { Ink } from "./ink.ax"\n' > "$dir/import.ax"
reject render --project "$dir" mixed.ax --to import.ax Ink
printf 'import { Ink } from "./ink.ax"\nbad: Integer -> Integer ! {} = { x => missing }\n' > "$dir/broken.ax"
reject render --project "$dir" mixed.ax --to broken.ax
for args in '--to' '--to ../outside.ax' '--to /outside.ax' '--to ink.ax Ink more' '--other ink.ax'; do
    rc=0
    invoke render --project "$dir" mixed.ax $args > "$dir/errors" || rc=$?
    [[ $rc == 2 && -s "$dir/errors" ]]
    checks=$((checks + 1))
done

# This fixture uses eight project records before its leaves. The index
# fills before the node arena. test-verify.sh exercises that second limit.
for size in 6053 6054; do
    awk -v n="$size" 'BEGIN {
        print "Page\nLeaf\nDestination"
        print "Destination Plain { Page = \"$children\", Leaf = \"\" }"
        print "Page data {"
        for (i = 0; i < n; i++) print "Leaf l"
        print "}"
    }' > "$dir/tree.ax"
    if [[ $size == 6053 ]]; then
        invoke render --project "$dir" tree.ax > "$dir/tree"
        [[ $(wc -c < "$dir/tree") -eq $size && $(wc -l < "$dir/tree") -eq $size ]]
        checks=$((checks + 1))
    else
        rc=0
        invoke render --project "$dir" tree.ax > "$dir/errors" || rc=$?
        [[ $rc == 1 ]]
        printf 'tree.ax  values: declaration index full, check incomplete\n' | cmp - "$dir/errors"
        checks=$((checks + 1))
    fi
done
echo "$checks native rendering checks passed"
