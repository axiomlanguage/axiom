#!/usr/bin/env bash
# Same compiler, target, disk-backed scratch, CC and AXIOM_RUNNER as test.sh.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-project.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
echo "Axiom project target $target, test files in $dir"
checks=0

# Check and assemble the same graph. Exercise the actual compiled code
# to catch accidental capture even where both meanings are well typed.
run_project() {
    local name=$1 root=$2 entry=$3 code=$4 expected=$5 actual=0
    "$compiler" check --project "$root" "$entry" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
    printf '%s\n' "${6:-Native contracts and bodies checked.}" | cmp - "$dir/$name.check"
    "$compiler" compile --target "$platform" --project "$root" "$entry" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name.bin"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" < /dev/null > "$dir/$name.out" || actual=$?
    if [[ $actual != "$code" ]] || ! printf '%b' "$expected" | cmp - "$dir/$name.out"; then
        echo "$name expected exit $code and exact output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# A scalar, record field and the list operation have distinct meanings.
cat > "$dir/count.ax" <<'AX'
Entry { count: Integer }
count: Integer = 7
main: Integer -> Integer ! {} = {
    n in Integer => {
        let value = Entry { count = 3 }
        let items: List(Integer) = [n, n]
        return count + value.count + count(items)
    }
}
AX
run_project count "$dir" count.ax 12 ''

# The snapshot records byte addresses. The packed reader must find the
# entire spelling at each address, including aliases and tuple patterns.
cat > "$dir/values.ax" <<'AX'
Karte { größe: Integer }
π: Integer -> Karte ! {} = { n => Karte(größe: n + 1) }
AX
cat > "$dir/names.ax" <<'AX'
import { π as erstelle } from "./values.ax"
import * as Μονάδα from "./values.ax"
Ζ = {πρώτο, δεύτερο}
zahl: (Ζ, Bool) -> Integer ! {} = {
    (πρώτο, true) => 40
    (πρώτο, false) => 11
    (δεύτερο, true) => 12
    (δεύτερο, false) => 13
}
namespace Büro {
    lesen: Integer → Integer ! {} = {
        𐐀٢ in Integer => {
            let 結果 = Μονάδα.π(𐐀٢)
            return 結果.größe
        }
    }
}
main: Integer -> Integer ! {} = {
    n => {
        let wert = erstelle(zahl(πρώτο, true))
        return Büro.lesen(wert.größe)
    }
}
AX
run_project names "$dir" names.ax 42 ''

# An invalid source must be rejected by both commands. A trap, a usage
# error or a diagnostic mixed with a partial listing is a test failure.
reject_command() {
    local name=$1 expected=$2 detail=$3 actual=0
    shift 3
    "$compiler" "$@" > "$dir/$name.err" || actual=$?
    if [[ $actual != "$expected" ]] ||
       [[ $expected == 1 && $(wc -l < "$dir/$name.err") -ne 1 ]] ||
       ! grep -Fq -- "$detail" "$dir/$name.err" ||
       grep -Eq '^[[:space:]]*\.|^(_?main|Ax[^[:space:]]+):' "$dir/$name.err"; then
        echo "$name expected diagnostic '$detail' and exit $expected, received $actual" >&2
        head -3 "$dir/$name.err" >&2
        exit 1
    fi
}
reject_project() {
    local name=$1 root=$2 entry=$3 detail=$4 code=${5:-1}
    reject_command "$name-check" "$code" "$detail" check --project "$root" "$entry"
    reject_command "$name-compile" "$code" "$detail" compile --target "$platform" --project "$root" "$entry"
    cmp "$dir/$name-check.err" "$dir/$name-compile.err"
    checks=$((checks + 1))
}

p="$dir/units"
mkdir -p "$p/lib/extra" "$p/src" "$p/examples"
cp "$repo/examples/numbers.axiom" "$p/examples/numbers.axiom"
cat > "$p/src/numbers.ax" <<'AX'
import { Terminal } from "axiom:effects"
from "../examples/numbers.axiom" import Width as Measure, wide, share, pick, pairs, rows
import * as Numbers from "../examples/./numbers.axiom"
main: Integer -> Integer ! {Terminal} = {
    n => {
        let width: Measure = wide
        let angle: Number = Numbers.turn
        decimal(width + pick + pairs + rows + Numbers.below)
        put(32)
        decimal(angle)
        put(32)
        decimal(share)
        put(10)
        return 0
    }
}
AX
run_project numbers "$p" src/numbers.ax 0 '98 -22.5 0.25\n'
# The default-target command also takes its root from the right argument.
"$compiler" compile --project "$p" src/numbers.ax > "$dir/default.s"
grep -q '^AxFn302:' "$dir/default.s"

# A shared dependency and two files defining identical type, field,
# constructor and function names. Their record layouts deliberately differ.
cat > "$p/lib/base.ax" <<'AX'
offset: Integer = 2
AX
cat > "$p/lib/left.ax" <<'AX'
import { offset } from "./base.ax"
factor: Integer = 3
Box { cost: Integer, factor: Integer = 1 }
make: Integer -> Box ! {} = { n => Box(cost: n * factor + offset) }
AX
cat > "$p/lib/extra/right.ax" <<'AX'
factor: Integer = 7
Box { factor: Integer = 4, cost: Integer }
make: Integer -> Box ! {} = { n => Box(cost: n * factor - offset) }
from "../base.ax" import offset
AX
cat > "$p/src/items.ax" <<'AX'
import { Box as Item, make as produce, factor as rate } from "../lib/left.ax"
import * as Other from "../lib/extra/right.ax"
factor: Integer = 41
cost: Integer = 13
Box { cost: Integer }
shadow: Integer -> Integer ! {} = {
    rate => {
        let Other = Box(cost: rate)
        let produce = Other.cost + 1
        return produce
    }
}
main: Integer -> Integer ! {} = {
    n => {
        let a: Item = produce(5)
        let b: Other.Box = Other.make(5)
        if a.cost != 17 or b.cost != 33 { return 1 }
        if a.factor != 1 or b.factor != 4 { return 2 }
        if rate != 3 or Other.factor != 7 { return 3 }
        if shadow(9) != 10 { return 4 }
        return factor + cost
    }
}
AX
run_project items "$p" src/items.ax 54 ''

# Both directory syntaxes, nested groups, first and last imports, and
# punctuation on the same line as the next declaration.
cat > "$p/src/groups.ax" <<'AX'
from "../lib/" import { "left.ax": { factor as x }, "base.ax": * as Shared }
main: Integer -> Integer ! {} = { n => x * y + Shared.offset + bump(n) }
import { { factor as y from "right.ax" } from "extra/" } from "../lib/"; bump: Integer -> Integer ! {} = { n => n + 1 }
AX
run_project groups "$p" src/./groups.ax 24 ''

# The entry is part of the cycle. Resolving a function signature may
# require a later unit, but loading a module never evaluates its body.
cat > "$p/even.ax" <<'AX'
import { odd } from "./odd.ax"
even: Integer -> Integer ! {} = {
    n => {
        if n == 0 { return 1 }
        return odd(n - 1)
    }
}
main: Integer -> Integer ! {} = { n => even(10) + 2 * odd(11) + 4 * odd(10) }
AX
cat > "$p/odd.ax" <<'AX'
from "./lib/../even.ax" import even as other
odd: Integer -> Integer ! {} = {
    n => {
        if n == 0 { return 0 }
        return other(n - 1)
    }
}
AX
run_project cycle "$p" even.ax 3 ''

# Same effect spelling in two local files carries distinct obligations.
# The local effects.axiom is independent of the embedded module.
cat > "$p/effects.axiom" <<'AX'
effect Audit
record: Integer -> Integer ! {Audit} = { n => n + 10 }
AX
cat > "$p/lib/effects.axiom" <<'AX'
effect Audit
record: Integer -> Integer ! {Audit} = { n => n * 3 }
AX
cat > "$p/log.ax" <<'AX'
import { Audit as Change, record as plusTen } from "./effects.axiom"
import * as Log from "./lib/effects.axiom"
import { Terminal as Console, Network } from "axiom:effects"
main: Integer -> Integer ! {Change, Log.Audit, Console, Network} = {
    n => {
        decimal(Log.record(plusTen(4)))
        return 0
    }
}
AX
run_project log "$p" log.ax 0 '42'
sed 's/Change, Log.Audit, Console/Change, Console/' "$p/log.ax" > "$p/denied.ax"
reject_project missing-effect "$p" denied.ax 'Undeclared or repeated effect'

cat > "$p/color.ax" <<'AX'
Color = {blue, green}
AX
cat > "$p/dye.ax" <<'AX'
import { Color as Tone, blue as sky } from "./color.ax"
import * as Paint from "./color.ax"
isSky: Tone -> Bool ! {} = { tone => tone == sky }
main: Integer -> Integer ! {} = {
    n => {
        if isSky(Paint.green) { return 1 }
        if isSky(Paint.blue) { return 2 }
        return 3
    }
}
AX
run_project finite "$p" dye.ax 2 ''

# A bare name can shadow a namespace in both a function and a union
# payload. A qualified name must resolve to a member in the subject set.
cat > "$p/states.ax" <<'AX'
cost: Integer = 99
Light = {bright, dark}
Result = Integer | {empty}
AX
cat > "$p/patterns.ax" <<'AX'
import * as State from "./states.ax"
step: Integer -> Integer ! {} = { State => State + 1 }
weight: State.Light -> Integer ! {} = {
    State.bright => 1
    State.dark => 2
}
value: State.Result -> Integer ! {} = {
    State.empty => 3
    State in Integer => State
}
main: Integer -> Integer ! {} = {
    n => {
        if weight(State.dark) != 2 or weight(State.bright) != 1 { return 1 }
        if value(State.empty) != 3 or value(7) != 7 { return 2 }
        return State.cost + step(8)
    }
}
AX
run_project patterns "$p" patterns.ax 108 ''

# A conventional settings path can instead hold an ordinary module.
# Its earlier physical snapshot precedes the entry and imports base.ax.
# Read all three, retaining the owner's offsets in both directions.
snapshot="$dir/snapshot"
mkdir "$snapshot"
printf 'cost: Integer = 11\n' > "$snapshot/base.ax"
cat > "$snapshot/axiom.ax" <<'AX'
import { cost as initial } from "./base.ax"
amount: Integer -> Integer ! {} = { n => n * initial }
AX
cat > "$snapshot/main.ax" <<'AX'
import { amount } from "./axiom.ax"
from "./base.ax" import cost
main: Integer -> Integer ! {} = { n => amount(3) + cost }
AX
run_project earlier "$snapshot" main.ax 44 ''
printf 'import { unknown } from "./base.ax"\n' >> "$snapshot/axiom.ax"
reject_project earlier-error "$snapshot" main.ax 'axiom.ax axiomc 3:'

# A library may be checked on its own. It cannot supply another file's
# entry, even if the other file also declares main.
"$compiler" check --project "$p" lib/left.ax > "$dir/library.check"
printf 'Native library contracts and bodies checked.\n' | cmp - "$dir/library.check"
reject_command library 1 'entry named main' compile --project "$p" lib/left.ax
checks=$((checks + 1))
cat > "$p/entry.ax" <<'AX'
valid: Integer = 7
main: Integer -> Integer ! {} = { n => valid }
AX
cat > "$p/library.ax" <<'AX'
import { valid } from "./entry.ax"
readValid: Integer -> Integer ! {} = { n => valid }
AX
reject_project dependency-main "$p" library.ax 'entry.ax axiomc'
cat > "$p/invalid.ax" <<'AX'
valid: Integer = 7
broken: Integer -> Integer ! {} = { n => missing(n) }
AX
cat > "$p/indirect.ax" <<'AX'
import { factor } from "./lib/left.ax"
AX
cat > "$p/secret.ax" <<'AX'
secret: Integer = 23
AX
cat > "$p/isolated.ax" <<'AX'
apply: Integer -> Integer ! {} = { n => n + secret }
AX
# Spelled in two parts, so `npm run public` reads this script as a test, not a draft.
draft_mark='@'draft
cat > "$p/draft.ax" <<AX
${draft_mark}
valid: Integer = 9
AX
printf 'valid: Integer = 7\n' > "$p/guide.md"
printf 'valid: Integer = 99\n' > "$p/lib/missing.axiom"
printf 'bad: Text = "unterminated\n' > "$p/broken.ax"
printf 'valid: Integer = 1\0ignored\n' > "$p/nul.ax"

# All names, even unused imports, must bind exactly once and directly.
# Only add a valid main when checking imports in isolation.
simple='main: Integer -> Integer ! {} = { n => n }'
bad_import() {
    printf '%s\n%s\n' "$2" "$simple" > "$p/reject.ax"
    reject_project "$1" "$p" reject.ax "${3:-reject.ax}"
}
bad_import unused 'import { unknown } from "./lib/base.ax"' 'owned by the imported file'
bad_import missing 'import { valid } from "./absent.ax"' 'absent.ax'
bad_import missing-library 'import { valid } from "axiom:missing"' 'axiom:missing'
bad_import missing-effect-name 'import { Imaginary } from "axiom:effects"' 'owned by the imported file'
# An imported page part has no file capability. Only the actual effect
# permits fileInput. The test executes without opening any files.
echo Files > "$p/parts.ax"
cat > "$p/page.ax" <<'AX'
import { Files } from "./parts.ax"
import { Files as FileIO } from "axiom:effects"
Files files {}
main: Integer -> Integer ! {Terminal, Process, FileIO} = {
    n => { if n > 0 { return fileInput(n) }; return 41 }
}
AX
run_project page "$p" page.ax 41 '' 'parts.ax open type Files
Native declarations checked with 1 open.'
sed 's/Process, FileIO/Process, Files/' "$p/page.ax" > "$p/unsafe.ax"
reject_project part-effect "$p" unsafe.ax 'Undeclared or repeated effect'
bad_import early-files 'read: Integer -> Integer ! {Files} = { n => n }
Files' 'Undeclared or repeated effect'
bad_import duplicate-files 'import { Files } from "./parts.ax"
import { Files } from "axiom:effects"' 'Duplicate'
bad_import files-constant 'Files: Integer = 3' 'Expected a fresh identifier'
bad_import files-nested 'namespace Parts { Files }' 'Expected a fresh identifier'
bad_import unused-broken 'import { valid } from "./invalid.ax"' 'invalid.ax axiomc 2:'
bad_import malformed 'import { offset as } from "./lib/base.ax"'
bad_import empty 'import {} from "./lib/base.ax"'
bad_import empty-path 'from "" import offset'
bad_import bad-namespace 'import * from "./lib/base.ax"'
bad_import bad-member 'import { offset as y, offset as y } from "./lib/base.ax"' 'Duplicate'
bad_import repeated 'from "./lib/base.ax" import offset
from "./lib/./base.ax" import offset' 'Duplicate'
bad_import ambiguous 'import { factor } from "./lib/left.ax"
import { factor } from "./lib/extra/right.ax"' 'Duplicate'
bad_import alias-conflict 'import * as Most from "./lib/base.ax"
import { factor as Most } from "./lib/left.ax"' 'Duplicate'
bad_import local-conflict 'import { offset } from "./lib/base.ax"
offset: Integer = 88' 'Duplicate'
bad_import reexport 'import { factor } from "./indirect.ax"' 'owned by the imported file'
bad_import reexport-namespace 'import * as Indirect from "./indirect.ax"
bad: Integer -> Integer ! {} = { n => Indirect.factor }' 'owned by the imported file'
bad_import as-main 'import { offset as main } from "./lib/base.ax"'
bad_import duplicate-main 'import { valid } from "./entry.ax"' 'entry.ax axiomc'
bad_import nested 'bad: Integer -> Integer ! {} = {
    n => { import { offset } from "./lib/base.ax"; return n }
}' 'top-level import'
bad_import draft 'import { valid } from "./draft.ax"' 'draft.ax'
# Document paths are validated under the same root as source imports.
# Both directory forms retain a whole-document alias in its own file.
printf '# Notes\n' > "$p/lib/notes.mdx"
printf 'export default 0;\n' > "$p/lib/extra/card.jsx"
cat > "$p/lib/manual.ax" <<'AX'
from "./" import { "base.ax": { offset }, "notes.mdx": Notes }
import { { Preview from "card.jsx" } from "extra/" } from "./"
doc Notes
namespace Pages { doc Preview }
add: Integer -> Integer ! {} = { n => n + offset }
AX
cat > "$p/src/docs.ax" <<'AX'
import Guide from "../guide.md"
import Unused from "../lib/notes.mdx"
import { add } from "../lib/manual.ax"
namespace Manual { doc Guide }
namespace Local { Guide: Integer = 40 }
main: Integer -> Integer ! {} = { Guide => add(Local.Guide + Guide) }
AX
run_project documents "$p" src/docs.ax 42 ''
# Same sources, same assembly even if a document stops being valid text.
printf 'import Missing from "./missing.md"\nunterminated = [\n' > "$p/guide.md"
printf '\377\000\355\240\200' > "$p/lib/notes.mdx"
printf 'main: Integer -> Integer ! {} = { n => 99 }\n' > "$p/lib/extra/card.jsx"
"$compiler" compile --target "$platform" --project "$p" src/docs.ax > "$dir/changed-docs.s"
cmp "$dir/documents.s" "$dir/changed-docs.s"
checks=$((checks + 1))

