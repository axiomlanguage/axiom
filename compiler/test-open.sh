#!/usr/bin/env bash
# Exercise signatures before and after a body is supplied. Only closed
# executable programs are ever assembled or run.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
case "$2" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-open.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom open declarations for $platform in $dir"
checks=0

check_source() {
    "$compiler" check "$@" > "$dir/notice" || { cat "$dir/notice" >&2; exit 1; }
}

run_source() {
    local expected=$1 code=$2 actual=0
    shift 2
    check_source "$@"
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -n 3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || actual=$?
    printf '%b' "$expected" > "$dir/expected"
    [[ "$actual" == "$code" ]] && cmp "$dir/expected" "$dir/output" || {
        echo "Expected status $code and exact output, got $actual from $*" >&2
        exit 1
    }
    checks=$((checks + 1))
}

reject_compile() {
    local wanted=$1 actual=0
    shift
    "$compiler" compile --target "$platform" "$@" > "$dir/error" || actual=$?
    if [[ "$actual" != 1 || $(wc -l < "$dir/error") -ne 1 ]] ||
        ! grep -Eq "axiomc [0-9]+:[0-9]+  $wanted" "$dir/error"; then
        echo "Expected one source diagnostic matching $wanted, got $actual from $*" >&2
        head -5 "$dir/error" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_both() {
    local actual=0
    "$compiler" check "$@" > "$dir/check" || actual=$?
    if [[ $actual != 1 ]]; then
        echo "Invalid program passed or trapped in check mode ($actual) $*" >&2
        head -3 "$dir/check" >&2
        exit 1
    fi
    reject_compile '.' "$@"
}

bad_source() {
    printf '%s\n' "$1" > "$dir/bad.ax"
    reject_both "$dir/bad.ax"
}

# A name alone has its own identity. Every open item is visible and
# retains the location and owner of the declaration.
cat > "$dir/shop.ax" <<'AX'
Receipt
Order = {small, large}
effect Bank
Result = Receipt | {declined}
charge: Order -> Result ! {Bank}
sample: Receipt
use: Receipt -> Receipt ! {} = { value => value }
cost: Order -> Integer ! {Bank} = {
    order => match charge(order): Result {
        declined => 0
        receipt in Receipt => 20
    }
}
main: Integer -> Integer ! {Bank} = { n => cost(small) }
AX
check_source "$dir/shop.ax"
cat > "$dir/want" <<'TXT'
open type Receipt
open function charge
open value sample
Native declarations checked with 3 open.
TXT
cmp "$dir/want" "$dir/notice"
reject_compile 'Open function has no implementation' "$dir/shop.ax"
for input in 'cost: Order -> Integer ! {}' 'cost: Receipt -> Integer ! {Bank}'; do
    sed "s/cost: Order -> Integer ! {Bank}/$input/" "$dir/shop.ax" > "$dir/bad.ax"
    reject_both "$dir/bad.ax"
done
sed '/declined =>/d' "$dir/shop.ax" > "$dir/missing.ax"
reject_both "$dir/missing.ax"
sed 's/charge(order)/charge(99)/' "$dir/shop.ax" > "$dir/type.ax"
reject_both "$dir/type.ax"

# A symbolic value can be checked but must have no machine representation.
cat > "$dir/value.ax" <<'AX'
reading: Integer
main: Integer -> Integer ! {} = { n => reading + n }
AX
check_source "$dir/value.ax"
grep -Fx 'open value reading' "$dir/notice" >/dev/null
reject_compile 'Open value has no definition' "$dir/value.ax"
echo 'main: Integer -> Integer ! {}' > "$dir/no-main.ax"
check_source "$dir/no-main.ax"
grep -Fx 'open function main' "$dir/notice" >/dev/null
reject_compile 'Open function has no implementation' "$dir/no-main.ax"

# Calls count even in unused functions and statically untaken branches.
for step in 'return missing(n)' 'if false { return missing(n) } return n'; do
    cat > "$dir/unused.ax" <<AX
missing: Integer -> Integer ! {}
other: Integer -> Integer ! {} = { n => { $step } }
main: Integer -> Integer ! {} = { n => 1 }
AX
    check_source "$dir/unused.ax"
    reject_compile 'Open function has no implementation' "$dir/unused.ax"
done

# A written body may occur after any use, without changing the signature.
cat > "$dir/written.ax" <<'AX'
unused: Integer -> Integer ! {}
odd: Integer -> Bool ! {}
even: Integer -> Bool ! {}
sum: (Integer, Integer) -> Integer ! {}
main: Integer -> Integer ! {}
main(x) = {
    if odd(30) or not even(30) { return 1 }
    return sum(22, 20)
}
even(n) = n == 0 or odd(n - 1)
sum(left, right) = (left +
                    right)
odd(n) = {
    if n == 0 { return false }
    return even(n - 1)
}
AX
run_source '' 42 "$dir/written.ax"
grep -Fx 'open function unused' "$dir/notice" >/dev/null
[[ $(grep -c '^AxFn' "$dir/code.s") == 4 ]]
run_source '' 42 --project "$dir" written.ax
run_source '' 42 --units "$dir/written.ax"

bad_source 'other(n) = 1'
bad_source 'f: Integer -> Integer ! {} = { n => n }; f(n) = n'
bad_source 'f: Integer -> Integer ! {}; f(n) = n; f(n) = n'
bad_source 'f: Integer -> Integer ! {}; f(n) = "no"'
bad_source 'f: Integer -> Integer ! {}; f(n) = n n'
bad_source 'f: Integer -> Integer ! {}; f(n) ='
bad_source 'f: Integer -> Integer ! {}; f(n) = { if n > 0 { return n } }'
bad_source 'f: Integer -> Integer ! {}; f(x, y) = x'
bad_source 'f: (Integer, Integer) -> Integer ! {}; f(n, n) = n'
bad_source 'f: Integer -> Integer ! {}; f(n) = get(0)'
bad_source 'T; T'
bad_source 'T; x: T = 1'
bad_source 'T; openValue: T; f: T -> Integer ! {} = { v => v + 1 }'
bad_source 'T; U; f: T -> U ! {} = { v => v }'
bad_source 'a: Integer; f: Integer -> Text ! {} = { v => a }'
bad_source 'a: Integer; a: Integer = 1'
bad_source 'main'
bad_source 'main: Text -> Integer ! {}'
bad_source 'project'
bad_source 'doc'
bad_source 'f: Integer -> Integer ! {} g: Integer -> Integer ! {}'
bad_source 'a: Integer b: Text'
bad_source 'unknown: Missing'
bad_source 'f: Integer -> Integer ! {Missing}'
bad_source 'effect Terminal; effect Terminal'
bad_source 'f: Integer -> Integer ! {}; namespace Inner { f(n) = n }'

cat > "$dir/contracts.ax" <<'AX'
Receipt
f: Integer -> Integer ! {}
AX
cat > "$dir/use.ax" <<'AX'
import { f } from "./contracts.ax"
f(n) = n
main: Integer -> Integer ! {} = { x => f(x) }
AX
reject_both --project "$dir" use.ax
reject_both --units "$dir/contracts.ax" "$dir/use.ax"

# Two identically spelled imported types do not become interchangeable.
echo 'Receipt' > "$dir/other.ax"
cat > "$dir/wrong.ax" <<'AX'
import { Receipt as A } from "./contracts.ax"
import { Receipt as B } from "./other.ax"
convert: A -> B ! {} = { n => n }
AX
reject_both --project "$dir" wrong.ax
echo "Open declarations passed $checks checks on $platform"
