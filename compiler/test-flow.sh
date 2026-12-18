#!/usr/bin/env bash
# The fixture uses a local initialized before a loop, branch joins,
# recursion and a nested call. The source program is never run.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-flow.XXXXXXXX")
export TMPDIR="$dir"
invoke() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@"
}
cat > "$dir/model.ax" <<'AX'
less: (Integer, Integer) -> Integer ! {} = {
    (a,b) => {
        var x = a
        while x < b { x = x + 1 }
        return x
    }
}
loop: Integer -> Integer ! {} = {
    n => {
        if n > 0 { return loop(n - 1) }
        return n
    }
}
main: Integer -> Integer ! {} = { n => less(n, loop(n)) }
AX
invoke flow "$dir/model.ax" > "$dir/model.flow"
invoke flow < "$dir/model.ax" | cmp - "$dir/model.flow"
for target in x86_64-linux aarch64-linux x86_64-macos arm64-macos; do
    invoke flow --target "$target" "$dir/model.ax" | cmp - "$dir/model.flow"
    invoke flow --target "$target" --units "$dir/model.ax" | cmp - "$dir/model.flow"
    invoke flow --target "$target" --project "$dir" model.ax > "$dir/$target.flow"
done
for program in 'a: Integer = 1' 'main: Integer -> Integer ! {} = { n => missing(n) }' \
    'main: Integer -> Integer ! {} = { n => load(n) }'; do
    printf '%s\n' "$program" > "$dir/bad.ax"
    for action in compile flow; do
        code=0
        invoke "$action" "$dir/bad.ax" > "$dir/$action" || code=$?
        [[ $code == 1 && $(wc -l < "$dir/$action") -eq 1 ]]
    done
    cmp "$dir/compile" "$dir/flow"
done
echo "Flow projection and error checks passed. Fixture in $dir"