# Rejections must reflect the attempted use, even if a document looks
# like valid source exporting exactly the requested name.
for document in guide.md lib/notes.mdx lib/extra/card.jsx; do
    printf 'valid: Integer = 7\n' > "$p/$document"
done
reject_project doc-entry "$p" guide.md 'relative Axiom entry' 2
reject_command doc-extra 2 'relative Axiom entry' render --project "$p" src/docs.ax --to guide.md
checks=$((checks + 1))
ln -s guide.md "$p/linked.md"
bad_import doc-link 'import Guide from "./linked.md"' 'linked.md'
bad_import doc-missing 'import Guide from "./absent.md"' 'absent.md'
bad_import doc-named 'import { valid } from "./guide.md"'
bad_import doc-star 'import * as Guide from "./guide.md"'
bad_import doc-source 'import Guide from "./lib/base.ax"'
bad_import doc-incomplete 'import Guide, Extra from "./guide.md"'
bad_import doc-duplicate 'import Guide from "./guide.md"
from "./lib/notes.mdx" import Guide'
bad_import doc-leak 'import { add } from "./lib/manual.ax"
doc Notes'
bad_import doc-reexport 'import { Notes } from "./lib/manual.ax"'
bad_import doc-qualified 'import * as Other from "./lib/manual.ax"
doc Other.Notes'
bad_import doc-ordinary 'import { offset } from "./lib/base.ax"
doc offset'
bad_import doc-result 'import Card from "./lib/extra/card.jsx"
make: Integer -> Card ! {}'

