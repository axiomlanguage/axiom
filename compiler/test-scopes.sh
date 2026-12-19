#!/usr/bin/env bash
# Exercise lexical blocks, imports, shadowing and nested effects. Only closed
# executable programs are ever assembled or run.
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
dir=$(mktemp -d "$3/axiom-scopes.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom scopes for $platform in $dir"
checks=0

check_source() {
    "$compiler" check "$@" > "$dir/notice" || { cat "$dir/notice" >&2; exit 1; }
}

run_source() {
    local expected=$1 code=$2 actual=0
    shift 2
    check_source "$@"
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -n 3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || actual=$?
    printf '%b' "$expected" > "$dir/expected"
    [[ "$actual" == "$code" ]] && cmp "$dir/expected" "$dir/output" || {
        echo "Expected status $code and exact output, got $actual from $*" >&2
        exit 1
    }
    checks=$((checks + 1))
}

reject_compile() {
    local wanted=$1 actual=0
    shift
    "$compiler" compile --target "$platform" "$@" > "$dir/error" || actual=$?
    if [[ "$actual" != 1 || $(wc -l < "$dir/error") -ne 1 ]] ||
        ! grep -Eq "axiomc [0-9]+:[0-9]+  $wanted" "$dir/error"; then
        echo "Expected one source diagnostic matching $wanted, got $actual from $*" >&2
        head -5 "$dir/error" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_both() {
    local actual=0
    "$compiler" check "$@" > "$dir/check" || actual=$?
    if [[ $actual != 1 ]]; then
        echo "Invalid program passed or trapped in check mode ($actual) $*" >&2
        head -3 "$dir/check" >&2
        exit 1
    fi
    reject_compile '.' "$@"
}

bad_source() {
    printf '%s\n' "$1" > "$dir/bad.ax"
    reject_both "$dir/bad.ax"
}

# Walk through the unchanged editor data and external project. The
# separate html contract is visible and never called.
run_source 'Files / Settings\n248 16 13.5\n#86d9ea\nexample-host\n' 0 --project "$root" compiler/editor-settings.ax
grep -Fxq 'axiom:languages.axiom open function html' "$dir/notice"
check_source --project "$root" web/editor.axiom
grep -Fxq 'Native declarations checked with 1 open.' "$dir/notice"
checks=$((checks + 1))
check_source "$root/lib/render.axiom"
cat > "$dir/expected" <<'TXT'
open type Destination
open type Event
open type Requires
open type Words
Native declarations checked with 4 open.
TXT
cmp "$dir/expected" "$dir/notice"
checks=$((checks + 1))
check_source "$root/lib/views.axiom"
grep -Fxq 'Native declarations checked with 10 open.' "$dir/notice"
checks=$((checks + 1))
check_source --project "$root" lib/effects.axiom
grep -Fxq 'Native declarations checked.' "$dir/notice"
checks=$((checks + 1))

cat > "$dir/blocks.ax" <<'AX'
effect Terminal
offset: Integer = 30
namespace First {
    doc "First"
    offset: Integer = 2
    config child {
        doc """
        Block documentation with a quoted "word" and { a brace.
        """
        effect Trace
        read: Integer -> Integer ! {Trace}
        read(x) = x + offset
        other: Integer -> Integer ! {}
        Value
        tag: Value
    }
}
namespace Second {
    offset: Integer = 7
    config child {
        effect Trace
        read: Integer -> Integer ! {Trace} = { x => offset + x }
    }
    config origin {
        marker: Integer = -> First.offset
    }
}
config Alias {
    start = Second.origin
    line: Integer = -> Second.offset
}
use: Integer -> Integer ! {First.child.Trace, Second.child.Trace}
use(n) = First.child.read(n) + Second.child.read(n)
local: Integer -> Integer ! {} = { First => First + 1 }
main: Integer -> Integer ! {First.child.Trace, Second.child.Trace, Terminal}
main(n) = {
    decimal(Alias.line)
    return offset + use(n) + Alias.start.marker + local(n)
}
AX
run_source '7' 42 "$dir/blocks.ax"
grep -Fxq 'open function First.child.other' "$dir/notice"
grep -Fxq 'open type First.child.Value' "$dir/notice"
grep -Fxq 'open value First.child.tag' "$dir/notice"
run_source '7' 42 --project "$dir" blocks.ax
run_source '7' 42 --units "$dir/blocks.ax"
sed 's/{First.child.Trace, Second.child.Trace}/{First.child.Trace}/' "$dir/blocks.ax" > "$dir/effects.ax"
reject_both --project "$dir" effects.ax

cat > "$dir/shadow.ax" <<'AX'
config: Integer = 17
service: Integer -> Integer ! {} = { n => n + 2 }
module = 1..30
namespace { id: Integer }
main: Integer -> Integer ! {} = {
    n => {
        let value: module = config
        let item = namespace(id: 23)
        return item.id + service(value)
    }
}
AX
run_source '' 42 "$dir/shadow.ax"
run_source '' 42 --project "$dir" shadow.ax

cat > "$dir/api.ax" <<'AX'
module Api {
    service Store {
        Packet { n: Integer }
        valid: Integer -> Packet ! {}
        valid(n) = Packet(n: n)
    }
    component Screen {
        Limit = 0..50
        value: Limit = 42
    }
}
AX
cat > "$dir/program.ax" <<'AX'
import { Api as Library } from "./api.ax"
import * as Entire from "./api.ax"
main: Integer -> Integer ! {} = {
    n => {
        let msg: Library.Store.Packet = Entire.Api.Store.valid(Library.Screen.value)
        return msg.n
    }
}
AX
run_source '' 42 --project "$dir" program.ax
sed 's/Library.Screen.value/Library.Store.value/' "$dir/program.ax" > "$dir/wrong.ax"
reject_both --project "$dir" wrong.ax
sed 's/Library.Screen.value/value/' "$dir/program.ax" > "$dir/wrong.ax"
reject_both --project "$dir" wrong.ax
echo 'import { Screen } from "./api.ax"' > "$dir/leak.ax"
reject_both --project "$dir" leak.ax

bad_source 'config A { value: Integer = 0; value: Integer = 1 }'
bad_source 'config A { project B { value: Integer = 1 } }; f: Integer -> Integer ! {} = { n => B.value }'
bad_source 'module A { main: Integer -> Integer ! {} = { n => n } }'
bad_source 'namespace X { effect Terminal }'
bad_source 'project Main { config x { name: Text = 42 } }'
bad_source 'module A { doc "unterminated }'
bad_source 'namespace X { doc """unterminated }'
bad_source 'project Main { doc "ignored" broken }'
bad_source 'namespace X { config Y { item: Text = "x" }'
bad_source 'config Bad { import { A } from "./api.ax" }'
bad_source 'namespace X { v: Bool = matches("a", regex"a"); matches: Integer -> Bool ! {} = { n => true } }'
bad_source 'config A { f: Integer -> Integer ! {} }; namespace B { f(n) = n }'
bad_source 'namespace A { value: Integer = 3 }; namespace B { value: Text = -> A.value }'

cat > "$dir/choice.ax" <<'AX'
namespace N {
    Choice = {red, blue}
    pick: Integer -> Integer ! {} = { red => red }
    score: Choice -> Integer ! {} = { red => 40 blue => 1 }
}
main: Integer -> Integer ! {} = { n => N.pick(2) + N.score(N.red) }
AX
run_source '' 42 "$dir/choice.ax"
run_source '' 42 --project "$dir" choice.ax
bad_source 'namespace N { Choice = {red, blue} }; f: Integer -> Integer ! {} = { N.red => red }'

# The parser has one shared charged nesting budget. A complete 48-level
# block tree succeeds. Its next child fails before using an extra frame.
for depth in 48 49; do
    awk -v depth="$depth" 'BEGIN{
        for(i=1;i<=depth;i++)print "config N" i " {"
        print "item: Integer = 41"
        for(i=1;i<=depth;i++)print "}"
        printf "main: Integer -> Integer ! {} = { n => N1"
        for(i=2;i<=depth;i++)printf ".N%d",i
        print ".item + 1 }"
    }' > "$dir/depth.ax"
    if [[ "$depth" == 48 ]]; then
        run_source '' 42 "$dir/depth.ax"
    else
        reject_both "$dir/depth.ax"
    fi
done

# The single-file notes use an anonymous config block, a dependency
# on a later sibling and a typed todo rather than an implementation.
check_source --project "$root" examples/notes.axiom
grep -Fxq 'examples/notes.axiom open function Notes.Api.save' "$dir/notice"
grep -Fxq 'Native declarations checked with 2 open.' "$dir/notice"
checks=$((checks + 1))
check_source --project "$root" examples/multi-file/web.plan.axiom
grep -Fxq 'examples/multi-file/api.axiom open function Api.save' "$dir/notice"
grep -Fxq 'Native declarations checked with 2 open.' "$dir/notice"
checks=$((checks + 1))
check_source --project "$root" examples/client-server.axiom
grep -Fxq 'Native constants checked.' "$dir/notice"
checks=$((checks + 1))

cat > "$dir/todo.ax" <<'AX'
project Plan {
    component Client {
        uses Worker
        config { retries: Natural = 3 }
    }
    component Worker {
        compress: Integer -> Integer ! {}
        compress(reading) = todo "Store the reading"
    }
}
main: Integer -> Integer ! {} = { n => Plan.Client.config.retries }
AX
run_source '' 3 --project "$dir" todo.ax
grep -Fxq 'todo.ax open function Plan.Worker.compress' "$dir/notice"
sed 's/=> Plan.Client.config.retries/=> Plan.Worker.compress(4)/' "$dir/todo.ax" > "$dir/unset.ax"
check_source --project "$dir" unset.ax
reject_compile 'Open function has no implementation' --project "$dir" unset.ax
sed 's/uses Worker/uses Worker.compress/' "$dir/todo.ax" > "$dir/uses.ax"
run_source '' 3 "$dir/uses.ax"
for name in Missing Worker.unknown Worker.compress.invalid; do
    sed "s/uses Worker/uses $name/" "$dir/todo.ax" > "$dir/bad-use.ax"
    reject_both --project "$dir" bad-use.ax
done
bad_source 'f: Integer -> Integer ! {}; f(x) = todo "later"; f(n) = n'
bad_source 'f: Integer -> Integer ! {}; f(x) = todo "later"; f(n) = todo "more"'
bad_source 'f: (Integer, Text) -> Integer ! {}; f(x, x) = todo "later"'
bad_source 'f: Integer -> Integer ! {}; f(x) = todo "later" other'
bad_source 'project A { uses Missing }'
bad_source 'project A { uses }'
bad_source 'project A { uses A. }'
bad_source 'project A { config { x: Text = 7 } }'
bad_source 'component A { config { x: Integer = 1 }; config { x: Integer = 2 } }'

# An inline choice on an imported field need not be an imported
# declaration. Its name resolves only in the expected field set.
cat > "$dir/schema.ax" <<'AX'
Record { mode: {fast, slow} }
AX
cat > "$dir/data.ax" <<'AX'
import { Record } from "./schema.ax"
Record sample { mode = fast }
main: Integer -> Integer ! {} = { n => 0 }
AX
run_source '' 0 --project "$dir" data.ax
sed 's/mode = fast/mode = missing/' "$dir/data.ax" > "$dir/wrong-field.ax"
reject_both --project "$dir" wrong-field.ax
sed 's/n => 0/n => fast/' "$dir/data.ax" > "$dir/invisible.ax"
reject_both --project "$dir" invisible.ax
printf '%s\n' 'Other = {fast, slow}' > "$dir/other.ax"
cat "$dir/data.ax" >> "$dir/other.ax"
reject_both --project "$dir" other.ax

echo "$checks lexical block checks passed on $platform"
