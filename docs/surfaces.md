# Surfaces: one tree, three ways to read and write it

An Axiom file is one tree. What is saved and committed is the **stored form**,
exactly the text `axiom fmt` writes. A **surface** is a way to show and to type
the same tree. Braces is the default stored form. Three surfaces exist:

| Surface | What it looks like | Status |
| --- | --- | --- |
| `braces` | Blocks in braces, four spaces per level. The stored form. | implemented |
| `lines` | Every line is complete on its own; `at <path>` says where the next lines go. Nothing is closed. | implemented |
| `indent` | A terminal colon opens an indented body. For a function body the terminal equals opens it instead. | implemented |

This is the first version of [sketch 20](sketch/20-surfaces.axiom) and
[sketch 24](sketch/24-stream.axiom). The pipe `|` of sketch 24 is left out: `|`
already means set union in annotations.

```sh
axiom view work.axiom --as lines            # print a file in the stream form
axiom view notes.lines --from lines         # read a stream text, print the stored form
axiom view - --from lines --as braces < x   # the same from standard input
```

`show` never writes. It exits 0 when the text reads, 1 when it does not (the
finding goes to standard error as `file:line:column: error [code] message`),
and 2 for usage or input errors. The editor (`axiom serve`) uses the same code
through WebAssembly on every keystroke.

## The tree

The tree is built from the stored form. It has three kinds of items:

- **Blank**: an empty line. The formatter allows at most one in a row, none at
  the start of the file and none right before a closing brace.
- **Block**: a line that ends in ` {` (one space, then the brace, nothing after
  it), whose head before the brace is balanced and has no comment, and whose
  matching `}` stands alone on its own line. Its children are the lines in
  between.
- **Statement**: everything else. A statement starts on a line of its own and
  continues over the following lines while a bracket, a string or a block
  comment it opened is still open. Comments on their own lines, `x {}` on one
  line, a text block `doc """ … """` and a list that spans lines are statements.
  Lines inside a string or block comment are kept byte for byte.

So comments and blank lines are part of the tree (rough edge 52 of the sketches),
and a block that does not have the canonical shape, for example `} else {` or a
head followed by a comment, is kept whole as one statement.

`@draft` files are not read: they may use syntax the language does not have,
and `fmt` does not touch them either. Files with carriage returns are refused,
as by `fmt`.

## The `lines` grammar

```text
text      = { item }
item      = blank | cursor | statement
blank     = a line with nothing but spaces and tabs
cursor    = "at" [ path ]                  (alone on its line, no comment)
path      = segment { "." segment }
segment   = identifier | string | "#" number
statement = one or more lines; it ends where its brackets, strings and comments are closed
```

- Lines are read top to bottom. They go to the **current block**; at the start
  that is the top of the file.
- `at <path>` makes the block the path names the current block. `at` alone goes
  back to the top of the file. A cursor can name a block again later and add
  to it.
- A path starts at the top of the file. A **name** segment picks the one child
  with that name; a **`#n`** segment picks the n-th child that is not a blank line.
  A name that more than one child has is refused with the position to use.
- The **name** of a statement or block head, from its first line: `x` for
  `x: …` and `x = …`; otherwise the last of the leading identifiers and one-line
  strings (`Axiom` for `project Axiom`, `"shop"` for `channel "shop"`). The
  state that is, written without a name, is named `now` (`now Editor`). Lines
  without such a start have no name and are reached by position.
- A cursor that names a one-line statement without a comment turns it into a
  block: `channel "web"` followed later by `at "shop"."web"` is the same as
  `channel "web" {` … `}`. Anything else (a multi-line statement, a comment on
  the line) cannot hold lines and is refused.
- A cursor can only name something that is already there. Lines for a node
  that comes later are not held open; the order is fixed (rough edge 72).
- A statement whose first token is `at`, or that starts with `\`, is written
  with one leading `\`. `\at: Node` is the statement `at: Node`.
- Blank lines right before a cursor only separate sections and are not kept.
  Other blank lines are blank lines of the current block.
- Indentation in `lines` carries no meaning; the stored form gets its
  indentation from the tree. The one exception are lines inside a string or a
  block comment: `fmt` keeps them byte for byte, so `lines` shows them as they
  are stored. A `doc """` text two blocks deep therefore keeps its eight
  spaces in the stream view and looks shifted. Taking that
  indentation away and adding it back would only be exact for texts whose
  every line has it; doing it for some texts and not for others would need a
  mark in the stream text, so it is not done in this version.

Printing writes the top-level lines first, then for every block in order (a
block before its own children) one blank line, `at <path>` and its lines. A
block is shown as its head without the brace. A path segment is the name when
no sibling has the same name, otherwise `#n`.

```text
braces                       lines
project "shop" {             project "shop"
    channel "web" {
        replicas 2           at "shop"
    }                        channel "web"
    uses "cart"              uses "cart"
}
                             at "shop"."web"
                             replicas 2
```

## The `indent` grammar

A head ending in `:` or `=` opens a body on the following indented line. A colon
followed by a set on the same line remains an annotation. Use spaces for
indentation (the printer uses four), and dedent to a previous level. An
empty body still uses braces. Balanced multiline statements, comments and
strings keep the same meaning.

## Saving another surface

Set `stored = indent` or `stored = lines` in the root `axiom.axiom` to make
`check` and `verify` read that surface. The folder editor reads it too
and writes it back on save; it shows the nested, the indented and the stream
view of every file, whichever is stored. The settings file itself remains in braces.

To migrate existing braces files, run `axiom fmt . --from braces --check` first
to list what would change, then `axiom fmt . --from braces` once with the
new setting present. With no `stored` setting files remain in braces; use
`axiom view FILE --as indent` for conversion without writing. A conversion that
does not round-trip is rejected, and drafts are not changed.

## Laws

They are tests in `crates/axiom-core/src/surface/tests.rs`, over every file in
the repository and over 40 000 generated texts:

- `parse(s, print(s, tree)) = tree` for all three surfaces.
- The stored text of a tree is formatted: `print(braces, tree) = format(print(braces, tree))`.
- Reading a text in `braces` and printing it in `braces` gives `format(text)`;
  translating a file to `lines` and back gives the same bytes as `axiom fmt`.
- A text that reads in `lines` reads to a tree for which every law above holds.

A `lines` text is read by building the braces text it stands for and reading
that, so both surfaces share the formatter's normal form.

## Findings in a surface

A finding points into the stored text. Reading a text in a surface also gives,
for every stored line, the line of that text it came from and both
indentations, so a finding is shown at its place in the text the reader sees
(rough edge 53). A text that does not read gives one finding at its place in
that text: an open bracket, string or comment, a closing bracket without an
opening one, a cursor that is not a path (`cursor`) or names nothing that can
hold lines (`cursor-target`).

## Not in this version

- The pipe `|` (one step deeper on the same line).
- Lines that arrive before the node they belong to (rough edge 72).
- Saying "finished" in a stream (rough edge 74): a `lines` text is always read
  as a whole.
- Checking a text while it is written, rule by rule (rough edge 70): the editor
  checks the whole text after every change.