# An open renderer is a checked relationship on a named input type.
# Its target supplies no body, even when the file contains a program.
cat > "$p/lib/types.ax" <<'AX'
Age = 0..99
AX
cp "$p/lib/extra/card.jsx" "$p/lib/extra/Panel.JSX"
cat > "$p/draw.ax" <<'AX'
import * as Types from "./lib/types.ax"
import Card from "./lib/extra/Panel.JSX"
namespace Pages {
    draw: Types.Age -> Card ! {}
}
main: Integer -> Integer ! {} = { n => 17 }
AX
run_project renderer "$p" draw.ax 17 '' 'draw.ax open renderer Pages.draw -> lib/extra/Panel.JSX
Native declarations checked with 1 open.'
printf '\377\000main: Integer -> Integer ! {} = { n => 99 }\n' > "$p/lib/extra/Panel.JSX"
"$compiler" compile --target "$platform" --project "$p" draw.ax > "$dir/changed-renderer.s"
cmp "$dir/renderer.s" "$dir/changed-renderer.s"
checks=$((checks + 1))
sed '/^    draw:/a\
    draw(age) = todo "Supply the view."
' "$p/draw.ax" > "$p/open.ax"
run_project renderer-todo "$p" open.ax 17 '' 'open.ax open renderer Pages.draw -> lib/extra/Panel.JSX
Native declarations checked with 1 open.'
"$compiler" check --project "$repo" examples/render/shown.axiom > "$dir/shown.check"
cat <<'EXPECTED' | cmp - "$dir/shown.check"
examples/render/shown.axiom open renderer dial -> examples/render/dial.jsx
examples/render/shown.axiom open renderer loud -> examples/render/dial.jsx
examples/render/shown.axiom open renderer stops -> examples/render/stops.jsx
Native declarations checked with 3 open.
EXPECTED
checks=$((checks + 1))
renderer_alias='import Card from "./lib/extra/card.jsx"
Age = 0..99'
for misuse in 'make: (Age, Age) -> Card ! {}' \
    'make: Age -> Card ! {Terminal}' \
    'make: Age -> Card ! {} = { n => n }' \
    'make: Age -> Card ! {}; make(n) = n' \
    'make: Age -> Card ! {}; bad: Age -> Age ! {} = { n => make(n) }' \
    'make: Age -> Card.member ! {}' \
    'make: {"x"} -> Card ! {}' \
    'make: Age -> Card ! {}; value: Card = 2' \
    'make: Age -> Card ! {}; impure: Age -> Age ! {Card}' \
    'make: Card -> Age ! {}' \
    'namespace Local { make: Age -> Card ! {}; Age = 1..5 }'; do
    bad_import "renderer-misuse-$checks" "$renderer_alias
