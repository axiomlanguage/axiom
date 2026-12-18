#!/usr/bin/env bash
# Exercise explicitly supplied source units. These checks never resolve an
# import into a path. The complete compiler is itself an ordered unit group.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-units.XXXXXXXX")
export TMPDIR="$dir"
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
cat > "$dir/math.ax" <<'AX'
Amount = 0..255
double: Amount -> Integer ! {} = { value => value * 2 }
AX
cat > "$dir/program.ax" <<'AX'
import { double, Amount } from "./math.ax"
import { Terminal } from "axiom:effects"
main: Integer -> Integer ! {Terminal} = {
    x => {
        let a: Amount = 21
        decimal(double(a))
        return 0
    }
}
AX
"$compiler" check --units "$dir/math.ax" "$dir/program.ax" > "$dir/check"
grep -qx 'Native contracts and bodies checked.' "$dir/check"
"$compiler" compile --target "$platform" --units "$dir/math.ax" "$dir/program.ax" > "$dir/out.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/out.s" -o "$dir/out"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/out" > "$dir/result"
printf 42 | cmp - "$dir/result"

reject() {
    local status=0
    "$compiler" compile --units "$@" > "$dir/rejected" || status=$?
    [[ $status == 1 ]]
    [[ $(wc -l < "$dir/rejected") -eq 1 ]]
    grep -Eq '^unit [0-9]+ axiomc ' "$dir/rejected"
}
"$compiler" check --units "$dir/math.ax" | grep -Fxq 'Native library contracts and bodies checked.'
reject "$dir/math.ax"
# None of these imports may use the operating system to find a file.
reject "$dir/program.ax"
reject "$dir/program.ax" "$dir/math.ax"
cp "$dir/math.ax" "$dir/other.ax"
reject "$dir/other.ax" "$dir/program.ax"
sed 's/{ double, Amount }/{ nope }/' "$dir/program.ax" > "$dir/missing.ax"
reject "$dir/math.ax" "$dir/missing.ax"
reject "$dir/math.ax" "$dir/math.ax" "$dir/program.ax"
mkdir "$dir/alternate"
: > "$dir/alternate/math.ax"
reject "$dir/math.ax" "$dir/alternate/math.ax" "$dir/program.ax"
printf '/*' > "$dir/start.ax"
printf '*/\n' > "$dir/end.ax"
reject "$dir/start.ax" "$dir/end.ax" "$dir/math.ax" "$dir/program.ax"
printf 'unclosed: Integer -> Integer ! {} = { x => x' > "$dir/start.ax"
printf '}\n' > "$dir/end.ax"
reject "$dir/start.ax" "$dir/end.ax" "$dir/math.ax" "$dir/program.ax"
printf 'broken: Integer -> Integer ! {} = { x => missing }\n' > "$dir/broken.ax"
reject "$dir/broken.ax" "$dir/math.ax" "$dir/program.ax"
grep -q '^unit 1 axiomc 1:' "$dir/rejected"
# A forward import of a function is checked after signature collection.
# Forward data imports above still fail. A self import is never needed.
cat > "$dir/left.ax" <<'AX'
import { right } from "./right.ax"
left: Integer -> Integer ! {} = { n => { if n == 0 { return 5 } return right(n - 1) } }
main: Integer -> Integer ! {} = { x => left(5) }
AX
cat > "$dir/right.ax" <<'AX'
import { left } from "./left.ax"
right: Integer -> Integer ! {} = { n => { if n == 0 { return 6 } return left(n - 1) } }
AX
"$compiler" compile --target "$platform" --units "$dir/left.ax" "$dir/right.ax" > "$dir/cycle.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/cycle.s" -o "$dir/cycle"
code=0
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/cycle" || code=$?
[[ $code == 6 ]]
sed 's|./right.ax|./left.ax|' "$dir/left.ax" > "$dir/mismatch.ax"
reject "$dir/mismatch.ax" "$dir/right.ax"
printf 'import { same } from "./same.ax"\nsame: Integer -> Integer ! {} = { n => n }\nmain: Integer -> Integer ! {} = { n => n }\n' > "$dir/same.ax"
reject "$dir/same.ax"
echo "16 compilation unit checks passed for target $target"
