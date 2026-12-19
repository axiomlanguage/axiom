#!/usr/bin/env bash
# Test the compiler itself on each target. Pass its executable and a
# disk-backed scratch directory. Only the caller supplies the root.
set -euo pipefail
a=$1
d=$(mktemp -d "$2/axiom-workspace.XXXXXXXX")
root=$(cd "$(dirname "$0")/.." && pwd)
export TMPDIR="$d"
n=0
run() {
    local status=0 wanted=$1
    shift
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$a" workspace "$@" > "$d/output" || status=$?
    if [[ $wanted != "$status" ]]; then
        head -5 "$d/output" >&2
        echo "Expected $wanted, got $status in $*" >&2
        exit 1
    fi
    n=$((n + 1))
}
assert_line() {
    grep -Fqx "$1" "$d/output" || { echo "Missing $1" >&2; head -5 "$d/output" >&2; exit 1; }
}
summary() {
    assert_line "workspace: indexed $1, opaque $2, missing $3, bindings $4"
    assert_line "scalar values checked $5, open findings $6, invalid values $7"
}

units=()
while IFS= read -r unit; do units+=("compiler/$unit"); done < "$root/compiler/units.txt"
run 0 "$root" "${units[@]}"
imports=$(cd "$root" && awk -F '[{}]' '/^import [{]/ {n += split($2, a, ",")} END {print n}' "${units[@]}")
assert_line "workspace: indexed $((${#units[@]} + 1)), opaque 0, missing 0, bindings $imports"
assert_line 'scalar values checked 0, open findings 0, invalid values 0'
run 0 "$root" examples/multi-file/web.plan.axiom
summary 2 0 0 1 0 1 0
assert_line 'examples/multi-file/api.axiom:141  open-description Function body is still open.'
run 0 "$root" examples/projects/application.axiom
summary 2 0 0 1 4 0 0
run 0 "$root" examples/numbers.axiom examples/numerics.axiom
summary 2 0 0 0 12 0 0
run 0 "$root" web/style.axiom
summary 3 0 0 10 2698 131 0
run 0 "$root" examples/render/shown.axiom
summary 1 2 0 2 4 0 0

p=$d/files
mkdir -p "$p/src" "$p/ui/icons/system" "$p/lib"
printf 'Tone = {red, blue}\nEven = 0..12 by 2\n' > "$p/ui/types.ax"
printf 'Nested = 1..9\n' > "$p/ui/icons/system/f.ax"
cat > "$p/ui/card.axiom" <<'AX'
import { Tone } from "./types.ax"
Card { color: Tone }
AX
cat > "$p/src/app.ax" <<'AX'
import {
    Tone, Even as Age from "types.ax"
    { { Nested from "f.ax" } from "system/" } from "icons/"
    Card from "card.axiom"
} from "../ui/"
Card x { color = blue }
number: Nested = 3
tone: Tone = red
age: Age = 10
AX
run 0 "$p" src/app.ax
summary 4 0 0 5 4 0 0
cat > "$p/src/pre.ax" <<'AX'
from "../ui/" import {
    "types.ax": { Tone, Even as Count },
    "card.axiom": * as C,
}
C.Card card { color = red }
count: Count = 8
tone: Tone = blue
AX
run 0 "$p" src/pre.ax
summary 3 0 0 4 3 0 0
cat > "$p/src/first.ax" <<'AX'
from "../ui/types.ax" import Tone, Even as Count
tone: Tone = blue
count: Count = 8
AX
run 0 "$p" src/first.ax
summary 2 0 0 2 2 0 0
run 0 "$p" src/app.ax src/pre.ax src/first.ax ./src/app.ax src//./app.ax
summary 6 0 0 10 9 0 0
cat > "$p/src/odd.ax" <<'AX'
import * as P from "../ui/types.ax"
value: P.Even = 7
AX
run 1 "$p" src/odd.ax
summary 2 0 0 1 0 0 1
assert_line 'src/odd.ax:52  invalid-value value'
printf 'import { value } from "./odd.ax"\n' > "$p/src/indirect.ax"
run 1 "$p" src/indirect.ax
assert_line 'src/odd.ax:52  invalid-value value'

# Neither filesystem aliases nor import cycles cause repeated reads.
printf 'import { B } from "./b.ax"\nA = {a}\nuses B\n' > "$p/a.ax"
printf 'from "./src/../a.ax" import A\nB = {b}\nuses A\n' > "$p/b.ax"
run 0 "$p" a.ax
summary 2 0 0 2 0 0 0
printf 'import { B } from "./a.ax"\n' > "$p/other.ax"
run 0 "$p" other.ax
summary 3 0 0 3 0 1 0
assert_line 'other.ax:9  missing-import-name B from a.ax'
printf 'import { A } from "./a.ax"\nA = {local}\nuses A\n' > "$p/conflict.ax"
run 0 "$p" conflict.ax
assert_line 'conflict.ax:9  ambiguous-import A from a.ax'
printf 'import { A } from "./absent.ax"\nuses A\n' > "$p/missing.ax"
run 0 "$p" missing.ax
summary 1 0 1 1 0 2 0
printf '@draft\n] bad input\n' > "$p/absent.ax"
run 0 "$p" missing.ax
summary 1 1 0 1 0 2 0
assert_line 'missing.ax:19  unvalidated-import A from absent.ax'
assert_line 'missing.ax:37  unvalidated-reference A'

