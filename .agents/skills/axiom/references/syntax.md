# Syntax reference: current structural subset

This reference describes the **0.6 implementation**. The [algorithm guide](algorithms.md)
teaches the accepted case/sequence design separately; it must not be inferred
from the fact that the tokenizer recognizes `=>` or that a file has no findings.
Use [modeling](modeling.md) to choose the correct kind of declaration.

## Lexical notation and values

Use ordinary keyboard-typable ASCII operators and builtin names in new Axiom source.
Legacy Unicode syntax is still read for compatibility; do not rewrite old user
files during validation. Names may contain Unicode letters in the parser, but
new teaching examples use simple ASCII identifiers. Prose need not be ASCII.

Statements end at a newline or semicolon. Structural blocks use braces. Comments
are `// ...` or `/* ... */`. Identifiers are case-sensitive, start with a letter or
`_`, then contain letters/numbers/`_`. Hyphens are not part of identifiers. Avoid
keywords as new declaration names. Quoted strings use single/double quotes;
`doc` can use triple double quotes for multiline text. Prefer ordinary double
quotes with normal escapes in configuration.

```axiom
Mode = {fast, safe}
RetryCount = {0, 1, 2, 3}
config SaveOptions {
    mode: Mode = safe
    retries: RetryCount = 2
    enabled: Bool = true
    label: Text = "Save notes"
}
```

`name = value` declares a value; `name: Domain = value` also supplies its allowed
set. `name: Domain` may remain unassigned. `const Name = ...` and
`value Name = ...` are also recognized declarations. A finite state's bare name
is a value when it belongs to the annotated set; do not create a dummy declaration
for every state. Strings, numbers, booleans and null are distinct values.

## Domains and set operations

| Spelling | Meaning / current boundary |
| --- | --- |
| `{saved, invalid}` | Finite set of state literals |
| `{}` | Empty set; `! {}` is a pure contract |
| `A \| B` | Set union; finite literal-set checks supported |
| `A & B` | Intersection; finite literal-set checks supported |
| `A \ B` | Difference; finite literal-set checks supported |
| `(A \| B)` | Explicit grouping |
| `Text` / `String` | String-valued scalar constraint |
| `Bool` | Boolean-valued scalar constraint |
| `Number` | Numeric scalar constraint |
| `Integer` | Integral scalar constraint |
| `Natural` | Non-negative integral scalar constraint, including zero |
| `10..120`, `0..`, `..0` | A range of numbers, both ends among them; an end left out is open. Checked |
| `10..120 by 2`, `Natural by 2` | Every nth number counted from the lowest (from zero where nothing is lowest): a step, so "even" or "divisible by 5". Checked, also with `&` and `\` |
| `Draft` | A name alone on a line: an opaque named domain; fields/representation remain unspecified |
| `2 of Color` | Every choice of two members of a finite set, order not counted; a value is `white + black` |

The current scalar checker understands finite sets/operations, references to
supported domains, and the listed builtin scalar families. Do not extrapolate
that to general type-level computation. A parsed `Draft | {null}` contract does
not prove subtyping, case coverage or result compatibility. `List`, `Set`, `Unit`
and `Dist` are recognized names, **not evidence of implemented generic, unit-value
or probability semantics**. `List(Natural)` belongs to the accepted algorithm
design, not a fully validated generic type system.

A set made of sets is written with round brackets only: `List(Order)`,
`Set(Node)`, `Grid(Number)`. `List<Order>` is an error (`angle-brackets`).
Operators keep one meaning: `|`, `&`, `\` on sets; `+ - * / %` and comparisons
on numbers (`+` also joins two lists); `and`, `or`, `not` on Bool; a text has no
operator, so `axiom gen`
leaves `+` or `-` of two texts open.

Store operators as signs. In the web editor and VS Code personal view,
`notation = en` displays `->` as `to`, `!` as `does`, `|` as `union` and `+` as
`plus`. Personal settings in `~/.config/axiom/axiom.axiom` can replace a
word with `signs { "->" = "nach" }`. Use one word per sign. A field named
`plus` keeps its spelling. Personal edits must round-trip exactly.

What each sign means on which kind of value stands in `axiom:operators`
(lib/operators.axiom). On a set of numbers, `+`, `-` and `*` with a number on
the right work on each member: `Shifted = 0..10 + 10` is `10..20`.

### Combinations

`N of Set` stands alone as a domain or behind a name (`Paws = 2 of Color`); it
is not combined with `|`, `&` or `\`. A value of it is written as its members
joined by `+` in any order, and `axiom check` reports `invalid-value` when that
is no combination of the set. A function or a `match` over it is routed by
properties, one per case, instead of one case per combination:

```text
look: 2 of Color -> {plain, mixed, loud} ! {} = {
    red => loud                 // red is among them
    same, not red => plain      // all are one member, and none is red
    white, black => mixed       // white is among them and black is
}
```

A member alone: it is among them. `same`: all are one member. `a + b`: exactly
that combination. `not` turns a word around, a comma means and. Every
combination must be taken by exactly one case; write `same, not red` rather
than rely on an order of the cases. The editor counts this and shows what is
open or taken twice; no command reports it, and the body of a function stays
outside the verified subset. There is no ordered form yet: for places that
count keep separate values or nested matches.

## Structural declarations

The parser recognizes `project`, `component`, `module`, `namespace`, `service`
and `config`. The author chooses meaning; the parser does not prevent a mistaken
feature-as-project model. Prefer modules/functions for a feature, namespaces for
work organization, and actual components/services for architecture.

```axiom
Draft
effect Storage
Outcome = {saved, invalid, unavailable}

