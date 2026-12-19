#!/usr/bin/env bash
# Only Axiom code is executed. Snippet values travel through the program
# as opaque data. Test results are reflected in process status alone.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-tagged.XXXXXXXX")
export TMPDIR="$dir"
echo "Tagged values on $platform in $dir"
checks=0

run_tagged() {
    local name=$1 code=0
    shift
    "$compiler" check "$@" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
    printf 'Native contracts and bodies checked.\n' | cmp - "$dir/$name.check"
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name.bin"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" < /dev/null > "$dir/$name.out" || code=$?
    if [[ $code != 0 || -s "$dir/$name.out" ]]; then
        echo "$name expected silent success, got exit $code" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Invalid sources must never be assembled or run. Both commands must
# return the same single diagnostic without an assembly prefix.
reject_tagged() {
    local name=$1 code=0
    shift
    "$compiler" check "$@" > "$dir/$name.check" || code=$?
    if [[ $code != 1 || $(wc -l < "$dir/$name.check") -ne 1 ]] ||
       grep -Eq '^[[:space:]]*\.|^(_?main|Ax[^[:space:]]+):' "$dir/$name.check"; then
        echo "$name expected one diagnostic, got exit $code" >&2
        head -3 "$dir/$name.check" >&2
        exit 1
    fi
    code=0
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.reject" || code=$?
    if [[ $code != 1 ]] || ! cmp "$dir/$name.check" "$dir/$name.reject"; then
        echo "$name expected compile to reject the same source" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
bad_declaration() {
    printf '%s\nmain: Integer -> Integer ! {} = { n => n }\n' "$2" > "$dir/$1.ax"
    reject_tagged "$1" "$dir/$1.ax"
}
bad_body() {
    printf '%s\nmain: Integer -> Integer ! {Terminal} = { n => { %s } }\n' \
        'opaque: Snippet = sql"select 1"' "$2" > "$dir/$1.ax"
    reject_tagged "$1" "$dir/$1.ax"
}

# Import the original file without rewriting its shader, JSON or queries.
# Delimiters are outside the value. Both newlines in the JSON matter.
p="$dir/project"
mkdir "$p"
cp "$repo/examples/foreign.axiom" "$p/foreign.axiom"
cat > "$p/main.ax" <<'AX'
import { accent, whole, part, metadata as config, shader } from "./foreign.axiom"
import * as Source from "./foreign.axiom"
main: Integer -> Integer ! {} = {
    n => {
        if whole or not part or accent != "#86d9ea" { return 1 }
        if config != Source.metadata { return 2 }
        if config != json'''
{"title": "Axiom"}
''' { return 3 }
        if config == json'{"title": "Axiom"}' { return 4 }
        if shader != glsl"""
void main() {
    // Kept as GLSL source; not executed.
}
""" { return 5 }
        return 0
    }
}
AX
run_tagged foreign --project "$p" main.ax
cmp "$repo/examples/foreign.axiom" "$p/foreign.axiom"

# A language tag is part of the value, its quote style is not.
# Canonically equivalent JSON and literal backslashes stay distinct.
cat > "$dir/raw.ax" <<'AX'
single: Json = json'{"a":[1,true,null]}'
double: Json = json"[1,false]"
triple: Json = json"""{"a":[1,true,null]}"""
wider: Snippet = -> single
narrower: Json = -> wider
empty: Snippet = sql""
plain: Snippet = sql"select 1"
same: Snippet = sql'''select 1'''
other: Snippet = glsl"select 1"
art: Snippet = svg'<g><circle r="2"/></g>'
raw: Snippet = note"café\n🐝"
whole: Bool = matches("abc", regex"[a-z]+")
part: Bool = find("a1", regex"^\d")
main: Integer -> Integer ! {} = {
    n => {
        if single != triple or double != json'[1,false]' { return 6 }
        if single == json'{"a": [1,true,null]}' { return 7 }
        if json'"\u0041"' == json'"A"' { return 8 }
        if plain != same or plain == other { return 9 }
        if empty != sql'' or empty == text"" { return 10 }
        if raw != note'café\n🐝' { return 11 }
        if raw == note"""café
🐝""" { return 12 }
        if art != svg"""<g><circle r="2"/></g>""" { return 13 }
        if not whole or part { return 14 }
        if narrower != single or wider != triple { return 20 }
        if wider == sql'{"a":[1,true,null]}' { return 21 }
        return 0
    }
}
AX
run_tagged raw "$dir/raw.ax"

# Json can flow to Snippet. A record or list must not lose the tag,
# change a body, or mix the identities of two independent literals.
cat > "$dir/containers.ax" <<'AX'
Packet { data: Json, source: Snippet }
carry: Json -> Snippet ! {} = { value => value }
pick: List(Snippet) -> Snippet ! {} = { items => items(1) }
pack: (Json, Snippet) -> Packet ! {} = {
    (data, source) => Packet(source: source, data: data)
}
getData: Packet -> Json ! {} = { packet => packet.data }
main: Integer -> Integer ! {} = {
    n => {
        let original: Json = json'{"answer":42}'
        let snapshot: Snippet = original
        let items: List(Json) = [json"null", original]
        let sources: List(Snippet) = [sql"null", items(1), glsl"null"]
        let packet = pack(items(0), sources(2))
        if snapshot != carry(original) or pick(sources) != snapshot { return 15 }
        if sources(0) == sources(2) or packet.source != glsl"null" { return 16 }
        if getData(packet) != json'null' { return 17 }
        let pair: List(Packet) = [packet, pack(original, original)]
        if pair(1).data != original or pair(1).source != snapshot { return 18 }
        if pair(0).source == carry(pair(0).data) { return 19 }
        return 0
    }
}
AX
run_tagged containers "$dir/containers.ax"

# Parse tagged syntax at declaration time even if the value is unused.
bad_declaration brokenJson "bad: Json = json'{oops}'"
bad_declaration commaJson 'bad: Json = json"[1,]"'
bad_declaration numberJson 'bad: Json = json"01"'
bad_declaration extraJson 'bad: Json = json"""true false"""'
bad_declaration opaqueJson 'bad: Snippet = json"[true,]"'
bad_declaration brokenSvg 'bad: Snippet = svg"<g></path>"'
bad_declaration badAttribute 'bad: Snippet = svg"<rect width=42/>"'
bad_declaration badElement 'bad: Snippet = svg"<unknown/>"'
bad_declaration plainJson 'bad: Json = "{}"'
bad_declaration plainSnippet 'bad: Snippet = "sample"'
bad_declaration otherTag 'bad: Json = sql"{}"'
bad_declaration snippetAsText 'bad: Text = sql"select 1"'
bad_declaration jsonAsText 'bad: Text = json"true"'
bad_declaration asNumber 'bad: Integer = json"0"'
bad_declaration asSet 'bad: Snippet = regex"abc"'
bad_declaration narrow 'bad: Snippet -> Json ! {} = { x => x }'
bad_declaration narrowAlias 'sample: Snippet = sql"{}"
bad: Json = -> sample'
bad_declaration wrongField 'Packet { data: Json }
bad: Integer -> Packet ! {} = { n => Packet(data: sql"{}") }'
bad_declaration wrongQuery 'bad: Text = matches("abc", regex"abc")'
bad_declaration badQuery 'bad: Bool = find("abc", regex"[")'
bad_body textEquality 'if opaque == "select 1" { return 1 }; return 0'
bad_body integerEquality 'if opaque != 1 { return 1 }; return 0'
bad_body jsonEquality 'if json"true" == true { return 1 }; return 0'
bad_body ordering 'if opaque < sql"z" { return 1 }; return 0'
bad_body arithmetic 'return opaque + 1'
bad_body print 'return line(opaque)'
bad_body counted 'return count(opaque)'
bad_body indexed 'return byteAt(opaque, 0)'
bad_body concatenated 'let value = join(opaque, "x"); return 0'
bad_body wrongList 'let words: List(Snippet) = ["x"]; return 0'
bad_body narrowLocal 'let item: Json = opaque; return 0'

cat > "$p/invalid.ax" <<'AX'
bad: Snippet = json'{"bad":}'
AX
cat > "$p/use.ax" <<'AX'
import { bad } from "./invalid.ax"
main: Integer -> Integer ! {} = { n => n }
AX
reject_tagged imported --project "$p" use.ax
grep -Fq 'invalid.ax' "$dir/imported.check"
grep -Fq 'axiomc 1:13 ' "$dir/wrongQuery.check"
bad_declaration wrongAlias 'sample: Snippet = sql"select"
bad: Json = -> sample'
grep -Fq 'axiomc 2:13 ' "$dir/wrongAlias.check"

# Typed constants may reference a known JSON literal through a broader
# declaration. Runtime arguments still cannot be narrowed this way.
cat > "$dir/tag-copy.ax" <<'AX'
sample: Snippet = json'{"n":15}'
typed: Json = -> sample
Field { value: Json = -> sample }
main: Integer -> Integer ! {} = {
    n => {
        if Field().value != typed or typed != sample { return 1 }
        return 0
    }
}
AX
run_tagged copied "$dir/tag-copy.ax"
# Constant folding must honor the completed scope, in either order.
bad_declaration earlier 'matches: Integer -> Integer ! {} = { n => n }
result: Bool = matches("a", regex"a")'
bad_declaration later 'result: Bool = find("a", regex"a")
find: Integer -> Integer ! {} = { n => n }'
grep -Fq 'axiomc 2:16  Constant pattern query conflicts' "$dir/earlier.check"
grep -Fq 'axiomc 1:16  Constant pattern query conflicts' "$dir/later.check"
cat > "$p/owned.ax" <<'AX'
inspect: Integer -> Integer ! {} = { n => n }
matches: Integer -> Integer ! {} = { n => n }
AX
cat > "$p/borrow.ax" <<'AX'
import { inspect as matches } from "./owned.ax"
decision: Bool = matches("a", regex"a")
main: Integer -> Integer ! {} = { n => n }
AX
reject_tagged importedQuery --project "$p" borrow.ax
grep -Fq 'borrow.ax axiomc 2:18  Constant pattern query conflicts' "$dir/importedQuery.check"
cat > "$p/own.ax" <<'AX'
import { matches as different } from "./owned.ax"
decision: Bool = matches("a", regex"a")
main: Integer -> Integer ! {} = {
    n => {
        if not decision { return 1 }
        return different(0)
    }
}
AX
run_tagged otherOwner --project "$p" own.ax
# The last closing quote can share the last packed word with both
# sentinels. Building the pattern must not touch the tail of the input.
cat > "$dir/start" <<'AX'
Key = regex"[a-z]+"
show: Key -> Integer ! {} = { text => count(text) }
main: Integer -> Integer ! {} = {
    n => {
        if final != json"true" or show("yes") != 3 { return 1 }
        return 0
    }
}
AX
tail='final: Json = json"true"'
padding=$((1939996 - $(wc -c < "$dir/start") - ${#tail}))
{ cat "$dir/start"; printf '%*s%s' "$padding" '' "$tail"; } > "$dir/boundary.ax"
run_tagged boundary "$dir/boundary.ax"
printf ' ' >> "$dir/boundary.ax"
reject_tagged extra "$dir/boundary.ax"
echo "$checks tagged literal checks passed on $platform"
