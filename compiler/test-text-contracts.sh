#!/usr/bin/env bash
# Exercise the executable profile on the supplied target. Compiler, target
# number, disk-backed scratch, CC and AXIOM_RUNNER follow test-project.sh.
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
dir=$(mktemp -d "$3/axiom-text-contracts.XXXXXXXX")
export TMPDIR="$dir"
echo "Text contracts for $platform in $dir"
checks=0

build_text() {
    local name=$1
    shift
    "$compiler" check "$@" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
    printf 'Native contracts and bodies checked.\n' | cmp - "$dir/$name.check"
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name.bin"
}

expect_text() {
    local name=$1 input=$2 code=$3 expected=$4 actual=0
    printf '%s' "$input" > "$dir/$name.in"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != "$code" ]] || ! printf '%b' "$expected" | cmp - "$dir/$name.out"; then
        echo "$name input $input expected exit $code and exact output, got $actual" >&2
        head -c 150 "$dir/$name.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Both commands must fail before emitting assembly. Each test has a
# valid entry, so a missing-main error cannot conceal a bad case.
reject_source() {
    local name=$1 code=0
    shift
    "$compiler" check "$@" > "$dir/$name.err" || code=$?
    if [[ $code != 1 || $(wc -l < "$dir/$name.err") -ne 1 ]] ||
       grep -Eq '^[[:space:]]*\.|^(_?main|Ax[^[:space:]]+):' "$dir/$name.err"; then
        echo "$name expected one source diagnostic, got exit $code" >&2
        head -3 "$dir/$name.err" >&2
        exit 1
    fi
    code=0
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.reject" || code=$?
    if [[ $code != 1 ]] || ! cmp "$dir/$name.err" "$dir/$name.reject"; then
        echo "$name expected compilation to reject the same input" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
reject_text() {
    printf '%s\nmain: Integer -> Integer ! {} = { n => { %s } }\n' \
        "$2" "${3:-return 0}" > "$dir/$1.ax"
    reject_source "$1" "$dir/$1.ax"
}

# Full match and substring search, including alternation, start and end
# anchors, raw backslashes, and a dynamically assembled candidate.
cat > "$dir/queries.ax" <<'AX'
isCode: Text -> Bool ! {} = { s => matches(s, regex"\d{2}|none") }
main: Integer -> Integer ! {Terminal} = {
    n => {
        if not isCode("42") or not isCode("none") { return 1 }
        if isCode("x42") or isCode("none!") { return 2 }
        if not find("x42", regex"\d{2}") or find("x42", regex"^\d{2}$") { return 3 }
        if not matches("item_2", regex"\w+") or matches("a-b", regex"\w+") { return 4 }
        let label = join("item", ".txt")
        if not matches(label, regex"[a-z]+\.txt") or matches("itemXtxt", regex"[a-z]+\.txt") { return 5 }
        if not find(label, regex"txt$") or find(label, regex"^txt") { return 6 }
        if not matches("abbc", regex"(ab|a)b+c") or matches("abbb", regex"(ab|a)b+c") { return 7 }
        if not matches("", regex"a*") or not find("end", regex"$") { return 8 }
        if matches("\n", regex".") or not matches("\t", regex"\s") { return 9 }
        if not matches("a", regex"[^0-9]") or matches("7", regex"[^0-9]") { return 10 }
        return line(label)
    }
}
AX
build_text queries "$dir/queries.ax"
expect_text queries '' 0 'item.txt\n'

# Non-ASCII text uses scalar positions for patterns and byte positions
# for normal Text operations. Only the failed Word guard traps.
cat > "$dir/unicode.ax" <<'AX'
Pair = regex".."
Word = regex"\w+"
pair: Text -> Pair ! {} = { t => t }
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        let text = join("ä", "🦀")
        if mode == 65 and matches(text, regex"\w+") { return 1 }
        if mode == 66 and find(text, regex"\d") { return 2 }
        if mode == 67 and matches(text, regex"\D+") { return 3 }
        if mode == 68 and find(text, regex"\W") { return 4 }
        if mode == 69 {
            let word: Word = text
            return line(word)
        }
        if not matches(text, regex".{2}") or matches(text, regex"...") { return 5 }
        if not find(text, regex".$") { return 6 }
        let result = pair(text)
        if count(result) != 6 or byteAt(result, 2) != 240 { return 7 }
        return line(result)
    }
}
AX
build_text unicode "$dir/unicode.ax"
expect_text unicode X 0 'ä🦀\n'
for mode in A B; do expect_text unicode "$mode" 0 'ä🦀\n'; done
expect_text unicode C 3 ''
expect_text unicode D 4 ''
expect_text unicode E 70 ''