module NoteSaving {
    save: Draft | {null} -> Outcome ! {Storage}
}
```

No `spec` wrapper is required or recognized as a structural container. Names can
be declared at the file's top level. A block establishes scope: the example's
function is `NoteSaving.save`. Repeating a block with the same name is not an
implicit merge or extension of its earlier definition.

### Sets and instances without a keyword

A set needs no word in front of it (2026-12-07). A name alone on a line
is a set; a name followed by a block is a set too, and the block holds its
fields and the sets inside it. A set followed by a name is an instance of
it, with or without a block. A name may stand in quotes wherever a name is
declared; the name is the text between the quotes.

```axiom
Color = {white, black, red}

Path
"Build output"

Cat {
    paw: Color
    Tail {
        length: Number
    }
}

Cat tom
Cat "Mr Whiskers" {
    paw = black
}
Cat.Tail stub
Number lives

pet: Cat = tom
```

There is no keyword for a type: a type is a set and a name alone declares one.
`type` in front of a name is still read in older files, named as a warning
(`type-word`) and taken out by `axiom fmt`; do not write it. A keyword
takes a quoted name as well (`project "My app"`). Nested sets are reached by
their path (`Cat.Tail`). An instance refers to its set (a missing set is an
open `missing-reference`), the name in front has to name a set, and an instance is a
value of the set it was written with and of no other: `pet: Cat = rex` beside
`Dog rex` is `invalid-value`. Inside a function body a line is a step and
declares nothing; a word of the language or a builtin set alone (`Text`)
declares nothing either.

A set with fields is the set of the states its fields can take, and an instance is one
of them (2026-12-07). Each value an instance sets is held against the
field of the same name in its set: `paw = black` in `Cat tom { ... }` has to
belong to the set `Cat` gives `paw` (`invalid-value`), and a field the set
does not have is the error `unknown-field`. A field that is left out stays
open; a set without fields constrains nothing. Fields can share a line: a
comma ends one like a line break (`name: Text, paw: Color`), outside function
bodies. What needs no instance is declared in the set and reached through it
(`Cat.describe`); there is no separate static form.

Not checked yet, so do not rely on it: which fields an instance leaves open,
an instance with a value of its own (`Cat tom = ...`), a call such as
`Cat.describe(tom)`, and a quoted name in a set position or inside a path
(`x: "Build output"`, `Cat."Odd tail"`). Prefer plain names for anything
that is referred to.

A name in quotes is the name (2026-12-08): `"black"` and `black` are one
member of a set, whichever way the set or the value is written. `paw =
"black"` belongs to `{white, black}`, `x: {"a", "b"} = a` holds, and a name
that is no word (`"two words"`) is written in quotes on both sides. In quotes
it is a text as well and belongs to `Text`. A number is no name (`"1"` is not
`1`), and neither are `true`, `false` and `null`.

### Targets: a state to reach

The state a thing is in and the state it should reach are two instances of
one set (2026-12-08). `now` and `target` in front of the set say which:

```text
Built = {missing, built}
Editor {
    colours: {model, core}, find: Built
}
now Editor {
    colours = model, find = missing
}
target Editor Shipped {
    colours = core, find = built
    Editor Colours {
        colours = core
    }
    Editor Find {
        uses Colours
        find = built
    }
}
```

`now Editor` needs no name (it is then `now`); a target states only the
fields it wants. Never type the difference or a state such as `done`: every
field a target states is one step, reached when `now` has that value, and a
target is `done`, `next` or `later` by that. Split a target by writing
instances of its set inside it, and say with `uses Name` which part comes
first. The parts have to give what the target states: a step no part gives is
`target-gap`, a field a part sets beyond the target `target-surplus`, the same
step in two parts `target-twice` (information, not errors). `axiom deltas
<file>` prints the tree with steps and states. `target` and `now` are words
only in front of a set; `target: Text` is a field.

Not built, so do not rely on it: `now` read from a repository, an imported
set in `axiom deltas` (it reads one file by itself), a part of another set,
and a state on the way to the one the target states.

### Structures and destinations: rendering

A user interface, or anything else that is a tree, is written once as
instances and rendered through a destination (2026-12-08). The words are
sets, the structure is instances of them, and the name of an instance is the
text it shows:

```text
Space = {none, md}
Switch = {on, off}
Column {
    gap: Space = none
}
Button {
    enabled: Switch = on
}
Destination
Words