$misuse"
done
bad_import renderer-markdown 'import Page from "./guide.md"
Age = 0..99
make: Age -> Page ! {}' 'JSX document'

doc_alias='import Guide from "./guide.md"'
for misuse in 'doc Guide.valid' 'uses Guide' 'Guide: Integer = 11' \
    'namespace N { Guide: Integer = 1; doc Guide }' \
    'namespace N { doc Guide; Guide: Integer = 1 }' \
    'bad: Integer -> Integer ! {} = { n => Guide }' \
    'bad: Integer -> Integer ! {} = { n => Guide.valid }' \
    'bad: Integer -> Integer ! {Guide} = { n => n }'; do
    bad_import "doc-misuse-$checks" "$doc_alias
$misuse"
done

bad_import broken 'import * as Broken from "./broken.ax"' 'broken.ax'
bad_import nul 'import { valid } from "./nul.ax"' 'nul.ax'
bad_import capture 'import { secret } from "./secret.ax"
import { apply } from "./isolated.ax"' 'isolated.ax axiomc'
bad_import private-name 'import { make } from "./lib/left.ax"
bad: Integer -> Integer ! {} = { n => factor }' 'out of scope'
bad_import namespace-member 'import * as Base from "./lib/base.ax"
bad: Integer -> Integer ! {} = { n => Base.unknown }' 'owned by the imported file'
bad_import wrong-box 'import * as Left from "./lib/left.ax"
import * as Right from "./lib/extra/right.ax"
bad: Integer -> Left.Box ! {} = { n => Right.make(n) }' 'Incompatible'

