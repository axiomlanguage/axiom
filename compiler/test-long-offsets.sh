#!/usr/bin/env bash
# Exercise position pairs and triples across the old decimal radix.
# CC and AXIOM_RUNNER target the same platform as the compiler itself.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-long-offsets.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
echo "Long source offsets in $dir"
limit=1939996
checks=0

invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}

# The padding is one comment between declarations. Neither file names
# nor literal spellings change, so the full listings must be identical.
padding() {
    [[ $1 -ge 5 ]]
    printf '/*%*s*/\n' "$(($1 - 5))" ''
}

compile_pair() {
    local name=$1
    shift
    local version source
    for version in low high; do
        source="$dir/$version.ax"
        if [[ $name == project ]]; then source="$version.ax"; fi
        if [[ $name == single ]]; then source="$dir/$version.single.ax"; fi
        invoke compile "$@" "$source" > "$dir/$name.$version.s" || {
            head -3 "$dir/$name.$version.s" >&2
            exit 1
        }
    done
    cmp "$dir/$name.low.s" "$dir/$name.high.s"
    "${CC:-cc}" "$dir/$name.high.s" -o "$dir/$name.bin"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" </dev/null > "$dir/out"
    cmp "$dir/expected" "$dir/out"
    checks=$((checks + 1))
}

cat > "$dir/dep.ax" <<'AX'
bump: Integer -> Integer ! {}
bump(x) = x + 1
AX
cat > "$dir/lead" <<'AX'
expected: Integer = 42
AX
cat > "$dir/imports" <<'AX'
import { bump } from "./dep.ax"
AX
cat > "$dir/middle" <<'AX'
Step = 0..1 by 0.125
rate: Step = 0.875
delta: Number = -1.25e1
Code = regex"é[0-9]{2}"
known: Code = "é42"
whole: {true} = matches("é42", regex"é..")
score: (Code, Number) -> Number ! {}
score(label, amount) = {
    if not find(label, regex"42$") { return 0.0 }
    return delta + amount
}
AX
cat > "$dir/tail" <<'AX'
Destination
Page
Chip { label: Text }
Destination Preview {
    Page = """
        $name {
          $children
        }
        """
    Chip = """$name [$fields]"""
    Field = "$name=$value"
}
Page report {
    Chip sample { label = "é42" }
    Chip other { label = "🦀" }
}
offset: Number = -> rate
main: Integer -> Integer ! {Terminal}
main(n) = {
    let candidate: Code = join("é", "42")
    if not whole or candidate != known or bump(41) != expected { return 1 }
    if offset != 0.875 or score(candidate, offset) != -11.625 { return 2 }
    decimal(score(candidate, offset))
    put(32)
    return line(candidate)
}
AX
cat > "$dir/struct-head" <<'AX'
Plan
now Plan { name = "é", rate = 0.50, escaped = "\u000a\u000d\u0009\u0008\u000c" }
AX
cat > "$dir/struct-tail" <<'AX'
target Plan Ready {
    name = "\u00e9"
    rate = 0.75
    escaped = "\n\r\t\b\f"
    note = "🦀"
    Plan First { rate = 0.75 }
    Plan Next {
        uses First
        note = "🦀"
    }
}
AX

# --project reads the entry first and its dependency last. --units
# reads the same two files in the opposite order. The import, decimal
# constants, regular set and first body sit just above byte 1,000,000.
# The template and the separate main body sit at the far end.
printf '%s\n' '-11.625 é42' > "$dir/expected"
cat > "$dir/drawing" <<'OUT'
report {
  sample [label=é42]
  other [label=🦀]
}
OUT
(
    cd "$dir"
    cat lead imports middle tail > low.ax
    middle_at=1000003
    tail_at=$((limit - 3 - $(wc -c < dep.ax) - $(wc -c < tail)))
    {
        cat lead
        padding "$((middle_at - $(wc -c < lead)))"
        cat imports middle
        padding "$((tail_at - middle_at - $(wc -c < imports) - $(wc -c < middle)))"
        cat tail
    } > high.ax
    [[ $(($(wc -c < high.ax) + 3 + $(wc -c < dep.ax))) == "$limit" ]]
)
compile_pair units --units "$dir/dep.ax"
compile_pair project --project "$dir"

for version in low high; do
    invoke render --project "$dir" "$version.ax" > "$dir/$version.draw"
    cmp "$dir/drawing" "$dir/$version.draw"
done
checks=$((checks + 1))

# Replace the import with exactly as many bytes of whitespace. The
# dependency moves into the same input and the closing brace stays put.
for version in low high; do
    {
        cat "$dir/dep.ax"
        printf '\n\n\n'
        sed '/^import /s/./ /g' "$dir/$version.ax"
    } > "$dir/$version.single.ax"
done
[[ $(wc -c < "$dir/high.single.ax") -eq $limit ]]
compile_pair single

# Move only the target. All reported UTF-16 locations must shift by
# the ASCII comment length, while the earlier state, normalized Unicode
# comparison and nested dependency remain unchanged.
cat "$dir/struct-head" "$dir/struct-tail" > "$dir/short.ax"
shift_by=$((limit - $(wc -c < "$dir/short.ax")))
{ cat "$dir/struct-head"; padding "$shift_by"; cat "$dir/struct-tail"; } > "$dir/long.ax"
invoke deltas "$dir/short.ax" --json > "$dir/short.json"
invoke deltas "$dir/long.ax" --json > "$dir/long.json"
grep -Fq '"path":"Ready.Next"' "$dir/short.json"
grep -Fq '"after":["First"]' "$dir/short.json"
grep -Fq '"reached":true' "$dir/short.json"
grep -Eq '"field":"escaped"[^}]*"reached":true' "$dir/short.json"
awk -v delta="$shift_by" '{
    while (match($0, /"(start|end)":[0-9]+/)) {
        item = substr($0, RSTART, RLENGTH)
        key = index(item, ":")
        printf "%s%d", substr($0, 1, RSTART + key - 1), delta + substr(item, key + 1)
        $0 = substr($0, RSTART + RLENGTH)
    }
    print
}' "$dir/short.json" > "$dir/shifted.json"
cmp "$dir/shifted.json" "$dir/long.json"
checks=$((checks + 1))
echo "$checks long-offset checks passed"
