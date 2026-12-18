#!/usr/bin/env bash
# Same compiler, target, disk scratch, CC and AXIOM_RUNNER as test-grid.sh.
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
dir=$(mktemp -d "$3/axiom-choices.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom choice labels for $platform in $dir"
checks=0

run_choices() {
    local expected=$1 status=0
    shift
    "$compiler" check "$@" > "$dir/check" || { head -3 "$dir/check" >&2; exit 1; }
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || status=$?
    if [[ $status != "$expected" || -s "$dir/output" ]]; then
        echo "Expected silent exit $expected, got $status from $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_choices() {
    local status=0
    "$compiler" check "$@" > "$dir/check" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/check") -ne 1 ]] ||
        ! grep -Eq 'axiomc [0-9]+:[0-9]+  .+' "$dir/check"; then
        echo "Expected one diagnostic from $*, got status $status" >&2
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

# Keep the actual declarations and defaults. In particular, none is
# ordinal 2 in Pressed but ordinal 0 in Role. The typed AST must select
# the right set even when the caller has no other use of that spelling.
awk '
    /^(Shown|Pressed|Role) = / { print; choices++ }
    /^(Toggle|Spot) \{/ { body = 1; records++ }
    body { print }
    /^}/ { body = 0 }
    END { if (choices != 3 || records != 2) exit 1 }
' "$root/web/parts.axiom" > "$dir/parts.ax"
cp "$dir/parts.ax" "$dir/demo.ax"
cat >> "$dir/demo.ax" <<'AX'
Visible = Shown
Priority = {none, no, status, yes}
on: Visible = yes
waiting: Pressed = none
silent: Role = none
Toggle start { label = "menu", pressed = none }
Spot end { role = none }
shownCode: Shown -> Integer ! {} = { yes => 1 no => 2 }
buttonCode: Pressed -> Integer ! {} = { none => 3 no => 4 yes => 5 }
roleCode: Role -> Integer ! {} = { status => 6 none => 7 }
priorityCode: Priority -> Integer ! {} = { yes => 8 no => 9 none => 10 status => 11 }
pick: Bool -> Pressed ! {} = { true => yes false => none }
compare: Pressed -> Bool ! {} = { state => none == state }
constant: Integer -> Integer ! {} = {
    n => match none: Role { none => 3 status => 4 }
}
main: Integer -> Integer ! {} = {
    n => {
        let visible: Visible = (yes)
        var state: Pressed = (none)
        if visible != on or state != waiting or none != silent { return 1 }
        if not compare(state) or compare(pick(true)) { return 2 }
        state = no
        if state != no or no != state or yes == state { return 3 }
        let states: List(Pressed) = [none, yes, no, pick(false)]
        if states(0) != waiting or states(1) != yes or states(2) != no { return 4 }
        let menu = Toggle(label: "menu")
        let slot = Spot()
        let next = Toggle(label: "next", shown: no, pressed: yes)
        if menu.pressed != none or menu.shown != yes or next.pressed != yes { return 5 }
        if next.shown != no or slot.role != none or slot.shown != yes { return 6 }
        if start.pressed != menu.pressed or end.role != silent { return 7 }
        if shownCode(no) != 2 or buttonCode(none) != 3 or roleCode(none) != 7 { return 8 }
        if priorityCode(yes) != 8 or priorityCode(none) != 10 or constant(0) != 3 { return 9 }
        return 42
    }
}
AX
run_choices 42 "$dir/demo.ax"
run_choices 42 --project "$dir" demo.ax
run_choices 42 --units "$dir/demo.ax"

# Project aliases and explicit qualifiers select a spelling in the
# declaring module. Another module may independently use the same name.
cat > "$dir/other.ax" <<'AX'
State = {none, yes}
score: State -> Integer ! {} = { none => 10 yes => 30 }
AX
cat > "$dir/use.ax" <<'AX'
import { Shown, Role, Pressed, yes as active, none as absent } from "./parts.ax"
import * as P from "./parts.ax"
import * as Other from "./other.ax"
initial: Role = absent
notice: Pressed = P.none
score: Role -> Integer ! {} = { P.none => 12 P.status => 3 }
main: Integer -> Integer ! {} = {
    n => {
        let first: Shown = active
        let second: Pressed = active
        if first != P.yes or second != P.yes or notice != absent { return 1 }
        if initial != P.none or score(absent) != 12 { return 2 }
        return Other.score(Other.yes) + score(P.none)
    }
}
AX
run_choices 42 --project "$dir" use.ax

# Shadowing is lexical. A function parameter and a same-named local
# still take precedence over the member group in value position.
cat > "$dir/nested.ax" <<'AX'
State = {none, ready}
namespace Panel {
    Shown = {yes, no}
    Pressed = {no, none, yes}
    Role = {none, status}
    role: Role = none
    score: Pressed -> Integer ! {} = { none => 31 yes => 2 no => 1 }
    take: Integer -> Integer ! {} = { none => none }
    local: Integer -> Integer ! {} = {
        n => {
            let yes = n + 1
            return take(yes)
        }
    }
}
main: Integer -> Integer ! {} = {
    n => {
        let outside = none
        if outside != none or Panel.role != Panel.none { return 1 }
        return Panel.score(Panel.none) + Panel.local(10)
    }
}
AX
run_choices 42 "$dir/nested.ax"
run_choices 42 --project "$dir" nested.ax

bad_body() {
    cp "$dir/parts.ax" "$dir/bad.ax"
    printf 'main: Integer -> Integer ! {} = { n => { %s } }\n' "$1" >> "$dir/bad.ax"
    reject_choices "$dir/bad.ax"
    reject_choices --project "$dir" bad.ax
}
bad_declaration() {
    printf '%s\nmain: Integer -> Integer ! {} = { n => 0 }\n' "$1" > "$dir/bad.ax"
    reject_choices "$dir/bad.ax"
    reject_choices --project "$dir" bad.ax
}

bad_body 'let x = none; return 0'
bad_body 'if yes == no { return 1 }; return 0'
bad_body 'let x: Shown = none; return 0'
bad_body 'let x: Role = yes; return 0'
bad_body 'let x: Shown = yes; let y: Pressed = x; return 0'
bad_body 'let x: Role = none; if x == yes { return 1 }; return 0'
bad_body 'let x: Shown = no; if none == x { return 1 }; return 0'
bad_body 'let none = 3; let x: Role = none; return 0'
bad_body 'let x = Spot(role: yes); return 0'
bad_body 'return yes'
bad_declaration 'A = {a, b}; B = {b, a, b}'
bad_declaration 'A = {a, a}'
bad_declaration 'A = {x}; B = {x}; x: Integer = 1'
bad_declaration 'x: Integer = 1; A = {x}'
bad_declaration 'A = {x}; B = Integer | {x}'
bad_declaration 'A = Integer | {x}; B = {x}'
bad_declaration 'A = {a, b}; B = {b, a}; C = {c}; wrong: C = a'
bad_declaration 'A = {a, b}; B = {b, a}; wrong: B -> Integer ! {} = { b => 1 b => 2 }'
bad_declaration 'A = {a, b}; B = {b, a}; wrong: B -> Integer ! {} = { a => 2 }'
bad_declaration 'A = {a, b}; B = {b, a}; bad: {a, b} -> Integer ! {} = { n => 1 }'
cat > "$dir/wrong.ax" <<'AX'
import * as P from "./parts.ax"
import * as Other from "./other.ax"
bad: P.Role = Other.none
main: Integer -> Integer ! {} = { n => n }
AX
reject_choices --project "$dir" wrong.ax
cat > "$dir/conflict.ax" <<'AX'
import { none } from "./parts.ax"
Third = {none}
main: Integer -> Integer ! {} = { n => n }
AX
reject_choices --project "$dir" conflict.ax
reject_choices --units "$dir/parts.ax" "$dir/other.ax"
echo "$checks choice label checks passed on $platform"