# A projection consumed while probing for a routed case must never turn
# its final word into a new lexical binding, even with a type annotation.
bad_import qualified-argument 'import * as State from "./states.ax"
bad: Integer -> Integer ! {} = { State.cost => cost }' 'reject.ax axiomc 2:'
bad_import qualified-member 'import * as State from "./states.ax"
bad: Integer -> Integer ! {} = { State.bright in Integer => bright }' 'reject.ax axiomc 2:'
bad_import qualified-payload 'import * as State from "./states.ax"
bad: State.Result -> Integer ! {} = { n => match n: State.Result {
    State.empty => 1
    State.cost in Integer => cost
} }' 'reject.ax axiomc 4:'
bad_import unrelated-member 'import * as State from "./states.ax"
bad: State.Light -> Integer ! {} = { State.bright => 1 State.empty => 2 }' 'reject.ax axiomc 2:'

# Escapes must not pass even if a complete valid file exists at the
# destination. Both the final path component and directories are checked.
cp "$p/entry.ax" "$dir/outside-entry.ax"
cp "$p/secret.ax" "$dir/outside.ax"
ln -s ../outside-entry.ax "$p/entry-link.ax"
ln -s ../outside.ax "$p/leaf.ax"
ln -s .. "$p/up"
for entry in ../outside-entry.ax ./lib/../../outside-entry.ax "$dir/outside-entry.ax" '..\outside-entry.ax'; do
    reject_project "bad-entry-$checks" "$p" "$entry" 'relative Axiom entry' 2
