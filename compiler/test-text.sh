#!/usr/bin/env bash
# Same compiler, target, scratch directory, CC and AXIOM_RUNNER as test.sh.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-text.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom text target $target, test files in $dir"
checks=0

compile_text() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_text() {
    local name=$1 input=$2 status=$3 expected=$4 actual=0
    shift 4
    printf '%b' "$input" > "$dir/$name.in"
    printf '%b' "$expected" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" "$@" < "$dir/$name.in" > "$dir/$name.out" 2> "$dir/$name.err" || actual=$?
    if [[ $actual != "$status" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name expected status $status and exact bytes, received $actual" >&2
        head -n 2 "$dir/$name.err" >&2
        exit 1
    fi
    if [[ $status == 66 ]]; then
        grep -Fq 'Axiom could not open or read the input.' "$dir/$name.err"
    fi
    checks=$((checks + 1))
}

reject_text() {
    local status=0
    printf '%s%s\n' "$target" "$2" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed with one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# sAF and IAD collide in the final spelling slot. The identifier and
# the two strings are distinct. Equivalent decoded spellings share an ID.
compile_text escaped <<'AX'
sAF: Text = "sAF"
other: Text = "IAD"
letter: regex"A" = "\u0041"
main: Integer -> Integer ! {Terminal} = {
    n => {
        if sAF == other or sAF != "\u0073AF" { return 1 }
        if "\u0049AD" != other or "" == "\u0001" { return 2 }
        if letter != "A" or "\u001B" != "\u001b" { return 3 }
        if "\u000a\u0009\u000D" != "\n\t\r" { return 4 }
        if "\u0022\u005C" != "\"\\" { return 5 }
        if count("\u007f\u0004") != 2 or byteAt("\u007f",0) != 127 { return 6 }
        return out("\u001b[A")
    }
}
AX
expect_text escaped '' 0 '\033[A'
# Raw and escaped scalars must intern to the same ordinal, in either
# insertion order. Compare the actual bytes as well as their identities.
compile_text scalars <<'AX'
Icon = {"\uD83D\uDC1D", "\u00Fc"}
bee: Icon = "🐝"
label: regex"\w+-\d{2}" = "Z\u00fcrich-\u0664\u0662"
check: {true} = matches("\uD83D\uDC1D", regex".")
main: Integer -> Integer ! {Terminal} = {
    n => {
        if bee != "\ud83d\udc1d" or "ü" != "\u00FC" { return 1 }
        if "\\u00fc" == "ü" or "\u005cu00fc" != "\\u00fc" { return 2 }
        if count("\u0080\u07ff\u0800\uffff") != 10 { return 3 }
        if "\b\f\/" != "\u0008\u000c/" or "\u0065\u0301" == "é" { return 4 }
        if not matches(join(bee, "🐝"), regex"..") { return 5 }
        if count("\uD800\uDC00\uDBFF\uDFFF") != 8 { return 6 }
        if not check or label != "Zürich-٤٢" { return 7 }
        return line(join(label, bee))
    }
}
AX
expect_text scalars '' 0 'Zürich-٤٢🐝\n'
for code in 0000 001 00x7 D800 dc00 'D800\u0000' 'D800\uDBFF' 'dc00\uD800' 'dfff\uDFFF' 'dbff\uDff'; do
    reject_text badEscape "main: Integer -> Integer ! {} = { n => count(\"\\u$code\") }"
done

# Aliases, constants and fields carry a value that outlives the call that
# selected it. Reassigning a local cannot change another copy.
compile_text words <<'AX'
Caption = Text
welcome: Caption = "Grüezi"
again: Text = -> welcome
Row { title: Text, index: Integer }
choose: (Bool, Text, Caption) -> Text ! {} = {
    (first, left, right) => {
        if first { return left }
        return right
    }
}
repeat: (Text, Natural) -> Caption ! {} = {
    (word, n) => {
        if n == 0 { return word }
        return repeat(word, n - 1)
    }
}
main: Integer -> Integer ! {Terminal} = {
    x => {
        var first: Text = again
        let snapshot = first
        first = choose(get(0) == 65, "Hello", "Bye")
        let row = Row { title = repeat(first, 8), index = 1 }
        if snapshot != "Grüezi" or snapshot != welcome { return 1 }
        if row.title == snapshot or row.title != first { return 2 }
        if count(row.title) != count(first) { return 3 }
        if count(again) != 7 or byteAt(snapshot, 2) != 195 { return 4 }
        out(snapshot)
        put(32)
        line(row.title)
        decimal(byteAt(row.title, row.index))
        put(10)
        return 0
    }
}
AX
expect_text words A 0 'Grüezi Hello\n101\n'
expect_text words B 0 'Grüezi Bye\n121\n'

# Including their quotes, both literals have hash 8810 and length six,
# the same as identifier a17905. Duplicate spellings share a text value.
compile_text collisions <<'AX'
a17905: Integer = 7
left: Text = "p160"
main: Integer -> Integer ! {Terminal} = {
    x => {
        let p160 = "p206"
        let p206 = "p160"
        if left == p160 or left != p206 or p160 != "p206" { return 1 }
        if a17905 != 7 or "main" == "Text" { return 2 }
        if "" == " " or count("") != 0 { return 3 }
        let count = [1, 2, 3]
        if count(1) != 2 { return 4 }
        out(left)
        line(p160)
        return 0
    }
}
AX
expect_text collisions '' 0 'p160p206\n'
if grep -Eq 'AxTextState|AxTextPool|AxResolveText|AxJoinText' "$dir/collisions.s"; then
    echo "A literal-only program reserved dynamic text storage" >&2
    exit 1
fi

# Text indexing and counting are operations on UTF-8 bytes. Emit all bytes
# again so every byte is observed, including the last continuation byte.
compile_text utf <<'AX'
code: Text -> Integer ! {} = { t => count(t) }
main: Integer -> Integer ! {Terminal} = {
    x => {
        let bytes = "ä🦀"
        if code(bytes) != 6 or count("🦀") != 4 { return 1 }
        if byteAt(bytes, 0) != 195 or byteAt(bytes, 1) != 164 { return 2 }
        if byteAt(bytes, 2) != 240 or byteAt(bytes, 5) != 128 { return 3 }
        for i in 0..count(bytes) - 1 { put(byteAt(bytes, i)) }
        line("")
        let escapes = "\n\t\r\\\""
        if count(escapes) != 5 { return 4 }
        out(escapes)
        return line("%s%n .globl main")
    }
}
AX
expect_text utf '' 0 'ä🦀\n\n\t\r\\"%s%n .globl main\n'

compile_text bounds <<'AX'
last: Text -> Integer ! {} = { t => byteAt(t, count(t) - 1) }
main: Integer -> Integer ! {Terminal} = {
    x => {
        let text = "é"
        let mode = get(0)
        if mode == 65 { return byteAt(text, -1) }
        if mode == 66 { return byteAt(text, count(text)) }
        if mode == 67 { return byteAt(text, 9223372036854775807) }
        if mode == 68 { return byteAt(text, -9223372036854775807 - 1) }
        if mode == 69 { return last("") }
        return last(text)
    }
}
AX
for mode in A B C D E; do
    expect_text bounds "$mode" 70 ''
done
expect_text bounds F 169 ''

# Equal bytes can come from unrelated joins, aliases and literals. The
# comparison function is compiled before the first join is encountered.
compile_text joined <<'AX'
Caption = Text
Row { title: Caption }
same: (Caption, Text) -> Bool ! {} = { (a, b) => a == b }
pair: (Text, Text) -> Caption ! {} = { (a, b) => join(a, b) }
pack: Text -> Row ! {} = { t => Row(title: join(t, "!")) }
main: Integer -> Integer ! {Terminal, Storage} = {
    x => {
        let empty = join("", "")
        if not same(empty, "") or empty != join("", "") { return 1 }
        var word: Caption = pair("Grü", "ezi")
        let saved = word
        let row = pack(word)
        word = join(word, word)
        let values: List(Text) = [saved, row.title, word, empty]
        store(0, 999)
        store(1048575, -1)
        if not same(values(0), join("Gr", "üezi")) { return 2 }
        if row.title != "Grüezi!" or values(2) != "GrüeziGrüezi" { return 3 }
        if values(1) == "Grüezi?" or "grüezi" == saved or saved == row.title { return 4 }
        if join(values(3), word) != join(word, empty) or "Grüezi" != saved { return 5 }
        let bytes = join("ä", "🦀")
        if count(bytes) != 6 or byteAt(bytes, 2) != 240 or byteAt(bytes, 5) != 128 { return 6 }
        if load(0) != 999 or load(1048575) != -1 { return 7 }
        line(row.title)
        out(join(join(empty, bytes), "\t"))
        return line(join(join("%s", "%n"), join("\\", "\"")))
    }
}
AX
expect_text joined '' 0 'Grüezi!\nä🦀\t%s%n\\"\n'

compile_text joinedBounds <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let t = join("A", "C")
        let mode = get(0)
        if mode == 65 { return byteAt(t, -1) }
        if mode == 66 { return byteAt(t, count(t)) }
        if mode == 67 { return byteAt(join("", ""), 0) }
        return byteAt(t, 1)
    }
}
AX
for mode in A B C; do expect_text joinedBounds "$mode" 70 ''; done
expect_text joinedBounds D 67 ''

# Fill each independent limit exactly and read both oldest and newest
# entries. Each 504-byte result and its length word uses 512 bytes.
printf -v half '%0252d' 0
compile_text joinedCapacity <<AX
part: Text = "$half"
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        var first = ""
        var last = ""
        if mode == 65 or mode == 66 {
            first = join("", "a")
            for i in 2..32768 { last = join("b", "") }
            if first != "a" or last != "b" { return 1 }
        } else {
            first = join(part, part)
            for i in 2..16384 { last = join(part, part) }
            if count(first) != 504 or first != last or byteAt(last, 503) != 48 { return 2 }
        }
        if mode == 66 or mode == 68 { return count(join("", "")) }
        return 0
    }
}
AX
expect_text joinedCapacity A 0 ''
expect_text joinedCapacity B 70 ''
expect_text joinedCapacity C 0 ''
expect_text joinedCapacity D 70 ''

