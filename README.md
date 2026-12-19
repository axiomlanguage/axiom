<p><picture><source media="(prefers-color-scheme: dark)" srcset="assets/logo/axiom-logo-on-dark.png"><img src="assets/logo/axiom-logo-on-light.png" alt="Axiom" height="56"></picture></p>

# Axiom

Describe logic, architecture, configuration and documentation together.
**Consistent, not necessarily complete — with missing pieces visible.**

## Native compiler

Use `count(Allowed & 1..10)` to count distinct integers in a range.
Use `x in Allowed` to ask whether a value belongs to a domain.
[The executable example](compiler/elf/membership.ax) tests numbers,
text and named choices on both CPUs and WebAssembly.

The [Axiom compiler](compiler/README.md) reads its own source and emits
ARM64 or x86-64 assembly for Linux and macOS. On these hosts a new
build of the file CLI carries the compiler. Identifiers can use Unicode
letters and, after the first character, numbers from any script.
Try it from the repository
root with `cargo build --locked -p axiom-cli` and the commands below.
Cargo uses Node.js 22+ to run the bundled WebAssembly seed. To build
with a trusted current native compiler instead, set `AXIOMC` to the
absolute path of its `axiomc` executable.

```sh
target/debug/axiom compile --target wasm32 compiler/browser/utf8.ax --from compact > target/utf8.wasm
target/debug/axiom compile --target aarch64-linux compiler/rounding.ax > target/rounding.s
target/debug/axiom compiler gen compiler/browser/search.ax --to cpp --from compact > target/search.cpp
```

