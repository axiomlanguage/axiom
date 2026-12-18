#!/usr/bin/env bash
# Read the complete data file through the executable checker, then add
# a consumer while preserving every original declaration and comment.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-fractions.XXXXXXXX")
export TMPDIR="$dir" LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
checks=0
status() {
    local want=$1 actual=0
    shift
    "$compiler" "$@" > "$dir/status" || actual=$?
    if [[ "$want" != "$actual" ]]; then
        head -c240 "$dir/status" >&2
        echo "Expected $want, got $actual" >&2
        exit 1
    fi
    checks=$((checks+1))
}
reject() {
    printf '%s\n' "$1" > "$dir/input.ax"
    status 1 check "$dir/input.ax"
    grep -q '^axiomc [0-9]' "$dir/status"
}

data="$here/../examples/numbers.axiom"
status 0 check "$data"
grep -Fxq 'Native constants checked.' "$dir/status"
status 1 compile "$data"
grep -Fq 'entry named main' "$dir/status"
cat "$data" > "$dir/program.ax"
cat >> "$dir/program.ax" <<'AX'
Selected = ((-50..50 by 0.25) \ {0.5}) & -25..25
fraction: Selected = -> turn
spot: Selected = -> share
positive: 1..2 by 0.005 = 1.125
fifth: {0.2, 0.25} = 2.5e-1
negative: {-0.5, -0.75} = -0.75
main: Integer -> Integer ! {Terminal} = {
    n => {
        if positive != 1.125 or fifth != 0.25 or negative != -0.75 { return 1 }
        if turn != fraction or share != spot { return 2 }
        decimal(turn)
        put(32)
        decimal(share)
        put(32)
        decimal(wide + below + pairs + pick + rows)
        put(10)
        return 0
    }
}
AX
{ printf '%s' "$target"; cat "$dir/program.ax"; } | "$compiler" > "$dir/entry.s" || {
    head -2 "$dir/entry.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/entry.s" -o "$dir/program"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/program" > "$dir/actual"
printf '%s\n' '-22.5 0.25 98' | cmp "$dir/actual" -
checks=$((checks+1))
reject 'bad: 0..1 = 0.1'
grep -q 'lose precision' "$dir/status"
reject 'bad: 0..1 = 1.25'
reject 'bad: 0..1 by 0.5 = 0.25'
reject 'bad: ({0.25,0.5} \ {0.5}) = 0.5'
reject 'bad: Integer = 1.5'
reject 'bad: Natural = -0.5'
reject 'bad: 0..10 by 2 * 0.5 = 2.5'
reject 's: 0..1 = 0.25
bad: 0..1 by 0.5 = -> s'
reject 'v: {4503599627370496.5} = 4503599627370496.5'
reject 'v: 0..1 = 0.125
bad: Text = -> v'
reject 'v: 0..1 = 0.125
main: Text -> Integer ! {} = { x => 0 }'
status 1 check < /dev/null
echo "$checks fractional constant checks passed for target $target"