# A decimal is also a word character. Labels containing a combining
# acute accent, join control, underscore and other scripts are legal.
cat > "$dir/ticket.ax" <<'AX'
Ticket = regex"[^\W\d]+-\d{2}"
example: Ticket = "Zürich-٤٢"
whole: {true} = matches("𝟎١", regex"\d\w")
other: {false} = find("²①Ⅳ", regex"\d")
accept: Ticket -> Text ! {} = { key => key }
main: Integer -> Integer ! {Terminal} = {
    n => {
        let prefix = join("é_", "東‌京")
        let tail = join("𝟟", "٣")
        let text = join(join(prefix, "-"), tail)
        if not matches(text, regex"\w+-[\d]{2}") { return 10 }
        if not find(text, regex"[中-鿿]+-\w\d$") { return 11 }
        if find(tail, regex"\W|\D") { return 12 }
        if matches(tail, regex"\d\D") { return 13 }
        if not matches("ⓐⅣ", regex"\w+") { return 14 }
        if not matches("🐝", regex"[\W\d]") { return 15 }
        if not matches("", regex"\D*") or find("", regex"\W") { return 16 }
        if matches("π٣", regex"\d\w") or not matches("π٣", regex"\w\d") { return 17 }
        if example == "Zürich-٤٢" { return line(accept(text)) }
        return 18
    }
}
AX
build_text ticket "$dir/ticket.ax"
expect_text ticket '' 0 'é_東‌京-𝟟٣\n'
reject_text notDecimal 'Code = regex"\d+"
wrong: Code = "４²"'
reject_text notWord 'word: {true} = matches("Tür🐝", regex"\w+")'

# The same Text flows through distinct boundaries. Invalid runtime
# inputs must not enter the callee or reach the following output.
cat > "$dir/guards.ax" <<'AX'
Code = regex"[A-Z]-\d{2}"
Alias = Code
Broad = regex"[A-Z]-.+"
first: Code = "A-01"
again: Alias = -> first
Badge { label: Alias }
selectCode: Bool -> Text ! {} = {
    good => {
        if good { return join("B-", "42") }
        return join("B-", "4x")
    }
}
show: Alias -> Integer ! {Terminal} = {
    value => {
        if value == "B-4x" { return 11 }
        return line(value)
    }
}
returned: Text -> Code ! {} = { candidate => candidate }
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        let candidate = selectCode(get(0) == 43)
        if mode == 65 {
            let local: Code = candidate
            return line(local)
        }
        if mode == 66 {
            var item: Alias = again
            let saved = item
            item = candidate
            if saved != "A-01" { return 12 }
            return line(item)
        }
        if mode == 67 { return show(candidate) }
        if mode == 68 { return line(returned(candidate)) }
        if mode == 69 {
            let badge = Badge(label: candidate)
            return line(badge.label)
        }
        if mode == 70 {
            let code: Alias = "C-04"
            if code != "C-04" or code == candidate { return 13 }
            return show(code)
        }
        if mode == 71 { return show("no") }
        if mode == 72 {
            let broad: Broad = candidate
            return show(broad)
        }
        return 14
    }
}
AX
build_text guards "$dir/guards.ax"
for mode in A B C D E H; do
    expect_text guards "$mode+" 0 'B-42\n'
    expect_text guards "$mode-" 70 ''
done
expect_text guards F 0 'C-04\n'
expect_text guards G 70 ''

