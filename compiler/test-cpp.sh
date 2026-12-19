#!/usr/bin/env bash
# Generation needs only Axiom. --compile also executes the emitted code.
set -euo pipefail
if [[ $# != 2 && ( $# != 3 || $3 != --compile ) ]]; then
    echo "usage: $0 axiomc scratch-directory [--compile]" >&2
    exit 2
fi
dir=$(mktemp -d "$2/axiom-cpp.XXXXXXXX")
here=$(cd "$(dirname "$0")" && pwd)
compiler=$1
emit() {
    "$compiler" gen "$1" --to cpp --from compact
}
"$compiler" gen --list | grep -Fxq cpp
emit "$here/targets/gallery.ax" > "$dir/gallery.cpp"
emit "$here/browser/fibonacci.ax" > "$dir/fib.cpp"
emit "$here/browser/rhythm.ax" > "$dir/rhythm.cpp"
grep -Fq 'AxiomConcat{pattern, pattern}.joined()' "$dir/rhythm.cpp"
! grep -Fq AxiomConcat "$dir/fib.cpp"
grep -Fq 'return fibonacci(std::int64_t(10));' "$dir/fib.cpp"
grep -Fq 'auto next = checked::add(a, b);' "$dir/fib.cpp"
[[ $(grep -c 'maybe_unused' "$dir/fib.cpp") == 1 ]]
cat > "$dir/math.ax" <<'AX'
rem(x, y: Integer) -> Integer ! {} = x % y
ratio(x, y: Integer) -> Number ! {} = x / y
shift(x: Integer, y: Number) -> Number ! {} = -x + y
divide(x, y: Integer) -> Integer ! {} = quotient(x, y)
mixed(x: Number, y: Integer) -> Number ! {} = x * y - x
increment(x: Integer) -> Integer ! {} = x + 1
multiply(x: Integer) -> Integer ! {} = x * 2
choose(x: Integer) -> Bool ! {} = x == 0 or 1 % x == 0
smallest(unused: Integer) -> Integer ! {} = -9223372036854775808
AX
emit "$dir/math.ax" > "$dir/math.cpp"
for source in 'class(n: Integer) -> Integer ! {} = n' \
              'AxiomConcat(n: Integer) -> Integer ! {} = n' \
              'bad(__arg: Integer) -> Integer ! {} = __arg' \
              'bad(a: Integer) -> Integer ! {} = bad(a)' \
              'bad(a: Integer) -> Integer ! {Terminal} = decimal(a)'; do
    printf 'ok(n: Integer) -> Integer ! {} = n\n%s\n' "$source" > "$dir/bad.ax"
    status=0
    emit "$dir/bad.ax" > "$dir/rejected" || status=$?
    [[ $status == 1 && $(wc -l < "$dir/rejected") == 1 ]]
    grep -Fq 'closed scalar' "$dir/rejected"
done
echo "C++ projections and atomic rejection passed."
if [[ ${3:-} != --compile ]]; then exit 0; fi

cat > "$dir/check.cpp" <<'CPP'
#include <cstdint>
namespace axiom {
using Word = std::int64_t;
Word increment(Word), multiply(Word), rem(Word, Word), divide(Word, Word);
Word gallerySeed(Word), galleryIndex(Word, Word, Word), smallest(Word);
double shift(Word, double), mixed(double, Word), ratio(Word, Word);
bool choose(Word);
}
#include <cassert>
int main(int argc, char**) {
    using namespace axiom;
    switch (argc) {
    case 2: return increment(INT64_MAX);
    case 3: return multiply(INT64_MIN);
    case 4: return rem(INT64_MIN, -1);
    case 5: return divide(1, 0);
    case 6: return shift(INT64_MIN, 0.0);
    case 7: return ratio(1, 0);
    case 8: return mixed(1e308, 3);
    }
    assert(choose(0) && choose(1) && !choose(2));
    assert(rem(-7, -3) == 2 && rem(7, -3) == 1);
    assert(rem(-1, INT64_MIN) == INT64_MAX);
    assert(shift(4, 2.5) == -1.5 && mixed(2.5, 4) == 7.5);
    assert(ratio(5, 2) == 2.5 && divide(-5, 2) == -2);
    assert(smallest(1) == INT64_MIN && gallerySeed(INT64_MIN) == 1808);
    assert(galleryIndex(-1, 3, 11) == 10);
}
CPP
build() {
    "${CXX:-c++}" -std=c++20 -ffp-contract=off -Wall -Wextra -Werror -O2 "$@"
}
build "$dir/math.cpp" "$dir/gallery.cpp" "$dir/check.cpp" -o "$dir/check"
build "$dir/fib.cpp" -o "$dir/fib"
build "$dir/rhythm.cpp" -o "$dir/rhythm"
status=0
"$dir/rhythm" || status=$?
[[ $status == 192 ]]
"$dir/check"
status=0
"$dir/fib" || status=$?
[[ $status == 55 ]]
ulimit -c 0
node - "$dir/check" <<'JS'
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
for (let n = 1; n <= 7; n++) {
    const result = spawnSync(process.argv[2], Array(n).fill('x'));
    assert.equal(result.signal, 'SIGABRT', 'checked arithmetic case ' + n);
}
JS
echo "C++20 execution and seven arithmetic traps passed."
