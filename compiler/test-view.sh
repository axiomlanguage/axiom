#!/usr/bin/env bash
# Policy and regression cases for the public conversion and compilation paths.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
d=$(mktemp -d "$2/axiom-view.XXXXXXXX")
export TMPDIR="$d"
checks=0
run() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
same() {
    local expected=$1
    shift
    run "$@" > "$d/output"
    cmp "$d/$expected" "$d/output"
    checks=$((checks+1))
}
status() {
    local want=$1 code=0
    shift
    run "$@" > "$d/output" || code=$?
    if [[ $want != "$code" ]]; then
        head -c 240 "$d/output" >&2
        echo "Expected status $want but got $code" >&2
        exit 1
    fi
    checks=$((checks+1))
}
cat > "$d/signs" <<'AX'
a | b & c \ d -> e ! f => 1..3
x + y - z * w / v % u == t != s < r <= q > p >= o
a = -3..-1 // a -> b
b = "a -> b" /* 1..3 */ over"minus + 2"
by 2026-12-20
f: A->B
AX
cat > "$d/en" <<'AX'
a union b intersect c without d to e does f gives 1 through 3
x plus y minus z times w over v mod u is t isnt s below r upto q above p atleast o
a = -3 through-1 // a -> b
b = "a -> b" /* 1..3 */ over"minus + 2"
by 2026-12-20
f: A->B
AX
same en view "$d/signs" --notation en
printf 'through through\n' > "$d/ranges"
same ranges view - --notation en <<< '....'
printf '....\n' > "$d/dots"
same dots view - --from-notation en --notation signs < "$d/ranges"
same signs view --notation signs - --from-notation en < "$d/en"
cat > "$d/names" <<'AX'
plus: Text = "is"
a.over = "through"
b = regex"union" // minus
c = plus"1..2"
AX
same names view "$d/names" --from-notation en --notation signs
printf 'plus: Integer = 14\nmain: Integer to Integer does {} = { n gives plus plus 1 }\n' > "$d/context"
status 0 check --from-notation en "$d/context"
printf 'a...to B\na. .to B\na..-> B\nr. /* gap */\nplus + 1\n' > "$d/neighbours"
printf 'a...to B\na. .to B\na..to B\nr. /* gap */\nplus plus 1\n' > "$d/words-in-context"
same neighbours view - --from-notation en --notation signs < "$d/words-in-context"
cat > "$d/braces" <<'AX'
project "shop" {
    channel "web" {
        replicas 2
    }
    uses "cart"
}
AX
cat > "$d/lines" <<'AX'
project "shop"

at "shop"
channel "web"
uses "cart"

at "shop"."web"
replicas 2
AX
same lines view "$d/braces" --as lines
same braces view "$d/lines" --from lines
printf 'project "shop"\nat "shop"\nchannel "web"\nat #1.#1\nreplicas 2\nat #1\nuses "cart"\n' > "$d/reopen"
same braces view - --from lines < "$d/reopen"
run view "$d/lines" --from lines --as indent > "$d/indent"
same lines view "$d/indent" --from indent --as lines
cat > "$d/mixed" <<'AX'
at: Node
at Foo
\x
project at {
    at
}
a {
    x
}
a {
    y
}
== {
    z
}
now Editor {
    title = "A"
}
AX
run view "$d/mixed" --as lines > "$d/paths"
for header in '\at: Node' '\at Foo' '\\x' 'at #4' 'at #5' 'at #6' 'at #7' 'at now'; do
    grep -Fxq "$header" "$d/paths"
done
same mixed view "$d/paths" --from lines
for input in 'at missing' 'a\na\nat a' 'a\nat a.' 'a\nat #0' 'a\nat #2' \
             'a // note\nat a' 'a\nat a // no' 'a\nat a b' 'a\nat [a]' \
             'a\nat #999999999999999999999' 'a [\n]\nat a' 'at #1\nx'; do
    printf '%b\n' "$input" > "$d/bad"
    status 1 view - --from lines < "$d/bad"
