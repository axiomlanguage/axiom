# Text constraints in native Axiom

Use `axiomc values` on one file or `axiomc workspace` on a project with
imports. Both count checked, open and invalid assignments separately.
For compiled programs see [Executable checks](#executable-checks) below.

```sh
target/native/axiomc values examples/foreign.axiom
target/native/axiomc workspace . lib/icons.axiom
target/native/axiomc workspace . web/editor.axiom
```

The first source checks a color, two Boolean queries, a JSON object and
a shader. The second loads the icon library and its language declaration.
The third follows three standard library imports from the editor. All
three sources have zero open assignments with this reader. These checks exclude
executable bodies and browser behavior.

## Text sets in Axiom

```axiom
Hex = Text("#", {"0".."9", "a".."f", "A".."F"} * {3, 6, 8})
accent: Hex = "#86d9ea"
Length = Text({"0".."9"} * 1.., [".", {"0".."9"} * 1..] * 0..1, "px" | "pt" | "em" | "rem" | "%")
```

A Text set matches the whole input. Commas put parts in order.
Braces select a single character from inclusive scalar ranges. A bar
selects a whole alternative. Brackets group a sequence. Multiply any
part by a count, a finite set of counts or a range of counts. In Hex,
only the digits repeat. Length allows an optional fractional part.
The library uses these operations directly. The compiler builds the
transition graph without constructing or parsing a regular expression.

Inside Text, quotes enclose nonempty literal runs without escapes.
Use scalar numbers in braces for control characters. For example,
`0..1114111 \ {10}` accepts one scalar other than a line feed. Groups
may nest 32 levels. Explicit counts stop at 1,000. The execution and
structural limits below also apply to these graphs.

## Inline regex compatibility

The CLI and editor translate the supported inline syntax to
Axiom patterns. They use the same Unicode tables as the native compiler.
An unsupported expression produces a diagnostic. A search that exceeds
its budget stays undecided. Every build checks type membership with
Axiom patterns, including types imported from inline regex.

```axiom
Key = regex"[A-Z]-[0-9]{2}"
code: Key = "M-15"
whole: {false} = matches("M-15", regex"[0-9]+")
part: {true} = find("M-15", regex"[0-9]+")
```

A regular expression denotes a set of complete strings. A search may
begin at any character, including the end of an empty string. The pattern
body is raw. Double-quoted candidates decode JSON escapes, including
surrogate pairs. Single-quoted candidates keep unknown escapes. A literal
dot matches a period when escaped. An unescaped dot matches any one
Unicode scalar except a line feed. The reader understands grouping,
alternatives, classes, anchors, repetition, literal characters, whitespace
and its complement. For text, `\d` includes all 760 decimal digits in
Unicode 16. The 144,667 characters in `\w` include alphabetic characters,
marks, decimal digits, connector punctuation and join controls.
Their complements are `\D` and `\W`. A superscript such as `²` is a number
but fails `\d`. Filename patterns retain ASCII shorthand classes. They
also have separate rules for escapes, whitespace, the dot and empty
repetitions.

The reader accepts patterns of at most 4,096 body bytes and 2,048 scalars,
with up to 700 nodes, 32 group levels and explicit counts up to 1,000.
The input to a query is at most 512 scalars. All starting positions share
a budget of 200,000 matcher steps and class comparisons. There are at most
1,158 pending frames. Unsupported forms, including flags, named groups and
Unicode properties, and exhausted searches can stay open.

The direct editor reader also estimates repeated syntax before
publishing a document. Its budget is 512 units. A word escape costs
192, a decimal escape 128 and a whitespace escape 24. A plus shares
the last required copy with the loop. The reader can accept the ticket
pattern directly and still defer a larger expression such as `\w{3}`
to the existing core. These weights bound the editor's accepted
profile. They do not measure the other engine's exact memory use.

## Tagged values

```axiom
Note = language"markdown"
title: Note = markdown"# The sample"
data: Json = json'{"name":"Axiom","count":3}'
mark: language"svg" = svg"<circle cx='6' cy='6' r='3'/>"
```

Single-line plain text belongs to any language. A tagged literal carries
its language. Ordinary ASCII identifiers may introduce a tag. The reader
leaves other spellings open. For a typed assignment, `Snippet` accepts
tagged bodies and `Json` requires a JSON tag and a syntactically complete
value. JSON checks leave object keys in order and read numbers without
converting them to a machine type. Duplicate keys and syntactically
complete surrogate escapes are permitted. Neither consumes extra storage
for decoded values.

The checker reads tagged SVG bodies as drawing fragments. It checks tag
balance, drawing element names, quoted attributes and restrictions on
links and resource references. Only 65,536 body bytes are allowed.
Both JSON and SVG checks stop with an open result beyond 64 nested
containers. Other tags have no content parser. No snippet is executed.
This check covers supported literal assignments. It cannot certify an
arbitrary string for insertion into a page. The [SVG exporter](../docs/icons.md)
separately builds markup from shape declarations.

For the focused tests, create the scratch directory and run
`compiler/test-pattern-values.sh target/native/axiomc target/native-tests`.

## Executable checks

The [badge example](text-sample.ax) combines a label constraint with the
standard `Version` and `Hex` types. It builds the label and version with
`join`. A call to `find` decides whether the version is a preview.

~~~sh
target/native/axiomc compile --project . compiler/text-sample.ax > target/badge.s
cc target/badge.s -o target/badge
target/badge
~~~

The first line is `axiom2 1.2.3-rc.1 #2685d7`. The second is `Preview`.

~~~axiom
Letters = regex"[A-Za-z]+"
Lower = regex"[a-z]+"
Private = regex"(new|draft)"
Label = (Letters & Lower) \ Private
Code = Label | regex"[0-9]{2}"
word: Code = "sample"
whole: {false} = matches("x42", regex"[0-9]+")
part: {true} = find("x42", regex"[0-9]+")
~~~

An alias shares the type. An intersection and difference bind before a
union. These operations on regular sets preserve the original text.
A union with a different payload type, such as `Hex | ColorName`, keeps
its tagged alternatives. For that union pass an explicitly typed `Hex` or
a member of `ColorName`.

A nonempty set of double-quoted single-line literals also constrains
`Text`. For example, `Status = {"ok", "a.b", ""}` admits just those
three strings. The period is literal. Escapes have the same meaning as
in ordinary Axiom text. Repeated values and spelling order do not change
membership. Use the same order when repeating an inline type in a
binder, or name the type once. Single-quoted sets are outside this grammar.

The compiler checks constants by their interned literal numbers. It
checks computed values by comparing complete byte sequences. A joined
string need not have the same storage as the matching literal. A union,
intersection or difference can combine such a set and a regular pattern.
Each listed string counts toward the 255 leaves of the combined expression,
including repetitions. A list has at most eight levels of union nodes.
Both branches of a comparison retain the original input.

The executable grammar uses double-quoted patterns. The body is raw.
A match checks the whole candidate. A search may begin at any boundary.
The operations accept a text expression and a literal pattern. Top-level
queries require a text literal. If a declaration or import owns the query
name, the compiler refuses to fold that call, regardless of declaration
order. A failing constant stops the compiler.
At runtime, a failed type constraint exits with status 70 before passing
the invalid value to the next operation. A search or match by itself
returns a Boolean. The dot, literals and ranges use Unicode scalars.
The [ticket example](browser/ticket.ax) checks `Zürich-٤٢` against
`regex"\w+-\d{2}"`. A failed match yields false. Assigning the same
invalid candidate to a constrained type still fails before use.
Short-circuited expressions leave their inputs untouched.

For ASCII, [the compiler](pattern-fragments.ax) splits transitions at
the required property boundaries. Other scalars use a [binary search](pattern-unicode.ax)
over sorted endpoints. The compiler emits each requested table once
in the immutable text pool. The search runs before state dispatch.
Each explicit interval needs at most three representatives, for decimal
digits, remaining word characters and other scalars. Only reachable
classes contribute transitions. A separate end marker sorts after every
character. This keeps Unicode tables out of individual states.

The compiler builds a graph, follows its silent edges and generates one
case per reachable set of states. Matching runs with ordinary verified
branches, local slots and checked byte reads. The program never borrows
the caller's mutable store. Pattern input is limited to 512 scalars
and 2,048 bytes, 300 syntax nodes, 32 group levels, 4,096 atom visits
while expanding repetitions, 256 graph states and 512 reachable sets.
The set expression may have 48 levels and 255 pattern leaves. A check
uses five temporary local slots and must also fit the program's
instruction and label budgets. The dynamic candidate can exceed the
structural reader's 512-scalar limit.

The compiler also reads the unchanged [foreign example](../examples/foreign.axiom).
Tagged values such as `json'{"count":3}'` and `glsl"void main() {}"`
are opaque. Compiled code may compare them or pass them through fields,
lists, calls and returns. Distinct raw spellings of equivalent JSON objects
remain distinct. The tag and exact body bytes determine equality within a
program. The quote style and delimiter width do not. The compiler checks
JSON and SVG before accepting these tagged literals. Other admitted tags
carry source as data. A tag never enables an extra host effect.

## Language sets in executable code

```axiom
Note = language"markdown"
Doc = Note
title: Doc = markdown"# Notes"
untagged: Note = "Notes"
identity: Note -> Snippet ! {} = { body => body }
```

A language name starts with an ASCII lowercase letter. The remaining
characters may also be digits or underscores. Aliases and repeated
declarations of the same language share one descriptor across files.
The literal includes its raw tag and body. An ordinary double-quoted
literal in a language position gets an empty tag and can belong to any
language. Its identity remains distinct from explicitly tagged text.
An arbitrary runtime Text cannot be converted to a snippet.

A known constant may be narrowed after checking its actual tag. A
runtime Snippet cannot be narrowed this way. A checked Json may be
used in `language"json"`. That language can also hold an untagged
literal, so a value of that type carries no automatic JSON guarantee.
A typed union prefers the exact language payload and can otherwise
wrap it as Snippet. The compiler neither renders nor executes such a
payload. See [editor-settings.ax](editor-settings.ax) for an example
using the unchanged SVG library and editor settings.
