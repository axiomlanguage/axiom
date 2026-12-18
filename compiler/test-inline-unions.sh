#!/usr/bin/env bash
# Exercise inline unions and the native delivery model. Only closed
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
dir=$(mktemp -d "$3/axiom-inline.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom inline unions for $platform in $dir"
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

# The model defines a version check, two delivery functions, a workspace rule, an import publication rule and
# two functions assigning WebAssembly branches to nested blocks. The page
# calculation is executable even when no region is needed. The Rust
# projection adds the checked declaration slot calculation.
# The report adds three functions and the process entry one.
# Missing bodies have signatures only. They supply no executable stubs.
expected='ARM64 assembly  met\nx86-64 assembly  met\nFull language  partly\nSelf-hosting compiler  met\nBounded memory  met\nLean proofs  partly\nLanguage ideas  met\nAxiom as sole product source  partly\nDirect binary output  partly\nLanguage version tracking  partly\nProof through machine bytes  partly\n'
run_source "$expected" 0 --project "$root" compiler/model-report.ax
[[ $(grep -c ' open type ' "$dir/notice") -eq 19 ]]
[[ $(grep -c ' open function ' "$dir/notice") -eq 46 ]]
[[ $(grep -c '^AxFn' "$dir/code.s") -eq 13 ]]
grep -Fqx 'Native declarations checked with 65 open.' "$dir/notice"
check_source "$root/compiler/model.axiom"
grep -Fqx 'Native declarations checked with 65 open.' "$dir/notice"
checks=$((checks + 1))
# Test the workspace rule separately from the delivery report.
cp "$root/compiler/model.axiom" "$dir/model.axiom"
cat > "$dir/member.ax" <<'AX'
import { Native as N, LanguageTarget as T } from "./model.axiom"
main: Integer -> Integer ! {} = {
    n => {
        let first = N.QuotedText.DecodedPair(high: 55296, low: 56320, scalar: 65536)
        let last = N.QuotedText.DecodedPair(high: 56319, low: 57343, scalar: 1114111)
        if pairScalar(first.high, first.low) != first.scalar { return 29 }
        if pairScalar(last.high, last.low) != last.scalar { return 30 }
        if N.Driver.hosted(N.Driver.listing) != N.Driver.processEntry { return 26 }
        if N.Driver.hosted(N.Driver.executable) != N.Driver.unsupported { return 27 }
        if N.Driver.hosted(N.Driver.portable) != N.Driver.unsupported { return 28 }
        var cell = 1112408
        for id in 301..8191 {
            if T.Rust.slot(id) != cell { return 24 }
            cell = cell + 8
        }
        if cell != 1175536 { return 25 }
        if T.result(T.Evidence(supported: false, sameVersion: true, executed: true, equivalent: true, bytesChecked: true)) != T.unsupported { return 18 }
        if T.result(T.Evidence(supported: true, sameVersion: false, executed: true, equivalent: true, bytesChecked: true)) != T.stale { return 19 }
        if T.result(T.Evidence(supported: true, sameVersion: true, executed: false, equivalent: true, bytesChecked: true)) != T.pending { return 20 }
        if T.result(T.Evidence(supported: true, sameVersion: true, executed: true, equivalent: false, bytesChecked: true)) != T.different { return 21 }
        if T.result(T.Evidence(supported: true, sameVersion: true, executed: true, equivalent: true, bytesChecked: false)) != T.compared { return 22 }
        if T.result(T.Evidence(supported: true, sameVersion: true, executed: true, equivalent: true, bytesChecked: true)) != T.proved { return 23 }
        if N.Workspace.member(N.Workspace.unique, N.Workspace.unique) != N.Workspace.unique { return 1 }
        if N.Workspace.member(N.Workspace.unique, N.Workspace.ambiguous) != N.Workspace.ambiguous { return 2 }
        if N.Workspace.member(N.Workspace.unique, N.Workspace.absent) != N.Workspace.absent { return 3 }
        if N.Workspace.member(N.Workspace.ambiguous, N.Workspace.unique) != N.Workspace.absent { return 4 }
        if N.Workspace.member(N.Workspace.absent, N.Workspace.unique) != N.Workspace.absent { return 5 }
        if N.Workspace.member(N.Workspace.absent, N.Workspace.absent) != N.Workspace.absent { return 31 }
        if N.Workspace.member(N.Workspace.absent, N.Workspace.ambiguous) != N.Workspace.absent { return 32 }
        if N.Workspace.member(N.Workspace.ambiguous, N.Workspace.absent) != N.Workspace.absent { return 33 }
        if N.Workspace.member(N.Workspace.ambiguous, N.Workspace.ambiguous) != N.Workspace.absent { return 34 }
        if N.WebAssembly.direction(1, 3) != N.WebAssembly.forward { return 6 }
        if N.WebAssembly.direction(2, 2) != N.WebAssembly.back { return 7 }
        if N.WebAssembly.depth(0, 1, 3) != 0 { return 8 }
        if N.WebAssembly.depth(0, 3, 3) != 2 { return 9 }
        if N.WebAssembly.depth(2, 2, 3) != 1 { return 10 }
        if N.WebAssembly.depth(3, 1, 3) != 0 { return 11 }
        if not N.WebAssembly.publish(N.WebAssembly.source, N.WebAssembly.complete) { return 12 }
        if N.WebAssembly.publish(N.WebAssembly.source, N.WebAssembly.incomplete) { return 13 }
        if N.WebAssembly.publish(N.WebAssembly.draft, N.WebAssembly.complete) { return 14 }
        if N.WebAssembly.publish(N.WebAssembly.draft, N.WebAssembly.incomplete) { return 15 }
        if N.WebAssembly.publish(N.WebAssembly.document, N.WebAssembly.complete) { return 16 }
        if N.WebAssembly.publish(N.WebAssembly.document, N.WebAssembly.incomplete) { return 17 }
        if N.WebAssembly.pages(0, false, 0, false, false, false) != 0 { return 18 }
        if N.WebAssembly.pages(0, false, 65536, false, false, false) != 1 { return 19 }
        if N.WebAssembly.pages(0, false, 65537, false, false, false) != 2 { return 20 }
        if N.WebAssembly.pages(0, true, 57, true, true, true) != 404 { return 21 }
        if N.WebAssembly.pages(2097152, true, 2097152, true, true, true) != 691 { return 22 }
        return 42
    }
}
AX
# Check the actual function against both boundaries of the model.
sed -n '/^pairScalar:/,/^}$/p' "$root/compiler/source-scanner.ax" >> "$dir/member.ax"
run_source '' 42 --project "$dir" member.ax
sed 's/high: 55296/high: 55295/' "$dir/member.ax" > "$dir/invalid.ax"
# A record constructed in a function checks the field at runtime.
# A top-level constant outside the same set must fail before emission.
run_source '' 70 --project "$dir" invalid.ax
cat > "$dir/constant.ax" <<'AX'
import { Native as N } from "./model.axiom"
wrong: N.QuotedText.High = 55295
main: Integer -> Integer ! {} = { n => 42 }
AX
reject_both --project "$dir" constant.ax
# Prove the data is actually read. In a separate test copy the state
# for full language support changes. Exactly one line must change.
cp "$root/compiler/model-report.ax" "$dir/main.ax"
sed 's/languageParity => partly/languageParity => open/' "$root/compiler/model.axiom" > "$dir/model.axiom"
run_source "$(printf '%s' "$expected" | sed 's/Full language  partly/Full language  open/')" 0 --project "$dir" main.ax
sed '/languageParity => partly/d' "$root/compiler/model.axiom" > "$dir/model.axiom"
reject_both --project "$dir" main.ax
sed 's/languageParity => partly/languageParity => unknown/' "$root/compiler/model.axiom" > "$dir/model.axiom"
reject_both --project "$dir" main.ax

cat > "$dir/tag.ax" <<'AX'
Original = Text | {empty, refused}
route: Integer -> Integer | Text | {empty, refused} ! {}
route(n) = {
    if n == 0 { return empty }
    if n == 1 { return refused }
    if n == 2 { return 20 }
    return "confirmed"
}
score: Integer | Text | {empty, refused} -> Integer ! {} = {
    data in Integer | Text | {empty, refused} =>
        match data: Integer | Text | {empty, refused} {
            n in Integer => n
            s in Text => count(s)
            empty => 10
            refused => 3
        }
}
main: Integer -> Integer ! {} = {
    n => {
        var total = 0
        for i in 0..3 { total = total + score(route(i)) }
        return total
    }
}
AX
run_source '' 42 "$dir/tag.ax"
run_source '' 42 --project "$dir" tag.ax
run_source '' 42 --units "$dir/tag.ax"

cat > "$dir/fresh.ax" <<'AX'
maybe: Integer -> Text | {empty} ! {} = {
    n => {
        if n == 0 { return empty }
        return join("val", "ue")
    }
}
size: Text | {empty} -> Integer ! {} = {
    result => match result: Text | {empty} {
        word in Text => count(word)
        empty => 37
    }
}
main: Integer -> Integer ! {} = { x => size(maybe(x)) + size(maybe(1)) }
AX
run_source '' 42 "$dir/fresh.ax"
run_source '' 42 --project "$dir" fresh.ax

cat > "$dir/only.ax" <<'AX'
describe: Text | Integer -> Integer ! {} = {
    result => match result: Text | Integer {
        word in Text => count(word)
        number in Integer => number
    }
}
main: Integer -> Integer ! {} = { n => describe(37) + describe("hello") }
AX
run_source '' 42 "$dir/only.ax"

cat > "$dir/mixed.ax" <<'AX'
Colors = {dark, light}
Option = Integer | Natural | Text | {other}
read: Integer | Natural | Text | {none} -> Integer ! {} = {
    item => match item: Integer | Natural | Text | {none} {
        dark in Integer => dark
        i in Natural => i
        label in Text => count(label)
        none => 10
    }
}
show: Option -> Integer ! {} = {
    item => match item: Option {
        i in Integer => i
        n in Natural => n + 1
        t in Text => 3
        other => 4
    }
}
main: Integer -> Integer ! {} = {
    n => {
        let x: Natural = 15
        return read(10) + read(x) + read("!") + show(x)
    }
}
AX
run_source '' 42 "$dir/mixed.ax"
run_source '' 42 --project "$dir" mixed.ax

cat > "$dir/first.ax" <<'AX'
Response = Integer | Text | {absent}
score: Response -> Integer ! {} = {
    x in Integer => x
    absent => 2
    value in Text => count(value)
}
countOrZero: Integer | {missing} -> Integer ! {} = {
    x in Integer => x
    missing => 0
}
forward: Response -> Response ! {} = { x in Response => x }
main: Integer -> Integer ! {} = {
    n => score(forward("ok")) + score(absent) + countOrZero(missing) + countOrZero(38)
}
AX
run_source '' 42 "$dir/first.ax"
run_source '' 42 --project "$dir" first.ax
bad_source 'Result = Integer | {none}; f: Result -> Integer ! {} = { x in Integer => x }'
bad_source 'Result = Integer | {none}; f: Result -> Integer ! {} = { x in Text => 2 none => 0 }'
bad_source 'Result = Integer | {none}; f: Result -> Integer ! {} = { x in Integer => x y in Integer => y none => 0 }'

# These alternatives must remain ordinary numeric or text set expressions.
cat > "$dir/sets.ax" <<'AX'
Low = 1..4
High = 9..12
A = regex"ab"
B = regex"cd"
combine: (Low | High, A | B) -> Integer ! {} = {
    (value, label) => value + count(label)
}
main: Integer -> Integer ! {} = { n => combine(1, "ab") + combine(10, "cd") }
AX
run_source '' 15 "$dir/sets.ax"

bad_source 'A = Text | {x, y}; f: Integer -> Integer | {x} ! {}'
bad_source 'A = Text | {x, y}; f: Integer -> Integer | {y, x} ! {}'
bad_source 'A = Text | {x, y}; f: Integer -> Integer | {x, x} ! {}'
bad_source 'A = Text | {x, y}; f: Integer -> Integer | {x, y, z} ! {}'
bad_source 'A = Text | {x, y}; f: Integer -> A | {x, y} ! {}'
bad_source 'A = Text | {x}; f: A -> Integer | {x} ! {} = { value => value }'
bad_source 'A = Text | {x}; B = Text | {x}'
bad_source 'f: Text | Integer -> Integer | Text ! {} = { value => value }'
bad_source 'f: Integer -> Text | Text ! {}'
bad_source 'f: Integer -> Text | {missing, missing} ! {}'
bad_source 'f: Integer -> Text | {missing} ! {} = { n => n }'
bad_source 'f: Integer -> Text | {missing} ! {} = { n => load(n) }'
bad_source 'f: Text | {no} -> Integer ! {} = { a => match a: Text | {no} { no => 0 } }'
bad_source 'f: Integer -> Text | Integer | Natural | Bool | Number | Json | Snippet | List(Text) | List(Integer) ! {}'

cat > "$dir/shared.ax" <<'AX'
make: Integer -> Integer | {none} ! {} = { n => none }
empty: Text | Number | {none} = none
Code { fallback: Text | Number | {none} = none }
size: Text | Number | {none} -> Integer ! {} = {
    none => 10
    s in Text => count(s)
    n in Number => 1
}
main: Integer -> Integer ! {} = {
    n => {
        let local: Text | Number | {none} = none
        var another: Text | Number | {none} = "two"
        another = none
        return size(local) + size(empty) + size(another) + size(Code().fallback) + size("ok")
    }
}
AX
run_source '' 42 "$dir/shared.ax"
run_source '' 42 --project "$dir" shared.ax
bad_source 'U = Text | {none}; v: U = none; invalid: Integer | {none} = -> v'
bad_source 'A = {ok}; f: Integer -> Text | {ok} ! {}'

# Resolving the first label must not register an existing value again
# under its internal ID. Check the same failure in both lookup modes.
for shape in 'busy: Integer = 5; foo: Integer | {busy} -> Integer ! {} = { x => 1 }' \
    'namespace N { busy: Integer = 5; foo: Integer | {busy} -> Integer ! {} = { x => 1 } }' \
    'namespace M { busy: Integer = 5 }; foo: Integer | {M.busy} -> Integer ! {} = { x => 1 }'; do
    printf '%s\n' "$shape" > "$dir/capture.ax"
    reject_both "$dir/capture.ax"
    reject_both --project "$dir" capture.ax
done

# Shared labels at the 62-case limit. A different payload count
# repositions the first named label, and must preserve its meaning.
{
    printf 'Shared = Text | {'
    for i in {1..60}; do printf 's%d,' "$i"; done
    echo 's61}'
    printf 'pick: Integer -> Integer | {'
    for i in {1..60}; do printf 's%d,' "$i"; done
    echo 's61} ! {} = { n => s61 }'
    echo 'main: Integer -> Integer ! {} = { x => 42 }'
} > "$dir/limit.ax"
run_source '' 42 "$dir/limit.ax"
sed 's/-> Integer | {/-> Integer | Text | {/' "$dir/limit.ax" > "$dir/too-many.ax"
reject_both "$dir/too-many.ax"
echo "$checks inline union checks passed on $platform"
