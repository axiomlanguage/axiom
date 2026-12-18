#!/usr/bin/env bash
# Compare generated source as data. The tests never overwrite editor files.
set -euo pipefail
compiler=$1
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-typescript.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
checks=0
generate() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" gen "$1" --to typescript
}
stamp() {
    local expected
    if command -v sha256sum >/dev/null; then
        expected=$(sha256sum < "$1" | awk '{print $1}')
    else
        expected=$(shasum -a 256 < "$1" | awk '{print $1}')
    fi
    head -1 "$dir/result" | grep -Fq "(sha256:$expected)"
    checks=$((checks + 1))
}
reject_file() {
    local code=0
    generate "$1" > "$dir/log" || code=$?
    if [[ $code != 1 || $(wc -l < "$dir/log") -ne 1 ]] ||
       ! grep -Eq '^axiomc [0-9]+:[0-9]+  .+$' "$dir/log"; then
        echo "Expected a single diagnostic and no generated source" >&2
        head -c 200 "$dir/log" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
reject() {
    printf '%s\n' "$1" > "$dir/bad.ax"
    reject_file "$dir/bad.ax"
}

for base in tree panels tabset flow-layout flow-view simulation; do
    generate "$root/web/src/$base.axiom" > "$dir/result"
    cmp "$root/web/src/$base.ts" "$dir/result"
    stamp "$root/web/src/$base.axiom"
done

for policy in editor-policy implementation-policy notation-map; do
    generate "$root/src/$policy.axiom" > "$dir/result"
    cmp "$root/src/$policy.ts" "$dir/result"
    stamp "$root/src/$policy.axiom"
done

cat > "$dir/visits.ax" <<'AX'
prior: Integer -> Integer ! {} = { x => x + 1 }
visit: Integer -> Integer ! {} = {
    x in Integer => {
        prior(x)
        return x
    }
}
AX
generate "$dir/visits.ax" > "$dir/result"
stamp "$dir/visits.ax"
[[ $(grep -Fxc '  prior(x);' "$dir/result") -eq 1 ]]
grep -Fxq '  return x;' "$dir/result"
sed '/return x/d' "$dir/visits.ax" > "$dir/bad.ax"
reject_file "$dir/bad.ax"

# The shared import policy ends in direct cases, without a match binder.
generate "$root/compiler/import-policy.ax" > "$dir/result"
stamp "$root/compiler/import-policy.ax"
grep -Fq 'export function importCode(input: ImportIssue): string {' "$dir/result"
grep -Fq 'return "missing-import-name";' "$dir/result"

# Reorder complete arms by the declared set, preserving block scope,
# operation spellings used as labels, and a singleton function's case.
cat > "$dir/direct.ax" <<'AX'
Signal = {stop, ready}
Only = {single}
check: Signal -> Integer ! {} = {
    ready => return 3
    stop => { let value = 4; return value }
}
title: Only -> Text ! {} = { single => "yes" }
AX
generate "$dir/direct.ax" > "$dir/result"
stamp "$dir/direct.ax"
sed -n '/^export function check(/,/^}/p' "$dir/result" > "$dir/body"
cat <<'TS' | cmp - "$dir/body"
export function check(input: Signal): number {
  switch (input) {
    case "stop": {
      const value: number = 4;
      return value;
    }
    case "ready": {
      return 3;
    }
    default:
      return unreachable(input);
  }
}
TS
grep -Fq 'case "single": {' "$dir/result"
[[ $(grep -c '^function unreachable(' "$dir/result") == 1 ]]

# The raw global spelling matches the generated member list, but the
# exported global itself is escaped. The member strings stay unchanged.
cat > "$dir/unicode.ax" <<'AX'
Π = {κάτω, πάνω}
axu0cea0Members: Integer = 17
main: Integer -> Integer ! {} = { n => axu0cea0Members }
AX
generate "$dir/unicode.ax" > "$dir/result"
stamp "$dir/unicode.ax"
grep -Fq 'export const axu0cea0Members: readonly axu0cea0[] = ["κάτω", "πάνω"];' "$dir/result"
grep -Fq 'return axu061787530636561304d656d62657273;' "$dir/result"

# Keep the global value visible. Refuse a second collision before output.
cat > "$dir/name.ax" <<'AX'
Flag = {on, off}
input: Integer = 7
pick: Flag -> Integer ! {} = {
    on => input
    off => 0
}
AX
generate "$dir/name.ax" > "$dir/result"
stamp "$dir/name.ax"
grep -Fq 'export function pick(input_: Flag): number {' "$dir/result"
grep -Fq 'switch (input_)' "$dir/result"
grep -Fq 'return input;' "$dir/result"
grep -Fq 'return unreachable(input_);' "$dir/result"
echo 'input_: Integer = 8' >> "$dir/name.ax"
reject_file "$dir/name.ax"
reject 'Flag = {on, off}
pick: Flag -> Integer ! {} = { on => 1 }'
reject 'Flag = {on, off}
pick: Flag -> Integer ! {} = { on => 1; on => 2; off => 3 }'
reject 'Flag = {on, off}
pick: Flag -> Integer ! {} = { on => { let class = 1; return class }; off => 0 }'

# The original source includes comments and whitespace in its hash.
# Exercise the SHA padding boundary and a second complete block.
for n in 55 56 57 63 64 65 119 120 127 128 129; do
    text='Flag = {ready, waiting}'
    printf '%s\n//%*s\n' "$text" "$((n - ${#text} - 4))" '' > "$dir/flag.axiom"
    [[ $(wc -c < "$dir/flag.axiom") -eq $n ]]
    generate "$dir/flag.axiom" > "$dir/result"
    stamp "$dir/flag.axiom"
done
printf '\357\273\277// é 🐝\r\nValue { x: Integer }\r\n' > "$dir/bom.ax"
generate "$dir/bom.ax" > "$dir/result"
stamp "$dir/bom.ax"

sed 's/sidebar/sidePanel/g; s/640/732/g' "$root/web/src/panels.axiom" > "$dir/new.ax"
generate "$dir/new.ax" > "$dir/result"
stamp "$dir/new.ax"
grep -Fq 'case "sidePanel": {' "$dir/result"
grep -Fq 'most: 732' "$dir/result"
if grep -Fq 'sidebar' "$dir/result"; then exit 1; fi

cat > "$dir/typed.ax" <<'AX'
Tone = {plain, loud}
sample: Tone = loud
title: Text = "A \"quote\" and \\"
ratio: Number = -4.125
Card {
    title: Text
    tone: Tone = plain
    chosen: Bool = true
    weight: Number = -0.0
}
make: Text -> Card ! {} = {
    text in Text => {
        return Card(chosen: false, title: text)
    }
}
choose: Tone -> Number ! {} = {
    value in Tone => match value: Tone {
        loud => return 2.0
        plain => return 1.0
    }
}
AX
generate "$dir/typed.ax" > "$dir/result"
stamp "$dir/typed.ax"
grep -Fq 'export const sample: Tone = "loud";' "$dir/result"
grep -Fq 'export const title: string = "A \"quote\" and \\";' "$dir/result"
grep -Fq 'export const ratio: number = -4.125;' "$dir/result"
grep -Fq 'return { title: text, tone: "plain", chosen: false, weight: 0 };' "$dir/result"
grep -F 'case "' "$dir/result" | cmp - <(printf '    case "plain": {\n    case "loud": {\n')

for magnitude in 9007199254740991 -9007199254740991; do
    printf 'size: Integer = %s\n' "$magnitude" > "$dir/int.ax"
    generate "$dir/int.ax" > "$dir/result"
    grep -Fq "size: number = $magnitude;" "$dir/result"
    checks=$((checks + 1))
done
for bad in 9007199254740992 -9007199254740992 -9223372036854775808 9.007199254740992e15; do
    reject "scale: Integer -> Number ! {} = { n => $bad }"
done
reject 'Item { weight: Number = -9007199254740992 }'
reject 'f: Integer -> Integer ! {}'
reject 'f: Integer -> Integer ! {} = { n => absent(n) }'
reject 'main: Integer -> Integer ! {Terminal} = { n => line("not run") }'
reject 'class: Integer -> Integer ! {} = { n => n }'
reject 'f: Integer -> Integer ! {} = { Math => Math }'
reject 'Data { __proto__: Integer }'
reject 'Data { "not-a-word": Text }'
reject 'namespace Places { Place }'
reject 'ListOfNames = List(Text)'
reject 'f: Integer -> Number ! {} = { n => "bad" }'
reject 'a: Text = "bad\q"'
reject 'f: Bool -> Integer ! {} = { x => count(x) }'
reject 'f: Text -> Integer ! {} = { x => byteAt(x, 0.5) }'
reject 'f: Text -> Integer ! {} = { TextEncoder => count(TextEncoder) }'
echo 'f: Text -> Integer ! {} = { x => count(x) + byteAt(x, 0) }' > "$dir/bytes.ax"
generate "$dir/bytes.ax" > "$dir/result"
stamp "$dir/bytes.ax"
grep -Fq 'new TextEncoder().encode(x).length + $listAt(new TextEncoder().encode(x), 0)' "$dir/result"
reject 'f: List(Integer) -> Integer ! {} = { xs => xs() }'
reject 'f: List(Integer) -> Integer ! {} = { xs => xs(1.5) }'
reject 'f: List(Integer) -> Integer ! {} = { xs => xs(0, 1) }'
generate "$root/compiler/list-reads.ax" > "$dir/result"
[[ $(grep -c '^function [$]listAt<T>' "$dir/result") == 1 ]]
grep -Fq 'return $listAt($listAt(rows, row), column);' "$dir/result"
grep -Fq 'return $listAt(count, i);' "$dir/result"
stamp "$root/compiler/list-reads.ax"
cat > "$dir/aliases.ax" <<'AX'
main: Integer -> Integer ! {} = {
    n in Integer => {
        var original = grid(2, 2, 3)
        let cells: List(Grid(Integer)) = [original]
        original[0, 0] = 7
        var copy = cells(0)
        copy[0, 0] = 9
        return cells(0)[0, 0]
    }
}
AX
generate "$dir/aliases.ax" > "$dir/result"
stamp "$dir/aliases.ax"
grep -Fq '[gridCopy(original)]' "$dir/result"
grep -Fq 'gridCopy($listAt(cells, 0))' "$dir/result"
grep -Fq 'return $read($listAt(cells, 0), 0, 0);' "$dir/result"

cat > "$dir/builtins.ax" <<'AX'
whole: (Integer, Integer) -> Integer ! {} = {
    (a, b) in (Integer, Integer) => min(abs(a), max(quotient(a, b), b))
}

real: (Number, Number) -> Number ! {} = {
    (x, y) in (Number, Number) => round(floor(x) + ceil(y) + abs(min(x, y)) + max(0.25, sqrt(y)))
}

extent: Grid(Integer) -> Integer ! {} = {
    cells in Grid(Integer) => width(cells) + height(cells)
}
AX
generate "$dir/builtins.ax" > "$dir/result"
stamp "$dir/builtins.ax"
grep -Fq 'Math.min(Math.abs(a), Math.max(' "$dir/result"
grep -Fq 'Math.trunc(a / b)' "$dir/result"
grep -Fq 'Math.round(Math.floor(x) + Math.ceil(y) + Math.abs(Math.min(x, y)) + Math.max(0.25, Math.sqrt(y)))' "$dir/result"
grep -Fq 'return (cells).width + (cells).height;' "$dir/result"

reject 'Flag = {on, off}
flagMembers: Integer = 1'
reject 'Flag = {on, off}
f: Flag -> Integer ! {} = { x in Flag => match x: Flag { on => return 1 } }'
reject 'f: Integer -> Integer ! {} = { n => n }
g: Integer -> Integer ! {Storage} = { n => load(n) }'
reject 'Weight = 1..9 by 2
isWeight: Integer = 1'
reject 'Huge = 0..1 by 0.0000000000001'
reject 'Mismatch = 0..1 by 9223372036854775807 & 0..1 by 9223372036854775806'

cat > "$dir/steps.ax" <<'AX'
Cadence = 1..100 by 4 & 3..100 by 6
Fine = 0..1 by 0.0000012 & 0..1 by 0.0000018
AX
generate "$dir/steps.ax" > "$dir/result"
stamp "$dir/steps.ax"
grep -Fq '((n % 12) + 12) % 12 === 9' "$dir/result"
grep -Fq '((k % 36) + 36) % 36 === 0' "$dir/result"

bad_name="$dir/"$'new\nline.ax'
printf 'a: Integer = 1\n' > "$bad_name"
reject_file "$bad_name"
printf 'f: Text -> Text ! {} = { x => "%*s" }\n' 540000 '' > "$dir/full.ax"
reject_file "$dir/full.ax"
grep -Fq 'output limit' "$dir/log"
echo "$checks TypeScript generation checks passed"
