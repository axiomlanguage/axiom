#!/usr/bin/env bash
# Same compiler, target, disk scratch and runner as test-named-records.sh.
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
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-targets.XXXXXXXX")
export TMPDIR="$dir"
echo "Target states on $platform in $dir"
checks=0
open_target() {
    local file=$1 target=$2
    shift 2
    "$compiler" check --project "$@" > "$dir/result" || { head -3 "$dir/result" >&2; exit 1; }
    printf '%s open target %s\nNative declarations checked with 1 open.\n' "$file" "$target" | cmp - "$dir/result"
    checks=$((checks + 1))
}
reject() {
    local status=0
    "$compiler" check "$@" > "$dir/check" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/check") -ne 1 ]] ||
        ! grep -Eq 'axiomc [0-9]+:[0-9]+  .+' "$dir/check"; then
        echo "Expected one diagnostic from $*" >&2
        head -3 "$dir/check" >&2
        exit 1
    fi
    status=0
    "$compiler" compile --target "$platform" "$@" > "$dir/reject" || status=$?
    if [[ $status != 1 ]] || ! cmp "$dir/check" "$dir/reject"; then
        echo "Expected rejection before assembly for $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

open_target examples/targets.axiom Shipped "$repo" examples/targets.axiom
cat > "$dir/model.ax" <<'AX'
Shade = {black, white}
Point { x: Integer }
Plan { code: Natural, label: Text, point: Point, shade: Shade = white }
Point origin { x = 9 }
AX
cat > "$dir/states.ax" <<'AX'
import * as M from "./model.ax"
import { Plan as Stage, origin } from "./model.ax"
now Stage { code = 5, label = "now", point = origin }
target M.Plan Next {
    code = 7
    Stage Start {
        uses Finish
        point = origin
    }
    M.Plan Finish {
        label = "next"
        Stage Last { shade = black }
    }
}
target Stage Full { code = 28, label = "done", point = M.origin }
target M.Point One { x = 1 } target M.Point Two { x = 2 }
AX
cat > "$dir/main.ax" <<'AX'
import { now, Full, Next, One, Two } from "./states.ax"
import { white } from "./model.ax"
main: Integer -> Integer ! {} = {
    n => {
        if Full.shade != white or Full.label != "done" { return 1 }
        if One.x != 1 or Two.x != 2 { return 2 }
        return now.code + Full.code + Full.point.x
    }
}
AX
open_target states.ax Next "$dir" main.ax
"$compiler" compile --target "$platform" --project "$dir" main.ax > "$dir/code.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
status=0
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/out" || status=$?
[[ $status == 42 && ! -s "$dir/out" ]]
checks=$((checks + 1))

# A partial target has an owner and type but no executable payload,
# including for a field it supplied or a field with a default.
for body in 'return Next.code' 'return count(Next.label)' 'return Next.point.x' \
    'return Next.Start.point.x' 'let s = Next.shade; return n' \
    'let p: Plan = Next; return n' 'return read(Next)'; do
    cat > "$dir/bad.ax" <<AX
import { Plan } from "./model.ax"
import { Next } from "./states.ax"
read: Plan -> Integer ! {} = { p => p.code }
main: Integer -> Integer ! {} = { n => { $body } }
AX
    reject --project "$dir" bad.ax
done
cat > "$dir/bad.ax" <<'AX'
import { Plan } from "./model.ax"
import { Next } from "./states.ax"
copy: Plan = -> Next
main: Integer -> Integer ! {} = { n => n }
AX
reject --project "$dir" bad.ax

bad_target() {
    cat > "$dir/bad.ax" <<AX
import { Plan, Point, Shade, origin } from "./model.ax"
Twin { code: Natural, label: Text, point: Point, shade: Shade = white }
$1
main: Integer -> Integer ! {} = { n => n }
AX
    reject --project "$dir" bad.ax
}
bad_target 'Plan ordinary { code = 1 }'
bad_target 'now Plan { code = 1 }'
bad_target 'target Plan { code = 1 }'
bad_target 'target Plan A { missing = 1 }'
bad_target 'target Plan A { code = 1, code = 2 }'
bad_target 'target Plan A { Plan Part { code = -1 } }'
bad_target 'target Plan A { Plan Part { shade = wrong } }'
bad_target 'target Plan A { Plan Part { point = 0 } }'
bad_target 'target Plan A { Plan Part { label = get(0) } }'
bad_target 'target Plan A { Plan Part { code = 4, code = 5 } }'
bad_target 'target Plan A { Plan Part { unknown = 1 } }'
bad_target 'target Plan A { Twin Part { code = 1 } }'
bad_target 'target Plan A { Plan Part {}, Plan Part {} }'
bad_target 'target Plan A { Plan Part { uses Part } }'
bad_target 'target Plan A { Plan Part { uses Missing } }'
bad_target 'target Plan A { Plan Part { uses origin } }'
bad_target 'target Plan A { Plan Part { uses Other.Child }, Plan Other { Plan Child {} } }'
bad_target 'target Plan A { Plan Part { uses X }, Plan X { label = 7 } }'
bad_target 'target Plan A { now Plan { code = 7 } }'

# The dependency graph is data. Checking mutual references does not
# execute either part. The existing deltas reader reports both waiting.
cat > "$dir/cycle.ax" <<'AX'
State { point: Natural, x: Text }
target State Cycle {
    State Left {
        uses Cycle.Right
        point = 1
    }
    State Right {
        uses Left
        point = 2
    }
}
AX
open_target cycle.ax Cycle "$dir" cycle.ax
"$compiler" deltas "$dir/cycle.ax" > "$dir/deltas"
cat <<'OUT' | cmp - "$dir/deltas"
later  Cycle (State)
  later  Left, after Cycle.Right
           point: ? -> 1
  later  Right, after Left
           point: ? -> 2
OUT
checks=$((checks + 1))

# Only the project mode has the checked declaration rows.
reject "$dir/cycle.ax"
reject --units "$dir/cycle.ax"
for depth in 16 17; do
    awk -v n="$depth" 'BEGIN {
        print "State { x: Integer, y: Integer }"
        print "target State End {"
        for (i = 0; i < n; i++) print "    State level" i " {"
        print "    x = 1"
        for (i = 0; i <= n; i++) print "}"
    }' > "$dir/depth.ax"
    if [[ $depth == 16 ]]; then
        open_target depth.ax End "$dir" depth.ax
    else
        reject --project "$dir" depth.ax
        grep -Fq 'limit exceeded' "$dir/check"
    fi
done
echo "Passed $checks target-state checks."