done
printf '@draft\nnotes\n' > "$d/bad"
status 1 view - --as lines < "$d/bad"
printf 'A\r\n' > "$d/bad"
status 1 view - --as indent < "$d/bad"
printf 'A\0B\n' > "$d/bad"
status 1 view - --notation en < "$d/bad"
printf 'A {\n' > "$d/bad"
status 1 view - --as lines < "$d/bad"
status 2 view - --notation invalid
status 2 view - --as lines --from
status 2 view - -
status 2 view
printf '%*s\n' 320000 '' > "$d/large"
status 0 view "$d/large" --notation en
[[ ! -s "$d/output" ]]
# The former rejection now fits. One conversion needs room for
# input, three sentinels and an equally long copy before formatting.
for n in 470000 969995; do
    printf '%*s\n' "$n" '' > "$d/large"
    status 0 view "$d/large" --notation en
    [[ ! -s "$d/output" ]]
done
printf '%*s\n' 969996 '' > "$d/large"
status 1 view "$d/large" --notation en
grep -q 'source space' "$d/output"

# The same native program must generate identical code for every spelling.
cat > "$d/start" <<'AX'
main: Integer -> Integer ! {Terminal} = {
    n in Integer => {
        return decimal(20 + 22)
    }
}
AX
run compile "$d/start" > "$d/base.s"
for form in braces lines indent compact; do
    run view "$d/start" --as "$form" --notation en > "$d/spelled"
    status 0 check "$d/spelled" --from "$form" --from-notation en
    same base.s compile --from "$form" --from-notation en < "$d/spelled"
done

# A group ends at a different type. A later equal type starts a new one.
cat > "$d/ordinary" <<'AX'
sum: (Integer, Integer) -> Integer ! {} = {
    (x, y) in (Integer, Integer) => {
        return x + y
    }
}
pick: (Integer, Integer, Bool, Integer) -> Integer ! {} = {
    (x, y, add, z) in (Integer, Integer, Bool, Integer) => {
        if add { return sum(x, y) }
        return z
    }
}
AX
cat > "$d/compact" <<'AX'
sum(x, y: Integer) -> Integer ! {} = x + y
pick(x, y: Integer, add: Bool, z: Integer) -> Integer ! {} = {
    if add { return sum(x, y) }
    return z
}
AX
same compact view "$d/ordinary" --as compact
same ordinary view "$d/compact" --from compact
status 0 check "$d/compact" --from compact
for to in swift typescript cpp; do
    run gen "$d/ordinary" --to "$to" | tail -n +2 > "$d/long"
    run gen "$d/compact" --to "$to" --from compact | tail -n +2 > "$d/short"
    cmp "$d/long" "$d/short"
    checks=$((checks+1))
done
cat > "$d/preserve" <<'AX'
// sum(x, y: Integer) -> Integer ! {} = x + y
caption = "sum(x, y: Integer) -> Integer ! {} = x + y"
bad: Integer -> Integer ! {} = {
    x in Bool => {
        return x
    }
}
signed: Integer -> Integer ! {} = {
    0 => 0
    n in Integer => n
}
AX
same preserve view "$d/preserve" --as compact
same preserve view "$d/preserve" --from compact
for signature in 'x, y' 'x: Integer, y' 'x, y, z, a, b, c, d: Integer'; do
    printf 'bad(%s) -> Integer ! {} = x\n' "$signature" > "$d/malformed"
    status 1 check "$d/malformed" --from compact
done
printf 'wrong(x: Integer) -> Bool ! {} = x\n' > "$d/typed"
status 1 check "$d/typed" --from compact
printf 'six(a, b, c, d, e, f: Integer) -> Integer ! {} = a + f\n' > "$d/six"
status 0 check "$d/six" --from compact

