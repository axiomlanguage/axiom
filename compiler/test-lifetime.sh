#!/usr/bin/env bash
# Same compiler, target, scratch directory, CC and AXIOM_RUNNER as test-grid.sh.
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
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-lifetime.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom lifetimes for $platform in $dir"
checks=0

build_lifetime() {
    cat > "$dir/$1.ax"
    "$compiler" compile --target "$platform" "$dir/$1.ax" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_lifetime() {
    local name=$1 input=$2 status=$3 expected=$4 actual=0
    printf '%s' "$input" > "$dir/$name.in"
    printf '%b' "$expected" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != "$status" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name input $input expected status $status and exact output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Each call allocates in all three pools. Even if only the byte or cell
# cursor leaks, 32,769 calls exceed 8 MiB of text and 1,048,576 cells.
# The caller retains nonzero, different prefixes. Its Storage writes and
# the callee's writes must survive both ordinary and early returns.
build_lifetime recycle <<'AX'
step: (Integer, Text, List(Text)) -> Integer ! {Storage} = {
    (i, pad, names) => {
        let words: List(Text) = [names(1), join(pad, "é")]
        var cells = grid(33, 1, -i)
        cells[32, 0] = i
        if count(words) != 2 or count(words(1)) != 258 { return -1 }
        if words(0) != "live" or byteAt(words(1), 257) != 169 { return -2 }
        if width(cells) != 33 or cells[0, 0] != -i { return -3 }
        store(1048575, load(1048575) + 1)
        if i % 2 == 0 { return cells[32, 0] }
        return -cells[0, 0]
    }
}
main: Integer -> Integer ! {Terminal, Storage} = {
    n => {
        store(0, 71)
        store(1048575, 0)
        var pad = "12345678"
        for k in 1..5 { pad = join(pad, pad) }
        let names: List(Text) = [join("o", "ld"), join("li", "ve")]
        let kept = grid(2, 3, 93)
        for i in 1..32769 {
            if step(i, pad, names) != i { return 1 }
        }
        if names(0) != "old" or names(1) != "live" or count(pad) != 256 { return 2 }
        if height(kept) != 3 or kept[1, 2] != 93 { return 3 }
        if load(0) != 71 or load(1048575) != 32769 { return 4 }
        decimal(load(1048575))
        return 0
    }
}
AX

# Only two arena blocks remain. Omitting reclamation for even one
# result kind exhausts them in three rounds. This program has no grid or
# dynamic text code, so a reference to either absent pool fails to link.
build_lifetime scalars <<'AX'
Small = 1..3
Choice = {first, last}
Always = {true}
nat: Integer -> Natural ! {} = { n => { let a: List(Integer) = [n]; return a(0) } }
flag: Integer -> Bool ! {} = { n => { let a: List(Bool) = [n == 2]; return a(0) } }
half: Integer -> Number ! {} = { n => { let a: List(Number) = [n / 2]; return a(0) } }
fact: Integer -> Always ! {} = { n => { let a: List(Integer) = [n]; return a(0) > 0 } }
never: Integer -> {false} ! {} = { n => { let a: List(Integer) = [n]; return a(0) < 0 } }
tiny: Integer -> Small ! {} = { n => { let a: List(Small) = [n]; return a(0) } }
pick: Integer -> Choice ! {} = { n => { let a: List(Choice) = [first, last]; return a(n % 2) } }
data: Integer -> Json ! {} = { n => { let a: List(Json) = [json"null"]; return a(0) } }
code: Integer -> Snippet ! {} = { n => { let a: List(Snippet) = [sql"raw"]; return a(0) } }
main: Integer -> Integer ! {} = {
    n => {
        let saved: List(Integer) = [-1]
        for i in 2..32766 { let fill: List(Integer) = [i] }
        for i in 1..3 {
            if nat(i) != i or flag(i) != (i == 2) { return 1 }
            if half(i) != i / 2 or not fact(i) or never(i) { return 2 }
            if tiny(i) != i or (pick(i) == first) != (i == 2) { return 3 }
            if data(i) != json'null' or code(i) != sql'raw' { return 4 }
        }
        let pair: List(List(Integer)) = [saved, [77]]
        if pair(0)(0) != -1 or pair(1)(0) != 77 { return 5 }
        return 0
    }
}
AX

# Every active recursive frame reads its own values after a child and
# a second allocation. An outer scalar call can reclaim even the values
# first returned into it by a list, record, union, grid or text producer.
build_lifetime nested <<'AX'
Label = regex"[a-z]+"
Packet { labels: List(Text), pixels: Grid(Integer) }
Choice = Packet | {missing}
message: Text -> Text ! {} = { prefix => join(prefix, "!") }
tag: Text -> Label ! {} = { prefix => join(prefix, "tag") }
words: Text -> List(Text) ! {} = { prefix => [message(prefix), tag(prefix)] }
tile: Integer -> Grid(Integer) ! {} = { n => grid(3, 2, n) }
pack: (Text, Integer) -> Packet ! {} = {
    (prefix, n) => Packet(labels: words(prefix), pixels: tile(n))
}
answer: Integer -> Choice ! {} = {
    n => {
        if n < 0 { return missing }
        return pack("kept", n)
    }
}
read: Choice -> Integer ! {} = {
    value => match value: Choice {
        missing => -1
        item in Packet => {
            if item.labels(0) != "kept!" or item.labels(1) != "kepttag" { return -2 }
            return item.pixels[2, 1]
        }
    }
}
descend: Integer -> Integer ! {} = {
    n => {
        let packet = pack("inner", n)
        if n == 0 { return packet.pixels[0, 0] }
        let child = descend(n - 1)
        let other = pack("next", -n)
        if child != n - 1 or packet.pixels[2, 0] != n { return -1 }
        if packet.labels(0) != "inner!" or other.pixels[0, 1] != -n { return -2 }
        return n
    }
}
verify: (Text, Label, List(Text), Grid(Integer), Packet, Integer) -> Bool ! {} = {
    (s, label, parts, pixels, packet, depth) => {
        let extra = pack("temp", 42)
        if extra.labels(0) != "temp!" or depth != 12 { return false }
        if s != "first!" or label != "secondtag" or parts(1) != "thirdtag" { return false }
        if pixels[1, 1] != 4 or packet.pixels[1, 1] != 5 { return false }
        return packet.labels(0) == "fifth!"
    }
}
main: Integer -> Integer ! {} = {
    n => {
        let saved = answer(101)
        let fallback = answer(-1)
        let original = pack("parent", 81)
        if not verify(message("first"), tag("second"), words("third"), tile(4), pack("fifth", 5), descend(12)) {
            return 1
        }
        if read(saved) != 101 or read(fallback) != -1 { return 2 }
        if original.labels(1) != "parenttag" or original.pixels[2, 1] != 81 { return 3 }
        for i in 1..1200 {
            if descend(8) != 8 { return 4 }
        }
        if read(saved) != 101 or original.labels(0) != "parent!" { return 5 }
        return 0
    }
}
AX

# A valid type can also be the spelling of a built-in math operation.
# Its type ID is below the IDs of Json and Snippet in the single file mode.
build_lifetime sharedName <<'AX'
ceil { x: Integer }
make: Integer -> ceil ! {} = { n => ceil(x: n) }
main: Integer -> Integer ! {} = {
    n => {
        let first = make(42)
        let second = make(81)
        return first.x + second.x
    }
}
AX
expect_lifetime sharedName '' 123 ''

# An argument expression allocates in the caller. A callee returning
# Bool cannot discard those three allocations. Each loop publishes
# a text to its enclosing scope, retaining the caller's allocations.
# The marker must precede each trap at the exact capacity.
printf -v chunk '%01016d' 0
build_lifetime capacity <<AX
chunk: Text = "$chunk"
checkArgs: (List(Integer), Grid(Integer), Text) -> Bool ! {} = {
    (xs, pixels, label) => xs(0) == pixels[0, 0] and label == "ok"
}
fill: Integer -> Integer ! {Terminal} = {
    mode => {
        var held = ""
        if mode <= 68 {
            for i in 1..32768 {
                let xs: List(Integer) = [i]
                let cells = grid(1, 1, i)
                let label = join("o", "k")
                held = label
                if xs(0) != cells[0, 0] or label != "ok" { return 1 }
            }
            if held != "ok" { return 7 }
        } else {
            if mode <= 70 {
                let full = grid(1048576, 1, 9)
                if full[1048575, 0] != 9 { return 2 }
            } else {
                if mode <= 72 {
                    // The length word plus 1,016 payload bytes is 1 KiB.
                    for i in 1..8192 {
                        let label = join(chunk, "")
                        held = label
                        if count(label) != 1016 or byteAt(label, 1015) != 48 { return 3 }
                    }
                    if count(held) != 1016 { return 8 }
                } else {
                    for i in 1..32768 {
                        held = join("o", "k")
                        if not checkArgs([i], grid(1, 1, i), held) { return 4 }
                    }
                    if held != "ok" { return 9 }
                }
            }
        }
        line("full")
        if mode == 65 or mode == 73 { let more: List(Integer) = [] }
        if mode == 66 or mode == 70 or mode == 74 { let more = grid(1, 1, 0) }
        if mode == 67 or mode == 72 or mode == 75 { let more = join("", "") }
        return 0
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        if fill(get(0)) != 0 { return 5 }
        if not checkArgs([7], grid(1, 1, 7), join("o", "k")) { return 6 }
        return line("reused")
    }
}
AX

expect_lifetime recycle '' 0 '32769'
expect_lifetime scalars '' 0 ''
expect_lifetime nested '' 0 ''
for mode in D E G L; do expect_lifetime capacity "$mode" 0 'full\nreused\n'; done
for mode in A B C F H I J K; do expect_lifetime capacity "$mode" 70 'full\n'; done
# A fresh handle must not escape as an integer or be recovered by
# treating an integer as a reference. Both failures precede assembly.
reject_escape() {
    local actual=0
    {
        echo 'Container { value: Text }'
        echo 'Choice = Container | {none}'
        echo 'main: Integer -> Integer ! {Storage} = { n => {'
        printf '%s\n' "$2"
        echo '} }'
    } > "$dir/$1.ax"
    "$compiler" compile --target "$platform" "$dir/$1.ax" > "$dir/$1.reject" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$1.reject") -ne 1 ]] ||
       ! grep -Eq '^axiomc 4:[0-9]+  Incompatible or unsupported set or value$' "$dir/$1.reject"; then
        echo "$1 expected a single source diagnostic" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_escape stashList 'let xs: List(Integer) = [1]; return store(0, xs)'
reject_escape stashText 'return store(0, join("a", "b"))'
reject_escape stashGrid 'return store(0, grid(1, 1, 0))'
reject_escape stashRecord 'let box = Container(value: "a"); return store(0, box)'
reject_escape stashUnion 'let item: Choice = none; return store(0, item)'
reject_escape fakeList 'let xs: List(Integer) = load(0); return xs(0)'
reject_escape fakeText 'let word: Text = load(0); return count(word)'
reject_escape fakeGrid 'let sheet: Grid(Integer) = load(0); return sheet[0, 0]'
reject_escape fakeRecord 'let box: Container = load(0); return count(box.value)'
reject_escape fakeUnion 'let item: Choice = load(0); return 0'

root=$(cd "$(dirname "$0")/.." && pwd)
"$compiler" compile --target "$platform" --project "$root" compiler/lifetime-sample.ax > "$dir/stress.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/stress.s" -o "$dir/stress"
expect_lifetime stress '' 0 'first reading\n10000800000\n'
printf '%s lifetime checks passed for target %s\n' "$checks" "$target"
