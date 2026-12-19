# Checking and implementing Axiom declarations

The compiler can check contracts before the program is complete. From
the repository root, try these commands after [building](README.md).

```sh
target/native/axiomc check --project . compiler/model.axiom
target/native/axiomc compile --project . compiler/model-report.ax > target/report.s
cc target/report.s -o target/report
target/report
```

The [model](model.axiom) specifies the compiler's obligations. Its 19
bare types and 46 functions without bodies are reported as open. A check
can validate a call against a signature without running the function.
The [report](model-report.ax) calls the model's two complete functions
and prints the declared state of each of the seven goals. Evidence for
each state comes from separate tests and proofs.

## What an open name means

```axiom
Receipt
effect Bank
Order = {small, large}
charge: Order -> Receipt | {declined} ! {Bank}
last: Receipt
```

`Receipt` has a distinct identity. A second bare type cannot stand in
for it. `charge` says what a caller must provide and which effects the
caller must declare. `last` has a known type and no value. None of the
three has an executable definition. The checker lists the three names
after it has checked the complete input. A failing check writes only
its diagnostic. It does not run source, documents or tagged text.

An unassigned value can be used symbolically when checking a body.
Compilation requires a written entry and rejects every read of that
value or call to an open function in any emitted body, including one
on an untaken branch or in an unused function. An unused open contract
has no assembly stub. Unknown names, bad argument types, incorrect
effects and incomplete case coverage are still errors.

```axiom
double: Integer -> Integer ! {}
main: Integer -> Integer ! {}
main(n) = double(21)
double(number) = number * 2
```

The program exits with 42. The separate body must follow its declaration
in the same file and lexical block. Its parameter count must agree.
The right side is one expression on a line, a balanced multi-line
expression, a match, or a block returning on every path. A separate
`f(x) = todo "Implement the conversion."` reserves the body position
but leaves the function open. Foreign binding and arbitrary untyped
source bodies are outside this profile.

## Names inside blocks

The compiler reads `namespace`, `project`, `module`, `config`, `service`
and `component` blocks. Plain `config { … }` uses the name `config`.
A literal `doc` is kept as data. A `uses` path can refer to a later
sibling. A block alias such as `host = Target` allows `host.name` to
reach a declared value of the selected block. Local parameters take
precedence over block members, and nearer members over outer names.
After a dot only the specified block's own members can resolve.
Named imports from other files must still identify top-level declarations.

```sh
target/native/axiomc compile --project . compiler/editor-settings.ax > target/settings.s
cc target/settings.s -o target/settings
target/settings
```

This [program](editor-settings.ax) checks two icon identities. It prints
`Files / Settings`, the numbers `248 16 13.5`, the color `#86d9ea` and
the illustrative host name `example-host`. It reads the input files as
data. There is no connection to a deployment host. The editor's
Markdown-to-HTML contract can remain open because no code calls it.

## Cases in a signature

```axiom
score: Integer | Text | {absent} -> Integer ! {} = {
    n in Integer => n
    label in Text => count(label)
    absent => 0
}
main: Integer -> Integer ! {} = { n => score(37) + score("hello") }
```

A union has up to eight ordered payload types followed by an optional
group of named labels. There are at most 62 cases in total. Reusing
the same anonymous type requires the same ordered types and the same
label group. A different group width can change a label's case number.
Only literal labels can be translated to the new positions. An existing
union value cannot be relabeled as an unrelated type. A set of only
numeric alternatives or only regular text constraints retains its
original membership semantics.

All labels of a borrowed group must occur in their original order.
For anonymous groups the first name must identify one owner.
Partial reuse of an anonymous group remains unsupported.
Unqualified names of an imported record's inline field choices may
resolve in the expected set. This never exports those names to the
rest of the caller. The [language rules](patterns.md) describe tagged
payloads and plain contextual literals.

## When two sets share a label

```axiom
Pressed = {yes, no, none}
Role = {none, status}
Toggle { pressed: Pressed = none, role: Role = none }
```

Here `none` is the third member of `Pressed` and the first member of
`Role`. The compiler follows the field type in each default. Typed
constants, bindings, arguments, returns, case labels and comparisons
with a typed operand supply the same information. With no expected
type, `let x = none` is ambiguous and fails. A local binder can still
shadow the name. A spelling can be shared by distinct named finite
sets in one scope and unit. It cannot be redeclared within the same
set or used to extend an imported binding.

In a project, an annotation such as `{done, failed}` can also
select a subset using a direct import of its type `Status`. The
otherwise unbound first name must have a unique imported finite owner.
A second alias of the same owner is harmless. Further names must belong
to that owner. An unrelated set or a namespace import cannot supply
another label. The native compiler exercises this with the unchanged
[setup specification](../crates/axiom-cli/src/setup.spec.axiom).

An operation spelling such as `stop` can be a private label in
`Choice | {go, stop}` and in `Choice | {stop}`. Each selection gets its
ordinal from the expected union. A call to `stop(1)` still requires
the terminal effect. File-opening primitive names stay reserved.

## Representation and verification

The compiler records a positive body offset for an inline implementation
and a negative pair of offsets for a separate implementation. Zero means
open. After checking bodies it marks the written list in the retired
owner field. The instruction checker compares all definitions in order
and rejects any call outside that list during compilation. Its symbolic
value operation is permitted only during checking. It has no assembly
implementation.

The [Lean models](../proofs/README.md) assume the parsed type and owner
tables faithfully represent the source. The tests also compile the real
programs, change model data in a private copy, and reject deliberately
malformed streams. A successful check of an open file makes no claim
about a missing implementation.