# The text literal and byte query both survive compact conversion.
cat > "$d/literal" <<'AX'
hello(x: Integer) -> Text ! {} = "hello"
main(x: Integer) -> Integer ! {} = byteAt(hello(x), 0)
AX
status 0 gen "$d/literal" --to swift --from compact
grep -Fq 'Swift.String("hello")' "$d/output"
grep -Fq '__axByte(hello(x), Swift.Int64(0))' "$d/output"

# A shared helper is written once, before both callers. Visiting the
# second caller must reuse the full depth of the completed helper.
cat > "$d/calls" <<'AX'
main(x: Integer) -> Integer ! {} = left(6) + right(7)
left(x: Integer) -> Integer ! {} = twice(x)
right(x: Integer) -> Integer ! {} = twice(x) + twice(x)
twice(x: Integer) -> Integer ! {} = x * 2
AX
for lang in cpp swift; do
    status 0 gen "$d/calls" --to "$lang" --from compact
    names=$(sed -nE 's/^(public func|auto) ([a-z]+)\(.*/\2/p' "$d/output" | paste -sd, -)
    [[ "$names" == twice,left,right,main ]]
    printf 'main(x: Integer) -> Integer ! {} = x\n' > "$d/cycle"
    printf 'first(x: Integer) -> Integer ! {} = second(x)\nsecond(x: Integer) -> Integer ! {} = first(x)\n' >> "$d/cycle"
    status 1 gen "$d/cycle" --to "$lang" --from compact
    grep -Fq 'cannot call itself' "$d/output"
    [[ $(wc -l < "$d/output") == 1 ]]
done

# Rejection of a later function must not leak an earlier one or a header.
while IFS= read -r source; do
    printf 'ok(x: Integer) -> Integer ! {} = x\n%b\n' "$source" > "$d/reject"
    status 1 gen "$d/reject" --to swift --from compact
    grep -Fq 'closed scalar' "$d/output"
    if grep -Eq 'Generated by|public func' "$d/output"; then exit 1; fi
done <<'AX'
bad(x: Integer) -> Integer ! {} = bad(x)
bad(x: Integer) -> Integer ! {Terminal} = decimal(x)
bad(x: Integer) -> Text ! {} = join("hel", "lo")
bad(__axByte: Integer) -> Integer ! {} = __axByte
Swift(x: Integer) -> Integer ! {} = x
bad(__axFinite: Integer) -> Integer ! {} = __axFinite
AX

# Read settings once, before visiting either an entry or its dependencies.
mkdir "$d/root"
for form in braces indent lines compact; do
    cat > "$d/root/axiom.axiom" <<AX
Axiom {
    stored = $form
    notation = en
    signs { ".." = {"BIS", thru} }
    files = regex"[a-z]+[.]ax"
}
AX
    printf 'Range = 1 bis 10\n' > "$d/root/limits.ax"
    printf 'import { Range } from "./limits.ax"\nBill {\n    total: Range = 5\n}\n' |
        run view - --as "$form" > "$d/root/main.ax"
    status 0 workspace "$d/root" main.ax
    grep -Fq 'scalar values checked 1, open findings 0, invalid values 0' "$d/output"
    printf 'Range = 1 through 4\n' > "$d/root/limits.ax"
    status 1 workspace "$d/root" main.ax axiom.axiom
    grep -Fq 'invalid-value total' "$d/output"
done
printf 'plus: Natural = 4\n' > "$d/root/main.ax"
status 0 workspace "$d/root" main.ax
grep -Fq 'scalar values checked 1, open findings 0, invalid values 0' "$d/output"
printf 'import { Axiom } from "./axiom.axiom"\n' > "$d/root/main.ax"
status 0 workspace "$d/root" main.ax
grep -Fq 'workspace: indexed 2, opaque 0, missing 0, bindings 1' "$d/output"
echo "$checks view and notation checks passed"
