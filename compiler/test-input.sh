#!/usr/bin/env bash
# Direct input and structural conversion must preserve every byte in all
# five lanes of a packed source word, including the end-of-input marker.
set -euo pipefail
compiler=$1
dir=$(mktemp -d "$2/axiom-input.XXXXXXXX")
export TMPDIR="$dir"
limit=1939996
count=0
cat > "$dir/program" <<'AX'
price: Number = -12.5
main: Integer -> Integer ! {Terminal} = {
    x => {
        decimal(price)
        return line("Grüezi 🌊")
    }
}
AX
"$compiler" compile "$dir/program" > "$dir/expected"
same_program() {
    "$compiler" compile "$1" | cmp - "$dir/expected"
    "$compiler" compile --from braces "$1" | cmp - "$dir/expected"
    count=$((count + 2))
}
reject_input() {
    local status=0
    "$compiler" compile "$1" > "$dir/error" || status=$?
    [[ $status == 1 && $(wc -l < "$dir/error") -eq 1 ]]
    grep -Fq "$2" "$dir/error"
    count=$((count + 1))
}
for prefix in 1 2 3 4 5; do
    { printf '%*s' "$prefix" ''; cat "$dir/program"; } > "$dir/shifted"
    "$compiler" compile < "$dir/shifted" | cmp - "$dir/expected"
    count=$((count + 1))
    same_program "$dir/shifted"
done
bytes=$(wc -c < "$dir/program")
{ printf '%*s' "$((limit-bytes))" ''; cat "$dir/program"; } > "$dir/full"
same_program "$dir/full"
printf ' ' >> "$dir/full"
reject_input "$dir/full" 'limit exceeded'

# A four-byte character crosses the last word boundary. A shortened
# character of the same file size must fail, even inside a comment.
{ cat "$dir/program"; printf '//%*s\360\237\214\212' "$((limit-bytes-6))" ''; } > "$dir/final"
[[ $(wc -c < "$dir/final") -eq $limit ]]
same_program "$dir/final"
{ cat "$dir/program"; printf '//%*s\360\237\214' "$((limit-bytes-5))" ''; } > "$dir/short"
[[ $(wc -c < "$dir/short") -eq $limit ]]
reject_input "$dir/short" 'Invalid character'
echo "$count source packing checks passed."
