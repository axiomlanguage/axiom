#!/usr/bin/env bash
# Same compiler, target, disk scratch, CC and AXIOM_RUNNER as test-grid.sh.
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
dir=$(mktemp -d "$3/axiom-languages.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom languages for $platform in $dir"
checks=0

check_language() {
    local name=$1
    shift
    "$compiler" check "$@" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
}

run_language() {
    local name=$1 status=0
    shift
    check_language "$name" "$@"
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name.bin"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" < /dev/null > "$dir/$name.out" || status=$?
    if [[ $status != 0 || -s "$dir/$name.out" ]]; then
        echo "$name expected silent success, received status $status" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_compile() {
    local name=$1 status=0
    shift
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.err" || status=$?
    if [[ $status != 1 ]] || ! grep -Eq 'axiomc [0-9]+:[0-9]+' "$dir/$name.err" ||
       grep -Eq '^[[:space:]]*\.|^(_?main|Ax[^[:space:]]+):' "$dir/$name.err"; then
        echo "$name expected rejection before assembly, received status $status" >&2
        head -3 "$dir/$name.err" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_language() {
    local name=$1 status=0
    shift
    "$compiler" check "$@" > "$dir/$name.check" || status=$?
    if [[ $status != 1 ]] || ! grep -Eq 'axiomc [0-9]+:[0-9]+' "$dir/$name.check"; then
        echo "$name expected a diagnostic, received status $status" >&2
        head -3 "$dir/$name.check" >&2
        exit 1
    fi
    reject_compile "$name" "$@"
}

# An opaque constant can be narrowed when its original tag is known.
# Neither delimiter style nor the order of declarations changes identity.
# A literal without a tag is distinct from the same body with one.
cat > "$dir/literals.ax" <<'AX'
early: Snippet = markdown'# Notes'
Note = language"markdown"
Doc = Note
Title = language'''markdown'''
Page = language"html"
Query = language'a_19'
typed: Title = -> early
again: Doc = markdown"""# Notes"""
plain: Doc = "same"
other: Page = "same"
query: Query = a_19"ok"
same: (Note, Title) -> Bool ! {} = {
    (a, b) in (Doc, language"markdown") => a == b
}
selectNote: Bool -> Doc ! {} = {
    flag => {
        if flag { return markdown"# Notes" }
        return "same"
    }
}
acceptNote: language"markdown" -> Snippet ! {} = { item => item }
main: Integer -> Integer ! {} = {
    n => {
        if typed != again or early != typed or typed == html"# Notes" { return 1 }
        if plain != other or plain == markdown"same" { return 2 }
        if not same(selectNote(true), typed) or not same(selectNote(false), "same") { return 3 }
        let local = markdown"# Notes"
        if acceptNote(local) != early or acceptNote("same") != plain { return 4 }
        if query != a_19"""ok""" or query == a_1"ok" { return 5 }
        var current: Doc = "same"
        if current != plain { return 6 }
        current = typed
        if current != again { return 7 }
        current = "same"
        if current != other { return 8 }
        return 0
    }
}
AX
run_language literals "$dir/literals.ax"

# The type of a field, default, list item, return or parameter supplies
# a language context. Nested data must preserve both raw bytes and tag.
cat > "$dir/records.ax" <<'AX'
Note = language"markdown"
Same = language"markdown"
known: Snippet = markdown"sample"
Page {
    heading: Same = "Title"
    body: Note = -> known
}
Page initial { body = "plain" }
take: List(Note) -> Same ! {} = { items => items(1) }
make: Note -> Page ! {} = { body => Page(body: body, heading: "Title") }
main: Integer -> Integer ! {} = {
    n => {
        let docs: List(Same) = [markdown"sample", "plain"]
        let pages: List(Page) = [Page(), make(take(docs)), Page(body: markdown"plain")]
        if pages(0).body != known or pages(0).heading != initial.heading { return 1 }
        if pages(1).body != initial.body or pages(2).body == initial.body { return 2 }
        if make("plain").body != take([knownNote(n), "plain"]) { return 3 }
        let wide: List(Snippet) = [pages(2).body, docs(0)]
        if wide(0) != markdown"plain" or wide(1) != known { return 4 }
        return 0
    }
}
knownNote: Integer -> Note ! {} = { n => markdown"sample" }
AX
run_language records "$dir/records.ax"

# A checked Json always belongs to the json language. A plain literal
# in that language has no Json syntax guarantee. The same distinction
# applies to plain and explicitly tagged drawing source.
cat > "$dir/validated.ax" <<'AX'
Data = language"json"
Picture = language"svg"
literal: Data = json'{"a":1}'
validated: Json = -> literal
plain: Data = "not json"
description: Picture = "not markup"
drawing: Picture = svg'<g><path/></g>'
carry: Json -> Data ! {} = { x => x }
show: Picture -> Snippet ! {} = { x => x }
main: Integer -> Integer ! {} = {
    n => {
        if carry(validated) != literal or carry(json"1") != json'1' { return 1 }
        let raw: Data = "not json"
        if raw != plain or raw == literal { return 2 }
        if show(drawing) != svg"<g><path/></g>" { return 3 }
        if show("not markup") != description { return 4 }
        return 0
    }
}
AX
run_language validated "$dir/validated.ax"

# A union can accept general snippets and one precise language. The
# specific alternative wins for that tag. Others require the broad case.
cat > "$dir/union.ax" <<'AX'
Note = language"markdown"
Content = Snippet | Note | {missing}
kind: Content -> Integer ! {} = {
    item => match item: Content {
        broad in Snippet => 1
        precise in Note => 2
        missing => 0
    }
}
main: Integer -> Integer ! {} = {
    n => {
        if kind(markdown"title") != 2 or kind(missing) != 0 { return 1 }
        let wide: Snippet = markdown"title"
        if kind(wide) != 1 { return 2 }
        if kind(sql"select") != 1 { return 3 }
        return 0
    }
}
AX
run_language union "$dir/union.ax"

# Distinct projects share no compiler state. Inside one project, two
# modules can give differently named types the same exact language, or
# give the same name to different languages. A tag is not a function name.
p="$dir/project"
mkdir "$p"
cat > "$p/left.ax" <<'AX'
source: Snippet = markdown"from left"
Note = language"markdown"
send: Note -> Note ! {} = { x => x }
markdown: Integer -> Integer ! {} = { n => n + 10 }
AX
cat > "$p/right.ax" <<'AX'
Note = language"html"
Doc = language'markdown'
keep: Doc -> Doc ! {} = { value => value }
htmlNote: Note = html"from left"
AX
cat > "$p/use.ax" <<'AX'
import { Note as Word, source, send, markdown } from "./left.ax"
import * as Right from "./right.ax"
recovered: Right.Doc = -> source
main: Integer -> Integer ! {} = {
    n => {
        let text: Word = Right.keep(markdown"from left")
        if send(text) != recovered or text == Right.htmlNote { return 1 }
        if Right.keep(send("hello")) != send("hello") { return 2 }
        if markdown(32) != 42 { return 3 }
        return 0
    }
}
AX
run_language scoped --project "$p" use.ax
cat > "$p/wrong.ax" <<'AX'
import { send } from "./left.ax"
import { htmlNote } from "./right.ax"
main: Integer -> Integer ! {} = { n => { send(htmlNote); return 0 } }
AX
reject_language wrongScope --project "$p" wrong.ax
grep -Fq 'wrong.ax axiomc ' "$dir/wrongScope.check"

# The original library has an open conversion contract. Checking must
# name it, and programs can use the types without invoking a conversion.
check_language library --project "$repo" lib/languages.axiom
grep -Eq '(^| )open function html$' "$dir/library.check"
checks=$((checks + 1))
cp "$repo/lib/languages.axiom" "$p/languages.axiom"
{
    echo 'import { Markdown, Doc, Svg, Latex } from "./languages.axiom"'
    grep '^    folder: Svg = ' "$repo/lib/icons.axiom"
    cat <<'AX'
heading: Markdown = markdown"# Notes"
math: Latex = latex"\frac{1}{2}"
carry: Doc -> Markdown ! {} = { x => x }
main: Integer -> Integer ! {} = {
    n => {
        if carry(heading) != markdown'# Notes' { return 1 }
        if math == markdown"\frac{1}{2}" or folder == svg"<g/>" { return 2 }
        return 0
    }
}
AX
} > "$p/library.ax"
run_language imported --project "$p" library.ax
grep -Eq '(^| )open function html$' "$dir/imported.check"
# In --units the reader advances the source limit between inputs. The
# canonical tag intervals from the first unit must still be readable.
run_language grouped --units "$p/languages.axiom" "$p/library.ax"
grep -Eq '^unit 1 open function html$' "$dir/grouped.check"
cmp "$repo/lib/languages.axiom" "$p/languages.axiom"
cp "$repo/lib/icons.axiom" "$p/icons.axiom"
cat > "$p/icon-user.ax" <<'AX'
import { Icons } from "./icons.axiom"
import { Svg } from "./languages.axiom"
picture: Svg = -> Icons.folder
namespace Local {
    Drawing = language"svg"
    view: Drawing -> Snippet ! {} = { item => item }
}
main: Integer -> Integer ! {} = {
    n => {
        if Local.view(picture) != Icons.folder { return 1 }
        if Local.view(Icons.folderOpen) == picture { return 2 }
        return 0
    }
}
AX
run_language icons --project "$p" icon-user.ax
cmp "$repo/lib/icons.axiom" "$p/icons.axiom"
cat > "$p/open.ax" <<'AX'
import { html } from "./languages.axiom"
main: Integer -> Integer ! {} = { n => { html(markdown"# Notes"); return 0 } }
AX
check_language open --project "$p" open.ax
grep -Eq '(^| )open function html$' "$dir/open.check"
reject_compile open --project "$p" open.ax
grep -Fq 'Open function has no implementation' "$dir/open.err"
cat > "$p/wrong-open.ax" <<'AX'
import { html } from "./languages.axiom"
main: Integer -> Integer ! {} = { n => { html(html"<p/>"); return 0 } }
AX
reject_language wrongOpen --project "$p" wrong-open.ax
grep -Fq 'Incompatible or unsupported set or value' "$dir/wrongOpen.check"

# Invalid language names and tags, illegal narrowing and wrong operand
# kinds must fail at compilation. No test here runs an invalid program.
bad_declaration() {
    printf '%s\nmain: Integer -> Integer ! {} = { n => n }\n' "$2" > "$dir/$1.ax"
    reject_language "$1" "$dir/$1.ax"
}
bad_body() {
    printf '%s\n%s\nmain: Integer -> Integer ! {Terminal} = { n => { %s } }\n' \
        'Doc = language"markdown"' \
        'take: Doc -> Doc ! {} = { x => x }' "$2" > "$dir/$1.ax"
    reject_language "$1" "$dir/$1.ax"
    grep -Eq '^axiomc 3:[0-9]+  Incompatible or unsupported set or value$' "$dir/$1.check"
}

bad_declaration empty 'Bad = language""'
bad_declaration uppercase 'Bad = language"Markdown"'
bad_declaration number 'Bad = language"4th"'
bad_declaration underscore 'Bad = language"_x"'
bad_declaration punctuation 'Bad = language"mark-down"'
bad_declaration unicode 'Bad = language"français"'
bad_declaration escape 'Bad = language"one\ntwo"'
bad_declaration setAsValue 'bad: Snippet = language"markdown"'
bad_declaration tagAsSet 'Bad = html"title"'
bad_declaration mismatch 'bad: language"html" = markdown"body"'
bad_declaration prefix 'bad: language"note" = notes"body"'
bad_declaration otherCase 'bad: language"note" = Note"body"'
bad_declaration invalidJson 'bad: language"json" = json"[1,]"'
bad_declaration invalidSvg 'bad: language"svg" = svg"<g></path>"'
bad_declaration invalidPlain 'bad: language"markdown" = "\q"'
bad_declaration wrongNarrow 'known: Snippet = html"x"
bad: language"markdown" = -> known'
bad_declaration noJson 'value: language"json" = "true"
bad: Json = -> value'
bad_declaration jsonReturn 'bad: language"json" -> Json ! {} = { item => item }'
bad_declaration runtimeNarrow 'bad: Snippet -> language"markdown" ! {} = { item => item }'
bad_declaration wrongReturn 'bad: Integer -> language"markdown" ! {} = { n => html"title" }'
bad_declaration wrongUnion 'Note = language"markdown"
Content = Note | {missing}
bad: Integer -> Content ! {} = { n => html"other" }'
bad_declaration duplicateUnion 'Note = language"markdown"
Doc = language"markdown"
Content = Note | Doc'
bad_declaration badDefault 'Page { note: language"markdown" = html"heading" }'
bad_declaration badField 'Page { note: language"markdown" }
bad: Integer -> Page ! {} = { n => Page(note: html"heading") }'
bad_body wrongArgument 'let x = take(html"title"); return 0'
bad_body wrongLocal 'let x: Doc = html"title"; return 0'
bad_body wrongRebind 'var x: Doc = "title"; x = html"title"; return 0'
bad_body wrongList 'let xs: List(Doc) = [markdown"x", html"x"]; return 0'
bad_body wrongSnippet 'let x: Snippet = markdown"title"; let y: Doc = x; return 0'
bad_body numberValue 'let x: Doc = 1; return 0'
bad_body textValue 'let x: Text = "plain"; let y: Doc = x; return 0'
bad_body dynamicText 'let x: Doc = join("ti", "tle"); return 0'
bad_body textCompare 'let x: Doc = "plain"; if x == "plain" { return 1 }; return 0'
bad_body printed 'let x: Doc = "plain"; return line(x)'
bad_body counted 'let x: Doc = "plain"; return count(x)'
bad_body forged 'let x: Doc = "plain"; return x'
echo "$checks language checks passed on $platform"
