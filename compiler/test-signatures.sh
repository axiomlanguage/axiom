#!/usr/bin/env bash
# A signature file describes the same verified input as a listing.
# No listing is executed and the source program never runs.
set -euo pipefail
compiler=$1
dir=$(mktemp -d "$2/axiom-signatures.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
checks=0
invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
cat > "$dir/model.ax" <<'AX'
Pick = {go, stay}
Tag { text: Text }
mix: (Integer, Integer) -> Integer ! {} = {
    (a, b) => { if a < b { return b }; return a }
}
textual: Integer -> Text ! {} = { n => join("hello", "!") }
bundle: Text -> Tag ! {} = { name => Tag(text: name) }
make: Text -> List(Text) ! {} = { name => [name] }
points: Integer -> Grid(Integer) ! {} = { n => grid(1, 1, n) }
next: Integer -> Pick ! {} = { n => go }
main: Integer -> Integer ! {} = { n => mix(n, 0) }
AX
cat > "$dir/plain" <<'SIG'
AxiomFrames 1 1 1 1
370 2 301 0 0 0 2
373 1 336 0 0 0 1
375 1 368 -6 0 0 1
377 1 10336 0 0 0 1
378 1 20301 0 0 0 1
379 1 365 -1 0 0 1
302 1 301 0 0 0 1
SIG
cat > "$dir/project" <<'SIG'
AxiomFrames 1 1 1 1
375 2 301 0 0 0 2
379 1 336 0 0 0 1
382 1 372 -6 0 0 1
385 1 10336 0 0 0 1
387 1 20301 0 0 0 1
389 1 366 -1 0 0 1
302 1 301 0 0 0 1
SIG

pair() {
    local expected=$1
    shift
    invoke signatures "$@" > "$dir/table"
    cmp "$dir/$expected" "$dir/table"
    invoke compile "$@" > "$dir/code"
    awk 'NR > 1 { print "AxFn" $1 ":", $7 }' "$dir/table" > "$dir/expected"
    awk '
        /^AxFn[0-9]+:$/ { if (name) print name, n; name = $0; n = 0 }
        /^    ret$/ && name { n++ }
        END { if (name) print name, n }
    ' "$dir/code" | cmp - "$dir/expected"
    checks=$((checks + 1))
}
pair plain "$dir/model.ax"
# A UTF-8 signature arrow preserves frame slots and instruction selection.
sed 's/ -> /→/g' "$dir/model.ax" > "$dir/signs.ax"
invoke signatures < "$dir/signs.ax" | cmp - "$dir/plain"
invoke signatures < "$dir/model.ax" | cmp - "$dir/plain"
checks=$((checks + 1))
for t in x86_64-linux aarch64-linux x86_64-macos arm64-macos; do
    pair plain --target "$t" "$dir/model.ax"
    pair plain --target "$t" --units "$dir/model.ax"
    pair project --target "$t" --project "$dir" model.ax
    cp "$dir/code" "$dir/original"
    pair project --target "$t" --project "$dir" signs.ax
    cmp "$dir/original" "$dir/code"
done
printf 'main: Integer -> Integer ! {} = { n => n }\n' > "$dir/tiny.ax"
printf 'AxiomFrames 1 0 0 0\n302 1 301 0 0 0 1\n' > "$dir/tiny"
pair tiny "$dir/tiny.ax"
for body in 'answer: Integer = 3' \
    'main: Integer ← Integer ! {} = { n => n }' \
    'main: Integer ⇒ Integer ! {} = { n => n }' \
    'main: Integer → Integer ! {} = { n → n }' \
    'main: Integer -> Integer ! {} = { n => missing(n) }' \
    'main: Integer -> Integer ! {} = { n => "wrong" }' \
    'main: Integer -> Integer ! {} = { n => load(n) }'; do
    printf '%s\n' "$body" > "$dir/bad.ax"
    for action in compile signatures; do
        rc=0
        invoke "$action" "$dir/bad.ax" > "$dir/$action" || rc=$?
        [[ $rc == 1 && $(wc -l < "$dir/$action") -eq 1 ]]
    done
    cmp "$dir/compile" "$dir/signatures"
    checks=$((checks + 1))
done
echo "$checks signature checks passed"
