#!/usr/bin/env bash
# Check the outline reader against exact byte offsets, malformed source and
# the tracked corpus. Source archives can supply a NUL-delimited manifest
# of repository-relative paths from git ls-files -z as the third argument.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory [manifest]" >&2
    exit 2
fi
compiler=$1
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-outline.XXXXXXXX")
export TMPDIR="$dir"
echo "Outline test files in $dir"

cat > "$dir/example" <<'AX'
5import { Note } from "./note.ax"
project "Á" {
    doc """ }[( /*
    text " still opaque """
    module Rules {
        choice = {valid, invalid}
        limit: Integer = 8, label: Text = "a \" )"
        test: Integer -> Bool ! {} = { n => { return n < 2 } }
        old(x) = todo "what is next"
        /* } { */
        Rule check {
            message = regex"[()]"
        }
    }
}
@approved
AX
cat > "$dir/expected" <<'OUT'
structure only (byte depth kind name), no type, import or body checks
0 0 import "./note.ax"
33 0 project "Á"
99 1 module Rules
122 2 binding choice
156 2 typed limit
176 2 typed label
207 2 function test
270 2 body old
325 2 instance check
350 3 binding message
390 0 annotation approved
OUT
"$compiler" < "$dir/example" > "$dir/actual"
diff -u "$dir/expected" "$dir/actual"
printf '%b' '5\0357\0273\0277@draft \t\n] "unclosed' | "$compiler" > "$dir/draft"
printf '%s\n' 'draft (opaque, not checked)' | cmp - "$dir/draft"

# There must be no outline records before a diagnostic.
bad_outline() {
    local sample=$1 expected=$2 code=0
    printf '5%b' "$sample" > "$dir/bad"
    "$compiler" < "$dir/bad" > "$dir/error" || code=$?
    [[ $code == 1 ]] || { echo "Expected a diagnostic, received $code" >&2; exit 1; }
    printf 'outline at byte %s\n' "$expected" | cmp - "$dir/error"
}
bad_outline 'A\nB { (] }' '7: unexpected closing bracket'
bad_outline 'A {\n f: Text' '2: unclosed bracket'
bad_outline 'x = "bad\n"' '4: unclosed string'
bad_outline 'doc """bad' '4: unclosed string'
bad_outline 'a /*' '2: unclosed block comment'
bad_outline 'A\000' '1: unexpected NUL'
bad_outline '\0300\0200' '0: invalid UTF-8'
bad_outline '\0355\0240\0200' '0: invalid UTF-8'
bad_outline '\0364\0220\0200\0200' '0: invalid UTF-8'
bad_outline '\0342\0200' '2: invalid UTF-8'

cat > "$dir/values-good" <<'AX'
Color = {green, orange, red}
Severity = Color \ {orange}
Count = -5..8 by 2
Switch = {true, false}
Flag = Switch
profile {
    first: Color = "red"
    second: Severity = green
    choice: Count = -3
    ratio: Number = -0.25
    upper: ..42 = 41
    lower: 8.. = 8
    middle: Integer & 1..3 = 2
    union: Color | {grey} = "grey"
    test: Flag = true
}
third: Color = -> profile.first
nested {
    Color = {white}
    only: Color = "white"
}
Page { limit: Natural, title: Text }
Page start { limit = 9, title = "Hello" }
forward: Future = 2
Future = {1, 2}
missing: Color = unresolved
unbound: Imported = 7
cycle: Recursive = true
Recursive = Recursive
body: Integer -> Integer ! {} = { n => n + 1 }
call: Natural = body(1)
AX
cat > "$dir/values-bad" <<'AX'
Mode = {idle, running}
Status = Mode
now: Status = "broken"
level: 1..9 by 2 = 4
quote: {"true"} = true
large: Natural = -1
fraction: Integer = 1.25
flag: Bool = "true"
wrong: {1, 2} = "2"
Page { limit: Natural }
Page p { limit = -2 }
AX
"$compiler" values < "$dir/values-good" > "$dir/summary"
printf '%s\n' 'scalar assignments only: checked 14, open 4, invalid 0' | cmp - "$dir/summary"
code=0
"$compiler" values < "$dir/values-bad" > "$dir/errors" || code=$?
[[ $code == 1 ]] || exit 1
cat > "$dir/expected-errors" <<'OUT'
invalid-value at byte 51 for now
invalid-value at byte 79 for level
invalid-value at byte 99 for quote
invalid-value at byte 121 for large
invalid-value at byte 144 for fraction
invalid-value at byte 162 for flag
invalid-value at byte 185 for wrong
invalid-value at byte 230 for limit
scalar assignments only: checked 0, open 0, invalid 8
OUT
diff -u "$dir/expected-errors" "$dir/errors"

