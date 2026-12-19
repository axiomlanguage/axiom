# Generate a Swift-compatible binary from Axiom

[domains.ax](domains.ax) defines two predicates on a signed 64-bit
index. They accept the indices of the standard and extended Axiom
stores, with 1,048,576 and 2,097,152 cells. [macho.ax](macho.ax) writes
the symbols `AxRange.standard` and `AxRange.extended` as a relocatable
Mach-O object for macOS. The object can be linked into a program.
[swift.ax](swift.ax) is an independent reference rendering and
[client.ax](client.ax) emits boundary tests from the signed predicate.

The [versioned profile](profile.ax) covers Swift 6 mode in Apple Swift
6.4.2, SDK 27.2 and macOS 13.0 deployment. It covers just these two
exports with the Swift signature `(Int64) -> Bool`. Swift runtime types,
other conventions, debug information, reflection and a complete Swift
module interface remain outside this target. Code sections and symbol
addresses within the section must agree. Object metadata can differ.

## Build the object

Run from the repository root on a Mac with Xcode. Set `AXIOMC` to a
working native compiler. Use a new directory for each run.

```bash
set -euo pipefail
d=$(mktemp -d)
echo "$d"
for tool in macho live swift client
do
    "$AXIOMC" compile --project . "compiler/targets/$tool.ax" > "$d/$tool.s"
    cc "$d/$tool.s" -o "$d/$tool"
done
"$d/live" > "$d/current.sh"
bash "$d/current.sh" > "$d/current.o"
lipo -info "$d/current.o"
```

Building the tools above uses the assembler and linker. The resulting
`macho` program writes a complete universal object directly from the
model, without starting an assembler, Swift compiler or linker. The
generated launcher reads the latest entry marked `xcode_release` from
[Swift.org](https://www.swift.org/api/v1/install/releases.json), the SDK
version from Xcode and both compiler tags from `swiftc -print-target-info`.
The emitter checks the two profiles before its first byte. An unknown
version or triple gives status 2. A failed lookup stops the launcher.
The caller must check the status before using the output.

## Compare with Swift and call both functions

Keep the same shell and directory. Both Swift files below are disposable.
The compiler supplies the module interface to a separate client. The
client links to exactly one implementation at a time. Running the Intel
programs on Apple Silicon requires Rosetta.

```bash
"$d/swift" > "$d/Generated.swift"
"$d/client" > "$d/Client.swift"
sdk=$(xcrun --sdk macosx --show-sdk-version)
for a in arm64 x86_64
do
    dir="$d/$a"
    mkdir "$dir"
    t="$a-apple-macosx13.0"
    lipo "$d/current.o" -thin "$a" -output "$dir/direct.o"
    xcrun swiftc -swift-version 6 -O -target "$t" -module-name AxRange -parse-as-library \
        -emit-module -emit-module-path "$dir/AxRange.swiftmodule" \
        -emit-object "$d/Generated.swift" -o "$dir/reference.o"
    xcrun swiftc -swift-version 6 -target "$t" -I "$dir" \
        -emit-object "$d/Client.swift" -o "$dir/caller.o"
    for impl in reference direct
    do
        xcrun swiftc -target "$t" "$dir/caller.o" "$dir/$impl.o" -o "$dir/test-$impl"
        "$dir/test-$impl"
    done
    xcrun swiftc -target "$t" "$dir/caller.o" "$d/current.o" -o "$dir/test-universal"
    "$dir/test-universal"
    ld -arch "$a" -dylib -platform_version macos 13.0 "$sdk" \
        -syslibroot "$(xcrun --sdk macosx --show-sdk-path)" -lSystem \
        -o "$dir/libAxRange.dylib" "$dir/direct.o"
done
```

## Check the bytes with Lean 4

The artifact check is separate from the ordinary theorem build. For a
different machine, copy the generated folder with both architecture
subdirectories and set `d` to its absolute path on that machine.

```bash
cd proofs
lake build
AXIOM_DARWIN="$d" lake env lean -DwarningAsError=true CheckDarwin.lean
```

[CheckDarwin.lean](../../proofs/CheckDarwin.lean) reads the restricted
Axiom declarations and the exported symbols of each separate object,
the Swift compiler's object, the dynamic library, the linked client,
the universal object and the client linked to it. It requires all six
bodies for each function and architecture. It checks both agreement and
the decoded comparison against the signed source model. Altering the
same immediate in every copy must still fail.

The [instruction model](../../proofs/Axiom/NativeDarwin.lean) accounts
for carry and borrow, Boolean return values and stack restoration. It
connects accepted indices to the bounds for all eight bytes of a cell.
The predicates themselves never dereference a pointer. The two input
readers, the ABI, stack space, loading and the interpretation of the ISA
remain assumptions. This is translation validation of the emitted
functions. A general theorem about the full compiler remains open.

## Regenerate the gallery functions

[gallery.ax](gallery.ax) is a separate compact Axiom program. Its
output is Swift source. Regenerate it from the repository root with

```sh
"$AXIOMC" gen compiler/targets/gallery.ax --to swift --from compact > target/Gallery.swift
```

Replace only the body of `galleryRules` in
[swiftui.axiom](../../lib/swiftui.axiom), indenting nonempty lines
by eight spaces. Regenerate the embedded library with the procedure
in [the compiler guide](../README.md). Run
`compiler/test-library.sh "$AXIOMC" target` to check both copies and
exercise the native program at the signed limits.

## Change the profile

A standalone Swift release and an Xcode release can differ. The live
check tracks only the latter. To qualify a new version, update the
[profile](profile.ax), its SDK encoding and any affected lowering, then
repeat the comparison, client and Lean checks. A new compiler can
produce different, equally valid code. Extend the decoder and proofs
before accepting a different instruction sequence.

Reproducing the pinned object offline with recorded inputs makes no
claim about the latest release. From the build directory run

```bash
./macho x86_64-apple-macosx13.0 swiftlang-6.4.2.1.9 27.2 6.4.2 \
        arm64-apple-macosx13.0 swiftlang-6.4.2.1.9 27.2 6.4.2 > replay.o
cmp current.o replay.o
```

The three parts of the binary format are the
[Mach-O load commands](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h),
the symbol table and the universal directory. The checked calling
convention is a small part of the
[Swift ABI](https://github.com/swiftlang/swift/blob/main/docs/ABI/CallingConvention.rst).
