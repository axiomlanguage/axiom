#!/usr/bin/env bash
# Run the native checker on the original example and small isolated models.
# Like test-workspace.sh, pass the checker and a disk-backed scratch directory.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-instances.XXXXXXXX")
repo=$(cd "$(dirname "$0")/.." && pwd)
export TMPDIR="$dir"
echo "Axiom instance tests in $dir"
checks=0
p="$dir/models"
mkdir "$p"

# File mode receives only the bindings explicitly supplied by the caller.
# Workspace mode follows the imports from the entry under a trusted root.
# Imported models in these fixtures contain no assignments of their own.
model() {
    local name=$1 checked=$2 open=$3 invalid=$4
    shift 4
    local expected=0 actual=0 mode summary
    if ((invalid > 0)); then expected=1; fi
    for mode in values workspace; do
        actual=0
        if [[ $mode == values ]]; then
            summary="scalar assignments only: checked $checked, open $open, invalid $invalid"
            ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" values "$p/$name.ax" "$@" > "$dir/$name.$mode" || actual=$?
        else
            summary="scalar values checked $checked, open findings $open, invalid values $invalid"
            ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$p" "$name.ax" > "$dir/$name.$mode" || actual=$?
        fi
        if [[ $actual != "$expected" ]] || ! grep -Fxq "$summary" "$dir/$name.$mode"; then
            echo "$name $mode expected exit $expected and $summary, received $actual" >&2
            head -10 "$dir/$name.$mode" >&2
            exit 1
        fi
        checks=$((checks + 1))
    done
}
finding() {
    local name=$1 reason=$2 field=$3 mode
    for mode in values workspace; do
        if ! grep -E "(^|[[:space:]])$reason([[:space:]]|$)" "$dir/$name.$mode" |
             grep -Eq "(^|[[:space:]])$field([[:space:]]|$)"; then
            echo "Missing $reason for $field in $name $mode" >&2
            head -10 "$dir/$name.$mode" >&2
            exit 1
        fi
    done
}

# Four scalar fields plus three direct instance references. The absent
# fields on stray and rex impose no extra requirement.
cp "$repo/examples/types.axiom" "$p/original.ax"
model original 7 0 0
sed 's/pet: Cat = tom/pet: Cat = rex/;s/tail: Cat.Tail = stub/tail: Cat.Tail = tom/;s/paw = white/paw = white, age = 3/' \
    "$p/original.ax" > "$p/changed.ax"
model changed 5 0 3
finding changed invalid-value pet
finding changed invalid-value tail
finding changed unknown-field age

# Identical names and identical fields still describe two separate sets.
# Resolve both the annotation and the instance's original type lexically.
cat > "$p/nested.ax" <<'AX'
Cat { Tail { length: Number } }
Cat.Tail tip
namespace Other {
    Cat { Tail { length: Number } }
    Cat.Tail tip
    local: Cat.Tail = tip
}
outer: Cat.Tail = -> tip
inner: Other.Cat.Tail = Other.tip
wrong: Cat.Tail = Other.tip
reverse: Other.Cat.Tail = tip
AX
model nested 3 0 2
finding nested invalid-value wrong
finding nested invalid-value reverse

# The field declaration's scope owns the type. The assigning scope owns
# the instance reference. A local Cat must never capture the imported Cat.
cat > "$p/animals.ax" <<'AX'
Cat { name: Text }
Cat tom
Carrier { pet: Cat }
AX
cat > "$p/owners.ax" <<'AX'
import { Cat as Animal, tom as guest, Carrier } from "./animals.ax"
import * as Animals from "./animals.ax"
Cat { name: Text }
Cat local
friend: Animal = guest
visitor: Animals.Cat = Animals.tom
Carrier good { pet = guest }
wrongOwner: Animal = local
wrongLocal: Cat = Animals.tom
Carrier bad { pet = local }
AX
model owners 3 0 3 ./animals.ax "$p/animals.ax"
finding owners invalid-value wrongOwner
finding owners invalid-value wrongLocal
finding owners invalid-value pet

# Missing and ambiguous paths stay open, without an arbitrary choice or
# fallback to the outer instance. A duplicate type name is ambiguous too.
cat > "$p/open.ax" <<'AX'
Cat
Dog
Dog rex
Cat tom
Ghost missingType
unknown: Cat = absent
unresolved: Cat = missingType
namespace Ambiguous {
    Cat rex
    Dog rex
    which: Cat = rex
}
namespace Types {
    Cat
    Cat
    uncertain: Cat = rex
}
namespace Shadow {
    rex = 42
    untyped: Cat = rex
}
AX
model open 0 5 0

# An instance check is only for a direct path, including an explicit
# pointer. A string, expression, value or namespace is not that instance.
cat > "$p/kinds.ax" <<'AX'
Cat
Dog
Dog rex
Cat tom
namespace Web {}
Web site
alias = rex
aliasValue: Cat = alias
asText: Cat = "rex"
computed: Cat = select(rex)
asType: Cat = Dog
notSet: Web = site
direct: Cat = → tom
AX
model kinds 1 5 0

# Only fields of a type with declared values constrain the assignments.
# Its functions are not fields. An explicit annotation is checked directly.
cat > "$p/fields.ax" <<'AX'
Cat {
    name: Text
    describe: Cat -> Text ! {}
}
Cat stray
Cat tom {
    name = "Tom"
    own: Natural = 2
    describe = "hello"
}
AX
model fields 2 0 1
finding fields unknown-field describe

# A type with no declared value fields cannot disprove a field name.
# A function alone does not make this a closed list of fields.
cat > "$p/fieldless.ax" <<'AX'
Path
Path here { arbitrary = 42 }
Tool { describe: Tool -> Text ! {} }
Tool theirs { arbitrary = "hi" }
AX
model fieldless 0 2 0
# Current and target states select their own types, including qualified
# types. An implicit current state must not hide the type declaration.
cp "$repo/examples/targets.axiom" "$p/targets.ax"
model targets 15 0 0
cat > "$p/states.ax" <<'AX'
namespace Shapes {
    Box { width: Natural }
    Bag { width: Natural }
}
now Shapes.Box { width = 4 }
target Shapes.Box planned { width = -1 }
target Shapes.Bag other { width = 7 }
actual: Shapes.Box = now
desired: Shapes.Box = planned
swapped: Shapes.Box = other
AX
model states 4 0 2
finding states invalid-value width
finding states invalid-value swapped
# Unnamed rows never hide the type and retain their own field checks.
cat > "$p/anonymous.ax" <<'AX'
Panel
Line { n: 0..5 }
Panel Page {
    Line { n = 3 }
    Line { n = 8 }
    Line named { n = 4 }
}
AX
model anonymous 2 0 1
finding anonymous invalid-value n
echo "$checks nominal instance checks passed"
