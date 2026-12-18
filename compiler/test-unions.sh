#!/usr/bin/env bash
# Test checked payloads, exhaustive routing and extra effect obligations.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-union.XXXXXXXX")
export TMPDIR="$dir"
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

cat > "$dir/pay.ax" <<'AX'
effect Bank
effect Audit
Receipt { ordinal: Integer }
Answer = Receipt | {declined, cancelled}
reply: Answer = declined
Payment { state: Answer = cancelled }
charge: Integer -> Answer ! {Bank} = {
    n => {
        if n < 0 { return declined }
        return Receipt(ordinal: n)
    }
}
amount: Answer -> Integer ! {Audit} = {
    answer in Answer => match answer: Answer {
        declined => return 1
        cancelled => return 2
        receipt in Receipt => return receipt.ordinal
    }
}
main: Integer -> Integer ! {Audit, Bank} = {
    n => {
        let saved: Answer = Receipt(ordinal: 4)
        let replies: List(Answer) = [saved, reply, charge(-1), charge(8), Payment {}.state]
        var sum = 0
        for status in replies { sum = sum + amount(status) }
        return sum
    }
}
AX
compile pay
run_expected pay '' 16 ''
cat > "$dir/cases.ax" <<'AX'
Option = Integer | Text | List(Integer) | Grid(Integer) | {empty}
display: Option -> Integer ! {Terminal} = {
    item => match item: Option {
        s in Text => line(s)
        a in Integer => decimal(a)
        elements in List(Integer) => decimal(elements(0))
        m in Grid(Integer) => decimal(m[0, 0])
        empty => line("empty")
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        var source = grid(1, 1, 7)
        let saved: Option = source
        source[0, 0] = 0
        let numbers: List(Integer) = [8]
        display(saved)
        display(numbers)
        display(9)
        display("!")
        display(empty)
        return 0
    }
}
AX
compile cases
run_expected cases '' 0 '789!\nempty\n'
entry='main: Integer -> Integer ! {} = { n => n }'
reject "U = Integer | Integer
$entry"
reject "U = Integer | {absent, absent}
$entry"
reject "U = Integer | {absent}
broken: U -> Integer ! {} = { u => match u: U { absent => 1 } }
$entry"
reject "U = Integer | {absent}
broken: U -> Integer ! {} = { u => match u: U { i in Integer => i j in Integer => j absent => 0 } }
$entry"
reject "U = Text | {absent}
broken: U -> Integer ! {} = { u => match u: U { i in Integer => i absent => 0 } }
$entry"
reject "U = Text | {absent}
broken: Integer -> U ! {} = { n => n }
$entry"
reject "U = Text | {absent}
broken: U -> Integer ! {} = { u => u }
$entry"
reject "U = Text | {absent}
broken: U -> Bool ! {} = { u => u == absent }
$entry"
reject "U = Text | {absent}
broken: U -> Text ! {} = { u => match u: U { t in Text => t absent => t } }
$entry"
reject 'effect Bank
effect Audit
f: Integer -> Integer ! {Bank} = { n => n }
main: Integer -> Integer ! {Audit} = { n => f(n) }'
reject 'effect Bank
main: Integer -> Integer ! {Bank} = { n => load(0) }'
reject 'effect Bank
main: Integer -> Integer ! {Bank, Bank} = { n => n }'
reject 'effect Bank
main: Integer -> Integer ! {Bank} = { n => put(n) }'
reject 'main: Integer -> Integer ! {Bank} = { n => n }'
cat > "$dir/member.ax" <<'AX'
Decision = Integer | {pass, pending}
score: Decision -> Integer ! {} = {
    value => match value: Decision {
        pass => 9
        pending => 1
        code in Integer => code
    }
}
main: Integer -> Integer ! {} = { n => score(pass) + score(3) }
AX
compile member
run_expected member '' 12 ''
printf '17 union and effect checks passed for target %s\n' "$target"
