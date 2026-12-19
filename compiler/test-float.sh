#!/usr/bin/env bash
# Same compiler, target, scratch directory, CC and AXIOM_RUNNER as test.sh.
# The x86-64 rounding instructions require SSE4.1.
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
dir=$(mktemp -d "$3/axiom-float.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
echo "Number target $target, test files in $dir"
checks=0

compile_float() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_float() {
    local actual=0
    printf '%s' "$2" > "$dir/$1.in"
    printf '%b' "$4" > "$dir/$1.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" < "$dir/$1.in" > "$dir/$1.out" || actual=$?
    if [[ $actual != "$3" ]] || ! cmp "$dir/$1.expected" "$dir/$1.out"; then
        echo "$1 input $2 expected status $3, received $actual" >&2
        cat "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_float() {
    local status=0
    printf '%smain: Integer -> Integer ! {Terminal, Storage} = { x => { %s } }\n' "$target" "$2" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed before assembly with one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# All four integer/Number operand combinations and exact signed ordering.
compile_float operations <<'AX'
half: Number -> Number ! {} = { a => a / 2 }
main: Integer -> Integer ! {Terminal} = {
    x => {
        if 1 / 2 != 0.5 or quotient(1, 2) != 0 { return 1 }
        if half(3) != 1.5 or 3 / 2.0 != 1.5 { return 2 }
        if -1.25 + 4 != 2.75 or 3 - 0.5 != 2.5 { return 3 }
        if 0.25 * -8 != -2 or 9.5 / 0.5 != 19 { return 4 }
        if -2.5 >= -2 or -2.5 > -3 == false { return 5 }
        if -4.0 <= -5 or -2 < -2.0 { return 6 }
        if -3.0 != -3 or 0.0 == 1 { return 7 }
        if min(5.25, 5) != 5 or max(-2, -1.5) != -1.5 { return 8 }
        if abs(-3.125) != 3.125 or sqrt(25) != 5 { return 9 }
        if floor(-2.5) != -3 or ceil(-2.5) != -2 { return 10 }
        if round(-2.5) != -2 or round(2.5) != 3 { return 11 }
        if round(-2.51) != -3 or floor(2.9) != 2 { return 12 }
        let whole: Integer = max(min(-8, 3), -10) + abs(-8)
        if whole != 0 { return 13 }
        decimal(1 / 3)
        put(32)
        decimal(half(-5))
        put(10)
        return 0
    }
}
AX
expect_float operations '' 0 '0.33333333333333331 -2.5\n'

# Exercise the assembler's digit parser, signed zero and locale-independent
# output. 9007199254740993 lies halfway between representable numbers.
compile_float literals <<'AX'
scale: Number = 1e4
zero: Number = -0.0
promote: Integer -> Number ! {} = { n => n }
main: Integer -> Integer ! {Terminal} = {
    x => {
        let values: List(Number) = [scale, 1.0e-4, 1.2E+02, 000.5, 0e0, zero, min(zero, 0.0), max(-0.0, 0.0), abs(zero)]
        for value in values {
            decimal(value)
            put(32)
        }
        put(10)
        decimal(promote(9007199254740993))
        put(32)
        decimal(promote(-9223372036854775808))
        put(10)
        return 0
    }
}
AX
expect_float literals '' 0 '10000 0.0001 120 0.5 0 -0 -0 0 0 \n9007199254740992 -9.2233720368547758e+18\n'

# A Number, an exact set member and a record default take different
# paths to the emitted digits. All three spans start beyond byte 800000.
{
    printf '%*s' 810000 ''
    cat <<'AX'
rate: Number = -1.25e1
Step = 0..1 by 0.125
part: Step = 0.875
Quote { delta: Number = -1.5 }
main: Integer -> Integer ! {Terminal} = {
    n => {
        decimal(rate)
        put(32)
        decimal(part)
        put(32)
        decimal(Quote().delta)
        return 0
    }
}
AX
} | compile_float distant
expect_float distant '' 0 '-12.5 0.875 -1.5'

# The final example in examples/gen.axiom uses a record and two roundings.
compile_float record <<'AX'
Area {
    wide: Number
    high: Number
}
share: Area -> Number ! {} = {
    area in Area => {
        let whole = area.wide * area.high
        return round(floor(whole / 3) + 0.5)
    }
}
main: Integer -> Integer ! {Terminal} = {
    x => {
        decimal(share(Area(high: 2, wide: 8.0)))
        put(32)
        decimal(share(Area(wide: -4, high: 1.25)))
        return 0
    }
}
AX
expect_float record '' 0 '6 -1'

# A nonfinite result must trap before the first visible effect.
compile_float finite <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let mode = get(0)
        if mode == 65 { decimal(1 / x) }
        if mode == 66 { decimal(x / x) }
        if mode == 67 { decimal(1.0 / -0.0) }
        if mode == 68 { decimal(sqrt(-1.0)) }
        if mode == 69 { decimal(1e308 * 10) }
        if mode == 70 { decimal(1e308 + 1e308) }
        if mode == 71 { decimal(-1e308 - 1e308) }
        if mode == 72 { decimal(abs(-9223372036854775808)) }
        decimal(sqrt(0.25))
        return 0
    }
}
AX
for mode in A B C D E F G H; do
    expect_float finite "$mode" 70 ''
done
expect_float finite I 0 '0.5'

reject_float wrongResult 'return 1 / 2'
reject_float wrongLocal 'let y: Integer = 2.0; return y'
reject_float wrongNatural 'let y: Natural = -1.0; return y'
reject_float wrongQuotient 'return quotient(1.0, 2)'
reject_float wrongRemainder 'decimal(3.5 % 2); return 0'
reject_float wrongIndex 'return load(0.0)'
reject_float wrongType 'decimal(true / 2); return 0'
reject_float wrongText 'decimal(sqrt("1")); return 0'
reject_float wrongArity 'decimal(round(2.5, 1)); return 0'
reject_float missingExponent 'decimal(1e); return 0'
reject_float missingDigits 'decimal(1.0e-); return 0'
reject_float badSuffix 'decimal(1.0e+1.2); return 0'
reject_float badToken 'decimal(1.0.foo); return 0'
printf '%s numeric checks passed for target %s\n' "$checks" "$target"
