#!/usr/bin/env bash
# Check protection of literal text and comments before comparing the corpus.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
dir=$(mktemp -d "$2/axiom-format.XXXXXXXX")
root=$(cd "$(dirname "$0")/.." && pwd)
compiler=$1
printf '  Point {  \n x: Integer   \n\n\n   y: Integer\n\n   }' > "$dir/input"
printf 'Point {\n    x: Integer\n\n    y: Integer\n}\n' > "$dir/expected"
"$compiler" fmt < "$dir/input" | cmp "$dir/expected" -
printf 'A {\n doc """x  \n   [\n y"""\n /* {\n } */\n}\n' > "$dir/input"
printf 'A {\n    doc """x  \n   [\n y"""\n    /* {\n } */\n}\n' > "$dir/expected"
"$compiler" fmt < "$dir/input" | cmp "$dir/expected" -
printf '@draft\n  bad (  \n' > "$dir/input"
"$compiler" fmt < "$dir/input" > "$dir/actual"
cmp "$dir/input" "$dir/actual"
for invalid in 'a (]' 'a {' 'x = "open' 'x\r\n'; do
    status=0
    printf '%b' "$invalid" | "$compiler" fmt > "$dir/error" || status=$?
    [[ $status == 1 ]]
done
# A fresh comparison per snapshot. The same path may occur twice.
check_status() {
    local wanted=$1 code=0
    shift
    "$compiler" fmt "$@" > "$dir/check" || code=$?
    [[ $code == "$wanted" ]] || { echo "fmt $* returned $code, wanted $wanted" >&2; exit 1; }
}
printf '  before \n' > "$dir/with space.ax"
printf '\357\273\277Done\n' > "$dir/bom.ax"
printf 'Done' > "$dir/short.ax"
printf 'Done\n\n' > "$dir/long.ax"
: > "$dir/empty.ax"
check_status 0 --check "$dir/bom.ax" "$dir/empty.ax" "$dir/input"
[[ ! -s "$dir/check" ]]
check_status 1 --check "$dir/with space.ax" "$dir/bom.ax" "$dir/short.ax" "$dir/long.ax" "$dir/empty.ax" "$dir/short.ax"
printf '%s\n' "$dir/with space.ax" "$dir/short.ax" "$dir/long.ax" "$dir/short.ax" | cmp - "$dir/check"
printf '  before \n' | cmp - "$dir/with space.ax"
check_status 1 "$dir/short.ax" --check
printf '%s\n' "$dir/short.ax" | cmp - "$dir/check"
check_status 0 --check < "$dir/bom.ax"
check_status 1 --check - < "$dir/long.ax"
[[ ! -s "$dir/check" ]]
check_status 2 --check --check
check_status 2 --check - "$dir/empty.ax"
check_status 2 --check "$dir/absent.ax" --unknown

# More scanner records than fit in one arena. A scalar return releases
# each one before the next quotation or comment is inspected.
awk 'BEGIN { for (i=0; i<40000; i++) print "\"[\" /* } */" }' > "$dir/many.ax"
check_status 0 --check "$dir/many.ax" "$dir/empty.ax" "$dir/bom.ax"
# Construct a short input whose indentation expands to the exact limit.
# The first line costs 513, the close 2557, each body line 2050.
awk 'BEGIN {
    for (i=0; i<512; i++) printf "{"
    print ""
    for (i=0; i<1000; i++) print "x"
    for (i=0; i<512; i++) printf "}"
    print ""
    for (i=0; i<44081; i++) printf "a"
}' > "$dir/limit.ax"
"$compiler" fmt "$dir/limit.ax" > "$dir/full"
[[ $(wc -c < "$dir/full") -eq 2097152 ]]
{ printf '\357\273\277'; cat "$dir/limit.ax"; } > "$dir/large.ax"
check_status 1 "$dir/large.ax"
printf 'Formatted output exceeds 2 MiB\n' | cmp - "$dir/check"
printf x >> "$dir/limit.ax"
check_status 1 "$dir/limit.ax"
printf 'Formatted output exceeds 2 MiB\n' | cmp - "$dir/check"
count=0
if [[ -f "$root/compiler/test-sources.nul" ]]; then
    cp "$root/compiler/test-sources.nul" "$dir/manifest"
elif [[ -e "$root/.git" ]]; then
    git -C "$root" ls-files -z -- '*.ax' '*.axiom' '*.nao' '*.pseudo' > "$dir/manifest"
fi
if [[ -f "$dir/manifest" ]]; then
    files=()
    while IFS= read -r -d '' path; do
        case "/$path/" in
            *'/../'*|*'//'*) echo "Invalid source path" >&2; exit 1 ;;
        esac
        [[ -f "$root/$path" && ! -L "$root/$path" ]] || exit 1
        "$compiler" fmt < "$root/$path" > "$dir/actual"
        cmp "$root/$path" "$dir/actual"
        files+=("$root/$path")
        count=$((count + 1))
    done < "$dir/manifest"
    if (( count )); then
        check_status 0 --check "${files[@]}"
        [[ ! -s "$dir/check" ]]
    fi
fi
echo "Formatting, read-only comparisons and limits passed on $count tracked files."
