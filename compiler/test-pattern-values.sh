#!/usr/bin/env bash
# Check the same typed assignments as an isolated document and as a
# workspace entry. Open results are counted separately from valid values.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-pattern-values.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
p="$dir/models"
mkdir "$p"
echo "Pattern checks in $dir"
checks=0

expect() {
    local name=$1 code=$2 mode=$3 summary=$4 status=0
    shift 4
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$mode" "$@" > "$dir/$name.$mode" || status=$?
    if [[ $status != "$code" ]] || ! grep -Fxq "$summary" "$dir/$name.$mode"; then
        echo "$name $mode expected exit $code and $summary, got $status" >&2
        head -10 "$dir/$name.$mode" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

model() {
    local name=$1 checked=$2 open=$3 failures=$4 bad=0 code=0 field mode
    shift 4
    cat > "$p/$name.ax"
    : > "$dir/$name.errors"
    for field in $failures; do
        printf '%s\n' "$field" >> "$dir/$name.errors"
        bad=$((bad + 1))
        code=1
    done
    expect "$name" "$code" values "scalar assignments only: checked $checked, open $open, invalid $bad" "$p/$name.ax" "$@"
    expect "$name" "$code" workspace "scalar values checked $checked, open findings ${workspace_open:-$open}, invalid values $bad" "$p" "$name.ax"
    for mode in values workspace; do
        awk '/invalid-value/ {print $NF}' "$dir/$name.$mode" | diff -u "$dir/$name.errors" -
    done
}

# The three original regex cases in examples/foreign.axiom, plus
# deliberately wrong annotations to distinguish both Boolean outcomes.
model queries 5 0 'bad wrong wrongFind' <<'AX'
Color = regex"#[0-9a-fA-F]{6}"
accent: Color = "#86d9ea"
bad: Color = "prefix#86d9ea"
whole: {false} = matches("x42", regex"\d+")
part: {true} = find("x42", regex"\d+")
wrong: {true} = matches("x42", regex"\d+")
wrongFind: {false} = find("x42", regex"\d+")
anchored: {false} = find("x42", regex"^\d+$")
boolean: Bool = matches("42", regex"\d+")
AX

# An alias reuses its defining scope. Compose with finite sets and
# other patterns, both in direct annotations and in an instance field.
model domains 9 0 'long forbidden unlisted' <<'AX'
Word = regex"[a-z]+"
Alias = Word
Short = Alias & regex".{1,3}"
Allowed = Short \ regex"no"
Tint = regex"#[a-f]{3}" | {plain}
Paint { tone: Tint }
lower: Alias = "hello"
short: Short = "yes"
long: Short = "hello"
ordinary: Allowed = "ok"
forbidden: Allowed = "no"
choice: Tint = plain
quoted: Tint = "plain"
chosen: Tint = "#ace"
unlisted: Tint = "#ABC"
Paint sample { tone = "#abc" }
source: Text = "yes"
via: Short = -> source
AX

# Only a quoted literal is a string. A bare unresolved word might be a
# reference. The three reserved scalar words in quotes remain text too.
model literals 4 1 'boolean number nil' <<'AX'
literal: regex"red" = "red"
bare: regex"red" = red
reserved: regex"true" = "true"
negative: regex"false" = "false"
nothing: regex"null" = "null"
boolean: regex"true" = true
number: regex"[0-9]+" = 123
nil: regex"null" = null
AX

# A pattern body is raw, while the candidate is a decoded string.
# Double quotes use JSON escapes. Single quotes retain a literal \u.
model escaped 11 0 'singleUnicode dot' <<'AX'
letter: regex"A" = "\u0041"
slash: regex"\\" = "\\"
quote: regex"'" = '\''
singleUnicode: regex"q" = '\u0071'
spaces: regex"a\sb\sc" = 'a\tb\rc'
double: {true} = matches("a\"b", regex'a"b')
pair: regex"." = "\uD83D\uDC1D"
newline: regex"[^\n]+" = "garden"
dot: {true} = matches("\n", regex".")
notNewline: {false} = matches("\n", regex"[^\n]")
unicodeSpace: {true} = matches("\u2003", regex"\s")
line: {true} = find("a\nb", regex"\s")
comma: {true} = find("a,b", regex",")
AX

model classes 10 0 'punctuation prefix suffix' <<'AX'
ascii: regex"\w+" = "AZ_9"
digits: regex"[\d]{2}" = "42"
negative: regex"\D\W\S" = "Z!2"
punctuation: regex"\w+" = "a-b"
greek: regex"[α-ω]{2}" = "αβ"
emoji: regex".." = "🙂🙃"
special: regex"a\.b" = "a.b"
space: regex"\s" = "　"
empty: {true} = matches("", regex"")
end: {true} = find("abc", regex"$")
choice: regex"a|ab" = "ab"
prefix: regex"\d{2}|no" = "x12"
suffix: regex"\d{2}|no" = "not"
AX

# Compare an explicit values binding with the embedded standard library.
model library 11 0 'badHex badUrl badPath badVersion' axiom:values "$repo/lib/values.axiom" <<'AX'
import { Hex, Color as Ink, Url, Email, Length, Duration, Path, Bytes, FileMode, Version, Revision } from "axiom:values"
accent: Ink = red
ink: Ink = "#ff0000"
url: Url = "https://example.com/a"
email: Email = "me@example.net"
length: Length = "2.5rem"
period: Duration = "4ms"
path: Path = "name.ext"
version: Version = "1.2.3-rc.1+build.2"
revision: Revision = "1ba44d5"
size: Bytes = "3.5MiB"
permissions: FileMode = "0644"
badHex: Hex = "#fff!"
badUrl: Url = "https://a b"
badPath: Path = "one\ntwo"
badVersion: Version = "01.2.3"
AX

# Limits count Unicode scalar values. One supplementary character is
# one position even though it occupies four input bytes. Zero repetitions
# let a full-length pattern use fewer than the parser's 700 nodes.
wide=$(printf '%0512d' 0 | sed 's/0/🌊/g')
full=$(printf '%0512d' 0 | sed 's/0/a{0}/g')
model bounds 3 3 '' <<AX
fits: regex"🌊{512}" = "$wide"
over: regex".*" = "${wide}x"
tooLong: Bool = find("${wide}x", regex"x")
pattern: regex"$full" = ""
excess: regex"${full}b" = "b"
again: regex"b" = "b"
AX

# Unsupported pattern syntax, nonliteral queries and exhausted
# backtracking are open. The following match must still use a fresh budget.
# A nonliteral call leaves one scalar open. The workspace reports the
# two unresolved names at their own locations instead of a generic count.
workspace_open=5 model undecided 1 4 '' <<'AX'
folded: regex"(?i)blue" = "BLUE"
property: regex"\p{Greek}+" = "α"
computed: Bool = find(someText, regex"ok")
budget: regex"^(a+)+$" = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab"
valid: regex"blue" = "blue"
AX
printf 'find\nsomeText\n' > "$dir/undecided.names"
awk '/missing-reference/ {print $NF}' "$dir/undecided.workspace" | diff -u "$dir/undecided.names" -

# Decimal, word and their complements apply to Unicode text. A lone
# surrogate and a nested intersection still have no admitted answer.
model unicode 11 2 'superscript space letter' <<'AX'
digit: regex"\d+" = "١٢"
word: regex"\w+" = "Tür"
nonWord: regex"\W+" = "🐝"
nonDigit: {true} = find("é", regex"\D")
decoded: regex"\w+\d" = "e\u0301\u200C\u200D\u0661"
math: regex"[\d]+" = "\uD835\uDFCE"
inverted: regex"[^\W\d]+" = "東京"
either: regex"[\D\d]+" = "αβ①２"
search: {true} = find("🌊東京-٤٢", regex"\w+-\d{2}$")
noMatch: {false} = matches("ä🦀", regex"\w+")
superscript: regex"\d" = "²"
space: regex"\w" = "　"
letter: regex"\W" = "ß"
surrogate: regex"." = "\ud800"
unsupportedSet: regex"[a-z&&[^aeiou]]" = "x"
after: regex"." = "α"
AX

# Text patterns can count empty repetitions toward a required minimum.
# The filename dialect has its own rule for progress through a basename.
model nullable 4 0 '' <<'AX'
optional: regex"(a?)+b" = "b"
empty: regex"(a|){2}b" = "ab"
emptyRepeat: {true} = matches("", regex"(a?)+")
nestedOpt: regex"(a*){2}b" = "b"
AX

# Foreign source is never executed. Check the language separately from
# syntax and make sure a plain quoted text is allowed in either language.
model tags 8 5 'word wrong badString badJson badNumber' <<'AX'
Markdown = language"markdown"
Doc = Markdown
Html = language"html"
Highlight { source: Doc }
Highlight readme { source = markdown"# Axiom" }
plain: Html = "<p>Hello</p>"
word: Text = glsl"void main() {}"
wrong: Doc = html"hello"
badString: Snippet = "plain"
badJson: Json = sql"select"
badNumber: language"html" = 1
metadata: Snippet = json'{"x":17}'
again: Json = -> metadata
shader: Snippet = glsl"void main() {}"
fragment: language"json" = json'[true, false]'
choice: Html | Markdown = html"hello"
block: Text = """body"""
unknownTag: Snippet = 🌊"hi"
invalidEscape: Doc = "\q"
malformed: Snippet = "\q"
longText: Doc = """body"""
notJson: Json = """abc"""
AX

model drawings 5 0 'link event code load missing close stray repeated' <<'AX'
Picture = language"svg"
ok: Picture = svg"<svg><g><circle r='3'/></g></svg>"
gradient: Picture = svg"<path fill='url(#light)'/>"
caption: Picture = svg"<text>Hello <tspan>world</tspan></text>"
comment: Picture = svg"<!--hi--><rect/><title>box</title>"
many: Snippet = svg"<g/><path/><line/><ellipse/>"
link: Picture = svg"<path href='elsewhere'/>"
event: Picture = svg"<g onLoad='action()'/>"
code: Snippet = svg"<script/>"
load: Picture = svg"<path fill='url(elsewhere)'/>"
missing: Picture = svg"<g><circle/>"
close: Picture = svg"<g></rect>"
stray: Picture = svg"hello<g/>"
repeated: Picture = svg"<g></g></g>"
AX

model json 8 0 'empty trailing badWord plus leadingZero point exponent badEscape badUnicode notClosed bareKey missingColon missingValue trailingObject trailingArray missingComma' <<'AX'
// The first eight Json assignments are syntactically valid.
// Duplicate object keys and unpaired Unicode escapes are accepted
// because syntax validation does not construct a map or String.
object: Json = json'{"title":"Axiom","flags":[true,false,null],"empty":{}}'
array: Json = json"""
[
    {"label": "café 🐝", "nums": [0, -0, 0.05, -7.5E-3, 2e+10]},
    []
]
"""
word: Json = json'true'
nothing: Json = json'  null  '
escapes: Json = json'"\"\\\/\b\f\n\r\t\u00af\uD83D\uDC1D"'
duplicates: Json = json'{"x":0,"x":1}'
surrogate: Json = json'"\ud800"'
huge: Json = json'99999999999999999999999999999999e9999999999999'

// The next sixteen each produce invalid-json. None is budget-open.
empty: Json = json'   '
trailing: Json = json'false true'
badWord: Json = json'Null'
plus: Json = json'+1'
leadingZero: Json = json'-01'
point: Json = json'1.'
exponent: Json = json'5E-'
badEscape: Json = json'"\q"'
badUnicode: Json = json'"\u12x4"'
notClosed: Json = json'"unfinished'
bareKey: Json = json'{unquoted:1}'
missingColon: Json = json'{"k" 1}'
missingValue: Json = json'{"k":}'
trailingObject: Json = json'{"k":0,}'
trailingArray: Json = json'[0,]'
missingComma: Json = json'[0 true]'
AX

# A resource limit stays open. It is never turned into a successful check.
left=$(printf '%064d' 0 | sed 's/0/[/g')
right=$(printf '%064d' 0 | sed 's/0/]/g')
openTags=$(printf '%064d' 0 | sed 's/0/<g>/g')
closeTags=$(printf '%064d' 0 | sed 's|0|</g>|g')
spaces=$(printf '%65532s' '')
model limits 3 2 'overflow' <<AX
nested: Json = json'$left$right'
deeper: Json = json'[$left$right]'
groups: Snippet = svg"$openTags$closeTags"
deeperGroups: Snippet = svg"<g>$openTags$closeTags</g>"
full: Snippet = svg"<g/>$spaces"
overflow: Snippet = svg"<g/> $spaces"
AX

expect foreign 0 values 'scalar assignments only: checked 5, open 0, invalid 0' "$repo/examples/foreign.axiom"
# Count declarations in the actual icon pack and editor settings. The
# editor imports the same pack from the compiler's library snapshot.
bindings='^[[:space:]]*[A-Za-z][[:alnum:]_]*: [A-Za-z][[:alnum:]_]* = '
icons=$(grep -Ec "$bindings" "$repo/lib/icons.axiom")
editor=$(grep -Ec "$bindings" "$repo/web/editor.axiom")
expect icons 0 workspace "scalar values checked $icons, open findings 0, invalid values 0" "$repo" lib/icons.axiom
expect editor 0 workspace "scalar values checked $((icons + editor)), open findings 0, invalid values 0" "$repo" web/editor.axiom
expect projects 0 workspace "scalar values checked $((icons + 7)), open findings 0, invalid values 0" "$repo" examples/project-icons.axiom

# The filename pattern must survive both success and failure of text
# matches, for each loaded row and for the files that follow it.
folder="$dir/folder"
mkdir "$folder"
cat > "$folder/axiom.axiom" <<'AX'
Names = regex"[a-z]+\.ax"
Axiom { files = Names }
AX
cat > "$folder/entry.ax" <<'AX'
import { Key } from "./keys.ax"
key: Key = "M-15"
probe: {true} = find("xx12", regex"\d{2}")
AX
cat > "$folder/keys.ax" <<'AX'
Key = regex"[A-Z]-\d{2}"
local: Key = "K-02"
AX
expect folder 0 workspace 'scalar values checked 3, open findings 0, invalid values 0' "$folder" entry.ax
grep -Fxq 'settings errors 0' "$dir/folder.workspace"
cp "$folder/keys.ax" "$folder/Bad.ax"
expect filename 1 workspace 'scalar values checked 4, open findings 0, invalid values 0' "$folder" entry.ax Bad.ax
grep -Fq 'Bad.ax:0  file-name does not match' "$dir/filename.workspace"
grep -Fxq 'settings errors 1' "$dir/filename.workspace"
printf 'wrong: Key = "bad"\n' >> "$folder/keys.ax"
expect changed 1 workspace 'scalar values checked 3, open findings 0, invalid values 1' "$folder" entry.ax
grep -Fq 'invalid-value wrong' "$dir/changed.workspace"
grep -Fxq 'settings errors 0' "$dir/changed.workspace"
echo "$checks pattern value checks passed"