# Compile the original standard-library sources, including the nested
# alternatives in the IPv4 expression and the forms used by Version.
p="$dir/project"
mkdir "$p"
cp "$repo/lib/values.axiom" "$repo/lib/net.axiom" "$p/"
cat > "$p/main.ax" <<'AX'
import { Terminal } from "axiom:effects"
import { Hex as Swatch, Url, Version, Path } from "./values.axiom"
import * as Net from "./net.axiom"
record: (Net.Hostname, Net.IPv4, Swatch, Version) -> Text ! {} = {
    (host, address, color, version) => {
        if version == "1.2.3-rc.1+dev" { return join(join(host, " "), join(address, color)) }
        return "unexpected"
    }
}
choose: (Bool, Text, Text) -> Text ! {} = {
    (yes, a, b) => {
        if yes { return a }
        return b
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        let host = choose(mode == 65, "-bad", "test-host")
        let address = choose(mode == 66, "256.0.0.1", "192.0.2.9")
        let swatch = choose(mode == 67, "#12345", "#aB9")
        let version = choose(mode == 68, "01.2.3", "1.2.3-rc.1+dev")
        let site: Url = choose(mode == 69, "https://a b", "https://example.test/a")
        let path: Path = choose(mode == 70, "a\nb", "name.ext")
        if site == "" or path == "" { return 1 }
        return line(record(host, address, swatch, version))
    }
}
AX
build_text library --project "$p" main.ax
expect_text library X 0 'test-host 192.0.2.9#aB9\n'
for mode in A B C D E F; do expect_text library "$mode" 70 ''; done

# Invalid patterns are errors even in unused declarations or branches.
reject_text openClass 'Bad = regex"[a-z"'
reject_text openGroup 'Bad = regex"(a|b"'
reject_text reversed 'Bad = regex"[z-a]"'
reject_text duplicateRepeat 'Bad = regex"a**"'
reject_text decreasing 'Bad = regex"a{3,1}"'
reject_text badQuery '' 'if matches("a", regex"[") { return 1 }; return 0'
reject_text badFind '' 'if find("abc", regex"(") { return 1 }; return 0'
reject_text notText '' 'if matches(17, regex"\d+") { return 1 }; return 0'
reject_text notPattern '' 'if find("17", "17") { return 1 }; return 0'
reject_text wrongConstant 'Code = regex"[a-z]+"
bad: Code = "x12"'
reject_text wrongAlias 'Code = regex"[A-Z]+"
Letters = Code
bad: Letters = "abc"'
reject_text wrongKind 'Code = regex"[0-9]+"
bad: Code = 17'
reject_text numberEscape 'Code = regex"[a-z]+"' 'let word: Code = "ok"; return word + 1'
cat > "$p/bad.ax" <<'AX'
import { IPv4 } from "./net.axiom"
address: IPv4 = "192.0.2.256"
main: Integer -> Integer ! {} = { n => n }
AX
reject_source badImport --project "$p" bad.ax
grep -Fq 'bad.ax axiomc 2:17 ' "$dir/badImport.err"
grep -Fq 'axiomc 2:13 ' "$dir/wrongConstant.err"
reject_text repeatedLiteral 'first: Text = "x12"
Code = regex"[a-z]+"
bad: Code = "x12"'
grep -Fq 'axiomc 3:13 ' "$dir/repeatedLiteral.err"
reject_text badDefault 'Code = regex"[a-z]+"
Field { value: Code = "123" }'
reject_text wrongCopy 'Code = regex"[a-z]+"
number: Text = "123"
bad: Code = -> number'
reject_text anonymous 'bad: regex"[a-z]+" = "123"'
reject_text inlineAlias 'accept: regex"[a]" -> Text ! {} = { x in regex"[b]" => x }'
reject_text compound 'Lower = regex"[a-z]+"
Name = Lower \ regex"reserved"
x: Name = "reserved"'
reject_text numericUnion 'Lower = regex"[a-z]+"
Unsupported = Lower & Integer'
reject_text oversized 'Large = regex"a{256}"'
reject_text states '' 'if matches("abb", regex"(a|b)*a(a|b){8}") { return 1 }; return 0'