# An individual result must fit too, including when aliased to itself.
compile_text joinedOverflow <<'AX'
main: Integer -> Integer ! {} = {
    x => {
        var text = "x"
        for i in 1..22 { text = join(text, text) }
        return 0
    }
}
AX
expect_text joinedOverflow '' 70 ''

# Only an explicit argument can select a file. Switching to a second file
# discards pending bytes of the first. No path is a Text handle.
compile_text input <<'AX'
main: Integer -> Integer ! {Terminal, Files, Process} = {
    x => {
        let mode = get(0)
        if mode == 65 { return fileInput(0) }
        if mode == 66 { return fileInput(-1) }
        if mode == 67 { return fileInput(9223372036854775807) }
        fileInput(1)
        let first = get(0)
        fileInput(2)
        let second = get(0)
        if get(0) != -1 { return 1 }
        put(first)
        put(second)
        return 0
    }
}
AX
printf 'A123' > "$dir/first input"
printf 'B' > "$dir/second"
expect_text input X 0 AB "$dir/first input" "$dir/second"
printf 'A123' | cmp - "$dir/first input"
printf 'B' | cmp - "$dir/second"
for mode in A B C; do
    expect_text input "$mode" 66 ''
done
expect_text input X 66 '' "$dir/missing"
expect_text input X 66 '' "$dir" "$dir/second"