Column Board {
    gap = md
    Button "Check all"
    Button "Repair" {
        enabled = off
    }
}

Destination Html {
    Column = """
    <div style="gap: $gap">
      $children
    </div>
    """
    Button = '<button$enabled>$name</button>'
    Words Space {
        none = "0", md = "16px"
    }
    Words enabled {
        on = "", off = " disabled"
    }
    Words escape {
        "&" = "&amp;", "<" = "&lt;"
    }
}
```

A destination holds one text per set: `$name` is the name of the instance,
`$children` what is written inside it, `$field` a field (its own value or the
one its set gives), `$$` a dollar sign. A block named like a field or like
the set of a field gives the word for each member; `escape` says what a piece
of a text is replaced with (a value can be named in quotes with `=`). Keep
HTML, SwiftUI or any other output out of the structure: write a second
destination instead. `axiom render <file> [structure] --to <file>
[destination]` prints the result and names what could not be written out
(`render-missing`, `render-open`, `render-unknown`, `render-value`).
`examples/ui/` in the Axiom repository holds a full example.

A component needs no text in a destination. A part the destination has no
text for is written through the function on its type (one input of the type,
`! {}`, a result that is drawn), by `axiom render` and the preview:

```axiom
radio: Radio -> Row ! {} = {
    r in Radio => {
        return Row {
            press = r.press
            Box { size = md, radius = full, stroke = thick, border = ring(r) }
            Label r.name
        }
    }
}
```

In the body `r.name` is the name of the part, `r.children` what is written
inside it (written inside a part that is built, each stands there),
`r.press` its event, and `Label r.name` names a part by a value. One word
that is a member of the set of a field, or of the set the function gives, is
that member (`padding = none`). Build a component of your own this way from
`Row`, `Column`, `Label` and `Box` of `axiom:ui` instead of writing HTML.
What those parts do not give is mapped onto `Element` of `axiom:ui`, one
element of HTML as a structure (its name the tag, its fields the attributes
`class`, `style`, `id`, `title`, `role`, `tabindex`, `href` and some
`aria-…`): `return Element "kbd" { class = "ax-kbd ax-size-$k.size", Label
k.name }`. A text in a body is joined from the names of the body (`$k.size`).
A type may have one function for each language (`html: Key -> Element`,
`plain: Key -> Line`); a destination takes the one whose result it has a
text for. Write a text in a destination only for what neither way reaches
(docs/sketch/66-mappings.axiom).
Every component of `axiom:ui` is itself such a function (`button: Button ->
Element`); Html has the texts `Element`, `Void` (an element HTML does not
close: `Void "input" { type = "text" }`) and `Field` and none for a
component. In such a function a field HTML sets by being there stands under
`if` (`if b.enabled == off { disabled = "" }`), a field whose name is no word
of Axiom is written in quotes (`"aria-busy" = "true"`), and `b.icon` written
inside the element is the icon's picture. A word of a set of the library is
a class of its sheet (`gap = md` is `ax-gap-md`). A field the type gives no
value and the part does not write is said (`render-open`) and written empty
(docs/sketch/70-library.axiom).
Inside a structure a set the file imports or names at its top, alone on a
line or before a block, is a part without a name: `Divider`, `Button { icon =
plus }`. It says no name (`$name` and `r.name` are empty). Outside a
structure, and for a name the file does not know at its top, a name alone is
still a set (docs/sketch/73-unnamed.axiom).
A word with a capital letter in the `frame` of a destination names a set:
one part of it stands around the structure and is drawn as any part is
(`$Document` in Html, written by `document: Document -> Element`). A part a file
declares, named alone inside a part a body builds (`Element "style" { look
}`), is handed on as it is. A part the destination has neither a text nor a
function for is written by the one other destination in the file of its
type that has a text for it, and stands as written: the sheet of a page by
Css (`axiom:ui-sheet`), its script by JavaScript (`axiom:ui-script`)
(docs/sketch/74-page.axiom).

A destination can map the components of another file onto a structure of
its own: sets for the calls of its language, a function from each component
onto them in the file of the destination, and one short text for each set
(`axiom:swiftui`, docs/sketch/75-swiftui.axiom). A function that draws a
type is looked for in the file of the part, then in the file of the
destination, then in the file of the type. `$fields` in a text are the
fields a part is given, each as the text `Field` says, with the text
`Between` between two. A member of a field is written with the words of
the set of the field and then of the sets that one is written from
(`Length = Space | 0..999`). In a body a set of parts alone is one part of
it (`Bold`, `shape = Capsule`), and a field that holds the one word it is
named itself means what that word names outside its part (`said = said`).
Supported in a body today: `let`, `var`, `if`/`else`, `match`, `while`,
`for part in list`, `return`, calls of `! {}` functions, a list `[a, b]`,
`count(list)` and one part of it by its place (`list(0)`). Between the braces
of a part that is built, `for step in s.children { … }` writes its inside
once for each part and `if … { … } else { … }` a field or a part only when
it holds; not yet a `match` there, `for` over the members of a set, or a
function applied to each part. A page written by `axiom render` runs no
function: a part whose function works with a value of the file is worked out
once for each member (a few members only), anything else is shown as it
starts and reported as `render-open` (docs/sketch/64-components.axiom).

A control says what pressing it changes in a block named for its event, over
the values of its file: `count: Number = 0` and `Button Add { press { count =
count + 1 } }`; a text reads `$count`, a field names it (`value = count`).
The editor's preview works a press out through the core; a page written by
`axiom render` carries a script (the destination's text `Script`) that does
it for arithmetic, comparisons and `and`/`or`/`not`, and leaves out an
event that calls a function (`render-open`). Input, Switch, Checkbox and Tab
change the value their field names without a block: `checked = dark` turns
`dark`, `text = name` keeps what is typed, and `Tabs { selected = view }`
sets `view` to the name of the Tab pressed. The type names the field an
event changes: `press: Event = checked`.

Not built, so do not rely on it: other events than `press`, `for` and
`match` inside a structure a file writes (they are built only inside a part
the body of a function builds, above), a destination checked by `axiom
check`, and flow charts of functions.

`axiom gen <file> --to typescript|rust|cpp` is something else: it prints the types, values and functions of a file as source code of that language without any destination, and names on standard error what it left open or did not generate (instances, a body step other than `match`, `return` and a member).

`axiom gen <file> [instance] --to nix` writes one instance (named by its path in the file, or the only one at its top) as a NixOS module: an instance is an attribute set, `snake_case` names become `camelCase`, a name in quotes stays as written and a dot in it separates attributes, a set with a field `under` puts its instances under that path, and a value of a field whose set is `Nix` is written as the Nix expression it holds. The core knows nothing of NixOS; the sets that mirror its options belong to the model that uses them. A secret is named there (where its value lives, who gets it, which service reads it), never its value (docs/sketch/48-nixos.axiom).

## Function contracts versus bodies

Use `name: Input -> Output ! Effects`. Every intended function has all three
domains; omitted effects remain Information in the editor while the description
is being written. A contract-only function is allowed. An abstract helper is not
automatically a task, implementation or proof of behavior.

The parser also accepts the older separate body scaffold after a signature:

```axiom
Draft
effect Storage
persist: Draft -> {saved, unavailable} ! {Storage}
persist(draft) = todo "Specify the requested storage behavior."
```

This is a **legacy editor-compatible scaffold**, not a second argument-list
contract and not the preferred accepted algorithm notation. It links the body
to its declared name and can collect some references/locals. It does not implement
the general algorithm checker. For real proposed logic, use the explicit input
case design from [algorithms](algorithms.md), with its draft boundary.

`todo "..."` yields an informational open description where understood. The
accepted `todo[refine]` workflow modifier is not yet a checked task system.

## Match headers and pass: accepted algorithm design

These spellings extend the **documented algorithm design**, not the current 0.6
body checker. They are included here for lookup; the structural syntax above
remains unchanged. See [algorithms](algorithms.md) for complete semantics.

```text
match waterLevel(order): {enough, low} {
    low => return needsWater
    enough => pass
}
```

`match expression: Domain { cases }` evaluates the subject once and handles one
of its cases. Show the full known result domain at every match, including nested
ones. Prefer an explicit finite set when available; an opaque/large domain may
use its actual domain expression or alias. The annotation comes from the subject
contract, not from the listed cases. It does not narrow the value, filter states,
cast, or manufacture proof. Unknown contracts leave the agreement unverified.

`pass` explicitly does nothing in a handled branch. The following statement is
still executed; after the branch finishes, the sequence continues after the
match. It is not loop `continue`, function `return`, branch fallthrough, a default
case or an implicit result. Missing branches remain missing despite any `pass`
elsewhere. Prefer flat early-return checks; retain nesting where paths or local
bindings actually require it. Neither this notation nor an empty finding list
proves that the current parser understood the algorithm.

## Imports and document references

```axiom
import { NoteSaving as Saving, Outcome } from "./contract.spec.axiom"
import * as Contract from "./contract.spec.axiom"
import Rationale from "./rationale.md"