# A domain can use grouping and repeated aliases. Every branch sees the
# original candidate. A failure in an unused alternative cannot trap.
cat > "$dir/combined.ax" <<'AX'
Letters = regex"[a-zA-Z]+"
Slug = regex"[a-z][a-z0-9_]*"
Reserved = regex"(if|for|else)"
Name = (Letters & Slug) \ Reserved
Choice = Name | regex"[0-9]{2}"
Icons = regex"🦀" | regex"\w+"
grouped: (Letters | Slug) \ Reserved -> Text ! {} = {
    x in (Letters | Slug) \ Reserved => x
}
visible: Icons = "🦀"
first: Choice = "go"
second: Choice = "42"
Badge { code: Choice = "page" }
send: regex"[a-z]+" -> Integer ! {Terminal} = {
    label in regex"[a-z]+" => line(label)
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        var source: Text = "go"
        if mode == 65 { source = "else" }
        if mode == 66 { source = "abc9" }
        if mode == 67 { source = "RED" }
        if mode == 68 { source = "77" }
        if grouped("a9") != "a9" { return 2 }
        let choice: Choice = source
        let icons: Icons = join("", "🦀")
        let items: List(Choice) = [first, second, choice]
        if items(2) != choice or Badge().code != "page" or icons != visible { return 1 }
        if mode == 68 { return line(choice) }
        let title: regex"[a-z]+" = join(choice, "s")
        return send(title)
    }
}
AX
build_text combined "$dir/combined.ax"
expect_text combined X 0 'gos\n'
expect_text combined D 0 '77\n'
for mode in A B C; do expect_text combined "$mode" 70 ''; done

# A quoted member is an entire decoded string, not a regular expression.
# Exercise the same spelling with a different literal and with joined bytes.
cat > "$dir/literals.ax" <<'AX'
Signs = {"", "a\u002eb", "[", "^(a|b)*$", "\\d+", "Q\"R\n", "🦀", "a.b",}
Alias = Signs
dot: Signs = "a.b"
quote: {"Q\u0022R\u000a"} = "Q\"R\n"
Badge { label: Alias = "[" }
emit: Alias -> Integer ! {Terminal} = {
    label => {
        out("called ")
        return line(label)
    }
}
narrow: Text -> {"🦀", "a.b"} ! {} = { text => text }
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        var candidate = join("a.", "b")
        if mode == 65 { candidate = join("ax", "b") }
        if mode == 66 { return line(narrow(join("a.b", "!"))) }
        if mode == 67 { return line(narrow(join("", "🦀"))) }
        if mode == 68 { candidate = join("\\", "d+") }
        if mode == 69 { candidate = join("", "") }
        if mode == 70 { candidate = join("Q\"", "R\n") }
        if mode == 71 { candidate = join("^(", "a|b)*$") }
        if mode == 72 { candidate = join("1", "23") }
        if narrow(dot) != dot or Badge().label != "[" or count(quote) != 4 { return 1 }
        return emit(candidate)
    }
}
AX
build_text literals "$dir/literals.ax"
expect_text literals X 0 'called a.b\n'
expect_text literals C 0 '🦀\n'
expect_text literals D 0 'called \\d+\n'
expect_text literals E 0 'called \n'
expect_text literals F 0 'called Q"R\n\n'
expect_text literals G 0 'called ^(a|b)*$\n'
for mode in A B H; do expect_text literals "$mode" 70 ''; done

# Each branch must see the original value, even when the successful
# alternative is the last one. Check both directions of difference.
cat > "$dir/text-sets.ax" <<'AX'
Names = {"aa", "ab", "ac"}
Codes = (Names | regex"id[0-9]+") & regex"(a.|id7|id8)" \ {"aa", "id8"}
Visible = Codes \ regex"ac"
accepted: Visible = "id7"
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        var text = join("a", "b")
        if mode == 65 { text = join("id", "7") }
        if mode == 66 { text = join("a", "a") }
        if mode == 67 { text = join("id", "8") }
        if mode == 68 { text = join("id", "9") }
        if mode == 69 { text = join("a", "c") }
        let name: Visible = text
        let again: {"id7", "ab"} = name
        let flipped: {"ab", "id7", "ab"} = again
        return line(flipped)
    }
}
AX
build_text text-sets "$dir/text-sets.ax"
expect_text text-sets X 0 'ab\n'
expect_text text-sets A 0 'id7\n'
for mode in B C D E; do expect_text text-sets "$mode" 70 ''; done
reject_text literalDot 'bad: {"a.b"} = "axb"'
reject_text mixedNumber 'Mixed = {"a", 1}'
reject_text mixedMember 'Mixed = {one, "two"}'
reject_text mixedTag 'Mixed = {"a", regex"b"}'
reject_text missingItem 'Mixed = {"a",, "b"}'
reject_text badEscape 'Mixed = {"\q"}'