# A number that happens to equal a table index cannot become a Text, or
# vice versa. Equality is defined only inside a compatible domain.
reject_text fakeConstant 'bad: Text = 0
main: Integer -> Integer ! {} = { x => 0 }'
reject_text fakeLocal 'main: Integer -> Integer ! {} = { x => { let t: Text = x; return count(t) } }'
reject_text fakeResult 'f: Integer -> Text ! {} = { x => x }
main: Integer -> Integer ! {} = { x => count(f(x)) }'
reject_text fakeArgument 'f: Text -> Integer ! {} = { x => count(x) }
main: Integer -> Integer ! {} = { x => f(0) }'
reject_text wrongEntry 'main: Text -> Integer ! {} = { t => count(t) }'
reject_text textExit 'main: Integer -> Text ! {} = { x => "x" }'
reject_text noTextPlus 'main: Integer -> Integer ! {} = { x => count("a" + "b") }'
reject_text noTextMinus 'main: Integer -> Integer ! {} = { x => count("a" - "b") }'
reject_text joinArity 'main: Integer -> Integer ! {} = { x => count(join("a")) }'
reject_text textArithmetic 'main: Integer -> Integer ! {} = { x => "a" + 1 }'
reject_text mixedJoin 'main: Integer -> Integer ! {} = { x => count(join(1, "b")) }'
reject_text boolJoin 'main: Integer -> Integer ! {} = { x => count(join("a", true)) }'
reject_text numericJoin 'main: Integer -> Integer ! {} = { x => count(join("a", 1.5)) }'
reject_text joinedLeak 'main: Integer -> Integer ! {Storage} = { x => store(0, join("a", "b")) }'
reject_text joinedForge 'main: Integer -> Integer ! {Storage} = { x => count(join("a", load(0))) }'
reject_text joinedExit 'main: Integer -> Integer ! {} = { x => join("a", "b") }'
reject_text joinedPrint 'main: Integer -> Integer ! {} = { x => out(join("a", "b")) }'
reject_text ordered 'main: Integer -> Integer ! {} = { x => { if "a" < "b" { return 1 }; return 0 } }'
reject_text mixed 'main: Integer -> Integer ! {} = { x => { if "a" == x { return 1 }; return 0 } }'
reject_text noChange 'main: Integer -> Integer ! {} = { x => { let t = "a"; t = "b"; return 0 } }'
reject_text typeChange 'main: Integer -> Integer ! {} = { x => { var t = "a"; t = x; return 0 } }'
reject_text fakeIndex 'main: Integer -> Integer ! {} = { x => byteAt("a", "a") }'
reject_text fakeOutput 'main: Integer -> Integer ! {Terminal} = { x => line(x) }'
compile_text textList <<'AX'
main: Integer -> Integer ! {} = { x => { let xs = ["a"]; return count(xs) } }
AX
expect_text textList '' 1 ''
reject_text wrongList 'main: Integer -> Integer ! {} = { x => { let xs = ["a"]; return xs(0) } }'
reject_text leaked 'main: Integer -> Integer ! {Storage} = { x => store(0, "a") }'
reject_text forged 'main: Integer -> Integer ! {Storage, Terminal} = { x => out(load(0)) }'
reject_text impure 'main: Integer -> Integer ! {} = { x => out("a") }'
reject_text indirect 'print: Text -> Integer ! {Terminal} = { t => line(t) }
main: Integer -> Integer ! {} = { x => print("a") }'
reject_text noFiles 'main: Integer -> Integer ! {Process, Terminal} = { x => fileInput(1) }'
reject_text noProcess 'main: Integer -> Integer ! {Files, Terminal} = { x => fileInput(1) }'
reject_text noTerminal 'main: Integer -> Integer ! {Files, Process} = { x => fileInput(1) }'
reject_text path 'main: Integer -> Integer ! {Files, Process, Terminal} = { x => fileInput("path") }'
printf -v malformed '%b' 'main: Integer -> Integer ! {} = { x => count("\0377") }'
reject_text invalidUtf8 "$malformed"
printf '%s text and input checks passed for target %s\n' "$checks" "$target"