The [CLI entry](compiler/README.md#compiler-inside-the-cli) uses the
same compiler as the standalone `axiomc`. Cargo generates the CLI's
[command and option parser](crates/axiom-cli/src/commands.axiom) from Axiom.
For the standalone tool, a clean build runs the [bundled Axiom seed](compiler/README.md#reproducing-the-starting-compiler)
with Node and uses the system assembler and linker. Run from the repository
root. This path needs no installed Axiom compiler, Rust or package downloads.
The seed first compiles the [Axiom source packer](compiler/pack.ax). It
joins the original files. With a smaller seed it also finds the declarations
needed by the [stream compiler](compiler/stream-entry.ax). The final build
checks the entire source against the separate files.

```sh
compiler/build.sh target/native
target/native/axiomc compile < compiler/rounding.ax > target/native/rounding.s
cc target/native/rounding.s -o target/native/rounding
target/native/rounding
```

To [build a Linux executable directly](compiler/README.md#direct-linux-executables)
on x86-64 or ARM64 with glibc, use the following commands from the repository
root. The first build starts from the bundled compiler with Node. Subsequent
builds need only the native Axiom compiler and its runtime libraries.

```sh
cpu="$(uname -m)-linux-elf"
AXIOM_TARGET="$cpu" compiler/build-project.sh target/direct
target/direct/axiomc compile --target "$cpu" compiler/rounding.ax > target/direct/rounding &&
    chmod +x target/direct/rounding && target/direct/rounding
```

[Check the branch destinations](proofs/README.md#direct-linux-images)
of both Linux compiler images against the verified instruction stream.
The test also changes copies of each image and requires rejection.

An existing native compiler can also start the build without Node.
From a single entry file it follows the imports, checks every reachable
source and builds itself. The following build compares three listings.

```sh
AXIOMC_SEED=target/native/axiomc compiler/build-project.sh target/project
target/project/axiomc check --project . compiler/statements.ax
```

The [portable build](compiler/README.md#webassembly) runs the same
compiler in a browser or Node with an in-memory file map. Axiom emits
the WebAssembly itself. A previous module can rebuild it without a
native compiler or Rust. The build also checks the four assembly and two direct Linux targets.

```sh
node compiler/build-portable.mjs target/native/axiomc target/portable
node compiler/build-portable.mjs target/portable/axiomc.wasm target/rebuilt-portable
```

Run `npm run build:demo` and open `out/portable/index.html` to
[compile Axiom offline](compiler/README.md#offline-compiler-page).
Edit a function, select C++, Swift, TypeScript, Rust, assembly,
WebAssembly or a Linux executable, and download the result.
The run button executes the current WebAssembly build in a worker.
In [Area](compiler/browser/area.ax), replace both occurrences of
`areaμm` with `面積`. The compiled program still returns 42.
Move `main` above the function it calls. The Swift and C++ outputs
still define the helper first, and the result stays 42.
In [Fare](compiler/browser/fares.ax), change `fare(group, outer)`
to `fare(day, local)`. The ticket and zone select one of six rows.
The exit code changes from 12 to 14.
In **CLI identifier**, change `team.42` to `team 42`. The exit code changes
from 0 to 1 because the [CLI](crates/axiom-cli/src/commands.axiom)
rejects spaces in agent names.
In [UTF-16 pairs](compiler/browser/pair.ax), change `..56319` to
`..56318`. Two loops check the compiler's UTF-16 calculation. Omitting
the last 1,024 pairs changes the exit code from 0 to 2.
Select **Axiom compiler** to rebuild Axiom from the bundled Axiom
sources. Change the first help line in `command.ax` and press
**Run** to see the rebuilt compiler print your edit.
Choose [Binary search](compiler/browser/search.ax) to try the same
list search on all eleven targets. The first `21` is at index `4`.
Change the last argument to `22` and run again. The insertion point
is `6`, after both copies of `21`.

[Rhythm](compiler/browser/rhythm.ax) doubles an eight-beat pattern six
times. Press **Run** to count 192 hits in 512 beats. Change `hits(6)` to
`hits(5)` to get 96. The example works on all eleven targets.

[UTF-8](compiler/browser/utf8.ax) returns the byte length of the first
Unicode scalar. Change the bee to `é` and the result changes from 4 to 2.

In [Ticket validation](compiler/browser/ticket.ax), run `Zürich-٤٢` and then
change the second digit to `²`. The program accepts Arabic decimal
digits and rejects the superscript. The same [text rules](compiler/patterns.md)
apply to literal assignments, searches and compiled programs.
You can also spell the same digits as `\u0664\u0662`. Axiom reads the
escapes in [one scanner](compiler/source-scanner.ax) shared by the
compiler, CLI and editors. The browser emits identical assembly for
both spellings.

Try [Temperature map](compiler/browser/temperature.ax) to average
four readings in a grid. It prints `21.25 °C` with the same rounding
and UTF-8 bytes as the Linux programs. The portable compiler reserves
only the regions used by a program. Fibonacci needs no linear memory.

The compiler runs the heat solver in `examples/numerics.axiom` with
a small entry function. It also runs all six Axiom calculation modules
in `web/src`, including tab changes and workflow simulation.
It can also generate their TypeScript directly. Try
`target/native/axiomc gen web/src/panels.axiom --to typescript`
and compare it with `web/src/panels.ts`.
Run `compiler/generate-artifacts.sh target/native/axiomc target/generated`
to [rebuild 138 files](compiler/README.md#rebuilding-cli-and-editor-files)
from Axiom into a new directory. The [inventory](compiler/artifacts.axiom)
covers 42 code and web outputs, 60 documents and 36 configuration files.
Edit the [Axiom source of this page](src/pages/README.axiom).
The [publishing rules](src/pages/markdown.axiom) keep the links and examples
readable on GitHub, in the skills and on the website. The [folder reader](compiler/word-reader.ax) checks names
and sign words and identifies English and German prose in the CLI, native
compiler and WebAssembly. Both editors use the same [cursor mapping](src/notation-map.axiom).
Both directions use binary search over ordered spans. Four browser
views also use the generated line lookup. The CLI and editors still
have handwritten host code.
When a function returns a number or another value that cannot carry
a reference, its temporary allocations become available for reuse.
The [memory example](compiler/lifetime-sample.ax) repeats this 100,000
times while the caller keeps its own data. The [loop example](compiler/lifetime-loop.ax)
also runs 100,000 iterations in one call. Axiom reuses temporary space
when the loop cannot assign a reference to an outer variable.
The compiler checks a bounded set of executable forms. Its reader,
formatter and scalar checks work on a wider range of model files.
Use `target/native/axiomc workspace . examples/multi-file/web.plan.axiom`
to follow relative imports and apply the folder's filename and naming
rules. The workspace reader also accepts multiple entries. After the first
6,061 declaration records it uses spare input cells and reports an
incomplete check if the workspace no longer fits. The compiler carries a
[lossless snapshot](compiler/README.md#workspace-checks) of the standard
library, including the icon sets and geometry functions. Its `view` command
can show a function as `sum(x, y: Integer) -> Integer ! {} = x + y`.
Try `target/native/axiomc view compiler/lifetime-sample.ax --as compact`.
The [compact form](compiler/README.md#compact-functions) keeps argument
order, types and effects. The [gallery functions](compiler/targets/gallery.ax)
also generate [Swift source](compiler/README.md#generating-swift).
Native programs reserve the cell array only if their code refers to it.
The compiler also converts indentation and lines with paths. For example,
`target/native/axiomc view compiler/rounding.ax --as indent --notation en`
prints a version that `axiomc check --from indent --from-notation en`
can read from standard input.
The [appointment example](compiler/set-example.ax) combines schedules,
removes reservations and checks the resulting set before a call.
Try `target/native/axiomc check examples/numbers.axiom` to check the
constant library, including its exact fractional assignments.
[The sensor example](compiler/readings.ax) uses a named sensor and
compares a current reading with a target. Build it with
`target/native/axiomc compile --project . compiler/readings.ax`.
Try `target/native/axiomc deltas examples/targets.axiom` for a tree
of reached steps, remaining changes and dependencies.
To export the [compass](examples/icon.axiom), run
`target/native/axiomc svg examples/icon.axiom compass > target/compass.svg`.
Check the editor colors and icon pack with
`target/native/axiomc workspace . web/editor.axiom`. The
[text reader](compiler/patterns.md) follows the imports and checks
regular expressions, tagged strings and the individual drawings.
The [badge example](compiler/text-sample.ax) checks labels, versions and
colors in a compiled program. Build it with
`target/native/axiomc compile --project . compiler/text-sample.ax > target/badge.s`.
The [Axiom reliability library](compiler/reliability.ax) checks
protected words before a program uses them. See the
[executable examples](docs/reliability.md#native-axiom-examples).
The [project report](compiler/model-report.ax) runs the two delivery
functions of the compiler's [own model](compiler/model.axiom). Try
`target/native/axiomc check --project . compiler/model.axiom` to list
open declarations. The [editor settings example](compiler/editor-settings.ax)
reads the unchanged editor file, icon pack and example deployment settings.
The [contract guide](compiler/declarations.md) explains which declarations
can run and which still need an implementation. The same compiler runs
all 36 cases of the [problem model](skills/problem-model/model.axiom).
It checks the [shop workflow](examples/workflow.axiom), where shipping
can produce only two of the three possible order results.
Try `target/native/axiomc check --project . roadmap.axiom` to see
the open tasks in the file it imports.
The project checker can now read [Axiom's own description](README.axiom)
with `target/native/axiomc check --project . README.axiom`. It lists open
functions and tasks. Its [document imports](compiler/README.md#executable-projects)
remain outside executable code. The [quoted text sets](compiler/patterns.md)
in the project rules constrain values by their complete decoded contents.
The native [renderer](compiler/README.md#rendering-text-structures)
reads [the CSS destination](lib/css.axiom) and checks the properties of
each rule. Run `target/native/axiomc render --project . web/style.axiom`
to reproduce the editor stylesheet. Use `web/shell.axiom` and
`web/features.axiom` to write the two editor pages. The same
[board](examples/ui/board.axiom) can be written as HTML or SwiftUI
by choosing a destination. Try the [gallery](examples/ui/components.axiom)
and the [setup screens](crates/axiom-cli/src/setup.axiom) directly.
The [counter](examples/ui/counter.axiom) and [settings](examples/ui/settings.axiom)
also respond to input on the generated page. The page uses the existing
[JavaScript program](lib/ui-script.axiom) in the UI library.

```sh
target/native/axiomc render --project . examples/ui/components.axiom > target/gallery.html
target/native/axiomc render --project . examples/ui/counter.axiom > target/counter.html
target/native/axiomc render --project . crates/axiom-cli/src/setup.axiom choose --to axiom:terminal Terminal
target/native/axiomc check --project . crates/axiom-cli/src/setup.spec.axiom
```

The last command checks the setup logic and lists its open contracts.
None of these commands installs software. A project may contain up to
1,939,996 input bytes including its dependencies. The compiler opts
into a larger bounded store. Ordinary programs keep their existing
limits. The [Lean checks](proofs/README.md) include the local memory
accesses in emitted function bodies and the policy for retaining each
returned value. The `flow` command exports a second check of reachable
instructions, including calls, loop edges and initialization before a read.

The [source scanner](compiler/source-scanner.ax),
[import rules](compiler/import-policy.ax),
[declaration grammar](compiler/declaration-shapes.ax),
[documentation reader](compiler/doc-scanner.ax) and
[name lookup](compiler/resolution.ax) run in the native compiler
and in the existing CLI and editors. Full analysis uses generated
Rust copies. The standalone extension scanner, documentation lookup
and web import discovery now use WebAssembly emitted by Axiom.
The same module checks a snapshot of unsaved files. Both editors
use its diagnostic report for supported documents. This includes simple
signatures without bodies and calls with direct arguments. Missing
effect rows are reported on the function name. Typed instances and
event blocks keep field lookup in the declaring type and direct state
writes in the file. Simple regex arguments use the same text pattern
reader. Directory evidence can come from an editor's listing, including
a directory that has no open buffer. Try
`target/native/axiomc check --json . examples/multi-file/web.plan.axiom`.
The [diagnostic policy](compiler/diagnostic-policy.ax) supplies declaration
conflicts and value messages for the native reader and the Rust clients.
The [document parser](compiler/document-walk.ax) selects statements,
local parameters, references and scopes. It reads both the compiler's
byte index and the tokens of the CLI and editors. Run
`target/native/axiomc document examples/foreign.axiom` for the
[native report](compiler/document.ax). The Rust core uses the same
parser for custom notation, unfinished edits and strict syntax checks.
The [import reader](compiler/import-reader.ax) handles both orders of
file and directory imports, aliases, nested folders and incomplete edits.
Use `target/native/axiomc structure test/fixtures/doc-html.axiom`
to inspect sets, function signatures and cases without opening imports.
The [Axiom reader](compiler/body-reader.ax) recognizes both `→` and `->`.
The CLI and editor core use its generated Rust module for types,
case boundaries, match subjects and statement separators.
[Case rows](compiler/name-policy.ax) specify which payload to bind and
when a branch needs to exit a switch in C++, Rust and TypeScript.
The [operator rules](compiler/expression-order.ax) also control expression
grouping and short-circuit decisions. For example, `n == 0 or 17 % n == 2`
can return true at zero without attempting a remainder. Try the
[operator and loop examples](compiler/order-sample.ax) with `axiom gen`.
The Rust core still supplies path decoding, tag validation and retained analysis.
Run `target/native/axiomc tokens examples/foreign.axiom`
for the tokens, comments, bracket pairs and lexical findings as JSON.
The token ranges use UTF-16 offsets. Incomplete delimiters are findings
in this report. The structural checker stops at an unmatched delimiter.
Use `target/native/axiomc workspace --declarations . examples/combinations.axiom`
to inspect the names, annotations, values and strict grammar decisions
of indexed bindings. In `examples/targets.axiom` the same command
reports structures with their type spans and roles. Inside a structure
a known type can stand alone. Each such part receives a local number
for event dispatch and an empty title for rendering.
A successful syntax check leaves type membership
and the implementation of a function to other checks.
The [comparison test](compiler/test-import-parity.mjs) runs the clients
against common files, including drafts, name collisions and missing exports.
The [JSON report](compiler/README.md#workspace-reports) gives the message,
severity and UTF-16 range for each finding. Converted sources carry their
own label. For example, run the following from the repository root.

```sh
target/native/axiomc workspace --json . examples/projects/application.axiom
target/native/axiomc workspace --definitions . examples/multi-file/web.plan.axiom
```

See [running the import checks](compiler/README.md#one-import-policy).

## This project describes itself

[README.axiom](README.axiom) describes this project in its own language: the
parts, the commands with their exit codes and the rules below. [work.axiom](work.axiom)
holds the open work and [roadmap.axiom](roadmap.axiom) the stages it is built in:
what each stage has to show and which stages it builds on, without dates.
`axiom verify` exits 0 on all three, with the `todo` entries as the only findings,
and a test keeps it that way.
This README still carries the long prose; it moves into `README.axiom` section by
section.

### Measuring self-hosting

[The set and mapping plan](docs/sketch/targets/self-hosting.axiom) links
the missing capabilities. Run `axiom deltas docs/sketch/targets/self-hosting.axiom`
to see the next step.

[The goal](work.axiom) covers all authored product code. At three points
four hours apart, take the latest main revision available at each point.
For each, count the same scope of nonblank, noncomment lines. Supply the
Axiom count and the count in other languages, oldest pair first. Count
foreign source inside templates separately. Exclude tests, proofs,
generated files and the bootstrap seed. Keep the last sample during idle
periods. Use a fixed inventory across all three measurements.

```sh
target/native/axiomc compile scripts/self-hosting.ax > target/pace.s
cc target/pace.s -o target/pace
target/pace 53585 51377 54171 51342 55019 51291
```

[The calculation](scripts/self-hosting.ax) returns the Axiom percentage,
its first and second differences in percentage points per day and per day
squared, and the net rate of removal of other code. It also reports that
rate as points per day against 106,310 lines at `e03ecfa`. The fixed
denominator prevents new Axiom lines alone from earning replacement credit.
Check behavior before counting a replacement. A short interval measures
recent work and makes a poor forecast.

## How this repository is worked on

Adopted on 2026-12-06. The same rules stand as `config Rules` in
`README.axiom`, where a different value is an error.

- **Write new source in Axiom.** Model behavior in Axiom and minimize inline code in other languages. Git accepts Axiom sources and exact paths for generated outputs and repository controls. Existing tracked files stay in place during migration.
- **No CI/CD.** There are no workflows and none are added. Checks run locally
  before a change reaches `main`; the change lists what ran and what did not
  (see [Development and testing](#development-and-testing)).
- **No issues on the forge.** Plans, open work and decisions are files in this
  repository: work in `work.axiom`, its order in `roadmap.axiom`, design sketches
  in `docs/sketch/`.
- **Everything lives in the repository.** If it is about this project and is not
  in a file here, it does not exist.
- **No pull requests.** A change is committed on `main` and pushed there
  directly, once the local checks pass. The commit message carries what a pull
  request would have said: what changed, what ran, what did not.
- **`main` only moves forward.** Direct pushes are allowed; force pushes and
  deletion are blocked for every account including the owner. No status check
  and no review is required.

Axiom files use **`.axiom`**. An optional role in the filename is descriptive only:
`system.axiom`, `migration.plan.axiom`, `server.config.axiom`. It does not restrict the
language features a document may contain. No `spec` wrapper is required.

The regular version 0.6.0 command and VS Code extension use the Rust
checker. The separate `axiomc` compiler accepts the bounded subset described
above. Validation leaves source files untouched.

## Language and authoring documentation

The idea behind the notation, models, maps between them and the laws those
maps keep, is [the model of Axiom](.agents/skills/axiom/references/model.md);
it is a design, and the page says what the checker decides of it today.

Start with the [language guide](docs/language.md). It links detailed guides for
[modeling existing projects and features](.agents/skills/axiom/references/modeling.md),
[writing algorithm logic](.agents/skills/axiom/references/algorithms.md),
[current syntax](.agents/skills/axiom/references/syntax.md),
[implementation/review](.agents/skills/axiom/references/workflow.md) and
[actual support levels](.agents/skills/axiom/references/support.md).

A feature is normally a module or named operation, **not a new `project`**. A work
plan is not a new application either. Complete worked algorithms show set-based
input/result/effect contracts, mapping blocks, branches, loops and selective
refinement. Their first-line `@draft` marks accepted design not yet validated by
the current body checker; the documentation does not implement that checker.

## Supported files

Use `.axiom` or `.ax` for models. The core also reads `.pseudo`.
Use `@axiom implements` to link code to a declaration. When migrating an
older model, rename the file, update relative imports and replace its
implementation markers. Axiom leaves the original files in place.

Cargo also builds an `axiom` executable. `axiom verify [path] --json` reads
the selected file or directory without modifying it and produces a deterministic
array of diagnostics with a code, status, file, one-based line and one-based
UTF-16 column. Input/output errors with no source position use null locations.
The current Axiom core's supported subset remains the boundary: an empty array
does not establish algorithm correctness or full language support. `verify` uses
a conservative structural mode and reports unsupported constructs as unverified;
its coverage needs further adversarial tests before claiming fail-closed verification. Draft files
produce an explicit `unverified` diagnostic and exit code 2. Exit code 1 means
a supported contradiction and 0 means no such error or unverified finding. The
existing `axiom check --json` schema is unchanged.

What `verify` accepts, and what it decides for each form:

| Form | Decided |
| --- | --- |
| `project`, `component`, `config`, `namespace`, `module`, `service` blocks | structure and names |
| `effect Files` | an effect |
| `Path`, `"Build output"`, `Cat { paw: Color }` | a name alone is a set nobody lists; a block after it holds its fields and the sets inside it (`Cat.Tail`) |
| `Cat tom`, `Cat "Mr Whiskers" { … }`, `Number lives` | an instance: the name of a set, then the name of the instance |
| `pet: Cat = tom` | an instance belongs to the set it was written with, otherwise `invalid-value` |
| `Cat tom { paw = black }` | each value belongs to the set that field has in `Cat` (`invalid-value`); a field `Cat` does not have is `unknown-field` |
| `Words escape { "<" = "&lt;" }` | a value can be named in quotes, with `=` |
| `now Editor { … }`, `target Editor Shipped { … }` | the state that is and a state to reach, both instances of one set; what lies between is derived, and a split that lacks or adds something is a note (`target-gap`, `target-surplus`, `target-twice`) |
| `Exit = {0, 1, 2}`, `Small = Exit & {0, 1}` | the set is evaluated: literals, names, `\|` `∪`, `&` `∩`, `\`, parentheses |
| `code: Exit = 2`, `name: Text = "x"` | the value belongs to the set, otherwise `invalid-value` |
| `pad: Space = -> shape.gap`, `pad = → shape.gap` | a pointer: the value is the one the path names, followed through further pointers; it has to belong to the set like a literal (`invalid-value`) |
| `code: Exit`, `name = "x"` | the annotation names sets |
| `run: Path -> Exit ! {Files}` | input and output name sets, every effect names an effect |

Anything it could not decide is reported, never passed over: `unverified-value`
when a set cannot be evaluated, a value is a name outside its set (`reads: Kind = c`)
or a pointer names nothing, a set, a block or itself,
`unverified-annotation` when a name in a set position is a component or an effect
position holds something else. A reference that does not resolve yet stays an open
`missing-reference`. Function bodies, `const`, calls and arithmetic remain outside
the subset. `axiom check` does not report these extra findings.

**Sets and instances without a keyword** (2026-12-07). A set needs no
word in front of it: a name alone on a line is a set, and so is a name
followed by a block; the braces can be left out. The block holds the fields
of the set and the sets inside it, which are reached by their path
(`Cat.Tail`). An instance is written as the set followed by the name of the
instance, again with or without a block. A name may stand in quotes wherever
a name is declared (`"Build output"`, `Cat "Mr Whiskers"`, `project "My
app"`); the name is the text between the quotes.

```text
Color = {white, black, red}

Path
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
pet: Cat = tom
```

There is no word for a type: a type is a set, and a name alone declares one
(2026-12-09). `type` in front of a name is still read, so an older file
reads: `check` names the word as a warning (`type-word`), reads the line as
if the word were not there, and `axiom fmt` takes it out. A field, a member
or a value may be called `type`. Inside a
function body a line is a step, never a declaration, and a word of the
language (`return`, `match`, a builtin set such as `Text` alone) declares
nothing. An instance refers to its set, so a set that is not there is an
open `missing-reference`; it is a value of that set and of no other (`pet:
Cat = rex` with `Dog rex` is `invalid-value`).

**A set with fields is the set of its states, an instance is one of them** (2026-12-07). A set with fields stands for every state its fields can take
together and holds none itself; an instance gives fields a value. So each
value in an instance is held against the field of the same name in its set:
`paw = black` in `Cat tom { … }` has to belong to the set `Cat` gives `paw`
(`invalid-value`), and a field the set does not have is the error
`unknown-field`. A field that is left out stays open and is no finding; a
set without fields constrains nothing. Fields can share a line, a comma
ends one like a line break (`name: Text, paw: Color`), outside function
bodies. What needs no instance stands in the set and is reached through it
(`Cat.describe`); there is no separate static form.

**A name in quotes is the name** (2026-12-08). `"black"` and `black`
are one member of a set, whichever way the set or the value is written:
`paw = "black"` belongs to `{white, black}`, `x: {"a", "b"} = a` holds,
and `{a, "a"}` has one member. A name that is no word (`"two words"`) can
only be written in quotes. In quotes it is a text as well, so it belongs to
`Text`. A number is no name (`"1"` is not `1`), and neither are the words
`true`, `false` and `null`, which in quotes are only texts.

**A target is a state to reach, and it can be taken apart** (2026-12-08). Since a set with fields is the set of its states, the state a thing is in
and the state it should reach are two instances of one set. `now Editor {
… }` says the first (without a name it is called `now`), `target Editor
Shipped { … }` the second, and a target states only the fields it wants. What
lies between is derived and never typed: every field the target states is one
step, reached when `now` has that value. A target is taken apart by writing
instances of its set inside it; each part is a smaller target and can be
taken apart again, and `uses Name` in a part says which part comes first.
Together the parts have to give what the target states: a step no part gives
is `target-gap`, a field a part sets that the target does not state is
`target-surplus`, the same step in two parts is `target-twice`. All three are
information, so a split that is half written stops nothing. The state of a
target is read, not typed: `done` when `now` has everything it states and
every part is done, `later` while something it `uses` is not done or the
target it belongs to waits, otherwise `next`. `axiom deltas <file>` prints the
tree, and the editor's picture colours it (see below).
[examples/targets.axiom](examples/targets.axiom) is checked,
[docs/sketch/34-targets.axiom](docs/sketch/34-targets.axiom) says what was
decided for this first cut and what is not built: `now` is typed and not read
from the repository, one file is read by itself (an imported set is not
followed), a part has the set of its target, a state on the way counts as a
surplus, and `roadmap.axiom` is not written as targets yet.

**A structure is written once and rendered through a destination** (2026-12-08). A user interface is a tree of instances: `Column Board { … }`
holds `Title "Fallback"` and `Button "Check all"`, in words that are sets
(`Button { enabled: Switch = on }`) and say nothing about HTML or SwiftUI. A
destination is an instance too and says what each word is swapped for, one
text per set:

```text
Destination Html {
    Column = """
    <div class="column" style="gap: $gap">
      $children
    </div>
    """
    Button = '<button$enabled>$name</button>'
    Words Space { … md = "16px" … }
    Words enabled { on = "", off = " disabled" }
    Words escape { "&" = "&amp;", "<" = "&lt;" }
}
```

In such a text `$name` is the name of the instance (the text it shows),
`$children` what is written inside it, `$gap` one of its fields and `$$` a
dollar sign. A field the instance leaves out takes the value its set gives
it. A block named like a field or like the set of a field holds the word for
each member (`md` is `16px` in HTML and `16` in SwiftUI); a member without a
word is written as it is. The block `escape` says what a piece of a text is
replaced with before it is put into the output, which is why a value can be
named in quotes (`"<" = "&lt;"`). The core knows no destination: HTML,
SwiftUI and the next one are Axiom files, and the same structure goes through
each of them. `axiom render <file> --to <file>` writes the result; without
`--to` the `show` line of the structure's type chooses the destination.
[examples/ui/](examples/ui/) holds the words, a structure and both
destinations; [docs/sketch/35-render.axiom](docs/sketch/35-render.axiom) says
what was decided for this first cut and what is not built: state and events,
`for` and `match` inside a structure, a preview in the editor, a destination
checked against the words before a render, and the flow chart of a function
as one more structure that goes through a destination.

**Smooth union of two signed fields.** Import [geometry](lib/geometry.axiom)
to blend two samples expressed in the same units. Negative values are inside.
The function is independent of the dimension. A nonpositive radius or a gap
at least as wide as the radius returns the exact minimum. Inside the band the
field drops by at most one quarter of the radius. Its zero contour is smooth
at the joins. The field need not be an exact distance.

```axiom
import { Blend, smoothUnion } from "axiom:geometry"

field: Number = smoothUnion(Blend { a = 1, b = 3, radius = 4 })
```

Inspect `field` in the editor to see `0.75`. The [joint example](examples/geometry/smooth-union.axiom)
also uses `DiskRail`, `shoulderX2` and `shoulderY` to trace the contour of a
disk joined to a strip. Use positive radii, `rail < disk`, a blend between
zero and `disk - rail` and a parameter from zero to one. The x coordinate
is the positive square root of `shoulderX2`. This is a numeric library.
It leaves set operations and CAD rendering unchanged.

**The standard library of components.** A file imports components by a name
instead of a path, and the core has them built in, so the command line, the
editor and the VS Code extension read the same ones and nothing is fetched
([lib/ui.axiom](lib/ui.axiom), [lib/swiftui.axiom](lib/swiftui.axiom),
[crates/axiom-core/src/library.rs](crates/axiom-core/src/library.rs),
[docs/sketch/47-components.axiom](docs/sketch/47-components.axiom)):

```axiom
import { Column, Row, Title, Button, Chip } from "axiom:ui"

Column Board {
    gap = lg
    Row Head {
        Title "Machines"
        Button "Check all" {
            tone = accent
        }
    }
    Chip reachable {
        tone = good
    }
}
```

For a new interface, start with `axiom:ui` and keep the state and events
in Axiom. The [UI authoring workflow](.agents/skills/axiom/references/workflow.md#design-an-interface)
shows how to test the result and when a small fallback is warranted.

**Themes and fonts.** In the UI preview, choose a palette and a font independently.
Document follows the file again. Preview choices stay local to the editor.
To include a choice in an HTML export, put `Appearance` inside the root.

```axiom
import { Column, Appearance, Title } from "axiom:ui"

Column Board {
    Appearance Look { palette = Pine, typeface = Avenir }
    Title "Library"
}
```

Palettes are Axiom (system light or dark), Shell, Pine, Sand and Paper.
Typefaces are System, Avenir, Serif and Mono. Fonts use local fallbacks.
[The example](examples/ui/appearance.axiom) binds both fields to tabs.

`axiom:ui` has layout (`Column`, `Row`, `Grid`, `Spacer`, `Divider`), text
(`Title`, `Label`) and components modelled on the list of HeroUI and written
anew in Axiom: `Button`, `Chip`, `Badge`, `Avatar`, `Input`, `Checkbox`,
`Switch`, `Tabs` with `Tab`, `RadioGroup` with `Radio`, `Card` with `CardHeader`, `CardBody` and
`CardFooter`, `Alert`, `Spinner`, `Progress`, `Tooltip`, `Swatch`, `Link` and `Kbd`. Every field is a
closed set, so a wrong value is a finding: `gap` and `padding` from `none`
to `xl`, `align`, `justify`, `wrap`, `width = fit | fill`, `columns`, a
`variant` (`solid`, `soft`, `outline`, `ghost`), a `size` (`sm`, `md`, `lg`),
a `tone` that says what a colour means (`neutral`, `accent`, `good`, `warn`,
`bad`) and states (`enabled`, `loading`, `checked`, `selected`, `invalid`,
`open`), and an `icon` on `Button`, `Chip` and `Alert` (`icon = plus`).
The `UiIcon` field also accepts SVG drawings such as `Icons.plus` from
`axiom:icons` and geometric icons of your own. See [UI icons](docs/icons.md#icons-in-ui-components).
What is written inside an instance is its slot: a `CardHeader` in a
`Card`, a `Tab` in `Tabs`, the `Avatar` a `Badge` marks, the `Button` a
`Tooltip` explains. Nothing in a component says HTML: the destination `Html`
of the library writes them, with a `frame` (the page the whole structure is
put in, `$children` and `$name` in it) that holds their look in light and
dark, and it has a text for each component, so it draws them. So
`axiom render board.axiom` writes the page without `--to`, `--to axiom:swiftui`
writes the same structure as SwiftUI, and a file whose own destination has a
text for a component draws it its own way.

A `Label` can join quoted text and scalar references. Put spaces you want
to see inside the quotes. For example, with `price: Number = 42`,
`Label "Price: " price " CHF"` displays **Price: 42 CHF**.
At least one part must be quoted. See the [receipt](examples/ui/inline-labels.axiom)
and run `axiom render examples/ui/inline-labels.axiom Receipt`.

With embeds enabled, the editor shows the result beside the source. Hover
over the line or move the caret there to see how each value becomes text.
Hints read literal text, numbers and booleans, including instance fields
such as `user.name`. They skip unresolved, multiline or long results.
Copying the line copies only the source.

A button does something in the editor's preview: the state of a structure
is the values of its file, and a control says what pressing it changes in a
block named for the event its type declares (`press: Event` on `Button`,
`Tab`, `Checkbox` and `Switch`). A text reads a value with `$count`, a field
names it (`value = count`):

```axiom
count: Number = 0

Column Counter {
    Title "Pressed $count times"
    Button Add {
        press {
            count = count + 1
        }
    }
}
```

The preview tells the core which part was pressed (`data-ax-press`, written
by the text `Event` of the destination Html), the core works out the new
values from the old ones (arithmetic and `! {}` functions, as on hover) and
draws the structure again; the file is not changed, and a value goes back
to what the file writes when its line changes. `axiom render` writes the
values as the file writes them and presses nothing. The page it writes
reacts by itself: the destination Html writes its text `Script` into the
page, with the values, each line of an event as a small tree and the
structure with a mark where a value stands, and that script works a press
out and writes the structure again. A line that calls a function is worked
out only by the editor; the page leaves that event out and `render` says
so (`render-open`) ([examples/ui/counter.axiom](examples/ui/counter.axiom),
[docs/sketch/62-events.axiom](docs/sketch/62-events.axiom)).

Input, Switch, Checkbox and Tab change a value of the file without a block:
the field that names it is written back. `Switch "Dark look" { checked = dark
}` turns `dark`, `Input Name { text = name }` keeps what is typed in
`name`, and in `Tabs { selected = view }` pressing a Tab sets `view` to its
name and selects it. The type says which field an event changes
(`press: Event = checked`, `edit: Event = text`), so a type of your own binds
the same way ([examples/ui/settings.axiom](examples/ui/settings.axiom)).

A component does not need a text in a destination. A part the destination
has no text for is written through the function on its type: one input of
the type, `! {}`, and a result that is drawn. `RadioGroup` and `Radio` are
written so, in Axiom, from a `Row`, a `Column`, `Label`s and `Box`, the
surface of the library (a fill and a line as a `Paint`, a `radius`, a
`stroke`, a `size`):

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

The function is given the part as a value, with the values of the file as
they stand: `r.name` is its name, `r.children` what is written inside it
(written inside a part that is built, each stands there), `r.press` its
event, handed on to the part that is pressed. Between the braces of a part
that is built, `for step in s.children { … }` writes what stands in its
braces once for each part of a list, and `if s.selected == on { border =
accent } else { border = line }` a field or a part only when it holds; a
list is written `[a, b]`, `count(list)` says how many parts it has and
`list(0)` is its first ([examples/ui/steps.axiom](examples/ui/steps.axiom)).
`RadioGroup "Plan" { selected
= plan }` selects the `Radio` named as the value `plan`, and pressing one
sets `plan` to its name, as `Tabs` does. A destination that has a text for
the type writes it its own way; a file that writes its own function on
`Radio` draws its radios its own way. `axiom render` and the preview work
these functions out, inside the bounds of the hover and never one with an
effect. A page runs no function: where one works with a value of the file,
`render` works the part out once for each member the value can be and the
page chooses; a part that follows a number or a text is shown as it starts
and `render` says so (`render-open`)
([examples/ui/plans.axiom](examples/ui/plans.axiom),
[docs/sketch/64-components.axiom](docs/sketch/64-components.axiom)).

What no part of the library gives is mapped onto HTML by a function too.
`Element` is one element of HTML as a structure: its name is the tag, the
fields it sets are its attributes, what is written inside it its content,
and Html has one text for it. `Kbd` is written so:

```axiom
kbd: Kbd -> Element ! {} = {
    k in Kbd => {
        return Element "kbd" {
            class = "ax-kbd ax-size-$k.size"
            Label k.name { size = sm }
        }
    }
}
```

A text in a body is joined from what the names of the body hold
(`$k.size`). A type may have one function for each language it is written
in (`html: Key -> Element`, `plain: Key -> Line`): a destination takes the
one whose result it has a text for. So a component is written from parts of
the library, or onto an element, and by a text of the destination only where
neither reaches ([docs/sketch/66-mappings.axiom](docs/sketch/66-mappings.axiom)).

Every component of the library is written this way. Html has three texts,
`Element`, `Void` (an element HTML does not close, `input` and `hr`) and
`Field`, beside the frame of the page; `button: Button -> Element`, `row: Row
-> Element` and the others hand on what the part holds. A word of a set is a
class of the sheet (`gap = md` is `ax-gap-md`), a field HTML sets by being
there stands under `if` (`if b.enabled == off { disabled = "" }`), and a
field whose name is no word of Axiom is written in quotes (`"aria-busy" =
"true"`). A field the type gives no value and the part does not write is
said (`render-open`) and written empty; the rest of the page stands. The
pages are the same as when Html had a text for each component
([docs/sketch/70-library.axiom](docs/sketch/70-library.axiom)).

Inside a structure a set alone on a line is a part without a name:
`Divider` draws a line and `Button { icon = plus }` a button that shows its
icon and no text. The set is one the file imports or names at its top; any
other name alone on a line is still a set, as it is everywhere outside a
structure ([docs/sketch/73-unnamed.axiom](docs/sketch/73-unnamed.axiom)).

The page a structure is written into is a structure too. Html holds the
line a page begins with and `$Document`: a word with a capital letter in a
`frame` names a set, and one part of it stands around the structure and is
drawn as any part is. `document: Document -> Element` writes `html`, `head` and
`body`. The look of the components is `Sheet look` of `axiom:ui-sheet`, a
sheet of `axiom:css`, and the script of a page is the `Program` of
`axiom:ui-script`; the page names both, and each is written by the
destination of its own file, Css and JavaScript, because Html has neither a
text nor a function for them. A part a file declares, named alone inside a
part a body builds (`Element "style" { look }`), stands there as the part
it is ([docs/sketch/74-page.axiom](docs/sketch/74-page.axiom)).

SwiftUI is a structure in the same way, with a set for each view instead of
one for all. In [lib/swiftui.axiom](lib/swiftui.axiom) a view is a set
(`VStack`, `TextView`, `Toggle`), its arguments are its fields, and what
SwiftUI says about a view after it is a set as well (`Padding`, `Font`,
`Background`). A `View` holds a view and what is said about it, each on a
line of its own. Every component of `axiom:ui` is a function onto them
(`chip: Chip -> View`), and the destination has one short text for each view
(`Font = '.font($font)'`). The functions stand in the file of the
destination: a function that draws a type is looked for in the file of the
part, then in the file of the destination, then in the file of the type, so
`axiom:ui` knows nothing of SwiftUI. `$fields` in a text are the arguments
a part is given, with the text `Between` of the destination between two
(`, `). A word of `axiom:ui` in an argument is written with the words of the
destination (`md` as `12`), also where the field takes more than that set
(`Length = Space | 0..999`); what only SwiftUI names is a part (`Capsule`,
`Secondary`, `Caption`), and a set alone in a body is one part of it
(`Bold`). The [native compiler](compiler/README.md#swiftui-from-a-project)
can render the standard library directly. `Requires` selects Swift
helpers for the templates a structure uses. The counter includes its
button style. Canvas also includes the picture library. The Swift
files are build outputs. The helper bodies in the destination still
contain handwritten Swift.

An import of an `axiom:` name the
core does not have is `missing-import`.

`axiom:values` holds the everyday values a project does not write itself:
`Color` (`#rgb`, `#rrggbb`, `#rrggbbaa`, or one of fifteen names such as
`teal`), `Url`, `Email`, `Percent`, `Length` (`1.5rem`), `Duration`
(`250ms`), `Path`, `Bytes` (`200M`), `FileMode` (`0400`), `Version` (SemVer,
`1.2.0-beta.3`), `Revision` (a commit, `1b2fca9`) and `Status` (`waiting`,
`running`, `done`, `failed`, `skipped`). Each is a set, so `accent: Color = "#zzz"` is `invalid-value`;
a bare name the set does not list is a missing reference, which is
information. Html writes a colour as it is, SwiftUI as `Color(axiom: "…")`,
and on hover the editor shows it as a swatch. [examples/ui/components.axiom](examples/ui/components.axiom)
arranges every component.

`axiom:css` writes a style sheet in Axiom
([docs/sketch/52-css.axiom](docs/sketch/52-css.axiom)): a `Sheet` of `Part`s,
each holding `Rule`s named by their selector whose fields are the properties
they set (`"font-size" = "13px"`), `Vars` for custom properties, `Face` for a
font, `Media`, `Container`, `Supports` and `Keyframes` around rules, and
`Comment` for a comment written into the sheet. A property `Rule` does not
declare is `unknown-field`. The destination `Css` writes it out with
`$fields`, which a destination text can use for every field an instance
sets, each through the text `Field`. The editor's own sheet is
[web/style.axiom](web/style.axiom); `axiom render web/style.axiom >
web/style.css` writes it.

`axiom:terminal` writes the screens of a program in a terminal
([docs/sketch/58-terminal.axiom](docs/sketch/58-terminal.axiom)): a `Screen`
of `Header`, `Line`, `Note`, `Gap`, `Hint`, `Check` (a part to take or leave,
`mark` on, off, fixed or missing, `here` for the cursor) and `Task` (`progress`
a `Status` of `axiom:values`). A `Line` and a `Note` take the `tone` of
`axiom:ui` (`neutral`, `accent` in bold, `good`, `warn`, `bad`). Its destination `Terminal` writes
them with the colours of ANSI and takes every ESC out of a text it is given.
The codes of ANSI stand once, in the set `Code = {bold, dim, reset, green,
yellow, red}` and its words `Words Code { bold = "\u001b[1m", … }`; every
other text writes them by name (`"  $bold$label$reset"`, `accent = "$bold"`).
That holds for any destination: a `$word` the instance has no field for is
the word of a set the destination gives words for (a block named with a
capital letter), in a text and in another word.
What changes while a screen is shown is given by the program for one render
(`axiom_core::render::render_given`: the path of the instance, a field, a
member or a text), so every word a person reads stays in the file. The screens
of `axiom setup` are [crates/axiom-cli/src/setup.axiom](crates/axiom-cli/src/setup.axiom);
`axiom render crates/axiom-cli/src/setup.axiom choose --to axiom:terminal
Terminal` prints the first one.

`axiom:render` holds `Destination` and `Words`, which every destination is
written with ([lib/render.axiom](lib/render.axiom)); a file that writes a
destination of its own imports them from there. `axiom:effects` holds the
effects a contract names, so projects say one thing with one word
([lib/effects.axiom](lib/effects.axiom)): `Files`, `Network`, `Process`,
`Terminal`, `Display`, `Input`, `Human`, `Secrets`, `Clock` and `Random`
(`read: Path -> Text ! {Files}`). `axiom:project` holds the words a project
describes itself with ([lib/project.axiom](lib/project.axiom)): `State` of a
roadmap (`done`, `active`, `next`, `later`), `Lifecycle` (`present`,
`planned`, `retiring`) and `License` as SPDX names it.

Declare one [`ClientServer`](examples/client-server.axiom) per client target.
Each client ships a server and runs locally by default. A user can choose a
named HTTPS server. If the connection fails or times out when opening a
session, show that the local server is active and why. TLS, authentication,
permission and protocol failures stop the connection. Keep data and credentials
with their server and never replay a write on a different server. Axiom checks
the declared values. Packaging and runtime tests verify the shipped client.

`axiom:net` holds names
and addresses on a network ([lib/net.axiom](lib/net.axiom)): `Hostname`,
`Domain`, `IPv4`, `IPv6`, `IP`, `Cidr` (`100.64.0.0/10`), `Port` (`0..65535`),
`Endpoint` (`qa-pc:22`) and `Protocol` (`tcp`, `udp`). `axiom:operators` is the table
of the operators and notations the core reads ([lib/operators.axiom](lib/operators.axiom)).
 README.axiom and
roadmap.axiom are written with them.

`axiom:icons` is an icon pack in SVG
([lib/icons.axiom](lib/icons.axiom)): `import { Icons } from "axiom:icons"`,
then `-> Icons.folder`. The same module exports
`ActivityIcons` for actions and status, and `ControlIcons` for interface controls. Write `import { Icons, ActivityIcons, ControlIcons } from "axiom:icons"`
to use them together. For a filter button use `-> ControlIcons.listFilter`. For example, `Icons.calendar` can label a date picker. [An example](examples/project-icons.axiom)
uses all three sets. The caller supplies the text colour and any channel background.
Each icon is written `svg"<path d='…'/>"` on a grid
of 24 by 24 as lines, for `<svg viewBox="0 0 24 24" fill="none"
stroke="currentColor">`: places (`folder`, `file`, `home`, `calendar`),
states (`checkCircle`, `warning`), actions (`plus`, `search`, `copy`,
`trash`), directions and layouts. The editor takes its own icons from it
([web/editor.axiom](web/editor.axiom)). `Svg = language"svg"` of
`axiom:languages` is checked before it is drawn: tags that close, only
elements that draw, and nothing that runs, links or loads is `invalid-svg`.
The editor lists the files of the standard library as the folder `axiom:`
and opens them read only. It stands under **System**, a row at the end of the
file list that starts closed, quiet, with the number of its files
(`System · 339`), with what the folder's `axiom.axiom` names in `system`.
The filter opens it, and so do **Show in the files** in the menu of a tab
and a step of the path under the tabs; opening a file of it leaves it closed,
since the tab says the file is open.

`axiom:languages` makes a language a set
([docs/sketch/53-languages.axiom](docs/sketch/53-languages.axiom)):
`Markdown = language"markdown"` holds every text written `markdown"…"`, and a
text in plain quotes, which says no language; `json"{}"` given to it is
`invalid-value`. What shows a language is a function on its set: the library's
`html: Markdown -> Html ! {}` uses the [Axiom Markdown reader](compiler/markdown-reader.ax).
The [core adapter](crates/axiom-core/src/markdown.rs) provides storage and the output buffer.
The [standalone program](compiler/markdown-sample.ax) uses the same word
boundary rule with [Unicode tables](compiler/unicode-ranges.ax) and a
[shared interval search](compiler/unicode-lookup.ax).
The reader budgets 262,144 table cells per document, including padding.
It displays an oversized table as ordinary Markdown text.
`Doc = Markdown`, so documentation is Markdown: every `doc` text is read as
Markdown, and `doc markdown"""…"""` says so. On hover a value of
`Markdown` or `Doc`, and any text written `markdown"…"`, is shown as HTML;
the side Docs of the editor's picture shows every `doc` text and every text
in Markdown of the open file as it reads; `axiom render
notes.md` writes a Markdown file as HTML. The core reads the part of
CommonMark documentation uses: headings with `#`, paragraphs, hard breaks,
lists (nested, tight and loose), quotes, fenced code, tables with `|`,
`---`, emphasis, strong, `~~struck~~`, code, links and `\` escapes. HTML in
the text is shown as text, an image is a link to its picture, a link goes
only to `http`, `https`, `mailto`, `#…` or a relative path, and nothing is
loaded or run. Not read: headings underlined with `===`, code indented by
four spaces, footnotes. `latex"…"` is still drawn by the editor itself, not
through a `show` line, and `Html` has no `show` yet.

Not built yet: the fields an instance leaves open are not named, an instance
has no value of its own (`Cat tom = …`), a call such as `Cat.describe(tom)`
is not decided, a quoted name cannot be named in a set
position or as a part of a path, and the stream form does not join a brace
that stands on the line after its name.
[examples/types.axiom](examples/types.axiom) shows each form,
[docs/sketch/32-types.axiom](docs/sketch/32-types.axiom) and
[docs/sketch/33-states.axiom](docs/sketch/33-states.axiom) the rest of the idea.

The formatter anchors every path to an opened directory handle, writes through
an exclusive temporary file and holds a lock on the directory while it replaces
a file; its contract and limit are described below. The installer puts
`axiom` into `~/.local/bin`, and DotNaos/architecture reads `.axiom` through the packed
core (see below); the IDE graph update remains open.

## Installation

The short way, for the command, the authoring skill and the VS Code extension.
It needs the GitHub CLI signed in with an account that may read this
repository:

```sh
gh api -H 'Accept: application/vnd.github.raw+json' repos/DotNaos/axiom/contents/get.sh > get.sh && bash get.sh
```

This downloads [`get.sh`](get.sh) with the GitHub CLI and runs it. The command and the extension are not public: since the evening
of 2026-12-10 the homepage offers no install command, `https://axlang.dev/install.sh`
and `https://axlang.dev/get` answer 404, and `scripts/publish-get.sh --push`
refuses ("Native downloads are private"). [`site/install.sh`](site/install.sh)
and the downloads path of `get.sh` (`INSTALL_BASE`) are kept for the day that
changes; they are described further down.
`get.sh` installs `axiom`
into `~/.local/bin` and hands over to `axiom setup`. On a terminal that asks
which parts to add (↑↓ move, space takes or leaves one, enter installs, q
stops) and draws each step as it goes; without one, or with `AXIOM_YES=1`, it
asks nothing and says one line per part. Its screens are written in Axiom
([crates/axiom-cli/src/setup.axiom](crates/axiom-cli/src/setup.axiom), see
`axiom:terminal` above). The part "skill" is two skills, both part of the
binary (the files of `skills/axiom` and `skills/problem-model` of its commit):
`axiom`, for writing Axiom, and `problem-model`, for knowing which model of a
problem one works in and when to leave it
([docs/sketch/79-where-one-is.axiom](docs/sketch/79-where-one-is.axiom)).
`problem-model` stands on Axiom: it is Markdown and an Axiom file,
[skills/problem-model/model.axiom](skills/problem-model/model.axiom), which
holds its decisions as sets of cases and maps that give each case its step;
`SKILL.md` carries the same blocks in their places. Both skills are also the
skills of the Axiom plugin (`.claude-plugin/plugin.json`, `skills/`).
They go in with the
[skills.sh](https://www.skills.sh/) CLI, so nothing about this repository is
sent to skills.sh; skills.sh keeps one copy of each in `~/.agents/skills/` and
links each agent's skill folder to it. Without `npx` the files are written
there directly. When a VS Code CLI is found
(`code-insiders`, else `code`), it installs the published extension package
`axiom.vsix`, fetched with the GitHub CLI; the extension is never
built here, and a failure there leaves the command and the skill installed.
The choice is kept in `~/.config/axiom/setup.axiom`. `axiom update` runs
`get.sh` of the default branch again for the kept parts, with the same GitHub
sign-in, and `axiom uninstall` removes what `axiom setup` installed, the
command last (`--yes` without asking).

**Local editor.** Open [axiom.localhost:4872](http://axiom.localhost:4872/)
after installation. On macOS and Linux with a systemd user session the
installer starts the editor now and at login. It listens only on
`127.0.0.1` and serves `~/.local/share/axiom/editor`. This folder is
separate from the private editor and from
`axiom serve <folder>` on port 4870. If your browser cannot resolve
`.localhost`, [127.0.0.1:4872](http://127.0.0.1:4872/) serves the same files.

`axiom setup --local-editor` starts or repairs the service without changing
the other parts. `axiom setup --local-editor off` stops it and removes the
login item. Uninstalling the command also removes its own login item. Both
leave the editor folder and its files in place. If the port is taken or
the login session is unavailable, setup reports why and keeps the command.
An existing Portless proxy can optionally provide a shorter address with
`portless alias axiom 4872`. Setup leaves proxy routes and trust settings alone.

**The skills are always the ones of the repository.** A binary can be older than
`main`, and the skills in it with it. So after `axiom setup`, `get.sh` brings
the files of each installed skill (`~/.agents/skills/axiom`,
`~/.agents/skills/problem-model`) to `skills/<name>` of the commit the
install runs for, through the GitHub CLI: it compares each file with the name
git gives its content and fetches and writes only the ones that differ, all of
them or none. From downloads (`INSTALL_BASE`, not public today) it does this when a
GitHub sign-in can read the repository, and otherwise leaves the skill of the
build. `axiom update --skill` does only this step, and the skill tells an
agent to run it once when it starts work with Axiom, so an agent has the
newest model of Axiom ([references/model.md](skills/axiom/references/model.md))
without a new build.

**Run it as often as you like.** The install command, `axiom setup`,
`axiom update` and `axiom update --skill` replace in place and end in the same
state every time; a second `axiom update --skill` fetches no file and writes
none. What does change with each `axiom setup` is the note skills.sh keeps of
its own install (`~/.agents/.skill-lock.json`: the time and the scratch folder
it took the skill from).

Setup preserves unrelated files and skills. If it finds the older
`DotNaos.pseudocode` extension, it shows how to remove it manually.
skills.sh replaces the skill folder when it installs, so `axiom setup`
reads what is in it and no part of the skill before, and puts it back after.
A skill folder that is a link to another place is not written into. Only
`axiom uninstall` removes, and it asks first. Every published binary since
`build-28171e019777` and every build from source has `setup`; `get.sh` stops
with a hint to `AXIOM_BUILD=1` when the binary it took has none. To install a
branch, tag or commit, end the command with `| bash -s <ref>`.

| Setting | Effect |
| --- | --- |
| `AXIOM_BIN_DIR` | where the command goes (default `~/.local/bin`) |
| `AXIOM_BUILD=1` | build from source even when a binary is published |
| `AXIOM_LOCAL_EDITOR=0` | skip local editor setup for this installation or update |
| `AXIOM_SKILLS=0` | leave the skill out |
| `AXIOM_EXTENSION=0` | leave the VS Code extension out |
| `AXIOM_CODE` | the VS Code CLI to install into (default `code-insiders`, else `code`) |
| `AXIOM_YES=1` | ask nothing; install the parts the settings above name |

A published binary is taken when there is one for the machine: the one of the
commit, else the newest. Binaries carry the editor page and are attached by
hand to a release `build-<commit>` with [`scripts/publish-binary.sh`](scripts/publish-binary.sh)
(there is no CI), which also packs `axiom.vsix`; they are not versions of the
language. Without one, `get.sh`
builds with Cargo and includes the editor when npm and the
`wasm32-unknown-unknown` Rust target are available and local setup is enabled.
The checksum next to a file
guards the download, not who built it.

Not in use since 2026-12-10, when the downloads were taken off the public
pages again: the downloads at `https://axlang.dev/get` were one such release copied into
the folder `get/` of the public pages with
[`scripts/publish-get.sh`](scripts/publish-get.sh) `--release build-<commit>`:
`build` (the commit), `get.sh` of that commit, each binary and `axiom.vsix`,
each with its checksum (static downloads, 2026-12-10). `axiom setup` then takes the extension from there too and
keeps the address, so `axiom update` takes the downloads again. The script
pushes only with `--push`; since 2026-12-10
`get/` holds a build, and a newer one goes there the same way, by hand.
`AXIOM_GET=file:///…` points `install.sh` at a copy to try.

How a run of `axiom setup`, `update` and `uninstall` goes is described in
Axiom in [`crates/axiom-cli/src/setup.spec.axiom`](crates/axiom-cli/src/setup.spec.axiom):
the keys and the choice, and the order of the steps, with bodies; what
touches the machine as contracts without one. `axiom gen` writes it as Rust,
[`setup_flow.rs`](crates/axiom-cli/src/setup_flow.rs), and leaves those
contracts as the trait `Open`, which `setup.rs` does by hand: the screens,
the keys read from the terminal, finding, installing, keeping and removing.
After a change of the description, generate it again:

```bash
axiom gen crates/axiom-cli/src/setup.spec.axiom --to rust > crates/axiom-cli/src/setup_flow.rs
```

A test of `cargo test` fails while `setup_flow.rs` is not what that writes.

On a Mac the installer also has a window, written in Axiom like Canvas:
[`apps/installer/installer.axiom`](apps/installer/installer.axiom) in the
words of `axiom:ui` (`Steps`, `Pages`, `Page`, `Switch`, and `Process`, which
runs a command once and writes what it says into a value), drawn by
`axiom:swiftui`. It is a wizard: the steps stand in a column of glass on the
left (Welcome, Command, Agent skill, VS Code, Review, Install), done ones with
a check, and each step is a page with Back and Continue. The last runs `axiom
setup --yes --skill on|off --extension on|off --command ~/.local/bin` of the
command the app carries; `--command DIR` puts that command into DIR. From
macOS 26 its buttons and the column are the Liquid Glass of the system, with
a material and a capsule before it; turning a page is animated. Close on the
last page ends it: a `Window` closes when its `open` turns off. Build it on a Mac with Xcode and the `axiom` command to package.
[The Axiom build model](compiler/targets/applications.ax) also
generates the Canvas build script.

```bash
export AXIOMC="$PWD/target/native/axiomc"
apps/installer/build.sh
examples/apps/canvas/build.sh
```

The scripts write locally signed apps under `out/installer` and
`out/canvas`. They use `AXIOMC` when set. With neither override
they look for `axiomc` on PATH, then use `axiom`. Setting only
`AXIOM` selects the original renderer. Set both variables to
package a specific CLI while rendering with the native compiler.

### The homepage, the docs and the playground

[`site/`](site) is the public page, <https://axlang.dev/>: the homepage
(`index.html`, `site.css`, `site.js`, the mark as a turning body in `logo.js`,
the field of points in `engine.js`, the values a text shows in `draw.js`, the
node editor under a text in `nodes.js`, the solid of a text in `solids.js`,
the tour read step by step in `read.js`, the editor's JetBrains Mono, and
`install.sh`, the file the install command runs), the docs at `/docs/`
(`site/docs/*.mdx`) and the playground at `/play/` (`site/play.mdx`). The
homepage shows the mark with one line on it and, at its foot, what Axiom
is and the way to each example; a stage; one sentence about Axiom; an
interface and a roadmap that follow their text; the language in seven
steps, the editor in three and a 3D model in one. It closes on ink with the
install command and one button that copies it, the first commands beside
it and the foot of the page.

```sh
npm run build        # makes out/src/axiom_core.wasm, the core the pages run
npm run build:site   # writes the page into out/site and its list into out/site.files
```

**The playground.** Every text in Axiom on these pages can be changed, and
the checker answers under it: findings as `axiom check` prints them, the
editor's note for a member no case takes (`open: usbA`), a mark on the line,
and two buttons that show the same text nested or as a stream. It is the
real core, compiled to WebAssembly (`axiom_core.wasm`, 1.8 MB, fetched when a
text comes near; `site/core.js` calls it, `site/play.js` is the editor).
The build writes paths below the builder's home folder as `~`, and
`site/publish.sh` refuses a core that still names a folder of the machine.
Nothing a visitor writes leaves the browser. A text is checked on its own:
imports between texts and the editor's picture of routes are not there. The
playground page shows seven examples, the last one a solid with its
picture, and `/play/#play=<base64url>` opens a
text of one's own, as the editor's playground links do.

**The build.** [`scripts/build-site.mjs`](scripts/build-site.mjs) runs every
text of the pages through the same core: a text marked `wrong` must have an
error, every other text must have none, or the build fails; the first
answer under each text is written into the page, so it is there before any
script runs. The docs are MDX, compiled with `@mdx-js/mdx` and rendered to
plain HTML with Preact at build time only; the pages carry neither. A fenced
block ```axiom name.axiom` is a playground (`wrong`, `still` for a text that
is shown with its answer and not changed, `sketch` for design the checker
does not read, `flow` for a text whose functions are drawn under it, `shown`
for one whose shown values are listed, `model` for one whose solid is
drawn), ```sh` a command line, a table is written with pipes, and
`<Design>` marks what is not built yet. Each file starts with
`export const meta = { title, group, order, about }`.

**Writing the docs.** The docs are files of this repository and are written
like its other files; `axiom serve` is meant to become the place where they
are edited (open in `work.axiom`: it reads `.axiom` files only today).

On 2026-12-07 the site adopted a small Node build for the MDX files in this
repository. The Axiom editor manages the content directly. The playground
publishes the compiled WebAssembly core. The source, the `axiom` command
and the extension stay private under the decision of 2026-12-06.

Code on the page is gray, told apart by light and weight. The switch
**Colour** in the bar turns on the hues of the editor (and of the water on
the stage, the light on the mark and the three words of the sentence); the
coloured page opens as a circle from the switch, and the choice is kept in
the browser. The colours come from a small reader in `site.js` that tells
words apart by their shape; it is not the checker.

The seven steps are a short introduction: a set lists what is allowed, a
pattern is a set too (`regex"…"`), a function is a contract, every member
gets a case, parts and what they use, the three surfaces of one tree (a
switch shows the same text nested, indented and as a stream) and a value
that points at another. Each is a playground: a small text and
what the checker says about it, there and then. The stamp is no step of the
homepage any more; it has its page in the docs, marked as in design.

Three more steps show the editor (2026-12-08). A function with a body has
the node editor under its text (`data-mode="flow"`, in the docs and the
playground a fence with the word `flow`): the editor's own canvas, which
draws the workflow and writes the text when a dot is wired, an action added
or a node changed in its strip. `site/nodes.js` is its host on the page: the
graph is read by the public core (`flows`), a change is written into the
text through the browser's own editing, so an undo takes it back, and
nothing is kept, not even where a node was dragged to. While the stream is
shown the canvas waits: it works on the nested text. The build copies the
compiled `canvas.js` and `workflow.js` from `out/web` and cuts the rules of
the canvas out of `web/style.css` (between `canvas:begin` and `canvas:end`)
into `canvas.css`; the page gives them its own colours. These three files
bring the node editor to the playground (2026-12-08). Every value of a
text is shown in a row under it, as a swatch or as the members of its set,
and picking a member writes it into the text (`data-mode="shown"`, drawn by
`site/draw.js` from the core's `values`). The third step is a picture of
the list of agents and changes, and says so: the page serves no folder and
hears no agent.

One step shows a 3D model (2026-12-08; its own short tour, `#solids`): a
plate with a hub and a row of three holes, written in 25 lines, and beside
it the picture of the solid it builds (`data-mode="model"`, in the docs and
the playground a fence with the word `model`). The picture is the editor's
own Model view. `site/solids.js` is its host on the page: the solids are
read by the public core (`solids` in `site/core.js`) on every change of the
text, so a changed number is a changed picture; a click on a face selects
the text of its shape and brings that line into the window; the caret in a
part lights the faces of that part. Nothing is kept. Two things differ from
the editor. The wheel scrolls the page and comes nearer to the solid only
with Ctrl or Cmd, which is also a pinch on a trackpad, as on the node
editor. And the view's `scrollIntoView` for the name of the shown solid is
held to its own row, because on a page it would move the page each time the
text is read. The build fails when a text marked `model` builds no solid
that can be drawn, or leaves a note. It copies the compiled `solid.js` and
`model.js` from `out/web` and cuts the rules of the view out of
`web/style.css` (between `model:begin` and `model:end`) into `model.css`;
its bar uses rules that are already in `canvas.css`. With the three files of
the node editor, these files added 3D to the public site on 2026-12-08.
The docs have a page for
solids (`site/docs/solids.mdx`: the operators, the shapes and their fields,
two texts with their pictures, and what is open), and the playground has
the bracket of `examples/solid.axiom` as an example, its picture beside the
text where the window has room. A text with a solid has no switch for its
surface: the solid is read from the nested form.

The tours are decks (`site/read.js`). Where the window has room (at
least 900 wide, and every step fits in it at three quarters of its size or
more), a tour holds still under the bar while the page is scrolled and
shows one step at a time: first the step as it is, then one phrase after
the other, each lighting the lines it names in `data-lines` while the
others stand back, and with a workflow the nodes of the kind it names
(`data-node`). Only when the last phrase of the last step is read does the
page move on. The numbers beside the title go to a step. Nothing takes the
wheel away: the tour is a tall section with a sticky inside, and the place
of the scroll says which step and phrase is shown, so scrolling back goes
back. In a narrow or low window, and with reduced motion, the steps stand
under each other and a text is read while it crosses the middle of the
window, the phrase repeated under it. Pointing at a phrase lights its lines
at once. A text that was changed or has the caret is left alone. No library
does this.

The buttons are made of points (`site.js`, a 2D canvas each): at rest the
points stand as the frame of the button; under the pointer, with the focus
or while the button is on, they fly to a grid and grow until they touch, a
white ground on which the label reads black; near the pointer the ground
comes a little apart, and a press scatters it for a moment. Each button has
an icon, one stroked path on a grid of 24 as in the editor. Someone who asked
for less motion gets plain frames that fill, and the colour without the
circle.

The stage is a short text and the object it says, drawn as a field of points
seen as through water (`engine.js`, plain WebGL, no library). The text is
written line by line; what a line defines appears as a loose sketch, and it
becomes firm, with a glow that fades, once a later line names it. The text can
be changed: the object follows when the text reads, and while it does not, the
object stays a sketch and the line that fails is named below the text. The
pointer pushes the points aside and bends the picture around it. The reader in
`engine.js` is a small one of its own for these objects (numbers, finite sets,
functions over them and a few ground shapes); it is not the checker, and what
it accepts is not a statement about the language. Someone who asked for less
motion, or a browser without WebGL, gets the text standing still.

The mark is drawn with
[three.js](https://threejs.org) 0.187.0 (MIT), the only library on the page
(2026-12-07). It is self-hosted as `site/vendor/three.min.js`, made once from the npm
package with `esbuild build/three.module.js --bundle --minify --format=esm`. [`site/publish.sh`](site/publish.sh) copies
one commit out, builds the page from it and puts exactly the files the build
lists into the website repository, whose GitHub
Pages answer at <https://axlang.dev/>; nothing else of this repository goes
there, a file the script does not name stops it, and so does any file of
the page that names a folder of the machine it was built on. The page is public, the repository is not: the command installs for
people whose GitHub sign-in may read it.

`axlang.dev` is registered at Cloudflare (2026-12-06). Its DNS records are set
by hand in the Cloudflare dashboard, without the proxy, so that GitHub can
issue the certificate: four `A` records of the name itself to GitHub Pages
(`185.199.108.153` to `185.199.111.153`) and `www` as a `CNAME` of
the configured GitHub Pages domain.

From a checkout, run the installer to build the native command. If a VS Code
CLI is available, it also installs the extension and opens the Agent Plugin
installer.

```sh
./install.sh
```

The installer builds the native binary with Rust/Cargo and installs it
atomically to `~/.local/bin/axiom` (`AXIOM_BIN_DIR` overrides that directory). Add that
directory to `PATH`. The installed binary needs **neither Node.js nor VS Code**.
Building from source needs Rust/Cargo and either Node.js 22+ or a
current `axiomc` supplied through `AXIOMC`. Checking a file runs no
source program.

For a standalone installation from a checkout:

```sh
./install.sh --cli-only
```

Without a detected VS Code CLI, installation is standalone automatically.
For the editor, install Node.js 22+, npm, VS Code 1.100+, and the Rust
`wasm32-unknown-unknown` target (`rustup target add wasm32-unknown-unknown`).
The installer prefers `code-insiders`, then `code`; `AXIOM_CODE=code ./install.sh`
overrides that choice. It builds a portable VSIX containing both the Rust
analysis core and the Axiom reader as WebAssembly and opens VS Code's
official Agent Plugin installation flow.
It prepares the WASM Rust target before building and completes both builds before
replacing an existing native executable. Native builds explicitly select the Rust
host target, even when Cargo defaults to a cross-compilation target.
Confirm its trust/install prompt if shown. No native addon or Rust toolchain is
needed to run the installed extension.

**Axiom: New Example Document** opens an unsaved example after installation.

The package and language ID are `axiom`, the extension ID is **`DotNaos.axiom`**,
and the repository is **`DotNaos/axiom`**. The TextMate root scope is `source.axiom`.

The renamed extension has a new ID. After successfully installing it, uninstall
`DotNaos.pseudocode` so there are not two active language providers;
`axiom setup` names the command and does not run it.
No project documents or user settings are rewritten. Existing `.pseudo` files
remain readable as legacy input; new documents use `.axiom`.

### Private Codespaces

The [dev container](.devcontainer/devcontainer.json) builds the CLI and a local
VSIX when the Codespace is created. After connecting, open an `.ax` file
and check the Axiom language mode. Run `target/debug/axiom --version` to
check the CLI. Rebuild with `bash .devcontainer/setup.sh build` and run
`bash .devcontainer/setup.sh attach` to install the new extension.

For a manual review, [axiom-pull.sh](scripts/axiom-pull.sh) reads a private
archive with GitHub CLI. Use `AXIOM_REVIEW_REF` to select a reviewed revision. The reviewer runs it in a separate checkout
that can read this repository. The script only adds missing text files.
It skips known drafts and private markers, preserves the license and existing
files, and leaves the index untouched. Review each file before staging it.
For a Codespace without access to this repository, run
`bash scripts/axiom-pull.sh --pack` in the private checkout. This prepares
`target/axiom-pull.sh` from committed HEAD. Transfer only that file to a
temporary directory in the reviewer’s Codespace and invoke it from the
review directory. A filtered snapshot can be incomplete. It is not a
release package.

### Invitations: Axiom without the repository

Not in use yet: no gate runs anywhere, and the install command does not know
a code. What is built is the part that makes and checks codes
([crates/axiom-cli/src/invite.rs](crates/axiom-cli/src/invite.rs), design in
[docs/sketch/39-invite.axiom](docs/sketch/39-invite.axiom); 2026-12-08:
people should get Axiom without getting the repository).

```sh
axiom invite new Ada --codes invites.json    # prints AX-XXXXX-XXXXX-XXXXX-XXXXX, once
axiom invite list --codes invites.json
axiom invite end Ada --codes invites.json
axiom give published/ --codes invites.json   # http://127.0.0.1:4871/
```

A code is 100 bits from the system, one per person, and is shown once. The
file of codes (`--codes`, else `AXIOM_INVITES`, else `invites.json`; mode
600) keeps the SHA-256 of a code, the name and the days it was made and
ended, never the code. `axiom give` serves the regular files that lie
directly in one folder under a plain name: `GET /v1/list` (name, size,
SHA-256) and `GET /v1/file/<name>`, both only with
`authorization: Bearer <code>` and a code in force; a code in an address is
not read. A link, a hidden file and a folder give nothing. The file of codes
is read for every request, so ending a code needs no restart. The log
(stderr) names the person, the file and the answer, never a code. Requests
without a code in force get 401 thirty times a minute, then 429; a code in
force is always served. The gate speaks plain HTTP and binds 127.0.0.1
unless `--bind` says otherwise: the certificate belongs to the route in
front of it.

## Standalone checking

```sh
axiom check .
axiom check path/to/contract.axiom
axiom check . --json
```

Exit **0** means no language errors, **1** means language errors, and **2** means
usage, I/O, encoding, or discovery-limit failure. Missing definitions/imports and
open models remain informational; implementation-anchor and project-configuration
profile problems are warnings. CLI findings use the same configuration inspection
and core diagnostics as the editor, without duplicating core findings.
An empty result is not proof that unsupported expressions were understood.
The checker skips `@draft` bodies. In a folder using `stored = lines` or
`stored = indent`, it converts only Axiom source. Imported Markdown, MDX and
JSX keep their original bytes. A JSX renderer can also contain implementation
anchors. The folder editor never offers to write it.

`verify` returns **2** for a draft or an incomplete check even when another
finding is an error. Its JSON retains the individual statuses `refuted`,
`unverified` and `open`.

JSON has the deterministic shape `{ "version": 1, "findings": [], "errors": [] }`.
Findings contain `uri`, zero-based UTF-16 `start`/`end` offsets (end exclusive),
`severity`, `code`, and `message`. Errors contain `path`, `code`, and `message`.
Findings sort by URI, range, code and message; errors sort by path, code and
message. JSON goes to stdout, including failure reports. Human output uses decoded
filesystem `path:line:column` locations, with one-based lines and UTF-16 columns;
`--help` and `--version` are available. `axiom --version` prints the version and
the commit it was built from (`axiom 0.6.0 (<commit>)`); the core says the same
through its `version` call, `axiom serve` through `GET api/version`, the MCP
server in `serverInfo` (`0.6.0+<commit>`), and the editor in its status bar
(`Axiom 0.6.0 · <commit>`), so every place that runs Axiom (the editor in Chat,
the ChatGPT workbench) shows which Axiom it is. A build without `.git` takes the
commit from `AXIOM_COMMIT` (`scripts/publish-binary.sh` and `deploy/publish.sh`
set it).

Directory checking discovers `.axiom`, `.ax`, legacy `.pseudo`, and supported code files
for explicit `@axiom implements` comments. Markdown/MDX is loaded only through
imports. `.git`, `node_modules`, `out`, `dist`, `.vscode-test`, and `target`
directories are excluded. Symlink directories are not traversed; selected,
imported, or discovered source files must be regular non-symlink files. Path
components are checked before collapsing `..`, so `symlink/../file.axiom` cannot
conceal traversal. Relative imports cannot leave the selected root. For a file
inside the current working
directory, that directory is the root; for an external file, its parent is the
root. A file check loads that file and its transitive imports, and for each
`.axiom` or `.ax` file it reads the folder of the same name beside it
(`home/` beside `home.axiom`), whose files go on with the instance that file
declares, and the file whose instance the file's own folder goes on with
(`private.axiom` for `private/home.axiom`); it loads no other neighboring
declarations. Directory checks preserve the legacy `.pseudo`
workspace namespace.

Discovery is bounded to 10,000 directory entries/dependencies, depth 64, 2 MiB per
source, and 64 MiB total source bytes. Exceeding limits returns 2, as do unreadable
files, invalid UTF-8, and unsupported file types. A genuinely absent imported file
is informational; an access failure is never treated as successful checking.

## The settings of a folder: `axiom.axiom`

How the files of a folder are written is said in the folder, in the language
itself (2026-12-08). `axiom check` and `axiom verify` read `Axiom { }` from
the file `axiom.axiom` (or `axiom.ax`) at the root of what they check, and
hold every file of the language below it to what it says:

```axiom
Surface = {braces, indent, lines}
Language = {en, de}
Case = {PascalCase, camelCase, snake_case, UPPER_CASE}
AxiomFile = regex"[a-z][a-z0-9-]*\.(axiom|ax)"

Axiom {
    surface: Surface = braces
    language: Language = de
    files = AxiomFile
    names {
        set: Case = PascalCase
        function: Case = camelCase
    }
}
```

The file declares the sets its values come from, so `axiom verify` checks it
like any other file; the short form `surface = braces` reads as well. A rule
that is not written does not apply, and a folder without the file is held to
nothing. [axiom.axiom](axiom.axiom) is the one of this repository. The names of
files are a set like any other (2026-12-10), so the rule has a name, and a name that
breaks it is reported as ``the name `Bad.axiom` is no AxiomFile``.

| Setting | What it says | What is found |
| --- | --- | --- |
| `surface` | Output of `axiom view`: `braces`, `indent`, or `lines`. The folder editor opens in that view. | |
| `stored` | On-disk format, default `braces`. Set it and explicitly convert existing sources with `axiom fmt . --from braces`. | |
| `spelling` / `words` | Opt-in dictionary warnings and a set of additional project words. | |
| `language` | The language of comments, `doc` and `todo` texts: `en` or `de`. | `language`, a warning: a text that reads as the other language. It is read from the small words of a sentence (`the`, `and`, `der`, `und`), so a text of fewer than four words, or with fewer than two telling ones, is not judged. |
| `files` | The set of names every `.axiom`, `.ax` and `.pseudo` file may have: a set declared in the file as `regex"…"` (`files = AxiomFile`), or `regex"…"` itself. Like every regex set it holds the whole name. The older form, a text (`files = "^…$"`), still reads; its pattern is found anywhere in the name. | `file-name`, an error, at the start of the file. |
| `names` | The case of the names a file declares, by what they are: `set`, `function`, `member` (of a set written in braces), `value`, `field`, `structure` (a project, module, component, service, namespace or config). | `name-case`, an error, at the name. A name in quotes is held to no case. |
| `notation` | Default operator view, `signs` or `en`. The editor stores signs. | A word in a name position keeps its spelling. |
| `signs` | Own words for signs, `signs { "->" = "nach" }`, one text or a set of texts, with or without `notation`. | `notation-twice`, an error in the settings file: a word for two signs. |
| `system` | The folders and files that are the folder's system, not its own work: `system = {"lib", "web", "package.json"}`, paths from the root. The editor's file list keeps them, with the standard library, under a row System that starts closed. | `settings-value`, an error: no set of paths, or a path with `..` or a `/` at an end. |

The web editor and VS Code's **Open in My Notation** store the same signs.
Choose **Notation** in the web editor or set `notation` and `signs` in
`~/.config/axiom/axiom.axiom` for a personal view. The folder setting is
the default view. Settings files use signs.

```axiom
Axiom {
    notation = en
    signs {
        "|" = "orElse"
    }
}
```

With this profile, `A orElse B` is stored as `A | B`. Another reader
can see `A union B`. In `plus: Integer = 1 plus 2` the field name stays
`plus`. Use one word per sign. The editor checks that translating back
recovers the exact spelling before it accepts the conversion. If an edit
is ambiguous, use the configured spelling or switch to Signs. This check
covers operator notation. Formatting and changing block layouts are
separate operations. The CLI still reads existing folder notation.

A setting that is none is `settings-unknown` (a warning), a value that a
setting cannot have `settings-value` (an error), both in the settings file;
the settings that do read still hold. The settings file follows no rule of its
own folder, and a `@draft` file is held to none.

For spelling warnings, set `spelling = on` and supply `axiom.en.words` or
`axiom.de.words` at the root (one word per line, selected by `language`, English by
default). Add project terms with `words = {Axiom, Tailnet}`. No dictionary is bundled
or downloaded. The CLI checks comments, doc/todo text and declared names; it does not rewrite them.

The compiler and editor share an [Axiom parser](compiler/filename-pattern.ax)
and a [bounded matcher](compiler/filename-match.ax). They support these
regular expression forms for filenames:
characters, `.`, classes `[a-z0-9_-]` and `[^…]`, `\d \w \s` and their
opposites, `^` and `$`, groups `( )` and `(?: )`, `|`, and the repeats
`* + ? {n} {n,} {n,m}`. It matches when it is found anywhere in the name, so a
pattern for the whole name starts with `^` and ends with `$`. Not read, and
said so as `settings-value`: a part named again (`\1`), looking ahead or
behind, lazy repeats, flags. Inside `regex"…"` a `\` is written once, as
everywhere in such a literal; inside the older text form it is written `\\`.

A rule can contain up to 2,048 Unicode scalars, 700 nodes and 32 levels
of groups. The matcher checks up to 512 scalars in a basename. It reports
`file-name-open` if the name or the search exceeds its bounds. Only a
definite mismatch produces a `file-name` error.

The editor (`axiom serve`) holds the open file to the same settings while it
is written: it reads the folder's `axiom.axiom`, reads it again when it
changes, and shows `name-case`, `file-name` and `language` beside what the
core finds; in the settings file itself it shows `settings-unknown` and
`settings-value`. Spelling is only checked by the command, which has the
lists of words. The playground has no folder and is held to nothing.

The VS Code extension does the same for every file of a workspace folder
whose root holds an `axiom.axiom` or `axiom.ax` (`src/settings.ts`): the
findings stand beside the others in the editor and in the Problems list, and
follow the settings file as it is written. It does not check spelling, and it
reads every file in braces: a folder with `stored = indent` or `lines` is not
read in that form there.

Not built (docs/sketch/42-settings.axiom, `work.axiom`, namespace `Settings`):
settings of a folder below the root. `language` is the language of what
a person writes for a reader; the words of the language itself stay English.

## Axiom: verify, fmt and the core package

```sh
axiom verify .            # strict structural check, see above
axiom verify model.axiom --json
axiom fmt .               # rewrite .axiom files in place
axiom fmt . --check       # list unformatted files, exit 1 if any
axiom view work.axiom --as lines     # the same file as a stream, see docs/surfaces.md
axiom view notes.lines --from lines  # a stream text back to the stored form
axiom deltas examples/targets.axiom  # the targets of a file: steps, split and state
axiom render examples/ui/board.axiom --to examples/ui/html.axiom  # a structure through a destination
axiom gen examples/gen.axiom --to typescript  # a file as source code of another language, see below
```

`axiom view` was called `axiom show` until 2026-12-09; the old name still
answers, prints the same and says the new name on standard error
([docs/sketch/43-show.axiom](docs/sketch/43-show.axiom), point 6).

`verify` is described above (array of diagnostics, exit 0/1/2); `axiom check` keeps
its JSON shape. `fmt` changes layout: four-space indentation by bracket depth, no trailing
whitespace outside strings, at most one blank line in a row (none before a closing
bracket) and one final newline. Multi-line strings and block comments stay
byte-for-byte. One word is taken out first: `type` in front of a name, where
`check` names it (`type-word`); a name alone is a set, so the text means the
same without it. After that the result is re-tokenized and the file is left
alone unless every token and comment is unchanged. `@draft` files are skipped; files with carriage
returns, open strings or open comments are reported and left unchanged. Exit 0 =
done, 1 = `--check` found files, 2 = usage/I-O/refused file.

The self-hosted compiler shares [the layout rules](compiler/layout.ax)
with the CLI and editor. Use `target/native/axiomc fmt --check a.ax b.ax`
to print each file that needs formatting, or pipe one input to
`target/native/axiomc fmt` for the formatted bytes. This command keeps
legacy `type` words, requires balanced brackets and never edits files.
See [native commands](compiler/README.md) for limits and exit codes.

`show` reads a file in one surface and prints it in another without writing
anything. `braces` is the stored form; `lines` shows the same tree with every
line complete: a block is its head, and `at <path>` says where the following
lines go. Comments and blank lines are part of the tree, and translating to
`lines` and back gives exactly the bytes `fmt` writes. The grammar and the
laws it keeps are in [docs/surfaces.md](docs/surfaces.md). Exit 0 = printed,
1 = the text does not read (`file:line:column: error [code] message`), 2 =
usage or input error.

`deltas` reads one file (or `-` for standard input) and prints every target
in it: its state (`done`, `next`, `later`), the fields it states with what
they are now and what they shall be (`colours: model -> core`, or `serve =
built (reached)`), what its split lacks (`gap:`, `surplus:`, `twice:`) and,
indented under it, its parts with the parts they come after. `--json` prints
the same tree as data. It writes nothing and decides nothing: the findings
belong to `check` and `verify`. Exit 0 = printed (also when the file has no
target), 2 = usage or input error.

`render` writes a structure out through a destination: `axiom render
examples/ui/board.axiom --to examples/ui/html.axiom` prints a page,
`--to examples/ui/swiftui.axiom` a SwiftUI view of the same structure. Both
files are read with what they import. A name after a file picks the instance
when the file has more than one at its top (`axiom render view.axiom Board
--to all.axiom Html`). The result goes to standard output. What could not be
written out goes to standard error with its place: a set the destination
has no text for and no function draws (`render-missing`; its parts are still
written), a function that could not be worked out (`render-value`), a field
without a value (`render-open`), a text that asks for something the set does
not have (`render-unknown`), a value that is not one text, number or name
(`render-value`). No file is written, and nothing is run but a function
without effects that draws a part (above). Exit 0 =
rendered, 1 = rendered with something left out, or nothing to render, 2 =
usage or input error.

How `fmt` writes: the new text goes to an exclusive temporary file in the same
directory and is renamed over the original. During that step `fmt` holds an
exclusive advisory lock (`flock`) on the directory, so two `fmt` runs, or any
tool that takes the same lock, never overlap. Right before the rename the
original must still be the same file with the same bytes; otherwise it is
reported and left alone (exit 2). A program that ignores the lock and changes
the file between that last comparison and the rename loses its change, as with
any save by rename; do not run `fmt` on a file another program is writing.
Symbolic links are never followed, neither for the target nor for a directory
on the way to it. A directory is formatted while it is walked, so the number of
open files does not grow with the size of the tree.

`npm run pack:core` packs the editor-independent core (`graph.js`, `core.js`,
the WASM analysis, Axiom reader and type declarations) as `dist/dotnaos-axiom-core-<version>-<commit>.tgz`.
It refuses uncommitted changes to `src/`, `crates/`, `compiler/` and
`scripts/build-readers.mjs`, so the tarball name pins the exact commit. Consumers vendor that tarball; it is not published to a registry.
DotNaos/architecture uses it to show `.axiom` files in `/graph`.

### Source code of another language: `axiom gen`

`axiom gen <file> --to typescript|rust|cpp` prints the types, values and functions
of one Axiom file as source code of another programming language (2026-12-08).
This is a first cut with three languages and Nix; `axiom gen --list` prints them.
C++ is one C++20 header inside a namespace named after the file. Numbers on a
grid (`Grid(Number)`, `t[i, j]`, `for i in 1..n by 2`, `while`, `sqrt`, `abs`,
`min`, `max`) are generated for every language, so a numerical solver can be
written in Axiom and run as C++ (examples/numerics.axiom,
docs/sketch/57-numerics.axiom). `each j in 1..n` is a loop whose rounds may run
at once: C++ gives it as an OpenMP loop, the other languages as a plain one;
`gen` refuses conflicting writes. If a read could see another round's
write, the generator keeps the loop in source order. The checkerboard
solver stays parallel because its neighbours have opposite parity.
Compiled with `-DAXIOM_MPI`, the C++ splits the rounds among the processes of
MPI and hands the lines each wrote to all of them; the program starts MPI.

It is not `render`. For `render` an author writes a destination, one text per
set, and a tree of instances is put through it. For `gen` nobody writes a
text: what the language itself says (a set, a record, a contract, a body of
cases) gets the form the target language has for it.

```sh
axiom gen examples/gen.axiom --to typescript > gen.ts
axiom gen examples/gen.axiom --to rust --json   # {language, text, notes} as data
axiom gen --list
```

The code goes to standard output. Every place that was left open or not
generated goes to standard error as `file:line:column: note: message`, and
the last line counts them (`generated, 3 places left open`). No file is
written. The file is read with what it imports: a set or function of another
file that this file uses is generated with it. Exit 0 = generated (also with
notes), 1 = nothing generated because of the file (a `@draft`, or a text
`axiom check` reports an error in), 2 = usage or input error. The first line
of the result names the file and the sha256 of its text and says that it is
not to be edited; the same text gives the same bytes.

What is generated for what:

| Axiom | TypeScript | Rust |
| --- | --- | --- |
| a listed set, `Tone = {plain, loud}` | `"plain" \| "loud"` and `toneMembers` | `enum Tone` with `ALL`, `as_str` and `FromStr` |
| a set of numbers, `Width = 10..120 by 2` | `number` and the guard `isWidth(n)` | `struct Width(i64)` (`f64` when not whole) with `TryFrom` and `get` |
| `Number`, `Integer`, `Natural`, `Text`, `Bool` | `number`, `number`, `number`, `string`, `boolean` | `f64`, `i64`, `u64`, `String`, `bool` |
| a record, `Card { tone: Tone = plain; title: Text }` | `interface Card` and `cardDefaults` | `struct Card` with `Default` when every field has a value, else `Card::default_tone()` |
| a union, `Answer = Receipt \| {declined}` | `Receipt \| "declined"` | `enum Answer { Receipt(Receipt), Declined }` |
| `List(T)`, `2 of T`, `(A, B)` | `T[]`, `T[]`, `[A, B]` | `Vec<T>`, `Vec<T>`, `(A, B)` |
| an open name, `Receipt` | `{ readonly __open: "Receipt" }` | `pub struct Receipt;` |
| an effect, `effect Bank` | an open type, given as `effects: { Bank: Bank }` | `trait Bank {}`, given as `effects: &mut E` |
| a value, `columns: Number = 3` | `export const columns: number = 3` | `pub const COLUMNS: f64 = 3.0` |
| a contract without a body | a method of `interface Open` | a method of `trait Open` |
| a body of cases | a `switch` with a case for every member | a `match` with an arm for every member |
| `let x = v`, `var x: T = v`, `x = v` | `const x: T = v`, `let x: T = v`, `x = v` | `let x: T = v`, `let mut x: T = v`, `x = v` |
| `for item in list { … }`, `if c { … } else { … }` | `for (const item of list)`, `if (c)` | `for item in list.clone()`, `if c` |
| `and`, `or`, `not`, `==`, `!=`, `<`, `+`, `-`, `*`, `/` | `&&`, `\|\|`, `!`, `===`, `!==`, `<`, `+`, `-`; `+` of two lists `[...a, ...b]` | `&&`, `\|\|`, `!`, `==`, `!=`, `<`, `+`; `+` of two lists `[a, b].concat()`, of two texts `format!` |
| `entry.path`, `Placed(path: p, parent: q)`, `[a, b]` | `entry.path`, `{ path: p, parent: q }` (a field not given takes the value of the type), `[a, b]` | `entry.path.clone()`, `Placed { path: p, parent: q }`, `vec![a, b]` |
| `floor(x)`, `round(x)`, built in unless declared (`round` takes a half up) | `Math.floor(x)`, `Math.round(x)` | `(x).floor()`, `(x + 0.5).floor()` |

The check of a set of numbers counts as the checker does: the ends belong to
the set, and the step is counted from the lowest number (from zero where
nothing is lowest). A value that is a pointer (`again: Tone = -> first`) is
the value it points to. A function that calls a contract without a body is
given all of them as one more argument (`open`), and the effects it names
after `!` as another (`effects`). Names follow the target (`maxRetries` is
`MAX_RETRIES` as a Rust constant); a word the target reserves gets a `_`, and
when two names come out the same, the second gets its blocks in front and a
note says so.

In:

```axiom
Tone = {plain, loud}
Width = 10..120 by 2
Receipt
price: Tone -> {cheap, dear} ! {} = {
    plain => cheap
    loud => dear
}
```

Out, `--to typescript` (whole, without the first line):

```ts
// Tone = {plain, loud}
export type Tone = "plain" | "loud";
export const toneMembers: readonly Tone[] = ["plain", "loud"];

// Width = 10..120 by 2
export type Width = number;
export function isWidth(n: number): n is Width {
  if (!Number.isInteger(n) || n < 10 || n > 120) return false;
  return (((n - 10) % 2) + 2) % 2 === 0;
}

// open: Receipt. Nothing says what is behind it, so nothing here can make one.
export type Receipt = { readonly __open: "Receipt" };

// {cheap, dear}
export type PriceOutput = "cheap" | "dear";
export const priceOutputMembers: readonly PriceOutput[] = ["cheap", "dear"];

// price: Tone -> {cheap, dear} ! {}
export function price(input: Tone): PriceOutput {
  switch (input) {
    case "plain": {
      return "cheap";
    }
    case "loud": {
      return "dear";
    }
    default:
      return unreachable(input);
  }
}

function unreachable(value: never): never {
  throw new Error(`a value that is no member of its set: ${String(value)}`);
}
```

Out, `--to rust` (shortened: `as_str`, `FromStr` and `PriceOutput` are left
out here):

```rust
/// `Tone = {plain, loud}`
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Tone {
    Plain,
    Loud,
}

/// `Width = 10..120 by 2`
#[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]
pub struct Width(i64);

impl std::convert::TryFrom<i64> for Width {
    type Error = String;

    fn try_from(n: i64) -> std::result::Result<Self, Self::Error> {
        let outside = || format!("{n} is not in Width: 10..120 by 2");
        if n < 10 || n > 120 {
            return Err(outside());
        }
        if (n as i128 - 10).rem_euclid(2) != 0 {
            return Err(outside());
        }
        Ok(Width(n))
    }
}

/// open: `Receipt`. Nothing says what is behind it.
#[derive(Debug, Clone, PartialEq)]
pub struct Receipt;

/// `price: Tone -> {cheap, dear} ! {}`
pub fn price(input: Tone) -> PriceOutput {
    match input.clone() {
        Tone::Plain => {
            PriceOutput::Cheap
        }
        Tone::Loud => {
            PriceOutput::Dear
        }
    }
}
```

Both say on standard error: `shop.axiom:3:6: note: open: Receipt` and
`generated, 1 place left open`.
[examples/gen.axiom](examples/gen.axiom) shows every form above in one file.
The tests give the result to the compiler of its language: the generated code
of every file in `examples/` compiles with `tsc --strict` and with `rustc -D
warnings`, and the code of `examples/gen.axiom` is run
([test/gen.test.mjs](test/gen.test.mjs)).

Nothing is guessed. What is not generated, each with a note where the file
has it:

- An instance (`Cat tom { … }`, `now`, `target`) and a value that names one.
- A step of a body that is no `match`, no `return` and no member, such as
  `let`: its text is kept in a comment, and the code fails there when it is
  run (`throw new Error("not generated: …")`, `todo!("…")`). The same holds
  for a call of a function that is not reached from there, a call that needs
  an effect the function does not name after `!`, and cases that route more
  than one input.
- A member without a case: the arm is there and fails (`open: kind has no
  case for aux`).
- An applied name other than `List(T)`, such as `Dist(Outcome)`, and a set
  written inside a tuple: the type stays open.
- `+` of two texts, or `-` of anything but numbers: an operator means one
  thing, a text has none, and `+` also joins two lists
  (docs/sketch/59-sets-and-maps.axiom), so the step stays open with the note
  `` `+` is for numbers ``. Before 2026-12-10 `a - b` of two texts was written
  as it stands.
- A set of numbers with gaps between its ends (`Width \ {12, 14}`): a plain
  number without a check. That `2 of T` holds two is not checked either.
- In TypeScript: a `match` over a union with more than one type in it, which
  cannot be told apart when it runs; `Integer` and `Natural` are `number`
  without a check.
- In Rust: a constant whose value Rust cannot write as a `const`, such as a
  text inside a union.

#### Nix: one instance as a NixOS module

`axiom gen <file> [instance] --to nix` writes one instance of the file, named
by its path in the file (`qa_pc.nixos`) or the only one at its top, as a NixOS
module (docs/sketch/48-nixos.axiom, 2026-12-10). Nix is data, so one rule writes every instance and the core knows
nothing of NixOS; what `users.users` means is said by the sets of the model
that uses it (DotNaos/architecture `model/types/nixos.axiom`):

- an instance is an attribute set: the values it writes, then what its set
  gives the fields it leaves out, then the instances inside it under their
  names; a field nobody gives a value is not written;
- `snake_case` becomes `camelCase`; a name in quotes stays as written; a dot
  separates attributes (`Settings "example.rebuild" { … }`), and one attribute
  set written twice is one;
- a set with a field `under` (`User { under: Text = "users.users" }`) puts its
  instances there, counted from the top of the module;
- a text is a Nix string (three quotes: a block of lines, as `''` writes it),
  `[a, b]` a list, `Key(name: "a")` an attribute set, a member its name as a
  text, and a value of a field whose set is `Nix` the expression as written
  (`"pkgs.tmux"`, `"lib.mkDefault \"qa-pc\""`).

```sh
axiom gen qa-pc.axiom qa_pc.nixos --to nix > default.nix
```

A pointer, a set declared inside the instance and an attribute given twice
are noted and left out. The pilot in DotNaos/systems evaluated the generated
module and the hand-written module to the same system.

Left out without a note, because it is no type, value or function: `doc`,
`todo`, `uses`, wires and a retired `show(…)`. A project, a namespace or a component is
not a module of the result: what stands inside is generated at the top, and
its blocks only show in a name when two names would be the same. The
examples of a contract are not run against the result.

Not built: more languages (Swift, Go, Kotlin and Python are wanted),
writing files and keeping generated files in step with their source,
generating from a folder, and the way back, binding code that exists to the
names of a file ([docs/sketch/41-open.axiom](docs/sketch/41-open.axiom)).
Open work is in `work.axiom`, namespace `Generate`.

## The editor: `axiom serve`

```sh
axiom serve                       # this folder, http://127.0.0.1:4870/
axiom serve docs --port 8080
axiom serve . --bind 192.0.2.10 --allow-host qa-book.example.net
axiom serve . --allow-frame https://chat.example.net   # that page may show the editor in a frame
```

Choose **Live** in Axiom Dev or in the browser editor to join a private
Axiom document. Paste the link from **Copy link** and approve the connection
in the site's window. Keep that window open. To start a document, enter the
site address and choose **Create live copy**. In the embedded editor use
**Start live**. Only creation sends the open file to the site.

Live editing uses the nested code view and its usual previews. Click a
collaborator's name to jump to their cursor. Switch to a local file and use
**Return to live** to resume. The live source stays separate from local
files and playground links. Wait for **Live** before closing the window.
Unsynced edits retry in memory and can be lost on reload. **Leave** ends the
connection and keeps the private document available at its link.

The editor is the first form of our own IDE (2026-12-10). Its extensions are
compatible with VS Code, its plugins are MCP apps for people and agents alike,
and it is written in Axiom piece by piece. That is decided; nothing of it is
built under that name yet.

One binary serves a page and the `.axiom` and `.ax` files below one folder. The
page shows a file **nested** (`braces`, the stored form), **indented**
(`indent`: a head that ends in `:` or `=` and its body below it, no closing
brace) or as a **stream** (`lines`, see [docs/surfaces.md](docs/surfaces.md)),
switched with the setting **Blocks**, or the nested text side by side with the
other form last chosen. **Ctrl+.** (Cmd+. on macOS) goes between those two.
Every view can be edited. The core runs in the page as WebAssembly: on every change the text
is read, checked with the same checker as `axiom check` (with the files it
imports through `./` and `../`, all levels deep, and the folder of the same
name beside each file it reads (`home/` beside `home.axiom`), as `axiom check`
does; up to 512 files and 4 MiB;
they are read before an opened file is checked the first time, and again when
its list of imports changes or one of those files changes on disk), and, while it reads and has no `error` finding, the
other view follows and the stored form is saved. While it does not, nothing is
synced or saved, the last valid state is kept, and the finding is marked at its
place in the view being typed in. Every line has its number to the left of the
text. A finding tints its whole line, its place a little stronger, and the
number of its line takes its colour, with its message on hover; the list below
the text shows each one with its kind, its message, its code and its place,
which puts the caret there; with two views side by side it stands once, under
the view typed in. `@draft` files are edited and
saved as written: the nested view only, neither translated nor formatted
(`axiom serve` stores a draft as it is sent and still refuses other text that
does not read).

The page also lists, opens and saves the **code in other languages** below
the folder: C, C++, Rust, TypeScript, JavaScript, Go, Swift, CSS, HTML, JSON,
TOML, YAML, Nix, shell, Lean, LaTeX, Markdown, plain text, `.case` and more by
their ending (`CODE` in `crates/axiom-cli/src/serve.rs`), and
`CMakeLists.txt`, `Makefile`, `Dockerfile`, `Justfile`, `LICENSE` and
`README` by their name, except below a folder `build` (2026-12-10). Such a file is shown in one plain view and saved as it
is written: it is never read as Axiom, checked, translated or formatted, its
colours are guessed (where WebGPU runs, else it is plain), and the same rules
hold as for every write below (a version, the editor header, 2 MiB, UTF-8, no
link, no name that starts with a dot). New file makes one when its name has its ending (`src/a.ts`); a name without an ending is a file of the language. A `.jsx` renderer is not one of them,
and the tools for agents (`axiom mcp`) still read and write only files of the
language. Languages of their own (a language server, a grammar) come later
through the extensions of [docs/sketch/50-ide.axiom](docs/sketch/50-ide.axiom).

A file whose ending names a language of `axiom:languages` is drawn whole in
the picture, as a value of that language
([docs/sketch/71-files-by-ending.axiom](docs/sketch/71-files-by-ending.axiom),
[web/src/filedrawn.ts](web/src/filedrawn.ts), 2026-12-11). An `.svg` appears as the picture it
is (the way **Svg**), drawn anew as it is typed, and an `.md` as its page (the
way **Docs**). An SVG is shown only through an `<img>`, so nothing in it runs,
loads or links; `axiom serve` lets the page show a picture from a `data:`
address for that, and for the icons of `axiom:icons`. Not built yet: a file
imported as a value of its language (`import logo from "./logo.svg"`, as a
Markdown file is imported as a document), and pictures that are not text.

**Addresses.** Where `axiom serve` sends the page, the address of a file is
its path below the folder and the view is named in it:
`http://127.0.0.1:4870/docs/a.axiom?view=indent` (`braces`, `indent`, `lines`
or `both`). Opening another file is a step the back button undoes, and a view
chosen with the buttons is written into the address, so a copied address shows
its reader what its sender saw. A path that names no file of the folder opens
the first one and says so. The server answers the page for `/` and for every
path that ends in `.axiom` or `.ax` when a browser goes there; the page's own
requests (`/api/…`, `/editor.axiom`) are untouched. An address that names the
file after `#` (`/#docs%2Fa.axiom`) still opens it. The playground stays
`/#play` and `/#play=<text>`: its text is not sent to the server. The desktop
app and a page on a plain host have no such paths and keep naming the file
after `#`.

**Routes: where the states go.** The page shows how the sets of states in a
file are wired, read from the language as it is written, with no syntax of
its own (2026-12-06). A set with more than one member is a decision still to be taken.
A function `f: In -> Out ! {E} = { a => … }` routes its input, and `match
subject: {a, b} { … }` routes the members it names; `x in Set =>` takes a
whole set. A member a case takes is **wired**, one no case takes is **open**:
its line is tinted and carries a note (`open: usbA`), and a value `spare: Port`
without a member chosen is open too. The name of every project, namespace and
component carries its state: **stateless** (nothing open, every function says
`! {}`), **state at the ends** (the effects it keeps state in), **open states,
not wired yet**, or **state unclear** (a function says no effects, or a case
cannot be read). `@draft` files show their routes too. The rules are in
[crates/axiom-core/src/routes.rs](crates/axiom-core/src/routes.rs) and only
look: nothing is reported by `axiom check`; [examples/routes.axiom](examples/routes.axiom)
shows each state. They follow the idea of
[docs/sketch/28-ends.axiom](docs/sketch/28-ends.axiom) without its spelling.
A member that more than one case takes is named too (`twice: hdmi`): the
language has no rule that the first case wins.

**Sets and maps, with round brackets.** Axiom has sets and maps: a type is a
set, `A -> B` maps one set to another, and a set made of sets is applied like
a map, `List(Order)`, `Set(Node)`, `Grid(Number)` (2026-12-10). `List<Order>` is no Axiom: `check` reports it as `angle-brackets`,
an error that names the form with round brackets, and leaves the text as it
is. An operator means one thing: `|`, `&` and `\` work on sets, `+ - * / %`
and the comparisons on numbers (`+` also joins two lists), `and`, `or` and
`not` on Bool, and a text has none. The rules are in
[docs/sketch/59-sets-and-maps.axiom](docs/sketch/59-sets-and-maps.axiom).
What each sign works on is not written in Rust but in Axiom, in
[lib/operators.axiom](lib/operators.axiom) (`axiom:operators`, 2026-12-10): by kind (`set`, `number`, `list`,
`value`) the sign and its meaning, and the notations of
[sketch 60](docs/sketch/60-notation.axiom). On a set of numbers a sign that
works on numbers works on each member: `Shifted = 0..10 + 10` is `10..20`,
`{1, 2} * 3` is `{3, 6}`, `(0..9 | 20..29) + 1` adds to both ranges, and
`check` holds a value to the set that comes out
([docs/sketch/61-operators.axiom](docs/sketch/61-operators.axiom)). `gen`
keeps such a set open, as it keeps a union of ranges.

**Structure: what a file is made of, as data.** The core's `structure`
operation gives a text's sets and functions as a tree, for a tool that draws
a description without parsing Axiom a second time (Chat's UI preview of an
Axiom model is the first): a set is a list `{a, b}` of its members, a record
`(name: T, …)` with its fields (a tuple when they have no names), a union
`A | B`, a set of combinations `2 of Color`, an applied name `List(T)` or a
name; a function gives its input, output and effects and its body as a block
of cases, each with its label, what it binds (`(t, e) in (Thread, Event)`) or
the member it takes, and its body: a `match` (subject, its names from the
outside in, domain, cases), a `return` (the names it uses) or other text.
Every part keeps its place in the text. The named sets are the list `sets`,
and the set of a named set or of a field is its `set` (until 2026-12-09 these
were `types` and `type`; a tool that reads the tree follows when it takes a
newer core). Nothing is executed or checked; a
`@draft` file is read best-effort. The rules are in
[crates/axiom-core/src/structure.rs](crates/axiom-core/src/structure.rs).

**Combinations.** `2 of Color` is the set of every choice of two members of
`Color` where the order does not count (2026-12-07). Such a set is routed
by properties instead of a line per combination:

```text
Color = {white, black, red}
look: 2 of Color -> {plain, mixed, loud} ! {} = {
    red => loud                 // red is among them
    same, not red => plain      // all are one member, and none is red
    white, black => mixed       // white is among them and black is
}
```

A member alone means it is among them, `same` that all are one member,
`a + b` exactly that combination, `not` turns a word around and a comma
means and. The core unfolds each case into the combinations it takes: the
six above are taken once each. One left out is open and a ghost line
(`white + black =>`), one taken by two cases stands as `twice:` on the line
of the function, and a label that is no property of the set makes the route
unclear. A value of such a set is one combination (`front: 2 of Color =
white + black`, the same as `black + white`); written as members joined by
`+` and no combination of the set, it is the error `invalid-value` of
`axiom check`. The [Axiom reader](compiler/body-reader.ax) limits
both the number of combinations and the number of entries per combination
to 512 before the editor lists them.
[examples/combinations.axiom](examples/combinations.axiom) shows each case,
[crates/axiom-core/src/combinations.rs](crates/axiom-core/src/combinations.rs)
resolves names and properties, and [docs/sketch/31-combinations.axiom](docs/sketch/31-combinations.axiom)
says what is not built: places that count (`paw1: red`), counts as words
(`2 red`) and `or`.

**Wiring.** Every member of a routed set has one colour on every place it is
written: in the set that names it, in each case that takes it, in the call
that passes it on, and in what a function gives (`-> {shown, ignored}`). The
colour is on the text itself, nothing is underlined, so a state can be
followed through the layers it passes: `usbC` in `Port`, `usbC => picture` in
`Signal.kind`, `usbC => { match kind(usbC) … }` in `Hub.route`. With the caret
on a member, every place it is written is lit. Words in comments and texts
are not coloured. The colouring goes by the word
([web/src/wires.ts](web/src/wires.ts)): another thing with the same name in
the same file gets the colour too.

**Ghost lines.** What is open shows as a line that is not in the text yet:
under the last case of a body one line per member no case takes (`usbA => `),
and after a value of a set that has no member chosen its members
(`spare: Port = hdmi | usbC | aux | usbA`). **Tab** writes it: with the caret
at the end of a line in that body, or on an empty line, the first ghost line
of the innermost body becomes text with the caret behind the arrow; on a value
it writes the first member, selected, and Tab again takes the next one. A
click on a ghost line writes it as well. Anywhere else Tab writes four spaces.

**Focus.** **Ctrl+E** (Cmd+E), or the row Focus in the settings, steps through
off, 1 and 2; while it is on, the bar shows it as a chip (**Focus 1**), and a
press on the chip turns it off. **Focus 1** folds every namespace, component and config beside
the one at the caret to one line with its path, its state and how many lines
it has (`Desk > Signal  stateless  9 lines`); a click on such a line goes
into that part. **Focus 2** shows the part at the caret alone, under its path
(`Desk > Hub >`). With the focus on and the caret on a member, its chain stays
sharp and everything else steps back, blurred: the lines that write the
member, the line that opens each block around them, and in focus 1 its lines
inside the folded parts, which stay under their fold.

**The stamp.** A file may begin with a stamp: one line that says who approved
the text under it, when, at which commit, and names the hash of that text
([docs/sketch/19-approval.axiom](docs/sketch/19-approval.axiom)):
`@approved by "…" at … commit "…" hash "sha256:…" sig "…"`. The core reads
it ([crates/axiom-core/src/stamp.rs](crates/axiom-core/src/stamp.rs)) and
compares the SHA-256 of the text under the line with the hash it names (the
first eight digits or more). The editor shows the line folded to who, when
and the commit with its state, and whole when the caret is on it or it is
clicked: **changed since** when the text is no longer the one the stamp
names, **text as stamped, signature not checked** when it is. Nothing reads
approved: there is no signer, so no signature is checked, and
`axiom approve` and `axiom sign` do not exist. `axiom check` says nothing
about a stamp, and a file without one is valid today; that every file must
carry one, what the line holds before anyone approved, and a stamp for a
part of a file are designed in
[docs/sketch/30-stamp.axiom](docs/sketch/30-stamp.axiom) and not built.
[examples/stamp.axiom](examples/stamp.axiom) has a stamp whose signature is
made up.

**Settings.** The button with the sliders opens what a person sets for
themself, kept in this browser ([web/src/settings.ts](web/src/settings.ts)):
the caret (bar, block or underline, blinking or not), Vim, and whether the
wiring, the ghost lines and whole-line marks are shown, and the focus. How
the page looks for everyone stays in web/editor.axiom.

**Vim.** With Vim on, the text has a normal, an insert and a visual mode,
shown in the bar, and the block caret outside insert mode
([web/src/vim.ts](web/src/vim.ts)). There are the motions `h j k l w b e 0 ^ $
gg G` with counts; `i a I A o O` to type; `x s r`; `d c y` with a motion or
doubled, `D C Y S`; `p P`; `>> <<`; `v V`; `u` and Ctrl+R, which take back
and redo one change with what was typed after it. Not there: text objects
(`iw`, `i{`), `f t`, search, marks, named registers, `.` and the command line.

**How the text is drawn.** The text is held by a text field that takes the
keys and is not seen; the page draws the lines itself
([web/src/view.ts](web/src/view.ts)): one row per line, the ghost lines and
folds between them, its own caret and selection. Typing, the clipboard, undo
and the keys of the system stay the browser's; a click, a double and triple
click, dragging and Shift with a click place the selection. Not tested on a
touch screen, where the handles of a selection are the system's and not drawn.

**The bar.** On the left the file list and the playground, then the state of
the open file; on the right the focus while it is on, the picture, **What
the editor can do** and the settings. What the editor can do is a page in
place of the views that names every part of the editor with its shortcut and
how far it is built (built, partial, open, and where the rest is described):
[web/features.axiom](web/features.axiom), written to web/features.html by
`axiom render`; test/features.test.mjs holds every button of the bar and every
row of the settings to an entry. The open file is named by its tab; the bar names it only in the
playground or when no tab is shown. Buttons whose icon says enough are icons
only, their words and shortcuts are the tooltip. The state is a word or two with an
icon (**Saved**, **Read only** with a lock, **Not saved**, **File gone**,
[web/src/status.ts](web/src/status.ts)); the whole sentence is its tooltip and
what a screen reader hears. The head of a view carries a badge only while its
text is not as it should be (**not synced**, **has errors**), so a read-only
file says so once, in the bar.

**Editing.** Every change goes through the browser's editing, so Cmd+Z
(Ctrl+Z) takes it back like typing. Tab writes the line a ghost offers, else
four spaces, and with lines selected moves them in; **Shift+Tab** moves them
out. **Enter** starts the new line at the indentation of the one before, one
level deeper after `{`, `[` or `(` (and after a head that ends in `:` or `=`
in the indented view), with the closing on its own line.
**Cmd+/** (Ctrl+/) comments the touched lines or takes the comment away,
**Option+Up/Down** (Alt) moves them, **Shift+Option+Down/Up** writes them again
below or above, **Shift+Cmd+K** (Shift+Ctrl+K) deletes them
([web/src/lines.ts](web/src/lines.ts)). **Cmd+F** (Ctrl+F) opens a bar over the
text that finds as you type (Enter the next, Shift+Enter the one before),
**Option+Cmd+F** (Ctrl+H, Alt+Ctrl+F) also replaces one match or all of them in
one edit, **Ctrl+G** goes to a line or `line:column`; Escape closes the bar
([web/src/find.ts](web/src/find.ts)). **Shift+Cmd+P** (Shift+Ctrl+P) opens the
command palette: every command with its shortcut, found by typing
([web/src/commands.ts](web/src/commands.ts)). **Cmd+W** (Ctrl+W) closes the open
file's tab, **Ctrl+Tab** and **Shift+Ctrl+Tab** show the next and the one
before; in a browser tab the browser keeps those keys, the palette does it
there. In the desktop app Cmd+W closes the tab and Shift+Cmd+W the window.

**Context menus.** A right click opens the commands of the palette that act
on what is under the pointer, each with its shortcut
([web/src/menu.ts](web/src/menu.ts)): on the text Cut, Copy, Paste, Toggle
comment, Go to definition (the name under the pointer, as Cmd-click: one
step back along where its value comes from, through an import into the
file it reads; the path of an import opens its file; Ctrl+- goes back),
Find and the palette; on a file New file and New UI file in its folder,
Rename and Delete, Copy path and, in the desktop app, Show in Finder; on a
folder New file, New UI file and Copy path; on a tab Close, Close other
tabs, Close tabs to the right and Copy path; on a part of the picture
(Boxes, Docs, the roots and the page of Html) Jump to the text and Copy
part. Renaming keeps the ending and makes the folders on the way
(`POST api/rename?path=&to=`), deleting asks first (`DELETE api/file`);
neither replaces a file that is there, leaves the folder or touches the
standard library. In the desktop app the menu of the web view (Reload,
Inspect) is gone; fields keep their own.

**Typing does not wait.** The text, the picture's tabs and the UI preview
are worked out from one analysis of the core per text, not one each
([web/src/core.ts](web/src/core.ts), `shared`). Where checking takes longer
than 50 ms (a file that imports `axiom:ui` takes about 150 ms in the page),
a keystroke draws the text at once with the colours and findings of the last
check moved along, and the check, the other view and the picture follow when
typing has rested for 180 ms; saving, leaving the pane or switching the view
runs the check first.

**A new file and the UI preview.** The plus over the files (Cmd+N, Ctrl+N; in
a browser tab the browser keeps those keys) makes a file below the folder,
empty or as a UI: a part of `axiom:ui` with a state and a button, opened with
the caret in it and the picture in its tab **Html**, which draws it and
answers a press. The tab Html is there while the caret is in a part of a type
from `axiom:ui`; where no part at the caret has one, the tabs of the picture
offer **New UI file** and, in this repository, the **Example**
([examples/ui/counter.axiom](examples/ui/counter.axiom)).

**Panels and tabs.** The page is one layout of panels
([web/src/layout.ts](web/src/layout.ts), [web/src/tabs.ts](web/src/tabs.ts)):
the files on the left with the activity under them, the text in the middle
with its findings under it, and the picture on the right. The edge between
two panels is dragged to resize them, or focused and moved with the arrow
keys; a double click (or Enter) on an edge collapses its panel, and the head
of the activity and of the findings opens and closes them. The width of the
files, the heights and which panels are closed are kept in this browser and
come back after a reload. Over the text, each file opened has a tab, in the
order opened: a click shows it, the cross or a middle click closes it
(closing the shown one shows its neighbour, the playground when none is
left), and the arrow keys move between them. A file that is gone from the
folder keeps its tab crossed out until it comes back or the tab is closed;
a file that moved takes its tab along. The tabs are kept for each folder.
Leaving a file saves what is still waiting to be saved.

**Panels.** The room right of the files is groups of tabs, side by side and
one under the other, as in VS Code
([web/src/room.ts](web/src/room.ts), [web/src/roomview.ts](web/src/roomview.ts);
[docs/sketch/67-panels.axiom](docs/sketch/67-panels.axiom)). A tab dragged
onto the edge of a group splits it to that side; onto its middle or its row
of tabs it moves there. The line between two groups is dragged (or moved
with the arrow keys; a double click shares evenly). **Split right**
(Cmd/Ctrl+\\), **Split down** and **Move to other group** are in the palette
and the menu of a tab. The text is written in one group at a time: another
group with a file in front shows its text still, and a click on it brings
the text there. The picture is a tab of its own. The room, its shares and
the tabs of each group are kept for each folder. Not built yet: a tab that
turns between text and view, a view pinned to one part, keys between
groups.

**The files around the open one.** Above and below the open file the editor
shows the other files of its instance as dimmed ghost text
([web/src/around.ts](web/src/around.ts), docs/sketch/51-around.axiom): the top
owner (`private.axiom` for `private/home/pc.axiom`) and everything that stands
in it, in the order of the file list, each under a line that names it and
indented as far as it stands in, the open file too; imports are left out. The
open file's owners and the files that stand in it start unfolded, every other
file is one line; a click on that line unfolds or folds it, and the fold is kept
in this browser. A click on a ghost line opens that file with the caret where
the click was, and the line stays where it was seen, so the document does not
jump. A file opened shows its own first line at the top; what it stands in is a
scroll up. A ghost file changed on disk is shown changed within a moment.

**Search files (Cmd/Ctrl+P).** Type part of a name, a path or some text in the
sidebar. A search ignores case and accepts nearby letters in order (`nvgtnpnt`
finds `NavigationPoint`) or a small typo (`sternwrate` finds `Sternwarte`).
One or two characters match literally. Each matching file appears once, with
the line number and an excerpt for a text match. Click the result or press
Enter for the first one to select the text. Escape clears the search. Find
and replace in the open file still use literal text.

**The file list follows the model.** The list reads the Axiom files of the
folder and orders them by what they declare
([web/src/standing.ts](web/src/standing.ts), docs/sketch/44-stands-in.axiom,
point 5). Where a file stands is one pure function over plain entries
([web/src/tree.axiom](web/src/tree.axiom)), written in Axiom and generated
to TypeScript ([web/src/tree.ts](web/src/tree.ts), docs/sketch/46-tree.axiom). A file whose top set says with `in` what its
instances stand in is shown under the file of the first of those names that a
set file of the same folder declares:
`Cluster { in Host }` puts `cluster.axiom` under `host.axiom`, a set that names
several (`in Site, Zone`) is shown once, under the first one found there, and a
ring of such sets is broken. A file that declares the instance a folder beside it
continues (`home.axiom` with `Site home`, beside `home/`) is one entry with that
folder: a click opens the file, its chevron opens the folder. Files standing in a
file start open, a folder's entry opens like a folder; the chevron or the arrow
keys open and close either. Nothing moves on disk: the filter finds every file,
with the files it stands under shown dimmed above it. A changed file is read
again and the list follows it. Above 512 Axiom files the list skips nesting by
declaration. Search still reads the listed files.

**Picture.** The button with the boxes, or **Ctrl+I** (Cmd+I), opens the
picture of the text as a panel to the right of it
([web/src/picture.ts](web/src/picture.ts)): every project, namespace, config,
component, function, value, set, instance, target and effect is a box, nested like the text,
with what stands behind its name: the signature of a function, the value or
the set of a value. A box is as tall as what it says, and the panel scrolls.
A function with cases shows how it routes: its cases side by side, each
with its label and under it what it gives (`wet → indoor`) or the decision
it takes next (`dry`, then `energy(day)` with `high → walk` and
`low → rest`), as deep as the text nests them. The diagram uses source
positions from the Axiom reader. It shows the written expression without
running it and retains repeated labels in source order. In a complete
pure table with at most 62 direct literal cases, hover over a column
to see which other inputs give the same result. A member no case takes is a
column marked **open**; a value of a set shows the member chosen or the
members it is open between. Members have the colours of the wiring. A click
on a box or a case puts the caret at its place in the text, and the box and
the case at the caret are lit. The state from the routes tints each box: open
is amber, stateless has a green edge, state at the ends a blue one, unclear a
dashed line. A target and each of its parts has its state at the right and an
edge on the left in its colour: done is green, next is blue and tinted, later
is grey with what it comes after; a field a target states shows its step
(`model → core`) or, in green, the value that is reached, and what a split
lacks stands behind the name of the target. The stream view shows the same picture; there a click on a case
goes to its function. What a case gives is read from its line in the nested
form, so it is what is written, not what the checker proved. Until
2026-12-07 the picture gave each part as much of the panel as it had text
([docs/sketch/29-picture.axiom](docs/sketch/29-picture.axiom)); a one-line
function was a strip and a long one an empty field, so sizes no longer
follow the amount of text. Drag the line between text and picture (or focus
it and use the arrow keys) to give the picture more or less room; whether it
is shown and its width are kept in the browser, and `views.picture` in
web/editor.axiom says whether it is shown at the start.

**Ways.** The picture draws the part at the caret, and its tabs are the ways
that draw that part, each a rendering function
([docs/sketch/63-ways.axiom](docs/sketch/63-ways.axiom)): first every
destination with a text for its type and every function on its type, such as
**Html** for a structure of `axiom:ui`, then the views the editor has built
in, declared in `axiom:views` ([lib/views.axiom](lib/views.axiom)) by what
they take: **Boxes** and **Docs** any part, **Flow** a function or its file,
**Architecture** an instance, **Model** a solid. A way chosen once stays
chosen while the parts the caret goes to have it. How the text is shown
(nested, indented, as a stream, or nested and indented side by side) is the
setting **Blocks** beside the notation, not a row of buttons in the bar, and
where the picture stands is the setting **Arrangement** (below).

**Test a flow.** Open [examples/workflow.axiom](examples/workflow.axiom)
and press **Flow** in the top bar. You can also choose **Flow** in Picture.
The diagram follows the function at the caret, even inside a project. Select
a function by name to switch. Select a step or a branch to find it in the text.

1. Enter `small` in **Input** and `waiting` in **Expected**, then press **Run**.
2. Give `charge` the sample reply `paid` and `reserve` the reply `missing`.
   The path lights up and the test passes. No payment or reservation happens.
3. Select the first reply and change it to `declined`. The old branch clears.
   The test now says it expected `waiting` and got `refused`.
4. **+ Test** adds another input. **Run all** checks the cases of the selected
   function. Pick a case to see its path. Cases stay in memory for this tab
   until reload. Input, replies and results never modify the file.

Leave **Expected** empty to see a result without an assertion. The simulator
handles individual values of finite sets, text, booleans and numbers. It
follows literal cases and simple bindings. A call along the path asks for
a sample reply. For a directly returned numeric expression in a pure
function, Run can ask the same bounded evaluator as the hover. It checks
that rounding the answer for display would preserve its value. A missing
case, unknown set or unsupported step can stop a run without a verdict.
A passing example makes no claim about other inputs.

The layout, function selection, reply history and simulator are written in
[flow-layout.axiom](web/src/flow-layout.axiom),
[flow-view.axiom](web/src/flow-view.axiom) and
[simulation.axiom](web/src/simulation.axiom). Generate the matching browser
modules with `axiom gen web/src/NAME.axiom --to typescript > web/src/NAME.ts`.
The browser handles drawing, input and the connection to the language core.

**Edit the wiring.** Press **Edit** under the diagram to open the wiring canvas
([web/src/canvas.ts](web/src/canvas.ts), [web/src/workflow.ts](web/src/workflow.ts),
read by [crates/axiom-core/src/flow.rs](crates/axiom-core/src/flow.rs);
[docs/sketch/36-workflow.axiom](docs/sketch/36-workflow.axiom) says why it is
built this way). Every function with a body is a workflow: its input is the
**trigger** with one port per case, a call is an **action** with the contract
of the function it calls and one port per member of what it gives, a `match`
over a value is a **decision**, what a branch gives is an **end**, and
anything else is a **source** node that shows its text and is changed only
there. The text stays the source: the graph is read from it every time, and
a change on the canvas is one patch of the text, written through the
browser's editing, so an undo takes it back and every other byte, comments
included, stays as it is.

The wiring canvas also works on a file without a function body. Its first tab, **File**, draws the
file itself as a flow ([crates/axiom-core/src/operations.rs](crates/axiom-core/src/operations.rs);
[docs/sketch/49-operations.axiom](docs/sketch/49-operations.axiom) says why):
every statement is an operation (an import, a set and its fields, an
instance, a value, `now` and `target`, a function, a `show` line, a rule,
any other line as it is written), one under the other in the order of the
text, each inside the box of the instance it is written in. The boxes are
those of the Architecture side, so a host file draws its host with its
values in it and the boxes of its folder under them, and a value that names
another instance has its arrow. A function with a body is an operation with
a **Workflow** button that opens its canvas, the tab of its name. The File
tab is shown wherever the caret is in no function with a body; a click on
an operation puts the caret on it. A `@draft` file is drawn as it is
written.

- A node says what goes through it. Its head names the set it takes and the
  set it gives; a trigger, an action and a decision have a row under the head
  with the set they push on, and where that set is split the row counts the
  cases. A wire is a tube in the colour of the set that goes through it, with
  points that move the way the values go. The colour comes from the text of
  the set alone (`hueOf` in workflow.ts, seven colours of the page), so the
  same set has the same colour on every node and wire; two sets can share
  one, and the name beside it tells them apart. A set written `List(…)` or
  `Set(…)` is drawn as many (underlined twice, a wider tube, closer points):
  that is read from how the set is written and nothing else, since the
  checker does not know these two names yet.
- A click on a node selects its text; the caret in the text selects its node.
  A node is named by the labels on the way to it, so text written above it
  does not unselect it.
- The dot of a case: a click lists what it can be wired to (a member of the
  result, an action, a step that exists already, or nothing, which takes the
  case out); pulled onto a node, it is wired to that node. A member no case
  takes is an open port, and wiring it writes its case. An action wired to a
  case is written as a `match` with every outcome open, so what is left to
  wire shows at once.
- The strip under the canvas changes the chosen node: the function of an
  action and what it is given, the value of a decision, the result of an end.
- **Change** beside a contract in the strip changes what the workflow, or
  the function of the chosen action, takes, gives and touches. It is written
  where the function is declared, as one patch: `Order -> Result ! {Bank}`.
  A list of members (`done, failed`) becomes a set, anything else stays as
  you write it; no effects named stays unsaid where the contract did not
  say any, and `! {}` where it did. What no longer fits after the change
  stands on the nodes.
- **+ Workflow** and **+ Action** write a new function behind the last one.
  **Run** walks through the workflow with outcomes you choose at each node,
  lights the way and says what it ends in; nothing is called.
- What does not fit stands on the node: an input of another set, a `match`
  that names another set than the function gives, a result outside the
  output, an effect the workflow does not say, a member no case takes.
- Dragging a node moves it and nothing else: its place is kept in the
  browser, **Tidy** puts every node back.
- **Fit** shows the whole workflow, **-** and **+** make it smaller and
  larger, and the number between them goes back to the size it is drawn in.
  Ctrl (Cmd on macOS) with the wheel, or a pinch on a trackpad, zooms
  around the pointer. The size is kept in the browser, like the places; it
  is no part of the text.
- With the keyboard: Tab goes through the tools, the nodes and the dots of
  their cases; Enter or Space chooses a node, opens the list of a dot or,
  during a walk, takes an outcome. In a list the arrows go up and down,
  Enter takes, Escape closes it and gives the focus back to what opened
  it. After a change the focus is where it was, though every node is drawn
  anew. A node is not moved with the keyboard, and a dot is not pulled
  onto a node: the list wires it.

One thing the canvas cannot hide: the body of a function is a tree, so two
cases wired to the same step are two copies of it in the text. **To
function** in the strip is the way out: it writes the chosen action or
decision, with everything behind it, as a function of its own behind the
last one and calls it where the step stood (`paid => return stock(order)`).
Wired to another case, that step is a call of the same function, and the
steps are changed in one place. The new function takes the one name of the
workflow the step uses, with the set written where the workflow takes it
(`order in Order`), gives what the workflow gives and says the effects of
the actions in it. Where that cannot be done the button is grey and says
why: a step that uses two names (a function takes one value) or none, a
name that is not what the workflow takes, one line of a longer body, a step
that is one call already. The canvas still draws one node per call. It
works on the nested text; from the stream view it brings the nested one onto
the page before it writes. [examples/workflow.axiom](examples/workflow.axiom)
is a workflow to try it on.

**Solids: 3D models.** A solid is the set of the points it fills, so the
operators of sets build it: `a | b` puts two solids together, `a & b` keeps
what both fill, `a \ b` takes the second away from the first
([docs/sketch/40-solids.axiom](docs/sketch/40-solids.axiom) says why this
needs no new word). A shape is an instance; lengths are millimetres, angles
degrees, z points up:

```text
Box plate {
    wide = 80
    deep = 50
    high = 6
    round = 2
}

Cylinder hole {
    radius = 2.6
    high = 20
    x = 30
    y = 16
}

Mirror holes {
    part = hole
    across = x
}

drilled: Solid = plate \ holes
```

| Name | Fields |
| --- | --- |
| `Box` | `wide` (x), `deep` (y), `high` (z), `round` (the radius of its edges) |
| `Cylinder` | `radius`, `high`, `round`, `along` (`x`, `y` or `z`; `z` when not said) |
| `Ball` | `radius` |
| `Cone` | `radius` (its base), `top` (its other end, 0 for a point), `high`, `along` |
| `Move` | `part`, and `x`, `y`, `z` |
| `Turn` | `part`, and `x`, `y`, `z`: degrees about each axis, x first, through the origin |
| `Row` | `part`, `count`, and `x`, `y`, `z`: the step from one copy to the next |
| `Ring` | `part`, `count`, `about`: copies around an axis |
| `Mirror` | `part`, `across`: the part and its image on the other side |
| `Material` | `colour` (`"#c0392b"`), `metal` (0 to 1), `rough` (0 a mirror, 1 chalk; 0.5 when not said), `glow` |
| `Light` | `x`, `y`, `z` (where it stands), `colour`, `strength` (1 when not said) |

Every shape and every solid made from another takes `material`, the name of
a `Material`. A shape wears its own; a solid made from another hands its
material to the shapes in it that name none, and the wall a cut leaves wears
the material of what was cut unless the cutter names one. A material without
a colour keeps the ink of the page. A `Light` shines from where it stands at
the middle of the solid that is drawn; the first light of the text throws the
shadow, and up to four are drawn. A text without a light is lit from over the
shoulder of whoever looks, as before.

Every shape stands with its middle at the origin until `x`, `y`, `z` place
it. `part` takes an expression (`part = a | b`). A size that follows another
is a pointer (`high = -> plate.high`), which is what makes a model
parametric. `Solid` is the set of all solids; the annotation `: Solid` lets
the editor show a value before every name in it resolves. These names are
known only where the text declares nothing under them: a text with its own
`Box` keeps it.

The picture has a third side, **Model**
([web/src/model.ts](web/src/model.ts), [web/src/solid.ts](web/src/solid.ts)).
It draws one solid of the open text: the last one, which is what the text
builds up to, or the one chosen in the row above the picture.
Drag turns it, Shift and drag (or the middle button) moves it, the wheel
brings it nearer, a double click or **Fit** shows the whole again; with the
picture focused the arrow keys turn, `+` and `-` zoom and `0` fits. A click
on a face selects the instance of the shape it belongs to; the caret in the
text of a part lights the faces of that part, also the wall a cut left.
Under the picture stand the name, the size of the box the solid stands in
(`80 × 50 × 34 mm`) and what could not be read, such as a size left open.

The picture is drawn by the graphics card without a mesh: for every point of
the picture a ray asks the tree how far it is from the solid, so a cut is
exact at every zoom and a changed number redraws without a new shader. There
is no library in it. A point asks only the shapes near it: the parts of a
union are sorted by where they lie, whatever way the text groups them, with a
ball around each group, and a group whose ball is far answers with the way to
its ball. As measured on 2026-12-09 on macOS (Apple M4, Chromium through
ANGLE and Metal, a picture of 1800 × 1144 points): a solid of 113 shapes took
905 ms a picture before and takes 10 ms, one of 1213 shapes 18 ms; a solid
with more sizes than the graphics card takes in a list is drawn too, with its
sizes written into the shader. Other browsers and graphics cards are not
measured. What that leaves open: no file for a printer or another
CAD system is written yet, nothing is drawn flat and pushed out, the edge a
cut leaves cannot be rounded, and a size cannot be computed from another
(`work.axiom`, `Solids`). [examples/solid.axiom](examples/solid.axiom) is a
bracket made this way.

**Architecture.** The tab **Architecture** draws the instances of the open
file as an architecture diagram: boxes inside boxes, the way flow charts and
the workflow canvas draw logic
([web/src/hierarchy.ts](web/src/hierarchy.ts), read by
[crates/axiom-core/src/hierarchy.rs](crates/axiom-core/src/hierarchy.rs);
[docs/sketch/45-hierarchy.axiom](docs/sketch/45-hierarchy.axiom) says why).
An instance stands inside the instance it is written in, or inside the one
whose folder holds its file (`home/pc/qa-pc.axiom` is drawn inside `pc` of
`home/pc.axiom`), so opening `private.axiom` of a model draws the whole zone
with its sites, machines, hosts and clusters. A box shows the name, the type
and the `description`; pointing at it shows its other fields. A field whose
value names an instance of the type the field asks for
(`networks = [tailnet, home.lan]`, `agents = [on_the_go.book.qa_book]`,
`rented = ionos`) is an arrow labelled with the field; a name outside the
diagram is written in the box instead (`networks → tailnet`). One switch per
such field above the diagram hides its arrows, and the choice is kept in the
browser. Pointing at a box, or the caret in its text, lights it and its
arrows. A click on a box of the open file selects its text; a box of another
file is chosen, the strip under the diagram lists its fields and the arrows
that point at it, and **Open** opens its file at its place. Nothing is
checked here and nothing is placed by hand: the browser lays the boxes out
and the arrows are drawn over them. A box that stands where its type's `in` does not
allow it (`Machine { in Site, Zone }`, docs/sketch/44-stands-in.axiom) is
tinted and says the message of `invalid-nesting`.

How a box looks is written in Axiom too. A box is drawn by what draws its
type, the same as a value on hover (a function on the type, or a destination
with a text for it), and the diagram only puts the face into the box; what stands inside is drawn by the diagram, so
`$children` writes nothing there. A field of type `Icon` is the icon of an
instance: the set gives the default, an instance may write its own, and
`$icon` writes it as SVG. A type nothing draws keeps the face of the page, with the icon before the name:

```axiom
Host {
    hostname: Text
    icon: Icon = server
}
Destination Boxes {
    Host = '<b>$icon $name</b> <small>$hostname</small>'
}

Host qa_laptop {
    hostname = "qa-laptop"
    icon = laptop
}
```

What is left open (the diagram outside the editor, changing the architecture
from it, a component given the fields of the box) is in `work.axiom`, `Architecture`.

**UI.** The tab of a destination or of a function that draws a type (such as
**Html**) draws a structure of components beside
its text and draws it again at every keystroke, like the playground of the
site ([web/src/ui.ts](web/src/ui.ts), read by
[crates/axiom-core/src/preview.rs](crates/axiom-core/src/preview.rs);
[docs/sketch/47-components.axiom](docs/sketch/47-components.axiom)). What it
draws is what the hover draws for the instance: the instance at the top of
the file that holds the caret, through what draws its type, so a structure of
`axiom:ui` is drawn by its `Html` and an instance whose type a function or a
destination of the file draws by that one. The drawing lies on a canvas as
in Figma (2026-12-10): a quiet dark grey with dots, every part at
the top of the file that something draws a frame of its own, side by side,
its name over it (a click goes to the text) and the one at the caret lit. A
whole page is a frame of 1280 × 800; any other part is as wide and tall as
it is. A drag on the canvas, two fingers, the wheel or Space and a drag move
it; a pinch or Ctrl (Cmd on macOS) with the wheel zooms at the pointer, also
over a page; Shift+1 and **Fit** fit all frames (never above 100 %), Shift+2
the lit one, Shift+0 is 100 %, and `−` and `+` go in steps. The zoom is kept
in the browser. The page follows the light or dark of the editor. What could
not be written stands under it. The page is drawn in
the frame of an embed: no origin, no network, nothing run but what says its
size; the next page is written into a second frame behind it, so the drawing
does not blink while the text changes. Its controls work: a press and what
is typed change the values of the file in the preview
([docs/sketch/62-events.axiom](docs/sketch/62-events.axiom)).

**Arrangement.** Where the picture's tab goes when it is shown is a choice
([web/src/arrangement.ts](web/src/arrangement.ts);
[docs/sketch/54-arrangement.axiom](docs/sketch/54-arrangement.axiom)):
**Beside** (a group right of the text), **Below** (a group under the text)
and **Tabs** (a tab of the text's group, brought to the front by the tabs
Text and Picture in the bar, or turned by the Picture button, Ctrl+I or
Cmd+I). From there it is dragged like every tab (**Panels**). Stacked and
Toggle, which there were until 2026-12-10, are Below and Tabs now; a browser
that kept one of them starts in what it became. It is
the setting **Arrangement**, a row of icons (the word is its label) beside
the setting Blocks, which is a row of icons too
([docs/sketch/63-ways.axiom](docs/sketch/63-ways.axiom)); the icons are
`beside`, `below` and `tabs` of `config icons` in
web/editor.axiom. The page starts in what
`views.arrangement` of web/editor.axiom says (`beside`), and the browser keeps
what was chosen last. Not built yet: an
arrangement said in the file that is shown, and the same choice in the
playground of the site.

**Values on hover.** The editor shows the value of a name while the pointer
rests on it: on the name where it is given a value, on every name that points
at it, and on a name in the body of a function. No line of the text asks for
it, and the language has no word for it (2026-12-10). The value stands
in the card that says what the name is, or under the name when no card is
up, and its controls write: a member clicked, a slider let go or a dial
turned writes the value into the text, and the value stays, drawn anew. The
lines that asked for a value before, `show(name)`, `show(name, Name)`,
`show Type = Name` and `@show`, are retired: they show nothing, and
`check` says `retired-show`
([docs/sketch/37-embeds.axiom](docs/sketch/37-embeds.axiom) and
[docs/sketch/43-show.axiom](docs/sketch/43-show.axiom) say how it was).

**Drawn at the set.** A value that a function on its type or a destination
with a text for it draws has a ring at the start of its line, in the column
of the numbers ([docs/sketch/68-drawn-at-the-set.axiom](docs/sketch/68-drawn-at-the-set.axiom);
the core's `signs` in [crates/axiom-core/src/embed.rs](crates/axiom-core/src/embed.rs),
which finds what draws and works nothing out). A click on the ring opens the
drawing under the line, as the hover draws it, with its controls, which
write the text; the drawing follows what is written, and a second click
closes it. It is worked out only when opened, as the hover is (AGENTS.md;
2026-12-11). Not built yet: opening it as a view tab
beside the text, a value drawn by a view of the editor (a solid), and what
becomes of `@show`.

What draws a value is found by its type, first in the file of the value and
then in the file that writes the type:

- A **function on the type**, found by its contract and named nowhere: one
  input of the type, `! {}`, and a result something draws (a destination of
  the file with a text for it, the component of a `.jsx` file, or a
  translation such as `html: Markdown -> Html ! {}` of `axiom:languages`):

  ```axiom
  Angle = 0..360
  Gauge
  Destination Cards {
      Gauge = '<b>$children</b>'
  }
  dial: Angle -> Gauge ! {} = {
      a in Angle => {
          return Gauge {
              a
          }
      }
  }
  turn: Angle = 45
  ```

  Resting on `turn` draws `<b>45</b>` through `Cards`. The function is
  worked out on the value and the structure it gives is written through the
  destination; what it draws is looked at, not changed, but a field of the
  value it names as it is (`r.level`, `r.place.x`, or `return r.level`)
  gets a control under it that writes to that field in the text
  ([examples/render/boiler.axiom](examples/render/boiler.axiom)).
- Otherwise a **destination with a text for the type** (`Destination Cards {
  Angle = '<b>$value</b>' }`): that text is the **visualiser** of the type,
  with `$value` for what a plain value holds
  ([render](#axiom-verify-fmt-and-the-core-package)). What it writes is shown
  as a document of its own in a frame when it starts with `<`, and as text
  otherwise. In the frame, `axiom` holds `name`, `type`, `value` and
  `choices`, the colours of the page are variables (`--fg`, `--line`,
  `--c-set`, …), `axiom.set(value)` writes a new value into the text and
  `axiom.size(height)` asks for room.
- Two functions, or two destinations, that draw one type draw nothing, and
  the value says which two.
- Otherwise the value is drawn **by its shape**: a set whose values can be
  listed as a row of them, a colour (`#86d9ea`, `rgb(…)`, `oklch(…)`) as a
  swatch with seven tones, an address as a link (an issue or a pull request
  on GitHub is named by its repository and number), a number by the set it
  has to be in, a solid as its model with its sizes, an `Icon` as its
  picture with its SVG to download, anything else as it is written. Nothing
  is fetched: a link says what its address says, not the title or the state
  behind it.
- The control of a number comes from its set (above, *Sets of numbers*): a
  set with a lowest and a highest number is a **slider** with a field beside
  it, any other set of numbers a **field** with a step of the set on either
  side, and a number that only has to be a `Number` steps by its last
  place. Beside it stands what the set allows (`10 to 120, in steps of 2`).
  The slider and the steps only reach numbers of the set; a number typed
  into the field that the set does not hold turns the field red and is not
  written. While a slider is held only its row follows; the text is written
  when it is let go. A size of a solid on hover gets its slider the
  same way: its ends and its step are those of the set.
- A value written as `latex"…"` is shown as [typeset math](docs/latex.md).
  Arithmetic over numbers (`+`, `-`, `*`, `/`,
  brackets, names of other values) is worked out and shown with its source,
  marked `Worked out`; it cannot be changed from the row. It stops after
  100 000 steps or 64 names and calls deep and says why, as it does for a division by
  zero or a name that is not known
  ([crates/axiom-core/src/evaluate.rs](crates/axiom-core/src/evaluate.rs)).
  A call of a function whose contract says `! {}` is worked out too: its
  outer cases, `let`, `var`, `if`/`else`, `match`, `while`, `pass` and
  `return`, also a call of itself, within the same bound (64 names and
  calls deep, 100 000 steps). A function with an effect, or one that does
  not say its effects, is never run, and the row says so. Only the editor
  and `axiom render`, for a part a function draws, work anything out;
  `check`, `verify` and `fmt` do not. A list (`[1, 2]`), `for` over its
  parts, `count` of it and one part of it (`values(0)`) are worked out.
  A numeric loop such as `for i in 1..5 by 2` visits 1, 3 and 5. It reads
  its bounds and step once, requires exact whole numbers in the editor's
  safe range and rejects a zero or negative step even for an empty range.
  Pure functions can take up to six arguments. For example,
  `area: (Integer, Integer) -> Integer ! {} = { (w, h) => w * h }`
  gives 42 at `area(6, 7)`. A tuple of finite labels chooses one row
  of a complete table of at most 62 combinations. Separate the rows
  with line breaks or semicolons. The standalone compiler reports
  a missing or repeated combination, such as `(down, true)`.
  The editor shows uncovered and repeated rows for finite label tables.
  An unresolved row hides apparent gaps until its labels are known.
  A record or an unsupported expression is shown as
  source and marked `Not evaluated` instead of as a result.
- The frame is the text of a file, so it is given nothing
  ([web/embed.html](web/embed.html), served with a policy of its own by
  [crates/axiom-cli/src/serve.rs](crates/axiom-cli/src/serve.rs)): it has no
  origin, so it cannot read the editor or call `/api/`, and no request
  leaves it, not even for a picture. All it can do to the editor is say a
  new value for its own variable, and only a value is written: one of the
  values of the set where they are listed, a text in quotes where a text
  stood, a number where a number stood.
- A change made on hover is one patch of the text through the browser's
  editing, so an undo takes it back. While the text does not read, nothing
  is shown. **Values on hover** in the settings turns it off.
- A function `dial: Angle -> Dial ! {}`, where `Dial` is imported from a
  `.jsx` file (`import Dial from "./dial.jsx"`), draws every `Angle` with
  the component that file gives: a **renderer**
  ([web/src/jsx.ts](web/src/jsx.ts), [examples/render/](examples/render/)).
  The file is a component in the way of Preact, and its default export is
  what is drawn:

  ```jsx
  export default function Dial({ value, bounds, change }) {
    return <input type="range" min={bounds.low} max={bounds.high} value={value}
      onInput={event => change(Number(event.target.value))} />;
  }
  ```

  It is given `value` (a number where a number is written, a text
  otherwise), `name`, `type`, `choices` (the values of a set that can be
  listed), `bounds` (`low`, `high` and `step` of a set of numbers) and
  `change`. A change is drawn at once and said to the editor, which writes
  it by the same rule as every embed: only a value the set holds. A value
  it does not hold is not written, and the component is drawn with the
  written one again. The component runs in the same kind of frame as a
  visualiser, with Preact 11 in it (MIT, [preact.js](scripts/build-web.cjs)
  in the page, 16 kB): it may import from `preact` and `preact/hooks` and
  from nowhere else, because the frame has no network. The colours of the
  page are variables there too. The editor reads the file through
  `GET /api/renderer?path=…`, which gives the text of a `.jsx` file below
  the folder and nothing else, and reads it again when the window is looked
  at again. A file that is missing or does not read is said in the row, with
  its line, and the value is then shown as if no renderer was named.

  The elements of the file are made into calls by a reader of our own, about
  300 lines, not by a compiler: it knows where a text, a comment and a
  pattern start and end and leaves all other code as it is. So the file is
  JavaScript with elements, not TypeScript, and a division written right
  after a `}` or a `++` can be taken for a pattern. To the language the file
  is one opaque module like a document: `check` reads nothing of it and only
  says when it is missing.
- An instance that no destination or component shows is shown by its
  fields, one named control each. A field the instance writes is changed
  there; a field that has only the default of its type is shown with
  `From Card.` and is not written.

Not built: a renderer that imports another file of the folder; a 3D model
from a file; changing a field that only the type gives a value (writing it
adds a line to the instance); the same values in the playground of the site,
which draws every value of a text in rows under it instead. A frame is
started again when the text is changed by hand, not told the new value.
[examples/embeds.axiom](examples/embeds.axiom) has a colour, a link, a set
and a number, and three visualisers written in the file: a solid that turns
and can be turned by hand, a dial for an angle, and a badge.
[examples/render/shown.axiom](examples/render/shown.axiom) has two
renderers: a dial for a number of a range, turned by a drag or the arrow
keys, and a line of stops for a set.

**Activity: what agents do.** Under the file list the page shows what
happens in the folder beside it ([web/src/activity.ts](web/src/activity.ts),
[crates/axiom-cli/src/activity.rs](crates/axiom-cli/src/activity.rs);
[docs/sketch/38-activity.axiom](docs/sketch/38-activity.axiom) says why it is
built this way and what it leaves out). Two things are kept apart, because
only one of them can be known.

- **A change is seen.** While a page is open, the editor looks at its
  folder: when a page asks (every two seconds while it is seen), at most
  about once a second, and a file is read only when its time or its size is
  not what it was. A file that became another text is a change: the lines
  that differ, as one block, and how many came and went. The page that has
  the file open takes the new text when the person has written nothing of
  their own into it, keeps each caret on its line, and marks the new lines
  in both views until the person writes into the file or three minutes
  pass. When they have written something, their text stays, saving stops
  and **Reload** takes the text on disk; nothing is merged. When the open
  file is gone and a new file came with it, the page follows it there if it
  is plainly the same file: the one new file with its text, else the one with
  its name, else the one that shares at least half its lines; a file that
  comes back with its text is taken again. A file someone
  else changed has a small square in the file list, and so has a closed
  folder that holds one.
- **What an agent does is said.** An agent names itself, the person it
  works for, what it is doing and where:

  ```sh
  axiom say "Writes the docs of Render" --as echo --name Echo --for Sam --on work.axiom:155
  axiom say --leave --as echo
  ```

  `--to http://host:port`, or the variable `AXIOM_EDITOR`, names another
  editor than `http://127.0.0.1:4870`. Exit 0: heard; 1: the editor refused
  it; 2: usage, or no editor answers. It is one request, `PUT
  /api/agent?id=echo` with `{name, for, doing, on, line}` and the header
  `x-axiom-editor: 1`, so anything that speaks HTTP can say it; the command
  speaks plain HTTP and does not reach an editor behind TLS, which this
  does:

  ```sh
  curl -fsS -X PUT -H 'x-axiom-editor: 1' -H 'content-type: application/json' \
    -d '{"name":"Echo","for":"Sam","doing":"Writes the docs of Render","on":"work.axiom","line":155}' \
    'https://editor.example.net/api/agent?id=echo'
  ```

  The panel
  lists the agents under the person each says it works for, with what it
  says, the file and line it names and how long ago it was heard; what an
  agent says about a line of the open file stands after that line. Said
  again, a statement replaces the one before; an agent that is not heard
  from for ten minutes is taken off the list.
- **A harness can say it for the agent.** `axiom say --hook` reads what
  the program an agent runs in tells its hooks (a JSON object on the input,
  with the fields Claude Code writes: `session_id`, `cwd`,
  `hook_event_name`, `tool_name`, `tool_input.file_path`) and says it as
  that session: `Edits`, `Reads`, `Runs a command`, `Searches`, `Uses
  <tool>`, `Finished its turn`, with the file a tool was given, and it
  leaves when the session ends. It reads the name of a tool and the path of
  a file, never a command, a prompt, the text an edit wrote or what a tool
  answered. `--name` and `--for` give the name and the person; the first
  four signs of the session stand behind the name, so two sessions are told
  apart. An agent is listed only by an editor that serves the folder it
  works in, or a folder that holds the file it is on: a hook that runs for
  every session of a machine shows each session where it works and nowhere
  else. An editor on another machine serves a copy of the folder under
  another name; `--root <folder>` says which folder here that copy is of,
  and the hook then speaks only for sessions below it and names a file by
  its path from there. The hook never stops its harness: it waits 0.4 seconds for an
  editor, and no editor, another folder or an input it cannot read all end
  with exit 0 (1 only when the hook itself is written wrong).

  Nothing installs it. In Claude Code it is this in a settings file
  (`.claude/settings.json` of a project, or the person's own):

  ```json
  {
    "hooks": {
      "PostToolUse": [{ "matcher": "Edit|Write|MultiEdit|NotebookEdit|Read|Bash|Grep|Glob", "hooks": [{ "type": "command", "command": "axiom say --hook --name Claude --for Sam" }] }],
      "Stop": [{ "hooks": [{ "type": "command", "command": "axiom say --hook --name Claude --for Sam" }] }],
      "SessionEnd": [{ "hooks": [{ "type": "command", "command": "axiom say --hook" }] }]
    }
  }
  ```

  Tried with inputs of that shape against a running editor, and on
  2026-12-08 inside a running Claude Code session on one machine: the
  session read a file of the folder and stood in the editor on its default
  port with `Reads` and the file. An `axiom` from before this command ends
  such a call with exit 2, which a harness reads as a stop: bring the
  command up to date before the hook goes into a settings file, or end the
  hook's command with `; exit 0`.
- **Who a change is from is said as far as it is known.** A file found
  changed on disk names the agents that said they were on it within the
  last two minutes, with a question mark: a guess. Only a save through the
  editor that carries an agent's id (`"agent"` beside `text` and `version`
  in `PUT /api/file`) is from that agent. A save from a page is a person,
  and the editor knows no people: it says "you" for this page and "a page"
  for another.

Nothing checks what an agent says: the editor holds it to a short text
without line breaks and to a path below the folder, shows it as text, and
anybody who reaches the editor can say any name. The file an agent names
need not be one the editor shows (an agent works on code too); its row then
says where and opens nothing. Not built: people (who has
the page open, where their caret is; there is no login), anything outside
the served folder (an agent in another worktree or on another machine is
not seen), a hook that makes an agent session say what it does by itself,
merging a change with text being typed, and keeping what happened (the list
and the changes are in the memory of the editor and gone when it stops).
Of a folder with more than 2000 files the first ones are looked at, and the
panel says so. Whether the panel is shown, how often a page asks, how long
a change counts as fresh and the words of the panel are described in
[web/editor.axiom](web/editor.axiom) (`activity`). Tried by hand in Chrome, and by
[test/activity.test.mjs](test/activity.test.mjs) and the tests in
`crates/axiom-cli`; not tried in the desktop app.

**Playground.** The button **Playground** opens a text that belongs to no file:
paste or type Axiom and it is read, checked and shown in both views at once,
errors included. Nothing is written to the folder; the text is kept in the
browser and, up to 24 000 characters, in the address, so the address is a link
that carries the text. Anyone, also an agent, can build such a link without
the page:

```sh
code="$(base64 < sketch.axiom | tr '+/' '-_' | tr -d '=\n')"   # base64url of the UTF-8 text
echo "http://127.0.0.1:4870/#play=$code"
```

`#play` alone opens the text the browser kept. The part after `#` never
reaches the server. A folder without files opens the playground.

**The page is described in Axiom.** [web/editor.axiom](web/editor.axiom) holds
the page's design system and settings, and the page reads it through its own
core when it starts: from the served folder when the file is there and reads
without error, else the copy the binary carries, else built-in defaults.

- The design system is a handful of sets: `Space`, `Radius`, `TextSize`,
  `PanelWidth`, `Family`, `Colour`. Every value of the look is annotated with
  its set, so `axiom verify web/editor.axiom` refuses a one-off value
  (`gap: Space = 13`). `config system` is the only place with literals: it
  says what each family and colour name stands for.
- A value that should follow another points to it (`indent: Space = -> look.shape.gap`).
- `config sidebar` shapes the file list (tree or list, which folders start
  open, short names, dot folders last, the filter; names are in the order of their letters, a number read as a number: `2-levels` before `10-tree`), `config views` and
  `config words` hold the labels, `config keys` the shortcuts (with Ctrl or
  Cmd: `.` switches the view, `b` shows or hides the files, `p` goes to the filter).
- Open the file in the editor: the page follows every valid edit while you
  type. A playground text that describes an `EditorPage` is tried out the
  same way and dropped when you leave it.

The look follows Fable's mockups of the homepage (2026-12-06): black in
both themes, square corners (every `Radius` is 0), the bar, the files and the
views edge to edge with one 1px line between each two, controls without a
frame, and one light accent (`#f2f2f2`). Since 2026-12-07 the same page is calmer: the hues of
code and findings are pale, the lines quieter, the controls and rows lower,
the labels smaller; the mark opens the bar; a chosen option is light with
black text, while what is only on or off (the files, the
playground, the picture) is tinted. A pane shows its title only when both views are side by side. Since 2026-12-11 the page is
set in the font of the system and its labels are written as sentences
(`capitals: Switch = off`, `tracking: Tracking = 0`; `on` brings the spaced
capitals back); the code font is kept for code, in the editor and where code
is shown. Over the files stands the project by the name its `README.axiom`
gives it (`project Axiom`), else the folder's, with the branch quiet beside
it and the path in the tooltip (`axiom serve` reads the branch from
`.git/HEAD` and runs nothing). The bar no longer repeats the open file: a
line under the tabs says where it stands, a step for each folder, which shows
that folder in the files. The head of the picture holds the views there are
for the part at the caret in one segment and, for a view that draws a
component (Html), a picker of the component, which moves the caret to it; New
UI file is in the plus and the menus, the UI example in the palette. A file
the picture draws nothing of says so and what it draws instead of an empty
surface. Phase 2 (2026-12-11): the bar
keeps only what is often pressed, the files, the picture and the settings,
each with its shortcut in its tooltip (Cmd/Ctrl+B, +I, +,); the playground
and What the editor can do went to the palette (Open the playground). Under
everything a narrow status bar says the errors, warnings and notes of the
open file (a press opens the findings), the line and column of the caret,
the language, the branch and the state of the file, which left the bar. A
row of tabs that holds more than it shows has » at its end, a menu of all its
tabs; a tab whose file has changes not yet saved shows a dot where its cross
is, and the cross on pointing; a tab shows its folder only beside a tab of
the same name. Colour is kept only where it means something: the kinds of
code, file types and findings (mint reads, pink is an error, amber a warning, sky
information). Every control has one height, and its icon and label share one
middle (the label is trimmed to its capitals). Code is set in FiraCode Nerd
Font SemiBold (`codeWeight: Weight = 600`; 2026-12-06). Both fonts are
shipped with the page from `web/fonts` with their licences (SIL OFL 1.1) and
embedded in the binary, so no font is fetched from elsewhere.
`config system.icons` picks drawings from [axiom:icons](lib/icons.axiom) on
a 24 by 24 grid. The file list, search results and tabs use the same shapes
and colours. Axiom files carry the two-colour mark, TypeScript a blue TS,
JavaScript a yellow JS and JSON a pair of braces. A file's role takes
precedence over its ending. For example, `README.axiom` and `README.md` both
show a book. The checklist, flag and pencil identify `work.axiom`,
`roadmap.axiom` and Axiom sketches. Folders open and close with their
chevrons. An unknown file keeps a plain page.

**Text is readable by construction.** Only surfaces have colours (`light`,
`dark`, `tints`). A text names a hue and the contrast it needs, from
`Contrast = {4.5, 7}` (WCAG 2), so `axiom verify` refuses anything lower.
[web/src/ink.ts](web/src/ink.ts) computes the colour of each text from its hue
and every surface it can sit on (cards, controls, hover, the chosen file,
badges, marks), in closed form: mixing with white or black in linear sRGB
moves luminance linearly. Contrast 4.5 can be reached on every surface; 7
cannot on surfaces with a luminance between 0.1 and 0.3, and a description
that asks for it there is not taken (the page keeps its look and says why).
`test/page.test.mjs` measures every drawn pair again with its own formula,
checks the solver on every grey and on a grid of 3840 colours, and checks that
`style.css` names no colour of its own.

The structure of the page (which parts exist and how they nest) is
[web/shell.axiom](web/shell.axiom), in the words of
[web/parts.axiom](web/parts.axiom): `axiom render web/shell.axiom >
web/index.html` writes the page, and `test/tree.test.mjs` keeps the two
equal. What is not described yet: which part shows which icon, and that every name in
`Colour` and `Family` has a text in `config system` (a name without one keeps
the built-in value of its place).

The page is plain TypeScript and DOM (`web/`), no framework and no editor
library; `npm run build` builds it into `out/web`, and building `axiom-cli`
afterwards embeds it (`crates/axiom-cli/build.rs`). Without it the binary still
builds and `serve` offers only its HTTP interface. `./install.sh` embeds the
page when it builds the extension, or with `AXIOM_EDITOR=1 ./install.sh --cli-only`.

**Colours, and where a name comes from.** Both views are coloured by the core:
the operation `marks` (`crates/axiom-core/src/marks.rs`) says for every word
what it is (comment, text, number, keyword, operator, decorator, namespace,
set, function, constant, variable, field), decided by the declaration the
word resolves to and not guessed from its spelling. It works on unfinished
text, on `@draft` files and in any browser; nothing is loaded from another
host. Until the text reads again after a change, the colours of the last
reading are carried over it.

A text written in another language is coloured in that language. The core
reads HTML, SVG and XML (tags, attributes, values, comments, entities, and the
inside of `<style>` as CSS), CSS (selectors, at-rules, properties, values),
regex, JSON and LaTeX, by their letters (`crates/axiom-core/src/colours.rs`):
the inside of a tagged text (`html"…"`, `svg"…"`, `css"…"`) and the texts of a
destination named for its language (`Destination Html`, `Destination Css`).
In every one of them `$name`, what a destination fills in, stands out. This
colours a text and says nothing about whether it is right. A text in a
language the core does not read (`markdown"…"`, `Destination SwiftUI`) and a
document that is no Axiom are coloured by a guess as a fallback: gpu-lexer
(MIT, Vercel Labs, pinned in `package.json`), a small learned model that the
page loads only where the browser has WebGPU in a secure context (localhost
or HTTPS). Elsewhere such a text keeps the colour of a text. The guess is laid
only over those parts; `$name` and the names the core knows stay as it says.

Use **Grid** next to **Flow** to line up the first assignment sign and the
values in each block. Switch it off to see the original spacing. Copying
and saving always use the source text.

A name that is declared or points at a declaration says which one. The place
a name is declared is set heavier, and a name that points somewhere is set in
italics: italic means that and nothing else, so comments stand upright. Hover a name to see where it is used in this file. A dot marks the
declaration. Each branch runs under a row of text and points to the
words that use the name. The card counts occurrences and shows up to four
locations. If space is tight, the file bar shows a compact count instead.
Cmd/Ctrl-click a reference to visit its definition.

The editor gives related sets
a gradual progression of shades in definition order. Each member takes
a colour along the base set’s gradient and keeps it in subsets. The cable to a set uses its shade. For example, `Warm = Color & {red, amber}`
and `Cool = Color & {blue, violet}` share the hue of `Color`. The editor follows
resolved set names in the file. A union of unrelated sets gets its own hue.

To require definitions before use, put the following in the folder's
`axiom.axiom`. If it already has an `Axiom` block, add the field there.

```axiom
Toggle = {on, off}

Axiom {
    definitionsFirst: Toggle = on
}
```

The editor and `axiom check .`
report `definition-order` on a resolved local name used before its
declaration. This opt-in rule skips drafts and imported declarations.
It does not reorder files or change which names resolve.

The use sites and the card are computed in `web/src/highlight.ts`
and tested in `test/marks.test.mjs`; `web/src/trace.ts` draws them. Not built:
names of other files are named on the card but not followed or opened, the
stream view shows the card without the words of a `doc`, and there is no
`axiom highlight` in the shell yet.

HTTP interface: `GET /api/files` (`files`, the files of the language; `code`,
the files of code in other languages; `library`), `GET /api/file?path=…` (text and version;
besides a file of the language also a file of code, read as it is: the
Markdown `README.axiom` imports, a `.pseudo` file, a C++ source),
`PUT /api/file?path=…` with `{text, version}` and the header
`x-axiom-editor: 1`; with the same header `POST /api/file?path=…` with `{text}`
(a new file, `409` when one is there), `POST /api/rename?path=…&to=…` (the
same ending, folders on the way made, `409` when the new name is taken, in one
step of the system) and `DELETE /api/file?path=…` (a file of the language or
of code, never through a link); a file of code is written as it is sent; `GET /api/renderer?path=…` (the text of a `.jsx` file a
function on a type draws with; it is never written), `GET /healthz`. A folder or file whose name starts with a
dot (`.agents`, `.vscode`, …) is tooling: it is not listed and cannot be read
or written. Writes:

- reach a file only from the folder, one component at a time, never through a
  symbolic link, `.` or `..`, and never below `.git`, `node_modules`, `out`,
  `dist`, `target` or `.vscode-test`, like `fmt`;
- happen only when the text reads (`422` otherwise) and write its stored form,
  through the same publication as `fmt` (temporary file, directory lock,
  compare, rename);
- need the version the page read (`409` when the file changed on disk).

The server answers only to `localhost`, `127.0.0.1`, `::1`, the address it is
bound to and names given with `--allow-host`, and refuses cross-origin writes,
so another web page cannot use it through the browser. It has no login: anyone
who can reach the port can edit the files. The default bind is loopback.

No other page may show the editor in a frame (`frame-ancestors 'none'`) unless
it is named: `--allow-frame ORIGIN` (repeatable; `https://host`, with a port or
a leading `*.` if needed, or `tauri://localhost` for the window of a Tauri app)
lets that origin embed it. This changes who may frame the page. Writes remain restricted to the same origin.

The hosted editor has no built-in login. Keep its routes private. The
development instance serves a checkout that follows `main`. The cluster
instance serves a separate data folder from a pinned image. See
[deployment instructions](deploy/README.md) for access and configuration.

**The desktop app.** [desktop/](desktop/README.md) puts the same page in a
window of its own: **Axiom Dev** (`dev.axlang.axiom.dev`), a minimal Tauri 2
shell (2026-12-06). On the Mac its title bar is the
page's bar: the window's buttons stand in it (`TitleBarStyle::Overlay`), a
press on an empty place of the bar moves the window and a double press zooms
it (`POST api/window/drag`, `api/window/zoom`). The page and its file side are
the code of `axiom serve` (`axiom_cli::serve::Folder`), answered in process
through the app's own scheme `axiom://localhost/`; nothing listens on a port.
It opens the folder named on its command line, else the last one, and asks
nothing at the start (a modal dialog during the launch kept it from quitting),
and a `#play=` link opens that playground. While it
runs another folder is opened without a restart: the name of the folder over
the files opens a menu with Open folder… (also Cmd+O and the palette; the
dialog makes a new folder too), the last eight folders and Show folder in
Finder (`GET api/folders`, `POST api/open-folder`, the app's own answers);
what is typed is saved first, and the page starts over on the new folder with
its own tabs. The recent folders are kept beside `last-folder` in the app's
data folder (`recent-folders`).

## For a model in another program: `axiom mcp`

```sh
axiom mcp                                   # one message a line on input and output
axiom mcp --port 4871                       # POST http://127.0.0.1:4871/mcp
axiom mcp --port 4871 --bind 0.0.0.0 --allow-host mcp.example.net
axiom mcp --folder .                        # also the files of this folder
```

`axiom mcp` is the checker as a server of the
[Model Context Protocol](https://modelcontextprotocol.io), so a model in
another program (Claude, ChatGPT, an editor with an agent) can write Axiom,
have it checked and show it to the person it talks to. Started without
`--folder` it works on the text it is handed and on nothing else: it opens no
file, writes nothing and reaches no network, and every tool is marked as one
that only reads.

| Tool | What it gives |
| --- | --- |
| `axiom_guide` | Both skills, the decision model, the six authoring references and the bundled examples. Leave out `part` for the Axiom overview. |
| `axiom_check` | What the checker says about a text, as lines (`2:14: error [invalid-value] …`) and as data; `verify` (on when left out) also lists what was not decided, as `axiom verify` does. With `settings` (the text of a folder's `axiom.axiom`) the text is held to the folder's rules for names and language, with `name` to its pattern for file names |
| `axiom_show` | The same findings (also with `settings`), and the text drawn for the person where the program can show a view |
| `axiom_format` | The text as `axiom fmt` writes it, or the reason it is not formatted |
| `axiom_generate` | The text as TypeScript or Rust, as `axiom gen` writes it, with what it leaves open listed by line |

**Read a guide offline.** The command and both MCP transports use the files
embedded in the installed binary. They work from any directory without a
checkout or file access. These names work for the command and for the
`part` argument to `axiom_guide`.

```sh
axiom guide --list
axiom guide                        # overview (also axiom)
axiom guide model                  # how Axiom represents a problem
axiom guide problem-model          # the method
axiom guide problem-model.axiom    # the model as plain Axiom
axiom guide assets/algorithms/save.axiom
```

For example, call `axiom_guide` with `{"part":"problem-model"}`. A reference
such as `references/syntax.md` uses the name `syntax`. The other references
are `model`, `modeling`, `algorithms`, `support` and `workflow`. The server
advertises the full list of names. The examples and the decision model
are returned verbatim. Unknown names are errors.

An installed plugin can have newer skills than the binary. Updating just
the skill directories leaves the embedded guides unchanged. Update the
command to change its embedded copy.

A text is checked alone: what it imports from another file is reported as
missing. A text is at most 256 KiB long.

**A folder.** With `--folder <folder>` the server also works in that folder,
the way a model works in a checkout. It goes through the file side of
`axiom serve`, so the rules of the editor hold: only `.axiom` and `.ax` files below the folder, never through a symbolic link, no hidden name.

| Tool | What it does |
| --- | --- |
| `axiom_files` | Lists the Axiom files below the folder |
| `axiom_read` | Gives one file: its text and its version |
| `axiom_edit` | Replaces one place in a file: `old` has to stand there exactly once and becomes `new` |
| `axiom_write` | Stores a whole text over a file (with the `version` that was read), or makes a new file with the folders on the way to it (without `version`) |
| `axiom_search` | Finds plain text in every file, whatever its case, as `path:line` with the line; at most 200 places |

A write is refused when the file has changed since the version that was
read, so what a person saved in between is not lost. A text that does not read
is not stored; a `@draft` is stored as it is written. What is stored is the
form the folder keeps its files in (`stored` in its `axiom.axiom`), so the
answer to a write says to read the file again before the next change. Every
write answers with what the checker says about the text, checked alone, held
to the folder's settings. An editor that looks at the same folder
(`axiom serve`, the desktop app) shows the change within seconds, and what is
saved there is what the next `axiom_read` gives.

Nothing checks who asks. `axiom mcp --folder .` over input and output is for
an agent on the same machine (`claude mcp add axiom -- axiom mcp --folder .`).
With `--port` whoever reaches the address can write the files, so that is for
the machine itself or a private network; the server in the cluster and the
public address run without `--folder`. Not built: moving and deleting a file,
a check of the whole folder with its imports, the text a person has typed but
not saved, and steering the editor page (see `work.axiom`, namespace
`Workspace`).

**The view.** `axiom_show` points at the resource `ui://axiom/view.html`
([MCP Apps](https://github.com/modelcontextprotocol/ext-apps), revision
2026-01-26). A program that shows views puts that page into a frame in the
conversation: the text with a number on every line, every word in the colour
the core gives it ([crates/axiom-core/src/marks.rs](crates/axiom-core/src/marks.rs)),
an error or a warning underlined and its line tinted, a note underlined
quietly, the declarations of the text as a row of links, the findings as a
list, and a link that opens the text in the playground of
[axlang.dev](https://axlang.dev/play/). The page is one file that loads
nothing ([web/mcp-view.html](web/mcp-view.html) with the script of
[web/src/mcp-view.ts](web/src/mcp-view.ts) written into it by
`npm run build`): the checker runs in the server and the answer carries the
colours and the findings beside what the model reads (`_meta`, key
`axiom/view`), so the model is not handed them. Where a program keeps that
back, or while the model is still writing, the view colours the text by its
signs alone. It follows the theme and the colours the program tells it and
says its height. A program that shows no view (Claude Code) gives the model
the findings, as `axiom_check` does. A binary built without the page
(`cargo build` without `npm run build`) still answers every tool and says so
in the view.

**The protocol.** Both forms are served: the revisions 2024-11-05 to
2025-11-25, where a client opens with `initialize`, and 2026-07-28, where
every request stands alone, names its revision itself and `server/discover`
says what there is. Over HTTP an answer is one JSON object, never a stream;
`GET` and `DELETE` are answered 405, because no stream is kept open and no
session is held; a notification is answered 202. A `Host` that is not
allowed, and an `Origin` that is neither the server's own nor named with
`--allow-origin`, are answered 403. For 2026-07-28 a head that says
something else than the body (`Mcp-Method`, `Mcp-Name`,
`MCP-Protocol-Version`) is answered 400; a head that is missing is not
refused, which is more lenient than that revision asks for.

**In Claude Code.** `claude mcp add axiom -- axiom mcp`, or the plugin of
this repository (below), which brings the skill and this server together.

**Hosted MCP.** The server runs separately from the editor and uses the
same image. Set `AXIOM_MCP_URL` to the HTTPS endpoint supplied by your
deployment, including `/mcp`. To register it in Claude Code, run

```sh
claude mcp add --transport http axiom "$AXIOM_MCP_URL"
```

For ChatGPT and claude.ai, use the connector endpoint configured by the
operator. A private editor address cannot serve as a public connector.
See [deployment instructions](deploy/README.md).

As tried (crates/axiom-cli/src/mcp.rs, test/mcp-view.test.mjs, and by hand):
messages on the input for both forms, `POST /mcp` with curl, and the view in
a page that plays the program around it (light and dark themes, an answer
without `_meta`, a text that is still being written, the link handed to the
host, the playground opening the text). Not tried: any real program (Claude,
ChatGPT, VS Code), so whether each of them hands `_meta` to the view and
opens the link is not known; the form of 2026-07-28 against a real client;
what ChatGPT gives a page beside the messages (`window.openai`), which the
view reads where it is there.

## Repository and deployment configuration

Projects can describe their repository and named deployments using ordinary
`config` blocks and references. Open [the example](examples/projects/application.axiom)
and run **Axiom: Inspect Project Configuration** for a source-backed JSON inspection
beside the Axiom file. Invalid known profile shapes get warnings; incomplete models
stay editable. No configuration is applied or exported into an existing system.
See [the supported profile and API](docs/project-configuration.md).

## Draft syntax

Put `@draft` alone on the **first line** of a `.axiom` file when you want to write
syntax Axiom does not support yet:

```axiom
@draft

save(input) = future syntax here
```

Axiom then treats the entire file as unvalidated: it reports no Axiom syntax or
consistency findings, offers no parser-based completion or semantic tokens, and
does not export definitions from that file. Imports and implementation anchors
that point to it remain explicitly unverified, not missing or confirmed. The
TextMate grammar still colors the marker and recognizable code; coloring does
not mean the future syntax is understood. This also works in legacy `.pseudo`
files. A UTF-8 BOM or trailing spaces on the marker line are accepted, but a
blank line or comment before it is not. Remove `@draft` once the language
supports the content to restore normal validation.

## Agent authoring skill

The canonical portable skill is [axiom](.agents/skills/axiom/SKILL.md).
Agents supporting repository `.agents/skills` discovery can load it directly;
otherwise point the agent at that file or invoke `$axiom` after installation.
It defaults to structured `.plan.axiom`, `.spec.axiom`, and `.arch.axiom` artifacts for
plans/contracts/architecture, with linked Markdown rationale and honest open issues.
Required Markdown plan indexes remain wrappers linking Axiom; existing plans are preserved.

### VS Code agent plugin

VS Code can install this repository directly as an Agent Plugin. Enable Agent Plugins
(`chat.plugins.enabled`), run **Chat: Install Plugin From Source**, and enter:

```text
https://github.com/DotNaos/axiom.git
```

The repository-level `plugin.json` uses the Agent Plugins 1.0 format. After installation,
the portable `axiom` skill is available in **Chat: Configure Skills**, and the
Copilot-specific **Axiom** agent appears in the agent picker. Because this repository is
private, VS Code needs working Git/GitHub authentication for the clone.

The plugin packages the complete canonical skill under `skills/axiom`,
including all modeling, algorithm, syntax, support and workflow references and
worked examples, and the skill `problem-model` under `skills/problem-model`. Tests require that tree to remain byte-identical to
`.agents/skills/axiom`. Plugin version 0.6.3 in the repository-level
`plugin.json` versions these instructions;
the editor extension remains 0.6.0. Existing installed plugin copies need to pick
up the new repository revision; changing a local standalone skill does not update them.

### Claude Code plugin

The same repository is a plugin for Claude Code
([.claude-plugin/plugin.json](.claude-plugin/plugin.json)): the two skills under
`skills/` (`axiom` and `problem-model`, the second with its `model.axiom`)
and the MCP server of `axiom mcp` ([mcp.json](mcp.json), which
starts the `axiom` command, so the command has to be installed). The
repository is its own marketplace of one plugin:

```sh
claude plugin marketplace add DotNaos/axiom
claude plugin install axiom@axiom
```

In a session the same two steps are `/plugin marketplace add DotNaos/axiom`
and `/plugin install axiom@axiom`.

Tried on 2026-12-12 on a Mac with Claude Code 2.1.341, signed in to GitHub
with an account that reads this repository: both commands succeed. The
marketplace is cloned over HTTPS, the plugin is installed for the user as
`axiom@axiom` 0.6.3 and enabled, `claude plugin details axiom@axiom` lists
the skills `axiom` and `problem-model` and the MCP server `axiom`, and the
skill files are those of the commit that was installed. No build of the
command has to be published for the skills to change. Started by hand, the
MCP server answers with its five tools; whether a session connects to it was
not looked at. `claude plugin validate .` passes with a warning about a link
in this file.

What the install does beyond that: it copies the whole repository, not only
`skills/` and `mcp.json`, and the copy holds a `node_modules` folder that
is not in the repository (141 MB in all, 129 MB of it that folder; the
root `package.json` names twelve development dependencies). Where
`axiom setup` or `get.sh` installed the skills before, both skills are
then there twice: once in `~/.claude/skills`, once from the plugin.

An install follows the commits of `main`:
[.claude-plugin/plugin.json](.claude-plugin/plugin.json) and the entry in
[.claude-plugin/marketplace.json](.claude-plugin/marketplace.json) name no
version, so Claude Code takes the commit as the version.

```sh
claude plugin marketplace update axiom
claude plugin update axiom@axiom
```

While the manifest said `"version": "0.6.3"`, the second command answered
"axiom is already at the latest version (0.6.3)" after a new commit, and the
install kept the files of the commit it was made from. `mcp.json` is also the file a program that reads the Agent
Plugins form looks for beside `plugin.json`.

**ChatGPT and Claude.** The private Axiom Workbench plugin for ChatGPT
carries the two skill folders alongside its existing app. It gets its
preview tools from that app. Keep the app binding when refreshing the skill
folders. Claude Code uses the same folders and starts the local MCP command
from `mcp.json`. Avoid registering that server twice. For clients that take
one skill per ZIP, package each folder separately from a clean checkout.

```sh
git archive --format=zip --output=axiom.zip HEAD:skills axiom
git archive --format=zip --output=problem-model.zip HEAD:skills problem-model
```

Each archive contains its own folder with SKILL.md and supporting files.
Install both to use the authoring references with the problem-solving method.
A skills-only upload does not install the local command or connect a server.

For a normal user-level installation outside the plugin system, use the
[skills.sh](https://www.skills.sh/) CLI:

```sh
npx skills add DotNaos/axiom --skill axiom problem-model -g
```

The CLI discovers both canonical directories under `.agents/skills/`.
Because this repository is private, it uses your existing Git/GitHub authentication.
Omit `-g` for a project-local installation.

To install directly from an existing checkout without the skills CLI, use Node.js 22+:

```sh
node scripts/install-skill.mjs
# Or supply a parent directory for both skills
node scripts/install-skill.mjs "/path/to/agent/skills"
```

The default parent is `~/.agents/skills/`. The installer uses only Node built-ins.
It checks both destinations before writing either skill, copies all references
and examples, and accepts an existing tree only when it matches exactly.
It refuses symlinks (including ancestors), differing/partial targets, and extra
files. Review and relocate an older copy manually before installing an update.
Other skills and settings are untouched. No npm/setup/import hook installs it.
Reload the agent's skill discovery if needed; installation does not install the
VS Code extension or establish that generated designs are implemented.

The [syntax reference](.agents/skills/axiom/references/syntax.md) and
[mini-project](.agents/skills/axiom/assets/mini-project/) describe the
supported subset. `npm run test:skill` checks metadata, real parser/resolver and
anchor results, plus installer idempotence and collision/symlink refusal.

## Multiple files and imports

Each `.axiom` file has its own namespace. Top-level declarations in a file can be
imported directly; no `export` keyword is needed. Merely placing two `.axiom` files
in the same directory does not make their names global.

`api.axiom`:

```text
Draft
effect Storage
SaveResult = {saved, invalid, unavailable}

component Api {
    save: Draft -> SaveResult ! {Storage}
    save(draft) = todo "Validate and persist the note."
}
```

`web.plan.axiom`:

```text
import { Api } from "./api.axiom"

component Web {
    uses Api
    doc "The notes are stored by $Api; its contract is $Api.save."
}
```

An alias avoids a collision without renaming the original definition:

```text
import { Api as Backend, SaveResult } from "./api.axiom"
```

A namespace import exposes the file's own declarations under one name:

```text
import * as Backend from "./api.axiom"

component Web {
    uses Backend.Api
    doc "See $Backend.Api.save."
}
```

The same names can follow the path: `from "./api.axiom" import Api as Backend, SaveResult`.
Braces are optional for the file-first list. Write one shared directory prefix
when the names come from several files:

~~~axiom
from "./ui/" import {
    "buttons.axiom": { Button },
    "icons.axiom": { Icon as Glyph },
    "guide.md": Guide,
}
~~~

A group lists exact filenames (or child paths), not globs. Each suffix stays
under the prefix; workspace and file-type rules still apply to each file.

The import-first form can also group paths. Prefixes compose from the
outer group to the file. Names and aliases are still local to the file
doing the importing; the groups do not create namespaces.

~~~axiom
import {
    Button, Label from "buttons.axiom"
    {
        Search as SearchIcon from "search.axiom"
        { Close from "close.axiom" } from "system/"
    } from "icons/"
} from "./ui/"
~~~

This reads `./ui/buttons.axiom`, `./ui/icons/search.axiom` and
`./ui/icons/system/close.axiom`. Separate entries with a newline, comma
or semicolon. Inner directory paths end in `/`; inner paths cannot
escape their prefix with `..`. Groups can nest up to 32 levels.

**A folder goes on with the instance of its name** (2026-12-10). One
instance can be written across files: beside a file that declares a name at
its top, a folder of that name holds what stands inside it.

```text
private/home.axiom          Site home { Network lan {...} }
private/home/pc.axiom       Machine pc { ... }
private/home/pc/qa-pc.axiom Host qa_pc { ... }
```

`qa_pc` is `home.pc.qa_pc` wherever `home` is imported, and `private.home.pc.qa_pc`
where a `private.axiom` beside `private/` declares `private`. The folder is named
exactly like the declaration; a folder without such a file beside it is only a
folder. A name that a file of the folder gives and the instance already has is
declared twice (`ambiguous-definition`). The files of the folder still import
what they use: they do not see the names of the instance unless they import it.
`axiom check` on one file reads the folders of the files it reads, and so does the
editor page.

A set says what its instances stand in (docs/sketch/44-stands-in.axiom):

```text
Site {
    in Zone
}
Machine {
    in Site, Zone
}
Host {
    in Machine
}
```

An instance of such a set stands directly inside an instance of one of the sets
after `in`: in its braces, or in a file of that instance's folder. `Host qa_pc`
written straight inside `Site home` is the error `invalid-nesting`. An instance at
the top of a file that no folder continues is information (`open-nesting`), and
a name after `in` that is not found leaves the set unchecked. A set without `in`
stands anywhere. The names after `in` are separated by commas and end with the
line. The editor page orders its file list by it: a file whose top set says
`in` stands under the file of the first set it names that is in the same folder
(`cluster.axiom` under `host.axiom`), and a file with the folder that continues
its instance (`home.axiom` and `home/`) is one entry.

Import rules:

- Imports are at file level and use relative paths (`./` or `../`). Axiom source
  modules use `.axiom`/`.ax`/`.pseudo`; opaque document modules use `.md`/`.mdx`,
  and a `.jsx` file is imported the same way, as the renderer a function on a type draws with (`dial: Angle -> Dial ! {}`).
  Normalization never fetches a URL or package.
- Targets must be among the analyzed files in the same workspace folder. Missing,
  excluded, unreadable or out-of-scope files remain informational, not invented.
- Imported names are local to the importing file. They are not automatically
  re-exported. Imports refer to definitions; they do not copy or execute them.
- Missing files/names, incomplete imports and ambiguous aliases remain visible
  information. A missing dependency prevents dependent checks from claiming success.
- Cyclic file references can resolve local declarations without executing anything.
  Recursive value/domain evaluation remains bounded and may stay unverified.
- `.pseudo` files remain readable. Without imports they retain the old implicit
  workspace lookup amongst legacy files. Adding an import opts that file into
  explicit file scope. Renaming a legacy multi-file draft to `.axiom` therefore also
  requires explicit imports for its cross-file dependencies.

Runnable editor examples are under `examples/multi-file/`. They are descriptions,
not executable application code.

## Markdown/MDX document modules

Long-form documentation stays in Markdown or MDX and can be attached to structured Axiom elements without copying it into a `doc` block:

```text
import Overview from "./docs/architecture.md"
import Decisions from "./docs/decisions.mdx"

component Api {
    doc Overview
}
```

A Markdown/MDX file is one opaque document module. Axiom does not parse its prose as Axiom syntax and does not execute MDX exports or components. Use a default import for document modules. `doc Overview` creates a semantic reference to that module; F12 opens the original file. Ctrl+Space completes document paths and imported document aliases. Missing document files remain informational.

## Editing and navigation

**Ctrl+Space** requests suggestions; **Tab/Enter** accepts. Suggestions use the
same parser and resolver as validation, including unsaved buffers.

- Import paths suggest analyzed files in the current workspace; named import
  lists suggest declarations from their selected target file.
- `uses ` suggests visible structural elements, including imported aliases.
- `Backend.` and `$Backend.` suggest members; documentation text stays literal
  unless an explicit `$` reference is used.
- Set/effect positions suggest contracts, and supported finite constraints offer
  allowed assignment values.
- **F12 / Go to Definition** works on import paths, imported names/aliases,
  structure references and explicit documentation references.
  It uses the [Axiom name index](compiler/README.md#looking-up-unsaved-editor-names)
  on the current document snapshot. The web editor gets its import links
  from the same Axiom module.

VS Code requests completion candidates and semantic token definitions
from that index too. The [editor policy](src/editor-policy.axiom)
defines keyword lists, declaration roles and which names a completion
context permits. The extension supplies the cursor context, presentation
and ranges. The Axiom reader follows aliases, filters finite lists by
intervals and applies bounded decimal operations to numeric lists.
The full core handles unsupported expressions, recovery outside the
reader subset and snapshots exceeding the capacity of the index.

Semantic highlighting distinguishes definitions and uses of sets, states,
functions, parameters and properties, using the selected theme. TextMate supplies
the lexical/Markdown/HTML highlighting. Tab completion defaults only apply to Axiom.
Language messages, command labels and completion details are in English.

## Direct binary output

The [Swift target](compiler/targets/README.md) builds a universal Mach-O
object for two Axiom storage predicates. Swift source is an optional
comparison artifact. The version check covers the Xcode release channel.
The Lean check reads the named functions back from both architectures.

## Implementation traceability

A comment in source code can link to an Axiom contract or architecture element.
The first portable anchor syntax is a comment placed with the implementation:

```ts
// @axiom implements "./spec/api.axiom#Api.save"
export function save(value: Draft): SaveResult {
    // ...
}
```

The same directive works in common line/block comment forms such as `//`, `#`,
`/* ... */` and documentation-comment lines. The target is always an exact
relative Axiom file plus a declaration path; no package, URL or fuzzy-name lookup is used.

The [Axiom reader](compiler/source-scanner.ax) and
[warning rules](src/implementation-policy.axiom) are shared by the CLI and VS Code.
A supported editor snapshot resolves implementation links without the Rust module.
Changing a declaration invalidates the link even when the comment stays the same.
The editor adapter adds:

- **warnings** on malformed, missing, stale or ambiguous implementation anchors;
  these do not become Axiom consistency errors;
- **F12 / Go to Definition** from the anchor target to the Axiom declaration;
- a CodeLens on Axiom declarations showing the number of discovered implementations;
- a CodeLens on valid code anchors linking back to the Axiom target;
- live refresh for unsaved Axiom/code changes and source-file create/delete events.

Multiple code anchors may implement the same open Axiom element. Conversely, a Axiom
element without an implementation is not a warning by default because Axiom models
remain intentionally incomplete unless a future contract explicitly requires
implementation coverage.

Version 0.5 validates **traceability identity and target existence**. It does not yet
claim that a TypeScript/C#/Rust/etc. signature or runtime effect behavior proves the
Axiom contract. Language-specific adapters can add stronger signature/effect evidence
later without changing the anchor relation.

## What is checked

Concrete literal assignments are checked against supported finite sets, unions,
intersections, differences and scalar domains. Conflicting concrete assignments
and mismatched closing brackets are errors. Missing references, unfinished blocks,
open function bodies and omitted effect annotations are information.

**Sets of numbers.** A number is checked against a set of numbers that is said
by where its numbers lie, not only against a list
([examples/numbers.axiom](examples/numbers.axiom)):

| Written | Holds |
| --- | --- |
| `10..120` | every number from 10 to 120, both among them |
| `0..`, `..0` | every number from 0 up; every number up to 0 |
| `10..120 by 2` | every second number counted from 10: 10, 12, … 120 |
| `Natural by 2` | the even numbers; `1.. by 2` the odd ones |
| `-180..180 by 0.5` | halves; a step may be a part of one, and numbers are compared exactly as written |
| `Natural & 5..50`, `Width \ {12}` | put together like all sets; a list cut by a set of numbers stays a list |

`by` counts from the lowest number of the set, and from zero where nothing is
lowest (`Integer by 3`). A range is every number between its ends, so
`0..1` holds `0.25`; say `by 1` or `Natural &` for whole numbers. A value
outside its set is `invalid-value`, an error, as with a listed set. The set
can stand under a name (`Width = 10..120 by 2`) or where it is needed
(`rows: 1..12 by 1 = 3`). Not built: a condition that is not a step (`n`
is prime, one size smaller than another), and arithmetic on numbers.

`Natural` includes zero. Unknown expressions are not evaluated or claimed correct.
There is no full function-body inference, exhaustive-path proof, effect propagation,
compiler, synchronized rename or rendered documentation preview yet.
The shared [structural graph](docs/graph.md) is implemented and the custom Code-OSS
IDE renders it with React Flow; it is not a control-flow or algorithm proof and is
not supplied as a standalone graph panel by this VSIX or Agent Plugin.

`doc` supports Markdown/HTML highlighting and explicit `$Name` / `$Name.member`
references. Ordinary text, escaped dollars, code examples, HTML attributes and
Markdown link destinations do not become references. HTML/scripts are not executed.

Axiom and document-module indexing is bounded to 500 files per class and 1 MiB per file;
implementation-anchor indexing is bounded to 2000 source files and 2 MiB per file.
`node_modules`, `.git`, `out`, `dist` and `.vscode-test` are excluded. Limit/read
failures are reported. Different workspace roots do not share declarations, imports or anchors.

## Development and testing

Work in the task Devbox. Rust (stable, with the `wasm32-unknown-unknown` target),
Node.js 22+, and the dependencies pinned in `Cargo.lock` and `package-lock.json`
are used for development. The pure Rust core has no filesystem, process or
VS Code dependency. Do not merge or publish without approval.

```sh
rustup target add wasm32-unknown-unknown
./setup.sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
npm run check
npm run test:skill
VSCODE_TEST_VERSION=1.100.3 xvfb-run -a npm run test:integration
VSCODE_TEST_VERSION=1.139.1 xvfb-run -a npm run test:integration
npm run package -- --out axiom-0.6.0.vsix
npm run proofs
```

`npm run proofs` is `lake build` in [proofs/](proofs/), a Lean 4 project of its
own (the version in `proofs/lean-toolchain`; with nix, `nix shell
nixpkgs#lean4`). Nothing else here needs Lean. What is said about Axiom in a
sketch is proved there for a small model of the rule, and Lean checks the
proof; nothing is assumed, a `sorry` does not build, and `proofs/Axiom.lean`
lists what is claimed. Proved so far: a list is a map from `0..n-1`
(`Basis.lean`); a value reached inside the bound of working out is the value
under every larger bound, so the bound decides whether a value is shown and
never which (`Bounds.lean`); of the parts of a group with different names
exactly one is chosen after a press (`Choice.lean`); a page that runs no
function shows, for each member it holds, what the function gives
(`Page.lean`); a model whose values are written in another and read back
stands on everything that one stands on, and a run of steps carried below is
the run above when read at its end (`Models.lean`, for a design that is not
built: [docs/sketch/76-models.axiom](docs/sketch/76-models.axiom)). These are
proofs about a model, not about the Rust core, which
is tested ([docs/sketch/65-lean.axiom](docs/sketch/65-lean.axiom)).

Integration tests use the official `@vscode/test-electron` runner; GTK3 and
Xvfb/Xauth are development-only Linux test requirements. F5 opens an isolated
extension development window. Grammar tests include actual embedded Markdown/HTML
grammars, with provenance/licenses under `test/fixtures/grammars/`.

The full parser, resolver, checker, traceability and configuration
inspection live in `crates/axiom-core/src/`. The filesystem CLI is
`crates/axiom-cli/`. `src/core.ts`, `src/imports.ts`, `src/traceability.ts`
and `src/projectConfiguration.ts` access that core through `src/rustBridge.ts`.
The [buffer readers](compiler/README.md#editor-buffers) and diagnostics used by
`src/core.ts`, `src/syntax.ts` and `web/src/core.ts` build from Axiom via `npm run build:readers`.
The first reader build uses the included portable Axiom compiler unless
`AXIOMC_SEED` names a trusted compiler or portable module. `src/editor.ts` presents completion
and semantic highlighting, `src/graph.ts` projects analysis into a bounded graph,
and `src/extension.ts` integrates VS Code. `npm run build` compiles the core to
WebAssembly and includes both modules in the VSIX. `test/readers.test.mjs`
loads the isolated readers. `test/cli.test.mjs` checks native CLI parity.
The bridge preserves UTF-16 editing buffers, including temporary lone surrogate
units. Detached analysis methods retain a shared owner; at most eight Rust
analysis snapshots remain resident, with older live snapshots rebuilt on demand.
`gpu-lexer` is loaded by the editor page only, as the fallback for the colours
of a language the core does not read (see Colours); it is not in the VSIX.

## Reference

Only the supported subset described here is implemented; the broader plan includes
future effects, probability/model operators and deeper algorithm support.
The accepted ASCII algorithm design is taught in the [language guide](docs/language.md),
with its distinction between design and current checker support.

## License

Original Axiom contributions use the [MIT License](LICENSE). Third-party
material retains its own terms and attribution.


### Regex and other source syntax

A tag directly before a quote keeps the contents in the tagged syntax. You
can use single, double, or triple quotes; triple quotes allow newlines. Axiom
does not interpolate or execute this source. Use a different quote delimiter
when the body contains that quote. Formatters preserve the body.

~~~axiom
Color = regex"#[0-9a-fA-F]{6}"
accent: Color = "#86d9ea"
whole: Bool = matches("x42", regex"\d+")
part: Bool = find("x42", regex"\d+")
metadata: Json = json"""
{"title": "Axiom"}
"""
shader: Snippet = glsl"""
void main() {}
"""
~~~

Regex used as a set or in **matches** checks the whole text; **find** checks
whether there is a substring and returns a Boolean, not captures. These two
queries currently accept a text literal and an inline regex. Regex uses the
Rust regex syntax, without backreferences or look-around, with pattern size
and compilation limits. Invalid patterns and invalid JSON produce source
diagnostics. Other tags preserve source as **Snippet** without validation or
execution; they are not foreign function bindings. **Json** preserves the JSON
source after checking its syntax, including duplicate keys and the spelling of
large numbers; it does not interpret keys or convert numbers to floats.

### Probability and checked effects

[Axiom rules](compiler/table-check.ax) check finite `Dist` tables in the
editor without sampling. The [Axiom codec](compiler/reliability.ax) can
compute the eight parity counts together, correct one flipped bit per
protected 64-bit word and reject two before
calling an effect. See [probability tables and checked effects](docs/reliability.md).

### SVG icons

Combine named shapes with `|`, `&` and `\\`, see one by resting the pointer on its name,
and export with `axiom svg examples/icon.axiom compass`. See [SVG icons](docs/icons.md).