# The budget counts all leaves, including a pattern beside the finite set.
choices=$(awk 'BEGIN { for (i=0; i<255; i++) printf "%s\"v%03d\"", i ? "," : "", i }')
cat > "$dir/finite-limit.ax" <<AX
All = {$choices}
last: All = "v254"
main: Integer -> Integer ! {Terminal} = {
    n => {
        var end = "254"
        if get(0) == 65 { end = "255" }
        let checked: All = join("v", end)
        if checked != last { return 1 }
        return line(checked)
    }
}
AX
build_text finite-limit "$dir/finite-limit.ax"
expect_text finite-limit X 0 'v254\n'
expect_text finite-limit A 70 ''
reject_text tooMany "All = {$choices, \"v255\"}"
reject_text tooHeavy "All = {$choices} | regex\"x\""
chain=$(awk 'BEGIN { for (i=0; i<48; i++) printf "%s{\"a\"}", i ? " | " : "" }')
printf 'Deep = %s\nfirst: Deep = "a"\nmain: Integer -> Integer ! {} = { n => n }\n' "$chain" > "$dir/deep.ax"
build_text deep "$dir/deep.ax"
expect_text deep '' 0 ''
reject_text tooDeep "Deep = $chain | {\"b\"}"
for bad in tooMany tooHeavy tooDeep; do grep -Fq 'exceeds the compiler limits' "$dir/$bad.err"; done

# NFA state 255, all five packed words, nullable epsilon cycles and
# explicit end checks. Text constants and runtime checks must agree.
text=$(printf '%0255d' 0 | sed 's/0/a/g')
cat > "$dir/limit.ax" <<AX
Full = regex"a{255}"
first: Full = "$text"
main: Integer -> Integer ! {Terminal} = {
    n => {
        let value: Full = join("", first)
        if not matches(value, regex"a{255}") { return 1 }
        if not matches("", regex"(a?)*") { return 2 }
        if not find("b", regex"^(a?)+b$") { return 3 }
        if matches("ba", regex"^a$") or find("ba", regex"^a") { return 4 }
        if not matches("λ🌈", regex"[α-ω].") { return 5 }
        if not find("aa", regex"(b?){3}$") { return 6 }
        if not find(" ", regex"\s") { return 7 }
        return 0
    }
}
AX
build_text limit "$dir/limit.ax"
expect_text limit '' 0 ''

# Separate numeric and text sets may be declared in the same imported
# library. IP combines two regex sets, Color uses typed alternatives.
cat > "$p/both.ax" <<'AX'
import { Color, ColorName, Hex, red } from "axiom:values"
import { IP, Domain, Cidr, Port } from "axiom:net"
import { Terminal } from "axiom:effects"
size: Color -> Integer ! {} = {
    c => match c: Color {
        color in Hex => count(color)
        name in ColorName => 1
    }
}
dark: Hex = "#333"
name: Domain = "sample.test"
addr: IP = "192.0.2.1"
main: Integer -> Integer ! {Terminal} = {
    n => {
        let mode = get(0)
        var site: Domain = join("app.", name)
        var host: IP = join("::", "1")
        let segment: Cidr = "192.0.2.0/24"
        let port: Port = 80
        if mode == 65 { site = "bad" }
        if mode == 66 { host = "not_an_address" }
        if size(red) != 1 or size(dark) != 4 { return 1 }
        return line(join(site, host))
    }
}
AX
build_text both --project "$p" both.ax
expect_text both X 0 'app.sample.test::1\n'
expect_text both A 70 ''
expect_text both B 70 ''

build_text sample --project "$repo" compiler/text-sample.ax
expect_text sample '' 0 'axiom2 1.2.3-rc.1 #2685d7\nPreview\n'
echo "$checks executable text contract checks passed on $platform"