"$compiler" values "$root/examples/numbers.axiom" > "$dir/numbers"
grep -Fxq 'scalar assignments only: checked 8, open 0, invalid 0' "$dir/numbers"
code=0
"$compiler" values > "$dir/scaled" <<'AX' || code=$?
v: -1.25..1.50 by 0.25 = -0.75
x: -1.25..1.50 by 0.25 = -0.74
ok: Natural by 2 = 4
bad: Natural by 2 = -4
x3: -0.1..0.5 by 0.1 = 0.300000000000000001
x4: -0.1..0.5 by 0.1 = 0.300000000000000000
x5: -0.1..0.5 by 0.1 = 0.3000000000000000001
early: ..2.5 = -12.333
big: -9223372036854775807..9223372036854775807 by 0.5 = 14
AX
[[ $code == 1 ]]
diff -u - "$dir/scaled" <<'OUT'
invalid-value at byte 56 for x
invalid-value at byte 103 for bad
invalid-value at byte 129 for x3
scalar assignments only: checked 4, open 2, invalid 3
OUT

# Do not round to machine floats or lose the sign of a fraction near zero.
code=0
"$compiler" values > "$dir/fractions" <<'AX' || code=$?
same: {-0.500} = -0.50
different: {-0.5} = 0.5
precise: {0.1000000000000000000001} = 0.1
inside: -1..1 = -0.5
low: 0..1 = -0.5
high: -1..0 = 0.5
step: -3..3 by 2 = 1.1
whole: Integer = -4.000
AX
[[ $code == 1 ]] || exit 1
diff -u - "$dir/fractions" <<'OUT'
invalid-value at byte 43 for different
invalid-value at byte 85 for precise
invalid-value at byte 122 for low
invalid-value at byte 141 for high
invalid-value at byte 164 for step
scalar assignments only: checked 3, open 0, invalid 5
OUT

if [[ $# == 3 ]]; then
    cp "$3" "$dir/sources"
elif [[ -f "$root/compiler/test-sources.nul" ]]; then
    cp "$root/compiler/test-sources.nul" "$dir/sources"
else
    git -C "$root" ls-files -z -- '*.ax' '*.axiom' '*.nao' '*.pseudo' > "$dir/sources"
fi
files=0
: > "$dir/corpus"
: > "$dir/assignments"
while IFS= read -r -d '' file; do
    case "/$file/" in
        *'/../'*|*'//'*) echo "Invalid source path" >&2; exit 1 ;;
    esac
    [[ -f "$root/$file" && ! -L "$root/$file" ]] || exit 1
    { printf '5'; cat "$root/$file"; } > "$dir/input"
    if ! "$compiler" < "$dir/input" >> "$dir/corpus"; then
        echo "Outline failed for $file" >&2
        tail -n 1 "$dir/corpus" >&2
        exit 1
    fi
    if ! { printf '7'; cat "$root/$file"; } | "$compiler" >> "$dir/assignments"; then
        echo "Scalar check failed for $file" >&2
        tail -n 3 "$dir/assignments" >&2
        exit 1
    fi
    files=$((files + 1))
done < "$dir/sources"

# Counts change as the corpus grows. Every file needs a banner and every
# record has a byte offset, nonnegative depth and explicit classification.
awk -v files="$files" '
    $0 == "draft (opaque, not checked)" { drafts++; next }
    $0 == "structure only (byte depth kind name), no type, import or body checks" { sources++; next }
    /^[0-9]+ [0-9]+ [a-z]+( |$)/ { records++; kinds[$3]++; next }
    { invalid++ }
    END {
        if (invalid || sources + drafts != files || !sources || !records) exit 1
        printf "%d sources, %d opaque drafts, %d records including %d functions and %d imports\n",
            sources, drafts, records, kinds["function"], kinds["import"]
    }
' "$dir/corpus"
awk -v files="$files" '
    $0 == "draft (opaque, not checked)" { next }
    /^scalar assignments only: checked [0-9]+, open [0-9]+, invalid 0$/ {
        checked += $5
        unknown += $7
        next
    }
    { invalid++ }
    END {
        if (invalid || NR != files) exit 1
        printf "%d checked assignments, %d open, 0 invalid\n", checked, unknown
    }
' "$dir/assignments"
