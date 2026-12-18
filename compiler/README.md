# Axiom to native code

`axiomc` is a self-hosting Axiom program. Its scanner, name and effect checks,
instruction verifier, command handling, emitters and generated runtime are
written in Axiom. The compiler can write assembly for the system assembler
and linker, a WebAssembly module or a [Linux executable](#direct-linux-executables)
directly. Both native paths use the system C library for streams,
argument lengths and process exit.

This is a bounded executable part of Axiom. The existing Rust and TypeScript
tools still provide the wider workspace, editor, rendering and generation
features. No existing command or installation is replaced.

The [Swift ABI experiment](targets/README.md) emits a universal
Mach-O object in Axiom for two storage predicates. Its build checks
the selected Xcode release and SDK. Lean checks actual function bytes
against a signed domain model for both architectures.

## Build and run

From the repository root on Linux or macOS, use a fresh build directory on
disk. A fresh build uses Node, Bash and the system compiler driver
(`CC`, default `cc`). The [bundled seed](#reproducing-the-starting-compiler)
is a WebAssembly output of a pinned Axiom revision. No Rust toolchain,
installed Axiom, npm dependencies or network connection are required.

```sh
compiler/build.sh target/native
target/native/axiomc --help
target/native/axiomc check compiler/rounding.ax
target/native/axiomc compile compiler/rounding.ax > target/native/rounding.s
cc target/native/rounding.s -o target/native/rounding
target/native/rounding
```

[rounding.ax](rounding.ax) implements the example from
[the language ideas](https://axlang.dev/#ideas). It caps four readings at 63
and rounds to the nearest multiple of eight, with ties rounded up. The output
starts with `16 16 24 56`. Flipping the low bit of 25 before rounding yields
24. Flipping it after rounding yields 25. This is a deterministic check of the
order of operations. It does not simulate hardware fault rates.

For a subsequent build, only a native seed and the assembler and linker are
needed. Use either a trusted executable or a trusted assembly listing for the
build host. The following two commands exercise those paths separately.

```sh
AXIOMC_SEED=target/native/axiomc compiler/build.sh target/rebuilt
AXIOMC_SEED=target/native/axiomc.s compiler/build.sh target/from-assembly
```

The bundled seed or a native compiler supporting both `--project` and
`ExtendedStorage` can rebuild the compiler from the
[entry file](statements.ax) alone. The Axiom reader follows its imports.
The script assembles the output, runs the result twice across successive
builds and compares all three listings. It needs no list of files.

```sh
AXIOMC_SEED=target/native/axiomc compiler/build-project.sh target/project
target/project/axiomc check --project . compiler/statements.ax
target/project/axiomc compile --project . compiler/statements.ax > target/project/next.s
cmp target/project/axiomc.s target/project/next.s
```

For a single rebuild from the combined source use the following commands.

```sh
target/native/axiomc compile target/native/compiler.ax > target/native/next.s
cmp target/native/axiomc.s target/native/next.s
cc target/native/next.s -o target/native/next
```

The initial build follows [units.txt](units.txt). It checks both the single combined
source and an independent read of the separate, unmodified Axiom files.
You can rebuild from all the units directly from the repository root.

```sh
(cd compiler && ../target/native/axiomc compile --units $(cat units.txt)) > target/native/units.s
cmp target/native/units.s target/native/axiomc.s
```

The [Axiom packer](pack.ax) is a standalone program written for the
smaller seed as well. The host starts programs, provides streams, links
assembly and compares results. To build `compiler.ax`, it sends each
ordered source file followed by a zero byte. The packer keeps the first
unit's effect import and skips the one-line imports in later headers.
Everything from the first declaration onward remains byte-for-byte intact.
Every compiler unit must end with a newline. Source cannot contain NUL.

The packer requests the larger store. It reads the actual grant from
its assembly, checking that exactly one allocation for `AxCells` names
a supported size. With an 8 MiB parent the build proceeds in two steps.

1. Start from [stream-entry.ax](stream-entry.ax). It requires a target
   digit matching the host, a program on stdin and no command arguments.
   The packer indexes the top-level definitions of the combined compiler,
   replacing its usual entry. Starting with the stream entry, it follows
   unquoted names outside comments. Marking before enqueueing handles
   forward references and cycles. Lookup compares the full spelling
   even when hashes collide. A local name may retain an extra declaration.
   Definitions are written in their original order. The temporary input
   uses the old source archive, instruction and branch table locations.
2. That compiler builds the same selection with the larger store.
   Check the new allocation before reading the complete compiler.
   This restores every feature, including the file commands, editors,
   language generators, WebAssembly and ELF. The three assembly comparisons
   and the independent unit build always cover the full source.

Both entries use [lowering.ax](lowering.ax) for source reading, contract
checks and the translation of every function body. The stream compiler
is also an independent project.

```sh
target/native/axiomc check --project compiler stream-entry.ax
```

The reduced input format expects the compiler's top-level names at column
zero, one definition per name, no multiline literals and at most 8,192
rows. The packer checks all ten numeric locations before writing either
temporary source. Changes to the memory map need a matching update in
`pack.ax`. Each temporary input must fit in 939,996 bytes. The old
verifier accepts at most 16,665 labels. The normal larger build reads
the full compiler directly. A native parent unable to check the full
source first compiles the stream entry with the larger layout.

## Reproducing the starting compiler

[seed.wasm](seed.wasm) is the project build of the Axiom compiler in
this directory, including the library snapshot. The native, portable and
editor reader builds share this one module. The loader checks the bytes
against [seed.sha256](seed.sha256) before instantiation. An explicitly
supplied external seed is trusted by its caller. A missing or altered
bundled module ends a default build even if the editor cache exists.

To compare with a compiler that you already trust, build the module
from the sources in this checkout. Run from the repository root.

```sh
d=$(mktemp -d)
target/native/axiomc compile --target wasm32 \
    --project compiler statements.ax > "$d/from-axiom.wasm"
cmp compiler/seed.wasm "$d/from-axiom.wasm"
```

The seed rebuilds itself from the same sources. To check this with Node
alone, continue in the same temporary directory.

```sh
(unset AXIOMC_SEED && node compiler/build-portable.mjs --module) > "$d/from-seed.wasm"
cmp compiler/seed.wasm "$d/from-seed.wasm"
```

The shared [loader](bootstrap.mjs) passes the current sources to the
compiler. It uses the first generated module to build a second and
requires the second to reproduce itself. This allows an emitter change
to take effect. The native build checks three listings from the
current program, plus the separate unit build. Outputs go to separate
directories. [The isolated test](test-seed.sh) changes a diagnostic
and a WebAssembly memory declaration, checks a cold and warm build,
damages the seed and checks that previous outputs survive.

The digest detects a changed file relative to the checkout. Trust in
the checkout, runtime and system tools is still required. A fixed
point shows reproducibility under deterministic conditions. Compiler
correctness needs separate evidence. See the [Lean model](../proofs/Axiom/NativeBootstrap.lean).

## Offline compiler page

Run `npm run build:demo` and open `out/portable/index.html` in a
browser. This rebuilds the portable compiler from the seed, checks
its seven compilation targets and renders the [page](browser/page.axiom)
and [style](browser/style.axiom) with it. The HTML file includes the
compiler, its Axiom sources, examples, worker, font and licenses. It does
not need a server. Edits stay in memory until the page is closed.

Edit the compact Axiom file and choose an output in the second pane.
Eleven pure examples work on all eleven targets. In
[Fare](browser/fares.ax), change `fare(group, outer)` to
`fare(day, local)` to get 14 instead of 12. Select C++, Rust, Swift
or TypeScript to see the dispatch over both input sets. In
[Area](browser/area.ax), try renaming `areaμm` to `面積` in both
places. Change `6, 7` to `8, 7` to get 56 instead of 42.

[CLI identifier](browser/identifier.ax) uses the same identifier checks
as the CLI. Change `team.42` to `team 42` to see a space rejected. The
build uses Axiom's document reader to select the two named functions
from the CLI and its compact writer to show one editable file.

[UTF-16 pairs](browser/pair.ax) imports the compiler's `pairScalar`.
It checks all 1,048,576 UTF-16 surrogate pairs in order. Change
`..56319` to `..56318` to skip the last 1,024 pairs. The exit code
changes from 0 to 2. Changing the multiplier to 1023 yields 1.

In [Binary search](browser/search.ax), `count(values)` gives the length
and `values(mid)` selects an item. The result is the first matching
index, or the insertion point when the key is absent. Try `21`,
`22` and `35` for results `4`, `6` and `7`.

[Rhythm](browser/rhythm.ax) doubles the same list six times. All
eleven targets count 192 hits in 512 beats. Change `hits(6)` to
`hits(5)` to halve the length and the number of hits.

[UTF-8](browser/utf8.ax) counts the bytes of the first scalar. Try `A`,
`é`, `€` and `🐝` for results from 1 to 4. Empty text returns zero.

The five terminal examples use the assembly, executable and
WebAssembly targets. In [Relations](browser/relations.ax), change the
second destination from East to West. Two routes now reach the same
destination, so the count drops to one. In [Ticket validation](browser/ticket.ax), change
`٤٢` to `４²`. The superscript fails the decimal digit check. Try
`東京` and `𝟜２` for another valid ticket.
[Loop memory](browser/iterations.ax) prints
`5000250000` after 100,000 iterations. Change the upper bound to
`31776` for `504936528`. The
[temperature example](browser/temperature.ax) combines two lists,
constructs a grid and prints the mean of four readings. Source targets
accept different subsets. An unsupported request produces a diagnostic
and disables download. Each download contains the compiler's complete
output even when the preview is shortened. Text previews show up to
64 KiB and binary previews up to 4 KiB. Each single-file build has
12 seconds and an 8 MiB output limit.

**Run** runs the current WebAssembly build, compiling it first
if necessary. For a single file it calls `main(0)` with empty input
and no supplied files. It shows the program's text and the low eight
bits of the exit status. Stop or edit to terminate the worker. A run
has 3.5 seconds including compilation and a 64 KiB output limit.

Choose **Axiom compiler** to edit the compiler project. The first
selector switches files without losing edits. The project starts at
`statements.ax` and offers the seven machine targets. The WebAssembly
view compares every output byte with the module that built it. Change
a message in `helpText` in `command.ax`, then press **Run**.
The new compiler runs with `--help`. Reset restores just the selected
file. Project requests have 30 seconds, with at most 32 MiB of build
output and 64 KiB of console text. The larger limit covers the full
assembly listing.

For the [offline test](browser/test.mjs), make `playwright-core`
available to Node and supply Chromium and a native compiler built
from this tree. The test downloads each supported combination,
compares it with a fresh native compilation, checks invalid input and
cancellation, and captures desktop and phone layouts.

```sh
node compiler/browser/test.mjs "$CHROMIUM" out/portable/index.html \
  target/native/axiomc "$(mktemp -d)"
```

## Compiler inside the CLI

On 64-bit little-endian Linux and macOS for ARM64 and x86-64,
`cargo build --locked -p axiom-cli` builds a single `axiom` process
with the compiler inside. The default bootstrap uses Node and the bundled
seed. To build without Node, point `AXIOMC` at a trusted current native
compiler that supports `driver`. No compiler, Node, library of Axiom
sources or search path is required to run the resulting command.

```sh
a=target/debug/axiom
"$a" compiler
"$a" compile --target x86_64-linux-elf compiler/rounding.ax > target/rounding
"$a" compile --target wasm32 --project compiler statements.ax > target/axiomc.wasm
"$a" view compiler/browser/fibonacci.ax --from compact
"$a" check compiler/browser/fibonacci.ax --from compact
"$a" gen compiler/browser/utf8.ax --to swift --from compact > target/UTF8.swift
"$a" flow --project compiler statements.ax > target/compiler.flow
```

`compile`, `flow` and `signatures` run directly. Use `axiom compiler`
for the complete help or prefix any standalone command with it.
For a single executable file, `--from compact` sends `view`, `check`
and `gen` to the linked compiler. `view --as compact` uses it too.
The native reader uses the explicit form and signs or English notation.
Without a compact option, `axiom check` retains workspace diagnostics
and `axiom gen` retains partial outputs with notes. Check the exit code before using
a generated file. The compiler can write a diagnostic to stdout.
It never starts the program it compiled.

The [build plan](../crates/axiom-cli/src/build.spec.axiom) selects the
driver from the Cargo target and lists the editor files. It supplies
both build paths with the same requests. Only the project root differs
between the native and virtual filesystems. Cargo compares the regenerated
plan with the Rust module it compiled. After changing the plan, run
`compiler/generate-rust.sh target/native/axiomc target/new-rust` and
copy `build_plan.rs` into `crates/axiom-cli/src`.

The [Axiom policy](../crates/axiom-cli/src/commands.axiom) selects
commands and interprets their options. For example, `mcp --folder .`
reads from standard input. Adding `--port 4871` starts an HTTP server.
Cargo regenerates the Rust projection in its output directory. Rust
still converts addresses, handles files, sockets and JSON, runs the
installation steps and bridges the C process entry. The standalone
compiler has its own Axiom command parser.

[The command tests](../crates/axiom-cli/tests/commands.ax) run the
same policy directly on both CPUs and WebAssembly. To try the tests
with the standalone compiler, run `axiomc compile --target wasm32
--project crates/axiom-cli tests/commands.ax > target/commands.wasm`.
The program returns zero on success or the number of the first failed
expectation.

`axiomc driver --target TARGET --project ROOT ENTRY` emits the ordinary
assembly listing with one different public symbol, `axiom_process`
instead of `main`. A macOS symbol has the platform underscore prefix.
Only assembly targets are accepted. The C entry takes an argument count
and a null-terminated vector of C strings. Invoke it once in the initial
thread with the process streams available. It can redirect input, flush
output and exit the process. Do not use it as a reentrant library.

## Commands

Commands default to one source file or standard input if the path is
omitted. `compile` defaults to the host. Use `--target` to cross-compile.
Choose the target's system assembler, linker and libraries when linking.
Use `axiomc compile --list` for every output target or `axiomc driver --list`
for the assembly targets that can be linked into a host. Each command
writes one name per line in command table order and leaves standard
input untouched. The portable build compares both lists across the
two rebuilt compilers before compiling for those targets.

| Target | Output and calling convention |
| --- | --- |
| `arm64-macos` | AArch64, Mach-O, Darwin |
| `x86_64-macos` | x86-64, Mach-O, Darwin |
| `aarch64-linux` | AArch64, ELF, Linux |
| `x86_64-linux` | x86-64, ELF, System V |
| `aarch64-linux-elf` | ARM64 Linux executable, glibc |
| `x86_64-linux-elf` | x86-64 Linux executable, glibc |
| `wasm32` | WebAssembly module with eight host imports |

```sh
target/native/axiomc compile --target aarch64-linux compiler/rounding.ax > target/native/arm.s
target/native/axiomc compile --target x86_64-linux compiler/rounding.ax > target/native/intel.s
target/native/axiomc outline README.axiom
target/native/axiomc workspace . examples/multi-file/web.plan.axiom web/style.axiom
target/native/axiomc values web/style.axiom axiom:css lib/css.axiom
target/native/axiomc fmt < compiler/rounding.ax
```

* `check` runs the native front end and checks the instruction stream without
  running the input or emitting assembly. A library may omit `main`.
  Bare names and contracts with no body remain open. A successful
  check reports them individually. See [declarations](declarations.md).
  A standalone `todo "…"` remains open with a qualified name and the
  one-based byte position of the keyword in the source file.
  The entry, if present, must have a valid signature.
  Try `target/native/axiomc check examples/numerics.axiom`.
* `compile` does the same checks before writing code. Check the exit
  status before assembling or running the output. Every emitted
  call must have a body, including calls in unused functions. On a source error
  stdout contains a diagnostic with a one-based line and byte column.
* [`signatures`](#check-returned-values-against-assembly) writes the
  verified function signatures and return counts for a separate Lean check.
* [`flow`](#instruction-verification) exports verified instruction triples
  and the proposed stack depth and initialized locals at each step.
* For `compile`, `signatures`, `flow` and `check`, `--project ROOT ENTRY` takes one relative path
  under the chosen directory. For cross compilation put `--target TARGET`
  before `--project`. The project reader honors folder settings and gives
  each file its own scope. See [Executable projects](#executable-projects).
* For `compile`, `signatures`, `flow` and `check`, `--units FILE...` supplies up to 1,024 ordered
  source files in a shared scope. The native reader validates UTF-8 and
  declaration boundaries for each file. A named import from `"./name.ax"`
  is checked against a supplied unit with that basename. Functions may
  be imported from later units. Types and constants must appear earlier.
  Use distinct basenames. All units share declarations even
  without imports. In this mode no path in source is opened.
  This mode does not provide workspace-wide name isolation or aliases.
  Errors give the unit number followed by the position in that file.
* [`gen FILE --to typescript`](#generating-typescript) translates a
  checked, self-contained file into TypeScript.
* [`gen FILE --to cpp`](#generating-c) writes checked C++20 scalar functions.
* [`gen FILE --to swift`](#generating-swift) writes pure scalar functions.
* [`gen FILE --to rust`](#generating-rust) writes a library module.
  All four targets accept `--from compact` for a single file.
  Run `gen --list` for the available targets.
* [`render --project ROOT ENTRY [NAME] [--to FILE [DESTINATION]]`](#rendering-text-structures)
  writes a static structure through a checked destination.
* `view FILE|-` reads braces by default. Select `--from` and `--as` from
  `braces`, `indent`, `lines` and `compact`. Select `--from-notation` and `--notation`
  from `signs` and `en`. The target notation defaults to the input notation.
  Output goes to stdout. Drafts and carriage returns are refused. Personal
  settings and implicit folder discovery are outside this command.
* `outline` reports declarations, imports and nesting at zero-based byte
  offsets. It checks structural delimiters and UTF-8, skipping draft bodies.
* `values` reports checked, invalid and open scalar assignments in the root.
  Supply up to 15 explicit import-name and path pairs. Named, aliased and
  namespace bindings use exact keys. There is no implicit path traversal,
  directory discovery or imported-name re-export. Omitted, cyclic, ambiguous
  or unsupported cases can remain open. An open count is not a pass for
  those values. Decimal steps use exact integers at a common scale. A
  check that needs more than 18 fractional places or overflows the
  exact representation remains open. No contract body is run.
  [Stepped intersections](number-grid.ax) use Euclid's algorithm to
  find the common period and the first possible value. For example,
  `1..100 by 4 & 3..100 by 6` starts at 9 and repeats every 12. Ending
  both ranges at 8 leaves an empty set, even after multiplying by zero.
  [Text constraints](patterns.md) cover regular expressions, literal
  `matches` and `find` queries, tagged values and languages. Try
  `target/native/axiomc workspace . web/editor.axiom` to check the theme
  colors and imported SVG icon pack.
* `workspace [--json] ROOT ENTRY [ENTRY...]` follows imports below an explicitly
  supplied folder, checks named bindings, `uses` and scalar values in all
  reachable files, and reports missing dependencies and unresolved values.
  It also marks explicit `todo` statements, open split bodies and typed
  configuration fields awaiting a value.
  See [workspace checks](#workspace-checks) for the scope and limits.
* `svg FILE|- [NAME]` writes a standalone [SVG icon](../docs/icons.md).
  Use `svg --project ROOT ENTRY [NAME]` for shapes imported from other
  files. With several icons in the entry, give the full dotted name.
* `deltas FILE|- [--json]` compares targets with current states in one
  source. It never follows imports or executes a step.
* `fmt [FILE|-]` writes indented braces to stdout. Drafts pass through.
  It preserves multiline strings, comment interiors and legacy `type`
  words. Other files need balanced brackets and LF line endings. The
  formatter counts output bytes before writing, up to 2 MiB including
  a leading byte order mark. Never redirect output over the input file.
* `fmt --check [FILE...]` compares each input directly with the stream of
  formatted bytes. It prints changed paths in order, including repeats.
  Omit the paths or use a single `-` to check stdin without printing a
  path. Exit 0 means unchanged, 1 indicates a difference or a formatting
  diagnostic, 2 indicates invalid arguments and 66 indicates a missing
  file. Both modes leave the source files alone. Give explicit paths.
  The separate file CLI supports directories and in-place updates.

With no arguments the executable reads a selector byte and then the source
from stdin. The selectors are `1` for x86-64 Linux, `2` for ARM64 Linux, `3`
for x86-64 macOS, `4` for ARM64 macOS, `5` for outline, `6` for check, `7`
for values and `8` for formatting. The build and negative tests use this
interface. They retain the numeric error code and byte offset.

## Reading the same program in different forms

```sh
target/native/axiomc view compiler/rounding.ax --as indent --notation en > target/readable.ax
target/native/axiomc check --from indent --from-notation en target/readable.ax
target/native/axiomc compile --from indent --from-notation en target/readable.ax > target/readable.s
target/native/axiomc compile compiler/rounding.ax > target/original.s
cmp target/readable.s target/original.s
```

Single-file `compile` and `check` accept either input option. They use
the original vocabulary with no conversion unless an option is given.
The output of `view` is formatted. One-line and block comments, text
literals and tagged foreign text keep their contents. English words come
from the embedded `operators.axiom`. Compact dates and unary signs stay
compact. An identifier with the same spelling as an operator can become
ambiguous. Quote names or use another name before changing notation.
A word in a name position stays a name in a view. The compiler and folder
checks report a collision in the input notation.

The compiler's own source uses no conflicting English names.
`compiler/test-self-views.sh` takes the compiler path and a scratch
directory. It translates every compiler unit to English in all three alternate
forms, restores the originals byte for byte and compares the assembly
from each restored set of files with the ordinary build.

The `lines` form selects earlier blocks with paths such as `at A.B`.
It can return to a previous block or select an anonymous or repeated
name by position, for example `at #2`. Path lookup precedes translation,
so `at main.gives` still resolves when `gives` will become `=>`.
A malformed path, inconsistent dedent or insufficient scratch space
stops the conversion before any source or assembly is printed.
Structural conversions can still report positions in the converted
representation. In a braces workspace, rewriting operator words alone
preserves original byte positions and UTF-16 spans.

### Compact functions

```axiom
sum(x, y: Integer) -> Integer ! {} = x + y
```

Here both parameters have type `Integer`. The next type closes the
current group. In `(x, y: Integer, useSum: Bool, z: Integer)` the last
integer starts a new group. Use an expression for a single return
or a brace block for statements. State the result type and effects in
either form. An empty `! {}` declares a pure function.

```sh
target/native/axiomc view compiler/lifetime-sample.ax --as compact > target/short.ax
target/native/axiomc check --from compact target/short.ax
target/native/axiomc compile --from compact target/short.ax > target/short.s
target/native/axiomc compile compiler/lifetime-sample.ax | cmp - target/short.s
```

In a compact function, `x = 0` introduces a local. Use `x <- x + 1`
to update it. The reader checks the whole scope for updates before
choosing `let` or `var`. Write `x := 0` to keep an explicitly mutable
binding even when it has no later assignment. Existing functions
with explicit `let` and `var` still compile.

```axiom
total(n: Integer) -> Integer ! {} = {
    x = 0
    while x < n {
        x <- x + 1
    }
    return x
}
```

Use `Axiom { stored = compact }` in a project's `axiom.axiom` for
`axiomc check --project` and `axiomc compile --project`. Expansion happens
before ordinary type and effect checking. The single-file path keeps
line breaks when compiling. Columns can refer to expanded text. Use
`view FILE --from compact` to inspect the formatted long form.

The automatic conversion recognizes a single whole-input binding with
one to six parameters and exactly matching annotations. It can group
simple named types and lists. It leaves multiple cases, differing
annotations and declarations with intervening comments in their
ordinary form. The conversion only shortens a returned expression if
the resulting header and expression fit on one line within 100 bytes.
A structural conversion alone does not establish that the program is
well typed. Use the native checker with the selected form.

## Executable projects

In the repository root, run the following to build the rounding example.

```sh
target/native/axiomc compile --project . compiler/rounding.ax > target/native/demo.s
cc target/native/demo.s -o target/native/demo
target/native/demo
```

An import can select a declaration, rename it or give the source a
qualifier. For example, `from "./math.ax" import double as twice` makes
`twice` visible. With `import * as Math from "./math.ax"` the caller
writes `Math.double`. A lexical binding can shadow either name. A
file can only supply its own declarations to another file. Two files
can declare distinct types and functions with the same spelling.

The reader follows the [workspace rules](#workspace-checks) below.
It saves the complete validated import spans and compiles a snapshot
of the bytes it read. Declarations follow dependency order. Mutually
recursive functions across files work because their signatures are
collected before bodies. A type or constant must already be available
where a declaration uses it. Only the entry file may declare `main`.

The compiler checks all reachable bodies and named imports, including
unused ones. Missing files, drafts, duplicate names,
unresolved imports and unsupported declarations stop the build before
assembly. A file position refers to the source after any conversion.
A successful structural workspace report alone cannot establish that a
project can run.

Whole imports of Markdown, MDX and JSX files bind one local alias.
The loader validates each file under the root but never reads its
contents as source. It leaves document rows out of dependency order.
A document cannot serve as an entry, a namespace, an effect or a
runtime value. `doc Guide` needs a visible whole-file import named
`Guide`. A nearer declaration shadows it even when written later.

```sh
target/native/axiomc check --project . README.axiom
target/native/axiomc check --project . docs/project-configuration.spec.axiom
target/native/axiomc check --project . examples/render/shown.axiom
```

The first command checks this project's own description, including
its [finite text constraints](patterns.md), the roadmap and the work
file. The last command identifies three open renderer relationships.
A pure unary contract such as `dial: Angle -> Dial ! {}` can refer
to an imported JSX component through its result. The input must name
a declared type. The checker retains the canonical document path,
requires an empty effect set and rejects bodies or calls. The editor
still owns the component and its presentation.

The project build assigns names by file and follows the imports in
source order. The shared group build uses the order in `units.txt`.
The two layouts may number functions differently. A compiler from
either build reproduces both sets of listings when given the same
input mode and target.

## Rebuilding CLI and editor files

From the repository root, use a new directory for the results.

```sh
c=target/native/axiomc
"$c" render --project . compiler/artifacts.axiom editor
compiler/generate-artifacts.sh "$c" target/derived
compiler/test-artifacts.sh "$c" target
```

[Source stamps](stamp-reader.ax) and [the native generator](source-digest.ax)
share [one SHA-256 computation](digest-core.ax). It reads complete blocks
directly from the input and supplies the final padding on demand. The
native [adapter](digest-input.ax) uses the retired instruction area.
The CLI and editor use a private 136-word buffer, initialized from a
read-only template. Neither path needs a padded copy of the source.
A matching hash alone leaves the signature unverified.

The first command shows one path and its compiler arguments per line.
Edit [the Axiom inventory](artifacts.axiom) to change which modules ship.
The script passes arguments directly to the compiler, checks output paths
and stages the results before creating the destination. It refuses
duplicate paths and existing destinations. The test copies only Axiom
inputs and the driver into a fresh tree. It compares thirty Rust files, one C++ kernel,
ten TypeScript files, two pages, the stylesheet, 60 documents and
36 configuration files with their tracked versions. It also removes the last input and checks that no partial tree
appears. The remaining host code and packaging tools are still required
to build the CLI and editors.

Edit [page sources](../src/pages) and [configuration sources](../src/settings)
before regenerating outputs. The two skill locations share ten page sources.
Both plugin manifests use the same [plugin data](../src/settings/plugin.axiom).
Git rules and `project.yaml` mirror the Project Template installation.
Refresh them with template changes. Review the seed and Unicode hashes
independently before updating their pins. Project Template supplies
`.agents/rules.md`. Preserve external
licenses, dependency locks and recorded research data. A build never writes
into an existing checkout. Compare the generated tree before copying changed
outputs. For example, to rebuild the compiler guide alone, run
`target/native/axiomc render --project src/pages compiler-README.axiom page`.

[The record schema](../src/records.axiom) supplies 77 serialized records
in 21 modules. Its separate generator scope defines the shared syntax
tree for C++, Rust and TypeScript. The tree uses records and choices
with optional, boxed and repeated values. The schema marks which fields
contain expressions, bindings and nested statements. The Rust destination
uses those fields to generate the types and their visitors together.
The type visitor emits allocated names and notation words in order.
Layout follows tuple fields and stops at lists and grids. Type printing,
alias expansion and dependency ordering also visit their elements.
Record arguments follow evaluation order, even when their declaration
indices run in the opposite direction. A bare name without a replacement
word must belong to its declared finite set before the renderer copies it.
These internal types have no serialization requirements. The schema
also defines the choices used
by the evaluator, renderer, events, formatter and reliability checks.
For syntax trees and solids the destination preserves the JSON tag
and its spelling. A module is a scope for names. Nullable values keep a
JSON null, while optional values omit the key. The Rust destination
generates one macro with a branch per scope so the records retain
their original paths and private fields. Edit the schema and regenerate
the artifact before running Cargo. The body reader also distinguishes
a scalar used for a preview, an event, a field or a destination word.

[The naming policy](name-policy.ax) chooses a spelling for each role
and returns word spans at Unicode character boundaries. The host
classifies characters and converts whole words. [Reserved names](../src/reserved-names.axiom)
keep generated helpers available. For example, a TypeScript function
named `Array` becomes `Array_` so grid construction can call `Array.from`.
A type named `Array` keeps its spelling. TypeScript reserves
`IterableIterator` as a type. Rust protects `Iterator` and `Clone`.
C++ claims its helpers before assigning user names.
Axiom selects implicit arguments from the sorted names visible in a
function. A parameter named `open2` leaves `open` free. A parameter
named `matched2` blocks `matched` because match temporaries use a
decimal suffix. The planner counts occupied prefixes in one scan.
The same Axiom file specifies the scalar names and type delimiters for
all three targets and Axiom diagnostics. A shared traversal writes each
type into one string using the allocated names of grids and declarations.
One Axiom rule supplies the argument order for signatures and calls.
Explicit parameters come first. An effect parameter follows when needed.
A body that reaches an open contract takes the host last. The contract
itself is a method on that host. For example, Rust passes
`save(x, &mut *io, api)` to a function that forwards an effect and
`api.save(x, &mut *io)` to an open method. The model adapter resolves
names and types and records which parameters the body reads.
For listed sets, Axiom generates the declaration and its conversions
from the same ordered rows. The host appends each column once. The Rust
model generator now encodes non-ASCII member labels and labels starting
with `Axu0` or `axu0` as `Axu0` followed by lowercase hexadecimal UTF-8.
For example, use `Words::Axu0cebb` for `λ`. This changes the Rust identifier.
The original text still round-trips through `as_str` and `FromStr`.

The three generators share one traversal for defaults, constants and
literal expressions. Axiom selects the constructors for text, lists
and numeric domains. For C++ sets containing a name with a zero byte,
`to_text` returns `std::string_view` and `from_text` compares the full
UTF-8 byte sequence. For example, `"a\u0000b"` has three bytes.
Pass a view with its length when looking up such a name. Other text
sets retain the `const char*` return type.

Axiom orders the sections of each generated file in [filePasses](name-policy.ax).
The Rust host scans the model for list selection, ranges, grids and parallel
loops, then follows the plan. In C++, helpers precede forward declarations.
TypeScript emits grid support before types. Rust puts helpers after the items.
The three generators use [the same Axiom rules](name-policy.ax) for
finite sets, records, unions, aliases and open types. Axiom chooses the
conversion and default rules before emitting the first row. Each column
collects its own fragments in source order. The host flattens the columns
once, in the order Axiom returns them. The layout identifies recursive
edges. For example, a Rust field stored as `Box<End>` takes `Box::new(e)`
when constructed and yields an `End` when read. This also applies to a
field selected on a call result. TypeScript keeps the logical field type.
A partial set of defaults yields Rust accessors or a TypeScript object
with just the supplied fields. C++ initializes fields in place.

One expression walk supplies Rust, C++ and TypeScript. Axiom chooses
how to read a field, construct a record, copy an owned value and build
a list or grid. A TypeScript list literal contributes its elements
directly. An empty list contributes no comma, so `[] + xs` produces
`[...xs]` and `[] + []` produces `[]`.

A shared statement walk preserves source order and tail position. Axiom
selects how to bind a value, discard a call, return a result and iterate
a list. Axiom groups function signatures by their original positions and
plans each match before writing the bodies. TypeScript tests literal
members first. A single payload becomes the default. If several payloads
lack a distinguishing tag, the generator reports the ambiguity and the
default throws. Rust and C++ keep the original case order.
A switch arm that can reach
its end exits the switch before another case can run. Rust uses the
arm boundary of the match expression for the same purpose.
For a mutable list, both Rust generators translate `xs = xs + suffix`
to an append. The suffix is evaluated once before the list changes.
Earlier copies of the list retain their values.

Matches and conversions index the destination once. A scalar key and
a resolved payload type are distinct identities, even with identical
spelling. [Axiom](dependency-plan.ax) keeps the first position for
each identity. A case consumes that position. A conversion can read
it repeatedly. Bodies are still checked in source order, and arms
are emitted in declaration order. Signatures and cases share one list
of primitive type names, including `Unit`. In Rust, passing a `Natural`
to an `Integer` uses `TryFrom`. Values above `i64::MAX` cause a panic
with the message `Natural exceeds Integer` before the value is used.

For a conversion to a larger set, each position in the mapping is a
source variant and its value is the destination index. A missing member
rejects the conversion. The Axiom rules in [name-policy.ax](name-policy.ax)
construct the selected variant for literals, direct payloads and conversions.
Rust moves an existing box when both sides use one. C++ reads the original
variant index and constructs the destination with its own storage layout.
Both evaluate the source once. TypeScript keeps the original value.
TypeScript copies grids on assignment, and C++ retains its
parallel range implementation.
The model generators preserve source order for calls and field values.
When C++ could reorder a call with another computed operand, the
generator evaluates them in separate local declarations. A conditional
right operand stays under its logical operator. For records, explicit
fields run in source order even if the declaration lists them differently.
Supplying a field twice leaves the expression ungenerated with a note.
[Round access](round-access.ax) intersects the possible axes for each
shared grid. For each output it records the common colour of all writes,
reads outside the owned row and reads outside the owned column separately.
An empty group imposes no constraint. Different or unknown colours in a
group prevent it from proving separation. The summary takes constant space
per output. Reads outside the owned line must have the opposite parity
of column plus row from every write. The planner tracks the constant,
the round and immutable inputs from the first 61 environment slots as
a set of parity terms. Adding or subtracting cancels terms that occur
twice. For example, an inner loop starting at `1 + (a + b + j) % 2`
with stride two writes the same colour in every row `j`. If the planner
cannot establish separation or ownership, the loop runs in order.
The same applies to a copy of the shared grid or a call to an open host.
[Parallel ranges](parallel.ax) supplies the arithmetic for C++ `each`.
An inclusive range may span both signed extremes if its count fits a
signed 64-bit integer. A nonpositive stride or an unrepresentable count
fails before iteration. MPI partitions the original rounds before
restricting the exchange to valid grid lines. A single exchange can
carry up to 2,147,483,647 bytes. The grid checks both axes and the
storage length when packing and unpacking.
The Rust projection accepts `join(left, right)` for two texts. It emits
a fixed format string, so braces in either argument remain ordinary
data. A declared function named `join` still uses its own signature.
The renderer writes the tables at build time. Lookup requires no parsing
or allocation at runtime.

The body walker visits calls, bindings and range headers in source
order, including statements after a return. The [Axiom rules](dependency-plan.ax)
allow an early stop only for a reachability query. A sequence ends at
its first terminating step. An exhaustive choice can continue if any
arm continues. A loop may run zero times.

[The dependency planner](dependency-plan.ax) uses an explicit depth-first
traversal. It groups mutually recursive declarations and propagates
requirements once per group. Rust and C++ use these groups to identify
fields and alternatives that need indirection. The separate C++ ordering
pass follows list and grid elements and skips boxed fields.
The alias planner first checks cycles through lists, grids and tuples.
Record and union declarations stop expansion. A tree with a list of
children remains a record. The planner reuses the same storage to follow
direct aliases backwards from their terminal declarations. If a name
still leads to a cycle, it becomes a terminal before the next name is
considered. Each predecessor inherits its terminal on entering the queue.
The generator reports direct cycles before compound cycles. It keeps
all other alias spellings and resolves each use in the finished model
with one table lookup. Constant list values share the 64-level bound for
expressions during lowering.

For a scalar inside a recursive union the planner searches for a finite
path. It checks listed members first and then follows typed alternatives
in declaration order. Each union enters the search once. The path holds
the original variant indices, so Rust and C++ can reconstruct the value
from the leaf outwards without guessing a tag. The expression depth
limit also bounds the number of wrappers constructed. A failed search
or an overlong path yields no value.

For example, given `Tree = Branch | {empty}` and
`Branch = Tree | Integer`, the literal `42` takes the path through
`Branch` to `Integer`. TypeScript has no tags for these alternatives.
The [Axiom planner](dependency-plan.ax) walks each group of mutually
reachable unions in type ID order. A forward reference can allocate
a type before its declaration. The planner returns the owner and position
of each alternative outside the group. The generator reads those
alternatives directly from the original declarations, yielding
`Tree = "empty" | number` and `Branch = Tree`.
A cycle with no exit becomes `never`. A field, list or grid separates
its element from the enclosing type and stops this expansion.

The [Nix writer](nix-writer.ax) takes a resolved instance in preorder.
The CLI supplies attribute names, value bytes and subtree boundaries.
Axiom writes the module header, dotted paths, lists and escaped text.
[The standalone example](nix-sample.ax) uses the same writer on native
targets and WebAssembly. Axiom checks whether the requested instance
is unique. The host groups declarations and brace regions by path
once per file. Axiom computes the interval of possible children for
each region. Equal names keep separate blocks. Rust interns the
field names. Axiom selects explicit fields before missing defaults,
resolves the Nix annotation and chooses the placement path. An explicit
field without a value also suppresses its default. Axiom parses each
field in one pass. It emits children before the list or record that owns
them. A malformed field produces a diagnostic and no partial value.

[The Markdown reader](markdown-reader.ax) writes escaped HTML from UTF-8
input. The editor supplies byte storage and a string sink. The standalone
[example](markdown-sample.ax) reads up to 256 KiB of UTF-8 on standard input.
Links never cause a fetch. Images become text links.
Its only dependencies outside the three Markdown files are the storage
contract, [Unicode intervals](unicode-ranges.ax) and their [lookup](unicode-lookup.ax).
For underscores inside words, the standalone program uses Unicode 16
Alphabetic and numeric properties. The editor uses the same Axiom tables.

[The embedded text scanner](colour-scanner.ax) marks HTML (including
style blocks), CSS, regular expressions, JSON, LaTeX and template names.
The editor supplies UTF-8 bytes and converts the ordered spans to UTF-16
with one forward cursor. The [native sample](colour-sample.ax) writes
byte offsets and colour codes directly. The first byte selects the
syntax, from 0 for markup to 5 for templates. The remaining bytes are
the input. For example, from the project root on Linux x86-64:

```sh
target/native/axiomc compile --target x86_64-linux-elf --project compiler colour-sample.ax > target/colours
chmod +x target/colours
printf '3{"answer":42}' | target/colours
```

The [combination rules](combination-plan.ax) enumerate multisets for the
editor and checker. For `2 of {a, b}` the rows are `a + a`, `a + b` and
`b + b`. Width and row count must both fit within 512. The host resolves
scalar keys, sorts exact labels and preserves their spelling. Axiom tests
membership, equality, exact multiplicities and negation for each clause.
A member named `same` takes precedence over the equality test.

## Generating Rust

Run these commands from the repository root after building `axiomc`.
Generate one module or create a new directory with all
thirty modules used by the CLI and editors. Both commands read only Axiom sources.

```sh
c=target/native/axiomc
"$c" gen compiler/import-policy.ax --to rust > target/import_policy.rs
compiler/generate-rust.sh "$c" target/generated
compiler/test-rust.sh "$c" target --compile
```

The test compares each module byte for byte with its checked-in copy.
With `--compile` it also runs `rustc` in the 2021 edition with `-F unsafe-code` and
`-C overflow-checks=yes`. Keep overflow checks enabled in optimized
builds. The workspace tests exercise the callers.

```sh
cargo test --locked --workspace
```

[Distribution checks](table-check.ax) operate on the editor's parsed
tokens. A table has a local dictionary and a diagnostic sink. Each
candidate Outcomes declaration marks its names with its own starting
position. The checker accepts marks from the first complete declaration
and ignores earlier partial sets. [Reliability](reliability.ax) supplies
the native and generated error correction functions for all 64 bits.

The setup flow uses the project reader for imported sets and effects.
For a shared reader, list its dependencies in order and name the file
whose functions the host implements.

```sh
c=target/native/axiomc
"$c" gen --to rust --project . crates/axiom-cli/src/setup.spec.axiom
"$c" gen --to rust --interface doc-input.ax --units \
  compiler/host.ax compiler/doc-input.ax \
  compiler/doc-scanner.ax compiler/unicode-ranges.ax compiler/unicode-lookup.ax compiler/snippet-svg.ax compiler/source-scanner.ax
```

`--interface` selects one dependency by its unique basename. The
compiler reads its function signatures in the group scope, skips their
balanced bodies and ignores imports private to that implementation.
Every type and effect in a signature must already be available. The
generated `Open` trait contains only the methods the entry uses.
Check the implementation separately with its own dependencies.

For a record declared as `Point { x: Integer, y: Integer = 4 }`,
`Point(3, 5)` means `Point(x: 3, y: 5)`. Write `Point(3)` to use the
default for `y`. Use names to change the order or skip an earlier
default. Choose one form per constructor, including nested ones.

The native Rust generator reads integers, numbers, booleans and
finite members without payloads by copy. It dereferences checked list
selections of those types and clones other owned reads. For
`xs = xs + [e]`, it emits `xs.push(e)`. The argument can read the old
list. A longer suffix still evaluates in full before the append.

This target covers named sets, records, defaults, lists, grids, loops, finite
matches, inline results with up to one record payload and explicit
effects. Each inline result gets a distinct Rust type. Converting a
subset into a containing set matches labels by name. The generator
supports recursive functions, including groups that call a host method
from just one member. Callers remain responsible for bounding recursion.
Grid cells can be Integer, Bool or Number. Decimal literals use the
[WebAssembly rounding routine](wasm-binary.ax) and are emitted with
`f64::from_bits`. A nonfinite literal fails generation.
Both Rust generators append the same Axiom-defined grid implementation
once after the range helper when a module needs it. A generated
`grid(w, h, value)` checks positive dimensions, their product and the
1,048,576-cell limit before allocation. This limit applies per constructor.
A cell read borrows the receiver and checks both coordinates and the
backing length. Copying a grid into another binding copies its cells.
The generator rejects recursive type layouts, ambiguous output names and field
permutations that could reorder effects. It buffers output until the
whole module succeeds. A single compact file retains its original
digest. Project generation requires stored sources in braces and
sign notation. The header identifies the entry only. Regenerate after
a dependency changes even if the entry is unchanged.

The [Lean check](../proofs/README.md#checking-functions-in-the-linked-compiler)
compares twenty routines with the linked ARM64 and x86-64 compiler bytes,
including the call from `targetMode` to `assemblyWord` and the width and
language decisions in [the folder reader](word-reader.ax) and the
[pattern transition key](pattern-fragments.ax). It also checks the
surrogate pair calculation in [the scanner](source-scanner.ax)
and both the last step of an integer loop and the ordinal of a product
case in [the body reader](body-reader.ax).

[The import policy](import-policy.ax) defines module endings and the
`moduleClass` decision checked against both linked compilers. The native
reader compares bytes in place. The CLI and editor cache the generated
table and use `fileUse` to choose how to read or edit each file. Additional
editor and implementation extensions, the workspace bounds and the check
result come from [commands.axiom](../crates/axiom-cli/src/commands.axiom).
The host opens files, checks their metadata and supplies the path components.

## Reading lists and text

A nonempty list can start an inferred sum. For example, `let xs = [1, 2]`
followed by `let ys = [0] + xs + [2]` gives `[0, 1, 2, 2]`. Each operand
runs once from left to right. The original `xs` keeps both values.
Give an empty first list its type, as in `let zs: List(Text) = [] + ["a"]`.

[Typed list reads](list-reads.ax) use `count(items)` and zero-based
`items(i)`. The index must be an integer below the length and at
least zero. A nested selection keeps its element type. A local list
named `count` still takes an index. The native and browser compilers
can emit C++, Swift, Rust and TypeScript for these examples. Each
uses [the same Axiom rules](expression-order.ax) for the operation.
An invalid selection stops the program or raises a target-language
error. The exact failure mechanism depends on the target and build
options. Rust borrows nested selections until an owned value is needed.

Use `count(text)` to measure UTF-8 bytes and `byteAt(text, i)` to
read an unsigned byte. Swift compares UTF-8 views to preserve the
difference between canonically equivalent spellings. Rust borrows
the bytes. The TypeScript projection uses a standard `TextEncoder`
and encodes the string for each access. For long scans, prefer a
target that keeps the encoded bytes. All four projections support
`else if` chains with separate scopes.

### Integer loops

`for i in 1..bound by step` reads the start, end and step once in
order. A loop starting with bound 5 and step 2 visits 1, 3 and 5
even if the body changes both variables. The step defaults to 1.
Zero and negative steps fail even when the start exceeds the end.
The [shared iterator definitions](expression-order.ax) use constant
space and stop before an increment would overflow. TypeScript requires
safe integer inputs. The [compiler's scanner](source-scanner.ax)
uses a four-element loop to read a hexadecimal UTF-16 unit.

## Generating C++

```sh
target/native/axiomc gen compiler/browser/fibonacci.ax --to cpp --from compact > target/fibonacci.cpp
c++ -std=c++20 -ffp-contract=off target/fibonacci.cpp -o target/fibonacci
compiler/test-cpp.sh target/native/axiomc target --compile
```

The C++20 projection uses the Swift projection's checked inputs
and emits [C++ helpers](cpp-source.ax) only for operations the program
uses. Functions live in `namespace axiom`. When the source defines
`main`, the generator adds an entry point that calls `axiom::main(0)`
and returns its low eight bits. The example exits with status 55.

Use GCC or Clang with checked integer builtins, ordinary floating point
semantics and contraction disabled. The helpers stop on integer overflow,
a zero divisor, the minimum integer divided by −1 or a nonfinite result.
Remainders of negative dividends are nonnegative. Unsupported binders,
recursive calls and effects can stop generation. Use
the exit status to distinguish a diagnostic from usable output.
This profile does not model every C++ type, macro or platform ABI.

## Generating Swift

```sh
target/native/axiomc gen compiler/targets/gallery.ax --to swift --from compact > target/Gallery.swift
compiler/test-library.sh target/native/axiomc target/native
```

[The gallery](targets/gallery.ax) defines index selection, starting
positions and tile dimensions. The test checks the source digest and
every generated byte embedded in [the destination](../lib/swiftui.axiom).
Only views that request the gallery rules receive this Swift code.
Tab buttons use the ordinary Axiom view mapping.

This single-file target accepts closed, pure functions over `Integer`,
`Bool`, `Number`, `Text`, local named choices and lists of supported types,
including nested lists. For two lists of the same type, `+` returns a
new list with the left elements followed by the right elements. C++
uses a braced initializer to evaluate each operand once in order and
checks available space before reserving the result. The shared Swift and C++ reader emits scoped
enumerations before the functions that use their labels.
They can call functions anywhere in the file and use local bindings, assignments,
conditions, loops, arithmetic, comparisons
and short-circuit logic. Swift checks signed 64-bit arithmetic in
ordinary builds. Use Swift with overflow checks and preconditions
enabled. The emitter checks finite doubles and adapts the remainder
to Axiom's sign rule. Recursive calls, unsupported types
and names that would shadow helpers stop generation. Check the exit
status before using a result. Output on failure is a diagnostic.

Swift and C++ write each helper once before the functions that call it.
Following calls from any function in the file can visit at most 512
functions along one path, including the starting function. A cycle or a
longer path anywhere in the file rejects the entire output.

The generated Swift source runs through Swift's compiler. The separate
[Mach-O writer](targets/README.md) emits machine code directly for the
two versioned index predicates only.

## Generating TypeScript

```sh
target/native/axiomc gen web/src/panels.axiom --to typescript > target/native/panels.ts
cmp target/native/panels.ts web/src/panels.ts
compiler/test-typescript.sh target/native/axiomc target/native
```

The generator reproduces the six editor calculations in `web/src`
and the [VS Code policy](../src/editor-policy.axiom). Regenerate the
latter with `axiomc gen src/editor-policy.axiom --to typescript` and
compare the result with `src/editor-policy.ts`. The [policy comparison](test-editor-policy.mjs)
uses the portable compiler to generate that TypeScript and a native
program. It runs the same Axiom program in WebAssembly and compares
the categories, keywords and decisions for seven completion contexts.
It checks the Axiom source first, then reads the declarations and
replays the checked bodies in a separate pass. The generated header
uses the source basename and a SHA-256 stamp of the original bytes.
Only ASCII letters, digits, spaces, dots, underscores and hyphens
are accepted in the basename. Generation never runs the input.
At most 540,000 bytes can be buffered. A diagnostic replaces the
entire output on failure.

The supported inputs are closed single files. They include named
finite sets, records with scalar defaults, scalar constants and
pure functions. A one-argument function on a named finite set can
give one case per member directly or use an explicit match. Direct cases
use the implicit parameter `input` or `input_`. A conflict with both
names stops generation. The original generator can leave a function
open when a direct case references a global `input`. The native generator
retains the resolved global and uses the free parameter spelling.
Bodies may use typed local variables, constructors, conditionals,
ranges, list iteration, lookup, concatenation, grids and exhaustive
result matches over a named set.
The generated helpers check integer indices and reject missing entries.
Grid reads evaluate the receiver once. Reads and writes check each axis
before calculating the row offset. A grid put into a list or selected
for a mutable local gets independent storage. The CLI also generates
checked grid accessors for Rust and C++.

Numeric operations use JavaScript numbers. Whole literals outside the
safe integer range are rejected. An operation can still lose precision.
JS allocation limits and exceptions differ from native traps.

An interval or a supported intersection also produces a type guard.
For example, `Fine = 0..1 by 0.0000012 & 0..1 by 0.0000018` produces
`isFine`. It accepts 0.0000036 and rejects 0.000002. The shared
[Axiom rules](number-grid.ax) generate checks for this target and the
CLI's TypeScript, C++ and Rust targets. Both TypeScript paths use the
same guard. Each target reads the checked interval directly. Axiom
writes the bounds, scale, period and residue in decimal digits without
converting them to floating point. Names and diagnostic messages stay
separate. A fractional value must round
to a scaled integer and convert back to the same number. Scales above
12 decimal places or scaled bounds and periods of magnitude at least
2^52 after removing common trailing zeros stop native generation.
Exact integer arithmetic inside the compiler has separate limits.

The generator reads signed coefficients as decimal digits. It moves the
point by up to 30 places and checks the signed 128-bit limits before
printing a literal. For interval membership, it compares the floor in
grid units with the endpoints and tracks the remainder separately.
This also works for negative fractions close to an endpoint.

For imports, effects, open functions, conflicting identifiers,
tagged unions or partial generation with notes, use the CLI generator.
Check its notes for any declarations that still need an implementation.

## Rendering text structures

```sh
target/native/axiomc render --project . examples/ui/components.axiom > target/native/gallery.html
target/native/axiomc render --project . crates/axiom-cli/src/setup.axiom choose --to axiom:terminal Terminal
target/native/axiomc render --project . web/style.axiom > target/native/editor.css
cmp target/native/editor.css web/style.css
target/native/axiomc render --project . lib/ui-sheet.axiom > target/native/ui.css
target/native/axiomc render --project . web/shell.axiom | cmp - web/index.html
target/native/axiomc render --project . web/features.axiom | cmp - web/features.html
target/native/axiomc render --project . examples/ui/board.axiom > target/native/board.html
target/native/axiomc render --project . examples/ui/board.axiom \
    --to examples/ui/swiftui.axiom SwiftUI > target/native/Board.swift
```

The command checks the whole project before rendering. A name after
the entry selects a single top-level structure or ordinary named record.
Omit it when there is exactly one. The name must match in full, including
the decoded text of a quoted title. A matching destination must be unique.
Use an embedded library key such as `axiom:terminal` or a relative path
after `--to`. A template key identifies a declared type.
A quoted root title is data and cannot be imported as a name.
Use `--to FILE` to select a destination in another file under the
same root, even when the project already imports that file. Add the
destination name to disambiguate multiple matches. Both files share
one dependency snapshot. Only a destination owned by the selected
file can match. A destination that imports `Destination` can use
the part types declared alongside it. Its local bindings win.

In project mode a bare top-level `Files` can name a component. It
has its own identity and grants no file access. Import the real effect
under a distinct name with `import { Files as FileIO } from "axiom:effects"`
and use `FileIO` in a contract that needs it.

[The stylesheet library](../lib/css.axiom) describes the properties a
rule may set. The renderer preserves child and property order. A part
of a bare type may carry literal text fields or nested parts. A part
of a record type can also carry children and supply a subset of its
text and finite fields. A declared choice set can supply a label that
is absent in the caller. Missing fields never become runtime values. A top-level executable
record still needs every field or a default. Flat schemas with at least
32 text fields and no defaults have no runtime layout. A name such as
`"font-family"` can also be used in ordinary records. Quoted and bare
spellings of the same field agree. Empty names, escapes and double quotes
inside a field name are unsupported.

Templates accept `$name`, `$$`, named fields such as `$label` and at
most one occurrence of each of `$children` and `$fields`. Only a record
can use both in a template. A named field
can occur repeatedly, before or after the children. An explicit value
wins over a default. A missing required substitution, an unused child
or an unused explicit field without a declared default stops the render.
The optional `Field` template uses `$name` and `$value`. Its default is
`name: value`. Use spaces for indentation.

A `BetweenChildren` text joins siblings in a destination. It defaults to
a newline and is independent of `Between` for fields. The JSON destination
uses a comma and a newline, including inside nested arrays and objects.
A `Words` block for a field takes priority over the block for its
finite set. Shared names such as `$bold` resolve inside the current
destination's finite groups. Direct fields take priority. The first
group to supply the word wins. References are checked even in unused
groups. They can nest 32 levels and have a budget of 4,194,304 source
bytes plus one unit per expansion per pass. Quoted keys in literal
field maps and escape replacements preserve dollars as data.
For names and unmapped text fields, `Words escape` replaces the longest matching
nonempty prefix at each position. Duplicate keys are rejected and the
replacement is never scanned again. The destination controls these
rules and may omit them. Treat the result as untrusted if the source
or the destination is untrusted.

A frame contains one insertion for `$children` or a named wrapper
such as `$Document`. The [gallery](../examples/ui/components.axiom)
uses the UI library's mappings, stylesheet, frame and icons. A mapping
takes one part and returns a part. It can forward children, read a
field, interpolate `$s.label`, and select an arm by comparing a field
to a finite choice. An unbound dollar word remains literal. Unknown
fields of the input are errors. Assignments on successive paths must
have disjoint possible field writes. Opposite arms of one conditional
may supply the same field. The compiler checks these sets before
emitting instructions. A selector such as `ring` in
[the library](../lib/ui.axiom) uses the checked instructions for a
pure function on one record. The renderer evaluates only finite
constants, field reads, equality and inequality, jumps and returns.
It has 64 operand slots and a shared budget of one million steps.

### SwiftUI from a project

Run these commands from the repository root. The last two commands
need a Mac with Xcode. The settings example runs in a regular window.

```sh
export AXIOMC="$PWD/target/native/axiomc"
"$AXIOMC" render --project . examples/ui/settings.axiom --to axiom:swiftui > target/Settings.swift
xcrun swiftc -swift-version 6 -parse-as-library -D AXIOM_APP -target "$(uname -m)-apple-macos15.0" target/Settings.swift -o target/Settings
target/Settings
```

Typing into Name changes the greeting. Dark look and Done update
separate fields. Each tab sets the name of the selected page.
[The Axiom file](../examples/ui/settings.axiom) supplies these
relationships. The same project still renders to HTML by default.

[The destination](../lib/swiftui.axiom) maps components onto SwiftUI
types. A field can contain another part. A choice such as
`Space | 0..999` accepts a named size or an in-range integer.
`Between` separates arguments. A frame with `$state` declares file
values through `State`. A direct read uses `Read`. Text uses `Shown`
and `InText`. A bound edit gets its input from `Take`. Each event
computes all right sides before applying `Set` to distinct targets.
A live field that would decide a static mapping branch stops rendering.

A frame can request a helper after its children. For example,
`Requires colorValue { Filled, Window }` places the multiline word
`$colorValue` once if either template ran. Its contents are literal.
The compiler checks dependencies even on unused paths. It selects
helpers by type, so mentioning Gallery in a label adds no file access.

SwiftUI helpers still contain handwritten Swift. Generated app sources
can be discarded. Rebuild the compiler after changing its embedded
libraries. The original Rust renderer still emits the entire frame,
ignores the implicit text edit and applies multiple writes in sequence.
Use `axiomc` for the native behavior above. [The direct object
target](targets/README.md) covers two predicates independently of SwiftUI.

### Interactive pages

```sh
target/native/axiomc render --project . examples/ui/settings.axiom > target/settings.html
node compiler/test-file-state.mjs target/native/axiomc "$(command -v axiom)"
```

Omit the last argument to run the behavior tests without a reference CLI.
The tests execute the trusted library script with parsed page data and
a small DOM substitute. They cover presses, edits, focus and selection.
The compiler never runs a handler. A page gets the UI library's Script
component and an escaped data object. Event paths use the original
component names, including spaces. A file can bind an initialized
scalar to a compatible field or insert it into a quoted label.
A child label can also combine quoted text and local references on
one line, as in `Label "Hello " user.name` or `Label "Total " count " CHF"`.
Use at least one quoted part and put spaces between parts. Only quoted
spaces appear in the result. Scalar bindings follow live edits. A path
through a complete local record selects a scalar leaf. The renderer
escapes the combined value once and never evaluates calls in a label.
An input can take text, a switch can flip a flag, and a selected group
can choose a child by name. An explicit field wins over inheritance.
A mapping can forward each child in order and test the child count.

An event block can assign file values using literals, other file values,
Number arithmetic, text addition, comparisons and Boolean operations.
An Integer state also accepts whole literals, signs, addition,
subtraction and multiplication. Division and fractional values cannot
be assigned to an Integer. The browser uses JavaScript numbers and
can lose integer precision after repeated updates.
All assignments read the same snapshot. A repeated write is rejected.
Calls, arbitrary calculated fields, slider changes and per-render
overrides remain unsupported on interactive pages. A project check
can succeed for a structure with no supported interactive destination.
The current page runtime checks neither refinements nor bounds after
an update. For example a Number bound to Progress must start at an
exact integer in 0..100. A later press can still take it past 100.

Simple interpolation keeps a reference to the value. A conditional
can instead require both renderings of a flag. The renderer charges
each pair against a limit of 512 before descending, then publishes
the pair after its dependencies. An interactive project reserves
U+E000 through U+E003 for substitutions. The JSON writer accepts
nonzero numbers with up to 15 significant digits and a normalized
decimal exponent between -307 and 307. The renderer does not interpret
the contents of a value as a second template.

The compiler buffers up to 540,000 bytes including the final newline,
in cells 400000 through 939999 after instruction checking. A failed
render prints a diagnostic without a prefix of the requested text.
A second region, cells 940000 through 1551999, holds five cells per
tree node growing up and one cell per generated byte growing down.
Each allocation checks the remaining gap. The project index can fill
before this region. Tests cover
both boundaries separately and compare the generated pages, stylesheets
and both versions of the board with the existing outputs.

## Named values and states

[The readings example](readings.ax) declares a sensor just once.
The current and target states refer to that sensor. A field can have
a scalar default. To run the program from the repository root use

```sh
target/native/axiomc compile --project . compiler/readings.ax > target/native/readings.s
cc target/native/readings.s -o target/native/readings
target/native/readings
```

It prints `window 1 25`, `window 1 24` and the difference `1`.
A complete named instance such as `Point origin { x = 5 }` uses a
previous record type. For a copy use `other: Point = origin` or
`other: Point = -> origin`. Nested fields refer to earlier complete
instances of their declared type. Equal field layouts alone do not
make two types interchangeable. Initializers can use scalar literals,
declared defaults and explicit references to earlier scalar constants.
They cannot call a function, read from the terminal or create a list.
A direct scalar field read needs no aggregate allocation.

The structural commands cover more forms. For example, try
`axiomc values examples/types.axiom` and
`axiomc workspace . examples/targets.axiom`. The checker resolves a
field's type where the field is declared, a referenced instance where
the assignment occurs and the actual type where the instance lives.
Direct references can include a pointer arrow. It reports incompatible
instances and unknown fields on types with declared value fields.
Ambiguous paths, incomplete declarations and unresolved expressions
can remain open. Escaped names, all anonymous parts, arbitrary nested
types and partial target states are outside the executable subset.

In `--project` mode, `target Type name { ... }` may describe a
partial state. Children up to 16 levels deep use the same record type.
A `uses` reference can name a different sibling, including a later
one. Cycles describe dependencies without running them. Field masks
and validated links remain in the declaration table. An incomplete
target is listed as open. Reading one of its fields, copying it or
passing it as an argument fails even if that field was supplied.
Ordinary records and `now` still require all fields or defaults.
Compare `check --project . examples/targets.axiom` with `deltas`
to see the declaration and then the steps that remain.

## Differences between states

```sh
target/native/axiomc deltas examples/targets.axiom
target/native/axiomc deltas --json - < examples/targets.axiom
```

[Target planning](target-plan.ax) supplies the same completion, waiting
and reporting rules to the compiler and the file reader. The editor
indexes each contribution by field and semantic key. Its last owner
tells whether a later sibling supplies the same step. The display
spelling determines which repetitions share a message.

The example reports `Served` as done. `Colours` is next. `Answers` waits
for `Colours`, so its unfinished parts wait as well. Each target uses the
nearest surrounding `now` of its type. A requirement that no part supplies
is a gap unless it was already reached. A part can also add an extra
field. Supplying the same step in two branches is reported once per
display spelling. The JSON positions are UTF-16 offsets in the source.

The command reads one balanced braces document with the structural
reader. It retains at most 16 levels of parts under each target and
compares simple scalar keys, including decimal powers of ten and JSON
string escapes. Other expressions are compared as tokens without
evaluation. It leaves unresolved types out. It does not apply folder
settings, evaluate foreign predicates or reproduce all error recovery
and identifier rules of the original parser. Text and JSON are tested
against the original command on the target example and isolated cases.

## Workspace checks

```sh
target/native/axiomc workspace . examples/projects/application.axiom
target/native/axiomc workspace . $(sed 's|^|compiler/|' compiler/units.txt)
```

An entry is a relative name of an Axiom file. Supply several to share a
single index. A relative import starts with `./` or `../` and resolves from
the file that contains it. Normalized paths are visited once, even in a
cycle. The reader recognizes named, aliased and namespace imports, the
file-first spelling, and both grouped directory spellings. Children of a
directory import cannot navigate to the parent. An incomplete group
publishes no bindings. Imports are local to the file. A name imported
by a dependency does not automatically become available to its callers.

Standard-library keys such as `axiom:css` resolve only in the embedded
library. Relative dependencies inside that library also stay there. No
network or project substitute is used. [library-source.ax](library-source.ax)
reproduces [embedded.ax](embedded.ax) from the repository's library files.
Both `library` and the workspace reader expand repeated ASCII runs from
the preceding 4,096 bytes of the same file. The operator table stays
plain for random access. A literal tilde is doubled in packed data.
Each copy has a tilde, two base-64 digits for the distance minus one
and one for the length minus five. The digits are bytes 40 through 103.
Expansion checks all three digits, available history and capacity before
copying. Non-ASCII bytes stay literal. The native and portable tests
compare each expanded module with the original. After an intentional library
change, generate the new snapshot in the build directory for review.

```sh
target/native/axiomc compile compiler/library-source.ax > target/native/embed.s
cc target/native/embed.s -o target/native/embed
(LC_ALL=C; export LC_ALL; target/native/embed lib/*.axiom) > target/native/embedded.ax
cmp compiler/embedded.ax target/native/embedded.ax
```

A report counts indexed files, opaque files, missing files and import
bindings separately. Diagnostics use a zero-based byte offset in the
named file. Drafts and imported Markdown, MDX and JSX documents stay
opaque. Source is never executed. Open findings alone allow exit 0.
Invalid scalar assignments, settings errors or malformed input give 1.
Incorrect usage or
a relative path above the root gives 2, and an unreadable entry gives 66.
An open finding is not a successful check.

The workspace reader uses unescaped file names. It
does not enumerate directories, check every reference or evaluate
expressions. Use `check --project` to require an executable project
or library.

### Workspace reports

Run `axiomc workspace --json ROOT ENTRY [ENTRY...]` to get one versioned
report instead of the text summary. It follows the same dependencies and
returns the same status. The JSON output is a report on the reachable
workspace. It cannot replace the full CLI's directory-wide check yet.

* `findings` lists each diagnostic in traversal order. A finding contains
  a root-relative `path` or library key, `code`, `severity`, `message`,
  `source` and a half-open UTF-16 range `[start,end)`. An empty range can
  identify a file. Only `source: "original"` identifies positions in
  the original input. This includes rewrites of English or custom
  operator words in a braces workspace. A `"converted"` span belongs
  to a structural rewrite such as indentation, lines or compact syntax.
  It cannot be highlighted directly on the original input.
* `errors` lists failed input operations. A scanner interruption can
  carry a zero-based byte position, including when decoding failed. Check
  the accompanying `source` label before interpreting that byte.
  Discard partial results if the process failed to return a parseable
  report, if `complete` is false or if the report version is unknown.
* `complete` means the native pass finished. Check the `summary` for
  open findings, invalid values, settings errors and counts of indexed,
  opaque and missing inputs. Some open expressions have only a count.
  A complete report can include errors from invalid values and status 1.
  Invalid command usage prints help instead of starting a report.

A path such as `./sub/../file.ax` requires a real directory `sub`.
The reader checks each cancelled directory below the selected root
before it opens the normalized dependency. Missing, symbolic or
non-directory prefixes give an input error and status 2.

The structural reader recognizes letters and numbers from Unicode 16.0
in identifiers and uses the Uppercase property for the first letter
of a possible unnamed part. Implementation comments use the Unicode
word boundary after `implements`, including combining marks.

[The generator](unicode-source.ax) reads the
[Unicode Character Database](https://www.unicode.org/Public/16.0.0/ucd/).
It merges intervals for letter and number categories, word boundaries
and Unicode case properties. A separate table groups 1,460 simple lowercase
mappings into 187 runs. Keys and values advance together by one or two.
Intervening scalars in alternating runs keep their value. The word set follows the
[Unicode compatibility property](https://www.unicode.org/reports/tr18/#Compatibility_Properties).
The release is pinned to keep the existing identifier rules.
The regular compiler build uses the checked-in ranges offline.

To regenerate them, use the four data files in this order. The
[test](test-unicode.sh) verifies their [digests](unicode-data.sha256),
compares all output bytes and checks sixteen malformed inputs. It runs
the Axiom lowercase lookup on all 1,114,112 code points and compares
the changed pairs with field 14 of `UnicodeData.txt`. See
[the data license](LICENSE-UNICODE).

```sh
d=$(mktemp -d)
base=https://www.unicode.org/Public/16.0.0/ucd
curl -fLsS "$base/extracted/DerivedGeneralCategory.txt" -o "$d/DerivedGeneralCategory.txt"
curl -fLsS "$base/DerivedCoreProperties.txt" -o "$d/DerivedCoreProperties.txt"
curl -fLsS "$base/PropList.txt" -o "$d/PropList.txt"
curl -fLsS "$base/UnicodeData.txt" -o "$d/UnicodeData.txt"
compiler/test-unicode.sh target/native/axiomc "$d" "$d"
```

To inspect a proposed data update, build the generator separately.
Check the new hashes and release markers and review each membership
change before updating the accepted counts and the checked-in table.

```sh
target/native/axiomc compile --project compiler unicode-source.ax > "$d/categories.s"
cc "$d/categories.s" -o "$d/categories"
cat "$d/DerivedGeneralCategory.txt" "$d/DerivedCoreProperties.txt" \
    "$d/PropList.txt" "$d/UnicodeData.txt" > "$d/input"
"$d/categories" < "$d/input" > "$d/ranges.ax"
cmp "$d/ranges.ax" compiler/unicode-ranges.ax
```

### Reading grouped imports

The [Axiom grammar](import-reader.ax) is shared by the native workspace,
the document reader, browser path discovery and the file CLI. The byte
adapter reads the native index. The token adapter implements the
interface of [the generated module](../crates/axiom-core/src/import_reader.rs).
It keeps original UTF-16 positions even when a decoded path is shorter
than its spelling.

These imports select the same name and alias. In the first line a colon
separates the child file from its list. In the second, each nested group
supplies its own directory after the closing brace.

```axiom
from "./" import { "ui/palette.ax": { Color as Ink } }
import { { Color as Ink from "palette.ax" } from "ui/" } from "./"
```

A flat edit keeps complete names up to the missing part. An invalid
directory leaves only an incomplete header in the full editor. The
workspace checks all children before it queues a file or installs a
binding. A group can be 32 levels deep. A loop saves each suspended
parent's closing position, prefix length and trailer. The [Lean model](../proofs/Axiom/NativeImportReader.lean)
checks storage bounds, prefix restoration and the order of the published
leaves, assuming the tokens have been classified correctly.

After `npm run build`, run `node compiler/test-import-reader.mjs`.
Pass an earlier `axiom_core.wasm` as the optional argument to compare
the two parsing modes and isolated token slices with the former parser.
Regenerate the Rust module with `compiler/generate-reader.sh import-reader`
using an up-to-date CLI.

### Reading types and cases

```sh
printf 'T = {a, b}\nf: T → T ! {} = { a => return b }\n' | target/native/axiomc structure
```

The command accepts a file or standard input. It returns `sets`,
`functions` and a `complete` flag. Each name keeps its path and UTF-16
range. The report reads through an initial `@draft` line, follows no
imports and executes no code. A complete report describes the syntax
it could read. It gives no guarantee of membership or exhaustiveness.

[body-reader.ax](body-reader.ax) operates on the native byte index or
a borrowed sequence of editor tokens. Evaluation and code generation
share the statement head. For a local binding the generator accepts
`let x = 7` or `let x: Integer = 7` and reports `let x stray = 7`.
A matched pair hides its inner
separators. For `match f(value: a): {a, b} { a => return b }` the
second colon introduces the domain and the second pair of braces
contains the cases. A drawing can retain part of an unfinished block.
The evaluator requires a complete sequence of cases before choosing one.
Unrecognized types and nesting beyond 64 levels remain visible as text.

The same Axiom reader locates conditions, branches and the operands
of a loop. It keeps `a.b` distinct from `a..b` and skips nested groups
when looking for `by`. The evaluator, a component drawing and source
generation consume these spans. A numeric loop on hover holds a single
index and two saved operands. It can finish on the first iteration of
a range much larger than the step budget.

Each case carries a nullable `result` span in UTF-16 units. It points to
the expression after the arrow or the first top-level return in a block.
A return inside a nested decision belongs to that decision. The editor
reads the same spans and keeps source order, even for repeated labels.
A span identifies source text and makes no claim about its runtime value.

The Axiom reader resolves each tuple label in its own column. It
checks the whole table before selecting an action. For a draft, it
enumerates up to 62 possible inputs once. The editor indexes their
source positions and retains the first two matches per input. This
preserves the first link and detects repetitions even in a long draft.

For a pure input table of at most 62 direct literal rows the editor route
can also carry `image`. Each group lists zero-based source row indices
with the same result. The first index represents the value, and the row
labels give its inverse image. For example, outputs `none, name, none`
give `[[0, 2], [1]]`. The reader checks the permutation of input
ordinals using the same function as product dispatch. A missing, repeated
or unknown input, an effect, a block, a computed result or a result
outside the declared domain leaves the image absent. No code is run.
The Axiom reader composes source offsets with the corresponding member
links. In general, `composeRows(via, domain, keys)` returns the position
in `keys` of each element of `via`, including repeated requests. The
intermediate domain must be strictly increasing and `keys` must be a
permutation of it. Each table has 1 to 62 rows. An empty result signals
invalid input, even for an unused duplicate key. This lookup does not
evaluate arbitrary calls in the user's code.

The diagram keeps every source row. Hovering over a repeated result
lists the corresponding inputs.

The reader also separates arguments from one another. A comma inside
`f(g(x, y), [a, b])` can end an argument of `g` or divide list elements.
Only the comma between the groups divides the arguments of `f`.
The evaluator checks the contract before evaluating these expressions.
It supports short and annotated parameter names and complete tables
of unqualified finite labels. Each column has its own set of labels.
The order used to number a set can differ between hosts. Each host
uses the same order for the arguments and all rows of a table.

An `else if` chain occupies one syntactic level. The native compiler
shares one end label across all the alternatives. The other generator
keeps one ordered list of branches so checking, emission and release
of the tree all use stack space proportional to actual block depth.

[structure-report.ax](structure-report.ax) writes the two arrays in
separate passes over one immutable index. The second pass clears the
owner tags of the name table to start fresh. The Wasm host declines
incomplete reports. The editor core builds its own nodes with the
[generated Rust reader](../crates/axiom-core/src/body_reader.rs).
Run `node compiler/test-structure.mjs` after `npm run build`.
Pass a pre-migration `axiom_core.wasm` to compare the repository as well.

### Expression order and skipped operands

[expression-order.ax](expression-order.ax) defines the precedence
used for machine code, Swift, Rust, TypeScript and the editor reader.
The expression `n == 0 or 17 % n == 2 and n < 0` first tests `n == 0`.
At zero the result is true and the right side has no effects.
At −3 the remainder is 2 and the second comparison is reached.

For C++, Rust and TypeScript, the [body reader](body-reader.ax)
selects the operand types before fitting the result. For example,
division requests two Number operands even in an Integer context.
Comparisons infer a common type independently of their Bool result.
Addition and subtraction preserve a requested alias and consult the
operator library. Only addition can join two lists.

The editor core uses the generated [body reader](body-reader.ax) to
choose whether to combine an earlier result, finish, evaluate the next
operand, skip it or reject a non-Boolean condition. A skipped operand
still needs signs, operands and paired delimiters. Name resolution,
type membership and the contents of braced instances are outside that
syntax check. Pending binary operators have strictly increasing
precedence. Flat chains use at most five pending values. Nested
expression reads have their own budget of 64 beyond named calls.

A single unbraced case expression gives the result of the case.
A line can break after the arrow or an infix operator. A semicolon
or the next case label ends the expression. Axiom assembles the
operators, numeric calls, sequence reads and control headers for
C++, Rust and TypeScript from the shared target forms.
A braced statement sequence still needs an explicit return on every
path. The source generators limit nested expression lowering to 64.
For a remainder, the TypeScript and C++ projections evaluate each
operand once, left before right. The editor and TypeScript require
integer operands in the exact range from −(2⁵³−1) to 2⁵³−1.
Signed C++ rejects a zero divisor and the minimum word paired with −1.
Rust names the resolved integer primitive even when the left operand
is a literal. The [example](order-sample.ax) exercises both the
arithmetic and the Boolean boundary.

### One import policy

[`import-policy.ax`](import-policy.ax) takes facts about a file, one
export, a local binding or a reference. A draft leaves a use unvalidated.
The binding can still conflict with a local name. A missing export points
at the requested name, even if the importer uses an alias. A file-level
problem points inside its path and is reported once for the clause.
An empty binding list still checks the file in a workspace. Executable
projects require at least one binding and readable, non-draft input.

The native [workspace reader](workspace-issues.ax) indexes declarations
by spelling and scope after all files have been read. An indexed row
stores a representative, counts of imported and declared names and a
draft flag. The final component of a reference can be absent, unique
or ambiguous. Each preceding component must be unique. A bare namespace
is a valid reference. It has no scalar value. For a complete import
with an unsupported path the reader still checks alias collisions. Its
target key is zero and the reader queues no file. Validation precedes
all these steps, even for grouped imports.
The 12,007 slots use four words each, starting at 2,048,576. The
per-file header pass uses them first. The completed workspace reuses
them for lookup and leaves at least one vacant for misses. An executable
project later uses the area for its own declaration and picture data.

Workspace diagnostics, definitions and declarations can span two
storage regions. The first 6,061 records occupy their original table.
If that fills, additional records use eight cells each immediately
after the current source and its three sentinels. A later input starts
after those records. At most one file crosses the boundary. The reader
keeps earlier records in place, including owner and sibling links.
The lookup guard compares logical ranks. Fixed records use their
address, and records in the input reserve add 2,048,498 to theirs.
That keeps every parent before its child even when the child has a
smaller address. Zero remains the root sentinel.
A settings source seen again keeps its original byte positions. The
new index for the explicit import follows the last retained data.
An incomplete report cannot be used. Projects that pack their source,
single-file values, drawings and deltas keep the original table.

The existing CLI, extension and web editor consume the
[generated module](../crates/axiom-core/src/import_policy.rs). To
regenerate it in a checkout, run this from the repository root, review
the output and run the comparison tests.

```sh
target/native/axiomc gen compiler/import-policy.ax --to rust > target/import_policy.rs
cmp target/import_policy.rs crates/axiom-core/src/import_policy.rs
cargo test --locked -p axiom-core import_policy
npm run build
cargo build --locked -p axiom-cli
target/native/axiomc compile --project compiler import-report.ax > target/import.s
cc target/import.s -o target/import-report
target/import-report > target/import.txt
(cd proofs && lake build && lake env lean --run CheckImportPolicy.lean ../target/import.txt)
node compiler/test-import-parity.mjs target/native/axiomc target/debug/axiom target target/import.txt
```

Use the actual binary path when Cargo has a separate target directory.
The comparison checks codes, messages, severities and UTF-16 ranges
in the CLI, extension and web cores, and native JSON. The same files
are checked individually and together. The text protocol retains
zero-based byte positions. The corpus includes non-ASCII prefixes,
directory groups and qualified references. The workspace reader handles explicit uses and paths through
draft annotations. It does not yet resolve every expression and type
or emit every finding of the original checker. The source must remain
inside the supplied root even when another client has wider file access.

To measure the remaining gaps, run the following in a full checkout.
The command compares findings for each tracked, non-draft Axiom source
outside the compiler. It reports empty pairs separately. It groups the
regular CLI's directory report by URI and checks each native entry with
its dependencies. Pass `--portable PATH/axiomc.wasm` to additionally
compare every native JSON response against the portable compiler with
the tracked sources in memory. Only entry-file findings count against
the CLI. Converted
spans do not match original positions. Use `--require-parity` to exit
with status 1 when differences remain.

```sh
node compiler/compare-workspace.mjs target/native/axiomc target/debug/axiom
node compiler/compare-workspace.mjs target/native/axiomc target/debug/axiom --together --require-parity
```

With `--together` the reader checks the active files together in both
orders. It also checks every tracked Axiom input in two workspaces, one
with the compiler sources and one with the remaining files including
drafts. Each workspace follows its own dependencies. The combined
checkout exceeds the byte budget of a single native workspace.

### Finding definitions

[One Axiom search](resolution.ax) now walks lexical scopes, decides
whether a binding may be followed and traverses a qualified name. A
missing field on a closer declaration cannot fall back to an outer
declaration. A prefix must be unique. A repeated leaf keeps all matching
declarations. A whole document is visible only to documentation. Bare
modules and documents identify a file but supply no scalar value.

The [native adapter](resolution-input.ax) reads a workspace index or
the structural sibling lists in commands that reserve those cells for
another purpose. The [client adapter](../crates/axiom-core/src/analysis/names.rs)
reads a stable file or group index. The client still constructs the index,
handles folder continuations and maps canonical names to source URIs.
Both readers receive the selected owner and spelling from Axiom.
The executable compiler has additional checks for declarations, signatures,
lexical variables and permitted effects.

```sh
target/native/axiomc workspace --definitions . examples/multi-file/web.plan.axiom
compiler/generate-reader.sh resolution > target/resolution.rs
cmp target/resolution.rs crates/axiom-core/src/resolution.rs
cargo test --locked -p axiom-core resolution
```

The definitions command streams a versioned JSON object. It has one
`items` array. An item with `code` is a diagnostic as in `--json`.
An item with `targets` describes a checked reference. Its `role` is
`doc` for documentation and `use` for an ordinary reference. It carries
a path, a half-open UTF-16 range and a source label. Each target has its
own path, range and label. Several targets are in declaration order.
A whole-file target has range [0, 0). A draft or missing name has no
target. Only consume complete reports and only apply original coordinates
to the original file. A missing entry makes the report incomplete.
The command emits the paths visited by the checker. Coverage includes
explicit uses, connections, documentation links and selected assignment
expressions. It does not describe every token in a function body.

The [Lean model](../proofs/Axiom/NativeResolution.lean) assumes accurate
keys, cursor steps and binding metadata. It relates search to the
workspace index and the selected key. The focused tests compare native
locations with the declaration identities returned through the editor.

### Looking up unsaved editor names

The editor can reuse the declarations from [one document](document.ax)
across queries. [The index](navigation-index.ax) holds the paths for
one collection of these models. It passes the same lookup operations
to [the resolver](resolution.ax) as the structural commands. The editor
supplies stable IDs for equal component names and candidate addresses
for a folder. Axiom picks a readable owner and attaches each member
under the right prefix while retaining its original declaration.
Only the URL library of the host joins the encoded paths to their base.
An address request never opens a file. The standard library comes from
the compiled-in sources.

```js
const model = compiler.parseDocument({ uri: "file:///app.ax",
    text: 'import { Api as A } from "./service.ax"\nuses A.send' });
const service = compiler.parseDocument({ uri: "file:///service.ax",
    text: "project Api { send: Text }" });
const [use, file] = compiler.lookup([model, service], [
    model.references[0], { uri: model.source.uri, item: model.imports[0] }
]);
console.log(use.declarations[0].path, file.target.source.uri);
```

A query returns all matching declarations in order, a draft flag and,
for an import path with a target, the original model. An empty result
is authoritative. A null batch declines the entire query. The extension
then uses the full resolver. A short-lived WebAssembly instance holds
the index. VS Code's F12 passes one query. A client inspecting a whole
workspace can pass every reference together. Axiom also supplies file
links to the web editor. VS Code groups references in the same scope
with the same path and role before it requests semantic tokens. The
extension resolves the matching declarations together, then asks for
their finite value lists in a second batch. A completion query asks
for the spellings visible from its cursor or for the allowed values
of its annotation. Axiom supplies the category and visibility rules
through the generated extension policy. TypeScript supplies cursor
context and ranges. Web previews and retained analyses still use Rust.

[Completion](navigation-options.ax) lists names in declaration order,
then local import aliases. It keeps the first occurrence of each
spelling with one or more matching declarations. A qualified path
selects only the direct children of one resolved declaration or module.
A flat import list followed by a directory spelling can offer file
paths without binding names. For a source path before an empty import
list the editor may already ask for top-level exports.

The [Axiom domain reader](domain-reader.ax) handles token spans,
parentheses, operator precedence and finite set operations for both the [browser adapter](domain-input.ax)
and the [generated Rust module](../crates/axiom-core/src/domain_reader.rs).
Two lists keep the left order. Union appends new right members in order.
Only intersection can filter a list on the right. An empty list needs
no predicate check, so `∅ ∩ Unit` is empty even when membership in
`Unit` is undecided.
The scalar checker shares the same operator ranks and membership rules.
A known member of the right side rules out membership in the difference,
even when the left predicate is pending. For example, 3 is outside
`Unit ∖ Integer`, while `Unit ∩ Integer` leaves its membership open.
An incomplete expression or missing definition still needs a separate
check. The set operators `∪`, `∩` and `∖` also accept their ASCII forms.
Their storage and exact decimal representations differ. Both compute
the last reachable point before reversing a grid. The reversal of
`1..6 by 2` multiplied by −1 therefore contains −5, −3 and −1.
A symbolic intersection or difference can be empty. Multiplying one
by zero can require an open answer.

[Finite domains](navigation-values.ax) support identifiers, numbers,
quoted strings with escapes, empty sets, unique aliases, parentheses, union,
intersection and difference. The [ordered sets](navigation-sets.ax)
compare decimals exactly. A bare name and the same quoted name share
a key except for true, false and null. Each list preserves the order of
its first occurrences. The last occurrence of a key in the expression
supplies its display text. Intersection and difference bind more tightly
than union. A failed query cannot supply a partial list.

[Numeric domains](navigation-ranges.ax) use the [same interval
test](value-lifts.ax) as scalar checking. For example, filtering
`{-2, 0, 0.3, 1} & 0..1 by 0.1` keeps `0, 0.3, 1` in input order.
This visits the finite members once and never constructs a list
proportional to the range. Open ranges start a step at zero when
there is no lower bound. A domain can be known to have no explicit
list even when its endpoints exceed the exact representation.

[Arithmetic on lists](navigation-arithmetic.ax) maps addition,
subtraction and multiplication over numeric members. It groups equal
results at their first position. A zero multiplier collapses a
nonempty list to one member and preserves the empty list. The exact
representation uses signed coefficients of magnitude at most
9,223,372,036,854,775,807 and up to 18 decimal places. A filter that
requires an unavailable bound or an inexact calculation requests
the full core. A composite such as `{1, 3} & (0..2 | 3..4)` still
uses that path. Calls in source text are never executed.

```js
const [names, list] = compiler.lookup([model, service], [
    { ...model.references[0], path: ["A"], candidates: true },
    { uri: service.source.uri, owner: service.declarations[1], field: "annotation" }
]);
console.log(names.candidates.map(c => c.name), list.values);
```

The underlying `names` command accepts unsigned decimal words separated
by one space or LF, including a final delimiter. Every ordinal starts
at one. Zero denotes an absent target. Version 1 has five counted lists.
The first word is the version. Each list then begins with its length.

| List | Fields of each record |
| --- | --- |
| Documents | Kind (legacy, scoped, draft, opaque, library numbered 1 to 5), group ID |
| Declarations | Document ordinal, path length and component IDs |
| Folders | Child document, folder component ID, two owner candidates in .axiom, .ax order and one reserved zero |
| Bindings | Source document, local ID, target document, kind (1 named, 2 namespace, 3 document) and original ID for kind 1 |
| Queries | Document, role, then two length-prefixed paths for scope and reference (0 ordinary, 1 documentation) or one target document for role 2 |

The response contains `items` starting with the version. Each answer is
an array. Tag 0 precedes the matching declaration ordinals. Tag 1 means
draft. Tags 2, 3 and 4 precede one file ordinal for a module, document
or import path. Consume only a zero exit code and `complete: true`.

Version 2 adds two counted lists between bindings and queries. The
[dictionary](navigation-words.ax) gives each token ID, category (name,
number, string, symbol, foreign or opaque, numbered 1 to 6), UTF-8
byte length and that many raw bytes followed by a space. Each token
stream gives a declaration ordinal, field (0 value, 1 annotation),
length and dictionary IDs. New query roles are 3 and 4 for ordinary
and documentation candidates, 5 for a declaration ordinal and field,
and 6 for exports from a target file. Result 5 contains spelling IDs
paired with definition answers. Result 6 contains display codes
`3 * id + sign` (0 plain, 1 plus, 2 minus). Result 7 means there is
no finite list. Result 8 requests fuller analysis. Exports use tag 0.

Version 3 marks a gap before a token by adding 65,521 to its stream ID.
An unmarked token is adjacent to the preceding token. The first has
no predecessor. Only adjacent dots delimit a numeric interval. The
dictionary must contain valid UTF-8. Categories 7 and 8 with zero
bytes identify strings and foreign tokens whose contents were withheld.
These tokens alone cannot supply a finite list. A query that needs
their actual contents requests the full reader. Tag 6 also accepts
a quoted decimal spelling for an arithmetic result. Only the compiler
generates those digits. Input words never contain store addresses.

A finite set can mix names, numbers and Boolean values. For example,
`{red, 3, true, -1, 0.5} & Integer` yields `{3, -1}` and intersecting
the same set with `Bool` yields `{true}`. A quoted `"true"` is text.
The [domain reader](domain-reader.ax) chooses which operand to scan
and which matches to keep. A union keeps the left index and appends
unseen right members in source order.

Both editor profiles share 970,000 cells between declaration links
growing up and metadata, candidate lists, dictionary, streams and
temporary sets growing down. The [reservation check](navigation-options.ax)
validates both cursors before computing the gap, then checks the width
before subtracting it. An exact fit succeeds. A new query ignores hash
chains from earlier queries, even when their row addresses are reused.
The editor accepts spelling IDs up to 65,520,
4,096 bytes per token and 4,096 tokens per field. Each domain allows
256 primaries and 64 alias steps. A query uses at most 4,096 primaries
and 192 expression frames before requesting full analysis.
[Lean](../proofs/Axiom/NativeOptions.lean) checks the allocation
inequalities, ordering, duplicate suppression and set membership
assuming correct spelling IDs, classes and resolution.
[The interval proofs](../proofs/Axiom/NativeEditorDomains.lean)
relate the ordered filter to membership on a common exact scale
and check the gaps between storage regions.

The [limits test](test-navigation-limits.mjs) compares native and
WebAssembly output for malformed input and capacity edges. The index
accepts at most 16,384 files and 65,520 occupied slots. Version 1
can store 333,333 declaration links. Shared legacy scope and folder continuations also
consume links. The maximum path length is 512 for declarations and
lexical scopes, 4,096 for references. There are at most 500,000 queries
and 1,000,000 returned declaration ordinals. The [Lean model](../proofs/Axiom/NativeNavigation.lean)
checks bounds, probing and preservation of declaration order on append.

```sh
target/native/axiomc links './name + %.ax' axiom:net
target/native/axiomc library axiom:net
node compiler/test-navigation-limits.mjs target/native/axiomc target/portable/axiomc.wasm
node compiler/test-navigation.mjs target/portable/axiomc.wasm out/web/axiom_core.wasm --repository
node compiler/test-completion.mjs target/portable/axiomc.wasm out/src --repository
node compiler/test-domains.mjs target/portable/axiomc.wasm out/src/axiom_core.wasm
# With a Node version that reads TypeScript and an assembler for this target
node compiler/test-editor-policy.mjs target/portable/axiomc.wasm x86_64-linux
```

### Declarations and signatures

```sh
target/native/axiomc workspace --declarations . examples/combinations.axiom
compiler/generate-reader.sh declaration-shapes > target/declaration_shapes.rs
cmp target/declaration_shapes.rs crates/axiom-core/src/declaration_shapes.rs
npm run build
node compiler/test-declaration-shapes.mjs target/native/axiomc --repository
```

[One Axiom grammar](declaration-shapes.ax) determines the boundaries
of declarations written with a colon or equals sign. The native reader
uses byte positions and the editor supplies indices in a token slice.
Each adapter supplies token kinds, spelling and adjacency queries,
member operators and paired group boundaries. A header preserves line
endings. A set expression can advance to the next significant token.
Both readers work on the same snapshot as the surrounding analysis.

The optional workspace mode streams declarations and ordinary findings
as `items`. Only use a complete report. Each declaration item gives
the name span, source file and coordinate system, its kind, whether an
assignment was present, and the half-open UTF-16 spans of its annotation
and value. A missing range is null. An empty annotation is an empty
array. A trailing equals sign sets `assigned` and leaves the value null.
Items with role `structure` describe a set, instance, current state
or target. Their names use the written span, with the type as the
annotation. A current state without an explicit name uses `now`.
A set has no annotation. Only an unnamed part carries a one-based
`ordinal`. Its name and annotation share the original type span.
The report omits imports, explicit container keywords and statements
inside function implementations.

A first pass records capitalized names at the beginning of top-level
lines or in import lists. A source name immediately before `as` does
not supply the local alias. Within an instance, a known type written
alone or with a body is an unnamed child. Within a type it remains
a nested type. The count is local to the parent and the type. An
incomplete header consumes no number. The index compares full names
after hashing and uses at most 12,007 slots per file. The later
reference index reuses that storage.

The project snapshot retains positions of unnamed parts in reverse
storage order at the high end of the alias table. Both ends check for
overlap. The renderer searches by file and position, resolves the type
and checks fields as for a named part. A bare `Button` displays an
empty title. In `Column Demo { Button, Button }`, the event paths are
`Demo.Button 1` and `Demo.Button 2`. A nested instance starts a separate
count. Changing sibling order can change the paths.

The `verified` field states whether the whole declaration fits the
strict structural syntax. A finite set may end with a comma. An effect
list requires a path after a comma. A range needs adjacent dots and at
least one numeric bound. Type annotations and contract signatures accept
products such as (A, B) and lists such as List((A, B)). List(A, B) is
invalid because List takes one domain. The 64-level nesting limit counts
both list arguments and ordinary parentheses.
Repeated combination prefixes are read iteratively. The syntax check
accepts a direct case table with explicit empty effects. Each row pairs
one name or a tuple of up to six names with a single result name.
A newline or semicolon separates rows. The limit is 62 rows.

The syntax flag alone does not establish coverage. The CLI resolves the
input columns and results in scope. [completeTable](body-reader.ax)
checks the input ordinals for duplicates and gaps. Missing domains,
wrong results and incomplete tables keep verification open.

A guarded choice binds up to six distinct names. Test a Boolean,
a Boolean field or compare two integer inputs with `<` or `>`. Each
branch must return one output member. A final return covers the
remaining inputs. The CLI checks field types and all results, including
those after a repeated test. Up to 61 tests may precede the fallback.

A pure function can also bind one variable in its named input set and
return a base plus or minus a multiple of that variable. Use unsigned
decimal coefficients from zero through 9223372036854775807. Leading
zeros are allowed. The native and editor readers reject fractions,
exponents, mismatched names and overflow before resolving sets.
Omit the base or the factor if one operation
remains. For example, `i in Index => 100 - i * 2` reverses the order.
[gridAffine](number-grid.ax) requires a bounded integer progression
with both endpoints present. It checks multiplication before the final
operation, then bounds and step membership. A difference with holes,
a fractional input, or an unresolved set leaves verification open.
Other implementations remain outside the strict subset.

The [comparison](test-declaration-shapes.mjs) checks
both regular and strict parsing against the web and extension builds.
For non-drafts it compares native structure roles, ordinals and type
ranges as well as the editor's binding ranges and structural verdicts. An unbalanced document can
be retained by an editor while the native workspace reports failure.

### Source tokens

```sh
target/native/axiomc tokens examples/foreign.axiom
printf '%s' 'message: Text = "hello' | target/native/axiomc tokens
npm run build
node compiler/test-source-scanner.mjs target/native/axiomc --repository
node compiler/test-layout.mjs
```

[The shared formatter](layout.ax) runs against native or editor byte
operations. The file CLI and editor additionally apply parser-authorized
legacy edits and check the token and comment streams. Pass a previous
`axiom_core.wasm` as the optional argument to `test-layout.mjs` to compare
stored text, converted text, both UTF-16 maps and failures with that build.
The [Lean model](../proofs/Axiom/NativeLayout.lean) takes the selected line
spans and indentation as inputs. It checks the byte count, limit and
read-only comparison independently of the choice of those spans.

[Surface planning](surface-plan.ax) groups rows into statements for
[all three layouts](../docs/surfaces.md). Quoted text, comments and
unclosed brackets can continue a statement. Only a balanced head
with a separate closing brace opens a block in the stored form.
Axiom stops each statement before its enclosing brace. The tree
builder saves the outer limit with each unfinished parent.
Axiom tracks indentation in a private 256-cell grid and closes blocks
before emitting pending blank lines. The Rust adapter supplies token
spans and borrows the text of each stored row. Axiom plans the output
order, indentation, escapes and UTF-16 positions in one pass over the
paired rows. The editor can use the resulting map without parsing
the displayed text again. The tests compare it with a fresh parse.

For the lines layout, Axiom validates the full path before following a
cursor. It records the first source row of each statement and links it
to its parent and siblings. The reader emits rows only after every
cursor succeeds. It returns to the parent without recursion, even when
an opened section is empty.

Each section indexes its nonblank siblings once as it grows. A unique
name identifies its item. If a second match appears, the diagnostic
suggests the first position, such as #2. Blank separators never count.

The [SVG reader](snippet-svg.ax) checks tagged fragments for the
compiler, CLI and icon preview. It accepts up to 65,536 bytes and 64
nested elements. A deeper fragment stays undecided in structural
analysis and cannot enter the preview. The reader checks element names,
quoted attributes and local references. It is not a general SVG sanitizer.
Language names use the same byte test in all three clients.

The [Axiom scanner](source-scanner.ax) keeps decimal coefficients as source
spans. It supplies the significant digits and power of ten for numeric keys.
SVG paths use the same reader with leading or trailing decimal points
allowed. The coordinate limit of one million is checked before rounding.
The scanner also chooses lexical boundaries, signed
exponent lookahead, language tags, whitespace, bracket actions and the
diagnostic text. Full CLI and editor analysis use a generated Rust copy. Their
input adapter supplies scalar codes and the widths of logical
characters, including UTF-16 units transported through WebAssembly.
The [native structural reader](structure-lex.ax) uses the same decisions
with its own category tables. It indexes digits, signs and the name
before a quoted body separately. This preserves byte addresses used by
the project reader. The executable parser reads packed source through
the same Unicode identifier and whitespace tests. Name lookup compares
the original UTF-8 bytes. It does not normalize spellings.
Both `Integer → Integer` and `Integer -> Integer` produce the same
instructions. A case uses `=>`. Quoted arrows remain literal text.

For C++, Swift, Rust and TypeScript, the native generator spells a
non-ASCII name as `axu0` followed by the lowercase hexadecimal bytes
of its UTF-8 spelling. Rust types and variants use `Axu0`. A name
beginning with either prefix is encoded too, so `π` and the literal
source name `axu0cf80` stay distinct. Rust also escapes names containing
an underscore and value names starting with a capital letter. For example,
`fooBar` becomes `foo_bar` and `foo_bar` becomes `axu0666f6f5f626172`.
Text, member values and original
source positions keep the input spelling. This rule applies within
each generator's supported subset.

The `tokens` command reads stdin, `-` or one file. The JSON fields are
`tokens`, `comments`, `pairs` and `findings`. Every pair contains the
zero-based indices of the opening and closing token. Pairs appear in
opening order. Positions are half-open UTF-16 ranges. The report keeps
partial strings and comments and returns success with any lexical
findings. A wrong closer leaves the last opener available. The command
does not skip drafts or interpret imports. It rejects NUL, malformed
UTF-8, more than 1,939,996 bytes or over 10,000 simultaneous openings
before starting JSON output. The native workspace and outline still
fail on malformed delimiters.

The [report writer](token-report.ax) saves the kind, issue, exclusive
end and one auxiliary number in the high bits of the first byte. A
matched opener stores the closing index plus one. A quote stores
the content start and closing width. The input is decoded once. Each
output section walks these descriptors in source order, so the number
of passes does not depend on nesting or the number of findings.

To compare against a previous build, insert the path of its saved
`axiom_core.wasm` before `--repository`. The test compares the entire
object, including comments, diagnostics, bracket order and ranges.
The client adapter also has tests for lone UTF-16 surrogates, which
are outside the native UTF-8 input contract.

### Reading documentation

The native compiler and existing clients use [one scanner](doc-scanner.ax)
for references in `doc` strings and tagged Markdown. A reference begins
after a dollar sign and includes adjacent names joined by dots. Inline
code, fenced blocks, math, escapes, HTML attributes, comments, code
elements and link destinations have their own skip rules. An unmatched
inline delimiter leaves the following prose visible. A search for a
closing delimiter can revisit later bytes. Progress of the outer loop
does not imply linear running time for every Markdown input.

The [native input](doc-input.ax) uses the validated source. The
[workspace reader](workspace-docs.ax) temporarily marks names and dots
inside the quoted token, resolves the path using the ordinary index and
clears those marks. A direct `doc Guide` can name a document imported
as a whole. The document contributes no declarations.

The [editor adapter](../crates/axiom-core/src/syntax.rs) supplies the same
five input operations, then translates spans to UTF-16 in source order.
Only those operations are left open for Rust generation. To check that
the shipped copy matches the Axiom source, run the following commands.

```sh
compiler/generate-doc-reader.sh > target/doc_scanner.rs
cmp target/doc_scanner.rs crates/axiom-core/src/doc_scanner.rs
cargo test --locked -p axiom-core doc_scanner
```

The [Lean model](../proofs/Axiom/NativeDocReferences.lean) assumes the
skip operations are bounded and the resolver preserves the source.
It checks progress, ordering and the round trip of temporary descriptors.
The comparison tests above exercise Markdown and Unicode recognition.

### Folder settings

The reader looks for a top-level `Axiom` or `config Axiom` block in
`ROOT/axiom.axiom`, then `ROOT/axiom.ax`. A file already in the graph is
read from the same snapshot. A settings file read only for this purpose
does not add imports or contribute to the counts of workspace files.
Rules apply to ordinary project sources. Settings files and built-in
library modules are exempt.

* The [shared reader](word-reader.ax) checks names of sets, functions,
  members, values, fields and structures. Quoted names are exempt.
  With `PascalCase`, `A猫` passes and `猫` fails because the first
  character must be uppercase. The native compiler searches
  packed Unicode 16 intervals. The editor and CLI decode the same
  Axiom tables once and search the resulting intervals by endpoint.
  Identifier starts, name continuations and word boundaries have
  distinct rules. A combining mark belongs to a word but cannot
  begin an identifier.
* The `files` rule matches a basename. A direct or named Text or regex set
  constrains the entire name. A quoted legacy pattern can match a
  substring. The reader supports Unicode characters, anchors, classes,
  grouping, alternatives and bounded or unbounded repeats. It reports
  unsupported patterns and leaves exhausted matches open. The editor
  generates its parser and matcher from these same Axiom functions.
  It keeps the compiled nodes and starts each query with a fresh stack.
* A language warning requires four words, at least two dictionary hits
  in the other language and a strict lead. For example, `the and 猫 犬`
  has four words and two English hits. The reader visits each scalar
  once. It keeps up to six lowercase letters in a 48-bit key for
  binary search. Longer words still count toward the total.
  The reader validates
  surface, stored form, language, spelling, project words, system paths,
  notation and custom operator declarations. It uses the embedded
  `operators.axiom` for sign names and English word conflicts.
  A quoted sign alias keeps its spelling. The elements of a list use
  lowercase, including [final sigma](https://www.unicode.org/Public/16.0.0/ucd/SpecialCasing.txt).
  Lowercasing `İ` adds a combining dot, which makes the list invalid.
  It does not load a spelling dictionary or apply an editor folder filter.
* Settings are read before indexing ordinary entries and dependencies.
  `stored` selects braces, indentation, lines or compact functions. English notation and
  validated custom words are translated to signs for structural checks.
  The `surface` preference only describes display. Use explicit options
  with `view` for a standalone conversion. Drafts stay opaque.

```axiom
Axiom {
    files = Text({"a".."z"}, {"a".."z", "0".."9", "-"} * 0.., ".", "ax" | "axiom")
    names { set = PascalCase, function = camelCase }
}
```

For these settings, `order-book.ax` is a valid filename. A set named
`orderBook` in that file causes a `name-case` error.

## Numeric contracts

The native tool reads integer contracts like those in
[the appointment example](set-example.ax). Run it with

```sh
target/native/axiomc compile compiler/set-example.ax > target/native/appointments.s
cc target/native/appointments.s -o target/native/appointments
target/native/appointments
```

The result is `30 330`. The example uses two sets of appointment times,
excludes two reserved slots and selects the times inside a smaller window.
The compiler checks known constants and field defaults immediately.
It checks inputs supplied at runtime before using them in a narrower set.
A failed runtime contract stops execution with status 70.

```axiom
Window = (0..9 | 20..29) + 1
Odd = Natural * 2 + 1
Half = 0..10 by 2 * 0.5
Allowed = Window & Odd \ {5}
```

* Finite numeric sets, ranges with one or two endpoints, integer and natural
  numbers can be joined with `|`, intersected with `&` or reduced with
  `\`. Intersection and difference bind more tightly than union.
  On one set, `+`, `-` and `*` apply to each member in source order.
  A step counts from the lower endpoint or from zero if there is none.
  Unstepped numeric ranges include the interval between their endpoints.
* The generated predicate accepts **integer candidates**. Endpoints,
  steps and factors may contain decimal fractions. The compiler uses
  checked signed arithmetic, exact powers of ten, rounded-in bounds
  and a reduced congruence for steps. It never rounds a candidate
  through binary floating point. For example, `Half` accepts 0 through 5.
  The separate structural reader also checks fractional candidates.
* Fractional constants assigned to a numeric set are checked exactly
  and exposed as a `Number` when representable without rounding. For
  example, `turn: Angle = -22.5` and `share: Share = 0.25` in
  `examples/numbers.axiom` both pass. The same annotation with `0.1`
  in `Share` fails the precision check. The declared `Number` type
  itself still uses binary64 rounding. Runtime parameters of numeric
  sets and record fields constrained by a set remain integer-valued.
* For a negative factor, the last reachable step becomes the new start.
  Thus `0..5 by 2 * -1` contains −4, −2 and 0. The older Rust reader
  instead starts from the negated upper bound in this case. A negative
  scale of a stepped range with no last member remains unsupported.
  Multiplication by zero requires known emptiness or nonemptiness.
  Ambiguous cases are rejected by the compiler and left open by the
  structural checks.
* Numeric membership and tagged alternatives have different representations.
  Repeating the same built-in payload in a typed choice is an error.
  Records, named cases and text cannot become numeric leaves. This is
  not an implementation of arbitrary set-valued program expressions.

## Executable language

Compare sets with `==` and `!=`. Write `A <= B` for inclusion and
`A < B` for proper inclusion. Reverse the signs for supersets.
`disjoint(A, B)` checks that no member belongs to both sets.
An immutable local can name a set expression without allocating
its members at runtime.

```axiom
let allowed = {1, 3, 5}
let more = allowed | {7}
let added = more \ allowed
if allowed < more and disjoint(allowed, added) { return count(added) }
```

Write `A * B` for ordered pairs and `power(A)` for all subsets of A.
Use `product(A, 1..5)` for a range on the right. A numeric literal
still scales a set, so `A * 2` doubles each element. Products group
to the left. A declared function can reuse either call name.

```axiom
A = {1, 2, 3}
B = {"a", "b"}
Pairs = A * B
Choices = power(A)
let hit = (2, "b") in Pairs
let valid = {1, 3} in Choices
```

The compiler compares products and power sets without listing their
members. It evaluates each pair coordinate once. Each descriptor
allows 64 leaves after expanding local references. A power set
adds one leaf. Counts must fit a signed 64-bit integer.

A relation is a set of ordered pairs. A repeated pair counts once.
Use `domain(R)` for all origins and `range(R)` for all destinations.
Use `image(R, X)` for all destinations reachable from X and
`preimage(R, Y)` for all origins that reach Y. `inverse(R)` swaps
the coordinates. `compose(S, R)` follows R first, then S.

```axiom
Routes = {(1, "a"), (1, "b"), (2, "b")}
Prices = {("a", 10), ("b", 10), ("b", 20)}
Totals = compose(Prices, Routes)
Reachable = image(Totals, {1})
```

Reachable is `{10, 20}`. Both routes to 10 give the same pair.
For a whole group of connections, write a union of parenthesized
products such as `({1, 2} * {10}) | ({2} * {20})`. The compiler
combines equal rows or columns and splits overlapping products
before adding their sizes.
`symmetricDifference(A, B)` keeps members of exactly one set.

A pure one-argument table with finite input and result labels can
stand for its graph. Write `image(f, X)`, `preimage(f, Y)` or
`compose(g, f)` directly. Every input needs one literal result.
The compiler reads the cases without running the function. This
form excludes computed results, block bodies and declared effects.

The native compiler compares integer projections, finite literal text
sets, Boolean sets and choices of a common owner. For numeric sets it
splits the signed word range at both sets' bounds and examines at most
one joint period per run. It rejects unsupported periods beyond the
4,096 sample limit. Arbitrary regex equivalence and passing sets as
runtime parameters are outside this implementation.

`count(S)` returns a compile-time integer for named finite choices,
Boolean domains, literal text sets and bounded numeric sets. Numeric
and literal text domains can appear directly in the call. For example,
`count(Allowed & 1..10)` counts the allowed integers from 1 through 10.
`count(Words \ (Keywords | Helpers))` counts the words left after both
exclusions. Text uses distinct decoded spellings. Numbers count integer
members, even for fractional bounds. A closed progression uses direct
division. Combined numeric sets split at endpoints and sample at most
one common period per segment. Counts fail before emission if a width
or result overflows, a segment needs more than 4096 samples or the
total traversal exceeds its work budget. A union needs two bounded inputs, an
intersection needs one, and a difference needs a bounded left input.
For example, `count({-1, 0, 2} & Natural)` gives 2. Skip empty segments
before measuring their width. Regular expressions remain outside this
count. Lists and text values return their element and byte counts.

[Membership](elf/membership.ax) uses comparison precedence. In
`x + 1 in Allowed and ready`, the compiler evaluates `x + 1` once,
checks the domain and only then considers `ready`. A nonmember gives
`false`. A value passed to a constrained parameter still has to belong
to its domain. Numeric and text queries reuse those checks. Finite
choices must have a common owner. This syntax applies to executable
code for assembly, Linux ELF and WebAssembly. It does not introduce
runtime set objects or extend the foreign source generators.

```axiom
import { Terminal } from "axiom:effects"

Reading = 0..255
increment: Reading -> Integer ! {} = {
    n in Reading => n + 1
}

main: Integer -> Integer ! {Terminal} = {
    unused in Integer => {
        let samples = [10, 20, 30]
        for sample in samples {
            decimal(increment(sample))
            put(10)
        }
        return 0
    }
}
```

* A program is a sequence of declarations. A name starts with a Unicode
  letter or underscore. Subsequent characters may also be Unicode
  numbers. Combining marks are outside this grammar. A program has a
  `main` taking one Integer or Natural, initially zero, and returning a
  numeric exit status. Annotations use the existing Axiom case syntax.
  A function takes one value or a tuple of up to six values. Forward
  calls and recursion work. Sets and constants precede their uses.
* Scalars include signed 64-bit `Integer`, checked `Natural`, `Bool`, immutable
  UTF-8 `Text` literals, aliases, the numeric contracts above,
  and finite sets of up to 62 distinct named members. Members have unique
  names within their set. When a type is imported without its members,
  an expected type can supply an otherwise unbound label. A visible
  local or imported name takes priority. At file level, a built-in
  operation name can be a label in a finite set. In a call it still
  selects the operation. For example, a label `line` carries no effect,
  and `line("ready")` needs `Terminal`. The renderer, code generator
  and native checker use the same resolved member ID.
  Typed scalar constants may refer to
  an earlier constant with `->`. A finite case map or a statement
  `match subject: Domain` must cover each member exactly once. Inline sets
  may also describe a complete choice. On a repeated case, `axiomc check`
  and `compile` point to the offending row. At the closing brace they
  report the first missing case in declaration order. A subset skips
  excluded members. Product rows use argument order with the last
  component varying fastest and false before true. Typed union cases
  use a built-in type name or a one-based payload position. A result in `{true}` or `{false}`
  is checked on each return. That is not a proof over every input.
* An inline subset of a named finite set keeps the original ordinals.
  In [the workflow](../examples/workflow.axiom), `ship` can return
  `{shipped, waiting}` within `Result = {shipped, refused, waiting}`.
  The ordinal of `waiting` remains 2. Reordering labels names the same
  subset. A literal or constant must be a member. Other values can
  widen to a set containing the entire source set from the same owner.
  A match covers exactly the indicated labels. The first member must
  identify one owner. List element types remain invariant. Tuples of
  case labels, union payloads and the TypeScript generator do not yet
  support these subsets.
* A function with two to six named finite or Boolean arguments can give
  one row per combination, up to 62 combinations. See `ruleStep` in the
  [problem model](../skills/problem-model/model.axiom). The first tuple
  followed by `=>` selects this form if all its names are labels of their
  respective inputs. Use `(x, y) in (A, B) =>` to bind parameters even
  when their names coincide with labels. Every row must return. Separate
  rows with newlines or semicolons. The four source targets can
  generate these tables on named choices and Boolean arguments.
  The generated switch uses the declaration order of each set.
  Unqualified members and pure functions work across the four targets.
* A named or inline union such as `Answer = Receipt | Text | {declined}` stores
  one checked value and a case number. Up to eight distinct typed
  alternatives and a final set of named choices may appear, with at most
  62 cases altogether. The value must already have the exact alternative
  type. A `match` must handle every case, including a typed binding such
  as `receipt in Receipt`. No operation reveals the underlying index.
* `let` and `var` bind initialized locals. Only a `var` may be reassigned.
  A nonempty list can infer its element type, as in `var xs = [1]`.
  Use `var xs: List(Integer) = []` for an empty list. Reassigning `xs`
  preserves earlier copies.
  Branches, `pass`, returns, calls, `while`, inclusive `for i in a..b by step`
  and iteration over a local list are supported. Arguments are evaluated
  left to right. `and` and `or` short-circuit. A range step must be positive.
* Integer arithmetic traps on overflow. `quotient(a, b)` truncates toward
  zero. Remainder is Euclidean. Both reject zero divisors and the smallest
  signed word paired with −1. The operator `/` always returns a `Number`.
  Numbers use binary64 and reject nonfinite results. Mixed arithmetic
  promotes integers to binary64, which can lose precision above 2^53.
  Supported functions include `sqrt`, `abs`, `floor`, `round`, `ceil`, `min`
  and `max`. Rounding instructions on x86-64 require SSE4.1.
* `grid(width, height, initial)` creates a rectangular grid of `Integer`,
  `Number` or `Bool`. Both dimensions must be positive. Each read or write
  checks both zero-based indices independently. Writes require a `var`.
  Whole grids have value semantics. Copies consume space in a separate
  region until the [lifetime rules](#temporary-storage) release it.
  A direct cell read needs no copy.
  The native implementation runs `each` serially. For an outside grid it
  requires the loop index on a consistent axis for all writes. Outside scalar changes
  use a direct `min` or `max` fold. These checks do not prove that the
  iterations could run concurrently. The [heat solver](../examples/numerics.axiom)
  exercises grid boundaries, fractional division and convergence.
* `List(T)` may hold scalars, records, unions, lists or grids. Nested lists
  written as nested bracket literals need a declared type. A
  typed literal, such as `let xs: List(Text) = ["a", "b"]`, creates an
  immutable value in a bounded region. It can outlive its creator.
  An immutable list starting with a noninteger value infers the first
  element's type and checks the rest against it. An unannotated empty
  or integer list stays in the frame if it fits the remaining slots
  and has at most 31 elements. Passing it as a list value copies its
  elements and checks their domain. A longer integer literal uses
  the same allocation as `List(Integer)`. `count(xs)` gives its
  length and `xs(i)` selects a checked element. Concatenating two typed
  lists allocates a fresh list after checking the combined length.
* A record may nest records or hold typed lists. A field needs an explicit
  initializer or a checked scalar default. Fields are initialized in source
  order. Each leaf occupies one slot. Transporting a record across a call
  boundary copies up to 31 leaves into the same bounded region as lists.
  No reference to a frame-local aggregate can escape its frame.
  A `var` may be rebound to a whole record of the same type. Existing
  aliases retain their previous value. Fields cannot be assigned separately.
  A field called `from` and a choice called `pass` keep their declaration
  meanings in value positions. The statement `pass` is still a no-op.
* [Text sets](patterns.md#executable-checks) guard constants, arguments,
  local assignments, field values and returns. Try `compiler/text-sample.ax`.
  A `Json` can be passed as a `Snippet`. Programs can compare these values
  by tag and exact body, but cannot run the embedded code.
* `join(left, right)` joins two text values. As specified by the operator
  library, `+` is available only for lists and numbers. Equality compares the exact bytes,
  with no Unicode normalization. Each join publishes an immutable value.
  `count(text)` measures bytes. `byteAt(text, i)` reads a UTF-8 byte. String
  escapes follow JSON in double-quoted executable text. C++, Swift,
  Rust and TypeScript generators accept raw UTF-8 and equivalent
  Unicode escapes, including valid surrogate pairs. Each
  `\uXXXX` contributes one UTF-16 unit. A high unit followed by a
  low one encodes a single scalar, so `"\uD83D\uDC1D"` and `"🐝"`
  each contain four UTF-8 bytes. Reject zero and isolated units
  before emitting any program. Structural JSON retains isolated
  units for the editor. Tagged snippets keep their original spelling.
  In rendering templates spell multibyte characters directly.
  Text interning compares decoded bytes on every hash collision.
  No value is used as a format
  string or as assembler source. Text cannot be created from arbitrary bytes.
* The effect set must cover every direct and transitive call. `Terminal`
  covers `get(0)` (byte or −1 at EOF), `put`, `out`, `line`, `decimal` and
  `stop`. `Storage` covers `load` and `store`. `Process` covers `machine(0)`
  and `argumentByte(arg, offset)` (−2 for a missing argument, −1 past its
  end). `fileInput(arg)` requires Files, Process and Terminal. It reopens
  stdin read-only at a nonzero argument. A failed open or read exits 66.
  `workspaceInput(rootArg, offset, size)` also requires Storage. It
  takes the directory from a nonzero command argument and the relative
  path from consecutive storage cells holding single bytes. It returns 1
  after adopting a new stream and 0 on failure. A failed lookup leaves
  the previous stream unchanged. The host checks every component and
  opens only regular files for reading. A successful `fileInput` restores
  ordinary stdin access. The related operation
  `workspaceDirectory(rootArg, offset, size)` requires the same effects.
  It returns 1 after opening and closing a directory under the root,
  and 0 on failure. It leaves the current input stream untouched.
  Up to 58 additional effect declarations may constrain calls. Declaring an
  effect gives no extra access to the host. Open function signatures
  can be checked and a separate body may supply the implementation.
* The native compiler still lacks general partial models, unrestricted
  set algebra, arbitrary overlapping unions, external host bindings,
  general rendering and some workspace features.
  The structural tools read more forms than the compiler can execute.

## Safety boundary

There is no source-level pointer, address cast, manual allocation, deallocation,
foreign call, inline assembly or shared mutable reference. Cells are shared
by functions in a single program with the Storage effect. The program cannot
use those cells to reach its frames, command arguments or literals.
The runtime checks each subscript before scaling it. It verifies both the
literal table index and the byte offset. An invalid operation stops execution
with status 70. A source error returns 1 and a usage error returns 2.
Integer exit values from successful programs are interpreted by the OS.

| Resource | Bound |
| --- | --- |
| Compilation input | 1,939,996 bytes including comments and three separator bytes between units, packed five per word |
| Project input | Same compilation limit including settings, embedded imports and separators |
| Declaration blocks | 48 shared syntax levels, two signature IDs per block member, one ID per deferred `uses` edge. Spelling and declaration IDs share the limit of 8,191. |
| Static text | Up to 8,191 descriptors including character classes. Each pair uses one signature ID. Equivalent escapes reuse the same ordinal. |
| Project metadata | 6,500 import intervals, 10,000 binding slots and 32,749 lookup slots, subject to the structural index and name limits |
| Instructions | 384,000 triples at cells 400,000 through 1,551,999. Up to 62,324 control-flow labels. |
| Shared group | 1,024 files and 32,768 deferred import statements |
| Structural input | 1,939,996 bytes for outline, format and values, including explicit dependencies, quoted module keys and three separator bytes between inputs |
| Workspace inputs | 1,939,996 bytes including three separator bytes between files and any settings and library modules read |
| Workspace keys | 1,024 files, 26,808 path bytes in total, at most 4,095 per key |
| Executable pattern | 512 pattern scalars, 300 nodes, 256 graph states, 512 reachable sets and five temporary locals per check |
| Structural text pattern | 4,096 bytes, 2,048 pattern scalars, 512 input scalars, 700 nodes, 32 group levels, 1,158 pending frames and 200,000 steps per query |
| Tagged JSON and SVG | 64 nested containers. SVG bodies allow up to 65,536 bytes. |
| Filename pattern | 2,048 code points, 700 nodes, 32 nested groups, counts through 1,000, 512 basename scalars, 1,158 frames and 200,000 steps per query |
| Filename matching | 512 code points, 1,158 stack records and a 200,000-step budget per basename |
| Conversion | Input, three sentinels, output and prior workspace sources must fit together in 1,939,996 cells at each step. |
| Lines | 11 additional cells for the root and 11 per statement or block, 16 million sibling visits per conversion, 10,000 path levels |
| Indentation | 255 implicit levels and 9,710 explicit brackets |
| Custom notation | 39 signs and 3,801 distinct custom words |
| Executable set expressions | 6,250 immutable entries before verification, depth 48, expanded size 8,191 nodes per expression |
| Exact decimal set operations | Up to 18 fractional places when the required intermediate signed words fit |
| Structural set checks | 64 expression visits and up to 164 pending operations per membership query |
| Structural index | 6,061 fixed rows including file roots. Executable projects read top-level functions directly from packed source. They reuse implicit settings rows while keeping the original bytes and separate occurrence counters. Workspace reports may use eight remaining input cells per additional row, up to 12,006 distinct indexed names with their scopes. |
| Record declarations | 1,695 words shared across a compilation. Each field, template, word group or replacement descriptor uses three words. Checking a part temporarily uses one word per written field. Each named record uses two words per scalar leaf, up to 31 leaves. An alias shares the completed value. |
| Frame | 32 local slots including arguments, 48 bytes for counters and alignment, 64 operand slots |
| Call stack | [512 Axiom calls](frame-sample.ax) including main, assuming sufficient OS stack. Call 513 traps. |
| Lists, records and unions | 32,768 live handles and 1,032,191 payload words shared by all live allocations, including intermediate results |
| Nested lists | 128 distinct composite element types in one compilation group |
| Joined text | 32,768 values and 8 MiB total including length words and 8-byte alignment |
| Grids | 32,768 descriptors and 1,048,576 cells in the active region |
| SVG export | 256 nodes, 2,048 expanded nodes, depth 32, expression depth 24, 768 tokens per expression, 8,192 decoded bytes per path |
| Mutable store | 1,048,576 initially zero signed words by default. Opt in to 2,097,152 words at the entry. |
| Syntax recursion | 48 charged nested constructs |
| Rendering | 540,000 output bytes including the closing newline. For rows and generated bytes, 5 × rows + bytes ≤ 612,000. |
| Mapping plans | 4 × nodes + retained instruction pairs ≤ 7,870. Selection follows at most 48 template lookups. |
| Embedded shapes | At most 62 distinct icons. Packed SVG and the retained declaration rows share 48,512 words. |
| Formatting output | 2 MiB |

On native targets the verifier scans all emitted instructions, including
uncalled functions. A load, a store or a workspace operation requires
`AxCells`. A declaration alone reserves no cells. This affects the size
of the virtual zero-filled segment. Physical pages depend on actual
use. WebAssembly keeps its fixed memory layout.

Only the entry selects the larger store. Declare the named effect and
include it alongside `Storage` in the entry's contract.

```axiom
effect ExtendedStorage
main: Integer -> Integer ! {Storage, ExtendedStorage} = {
    n => {
        store(2097151, 42)
        return load(2097151)
    }
}
```

This example returns 42. Dropping `ExtendedStorage` leaves an 8 MiB
store and the write stops with status 70. Dropping `Storage` prevents
compilation of that write. The compiler recognizes the resolved effect
declaration, so renaming an unrelated import cannot widen the store.
All callees share the selected store. A declaration on a callee alone
cannot increase the allocation. Grid, text and list limits are unchanged.

The root supplied on the command line is trusted. Its final component
and each component opened below it reject symbolic links. This does not
isolate hard links or mounted filesystems. The lexical scope proof assumes
a successful component lookup opens a child of the current directory.

The structural reader stores one source byte and its token in the same
word. The low eight bits hold the byte being indexed. The next field
holds the position and token kind, a protected newline marker or zero.
The descriptor and byte together occupy the range 0 to 511,999,999,999.
A higher field records the original byte and UTF-16 widths consumed
by a replacement sign. A width of 2048 bytes or more uses one cell
after the sentinels. The scan sums both counts at each 4096-byte
checkpoint. Recording a bracket match preserves the byte, both widths
and all neighboring words.

Source starts at cell 1. Three zero cells after the last byte allow
lookahead without entering the path buffer at cell 1,940,000. During a
conversion the output grows from the end of those three cells. For the
lines form the temporary rows grow down from the exclusive boundary
1,939,997. The reader checks the space between them before each write.
The filename matcher uses its own bounded stack in space released by
the completed bracket scan.

The executable reader stores five bytes per cell at 1,552,000 through
1,939,999. It addresses source bytes from virtual position 1,024.
Cells 498 through 502 hold the five powers of 256. The scanner keeps
the current word until it is full or input stops. A unit beginning
partway through a word preserves the preceding bytes. A full window
of five identifier bytes uses one or two cells. The scanner reduces
the hash modulo 16,381 after each window and still compares every
byte on a hash hit. Vocabulary and structural reads stay bytewise.
A project retains its file and name tables above that archive. Two or
three source positions can share a word using radix 2,000,000. Their
largest possible packed triple is below the signed 64-bit limit.
During checking, unit metadata and labels occupy separate regions
below the pattern matcher. The compiler reuses instruction storage for
deferred imports before checking and rendered output after checking.

## Temporary storage

The native and WebAssembly list arenas use the same 8 MiB layout.
The first 32,769 unsigned 32-bit offsets count words from the payload
base at byte 131,080. Offset zero stays zero. Handle `h` owns the
half-open interval between offsets `h` and `h + 1`. Empty values
consume a handle and no payload. Restoring the handle count also
restores the first free word. [The boundary test](elf/lists.ax)
fills the last word, reads earlier values and tries one more allocation.

The compiler evaluates a literal left to right. Each construction
instruction consumes at most 31 operands. When two adjacent groups
have the same size the compiler joins them, like a carry in a binary
counter. It folds the remaining groups from the right. The number
of pending handles grows logarithmically. Joins still allocate and
copy. Repeatedly adding one item can exhaust the payload before all
handles have been used. The operand stack and other limits still apply.

The [example](lifetime-sample.ax) allocates a grid, a list and a string
inside a function returning an integer. Each of its 100,000 calls starts
with the same amount of available space. Compile from the repository root.

```sh
target/native/axiomc compile --project . compiler/lifetime-sample.ax > target/lifetime.s
cc target/lifetime.s -o target/lifetime
target/lifetime
```

The program prints `first reading` and `10000800000`. The caller's grid,
list and text remain live while the callee reuses the later space.

[lifetime.ax](lifetime.ax) chooses the return policy from the checked
function signature. The program evaluates arguments first. At entry
to a function returning an integer, numeric set, number, Boolean,
finite choice, Json or Snippet, the code saves the allocation counts of
the pools the program uses. These are one block count for immutable
values, two counters for grid descriptors and cells, and two for joined
text descriptors and bytes. The frame reserves 304 bytes before pushing
operands. The last 48 bytes hold the five words and alignment padding.

On each normal scalar return the saved counters replace the current ones.
No active aggregate can point into the expired suffix. Preexisting
aggregates are immutable, grid cells and Storage cells cannot contain
handles, and the result carries no runtime reference. Text including
pattern-constrained text, lists, grids, records and unions conservatively
keep all their allocations. An enclosing scalar call can release them.
Returning to the caller preserves earlier writes to Storage and output.
The implementation reuses memory without erasing it. Each allocation
initializes all readable entries before publishing the new handle.

Arguments belong to the caller. For a loop, the compiler inspects the
test and body, including nested branches, while it still knows the
types of the enclosing locals. If the loop can allocate and no assignment
can put a new handle in an enclosing variable, Axiom saves the active
counts before entering. Each back edge and normal exit restores them.
Range bounds and the sequence being traversed are evaluated before the
save. Earlier grids keep their writes. A return from inside the loop
uses the function's policy, so a returned text or object stays live.

A single possible assignment of a reference to an outer variable keeps
all pools for that loop. Even if the branch is never taken, repeated
allocations can then exhaust the available space. See the [escape and
nesting tests](elf/loop.ax). The runtime has no general garbage collector.

[The loop example](lifetime-loop.ax) uses 33 grid cells per iteration.
Inputs `1` and `2` run 31,775 and 31,776 iterations, straddling the
capacity without reuse. Both succeed. Inputs `3` and `4` each print
`5000250000` after 100,000 iterations, using separate integer calls
and a single call respectively. The [heap model](../proofs/Axiom/NativeIterations.lean)
compares both allocation sequences. The [loop proof](../proofs/Axiom/NativeLoopRegions.lean)
assumes correctly typed writes and checks which references survive.

Programs using typed lists, unions or transported records get a separate
8 MiB zero-filled section. The runtime publishes a new list only after every element has been initialized.
It checks a handle against the published count and each index against its
list's length. No program operation writes an existing list. Repeated
construction can exhaust this bounded region even if the earlier values
are no longer reachable. Exhaustion traps before a write.

## Check returned values against assembly

The `signatures` command takes the same inputs and targets as `compile`.
Use the same source snapshot and flags for both commands. Each command
checks the whole program before writing its output.

```sh
target/native/axiomc compile --target aarch64-linux compiler/lifetime-sample.ax > target/temp.s
target/native/axiomc signatures --target aarch64-linux compiler/lifetime-sample.ax > target/temp.sig
(cd proofs && lake build && lake env lean --run CheckSignatures.lean aarch64-linux ../target/temp.s ../target/temp.sig)
```

The [Axiom projection](signatures.ax) reads verified definitions and
return counts. It does not consult the emitter's cleanup decision.
The [Lean checker](../proofs/CheckSignatures.lean) independently computes
which calls can release their temporary storage. It matches the function
order, labels, argument copies, allocation flags and every recognized
return sequence against those records. The two commands rely on the
same checked input and the reported signatures. The comparison cannot
detect an error shared by the compiler and its type information.

To also check direct local accesses, run

```sh
(cd proofs && lake env lean --run CheckFrameAccess.lean aarch64-linux ../target/temp.s ../target/temp.sig)
```

Each recognized direct local load or store must address a slot from
0 through 31. The Lean model connects these instructions to the saved
allocation counts and caller memory across nested calls. This assumes
the compiler's assembly dialect, correct control flow, no hidden aliases
and the operand and call bounds described in the [proof guide](../proofs/README.md).

## Diagnostic snapshots

```sh
target/native/axiomc check --json . examples/multi-file/web.plan.axiom
node compiler/test-diagnostics.mjs target/native/axiomc target/debug/axiom target/portable/axiomc.wasm target
node compiler/compare-workspace.mjs target/native/axiomc target/debug/axiom --diagnostics --together --require-parity
target/native/axiomc gen compiler/diagnostic-policy.ax --to rust > target/diagnostic_policy.rs
cmp target/diagnostic_policy.rs crates/axiom-core/src/diagnostic_policy.rs
```

The JSON query takes a root and one or more relative entry paths. It
uses the workspace graph and reports lexical problems even when editing
an unfinished group, comment or string. A damaged delimiter cannot
close a scope. Executable project compilation keeps its strict reader.
A real directory must exist before a parent step can cancel it.
The older `workspace --json` command retains its structural diagnostics
and messages. Plain `check` checks executable contracts and bodies.

The portable equivalent is `compiler.check(files, entries)` on a
`createAxiom` instance. `complete` describes the traversal. Even a
completed traversal can require further analysis. The editor adapter
accepts the whole report only if `requiresAnalysis` is false, every
position is in the original text and no read failed. An empty answer
then clears prior findings. It asks the existing core for the original
snapshot on unsupported constructs. Function contracts with path inputs,
a single result path and named effects are checked after indexing. Inputs
may form a tuple. An absent effect row reports `missing-effects`, while
`! {}` specifies a pure function. Calls with direct arguments use the
declaration scope for membership. A repeated assignment supplies no
implicit argument names. The same resolver checks named and anonymous
instances, including simple event assignments. Field names come from
the unique instance type. A method alone never closes the list of
fields. The first local parent at a given path groups duplicate writes
but cannot make an ambiguous handler unique. The diagnostic lookup
starts only after the last structural file index is complete. Implicit
filename settings always use their private snapshot.

The compiler indexes its embedded library to resolve a UI type or
state without inspecting renderer bodies as user input. This does not
exempt a project file called `ui.axiom`. Calls may include a regex
argument when its flat ASCII body has at most 128 bytes and uses no
escapes, groups or counted repetitions. A failed parse or an undecided
typed query leaves the decision to full analysis. The wider
[text pattern profile](patterns.md) still applies to native programs.
Nested calls, other foreign literals, settings, folder continuations,
profiles, complex constraints, targets and executable bodies are
among the remaining cases. Navigation and drawing still need the full
editor model. A successful structural check is no proof of a function.

The fourth argument to `createEditor(compile).diagnose(sources, folder,
entry, directories)` is an optional list of file URIs for known
directories. Each must be below the same root. A directory is neither
a document nor a source of names. The parent of each supplied file
already exists. Without evidence for a directory before `..` the
reader declines the snapshot. No host file is opened to fill this gap.

[The declaration rules](diagnostic-policy.ax) select fields and supply wording for
conflicts, ambiguous groups, missing fields, missing effects and direct value errors.
A slot keeps the first local declaration, replacing an earlier import
representative. The low bit at slot + 3 records a draft. The remaining
bits record the result of comparing each later literal to the first.
A single unknown makes the group ambiguous. A conflict requires only
known literals with at least one distinct pair. Each local member
receives its own original position. The first declaration remains
available in constant time once its key is located.

## Editor buffers

The extension's standalone token API and documentation completion and
the web editor's import discovery use the [Axiom reader](editor-input.ax). Both editors use the diagnostic snapshot for supported input.
The compiler also accepts these queries at the command line.

```sh
printf '%s' 'See $Model.name and `$Example`' | target/native/axiomc docrefs
target/native/axiomc imports examples/multi-file/web.plan.axiom
printf '%s' '// @axiom implements "./app.ax#App.save"' | target/native/axiomc anchors
AXIOMC_SEED=target/portable/axiomc.wasm npm run build:readers
npm run build
node --test test/readers.test.mjs
```

`docrefs` returns `references` with paths and UTF-16 offsets relative
to the input. The extension adds the document offset. `imports` returns
`imports` in source order. It keeps relative prefixes and duplicates
and never opens a dependency. As with `tokens`, input may be stdin, a
file or `-`. The web adapter keeps Markdown and JSX opaque. The reader
skips drafts and local declarations, reuses the workspace import grammar
and records the limit of each complete statement in the second byte of
its keyword. The byte itself stays unchanged. Only a second pass lists
paths. Open groups cannot expose a valid prefix. Editor recovery skips
matched pairs, even if an unrelated bracket is missing.

The `anchors` query reads explicit implementation comments and returns
the original UTF-16 spans, decoded targets and declaration paths. The
[shared scanner](source-scanner.ax) reads a comment once per text
revision. The extension resolves all names in the current snapshot
and uses the [same decisions](../src/implementation-policy.axiom)
as the CLI. Unknown versions of a buffer, unsupported escapes and
resource limits can still require the full core.

The [document reader](document.ax) is the first parser used by both
editors. It reads one in-memory source without opening its imports.
Run `axiomc document file.ax` for the raw report or call
`editor.parseDocument({ uri, text, group }, settings)` in the portable
API. `axiomc builtins` prints the native reader's built-in names.

The report has tokens, comment spans and ordered pairs of a collection
name and an item. Declarations link to annotation and value tokens by
their unique UTF-16 start offsets. The host attaches the source identity
and substitutes the original tokens. Regions store the enclosing path
and the interval inside each pair of braces. A separate function body
has a local path starting with the position of the function. Imported
names, aliases, list boundaries and prefix paths remain editable. The
adapter keeps Markdown, MDX and JSX opaque. Drafts have no items.

Only a successful report with `complete: true` can enter an editor.
A reader limit, unsupported construct, invalid tag, unclosed delimiter,
escaped import path or a raw NUL or lone UTF-16 unit declines the
whole request. Settings with no declaration called `notation` or
`signs` can use the default reader. Changing the settings text
invalidates that decision. Custom notation, recovery beyond this
subset, strict verification and retained workspace analysis still
use the full core. The extension loads its Rust module on first use.
Both readers now use [the same traversal](document-walk.ax). The
native adapter advances byte offsets. The full core advances indices
in a token slice through the generated Rust module. A block inherits
the local comma rules of its enclosing function. Popping the block
restores the parent context. The core reports a region deeper than
128 and skips its contents. The native adapter declines that document.

After `npm run build`, compare the two adapters on every tracked source
with `node compiler/test-documents.mjs target/axiom-readers/axiomc.wasm`.
For an independent comparison, save `out/web/axiom_core.wasm` from
a build before the migration. Run
`node compiler/test-document-walk.mjs /path/to/old/axiom_core.wasm`.
It checks both parsing modes, every prefix of selected edits, recovery
at the nesting limit and the full repository.

[Lean](../proofs/Axiom/NativeDocument.lean) checks offsets and parent
links under fresh allocation and valid input boundaries. The
[loop proof](../proofs/Axiom/NativeDocumentWalk.lean) bounds calls to
a returning step and checks inherited local flags and scratch space.
These results assume the adapter operations return. They leave the
meaning of the individual statements and the host code to tests.

The build embeds a single Axiom-generated module in each adapter.
Pass a trusted portable or native seed to rebuild the readers from
source. The default build verifies the bundled seed and keys the cache
in `target/axiom-readers` by seed, host, units and output digest.
An explicit compiler bypasses the cache. The extension includes only
the rebuilt reader. Every new build must reproduce its module byte for byte.
The isolated test runs the shipped entry points without the Rust
WebAssembly file. It also tests standalone tokenisation without the bridge.

For tokens and references the transport replaces each lone UTF-16
unit and zero with a single U+FFFD. The adapter restores token text
from the original buffer. Import discovery falls back to the full core
on such raw input. All three adapters retain that fallback at reader
capacity limits of 1,939,996 UTF-8 bytes, 10,000 open brackets,
4,095 bytes per path or 64 MiB of output where applicable. An empty
answer is a successful query. Other failures surface to the caller.
Full document analysis, conversion and previews still use Rust.

## Direct Linux executables

On x86-64 or ARM64 Linux with glibc, build the project from a fresh
checkout with Node and Bash. The first command starts from the bundled
Axiom module. Each following generation runs the preceding ELF. The
script compares three complete images before installing the result.

```sh
cpu="$(uname -m)-linux-elf"
AXIOM_TARGET="$cpu" compiler/build-project.sh target/direct
c=target/direct/axiomc
"$c" compile --target "$cpu" --project compiler statements.ax > target/direct/again &&
    cmp "$c" target/direct/again
AXIOM_TARGET="$cpu" AXIOMC_SEED="$c" compiler/build-project.sh target/next
cmp "$c" target/next/axiomc
```

The second build needs neither Node nor a host assembler or linker. Use
an executable seed that already supports the requested target. To cross
compile, use either target from any native compiler. Running a cross build
through `build-project.sh` also requires setting `AXIOM_RUNNER` to a
program that accepts the executable path and its arguments.

```sh
"$c" compile --target aarch64-linux-elf compiler/rounding.ax > target/direct/arm &&
    chmod +x target/direct/arm
"$c" compile --target x86_64-linux-elf compiler/rounding.ax > target/direct/intel &&
    chmod +x target/direct/intel
```

Each image uses the target's GNU dynamic loader and `libc.so.6`.
The interpreter paths are `/lib/ld-linux-aarch64.so.1` and
`/lib64/ld-linux-x86-64.so.2`. A system with a different library layout
can run the image with the matching loader and library search path.
The x86-64 rounding operations require SSE4.1. Decimal constants reach
`strtod` as checked digit strings in the initial C locale. The same finite
result guard follows conversion and arithmetic.

[The writer](linux-image.ax) separates constants, executable code and
writable data. The loader resolves all imports before the first
instruction and can seal the import table read-only. Program cells,
immutable list storage, grids and joined texts are allocated only for
programs using them. [The symbol table](linux-symbols.ax) describes
function IDs and allocation boundaries without storing source identifiers.
[The relocation pass](linux-fixups.ax) checks the destination and range
before writing any output. The operating system and C library remain
outside the [Lean checks](../proofs/README.md#direct-linux-images).
For the self-hosted compiler, [the Axiom layout replay](elf/offsets.ax)
measures each verified operation without reading executable bytes.
[The branch audit](test-branches.sh) checks the targets of explicit
conditional jumps, unconditional jumps and calls in both images.

### Regenerating the instruction fragments

The assembly selectors supply the fixed bytes of each instruction.
[templates.ax](elf/templates.ax) calls the same functions as the assembly
backend. Clang assembles the two sets of fragments during maintenance.
[pack.ax](elf/pack.ax) reads their ELF objects and writes the code bytes,
symbol definitions and patch positions into [linux-code.ax](linux-code.ax).
The packer groups literals into runs of up to 128 bytes. It replaces
repeated sequences of 4 to 131 bytes with a length and a two-byte
backward distance. It checks each candidate against the original bytes.
Each architecture has its own unpadded Base64 stream. The reader checks
the alphabet, the 48,000-digit limit and the final padding bits. It
expands each run directly into the 36,000-cell table, rejecting incomplete
runs, out-of-range writes and references outside the decoded prefix. The regeneration
script uses an empty replacement for that generated file.

```sh
compiler/elf/generate.sh "$c" target > target/linux-code.ax &&
    cmp target/linux-code.ax compiler/linux-code.ax
compiler/test-elf.sh "$c" x86_64 target
```

Set `CC` to the host compiler driver and `CLANG` to a Clang with both
Linux backends. The table was reproduced with LLVM 21.1.8 and Apple
Clang 21.0.0. Use `aarch64` for the second test on ARM64. The test compares
stdout, stderr and status with the host assembly path. It exercises
numeric conversion, storage bounds, invalid indices, file transitions
and repeated allocation. A target-independent build of an existing
program reads only the included table.

[conformance.ax](conformance.ax) supplies 54 cases for 12 Axiom programs.
Each case specifies the input byte or empty input, exit status and exact
output. The ELF and WebAssembly tests run the same cases. For example,
[names-sample.ax](names-sample.ax) checks the order of all file sections
for three languages and every subset of four helpers. The storage cases
run twice to detect state carried from a previous invocation.

When cross-compiling, set AXIOM_RUNNER to the command that runs a
direct ELF image. Set AXIOM_REFERENCE_RUNNER if the executable linked
from assembly also needs a runner. Use absolute paths for both commands.

## WebAssembly

The same Axiom source emits a binary WebAssembly module. It reads
unsaved files through [a small host](wasm-host.mjs) with no filesystem
or network access. A new instance gets fresh memory for each call.
The regular editor and CLI still depend on the older Rust core.

Run `node compiler/build-portable.mjs` to build `out/portable` with the
bundled seed. Use `compiler/build.sh --wasm-seed target/portable` for
the module alone in `target/portable/seed.wasm`.

To build the module directly, use `axiomc compile --target wasm32
--project compiler statements.ax`. To build a portable directory and
compare it with a native seed, run the first command below. The second
command repeats the build using only that module, Node, the adapter
and the Axiom sources. No package installation is needed.

```sh
node compiler/build-portable.mjs target/native/axiomc target/portable
node compiler/build-portable.mjs target/portable/axiomc.wasm target/again
cmp target/portable/axiomc.wasm target/again/axiomc.wasm
node compiler/test-wasm.mjs target/native/axiomc
```

The build checks the module fixed point and all four assembly outputs
before writing the result. With a native seed it compares each output
to the native compiler as well. Use a trusted seed in a different
directory from the output. The seed, host, engine and system tools
remain trust assumptions. A different seed can have a different
default target. Specify an assembly target explicitly.

For a browser, serve both files in `target/portable` together. In an
ES module on that origin, a request can supply a set of current texts.

```js
import { createAxiom } from "./wasm-host.mjs";
const compiler = await createAxiom(await (await fetch("./axiomc.wasm")).arrayBuffer());
const buffers = new Map([
    ["app.ax", 'import { T } from "./types.ax"\nuses T\n'],
    ["types.ax", "T\n"]
]);
const result = compiler.workspace(buffers, ["app.ax"], "definitions");
if (result.complete) console.log(result.items);
buffers.set("types.ax", "Other\n");
console.log(compiler.workspace(buffers, ["app.ax"]).findings);
```

The other workspace modes are `json` (default) and `declarations`.
The response retains the command's exit status, including 66 when a
requested entry is absent. Only a complete report is usable. A converted
position refers to the converted source. The adapter accepts Unicode
scalar strings or byte arrays. It rejects lone surrogate code units.
Pass only relative paths under the virtual root `.`. A null file value
declares an empty directory. A file also declares its parent directories.
A failed lookup or directory probe preserves the current input. The
host limits output to 64 MiB. The calls are synchronous after loading
the module. A browser can run them in a worker.

`compiler.compile(buffers, "main.ax", "arm64-macos")` returns assembly
bytes. Omitting the last argument returns WebAssembly bytes. No result
is executed. `compiler.command(args, buffers, stdin)` exposes the byte
stream. Its result carries `status` and `output`. The tests execute
only the compiler and trusted programs. They compare both rebuilds and
an edit that changes compiler behavior. For a real browser run

```sh
node compiler/test-wasm-browser.mjs chromium target/portable/axiomc.wasm target
```

The portable compiler uses target 18 and emits WebAssembly by default.
Its generated modules support the closed executable instructions,
including checked signed arithmetic, binary64, lists, text joins, grids,
records, storage and the compiler's host operations. Open calls still
need an implementation before emission. The host receives no memory
or new numeric primitives.

[The decimal reader](wasm-binary.ax) rounds a ratio of integers to the
nearest binary64 with ties to even. It keeps 800 significant decimal
digits and whether a later digit was nonzero. A rounding midpoint has
at most 54 binary significand bits and a denominator no larger than
2^1075. Multiplying that significand by 5^1075 gives at most 768
decimal digits. An integer midpoint needs at most 309. A longer tail
can break a tie but cannot move across an unrecorded midpoint.
The [numeric emitter](wasm-number.ax) uses word locals between
operations and checks the exponent before returning a result.

[Decimal output](portable/decimal.ax) is an ordinary Axiom function
over the bits of a finite value. It produces 17 significant digits
with trailing zeros removed. [The packer](portable/pack.ax) transcribes
its verified instruction trace into [a generated module](wasm-format.ax).
The Wasm emitter lowers that trace only when a program prints a Number.
The helper has a private scratch page. Its reads and writes cannot
select user storage. To regenerate, use a native compiler built for
the local system, from the repository root.

```sh
c=target/native/axiomc
"$c" compile compiler/portable/pack.ax > target/pack.s
cc target/pack.s -o target/pack
"$c" flow compiler/portable/decimal.ax | target/pack > target/wasm-format.ax
cmp target/wasm-format.ax compiler/wasm-format.ax
```

The seed also regenerates this unit without a native toolchain in
[test-unicode.sh](test-unicode.sh).

Compilation uses the same verified instruction stream as assembly.
[Structured branches](wasm-control.ax) carry values in locals according
to the accepted stack heights. A forward branch leaves nested blocks.
A jump to the current or an earlier label revisits the enclosing loop.
It sets the selector exactly when the depth equals the number of
remaining blocks. A forward jump ignores the previous selector.
The selector is local 101. Each active allocation scope uses five more
private locals. Sibling loops reuse those slots. The native equivalent
uses 48 aligned stack bytes per active scope, at most 48 scopes.
The [binary writer](wasm.ax) measures the sections before emitting them.
[Runtime helpers](wasm-runtime.ax) check indices before narrowing them.
Only `main` is exported. The fixed memory sums the regions used
anywhere in the verified program, including unused functions.

| Region | Pages of 65,536 bytes |
| --- | ---: |
| Cells | 0, 128 or 256 |
| Lists, records and unions | 0 or 128 |
| Literal table and bytes | Rounded up, at most 32 |
| Grid descriptors and words | 0 or 144 |
| Joined text offsets and payloads | 0 or 130 |
| Number formatting | 0 or 1 |

The [collection helpers](wasm-pools.ax) check both input handles and
the allocation size before copying into unpublished space. A scalar
return restores all active cursors. Returning a handle retains the
new allocations. The page count bounds linear memory only. It
excludes the JavaScript host, compiled code and execution stack. The [Lean model](../proofs/Axiom/NativeWebAssembly.lean)
covers a subset of these steps. It assumes correct opcodes, label order
and host behavior. See the [instruction index](https://webassembly.github.io/spec/core/appendix/index-instructions.html)
and [module format](https://webassembly.github.io/spec/core/binary/modules.html).

## Instruction verification

Check the native compiler itself from a repository build with Lean 4.

```sh
target/native/axiomc flow --project . compiler/statements.ax > target/compiler.flow
(cd proofs && lake build && lake env lean --run CheckFlow.lean ../target/compiler.flow)
```

`flow` exports the original arguments alongside each opcode, function
owner, stack depth and initialized-slot mask. Label argument two is
zero for an ordinary label, two plus the local count at a loop save
and one at its matching exit. Both labels are inside the saved scope.
Only fallthrough can enter or leave it. Lean independently checks
successors, including both conditional arms and loop edges. The result
covers instructions reachable in this model. Connecting the triples
to every machine operation is still open.

[verify.ax](verify.ax) independently walks the instruction stream. It rejects
stack underflow, mismatched join heights, reads without definite initialization,
cross-function jumps, missing labels, invalid call widths, unbalanced returns,
malformed literal tables and missing effects. A new loop edge must preserve
the initialized slots the header relies on. A trap leaves earlier writes
visible. It cannot roll back I/O. Memory safety is separate from termination,
isolation between functions sharing Storage, and protection against a faulty
assembler, OS or C library. Running an executable is not sandboxed.

[The Axiom model](model.axiom) states the obligations. See the
[Lean inventory](../proofs/Axiom.lean) and [proof boundary](../proofs/README.md)
for what has been proved about the models and where the trusted boundary lies.

## Checked inputs and finite probabilities

[The reliability examples](../docs/reliability.md#native-axiom-examples)
include a nine-byte reader and a replay of all eight bit positions at
three points in a rounding calculation. The library is opt-in. Bounds
on program memory apply independently of that library.

`axiomc values compiler/probability.axiom` checks a finite distribution.
The workspace command checks those same tables in its reachable files.
Each table borrows the two retired path buffers after loading all files.
The name index has 8,191 slots, separately from the ordinary declaration
limit. An overfull table fails. Duplicate and missing names, bad rows,
out-of-range values and a total different from one give a diagnostic.

## Editor calculations

`test-editor.sh` compiles the original `panels.axiom`, `flow-layout.axiom`,
`flow-view.axiom` and `tree.axiom` files from `web/src` both as a shared
group and as a project with a small Axiom entry. It exercises panel sizing, positions in a graph
with a back edge, caret selection, edits to reply history, zoom and the
file tree. The browser and the installed editor remain unchanged.

## Reproduce the checks

Run the tests in the repository checkout with the pinned Lean version.
The tests use a task-owned directory on disk and leave their inputs there
for reproduction. Select the actual host target when invoking an individual
test script. The numeric selectors match the stream interface above.

```sh
mkdir -p target/native-tests
compiler/test-native.sh target/native target/native-tests
npm run proofs
```

All six Axiom calculation modules under `web/src` compile unchanged.
Both editors also use [one cursor mapping](../src/notation-map.axiom).
The scanner advances through ordered replacements and the untouched
gaps between them, counting logical UTF-16 units once. The editor
checks cover forward and reverse positions, layout, selection, zoom,
placement, tab changes and simulated decisions. The tab and simulation files have different
meanings for `open`, so the test loads them in separate file scopes
with `--project`. These checks run the logic without opening an editor.

To check template rendering and the output boundary run
`compiler/test-render.sh target/native/axiomc target/native-tests`.
The same two arguments work with `test-components.sh` for the complete
gallery and smaller mapping cases, `test-words.sh` for the five original
setup screens and `test-flow.sh` for the verifier trace.
For standalone SVG and multi-file icon checks run
`compiler/test-svg.sh target/native/axiomc target/native-tests`.
For the difference report run
`compiler/test-deltas.sh target/native/axiomc target/native-tests`.
For the instance and state checks run
`compiler/test-instances.sh target/native/axiomc target/native-tests`.

For files with imports, patterns, decimals and templates beyond byte
one million, run
`compiler/test-long-offsets.sh target/native/axiomc target/native-tests`.
The compiler, assembler and runner must target the same platform.
For just the structural capacity checks, run
`compiler/test-structural-room.sh target/native/axiomc target/native-tests`.
The fixtures exercise the last available byte and the first rejected
byte for source files, dependency keys, workspace imports, conversion
rows and converted executable input.

For a cross test set `CC` to a target compiler driver and `AXIOM_RUNNER` to an
executable such as `qemu-aarch64`. Run `compiler/test.sh`, `test-contracts.sh`,
`test-lists.sh`, `test-wide.sh`, `test-records.sh`, `test-sequences.sh`, `test-join.sh`,
`test-gen.sh`, `test-record-values.sh`, `test-text.sh`, `test-text-contracts.sh`,
`test-tagged.sh`, `test-open.sh`, `test-scopes.sh`, `test-languages.sh`,
`test-inline-unions.sh`, `test-choices.sh`, `test-choice-subsets.sh`,
`test-imports.sh`, `test-role.sh`, `test-pictures.sh`, `test-target-states.sh`, `test-model.sh`,
`test-lifetime.sh`, `test-float.sh`,
`test-grid.sh`, `test-solver.sh`, `test-units.sh`, `test-unions.sh`, `test-set-code.sh`, `test-fractions.sh`,
`test-editor.sh`, `test-project.sh`, `test-named-records.sh`, `test-reliability.sh` and `test-workspace-io.sh` with the compiler path,
target selector and scratch directory. The bootstrap test changes a diagnostic
in the compiler source, compiles that variant, uses it to compile a fresh
program and then reconstructs the original assembly.
