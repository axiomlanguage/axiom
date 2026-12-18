#!/usr/bin/env bash
set -euo pipefail
compiler=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
dir=$(mktemp -d "$2/axiom-units-packed.XXXXXXXX")
cd "$dir"
export TMPDIR="$PWD"
limit=1939996
pair_limit=$((limit - 3))
main='main: Integer -> Integer ! {} = { x => 17 }'
expected='Native contracts and bodies checked.'
count=0
function padded_file {
  printf '%s%*s' "$main" "$(($2-${#main}))" "" > "$1"
  test "$(wc -c < "$1" | tr -d ' ')" = "$2"
}
function run_check {
  local expected_status=$1
  shift
  local actual=0
  "$compiler" check --units "$@" > output || actual=$?

  test "$actual" = "$expected_status"
  if [[ $actual == 0 ]]; then grep -qx "$expected" output; fi
  count=$((count + 1))
}
# Both spellings hash to 6576. Compare equal and distinct windows at
# every pair of alignments, with the last byte in the scalar tail.
for left in 0 1 2 3 4; do
  for right in 0 1 2 3 4; do
    printf '%*smember00060: Integer = 6\nmember00106: Integer = 7\n' "$left" '' > collision.ax
    printf 'main: Integer -> Integer ! {} = { x => %*smember00060 + member00106 }\n' "$right" '' >> collision.ax
    run_check 0 collision.ax
    "$compiler" compile --units collision.ax > collision.s
    if [[ $left == 0 && $right == 0 ]]; then cp collision.s expected-collision.s; fi
    cmp collision.s expected-collision.s
  done
done
# The partial word must be visible to diagnostics, including at NUL.
for pad in 0 1 2 3 4; do
  printf 'first: Integer = 1\n%*s\0' "$pad" '' > broken.ax
  run_check 1 broken.ax
  grep -Fq "2:$((pad+1))" output
done
# Place the three bytes across each alignment of the five-byte source cells.
printf '%s' "$main" | "$compiler" compile > plain.s
for pad in 0 1 2 3 4; do
  printf '%*smain: Integer→Integer ! {} = { x => 17 }' "$pad" '' > arrow.ax
  run_check 0 arrow.ax
  "$compiler" compile --units arrow.ax | cmp - plain.s
done
printf 'main: Integer\342\206' > left.ax
printf '\222Integer ! {} = { x => 17 }' > right.ax
run_check 1 left.ax right.ax
padded_file full.ax "$limit"
run_check 0 full.ax
printf ' ' >> full.ax
run_check 1 full.ax
: > empty.ax
padded_file first.ax "$pair_limit"
run_check 0 first.ax empty.ax
printf ' ' >> first.ax
run_check 1 first.ax empty.ax
# Three zeroes separate two files, even when an empty file follows a
# full one. Shift the first byte of the last unit into each of five lanes.
for first_len in 1 2 3 4 5; do
  printf '%*s' "$first_len" '' > prefix.ax
  padded_file last.ax "$((pair_limit-first_len))"
  run_check 0 prefix.ax last.ax
  printf ' ' >> last.ax
  run_check 1 prefix.ax last.ax
done

# A last decimal adjacent to the unit separator must not be joined to
# either neighbor. Check deferred import validation at the far end too.
printf '%s\n' 'import { rate } from "./price.ax"' \
  'main: Integer -> Integer ! {Terminal} = { n => decimal(rate) }' > bill.ax
price='rate: Number = -4.75'
printf '%s' "$price" > price.ax
"$compiler" compile --units price.ax empty.ax bill.ax > expected.s
padding=$((limit - 6 - ${#price} - $(wc -c < bill.ax)))
printf '%*s%s' "$padding" '' "$price" > price.ax
run_check 0 price.ax empty.ax bill.ax
"$compiler" compile --units price.ax empty.ax bill.ax | cmp - expected.s
printf ' ' >> price.ax
run_check 1 price.ax empty.ax bill.ax
grep -Fq 'limit exceeded' output
printf '%s\000' "$main" > nul.ax
run_check 1 nul.ax
printf '/*' > start.ax
printf '*/ %s' "$main" > end.ax
run_check 1 start.ax end.ax
printf '//\360\237' > start.ax
printf '\214\212\n%s' "$main" > end.ax
run_check 1 start.ax end.ax
printf '%s' "$main" > final.ax
names=()
for ((i=1; i<=63; ++i)); do : > "$i.ax"; names+=("$i.ax"); done
run_check 0 "${names[@]}" final.ax
run_check 0 "${names[@]}" empty.ax final.ax
for ((i=64; i<=1023; ++i)); do : > "$i.ax"; names+=("$i.ax"); done
run_check 0 "${names[@]}" final.ax
run_check 2 "${names[@]}" empty.ax final.ax
printf 'broken: Integer -> Integer ! {} = { x => missing }\n' > broken.ax
run_check 1 "${names[@]}" broken.ax
grep -q '^unit 1024 axiomc 1:' output
# The last argument exceeds 255. A valid delayed import must keep all
# its argument bits and identify the real owner, including with --target.
printf 'inc: Integer -> Integer ! {} = { n => n + 1 }\n' > 1.ax
printf 'import { inc } from "./1.ax"\nmain: Integer -> Integer ! {} = { n => inc(n) }\n' > final.ax
run_check 0 "${names[@]}" final.ax
"$compiler" compile --target x86_64-linux --units "${names[@]}" final.ax > high.s
"$compiler" compile --target x86_64-linux --units 1.ax final.ax | cmp - high.s
count=$((count + 1))
sed 's|./1.ax|./2.ax|' final.ax > bad.ax
run_check 1 "${names[@]}" bad.ax
grep -q '^unit 1024 axiomc 1:' output
echo "$count packed scanner checks passed."