done
for entry in entry-link.ax up/outside-entry.ax; do
    reject_project "link-entry-$checks" "$p" "$entry" 'cannot read project source'
done
# A cancelled path still traverses its directories. A regular file
# or a symbolic link cannot be cancelled to reach a valid input.
for cancelled in absent-folder up secret.ax; do
    reject_project "cancel-entry-$checks" "$p" "$cancelled/../secret.ax" 'Cannot traverse' 2
    printf 'import { secret } from "./%s/../secret.ax"\n' "$cancelled" > "$p/cancel.ax"
    reject_project "cancel-import-$checks" "$p" cancel.ax 'Cannot traverse' 2
done
for path in ../outside.ax ./lib/../../outside.ax; do
    bad_import "bad-path-$checks" "import { secret } from \"$path\"" 'outside-root'
done
for path in "$dir/outside.ax" '..\outside.ax'; do
    bad_import "bad-path-$checks" "import { secret } from \"$path\"" 'open-import'
done
for path in ./leaf.ax ./up/outside.ax; do
    bad_import "link-path-$checks" "import { secret } from \"$path\"" 'cannot read project source'
done
bad_import prefix-escape 'from "./lib/" import { "base.ax": { offset }, "../../outside.ax": { secret } }'
bad_import postfix-escape 'import { offset from "base.ax"; secret from "../../outside.ax" } from "./lib/"'
bad_import unrooted 'import { secret } from "secret.ax"'
bad_import custom-protocol 'import { valid } from "file:entry.ax"'
bad_import malformed-builtin 'import { secret } from "axiom:../outside"'

