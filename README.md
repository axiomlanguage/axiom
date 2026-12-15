# Axiom

The Axiom compiler can compile its own source. Use `axiomc` to check programs,
inspect their structure and generate native code or WebAssembly.

## Build the compiler

Run these commands from the repository root in Bash. You need Node.js with
WebAssembly support and a system C compiler named `cc`. The build uses the
bundled WebAssembly compiler to start and compares three assembly outputs.

```bash
build=$(mktemp -d)
compiler/build.sh "$build/native"
compiler="$build/native/axiomc"
"$compiler" --help
"$compiler" compile --list
```

Check the compiler directly from its entry point. The compiler follows
imports within the source directory.

```bash
"$compiler" check --project compiler statements.ax
```

## Reproduce the WebAssembly seed

The bootstrap loader checks [the SHA-256 digest](compiler/seed.sha256) before
loading the bundled seed. Compare a fresh build against that seed.

```bash
compiler/build.sh --wasm-seed "$build/wasm"
cmp compiler/seed.wasm "$build/wasm/seed.wasm"
```

## Inspect the standard library

The compiler embeds all 15 modules in [lib](lib). Use `library` to read a module
without a local copy of its source. For example, print the UI declarations
and compare the embedded SwiftUI module with the source file.

```bash
"$compiler" library axiom:ui
"$compiler" library axiom:swiftui | cmp - lib/swiftui.axiom
```

## Scope

The Rust workspace and editor are incomplete. Use the build commands above
for this snapshot.

Axiom is available under the [MIT license](LICENSE). The generated Unicode
tables use data covered by the [Unicode license](compiler/LICENSE-UNICODE).
