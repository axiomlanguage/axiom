#!/usr/bin/env bash
# Usage as in test.sh. Check runtime guards separately from source errors.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-contracts.XXXXXXXX")
export TMPDIR="$dir"
here=$(cd "$(dirname "$0")" && pwd)
case "$target" in
    1) name=x86_64-linux; flags=() ;;
    2) name=aarch64-linux; flags=() ;;
    3) name=x86_64-macos; flags=(-arch x86_64) ;;
    4) name=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
build() {
    "$compiler" check < "$dir/$1.ax" | grep -q '^Native contracts and bodies checked.$'
    "$compiler" compile --target "$name" < "$dir/$1.ax" > "$dir/$1.s"
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_status() {
    local status=0
    printf '%s' "$2" | ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" > "$dir/output" || status=$?
    if [[ $status != "$3" ]]; then
        echo "Unexpected status $status for $1 on $2, expected $3" >&2
        exit 1
    fi
    printf '%b' "$4" | cmp - "$dir/output"
}

cp "$here/rounding.ax" "$dir/kernel.ax"
build kernel
expect_status kernel '' 0 '16 16 24 56 \n24 25\n'

cat > "$dir/contract.ax" <<'AX'
AllWords = -9223372036854775808..9223372036854775807
least: AllWords = -9223372036854775808
Odd = -3..7 by 2
Alias = Odd
Choice = {small, big}
first: Odd = -1
second: Alias = -> first
selectValue: Choice -> Odd ! {} = {
    small => second
    big => 5
}
positive: Odd -> Bool ! {} = {
    n in Odd => n > 0
}
main: Integer -> Integer ! {Terminal} = {
    unused => {
        if least != -9223372036854775808 {
            return 100
        }
        let n = get(0) - 48
        var choice = small
        if positive(n) {
            choice = big
        }
        var count = 0
        for i in 9223372036854775804..9223372036854775807 by 2 {
            count = count + 1
        }
        match choice: Choice {
            small => return count
            big => { return selectValue(choice) + count }
        }
    }
}
AX
build contract
expect_status contract - 2 ''
expect_status contract 7 7 ''
expect_status contract 2 70 ''
expect_status contract 9 70 ''
expect_status contract , 70 ''

cat > "$dir/arguments.ax" <<'AX'
main: Integer -> Integer ! {Process, Terminal} = {
    x => {
        decimal(machine(0))
        put(32)
        decimal(argumentByte(-1, 0))
        put(32)
        decimal(argumentByte(0, -1))
        put(32)
        decimal(argumentByte(9223372036854775807, 0))
        put(32)
        decimal(argumentByte(0, 9223372036854775807))
        return 0
    }
}
AX
build arguments
expect_status arguments '' 0 "$target -2 -1 -2 -1"

invalid() {
    local status=0
    printf '%s\n' "$1" | "$compiler" compile > "$dir/error" || status=$?
    [[ $status == 1 && $(wc -l < "$dir/error") -eq 1 ]]
    grep -Eq '^axiomc [0-9]+:[0-9]+  .+' "$dir/error"
}
invalid 'R = 4..3
main: Integer -> Integer ! {} = { n => 0 }'
invalid 'R = 1..4 by 2
bad: R = 2
main: Integer -> Integer ! {} = { n => 0 }'
invalid 'Choice = {small, big}
f: Choice -> Integer ! {} = { small => 1 }
main: Integer -> Integer ! {} = { n => f(small) }'
invalid 'Choice = {small, big}
f: Choice -> Integer ! {} = { small => 1 small => 2 big => 3 }
main: Integer -> Integer ! {} = { n => f(big) }'
invalid 'Choice = {small, big}
main: Integer -> Integer ! {} = { n => small }'
invalid 'main: Integer -> Integer ! {Terminal, Storage} = { n => machine(0) }'
invalid 'main: Integer -> Integer ! {Process} = { n => store(0, 2) }'
invalid 'main: Integer -> Integer ! {Process} = { n => put(68) }'
invalid 'main: Integer -> Integer ! {} = { n => { for i in 0..4 { let j = i } return j } }'
invalid 'main: Integer -> Integer ! {} = { n => { if false { var x = 0 } return x } }'
invalid 'import { Terminal } from "other:effects"
main: Integer -> Integer ! {} = { n => n }'
invalid "main: Integer -> Integer ! {} = { n => $(printf '(%0.s' {1..60})1$(printf ')%0.s' {1..60}) }"
invalid 'main: Integer -> Integer ! {} = { n => -9223372036854775809 }'
echo "20 contract checks passed for $name"