# Imports and their top-level functions together exceed the fixed
# structural table. Every function still needs a checked signature
# and body, even if the entry only calls three.
p="$dir/functions"
mkdir "$p"
awk 'BEGIN {
    for (i=0; i<3500; i++) print "item" i ": Integer -> Integer ! {} = { x => x + " i " }"
}' > "$p/shelf.ax"
awk 'BEGIN {
    printf "import { "
    for (i=0; i<3500; i++) printf "%sitem%d", i ? ", " : "", i
    print " } from \"./shelf.ax\""
    print "main: Integer -> Integer ! {} = { n => item0(7) + item3499(2) - item3466(n) }"
}' > "$p/app.ax"
run_project functions "$p" app.ax 42 ''
"$compiler" signatures --project "$p" app.ax > "$dir/functions.sig"
[[ $(wc -l < "$dir/functions.sig") -eq 3502 ]]
cp "$p/shelf.ax" "$dir/valid-shelf"
echo 'unused: Integer -> Integer ! {} = { n => missingName }' >> "$p/shelf.ax"
reject_project unused-body "$p" app.ax 'Name is missing, out of scope or not callable here'
cp "$dir/valid-shelf" "$p/shelf.ax"
echo 'item3466: Integer -> Integer ! {} = { n => n }' >> "$p/shelf.ax"
reject_project repeated-function "$p" app.ax 'Duplicate or reserved project name'

# The snapshot includes the three bytes separating each pair of units.
# The last constant and an import alias must still work at exact capacity.
p="$dir/limit"
mkdir "$p"
printf '%s\n' 'import { tailValue as last } from "./tail.ax"' \
    'main: Integer -> Integer ! {} = { n => last }' > "$p/main.ax"
