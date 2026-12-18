#!/usr/bin/env bash
# Compare direct images with an independent run of the host assembly.
# Select a cross runner for each foreign ABI, e.g. a qemu-aarch64 wrapper.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 native-axiomc x86_64|aarch64 scratch-directory" >&2
    exit 2
fi
compiler=$1
cpu=$2
case "$cpu" in x86_64|aarch64) ;; *) exit 2 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "$3/axiom-elf.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
export LC_ALL=C
run() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$@"
}
build() {
    local name=$1
    shift
    "$compiler" compile "$@" > "$dir/$name.s"
    "${CC:-cc}" "$dir/$name.s" -o "$dir/$name.reference"
    "$compiler" compile --target "$cpu-linux-elf" "$@" > "$dir/$name"
    printf '\177ELF\002\001\001' | cmp - <(head -c7 "$dir/$name")
    chmod +x "$dir/$name"
}
checks=0
compare() {
    local name=$1 input=$2 wanted=$3 ref=0 actual=0
    shift 3
    printf '%s' "$input" > "$dir/input"
    ${AXIOM_REFERENCE_RUNNER:+"$AXIOM_REFERENCE_RUNNER"} "$dir/$name.reference" "$@" < "$dir/input" > "$dir/stdout" 2> "$dir/stderr" || ref=$?
    run "$dir/$name" "$@" < "$dir/input" > "$dir/result" 2> "$dir/error" || actual=$?
    if [[ $ref != "$wanted" || $actual != "$wanted" ]]; then
        echo "$name($input) expected $wanted, assembly gave $ref, direct $actual" >&2
        head -c 200 "$dir/error" >&2
        exit 1
    fi
    cmp "$dir/stdout" "$dir/result"
    cmp "$dir/stderr" "$dir/error"
    checks=$((checks + 1))
}
# Both backends must also match the same Axiom cases as WebAssembly.
build conformance "$here/conformance.ax"
compare conformance '' 0
cp "$dir/result" "$dir/cases"
mkdir -p "$dir/work/d"
printf QRS > "$dir/work/a"
touch "$dir/work/d/z"
count=0
while IFS='|' read -r -d '' program input status output; do
    case "$program" in
        names|artifact|notation|planning|selection|arithmetic|arena|workspace-io|progression|frame|storage|extended) ;;
        *) echo "Unknown test program $program" >&2; exit 1 ;;
    esac
    if [[ ! -x "$dir/$program" ]]; then
        build "$program" --project "$here/.." "compiler/$program-sample.ax"
    fi
    if [[ "$program" == workspace-io ]]; then
        (cd "$dir/work" && compare "$program" "$input" "$status" .)
        checks=$((checks + 1))
    else
        compare "$program" "$input" "$status"
    fi
    printf '%s' "$output" | cmp - "$dir/result"
    count=$((count + 1))
done < "$dir/cases"
[[ $count == 54 ]]
build rounding "$here/rounding.ax"
compare rounding '' 0
printf '16 16 24 56 \n24 25\n' | cmp - "$dir/result"
build membership "$here/elf/membership.ax"
compare membership 3ZA 0
compare membership 5ZA 5
compare membership 3ZZ 6
build identity "$here/list-identity.ax"
compare identity '' 0
build lists "$here/elf/lists.ax"
compare lists X 0
for mode in A B C D E; do compare lists "$mode" 70; done
build labels --project "$here" text-sample.ax
compare labels '' 0
build lifetime "$here/lifetime-sample.ax"
compare lifetime '' 0
printf 'first reading\n10000800000\n' | cmp - "$dir/result"
build iterations "$here/lifetime-loop.ax"
compare iterations 1 0
printf '504904750\n' | cmp - "$dir/result"
compare iterations 2 0
printf '504936528\n' | cmp - "$dir/result"
compare iterations 3 0
printf '5000250000\n' | cmp - "$dir/result"
compare iterations 4 0
printf '5000250000\n' | cmp - "$dir/result"
build nested "$here/elf/loop.ax"
compare nested 1 0
printf 'old\n' | cmp - "$dir/result"
compare nested 2 0
printf 'kept\n' | cmp - "$dir/result"
compare nested 3 70
[[ ! -s "$dir/result" ]]
build probe "$here/elf/probe.ax"
compare probe 0 0 x
printf 'Grüße\n0.33333333333333331\n' | cmp - "$dir/result"
for i in 1 2 3 4 5 6 7 8; do
    compare probe "$i" 70
    [[ ! -s "$dir/result" ]]
done
compare probe 9 23
printf A > "$dir/x"
printf B > "$dir/y"
compare probe : 0 "$dir" "$dir/y"
printf AB | cmp - "$dir/result"
compare probe ';' 66 "$dir/missing"
# The ordinary store has half as many bytes. The last accessible
# index on one image is invalid on the other.
sed -e '/^effect ExtendedStorage$/d' -e 's/, ExtendedStorage}/}/' "$here/elf/probe.ax" > "$dir/small.ax"
build small "$dir/small.ax"
compare small 0 70 x
# A rejected input may contain a diagnostic only, never a partial ELF.
status=0
printf 'main: Integer -> Integer ! {} = { n => missing(n) }\n' |
    "$compiler" compile --target "$cpu-linux-elf" > "$dir/refused" || status=$?
[[ $status == 1 && $(wc -l < "$dir/refused") -eq 1 ]]
grep -q '^axiomc ' "$dir/refused"
echo "$checks ELF executions matched host assembly on $cpu. Invalid input was rejected before emission."
