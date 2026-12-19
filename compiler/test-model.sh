#!/usr/bin/env bash
# Exercise the actual decisions of the problem-model skill. The harness
# supplies no implementation of its open questions.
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
dir=$(mktemp -d "$3/axiom-model.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom problem model for $platform in $dir"
checks=0

run_model() {
    local status=0
    "$compiler" check "$@" > "$dir/check" || { head -3 "$dir/check" >&2; exit 1; }
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || status=$?
    if [[ $status != 42 || -s "$dir/output" ]]; then
        echo "Expected silent exit 42, got $status from $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_model() {
    local detail=$1 status=0
    shift
    "$compiler" check "$@" > "$dir/check" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/check") -ne 1 ]] ||
        ! grep -Eq 'axiomc [0-9]+:[0-9]+  .+' "$dir/check" ||
        ! grep -Fq -- "$detail" "$dir/check"; then
        echo "Expected one diagnostic containing '$detail' from $*, got $status" >&2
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

# Built-in spellings in an expected set never grant an effect. The
# host operation is selected by a call, even with the same result label.
cat > "$dir/roles.ax" <<'AX'
Action = {get, put, load, store, stop, decimal, out, line, byteAt, quotient}
Layout = {line, box}
fetch: Bool -> Action ! {} = { true => line false => load }
shape: Layout -> Integer ! {} = { line => 21 box => 0 }
main: Integer -> Integer ! {Storage} = {
    n => {
        if fetch(true) != line or fetch(false) != load { return 1 }
        if store(n, 21) != 0 { return 2 }
        return shape(line) + load(n)
    }
}
AX
run_model "$dir/roles.ax"
run_model --project "$dir" roles.ax
sed 's/! {Storage}/! {}/' "$dir/roles.ax" > "$dir/no-storage.ax"
reject_model 'Undeclared or repeated effect' "$dir/no-storage.ax"
sed 's/return shape(line) + load(n)/return line("not permitted")/' "$dir/roles.ax" > "$dir/no-line.ax"
reject_model 'Undeclared or repeated effect' --project "$dir" no-line.ax

# Keep the oracle independent of the source. A failing exit code from
# 1 through 36 identifies the row in the original six decision tables.
model=skills/problem-model/model.axiom
mkdir -p "$dir/skills/problem-model"
cp "$root/$model" "$dir/$model"
cat > "$dir/driver.ax" <<'AX'
import * as P from "./skills/problem-model/model.axiom"
main: Integer -> Integer ! {Terminal} = {
    n => {
        if P.sourceStep(P.have) != P.use { return 1 }
        if P.sourceStep(P.lookUp) != get { return 2 }
        if P.sourceStep(P.decision) != P.askOnce { return 3 }
        if P.sourceStep(P.hand) != P.requestHand { return 4 }
        if P.sourceStep(P.estimate) != P.bound { return 5 }
        if P.sourceStep(P.later) != P.measureFirst { return 6 }
        if P.sourceStep(P.ruled) != P.openRule { return 7 }
        if P.sourceStep(P.never) != P.showVariants { return 8 }
        if P.limitStep(P.tried) != P.say { return 9 }
        if P.limitStep(P.ruleRead) != P.say { return 10 }
        if P.limitStep(P.recalled) != P.checkFirst { return 11 }
        if P.ruleStep(P.ownWords, P.holds) != P.follow { return 12 }
        if P.ruleStep(P.bareYes, P.holds) != P.followAndName { return 13 }
        if P.ruleStep(P.secondHand, P.holds) != P.followAndName { return 14 }
        if P.ruleStep(P.agentWritten, P.holds) != P.followAndName { return 15 }
        if P.ruleStep(P.ownWords, P.contradicted) != P.putOnce { return 16 }
        if P.ruleStep(P.bareYes, P.contradicted) != P.putOnce { return 17 }
        if P.ruleStep(P.secondHand, P.contradicted) != P.putOnce { return 18 }
        if P.ruleStep(P.agentWritten, P.contradicted) != P.putOnce { return 19 }
        if P.deliveryStep(P.met) != P.showWhere { return 20 }
        if P.deliveryStep(P.partly) != P.sayWhatLacks { return 21 }
        if P.deliveryStep(P.open) != P.takeNextStep { return 22 }
        if P.deliveryStep(P.dropped) != P.sayWhoDropped { return 23 }
        if P.afterCheck(P.none) != P.goOn { return 24 }
        if P.afterCheck(P.exceptions) != P.diagnose { return 25 }
        if P.afterCheck(P.repetition) != P.diagnose { return 26 }
        if P.afterCheck(P.stagnation) != P.diagnose { return 27 }
        if P.afterCheck(P.limit) != P.diagnose { return 28 }
        if P.afterCheck(P.conflict) != P.diagnose { return 29 }
        if P.afterCheck(P.unobserved) != P.diagnose { return 30 }
        if P.afterCheck(P.mismatch) != P.diagnose { return 31 }
        if P.nextStep(P.reached) != P.emit { return 32 }
        if P.nextStep(P.stepLeft) != P.act { return 33 }
        if P.nextStep(P.failedAgain) != P.checkApproach { return 34 }
        if P.nextStep(P.missing) != P.blocked { return 35 }
        if P.nextStep(P.effortUsed) != P.partial { return 36 }
        if get(0) != -1 { return 37 }
        return 42
    }
}
AX
run_model --project "$dir" driver.ax
for open in reach basis origin age roadmap delivery; do
    grep -Fxq "$model open function $open" "$dir/check"
done
cmp "$root/$model" "$dir/$model"
sed 's/! {Terminal}/! {}/' "$dir/driver.ax" > "$dir/no-terminal.ax"
reject_model 'Undeclared or repeated effect' --project "$dir" no-terminal.ax

# Only a complete tuple of matching labels becomes a pattern. An explicit
# binder may shadow its own labels, and one nonmember keeps the whole
# unannotated tuple a binder.
cat > "$dir/parameters.ax" <<'AX'
A = {on, off}
B = {left, right}
explicit: (A, B) -> B ! {} = { (on, left) in (A, B) => left }
partial: (A, B) -> B ! {} = { (on, other) => other }
unrelated: (A, B) -> A ! {} = { (left, on) => left }
main: Integer -> Integer ! {} = {
    n => {
        if explicit(off, right) != right { return 1 }
        if partial(off, right) != right { return 2 }
        if unrelated(on, left) != on { return 3 }
        return 42
    }
}
AX
run_model "$dir/parameters.ax"
run_model --project "$dir" parameters.ax

# Resolve identical spellings against different sets and different
# ordinals. A call split after the callee is not a new tuple case.
cat > "$dir/domains.ax" <<'AX'
Switch = {on, off}
Lamp = {off, on}
AX
cat > "$dir/aliases.ax" <<'AX'
import { Switch, Lamp, on as yes, off as no } from "./domains.ax"
import * as D from "./domains.ax"
one: (Switch, Lamp) -> Integer ! {} = { (x, y) => 1 }
rank: (Switch, Lamp) -> Integer ! {} = {
    (yes, D.on) => one
        (yes, no)
    (D.on, no) => { let answer = 2; return answer }
    (no, yes) => 3
    (D.off, D.off) => 4
}
main: Integer -> Integer ! {} = {
    n => {
        if rank(yes, yes) != 1 or rank(yes, no) != 2 { return 1 }
        if rank(no, yes) != 3 or rank(no, no) != 4 { return 2 }
        return 42
    }
}
AX
run_model --project "$dir" aliases.ax
sed 's/(D.off, D.off) =>/(D.on, D.on) =>/' "$dir/aliases.ax" > "$dir/again.ax"
reject_model 'Repeated case (on, on)' --project "$dir" again.ax

echo 'Flag = {up, down}' > "$dir/flag.ax"
cat > "$dir/bools.ax" <<'AX'
import { Flag, up, down } from "./flag.ax"
pick: (Flag, Bool) -> Integer ! {} = {
    (up, true) => 1
    (down, false) => 2
    (down, true) => 3
    (up, false) => 4
}
main: Integer -> Integer ! {} = {
    n => {
        if pick(up, true) != 1 or pick(up, false) != 4 { return 1 }
        if pick(down, true) != 3 or pick(down, false) != 2 { return 2 }
        return 42
    }
}
AX
run_model --units "$dir/flag.ax" "$dir/bools.ax"
bad_arm() {
    sed "$1" "$dir/bools.ax" > "$dir/bad.ax"
    reject_model "$2" --units "$dir/flag.ax" "$dir/bad.ax"
}
bad_arm '/(down, true) =>/d' 'Missing case (down, true)'
bad_arm 's/(down, true) =>/(up, true) =>/' 'Repeated case (up, true)'
bad_arm 's/(down, true) =>/(down) =>/' 'axiomc'
bad_arm 's/(down, true) =>/(down, down) =>/' 'axiomc'
bad_arm 's/(down, true) => 3/(down, true) => { let n = 3 }/' 'without returning a value'

cat > "$dir/six.ax" <<'AX'
One = {ok}
six: (One, One, One, One, One, Bool) -> Integer ! {} = {
    (ok, ok, ok, ok, ok, true) => 40
    (ok, ok, ok, ok, ok, false) => 2
}
main: Integer -> Integer ! {} = {
    n => six(ok, ok, ok, ok, ok, true) + six(ok, ok, ok, ok, ok, false)
}
AX
run_model "$dir/six.ax"

# Exercise the highest legal coverage bit and reject 64 combinations.
for size in 31 32; do
    awk -v n="$size" 'BEGIN {
        printf "Choice = {"
        for (i = 0; i < n; i++) printf "%sc%d", (i ? ", " : ""), i
        print "}\npick: (Choice, Bool) -> Integer ! {} = {"
        for (i = n-1; i >= 0; i--) {
            print "    (c" i ", true) => " 2*i+1
            print "    (c" i ", false) => " 2*i
        }
        print "}\nmain: Integer -> Integer ! {} = { n => {"
        for (i = 0; i < n; i++) {
            printf "    if pick(c%d, false) != %d or pick(c%d, true) != %d { return 1 }\n", i, 2*i, i, 2*i+1
        }
        print "    return 42\n} }"
    }' > "$dir/limit-$size.ax"
done
run_model "$dir/limit-31.ax"
sed '/(c30, true) =>/d' "$dir/limit-31.ax" > "$dir/gap.ax"
reject_model 'Missing case (c30, true)' "$dir/gap.ax"
reject_model 'limit exceeded' "$dir/limit-32.ax"
# An imported type supplies its own labels when no binding was found.
# An existing name of the wrong type must remain an error.
cat > "$dir/by-type.ax" <<'AX'
import { Switch, Lamp } from "./domains.ax"
offLamp: Lamp = off
score: (Switch, Lamp) -> Integer ! {} = {
    (on, on) => 1
    (on, off) => 42
    (off, on) => 3
    (off, off) => 4
}
main: Integer -> Integer ! {} = { n => score(on, offLamp) }
AX
run_model --project "$dir" by-type.ax
sed '/^offLamp/i\
off: Integer = 2
' "$dir/by-type.ax" > "$dir/wrong.ax"
reject_model 'Incompatible' --project "$dir" wrong.ax

cat > "$dir/get.ax" <<'AX'
Step = {get, done}
answer: Integer -> Step ! {} = { n => get }
value: Step -> Integer ! {} = { get => 42 done => 0 }
main: Integer -> Integer ! {} = { n => value(answer(n)) }
AX
run_model "$dir/get.ax"
run_model --project "$dir" get.ax
sed 's/Step = {get, done}/Step = {get, done, get}/' "$dir/get.ax" > "$dir/repeated.ax"
reject_model 'fresh identifier' "$dir/repeated.ax"
sed '/^value:/,$d' "$dir/get.ax" > "$dir/string.ax"
"$compiler" gen "$dir/string.ax" --to typescript > "$dir/string.ts"
grep -Fq 'return "get";' "$dir/string.ts"
checks=$((checks + 1))

# A single row is still a pattern. Both labels belong to their sets
# and neither can become a local parameter.
cat > "$dir/one.ax" <<'AX'
First = {a}
Second = {b}
pick: (First, Second) -> Integer ! {} = { (a, b) => 1 }
AX
"$compiler" check "$dir/one.ax" > "$dir/check"
for language in typescript rust swift cpp; do
    "$compiler" gen "$dir/one.ax" --to "$language" > "$dir/one.$language"
    grep -Fq 'axu0input1' "$dir/one.$language"
    grep -Fq 'axu0input2' "$dir/one.$language"
    checks=$((checks + 1))
done

# A todo is open evidence. Its one-based byte position is relative to
# its own file even after another project or compilation unit was read.
"$compiler" check --project "$root" work.axiom > "$dir/work"
"$compiler" check --project "$root" roadmap.axiom > "$dir/roadmap"
cmp "$dir/work" "$dir/roadmap"
LC_ALL=C awk '
    /^ *todo "/ { print before + index($0, "todo ") }
    { before += length($0) + 1 }
' "$root/work.axiom" > "$dir/wanted"
test -s "$dir/wanted"
awk '/^work\.axiom open task Work\..*\.todo at byte [0-9]+$/ {print $NF}' "$dir/work" > "$dir/found"
cmp "$dir/wanted" "$dir/found"
grep -Fxq "Native declarations checked with $(awk 'END { print NR }' "$dir/wanted") open." "$dir/work"
checks=$((checks + 1))
# The project's own description follows work, the roadmap and the
# imported documents. Report each task in work once, even on a diamond.
"$compiler" check --project "$root" README.axiom > "$dir/description"
grep '^work\.axiom open task ' "$dir/description" > "$dir/from-description"
grep '^work\.axiom open task ' "$dir/work" | cmp - "$dir/from-description"
grep -Fxq 'README.axiom open function Axiom.Cli.check' "$dir/description"
grep -Fxq 'README.axiom open function Axiom.Cli.uninstall' "$dir/description"
grep -Eq '^README\.axiom open task Axiom\.Sketches\.todo at byte [0-9]+$' "$dir/description"
"$compiler" check --project "$root" docs/project-configuration.spec.axiom | grep -Fxq 'Native constants checked.'
"$compiler" check --project "$root" skills/axiom/assets/mini-project/delivery.plan.axiom > "$dir/plan"
grep -Eq '^skills/axiom/assets/mini-project/delivery.plan.axiom open task SaveNotePlan\.Implement\.todo at byte [0-9]+$' "$dir/plan"
checks=$((checks + 3))
printf '%s\n' 'todo "one"' 'todo "two"' > "$dir/tasks.ax"
printf '%s\n' 'open task todo at byte 1' 'open task todo at byte 12' 'Native declarations checked with 2 open.' > "$dir/expected"
"$compiler" check "$dir/tasks.ax" > "$dir/check"
cmp "$dir/expected" "$dir/check"
checks=$((checks + 1))
echo 'number: Integer = 3' > "$dir/intro.ax"
"$compiler" check --units "$dir/intro.ax" "$dir/tasks.ax" > "$dir/check"
sed 's/^open task/unit 2 open task/' "$dir/expected" > "$dir/wanted"
cmp "$dir/wanted" "$dir/check"
checks=$((checks + 1))
echo 'todo "bad" trailing' > "$dir/bad.ax"
reject_model 'Expected an expression' "$dir/bad.ax"
printf 'Rule\nRule "bad" trailing\n' > "$dir/bad.ax"
reject_model 'Expected a valid field' "$dir/bad.ax"
echo "$checks problem-model checks passed on $platform, including all 36 decision rows"
