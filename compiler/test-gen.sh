#!/usr/bin/env bash
# Reuse the actual record and list functions in the generator example.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-gen.XXXXXXXX")
export TMPDIR="$dir"
root=$(cd "$(dirname "$0")/.." && pwd)
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
compile() {
    { printf '%s' "$target"; cat "$dir/$1.ax"; } | "$compiler" > "$dir/$1.s" || {
        head -2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}
run_expected() {
    local status=0
    printf '%s' "$2" | ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" > "$dir/result" || status=$?
    [[ $status == "$3" ]]
    printf '%b' "$4" | cmp - "$dir/result"
}
reject() {
    local status=0
    printf '%s\n' "$1" | "$compiler" compile > "$dir/diagnostic" || status=$?
    [[ $status == 1 ]]
    grep -q '^axiomc [0-9]' "$dir/diagnostic"
}

awk '/^(Tone|Order|Width) = / { print }
     /^(Card \{|price:|titles:|card:)/ { emit=1 }
     emit { print }
     /^}/ { emit=0 }' "$root/examples/gen.axiom" > "$dir/cards.ax"
cat >> "$dir/cards.ax" <<'AX'
label: Order -> Text ! {} = {
    order in Order => match price(order): {dear, cheap} {
        cheap => "small"
        dear => "large"
    }
}
main: Integer -> Integer ! {Terminal} = {
    x => {
        let quietCard = Card(title: label(small), tone: quiet, tags: [])
        let loudCard = Card(title: label(large), tone: loud, tags: [plain])
        let options: List(Card) = [card(""), quietCard, loudCard]
        let selected = titles(options)
        for title in selected { line(title) }
        if options(0).title != "untitled" { return 1 }
        if options(1).width != 80 { return 2 }
        if options(2).tags(0) != plain { return 3 }
        return 0
    }
}
AX
compile cards
run_expected cards '' 0 'small\nlarge\n'

cat > "$dir/laws.ax" <<'AX'
Affirmed = {true}
valid: Affirmed = true
Point { x: Natural, ready: {true} = -> valid }
holds: Integer -> {true} ! {} = { n => n >= 0 }
reject: {false} -> Integer ! {} = { false => 1 }
show: Bool -> Integer ! {} = {
    n => match n: {true, false} {
        true => 7
        false => reject(false)
    }
}
main: Integer -> Integer ! {Terminal} = {
    a => {
        let x = Point(x: 3).x + 4
        if x != 7 { return 55 }
        let answer = holds(get(0) - 65)
        return show(answer)
    }
}
AX
compile laws
run_expected laws A 7 ''
run_expected laws '!' 70 ''
reject 'bad: {true} = false
main: Integer -> Integer ! {} = { x => x }'
reject 'f: Bool -> {yes, yes} ! {} = { x => yes }
main: Integer -> Integer ! {} = { x => x }'
reject 'f: Bool -> {good, bad} ! {} = { x => good }
main: Integer -> Integer ! {} = { x => match f(true): {good} { good => 1 } }'
reject 'main: Integer -> Integer ! {} = { n => match true: Bool { true => 1 } }'
reject 'main: Integer -> Integer ! {} = { n => match true: Bool { true => 1 true => 2 false => 3 } }'
echo "8 generator and law checks passed for target $target"