# A path is checked once per clause. Alias collisions are separate.
cat > "$p/clash.ax" <<'AX'
import { Name as A, Unknown as B } from "./absent.ax"
A
value: B = pending
AX
run 0 "$p" clash.ax
summary 1 1 0 2 0 4 0
assert_line 'clash.ax:17  ambiguous-import A from absent.ax'
assert_line 'clash.ax:63  unvalidated-reference B'
assert_line 'clash.ax:67  unvalidated-value pending'
printf 'import {} from "./missing-file.ax"\n' > "$p/side.ax"
run 0 "$p" side.ax
summary 1 0 1 0 0 1 0
assert_line 'side.ax:16  missing-import missing-file.ax'
printf 'import { Local } from "./local.ax"\n' > "$p/src/one.ax"
printf 'Local = {here}\n' > "$p/src/local.ax"
printf ']' > "$p/local.ax"
run 0 "$p" src/one.ax
summary 2 0 0 1 0 0 0

# A namespace is a reference. Repeated leaves are ambiguous while
# repeated parents cannot supply a member.
printf 'Repeated\nRepeated\nproject Root { Leaf; Leaf }\nproject Multi { Item }\nproject Multi {}\n' > "$p/types.ax"
cat > "$p/entry.ax" <<'AX'
import { Repeated as Alias, Root as R, Multi } from "./types.ax"
import * as Mod from "./types.ax"
uses Alias
uses R.Leaf
uses Mod
uses Mod.Repeated
uses Multi.Item
uses Mod.Multi.Item
uses Mod.Root.Leaf
AX
run 0 "$p" entry.ax
summary 2 0 0 4 0 6 0
assert_line 'entry.ax:104  ambiguous-reference Alias'
assert_line 'entry.ax:115  ambiguous-reference R'
assert_line 'entry.ax:136  ambiguous-reference Mod'
assert_line 'entry.ax:154  missing-reference Multi'
assert_line 'entry.ax:170  missing-reference Mod'
assert_line 'entry.ax:190  ambiguous-reference Mod'

# An imported representative must not hide the file's own declaration.
printf 'import { Root } from "./types.ax"\nproject Root { Local }\n' > "$p/mix.ax"
printf 'import * as M from "./mix.ax"\nuses M.Root.Local\nuses M.Root.Leaf\n' > "$p/mixuser.ax"
run 0 "$p" mixuser.ax
summary 3 0 0 2 0 2 0
assert_line 'mixuser.ax:53  missing-reference M'
assert_line 'mix.ax:9  ambiguous-import Root from types.ax'

# Unsupported names participate in collisions but cannot queue a file.
printf 'import { T as Alias } from "package"\nAlias\nuses Alias\n' > "$p/unsupported.ax"
run 0 "$p" unsupported.ax
summary 1 0 0 1 0 3 0
assert_line 'unsupported.ax:28  unsupported-import Alias from "package"'
assert_line 'unsupported.ax:14  ambiguous-import Alias from "package"'
assert_line 'unsupported.ax:48  missing-reference Alias'
printf 'import { Api } from "axiom:Bad"\n' > "$p/key.ax"
run 0 "$p" key.ax
summary 1 0 0 1 0 1 0
assert_line 'key.ax:21  unsupported-import Api from "axiom:Bad"'

# Reject incomplete groups before even the first file is read.
printf 'from "./" import { "bad.txt": { A }, "ok.ax": { B as } }\n' > "$p/bad-group.ax"
run 0 "$p" bad-group.ax
summary 1 0 0 0 0 1 0
assert_line 'bad-group.ax:0  open-import'
printf 'from "./" import { "local.ax": { Local }, "../x.ax": { X } }\n' > "$p/bad-group.ax"
run 0 "$p" bad-group.ax
summary 1 0 0 0 0 1 0
printf 'import { Local from "local.ax"; X from "../x.ax" } from "./"\n' > "$p/bad-group.ax"
run 0 "$p" bad-group.ax
summary 1 0 0 0 0 1 0
printf 'import { Local as } from "./local.ax"\n' > "$p/bad-group.ax"
run 0 "$p" bad-group.ax
summary 1 0 0 0 0 1 0

# Opaque resources, literal paths, built-in library names and denied paths.
printf ']' > "$p/guide.md"
printf 'import Guide from "./guide.md"\nimport { Terminal } from "axiom:effects"\n' > "$p/doc.ax"
printf ']' > "$p/lib/effects.axiom"
run 0 "$p" doc.ax
summary 2 1 0 2 0 0 0
printf 'Shade = {warm}\n' > "$p/ui/100%% # ☀.ax"
printf 'import { Shade } from "./ui/100%%%% # ☀.ax"\nshade: Shade = warm\n' > "$p/spaces.ax"
run 0 "$p" spaces.ax
summary 2 0 0 1 1 0 0
printf ']' > "$d/outside.ax"
ln -s ../outside.ax "$p/link.ax"
ln -s .. "$p/up"
for path in ./link.ax ./up/outside.ax; do
    printf 'import { Secret } from "%s"\n' "$path" > "$p/link-test.ax"
    run 0 "$p" link-test.ax
    summary 1 0 1 1 0 1 0
done
printf 'import { Secret } from "../outside.ax"\n' > "$p/escape.ax"
run 2 "$p" escape.ax
grep -q 'outside-root' "$d/output"
run 2 "$p" ../outside.ax
run 2 "$p" /absolute.ax
run 66 "$p" not-there.ax
run 66 "$p" link.ax
run 1 "$p" local.ax
printf '%*s' 625000 '' > "$p/full.ax"
run 0 "$p" full.ax
summary 1 0 0 0 0 0 0
printf '%*s' 1939996 '' > "$p/full.ax"
run 0 "$p" full.ax
summary 1 0 0 0 0 0 0
printf ' ' >> "$p/full.ax"
run 1 "$p" full.ax
assert_line 'workspace limit exceeded, check incomplete'
printf '%s workspace checks passed in %s\n' "$n" "$d"