tail='tailValue: Integer = 43'
padding=$((1939996 - 3 - $(wc -c < "$p/main.ax") - ${#tail}))
printf '%*s%s' "$padding" '' "$tail" > "$p/tail.ax"
run_project capacity "$p" main.ax 43 ''
printf ' ' >> "$p/tail.ax"
reject_project too-large "$p" main.ax 'tail.ax  workspace limit exceeded, check incomplete'

# Apply ROOT settings to entry and dependency before scanning imports.
# Valid English notation and indentation are enough to exercise both
# conversions. An invalid input in either stage must stop compilation.
p="$dir/spelling"
mkdir "$p"
cat > "$p/axiom.axiom" <<'AX'
Axiom {
    stored = indent
    notation = en
}
AX
cat > "$p/main.ax" <<'AX'
import { inc } from "./inc.ax"
main: Integer to Integer does {} =
    n gives:
        return inc(n) plus 1
AX
cat > "$p/inc.ax" <<'AX'
inc: Integer to Integer does {} =
    n gives:
        return n plus 20
AX
run_project english "$p" main.ax 21 ''

# Each private settings read fits on its own. Its declarations are
# retired before loading another file. Its notation still applies.
large="$dir/large-settings"
mkdir "$large"
cp "$p/main.ax" "$p/inc.ax" "$large/"
awk 'BEGIN { for (i=0;i<6056;++i) print "Extra" i }' > "$large/axiom.axiom"
cat "$large/axiom.axiom" "$p/axiom.axiom" > "$large/axiom.ax"
run_project retired "$large" main.ax 21 ''
printf 'More\nAgain\n' >> "$large/axiom.ax"
reject_project oversized-settings "$large" main.ax 'axiom.ax  values: declaration index full'

# The implicit settings snapshot occupies the prefix. Normalize both
# later units, then retain the high-offset import and decimal spellings.
{ printf '%*s' 810000 ''; cat "$p/axiom.axiom"; } > "$dir/padded"
cp "$dir/padded" "$p/axiom.axiom"
cat > "$p/inc.ax" <<'AX'
rate: Number = -0.625
inc: Integer to Integer does {} =
    n gives:
        return n plus 20
AX
cat > "$p/late.ax" <<'AX'
import { inc, rate as adjustment } from "./inc.ax"
main: Integer to Integer does {Terminal} =
    n gives:
        decimal(adjustment)
        return inc(n) plus 1
AX
run_project late "$p" late.ax 21 '-0.625'
printf 'plus: Integer = 14\ninc: Integer to Integer does {} = { n gives n }\n' > "$p/inc.ax"
run_project notation "$p" main.ax 1 ''
printf 'inc: Integer to Integer does {} =\n    n gives:\n        return n\n  extra\n' > "$p/inc.ax"
reject_project indentation "$p" main.ax 'inc.ax'
printf 'inc: Integer to Integer does {} = { n gives unbound }\n' > "$p/inc.ax"
reject_project after-conversion "$p" main.ax 'inc.ax axiomc'
reject_command extra-entry 2 '--project' check --project "$p" main.ax inc.ax
reject_command missing-entry 2 '--project' compile --project "$p"
checks=$((checks + 2))
# The same spelling is a member, a statement or an import separator
# according to its position. Name lookup remains local to each file.
p="$dir/choices"
mkdir "$p"
cat > "$p/model.ax" <<'AX'
Decision = {pass, wait}
Route { from: Decision = pass }
rank: Decision -> Integer ! {} = { pass => 7 wait => 1 }
AX
cat > "$p/entry.ax" <<'AX'
import { pass, Route, rank } from "./model.ax"
import * as D from "./model.ax"
main: Integer -> Integer ! {} = {
    n => {
        pass
        var route = Route()
        let old = route
        route = Route(from: D.wait)
        return rank(route.from) + D.rank(old.from) + rank(pass) + rank(D.pass)
    }
}
AX
run_project contextual "$p" entry.ax 22 ''
cat > "$p/invalid.ax" <<'AX'
import { Route } from "./model.ax"
Decision = {pass, wait}
main: Integer -> Integer ! {} = {
    n => {
        var route = Route(from: pass)
        return 0
    }
}
AX
reject_project otherDomain "$p" invalid.ax 'Incompatible'
echo "$checks executable project checks passed for target $target"