namespace SaveNotePlan {
    doc Rationale
    uses Saving
    doc "Review $Saving.save and $Contract.Outcome."
}
```

Imports are file-level and use explicit relative paths and extensions. Named and
namespace imports select `.axiom` declarations; default imports select opaque
`.md`/`.mdx` document modules (and a `.jsx` renderer a function on a type draws with). No `export` keyword is necessary for a file's own
top-level declarations. Imported bindings are not automatically re-exported.
Package/URL imports and cross-workspace lookup are not supported.

A set says what its instances stand in with `in` in its body (`Machine { in Site, Zone }`,
docs/sketch/44-stands-in.axiom): an instance of it stands directly inside an
instance of one of those sets, in its braces or in a file of that instance's
folder; anywhere else is the error `invalid-nesting`. An instance at the top of
a file that no folder continues is information (`open-nesting`). A set without
`in` stands anywhere. The names after `in` are separated by commas and end with
the line.

A folder goes on with the instance of its name (2026-12-10): beside
`home.axiom`, which declares `home` at its top, the files of the folder `home/`
stand inside `home`. `Host qa_pc` in `home/pc/qa-pc.axiom`, beside
`home/pc.axiom` with `Machine pc`, is `home.pc.qa_pc` wherever `home` is
imported, and every folder further up with such a file adds its name in front.
The folder has to be named exactly like the declaration; a folder without such
a file is only a folder. A name given inside the instance and again by a file
of its folder is declared twice (`ambiguous-definition`). `axiom check` on a
file reads the folders of the files it reads, and so does the editor page. Not
built yet: a file in the folder sees the names of the instance only through an
import.

`uses` and `connect` collect explicit references; they do not establish call
order, data transfer, interface compatibility or a runtime connection. `$Name`
and `$Name.member` in inline `doc` are explicit documentation references. Plain
prose is literal. Escaped dollars, Markdown code spans/fences, HTML attributes
and link destinations are not interpreted as references. Imported Markdown/MDX
is entirely opaque: its `$Name` text is not scanned and its components do not run.
Markdown/HTML highlighting is not a rendered documentation preview.

## Configuration and inspection

The same `config` blocks can occur inside an actual project or at file level.
There is no mandatory configuration file extension or separate provider grammar.
Projects may own `config repo` and `config deployments`, whose named entries can
refer to shared host configs. Absent sections are permitted. See the self-contained
example in [modeling](modeling.md).

The project profile checks known shapes: a known `repo.url` must be text; each
named deployment must be config-shaped; `host` may reference a config and `runtime`
may be text or an admitted finite state. Additional fields remain data, not a
promise of provider-specific validation. No implicit branch, environment lookup,
secret lookup, override precedence or deployment follows from these descriptions.

**Axiom: Inspect Project Configuration** creates an untitled JSON view containing
source locations, literals, reference identities and explicit unknowns. Unsaved
imported source is included. It is not a deployable export or lossless serialization;
keep the Axiom source. The reader is implemented in `crates/axiom-core/src/configuration.rs`
in the repository; this portable skill does not require a checkout to explain it.

## Draft mode and diagnostics

`@draft` alone on the first line skips parsing/analysis of the entire file. A BOM
and trailing whitespace are accepted; leading blank lines/comments are not.
Recognized tokens keep lexical highlighting. There are no checked exports,
parser-based completion or semantic tokens. Imports and implementation anchors
pointing into drafts are unvalidated, not silently confirmed or fabricated missing
definitions. Removing the marker restores analysis, not support for future syntax.

The editor of `axiom serve` shows a value while the pointer rests on its name;
no line asks for it. A value is drawn by what draws its type: a function on the
type with one input of it, `! {}` and a result something draws
(`dial: Angle -> Dial ! {}`, where `Dial` is imported from a `.jsx` file or
is a type a destination of the file has a text for), otherwise a destination
with a text for the type (its visualiser, `$value` for what a plain value
holds), otherwise the shape of the value (a set as its members, a colour, an
address, a number with the control of its set, a `latex"…"` formula). The
file of the value is looked at before the file that writes the type; two of a
kind draw nothing. A `.jsx` component is given `value`, `bounds`, `choices`
and `change`, and only a value the set holds is written. An instance that
nothing else shows is shown by its fields, and a field the instance writes can
be changed there. Arithmetic and a call of a function whose contract says
`! {}` are worked out for the editor and shown, not written; a function with
an effect is never run, and `check` works nothing out. A function that draws
gets a control only for a field it names as it is (`r.level`, `r.place.x`),
which writes to that field in the text. Write a renderer only when the user
asks for one: it is JavaScript, not Axiom, and `check` reads nothing of it.
None of this validates a value. `show(name)`, `show(name, Name)`,
`show Type = Name` and `@show` are retired: they show nothing and `check`
reports `retired-show`; do not write them.
Other `@word` lines are not a way to add meaning: `check` ignores them and
`verify` reports each as `unverified-syntax`.

A 3D model is written with what the language already has. A solid is the set
of the points it fills, so `a | b` joins two solids, `a & b` keeps what both
fill and `a \ b` cuts the second out of the first. A shape is an instance of
`Box` (`wide`, `deep`, `high`, `round`), `Cylinder` (`radius`, `high`, `round`,
`along`), `Ball` (`radius`) or `Cone` (`radius`, `top`, `high`, `along`), placed
by `x`, `y`, `z`; `Move`, `Turn`, `Row` (`count`), `Ring` (`count`, `about`) and
`Mirror` (`across`) make a solid from the one named in `part`. Lengths are
millimetres, angles degrees, z points up, and an axis is the word `x`, `y` or
`z`. Annotate the result (`bracket: Solid = plate \ holes`). Only `axiom serve`
reads these names, to draw the solid; `check` and `verify` do not hold a
shape's fields against anything, and a file that declares its own `Box` keeps
it. A size cannot be computed from another yet: point to it (`high = ->
plate.high`) or write the number.

| Finding class | Meaning |
| --- | --- |
| Information | Missing/ambiguous refs, unfinished supported descriptions, omitted effects, limited reads or unvalidated content |
| Core error | Proven supported literal contradiction or mismatched closing bracket |
| Profile/anchor warning | Known configuration-shape mismatch or a problematic implementation link |
| No finding | No finding within the understood subset; not a general consistency/coverage proof |

Missing information never requires dummy definitions. Independent contradictions
remain meaningful even when other parts are open. Unknown syntax may go unreported;
inspect expected declarations and references rather than trusting colors.

## Traceability and structural graph

A real code comment may use:

```ts
// @axiom implements "./contract.spec.axiom#NoteSaving.save"
```

The relative file and declaration path identify the intended target. The current
anchor checker reports link issues as warnings and provides navigation/CodeLens.
It does not prove the target language's signature, effects, behavior or test coverage.

`src/graph.ts` projects parsed structure and explicit refs; the custom IDE renders
it with React Flow. A reference edge is not inferred execution order, and draft
bodies do not produce an algorithm/control-flow graph. The extension/plugin and
the custom IDE are distinct deliverables. See [support](support.md) for boundaries.

## Native validation

Use `axiom check .` for a workspace or `axiom check file.axiom` for a file and its
relative imports. Add `--json` for deterministic findings with UTF-16 offsets.
The native Rust CLI and editor WebAssembly bridge use the same Rust parser and
checker. Exit codes are 0 (no language errors), 1 (language errors), and 2
(usage, I/O, encoding, or discovery limit failure). Information and anchor
warnings do not fail a check. Unsupported expressions and `@draft` are not
proofs of validity. Checking never executes or rewrites source or documentation.
