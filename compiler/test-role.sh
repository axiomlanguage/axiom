#!/usr/bin/env bash
# As in test-grid.sh, the compiler runs on the host. Only emitted programs
# run through AXIOM_RUNNER when cross-testing a target.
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
dir=$(mktemp -d "$3/axiom-roles.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom declaration roles for $platform in $dir"
checks=0

run_role() {
    "$compiler" check "$@" > "$dir/check" || { head -3 "$dir/check" >&2; exit 1; }
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output"
    printf 'ok\n' | cmp - "$dir/output"
    checks=$((checks + 1))
}

reject_role() {
    local reason=$1 status=0
    shift
    "$compiler" check "$@" > "$dir/check" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/check") -ne 1 ]] || ! grep -Fq "$reason" "$dir/check"; then
        echo "Expected $reason from $*" >&2
        head -3 "$dir/check" >&2
        exit 1
    fi
    status=0
    "$compiler" compile --target "$platform" "$@" > "$dir/reject" || status=$?
    if [[ $status != 1 ]] || ! cmp "$dir/check" "$dir/reject"; then
        echo "Expected the same rejection before assembly from $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

cat > "$dir/parts.ax" <<'AX'
Grid { columns: Integer }
List { item: Grid }
Process { code: Integer }
Destination
Page
Destination Terminal { Page = "$name" }
grid: Grid -> Integer ! {} = { item => item.columns }
AX
cat > "$dir/main.ax" <<'AX'
import { Grid, List, Process, Terminal, grid as area } from "./parts.ax"
import { Terminal as Console, Process as Args } from "axiom:effects"
Matrix = Grid(Integer)
Counts = List(Integer)
Section = List
Columns = Grid
Row { values: List(Integer), cell: Grid }
Input = Integer | Grid(Integer)
Output = regex"a" | List(Integer)
mix: (List, Grid(Integer), List(Integer)) -> Integer ! {} = {
    (box, cells, items) in (List, Grid(Integer), List(Integer)) => box.item.columns + cells[1, 0] + items(0)
}
main: Integer -> Integer ! {Console, Args} = {
    n => {
        let p: Process = Process(code: 7)
        let table: Columns = Grid(columns: 3)
        let box: Section = List(item: table)
        let cells: Grid(Integer) = grid(2, 1, 5)
        let sizes: List(Integer) = [8]
        let saved: Matrix = cells
        let counts: Counts = sizes
        let row: Row = Row(values: sizes, cell: table)
        let groups: List(Grid) = [row.cell]
        let a: Grid | Grid(Integer) = cells
        let b: List(Integer) | List = box
        if mix(box, saved, counts) != 16 or area(groups(0)) != 3 { return 1 }
        if p.code != 7 or argumentByte(1, 0) != -2 { return 2 }
        return line("ok")
    }
}
AX
run_role --project "$dir" main.ax
cat > "$dir/qualified.ax" <<'AX'
import * as C from "./parts.ax"
import * as Host from "axiom:effects"
main: Integer -> Integer ! {Host.Terminal, Host.Process} = {
    n => {
        let row: C.Grid = C.Grid(columns: 3)
        let list: C.List = C.List(item: row)
        let m: Grid(Integer) = grid(2, 1, 5)
        if C.grid(list.item) != 3 or m[0, 0] != 5 { return 1 }
        if argumentByte(1, 0) != -2 { return 2 }
        return line("ok")
    }
}
AX
run_role --project "$dir" qualified.ax
cat > "$dir/screen.ax" <<'AX'
import { Terminal, Page } from "./parts.ax"
Page Screen {}
AX
"$compiler" render --project "$dir" screen.ax --to parts.ax Terminal > "$dir/render"
printf 'Screen\n' | cmp - "$dir/render"
checks=$((checks + 1))

# A qualified or aliased effect reserves no bare spelling. A user
# function called grid shadows the primitive with its own exact arity.
cat > "$dir/local.ax" <<'AX'
import { Process as Args, Terminal as Console } from "axiom:effects"
import { Grid, grid } from "./parts.ax"
say: Integer -> Integer ! {Args, Console} = {
    n => { if argumentByte(1, 0) != -2 { return 1 }; return line("ok") }
}
Terminal { text: Text }
Process { code: Integer }
main: Integer -> Integer ! {Args, Console} = {
    n => {
        let p = Process(code: grid(Grid(columns: 4)))
        let t = Terminal(text: "sent")
        if p.code != 4 or t.text != "sent" { return 1 }
        return say(n)
    }
}
AX
run_role --project "$dir" local.ax
sed 's/grid(Grid(columns: 4))/width(grid(4, 1, 3))/' "$dir/local.ax" > "$dir/shadow.ax"
reject_role 'Incompatible' --project "$dir" shadow.ax

# Original single-source programs and explicit groups keep their
# intrinsic types. Only a project allocates fresh module identities.
cat > "$dir/plain.ax" <<'AX'
main: Integer -> Integer ! {Terminal, Storage} = {
    n => {
        let cells: Grid(Integer) = grid(2, 1, 4)
        let values: List(Integer) = [cells[0, 0]]
        store(0, values(0))
        if load(0) != 4 { return 1 }
        return line("ok")
    }
}
AX
run_role "$dir/plain.ax"
run_role --units "$dir/plain.ax"
printf 'Grid { size: Integer }\n' > "$dir/raw.ax"
cat "$dir/plain.ax" >> "$dir/raw.ax"
reject_role 'Expected a fresh identifier' "$dir/raw.ax"
reject_role 'Expected a fresh identifier' --units "$dir/raw.ax"

bad_role() {
    printf '%s\n%s\n' "$2" 'main: Integer -> Integer ! {} = { n => n }' > "$dir/bad.ax"
    reject_role "$1" --project "$dir" bad.ax
}
denied='Undeclared or repeated effect'
bad_role "$denied" 'import { Process } from "./parts.ax"
f: Integer -> Integer ! {Process} = { n => argumentByte(1, n) }'
bad_role "$denied" 'import { Terminal as Console } from "./parts.ax"
f: Integer -> Integer ! {Console} = { n => line("never") }'
bad_role "$denied" 'import * as C from "./parts.ax"
f: Integer -> Integer ! {C.Terminal} = { n => line("never") }'
bad_role "$denied" 'f: Integer -> Integer ! {Process} = { n => n }
Process { code: Integer }'
bad_role "$denied" 'f: Integer -> Integer ! {Terminal} = { n => n }
Destination
Page
Destination Terminal { Page = "$name" }'
bad_role "$denied" 'Destination
Page
Destination Process { Page = "$name" }
f: Integer -> Integer ! {Process} = { n => n }'
bad_role "$denied" 'Terminal { text: Text }
f: Integer -> Integer ! {Terminal} = { n => n }'
bad_role "$denied" 'Files { bytes: Natural }
f: Integer -> Integer ! {Files} = { n => n }'
bad_role 'Duplicate' 'import { Terminal } from "axiom:effects"
Terminal { text: Text }'
bad_role 'Expected a fresh identifier' 'Storage { word: Integer }'
bad_role 'Expected a fresh identifier' 'Grid: Integer = 1'
bad_role 'Expected a fresh identifier' 'List = Integer'
bad_role 'Expected a fresh identifier' 'namespace UI { Grid { columns: Integer } }'
bad_role 'Incompatible' 'import { Grid } from "./parts.ax"
f: Grid -> Grid(Integer) ! {} = { item => item }'
bad_role 'Incompatible' 'import { List } from "./parts.ax"
f: List(Integer) -> List ! {} = { items => items }'
# Check the unmodified setup specification, then run its pure core with
# the library's original Mark type. No installation operation is linked.
repo=$(cd "$(dirname "$0")/.." && pwd)
setup=crates/axiom-cli/src/setup.spec.axiom
"$compiler" check --project "$repo" "$setup" > "$dir/spec"
grep -Fq "$setup open function installSkill" "$dir/spec"
grep -Fq "$setup open function remove" "$dir/spec"
checks=$((checks + 1))
{
    grep '^Mark = ' "$repo/lib/terminal.axiom"
    awk '/^Key = / { printbody=1 } /^Next = / { exit } printbody { print }' "$repo/$setup"
    cat <<'AX'
decide: Press -> Integer ! {} = {
    item => match press(item): Choice | {go, stop} {
        go => 1
        stop => 2
        choice in Choice => {
            if picked(Pick(choice: choice, part: skill)) == yes { return 3 }
            return 4
        }
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        let machine = [Part(id: command, mark: fixed), Part(id: skill, mark: off), Part(id: app, mark: missing)]
        let c = Choice(screen: "choose", parts: machine, here: first(machine))
        if key("\u001B[A") != up or key("\u001B[B") != down { return 1 }
        if key("\u0003") != quit or key("\u0004") != quit { return 2 }
        if key("a") != all or key("_") != other { return 3 }
        if decide(Press(choice: c, key: key("q"))) != 2 { return 4 }
        if decide(Press(choice: c, key: key("\u000D"))) != 1 { return 5 }
        if decide(Press(choice: c, key: key(" "))) != 3 { return 6 }
        if decide(Press(choice: c, key: key("a"))) != 3 { return 7 }
        if decide(Press(choice: c, key: key("j"))) != 4 { return 8 }
        if picked(Pick(choice: c, part: skill)) != no { return 9 }
        return line("ok")
    }
}
AX
} > "$dir/keys.ax"
run_role "$dir/keys.ax"
run_role --project "$dir" keys.ax

# Private labels with overlapping spelling, different ordinals and
# different payload shapes. Local names keep priority over primitives.
cat > "$dir/private.ax" <<'AX'
exitValue: Integer -> Integer | {go, stop} ! {} = { n => stop }
small: Integer -> Text | {stop} ! {} = { n => stop }
classify: Text | {stop} -> Integer ! {} = { stop => 7 t in Text => count(t) }
read: Integer | {go, stop} -> Integer ! {} = { go => 0 stop => 35 n in Integer => n }
Local { name: Text }
Outer { inner: Local }
copy: Local -> Outer ! {} = { r in Local => { return Outer { inner = Local { name = r.name } } } }
main: Integer -> Integer ! {Terminal} = {
    n => {
        let machine = read(exitValue(n))
        let load = classify(small(n))
        if machine + load != 42 { return 1 }
        if copy(Local(name: "ok")).inner.name != "ok" { return 2 }
        return line("ok")
    }
}
AX
run_role "$dir/private.ax"
run_role --project "$dir" private.ax
bad_role 'Expected a fresh identifier' 'U = Text | {stop, stop}'
bad_role 'Incompatible' 'U = Text | {stop}
f: Integer -> U ! {} = { n => { let stop = n; return stop } }'
bad_role 'Incompatible' 'f: Integer -> Integer ! {} = { n => { let load = 42; return load(n) } }'
echo "Passed $checks declaration role checks."
