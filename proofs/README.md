# Proofs about Axiom

A Lean 4 project. Small models state the laws of Axiom and its native
compiler. Lean checks their proofs. See
[docs/sketch/65-lean.axiom](../docs/sketch/65-lean.axiom).

```sh
lake build        # in this folder; or `npm run proofs` at the root
```

Lean is the version `lean-toolchain` names. With nix: `nix shell
nixpkgs#lean4`. The project takes no package.

| File | Proved | From |
| --- | --- | --- |
| `Axiom/Basis.lean` | A list is a map from `0..n-1`; a tuple is the product. | sketch 59; sketch 64, point 6 |
| `Axiom/Bounds.lean` | A value reached inside a bound is the value under every larger bound. | sketch 43, point 4; `crates/axiom-core/src/evaluate.rs` |
| `Axiom/Choice.lean` | Of the parts of a group with different names, exactly one is chosen. | sketch 62, point 7; sketch 64, point 5 |
| `Axiom/Page.lean` | A page that runs no function shows what the function gives. | sketch 64, point 3; `crates/axiom-core/src/render.rs` |
| `Axiom/Models.lean` | A model that stands on another: standing on goes on, a carried map is carried all the way down, a run of carried steps is carried. | sketch 76, points 4 and 6; a design, no code yet |
| `Axiom/NativeSource.lean` | The decimal guard and four 16-bit pieces preserve literal values. Five source bytes round-trip in 40 bits. At a sign boundary, the two arrow spellings preserve the suffix and lookahead stays inside packed storage. Signed decimal spans recover both original offsets. Compiler storage regions fit under their stated limits. Branches keep exactly the common initialized slots. Loop back edges preserve the required slots. | `compiler/scan.ax`, `numbers.ax`, `set-exact.ax`, `contracts.ax`, `instructions.ax`, `verify.ax`, `records.ax`, `arm.ax` |
| `Axiom/NativePacked.lean` | Buffered input agrees with the byte-at-a-time model. Unaligned five-byte windows fit 40 bits and grouped updates preserve the name hash. Each logical source write changes exactly one byte. A file group reads back in order with three zero bytes between files. Two final zeros remain readable at capacity. | `compiler/scan.ax`, `units.ax`, `command.ax` |
| `Axiom/NativeStorageSelection.lean` | Resolved effects select the program's store. Duplicate flags are rejected. Only the entry can request the extended layout. | `compiler/contracts.ax`, `emit.ax` |
| `Axiom/NativeMemory.lean` | Each permitted subscript gives eight aligned, non-overlapping bytes in the cell region. All other subscripts trap. | `compiler/arm.ax`, `x86.ax` |
| `Axiom/NativeArithmetic.lean` | All eleven integer operations on both targets agree with checked signed arithmetic, including faults, truncating `quotient` and Euclidean remainder. | `compiler/arm.ax`, `x86.ax` |
| `Axiom/NativeArguments.lean` | Argument lookups use the first NUL as the limit. Invalid positions return −2 or −1. Accesses stay within the vector and text. | `compiler/arm.ax`, `x86.ax` |
| `Axiom/NativeCompiler.lean` | Compiling expressions preserves their result, their writes up to a trap and the caller's operands on success. | `compiler/expressions.ax`, `instructions.ax`, `emit.ax` |
| `Axiom/NativeControl.lean` | Finite statement executions preserve state through forward and backward jumps. A trap or return prevents every later write. For sequences, binary branches, loops and expressions, passing the result check rules out reaching the end of the function without returning or trapping. | `compiler/lowering.ax`, `instructions.ax`, `emit.ax` |
| `Axiom/NativeSelected.lean` | After a prefix of unsuccessful tests that preserve memory, the first successful row determines the locals, memory and continuation on both block machines. This assumes a resolved test chain and finite execution. It does not verify parsing, target syntax or encoded branch offsets. | `compiler/lowering.ax`, `instructions.ax`, `emit.ax` |
| `Axiom/NativeStack.lean` | Accepted expressions have enough operands and use at most 64 slots. Frame offsets separate locals, operands, saved control data and arguments. The counter rejects a 513th call. | `compiler/instructions.ax`, `contracts.ax`, `arm.ax`, `x86.ax` |
| `Axiom/NativeLists.lean` | A fixed local list selects only the intended slots. Each loop visit returns the expected element. The test and increment stay in range. | `compiler/lists.ax` |
| `Axiom/NativeCalls.lean` | Entry copies one to six arguments in order. Well-nested returns restore control words and depth and preserve live caller values. | `compiler/arm.ax`, `x86.ax`, `emit.ax`, `contracts.ax` |
| `Axiom/NativeLifetime.lean` | Scalar calls may restore five allocation counters. Caller values and nested references remain live. A reused block exposes only its initialized contents. | `compiler/lifetime.ax`, `arena.ax`, `runtime-text.ax`, `grid.ax` |
| `Axiom/NativeIterations.lean` | Without reuse, 31,775 iterations fit. With the five counters restored after each round, the example preserves the caller's text for any number of iterations. | `compiler/lifetime-loop.ax`, `lifetime.ax` |
| `Axiom/RoundAccess.lean` | Even steps preserve parity. Two accepted opposite colours differ across any rounds under the same invariant values. Different cell colours exclude equal coordinates. The result assumes correct expression classification and does not verify host traversal or thread execution. | `compiler/round-access.ax` |
| `Axiom/NativeParallel.lean` | For a positive process count, the split formula computes the exact floor. The blocks cover every ordinal exactly once. The division guard is equivalent to the byte limit for positive dimensions. The carry test counts a range crossing zero exactly over natural numbers. Signed machine bounds, MPI calls and machine code remain unproved. | `compiler/parallel.ax` |
| `Axiom/NativeDependencies.lean` | Vertex slots are disjoint and precede the offsets. The byte sample's edge area fits the store under its count bounds. Merging two fact masks preserves each predicate. The least predecessor closure of alias terminals equals forward reachability of those terminals. An internal edge witnesses a nonempty cycle assuming correct component labels. Component computation, queue invariants and emitted instructions remain unproved. | `compiler/dependency-plan.ax`, `compiler/dependency-input.ax`, `compiler/dependency-sample.ax` |
| `Axiom/RustGrid.lean` | With an admitted product and correct backing length, the Rust index model and native offset agree. The column stack uses only row zero. The two decimal scratch banks fit between active Rust tables. Assumes the generator emits the modeled checks and addresses. | `compiler/rust-expressions.ax`, `expression-order.ax`, `surface-plan.ax` |
| `Axiom/SurfacePlan.lean` | Saving a deeper column stays within the 256 levels. Dedenting stops at the greatest level no wider than the input. It matches exactly when the column was active. Assumes the classified input and correct stack storage. | `compiler/surface-plan.ax` |
| `Axiom/CaseImage.lean` | From a list of row indices with resolved result keys, each present index selects exactly one inverse image in source order. An absent index selects none. Composition preserves these fibres given correct key lookup. Assumes input coverage, literal resolution and a valid inverse index. | `compiler/body-reader.ax`, `caseImage` |
| `Axiom/LiteralCount.lean` | With one pool entry per decoded spelling and all leaves registered, filtering yields each accepted spelling exactly once. Empty difference tests inclusion and empty intersection tests disjointness. Assumes resolved literal identities and excludes regex leaves. | `compiler/lists.ax`, `pattern-sets.ax` |
| `Axiom/NativePeriodic.lean` | A periodic membership predicate counts a segment by whole periods and one prefix. Assumes the period and segment bounds. The proof does not establish compiler arithmetic or the period computation. | `compiler/set-code.ax` |
| `Axiom/NativeRanges.lean` | A fixed integer interval rejects invalid strides, stops before overflow and visits exactly the stated values when the body completes. For every position in the two modeled loops, `CheckRustSlots.lean` checks the result of the linked `pairScalar` on both CPUs. This assumes the bounds were read correctly and does not verify the loop instructions. | `compiler/lowering.ax`, `expression-order.ax`, `browser/pair.ax` |
| `Axiom/NativeLoopRegions.lean` | Given typed assignments, an accepted loop reset preserves older reachable values and scalar effects. The independent trace check compares active scopes at branch targets. Bounds cover nested native stack saves, child frames and WebAssembly locals. | `compiler/instructions.ax`, `verify.ax`, `lifetime.ax`, `wasm-control.ax` |
| `Axiom/NativeLibrary.lean` | Checked copy distances, ring indices and writable intervals. A sequence of literals and byte-matched runs reconstructs exactly its source interval, including overlapping copies. Assumes extracted tokens and validated matches. | `compiler/library-source.ax`, `workspace.ax` |
| `Axiom/NativeRegionCalls.lean` | After nested stack operations, the saved words decode to the original limits. Restoring those bounds preserves reachable observations and admits a fresh allocation. | `compiler/lifetime.ax`, `arm.ax`, `x86.ax` |
| `Axiom/NativeWebAssembly.lean` | Branch depths, six reserved locals, optional memory regions and page bounds, list append, grid coordinates, joined text, formatter scratch and integer immediates. Assumes correct emission, label order, literal contents and host operations. | `compiler/wasm*.ax` |
| `Axiom/NativeFrameWindows.lean` | Each recognized function in an accepted listing has a full prologue. Every recognized return uses the same policy as the entry. | `compiler/lifetime.ax`, `emit.ax`, `instructions.ax` |
| `Axiom/NativeFrameAccess.lean` | Recognized direct loads and stores in function bodies address one of 32 local words. Under the call model they preserve saved counts and caller data. | `compiler/arm.ax`, `x86.ax`, `emit.ax` |
| `Axiom/NativeSignatures.lean` | Every matched function has the declared label, argument count and return count. Each recognized return follows the policy for its result. Under the lifetime and call assumptions, a returned handle stays live. | `compiler/signatures.ax`, `lifetime.ax`, `instructions.ax` |
| `Axiom/NativeContracts.lean` | Filling a contract preserves the signature and requires the same file and scope. Assembly requires a written entry and implementation for every call. Symbolic values cannot be emitted. | `compiler/open-contracts.ax`, `contracts.ax`, `verify.ax` |
| `Axiom/NativeScopes.lean` | Paired binding and declaration IDs stay distinct. The nearest lexical block wins. An absent qualified member cannot be taken from a sibling. | `compiler/scopes.ax`, `project-symbols.ax` |
| `Axiom/NativeExpectedLabels.lean` | One spelling may have different ordinals in distinct finite sets. Selection respects the expected set and rejects ambiguity. | `compiler/cases.ax`, `expressions.ax` |
| `Axiom/NativeRender.lean` | Output bytes stay inside retired instruction storage. The expansion and its final newline must fit before publication. Selection requires one entry structure and matching destination. | `compiler/destinations.ax`, `parts.ax`, `render-text.ax` |
| `Axiom/NativeSubsets.lean` | Membership and widening, declaration identity, reuse and dispatch for subsets of a named finite set. | `compiler/choice-subsets.ax` and `compiler/cases.ax` |
| `Axiom/NativeProductCases.lean` | Whole product size, numbering, complete coverage and unique matching of finite tuple patterns. On typed rows the editor and native comparisons agree even with gaps and repetitions. For combinations the count step bounds the product before division. For a sorted row with room to advance, the backward scan finds the rightmost movable digit and the next row is legal and skips no legal row. For a proper submask, the first differing bit is the least missing ordinal. This does not prove diagnostic text or source positions. | `compiler/product-cases.ax` |
| `Axiom/NativeSourceDigest.lean` | Source and scratch offsets, padding, rotations, table logic, the message schedule and the two words updated by a SHA-256 round. | `compiler/source-digest.ax`, `compiler/digest-core.ax`, `compiler/digest-input.ax` |
| `Axiom/NativeDeclarationMap.lean` | Mapped records have bounded, distinct addresses. Publishing an identity requires the resolved record in the right file. | `compiler/declaration-map.ax` |
| `Axiom/NativeComponentRows.lean` | The two cursors never cross, earlier bytes remain readable and the selector has bounded storage. | `compiler/component-data.ax`, `parts.ax`, `component-selector.ax` |
| `Axiom/NativeFileState.lean` | File-local binding, exact integer narrowing, inherited selection and pre-event reads for simultaneous writes. | `compiler/file-state.ax`, `page-bindings.ax`, `page-actions.ax` |
| `Axiom/NativeTextIdentity.lean` | The spelling table terminates and keeps text identities stable across collisions. Exact comparison works at offset zero. | `compiler/text.ax`, `render-words.ax` |
| `Axiom/NativeFlow.lean` | Accepted traces preserve stack and local initialization bounds along reachable control flow, including loops and nested calls. | `compiler/flow.ax`, `verify.ax`, `CheckFlow.lean` |
| `Axiom/NativeRenderWords.lean` | A pass selects the longest matching prefix and consumes only original data. Field words take priority. The render tree and output buffer stay separate. | `compiler/render-words.ax`, `render-fields.ax`, `parts.ax` |
| `Axiom/NativeInlineUnions.lean` | A reused group keeps its ordered labels. Moving a literal label past another number of typed alternatives preserves the chosen case and cannot expose a typed payload. | `compiler/inline-unions.ax`, `unions.ax`, `cases.ax` |
| `Axiom/NativeLanguages.lean` | Tag lookup selects a stable descriptor. Plain and explicitly tagged inputs obey distinct membership rules. Widening preserves literal identity. | `compiler/language-sets.ax`, `tagged.ax` |
| `Axiom/NativeNamedRecords.lean` | Region reservations do not overlap. Nested projection selects the same scalar leaf. A copy preserves both its tag and payload and leaves earlier words untouched. | `compiler/named-records.ax` |
| `Axiom/NativeRecords.lean` | Nested fields reach distinct slots. A forward copy into fresh space preserves their values. An explicit initializer has priority over a default. | `compiler/records.ax`, `record-values.ax` |
| `Axiom/NativeRebind.lean` | Replacing a whole record changes one live slot. Aliases retain the old leaves. Fresh literals use bounded temporary slots and the immutable arena. | `compiler/lowering.ax`, `contracts.ax`, `record-values.ax`, `arena.ax` |
| `Axiom/NativeText.lean` | A checked table index yields the specified literal. Each byte read agrees with signed list indexing. | `compiler/text.ax` |
| `Axiom/NativeTagged.lean` | Two opaque words compare equal exactly when the tag and raw body bytes agree. Reuse, fresh IDs, descriptor separation and widening preserve this identity. | `compiler/tagged.ax`, `contracts.ax` |
| `Axiom/NativeTextPool.lean` | Dynamic text handles select bounded records. Reading and comparing use the declared bytes. Joins copy in order, including repeated inputs. Earlier records remain readable unchanged. | `compiler/runtime-text.ax`, `text.ax` |
| `Axiom/NativeArena.lean` | Consecutive boundaries delimit each list. The handle count restores the payload cursor. Checked reads stay in their interval. Joins preserve both inputs and stop at either capacity limit. Each read selects the corresponding input element or fails. An empty operand preserves all reads on successful allocation. | `compiler/arena.ax`, `join.ax` |
| `Axiom/NativeGrid.lean` | The two coordinates select a unique in-bounds word. A fresh copy preserves the original and owns a distinct region. Distinct rounds that share a fixed axis cannot write the same cell. | `compiler/grid.ax`, `matrices.ax` |
| `Axiom/NativeValues.lean` | An allocated union exposes its payload only on the matching case. Nested lookups survive later allocations. The rounding example stays in range. All 96 replay cases give the expected eight rows of maximum changes. | `compiler/unions.ax`, `sequences.ax`, `rounding.ax` |
| `Axiom/NativePath.lean` | The component stack stays below the root and within 4,095 encoded bytes at every accepted prefix. Directory children preserve their base. Canonical paths pass the runtime name check. | `compiler/workspace-paths.ax`, `workspace-imports.ax` |
| `Axiom/NativeWorkspace.lean` | Unsigned region checks precede copying. Bytes, component terminators and the argument index stay in bounds. Successful resolution takes one child step per component under the host contract. | `compiler/workspace-io.ax`, `workspace-paths.ax`, `workspace.ax` |
| `Axiom/NativeWorkspaceRecords.lean` | The two regions keep file records disjoint. One file can cross the fixed table boundary. Iteration, ownership and termination of lexical ascent follow logical order even where the next record has a smaller address. | `compiler/values-index.ax`, `compiler/workspace-issues.ax`, `compiler/workspace-definitions.ax` |
| `Axiom/NativeStructureHeads.lean` | Packed scan steps preserve import and line state. Balanced groups outside imports can be skipped. Given classified tokens, exact spelling comparison and a sorted snapshot, lookup recovers the ordinal for the same file and position or returns zero. Neither private settings stamp can match a file root in either record region, so a reused slot starts at one. Slot bounds, packed entries and selection markers are checked separately. | `compiler/document-walk.ax`, `values-index.ax`, `instances.ax`, `project-snapshot.ax`, `page-bindings.ax` |
| `Axiom/NativeExpressionOrder.lean` | Combining two lists of opaque element tokens inserts a comma exactly when both lists are nonempty. Reading back the combined stream retains order and duplicates. This assumes each element is already delimited. A stack that reduces equal and tighter ranks before a shift holds at most five pending operators. The correction of truncating remainder yields the Euclidean result. A short circuit is valid exactly when the right operand cannot affect the Boolean result. With a resolved identity and representable indices, the first ordinal survives later aliases, conversions leave it available and a second match reports a duplicate. A finite union derivation exists precisely when a matching leaf is reachable. Mutually reachable unions therefore accept the same values. A view with the original byte length preserves embedded zeros and recovers each distinct member by index, assuming faithful literal encoding. Filtering fields with defaults preserves their key order. The count equals the record size exactly when every field has a default. Formal and actual argument roles agree for any arity. The host appears exactly once when required, either as receiver or as the last argument. With resolved keys, a widening map exists exactly when every source variant occurs in the destination. Reading the mapped indices recovers the source keys in order. Saving eager results in fresh slots preserves both the values and final state for total operand functions. This assumes correct evaluation of each operand and does not verify C++ code. | `compiler/expression-order.ax`, `compiler/body-reader.ax`, `compiler/name-policy.ax` |
| `Axiom/NativeBodyReader.lean` | On paired token intervals, the first outer separator is independent of hidden tokens. A case advances, and the next declaration pass sees empty owner tags without changing other cells. The opening predicate accepts exactly the three opening symbols. | `compiler/body-reader.ax`, `compiler/document.ax` |
| `Axiom/NativeImportReader.lean` | After token classification, the saved directory frames are disjoint from document flags. At most 31 suspended groups fit the 32-level rule. Prefix restoration yields the same ordered paths as immutable tree qualification. A bad child cancels publication of the whole group. | `compiler/import-reader.ax`, `compiler/import-input.ax` |
| `Axiom/NativeDocumentWalk.lean` | For arbitrary returning steps, the outer loop makes at most one call per remaining byte or token. A failed step ends the attempt. The saved local flag agrees with all enclosing scopes, survives nested blocks and resets on a new file. The 129 flag slots are separate from path and offset storage. | `compiler/document-walk.ax`, `document.ax`, `declaration-input.ax` |
| `Axiom/NativeDeclarationShapes.lean` | Declaration and contract boundaries, outer separator order, missing assignments, combination prefixes and parenthesis depth. | `compiler/declaration-shapes.ax`, `compiler/declaration-input.ax` |
| `Axiom/NativeDiagnostics.lean` | Comparing each literal to one representative gives a conflict exactly for an all-known group with unequal values. Unknown values dominate in every order. The two state fields retain the evidence and draft bit separately. An omitted effect row requires a valid split with no outer bang. Checked argument lists have positive exact arity and a contextual member needs matching lengths and unique declarations. Indexed and linear field selections agree given the same name bucket. Negative ordinals are separate from field markers. Event members require a unique path, event, write and file value. A cancelled directory needs a matching snapshot entry. Assumes correct literal keys, token intervals, outer comma boundaries, canonical keys, lookup results and membership facts. | `compiler/diagnostic-policy.ax`, `compiler/workspace-diagnostics.ax`, `compiler/workspace-context.ax` |
| `Axiom/NativeEditor.lean` | UTF-16 spans under width-preserving replacement, bounds and readback of the group marker, space for decoding escapes, isolated units and atomic publication in source order. Assumes correct token boundaries and leaf classification. | `compiler/editor-input.ax`, `compiler/editor-path.ax`, `compiler/wasm-host.mjs` |
| `Axiom/NativeSourceScanner.lean` | Source spans, progress, delimiter recovery, noncrossing matches and bounded storage of the editor report. | `compiler/source-scanner.ax`, `compiler/token-report.ax` |
| `Axiom/NativeTokens.lean` | A byte and its descriptor share a word. Tagging or clearing descriptors preserves every byte. A fresh byte clears the previous descriptor. | `compiler/structure-lex.ax`, `format.ax`, `lines-write.ax` |
| `Axiom/NativeRoom.lean` | Bounded input leaves three sentinels. Temporary line rows and conversion output stay disjoint from earlier documents, input and lookahead. | `compiler/structure-lex.ax`, `inputs.ax`, `lines.ax`, `lines-write.ax` |
| `Axiom/NativeLinux.lean` | Fragment digit arithmetic for full blocks and tails, decoded window bounds, page alignment, segment ordering, import slots, storage separation and exact signed x86-64 and ARM64 branch displacements. | `compiler/linux-image.ax`, `compiler/linux-fixups.ax` |
| `Axiom/NativeLayout.lean` | For valid line spans the measured length includes indentation, line feeds and the BOM. For NUL-free input the comparison accepts exactly equal bytes, stays within the input and sentinel, and keeps its cursor apart from source storage. The choice of spans is an input. | `compiler/layout.ax`, `compiler/format-input.ax`, `compiler/format.ax` |
| `Axiom/NativeView.lean` | Packing into consumed source, relocating backwards and clearing scratch preserve every executable byte and zero the remaining lanes. | `compiler/view.ax`, `scan.ax` |
| `Axiom/NativeQueue.lean` | Standard and workspace keys are distinct. Each row is visited at most once. A completed scan visits precisely the reachable keys, including cycles. | `compiler/workspace-paths.ax`, `workspace.ax` |
| `Axiom/NativeProjectBuffer.lean` | Snapshot bytes survive the move to executable offsets. Project instructions cannot overwrite the retained upper cells. | `compiler/view.ax`, `project-snapshot.ax`, `instructions.ax` |
| `Axiom/NativeProjectLayout.lean` | Traversal and snapshot slots fit. Alias fields decode exactly. Only validated import starts select a saved end. | `compiler/project-reader.ax`, `project-snapshot.ax` |
| `Axiom/NativeProjectDocuments.lean` | Document imports, final scope, alias installation and exclusion from the execution order for both roots. | `compiler/project-reader.ax`, `compiler/project-symbols.ax`, `compiler/scopes.ax` |
| `Axiom/NativeProjectDFS.lean` | The explicit stack handles cycles and repeated edges. Each reachable file finishes once. Ordinary output omits only the built-in effects module. | `compiler/project-reader.ax` |
| `Axiom/NativeProjectProbe.lean` | Linear probing covers every slot. A collision cannot overwrite an occupied entry. Inserting a fresh key preserves all other lookups. | `compiler/project-symbols.ax` |
| `Axiom/NativeProjectNames.lean` | Owner and spelling determine the key. Local names shadow matching imports. Named imports and namespace members require direct definitions. | `compiler/project-symbols.ax`, `contracts.ax` |
| `Axiom/NativeProjectAllocation.lean` | A shared counter separates spelling IDs from dynamic declarations and anonymous sets. Only the entry file may declare main. A project type named Files cannot acquire the host effect identity. | `compiler/scan.ax`, `project-symbols.ax`, `cases.ax`, `set-parse.ax` |
| `Axiom/NativeOrigin.lean` | Source widths fit alongside byte and token fields. Packed checkpoint sums recover both original offsets. | `compiler/notation.ax`, `compiler/view.ax`, `compiler/workspace-report.ax` |
| `Axiom/NativeReport.lean` | A cache of cumulative UTF-16 lengths returns the same positions as scanning a validated row. | `compiler/workspace-report.ax`, `compiler/delta-index.ax` |
| `Axiom/NativeIssueIndex.lean` | A bounded workspace index preserves name counts through collisions, selects the nearest matching scope and keeps the unique local representative even if an import arrived first. | `compiler/workspace-issues.ax`, `compiler/workspace-imports.ax` |
| `Axiom/NativeResolution.lean` | A bounded parent and name traversal selects the nearest head. Direct paths retain all leaf matches and require unique prefixes. Draft, collision, module and document cases follow the imported binding facts. | `compiler/resolution.ax`, `compiler/resolution-input.ax` |
| `Axiom/NativeDocReferences.lean` | Given bounded scanner steps, paths advance and stay ordered inside the quotation. Clearing the temporary tokens restores the source when lookup preserves it. UTF-16 offsets use the original bytes. | `compiler/doc-scanner.ax`, `compiler/workspace-docs.ax` |
| `Axiom/NativeImportPolicy.lean` | The four import decisions distinguish missing, draft and ambiguous names. An accepted report covers all 340 inputs exactly once. | `compiler/import-policy.ax`, `compiler/import-report.ax`, `CheckImportPolicy.lean` |
| `Axiom/NativeImports.lean` | A unique nearest match determines the first segment. Aliases use the requested declaration in their target scope. Imported bindings cannot be re-exported. | `compiler/modules.ax`, `values-index.ax`, `workspace-imports.ax` |
| `Axiom/NativeInstances.lean` | Resolved record IDs distinguish sets with equal names. Scope aliases preserve identity. An unknown-field finding requires a constrained set with no matching value field. | `compiler/instances.ax`, `values-index.ax`, `values.ax` |
| `Axiom/NativeDeltas.lean` | Target trees report gaps, surplus and steps supplied by multiple parts. The last contributing branch detects exactly the same ordered repetitions as a suffix search, assuming a correct index. Completion and sibling dependencies determine whether work is ready or held. | `compiler/target-plan.ax`, `crates/axiom-core/src/deltas.rs`, `compiler/delta-index.ax`, `delta-order.ax`, `delta-display.ax` |
| `Axiom/NativeColumns.lean` | The nine octets add without carries between radix-64 digits and their sum fits 48 bits. Position columns split by offset and group. Counting lower payload positions recovers each data index. These results assume the supplied octets and omit the implementation of their extraction. | `compiler/reliability.ax` |
| `Axiom/NativeReliability.lean` | Every single bit flip in a protected word recovers the original 64 bits. Every distinct pair is rejected. Failed decoding or validation prevents dispatch. | `crates/axiom-core/src/reliability.rs`, `compiler/reliability.ax` |
| `Axiom/NativeDistribution.lean` | A fractional digit cannot overflow the scaled accumulator. Marks from discarded outcome sets expire. Checked totals, reduced probabilities and ticket intervals agree. Exact decimal units must sum to one. Declared and supplied outcome names agree precisely when the coverage check passes. | `compiler/reliability.ax`, `distribution.ax`, `crates/axiom-core/src/probability.rs` |
| `Axiom/NativeSvg.lean` | Shape references point to earlier nodes. Expansion respects the cost and depth budgets. Binary masks implement set operations. Path commands admit complete groups of operands. | `compiler/svg-shapes.ax`, `svg-path.ax`, `crates/axiom-core/src/icon.rs` |
| `Axiom/NativePattern.lean` | Filename decoding and node arithmetic stay bounded. The editor offsets fit their respective vectors given live links, and one extra scalar detects truncation. The explicit stack preserves enclosing frames. A shared budget bounds modeled matching steps. | `compiler/filename.ax`, `filename-pattern.ax`, `filename-match.ax` |
| `Axiom/NativeTextChoices.lean` | Bounded literal set reader, equality of constant and runtime decisions and preservation of the operand stack through branches. | `compiler/pattern-sets.ax` |
| `Axiom/NativeTextPattern.lean` | For a sequence of atoms, full matching consumes the entire input and search covers all starts, including the empty suffix. A shared budget determines when the answer remains unknown. | `compiler/pattern-values.ax`, `filename-match.ax`, `delta-keys.ax` |
| `Axiom/NativeDfa.lean` | Deterministic traversal agrees with accepting paths and substring search. Equivalent character tests lead to the same row. Packed keys preserve state membership and the initial flag. | `compiler/pattern-machine.ax`, `pattern-states.ax`, `pattern-fragments.ax`, `pattern-code.ax` |
| `Axiom/NativeEpsilon.lean` | The bounded queue visits every reachable state exactly once, including on cycles. Each new epoch can safely reuse the stamps. The computed closure satisfies the traversal assumptions. | `compiler/pattern-states.ax`, `pattern-machine.ax`, `pattern-types.ax`, `pattern-code.ax` |
| `Axiom/NativeNotation.lean` | The 18 English pairs are unambiguous. Protected spans retain their order and contents. Compatible tokens retain their meaning. The checked conversion model is bijective on accepted byte strings. Two accepted views recover the same stored bytes. | `compiler/notation.ax`, `workspace-operators.ax`, `lib/operators.axiom` |
| `Axiom/NativeRewrite.lean` | A bounded conversion plan writes exactly the intended bytes. Failure publishes no partial result. Copying back to a lower address works with overlap. | `compiler/notation.ax`, `view.ax` |
| `Axiom/NativeNumeric.lean` | Compiled membership agrees with mathematical set operations. Both branch exits preserve the candidate and earlier operands. | `compiler/set-code.ax`, `set-nodes.ax` |
| `Axiom/NativeLift.lean` | Affine images distribute over union, intersection and difference for nonzero multipliers. Negative scaling uses the last reachable endpoint. Zero uses explicit occupancy information. | `compiler/set-nodes.ax`, sketch 61 |
| `Axiom/NativeFraction.lean` | An accepted decimal coefficient gives an equal fraction with a power-of-two denominator and at most 53 significant bits. | `compiler/set-fractions.ax` |
| `Axiom/NativeProjection.lean` | Ceiling, floor and congruence reduction project exact decimal units onto integer candidates. The declaration guards detect signed overflow. | `compiler/set-exact.ax`, `set-code.ax` |
| `Axiom/NativeWorkspaceWindows.lean` | Describes the workspace helper templates and guarded caller instructions for each target. | `compiler/workspace-io.ax`, `emit.ax`, `arm.ax`, `x86.ax` |
| `Axiom/NativeTextWindows.lean` | Describes the guard windows for the optional dynamic text table and join routine used by the assembly checker. | `compiler/runtime-text.ax`, `text.ax` |
| `Axiom/NativeGuards.lean` | Acceptance implies a numbered text table and an exact instruction window at each recognized access. | `compiler/arm.ax`, `x86.ax`, `text.ax`, `arena.ax`, `join.ax`, `grid.ax` |

## Checking generated assembly

After `npm run proofs`, check a generated file with the same target that
the compiler used. This example uses the output directory from
[the compiler guide](../compiler/README.md). Run it from the repository root.

```sh
target/native/axiomc compile --target aarch64-linux target/native/compiler.ax > target/native/check.s
(cd proofs && lake env lean --run CheckGuards.lean aarch64-linux ../target/native/check.s)
```

`CheckGuards.lean` reads assembly as data. It checks the cell and optional
list and grid allocations, the text offset count and the trap sequence.
When the listing references cells, exactly one `AxCells` allocation
selects the matching direct access and workspace path bounds.
A listing without any such reference must omit the allocation. The workspace fixture tries all 16 combinations of
the allocation, direct guard and both path guards. Only the two consistent
combinations may pass. It also tries duplicate allocations. At each
indexed operand or relevant length read in this dialect it checks adjacent
lines against the exact templates for the chosen platform. These cover
cells, the argument vector, argument bytes after `strlen`, text offsets,
text bytes and all four list operations. The list windows use the payload
base and capacity from `NativeArena`. They check the directory and both
endpoints, the index or destination bound, the order of the two copies
and publication of the end offset before the count. The grid
windows cover both coordinate checks, descriptor checks, dimensions,
allocation and the entire fill or copy loop. Files without a candidate
access are rejected. Exit status 0 means the windows matched. Status 1
reports an invalid header or the first offending line, and 2 indicates
incorrect arguments.

To check the list operations, compile [the capacity fixture](../compiler/elf/lists.ax).
`CheckListGuards` requires the unchanged listing to pass. It then replaces
and removes individual instructions for the bounds, copies and publication.
The modified listings are only read as text.

```sh
target/native/axiomc compile --target x86_64-linux compiler/elf/lists.ax > target/native/lists.s
(cd proofs && lake env lean --run CheckListGuards.lean x86_64-linux ../target/native/lists.s)
```

The frame checker reads the same assembly separately. It checks the stack
reservation, copies of one to six arguments, active pools and the matching
return sequence. Try these commands from the repository root.

```sh
target/native/axiomc compile --target aarch64-linux --project . compiler/lifetime-sample.ax > target/temp.s
(cd proofs && lake env lean --run CheckFrames.lean aarch64-linux ../target/temp.s --remove)
```

`--remove` requires a small fixture using all three pools. It removes
individual frame instructions and requires each changed listing to fail.
`paired_return` checks the spelling of each recognized return. The checker
cannot infer source return types, prove correct selection of the policy,
rule out arbitrary jumps or verify the executable bytes.

Use a second file produced independently of the emitter's decision to
check the policy against the verified result. From the repository root
with the same listing as above, run

```sh
target/native/axiomc signatures --target aarch64-linux --project . compiler/lifetime-sample.ax > target/temp.sig
(cd proofs && lake env lean --run CheckSignatures.lean aarch64-linux ../target/temp.s ../target/temp.sig)
```

The first line is `AxiomFrames 1` followed by three zero or one flags
for list, grid and joined text storage. Each subsequent line has seven
decimal integers in order. They give the function ID, argument count,
result tag, descriptor kind, alias target tag, alias target kind and
number of returns in the verified instruction stream. A missing
descriptor or alias is represented by zero. The format requires one
space between fields and one final LF. It carries no user text.

`Signatures.return_preserved` connects the recognized entry and return
to the saved counter model and the heap lifetime result. This relies on
a faithful projection for the same program and target. The signature
file has no cryptographic binding to the listing. Correct typing, the
modeled stack and heap activity, recognized instruction spellings and
execution that enters each sequence at its start remain assumptions.

To include direct local reads and writes between these sequences, use

```sh
(cd proofs && lake env lean --run CheckFrameAccess.lean aarch64-linux ../target/temp.s ../target/temp.sig)
```

`FrameAccess.partition` accounts for every line of each function in the
accepted listing. The checker recognizes the local load and store
spellings used by both emitters, rejecting other uses of the frame
pointer or depth register in the body. `byte_bounds` proves the
eight-byte access stays in the local region after 64-bit subtraction
when the frame pointer leaves room for a 304-byte frame.
`nested_preservation` allows repeated visits, modeled operand pushes and
nested calls. `returned_handle` combines the trace with the lifetime
proof. The trace assumes that control enters the checked sequences
correctly, the frame pointer remains stable and no other instruction
writes the frame through an alias. The model trusts signatures, heap
operations, typed results and operand bounds. It neither recognizes
arbitrary assembler dialects nor proves initialization of each read.

For the negative checks, use the directory printed by
`compiler/test-lifetime.sh`. Set `fixture` to its absolute path and use
the target that the test built. For example on Linux x86-64 run

```sh
target/native/axiomc signatures --target x86_64-linux "$fixture/nested.ax" > "$fixture/nested.sig"
(cd proofs && lake env lean --run TestSignatures.lean x86_64-linux "$fixture/nested.s" "$fixture/nested.sig")
(cd proofs && lake env lean --run TestFrameAccess.lean x86_64-linux "$fixture/nested.s" "$fixture/nested.sig")
```

This tests mismatched return policies by changing the entry and every
return together, as well as missing returns, extra argument copies,
malformed signatures, missing or repeated allocations and references to
disabled pools. The second test adds all 64 local access forms, tries
17 invalid changes accepted by the signature check alone, and exercises
128 visits. Changed listings stay in memory and are never executed.

For a program containing text joins, `checked_text_helpers` also requires
the complete storage, resolver and join helper templates. Run
`lake env lean --run CheckTextGuards.lean TARGET PATH/TO/joined.s` in this
directory on the joined-text fixture from `compiler/test-text.sh`. The
test removes one line at a time and requires rejection in all 25 cases.

`checked_access` proves the implication for every candidate line in a file
accepted by the checker. The checker assumes the spelling of the native
emitters. It cannot certify arbitrary assembly, detect a jump into the
middle of a matched window or prove executable code safe.

## Machine code for the Swift index predicates

[NativeDarwin.lean](Axiom/NativeDarwin.lean) proves the signed result,
restoration of the caller frame and the link to storage bounds for two
small instruction sequences. The separate [artifact check](CheckDarwin.lean)
reads actual Mach-O objects and linked binaries by symbol. Follow the
[build and comparison](../compiler/targets/README.md) to supply the bytes.
The ordinary Lean build checks the general theorems without loading any
external binaries. The full assembly compiler remains outside that proof.

## Checking portable memory declarations

[NativeWebAssembly](Axiom/NativeWebAssembly.lean) bounds all selected
regions by the declared number of pages. The storage, block and literal
areas can be empty. No smaller page count fits the same regions,
even if literal padding is ignored. The proofs cover the byte addresses of valid grid
coordinates, the aligned end of a joined string and the private page
used to print numbers. They assume the verifier has supplied the right
features, valid descriptors and live handles.

[CheckPortable](CheckPortable.lean) reads the entire memory declaration
and the single data segment header in three actual modules. The kernel
checks the bytes for the page limits, literal address and size. The
reader trusts file selection and section framing. The result does not
verify all instructions or prove the floating-point conversion.

```sh
export AXIOM_WASM="$PWD/target/checked-wasm"
mkdir -p "$AXIOM_WASM"
c=target/native/axiomc
"$c" compile --target wasm32 --project compiler statements.ax > "$AXIOM_WASM/axiomc.wasm"
for name in fibonacci temperature; do
    "$c" compile --target wasm32 "compiler/browser/$name.ax" --from compact > "$AXIOM_WASM/$name.wasm"
done
(cd proofs && lake build && lake env lean -DwarningAsError=true CheckPortable.lean)
```

## Recursive calls and Markdown tables

[NativeReaderBounds.lean](Axiom/NativeReaderBounds.lean) checks the stack
interval and the propagation of host requirements within a recursive
function group. It assumes the group is strongly connected and the
external dependencies are resolved. It does not prove the traversal
in [rust-plan.ax](../compiler/rust-plan.ax).

The same file bounds the multiplication of the table dimensions and
the cumulative number of charged cells. These are arithmetic models
of [markdown-reader.ax](../compiler/markdown-reader.ax). They assume
the reader supplies bounded dimensions and the host implements the
reservation contract. They do not verify HTML or link handling.

## Checking functions in the linked compiler

[rsSlot](../compiler/rust-plan.ax) gives a declaration eight consecutive
cells. [NativeRustSlots.lean](Axiom/NativeRustSlots.lean) proves that
an accepted ID selects eight cells inside the table. Different IDs
cannot share a cell. An ID below 301 or above 8191 takes the call to
`fail(49)`. The input is interpreted as a signed 64-bit word.

[CheckRustSlots.lean](CheckRustSlots.lean) reads the Axiom function with
a parser specific to its shape. It checks 27 rows of the instruction
trace and extracts the linked function by symbol. The Lean kernel checks
the entire byte range against the instruction encodings for that layout,
including relative jumps, the failure call and the final trap. The
frame saves the list count, grid count and cursor, and text count and
cursor. The check resolves all three symbols and matches the save and
restore instructions, including both words of each pair. GNU short
branches and the longer Darwin and direct Linux encodings are checked
separately.

The same check reads [bodyOpener](../compiler/body-reader.ax) and
requires a unique 24-row trace with two distinct branch labels. It
checks the entire second function against the same stack instruction
templates. For every 64-bit input the result agrees with the three
comparisons in the source and with the scanner's opening predicate.
The proof of separator selection assumes correct token pairing.

For [skipRight](../compiler/expression-order.ax) the reader checks a
27-row trace with three branch labels. Both encodings copy the two
arguments to different frame slots. For every signed operator word
and each Boolean left input, the linked bytes agree with the source
under the stack instruction model. For `and` and `or`, the answer is
true precisely when all choices of the right Boolean leave the left
value unchanged. This covers the decision, including the two input
loads. It does not verify every caller or the emitted client code.

For [setSymbol](../compiler/declaration-shapes.ax) the checker reads
the four ordered branches and checks a unique 40-row trace with eight
distinct labels. [NativeDomainReader](Axiom/NativeDomainReader.lean)
proves that the stack program returns the first matching value or zero
for any signed input. The linked routines map ∪, ∩ and ∖ to the ASCII
operators and preserve ∅. Decoding UTF-8 before this call is separate.

For [optionStart](../compiler/navigation-options.ax) the checker reads
the bounds and guard order, then resolves 53 trace rows into 43 stack
instructions. [NativeOptions](Axiom/NativeOptions.lean) proves that every
signed input triple either returns zero or reserves the requested width
entirely inside the free gap. Both subtractions stay in range. The linked
check covers the address calculation. Updating the cursor and stopping
a failed batch remain outside that function. Separate lemmas cover hash
table separation and discarding stale heads under increasing query numbers.

For [domainPlan](../compiler/domain-reader.ax) the checker resolves the
labels of a 76-row trace into 58 stack instructions and checks the full
linked extent, including bytes beyond the first KiB. For any signed
operator word and two Boolean flags the machine model returns the plan
selected by the Axiom branches. For union, intersection and difference,
[NativeDomainReader](Axiom/NativeDomainReader.lean) proves which side can
provide candidates and how each plan preserves membership given exact
operand predicates. Only intersection can enumerate the right side alone.
A symbolic result leaves the original operation pending. The proof does
not cover the storage adapters, hashing or evaluation of the predicates.

For [domainRank](../compiler/domain-reader.ax) the check matches the
source and a unique 31-row trace including five distinct labels.
[NativeDomainReader](Axiom/NativeDomainReader.lean) proves that the
linked rank decision allows at most two pending operators between
parentheses, assuming an ordered stack and the specified reduction.
For union, intersection and difference the membership model gives exactly
the possible results over all independent Boolean completions of two
partial answers. Native and WebAssembly tests check the two spellings
of each case. Only the rank function has a linked-byte proof here.
The open lower endpoint lemma separately checks the guard before
reversing a stepped range. It assumes a positive stride and one exact
decimal scale. On that scale the generated rejection test is equivalent
to inclusive bounds, even with either endpoint absent. For positive
periods below 2^52, the two truncating remainders in TypeScript and C++
give the Euclidean residue and the intermediate sum stays below 2^53.
This assumes exact integer inputs. It does not verify floating-point
conversion or the generated machine code.

For [moduleClass](../compiler/import-policy.ax) the check reads the
ordered enumeration and the two branches, matches a unique 31-row trace
and checks both linked bodies. [NativeImportPolicy](Axiom/NativeImportPolicy.lean)
proves the result for every 64-bit input in the stack instruction model.
For declared tags 0 through 5 it also distinguishes unsupported files,
Axiom sources and documents. The proof assumes the caller supplied
the tag. Suffix matching, path traversal and editor writes are tested
separately.

For [deltaWeight](../compiler/delta-index.ax) the decision reader
checks the three comparisons, the three return values and all 31 trace
rows. The kernel compares the complete linked function on both targets.
`weight_byte` gives the contribution of any input byte. `weight_utf16`
shows that summing these modeled calls gives the UTF-16 length of
any list of Unicode scalars encoded as UTF-8. The summation is a Lean
fold. The caller's compiled loop remains outside the proof.

For [gridPlus](../compiler/number-grid.ax) the check reads the Axiom
body, a 21-row trace and the complete linked routine on both CPUs.
[NativeGridSum](Axiom/NativeGridSum.lean) proves the modular sum
without signed overflow when the modulus is positive and the two
operands are already reduced. [NativeProgression](Axiom/NativeProgression.lean)
proves the mathematics of the modular product, Euclidean solver,
intersection and clipping to a closed interval. Only the addition
helper in this calculation has a linked-byte proof. The other results
assume the model's arithmetic and do not cover floating-point conversion.

For [assemblyWord](../compiler/command.ax), the check reads the command
table, the two bounds in the predicate and the complete linked routine.
For every signed input word only IDs 6 to 9 pass. They are the four
assembly platforms. The ELF targets and WebAssembly fail this check.
The caller `targetMode` also accepts `wasm32` and both Linux ELF targets.
The check matches its call displacement to the entry of the checked
`assemblyWord`. For every signed input, the result is the corresponding
mode (1 through 4, 13, 14 or 18) or zero for an unknown target.
The seven positions selected for `compile --list` match the nonzero
results of the linked `targetMode` routine. Four positions qualify for
`driver --list`. The tests check the actual output strings and order.
[NativeDriver](Axiom/NativeDriver.lean) also models a command vector.
Its count excludes the trailing null pointer. An empty compiler suffix
maps to help. The argument model assumes live C strings and does not
prove Rust FFI, the runtime argument scan or the system linker.

For [countCall](../compiler/expression-order.ax), the check matches
the source decision, the conditional branches in the instruction trace
and the linked bytes. For every pair of signed 64-bit words, the call
requires token 337 and a local type tag in `[0, 10000)`. In particular
a local list named `count` selects an element. This check ends at
dispatch. The list load is a separate operation.

[NativeIndexing](Axiom/NativeIndexing.lean) also proves two search
algorithms for sorted, immutable input of length `n < 2^fuel`. Both
stay in bounds and take at most `fuel` probes. The
[browser example](../compiler/browser/search.ax) finds the first
possible insertion point, including before equal keys. The
[editor](../src/notation-map.axiom) instead chooses the last start at
or before the cursor, then reads one span. Its result agrees with a
linear scan. These are mathematical models. The linked-byte check
for `countCall` does not certify either search implementation.

Use project builds with local symbols. On Apple Silicon with Rosetta,
run the following from the repository root.

```sh
export AXIOM_SLOTS="$PWD/target/slots"
compiler/build-project.sh "$AXIOM_SLOTS/arm64"
AXIOM_TARGET=x86_64-macos \
  compiler/build-project.sh "$AXIOM_SLOTS/x86_64"
"$AXIOM_SLOTS/arm64/axiomc" flow --project compiler statements.ax \
  > "$AXIOM_SLOTS/compiler.flow"
npm run proofs
(cd proofs && lake env lean -DwarningAsError=true CheckRustSlots.lean)
```

On x86-64 Linux use these builds and the same Lean commands. Adjust
the cross compiler and emulator to the installed toolchain.

```sh
export AXIOM_SLOTS="$PWD/target/slots"
compiler/build-project.sh "$AXIOM_SLOTS/x86_64"
CC=aarch64-unknown-linux-gnu-cc AXIOM_TARGET=aarch64-linux \
  AXIOM_RUNNER=qemu-aarch64 \
  compiler/build-project.sh "$AXIOM_SLOTS/arm64"
"$AXIOM_SLOTS/x86_64/axiomc" flow --project compiler statements.ax \
  > "$AXIOM_SLOTS/compiler.flow"
```

For [scalarWidth](../compiler/unicode.ax), the linked routine reads
the first byte of an already validated character. The shared folder
reader instead passes its decoded value to [wordWidth](../compiler/word-reader.ax).
Lean checks both functions against the UTF-8 length of every character.
For [wordHint](Axiom/NativeFolderWords.lean), the inputs are three counts.
Lean checks that a tie, a short text or fewer than two winning votes
leaves the language undecided. The dictionary hits are assumed.
Keys of up to six nonzero bytes fit in 48 bits. The model proves
the first byte and remaining key can be recovered without collisions.
For a lowercase run, the model proves recovery of each member and
preservation of the gaps when the step is two. The
[identifier model](Axiom/NativeIdentifiers.lean) checks the positions
of those bytes in packed storage and proves the hexadecimal name
encoding injective. These results assume a validated input interval.
They do not prove the Unicode property tables or the target parsers.

For [patternKey](../compiler/pattern-fragments.ax), the source, the eight
trace rows and the linked function on each CPU must agree. A match key
for any of the three bands and any scalar is nonnegative and below the
end marker. The signed multiply and add include their overflow branches.

For [pairScalar](../compiler/source-scanner.ax), the scanner must
supply a high and a low UTF-16 unit. Lean reads the source expression
and checks the fourteen trace rows and the linked bytes. On both CPUs
the result lies in U+10000 through U+10FFFF. Recovering the original
two units from that result proves distinct pairs cannot collide.

For [crossesEnd](../compiler/body-reader.ax), the reader checks the
three inputs, subtraction and comparison. Within the editor's exact
integer domain the subtraction fits in a signed word. With a positive
step the machine returns one exactly when the next point is past the
last value. Zero allows the addition within the editor's domain.
The proof covers the linked predicate. It assumes the caller checked
the operands and does not certify the generated Rust evaluator.

Separately, [NativeControl](Axiom/NativeControl.lean) proves that a
flat conditional with one shared end emits the same resolved basic
blocks as nested choices. Multiplying the return flags gives the
same decision as inspecting those choices. The existing finite-run
theorem then rules out a normal exit from a closed chain.

The same file models the order in which Swift and C++ functions
finish. Each successful step requires the depths of its callees.
The resulting order puts each helper before its callers, without
duplicates. No call path can cycle or contain more than 512 functions.
The theorem assumes that the recorded edges match the source and
that the writer follows these steps. It also checks how an edge
packs an identifier and a source position into a signed word.

For [productIndex](../compiler/body-reader.ax), the new digit is smaller
than its positive radix and the enlarged product has at most 62 elements.
The [proof](Axiom/NativeBodyReader.lean) recovers the preceding index
and the digit by division and remainder. Thus two different rows of
the same product cannot share an index. The linked check proves that
the multiply and add return that index under the bounds. The caller
must supply the right labels, in the right order.

The results apply to these twenty routines at stack operation boundaries.
The loader, `nm`, file and trace readers, instruction meanings and
calling convention are trusted. Execution needs an available frame,
three temporary stack slots and access to the list counter. The call
from `targetMode` needs a second frame for `assemblyWord`. The proof
stops at the call to the error handler on rejected inputs. It does
not cover the caller's choice of ID, the handler or the rest of the
compiler. The ordinary proof build checks the model without reading
any executable files.

## Compiler generations and character tables

[NativeBootstrap](Axiom/NativeBootstrap.lean) models successive builds
as a deterministic partial function on one snapshot. Once a compiler
reproduces its output, later generations keep that output. For native
assemblies the step explicitly includes linking and recompiling.
A failed stage cannot produce a later output in the same chain.
Reproducing a program does not establish its semantics or provenance.

The same file models the [source packer](../compiler/pack.ax). Each
queued row has a discovered parent or is the entry. A row is queued
only once. When all outgoing edges have been followed, the selection
is exactly the reachable set. Filtering the source by that set gives
the same order for any completed traversal. Here an edge is a resolved
spelling. This assumes the scanner identifies those edges correctly.
Additional arithmetic proofs bound the packer's storage and separate
the compiler's packed bytes, labels and instruction triples for the
8 MiB and 16 MiB layouts. They assume the checked indices and the
declared locations. [The packer tests](../compiler/test-pack.mjs)
exercise the actual programs, including two names with the same hash.

[NativeUnicodeRanges](Axiom/NativeUnicodeRanges.lean) proves that
taking the lowest remaining head in ordered lists picks the next
lowest endpoint. Given intervals in start order, coalescing touching
or overlapping intervals preserves membership and leaves gaps between
the results. The model also checks cell bounds and recovery of an
endpoint from the four digits of its base-42 encoding. File selection,
parsing and correspondence with the byte stream are tested separately
by [the generator checks](../compiler/test-unicode.sh).

## Compact functions, storage and gallery indices

[NativeCompact](Axiom/NativeCompact.lean) proves that grouping consecutive
parameters and expanding them recovers the same names, order and types.
It also bounds the scratch cells and output spans. The text reader and
formatter are exercised separately by the full compiler round trip.

[NativeGallery](Axiom/NativeGallery.lean) proves that a positive image
count gives an index in range equal to `(7 * column + 13 * row) % n`.
It covers the small-count arithmetic bound, modular addition and the
doubling loop. With no images the result is `-1`. The theorem describes
the integer algorithm. It assumes the implementation follows the model.

[NativeCellDemand](Axiom/NativeCellDemand.lean) proves that scanning
the whole instruction sequence requests cells exactly when an operation
uses them, and keeps workspace use visible. Run the independent checker
on two outputs from the same compiler invocation settings. For example,
from the repository root on x86-64 Linux with a built Lean library,

```sh
target/native/axiomc flow --target x86_64-linux compiler/lifetime-sample.ax > target/life.flow
target/native/axiomc compile --target x86_64-linux compiler/lifetime-sample.ax > target/life.s
(cd proofs && lake env lean --run CheckCellDemand.lean x86_64-linux ../target/life.flow ../target/life.s)
```

The checker compares verified flow operations with cell references,
declarations and workspace code in the listing. It also tries adding
an unused allocation or removing a required one. It checks agreement
on these properties. Two unrelated files with the same storage needs
can still agree.

## Native proof boundary

Start at `Axiom.Native.compilation_result`. It relates a source expression
to a stack machine for ARM64 and x86-64. It covers literals, initialized
locals, integer arithmetic, comparisons, `byteAt`, `argumentByte`, `load` and `store`,
in any nesting.
The source uses a map of 1,048,576 words by default or 2,097,152 words
when the entry declares both Storage and the resolved ExtendedStorage
effect. The machine uses 64-bit addresses. The StorageSelection model
starts with resolved effect declarations and unique bit assignments.
For programs that use cells it relates entry selection to a matching
allocation declaration. The
assembly checker verifies the actual declaration and associated guard
patterns. Agreement with effect resolution in the parser is assumed.
The proof requires the cell allocation to fit without wrapping. It assumes
a loader that provides an aligned region disjoint from the stack and other
data, valid literal storage and enough host stack. The operating system
must provide immutable, NUL-terminated arguments in addressable memory.
The proof models the length that `strlen` must report and assumes its
implementation follows that contract.

The scanner proof starts at `Axiom.Native.Packed.stored_byte`. Each
packed write uses the target's cell address, fits in 40 bits and leaves
all other bytes unchanged. `units_exact` relates the loading loop to a
flat sequence of bytes, including three zero bytes between adjacent files.
The executable reader accepts 1,939,996 bytes for source and separators
together. Each physical cell holds five bytes. At capacity the last
payload byte and both zero sentinels occupy lanes zero through two of
cell 1939999. `upper_boundary` checks both the final readable virtual
offset 1941021 and rejection at 1941022. The `after_patterns` and
`pattern_preserves_input` results show that writes confined to the
matcher scratch below the packed region preserve every scanner read.
The packed cells must start at
zero. `decimal_pair` proves the sign and both offsets of a decimal span
survive packing with radix 2,000,000, including a span ending at 1941020.
The proof assumes
finite input bytes from the host. It bounds the driver's 1,024 unit
entries and proves that the source start and basename offset both read
back unchanged from the packed word. File I/O, encoding and import checks
and parsing are outside this model.

The declaration model assumes ordered token cursors, an exclusive end
and matching groups. The outer pass can skip a group while arrow tests
can still inspect it. The model distinguishes an absent assignment
from a trailing equals sign. The contract scan permits just one outer
arrow and at most one following effect marker. A separate abstract
set reader accounts for each containing parenthesis up to 64 levels.
Repeated count prefixes advance without increasing the nesting depth.
Atom and suffix recognition, the host adapters, the full grammar and
the implementation of a function are outside these proofs.

The source scanner model assumes a validated interval of logical
characters. It bounds the exclusive end in both scanning modes, verifies
progress and content bounds, and models comment terminators and escaped
characters. A wrong closer cannot remove a pending opener. Successful
matches do not cross earlier pairs. In the editor report the checked
packed word fits in signed 64 bits and preserves the source byte. The
pair rewrite assumes a corresponding provisional entry and an earlier
token count smaller than the current one-based byte offset. The model
does not verify Unicode category data, transport encoding, JSON output
or the translation of the scanner to either Rust or machine code.

The structural reader also accepts 1,939,996 bytes. Each cell
holds its source byte below the descriptor. `Axiom.Native.Tokens.read_fields`
checks the low byte and, for nonnegative cells, the descriptor quotient
on both targets. `stored_token` bounds a guarded write and preserves all
byte reads and every other word. `clear_safe` covers clearing a range,
including protected newlines marked with 999. A source store resets
the descriptor. `Room.loaded` checks the bytes and three zero sentinels.
`outside_load` covers partial failures. `output_separate` confines the
modeled conversion writes to the gap before the descending 11-word rows.
This assumes valid row links, separate lifetimes for shared stacks, and a
validated plan of output actions. The bounds do not establish that each
scanner or parser call supplies a valid position.

`Axiom.Native.View.program` checks the transition to the executable reader
for an accepted structural slice of at most 1,939,996 bytes. It follows
the in-place compression and the move to cells 1552000 through 1939999.
Even if the input cells still contain descriptors, every packed byte
reads back as the original low byte and every later lane is zero.
It assumes the driver selects the packed reader after setup.

The statement proof starts at `Axiom.Native.Control.statements_exact`.
It lowers assignments, discarded expressions, returns, sequencing,
conditionals and while loops to a flat list of blocks. The program counter
uses resolved block numbers. For every finite source execution, that
machine follows the jumps and reaches the same result and state.
`no_later_effects` covers arbitrary extra steps after a trap or return.
The step budget measures runs in the proof. It imposes no runtime limit.

`Axiom.Native.Call.function_body` starts the statement proof with the
arguments copied from a stack. For nested calls the separate
`function_boundary` theorem checks the stack discipline of finite,
properly paired entries and returns. It assumes the modeled stack writes
and a host stack large enough to hold them. List and record proofs assume
resolved names, lexical scope and a contiguous reservation within the
current frame for local lists and records. Transported lists use a
distinct arena model between scalar returns. It assumes completed, single-threaded
construction with valid lengths and disjoint storage. The text proof
assumes the loader provides immutable offsets,
lengths and bytes as declared by the table. It checks indexing independently
of the interner.

### Allocation lifetimes

`Lifetime.retained` checks the classification of resolved result tags.
The model permits writes of scalars to grids and integer storage.
Published aggregates cannot gain references to newer values. With typed
results, `nested` preserves every object reachable by the caller and
`reuse` checks initialization after reclaiming a suffix. The example
`escape_example` gives a concrete alias that would change value if a
function returned a reference and discarded its allocations.

`Call.restore_snapshot` covers nested calls, operands and local writes.
The five saved words are at frame offsets −304, −288, −280, −272 and
−264. `RegionCalls.scalar_exit` decodes them after the body and applies
them to the heap. Inactive pools have zero logical length. The assumptions
include aligned, disjoint storage, correct signature resolution, valid
types, initialized objects, serial execution and no hidden references
in external services. The proofs do not establish that the parser,
instruction selector or assembler realizes those assumptions. Capacity
is finite even for unreachable data retained inside an active call.

`LoopRegions.reset` applies the same restoration to the test and body
of a loop. An accepted assignment to an outer slot must be scalar.
The theorem assumes the front end supplied all stores with correct
types. A function return follows its own policy. The independent
checks in `CheckFlow` and `CheckCellDemand` reconstruct the stack of
marked loop headers from the trace, check both boundary labels and
reject jumps between different stacks. The assembly checker recognizes
only complete counter transfers bracketing the matching labels.
`CheckCellDemand` compares their order and identifiers with the trace.
The trace contains slot indices
and masks, so it cannot establish the type assumption by itself.

### Open declarations, blocks and inline alternatives

`Contracts.no_unresolved` uses a projection of the entire instruction
stream to function definitions, calls and symbolic values, regardless
of reachability. It assumes each resolved signature has the correct
owner, argument types after conversion and required effects.
`fill_preserves` covers a separate definition. `todo_pending` covers
the reserved body position of a function with an explicit todo.
The caller's effect mask is compared over all 62 usable bits.

`Scopes` connects a list of direct members to the physical links stored
in the first of two fresh signature records. Lookup assumes valid
block and alias links and exact interned spellings. The model of project
imports reserves Json and Snippet and admits an unchanged `pass` choice.
The model of ordinary declaration allocation excludes the choice branch.

The inline union proofs require valid immutable type descriptors, complete
label groups, and payloads already checked against their declared types.
They cover ordered lookup, the 8-type and 62-case limits, ordinal
translation and separation from typed payloads. The language proofs
assume prevalidated tags, exact byte comparisons and a valid table.
These models leave open the parser, declaration collection, argument
conversion, assembly and the implementation of the JSON and SVG checks.

The expected label model assumes valid descriptors, resolved spellings
and the correct expectation at a use. Two links serve different purposes.
One enumerates members of a set. The other visits distinct sets sharing
the spelling. The proofs cover extension, typed selection, refusal of an
ambiguous use without a type, and precedence of local bindings. Deriving
the expected type from arbitrary source text remains outside this model.

### Rendering without partial publication

`Render.transaction` models the byte requests of a completed or failed
expansion. It checks the output bytes, their storage and the final
readback. For success each byte must be between 1 and 255, expansion must
finish and the body must leave room for a newline in 540,000 cells.
A failure can change scratch memory. The packed source and the project
tables remain unchanged by output writes. Other results check the span
arithmetic, indentation bounds, template uniqueness, and joint selection
of a root and destination. They assume valid source token boundaries,
resolved identities, faithful descriptor tables, and exclusive use of
the output cursor and buffer. They do not prove the template expansion,
the parser, diagnostics, OS-level writes or assembler behavior.

An explicit file and optional name narrow destination selection.
`RenderWords.one_pass` proves that there are at most as many steps
as original bytes. Comparing physical cursor positions selects the
same longest prefix as counting decoded bytes. Word replacements
bypass the escape table. Node allocation preserves the separate
output buffer and output writes preserve tree storage. The model
assumes faithful decoding, resolved word tables, a valid preceding
sibling if present and retired instruction storage. It does not
establish HTML or Swift safety for arbitrary templates.

For a composed label the model assumes resolved parts in source order.
A read either appends the entire value or returns a borrowed span.
The cursor test in `labelText` then appends each part exactly once,
including empty parts. The publication result covers a label in
isolation with valid bytes and replacements. Reference resolution,
live page updates and generated instructions remain outside this proof.

### Reachable instructions and initialized slots

```sh
# Run at the repository root with a completed compiler build.
target/native/axiomc flow target/native/compiler.ax > target/flat.flow
target/native/axiomc flow --project . compiler/statements.ax > target/project.flow
(cd proofs && lake build && lake env lean --run CheckFlow.lean ../target/flat.flow)
(cd proofs && lake env lean --run CheckFlow.lean ../target/project.flow)
```

`flow` uses the ordinary verifier in a separate invocation. It reuses
each checked opcode cell to hold the proposed incoming state. The
checker in Lean reconstructs function and label destinations and
checks all edges, including loop back edges. `Flow.from_trace` gives
acceptance of the parsed program. `Flow.reachable_safe` then applies
to every execution in the model. No path needs to be enumerated.
A reachable instruction has enough operands, stays within 64 slots,
and reads only initialized locals among the 32 available. A return
has one result. `nested` and `local_read` also establish layout bounds.

The execution relation permits either outcome of a conditional. It
models the effect of an operation on stack depth and initialization,
without claiming that its computed value is correct. It assumes a
faithful export and the stated machine calling convention. This
checker does not link a trace cryptographically to an assembly file,
verify source typing, model every memory access, or prove the behavior
of the assembler, runtime I/O or hardware. The independent assembly
checks above cover specific instruction patterns. See
[`TestFlow.lean`](TestFlow.lean) for altered traces the checker rejects.

### Project rows, render storage and text identity

`DeclarationMap` models publication of a checked picture's identity
after matching its file, start and spelling. The premise includes
correct resolution in the owning scope. Structural hints alone cannot
publish an icon. The newer target and dependency row kinds and their
resolution are outside this proof. `ComponentRows` assumes well-formed
links, phase order and no other writers. It proves that output, nodes
and generated bytes stay separate and that existing bytes remain
readable. It bounds dictionary entries, dependency rows, mapping nodes,
selector pairs, stack positions and fuel. The tag of a nested part
cannot be a packed source span. The reader accepts exactly the aligned
rows already allocated under the gap invariant. Given resolved positive
template IDs, a frame block is needed exactly when its dependencies
intersect the render trace. Repeating the trace leaves that decision
unchanged. Resolution, faithful recording of the trace and visual
output remain outside the proof.

The file state model assumes accurate declaration metadata, initialized
values and pure right-hand sides on a snapshot. The integer reader
accumulates nonpositive digits, including the lower signed endpoint.
A successful narrowing checks the initial value against the supplied
domain test. The proof does not validate later updates against every
dependent field. The event proof covers duplicate writes, unchanged
unrelated values, simultaneous reads and permutation of distinct writes.
It assumes the declared targets and expressions have already been resolved.
`native_update` proves that capturing the values in order and then
storing the temporaries produces the same state as the simultaneous
event. It assumes faithful expressions and stores. Swift parsing,
numeric precision and framework behavior are outside this result.
The parser, JSON encoder, browser, event script and DOM are outside it.

`TextIdentity.identity` models a shared open-addressed table with
immutable entries and monotone ID allocation. The symbol ID and the
runtime text ordinal each agree exactly for equal decoded bytes.
`zero_counterexample` demonstrates why prefix failure cannot stand
for a successful comparison at the end of a generated empty value.
`word_equal` proves the corrected comparison at any starting cursor.
The single-byte rendering model covers atoms of width one, two or six.
For executable strings, [NativeEscapes](Axiom/NativeEscapes.lean)
checks the UTF-8 packing arithmetic against Lean's own encoder. A
nonzero scalar contributes at most four nonzero bytes. Each division
by 256 removes exactly the low byte. No write can reach beyond the
original six- or twelve-byte escape in the private editor copy.
Recognizing the delimiter, reading the digits and connecting every
loop in the compiler to this model remain outside the proof. The earlier
`RenderWords` cursor result covers widths one and two. These proofs
assume valid token boundaries, faithful decoding and completed table
updates. They do not prove parsing or dynamic text concatenation.

### Workspace report positions

`Report.scalar` uses Lean's UTF-8 encoding of an arbitrary character.
A four-byte sequence contributes two UTF-16 units. All other scalars
contribute one. Measurements add at every byte cut, even when a block
splits a scalar. `finding` gives the two UTF-16 positions at scalar
boundaries. The report may visit positions out of order. `report_exact`
checks cached and uncached reads. `replacement` covers changing the
bytes behind the same key after invalidating the cache. The model
includes an example where omitting the reset gives a wrong position.

[NativeOrigin](Axiom/NativeOrigin.lean) models the higher width field
introduced by operator rewrites. It proves field separation, inline
and spilled width decoding and the space bound for spill cells. Given
an ordered partition of a valid original prefix, a checkpoint plus
the remaining widths recovers both the byte count and UTF-16 length.
It assumes the scanner supplies that partition.

The 474 possible cells begin immediately after the name table. The
proof assumes valid source bytes, valid boundaries, a stable row key
and a reset whenever bytes change. It does not establish tokenization,
the meaning of a converted source position or JSON serialization.

For workspace file and directory operations, `Flow.workspace_mode`
checks the instruction selector and stack effect. The separate assembly
check `Guards.checked_workspace_call` requires the three arguments,
a literal selector and a single result. Matching each operation to
the corresponding assembly call and filesystem behavior are separate
obligations. Under the existing assumptions on child opens,
`Workspace.directory_scope` gives a checked descendant and a successful
close. `preserves_stream` keeps the old input on every directory request
and after a failed file request. Discovery of cancelled prefixes
and replay of the original spelling are tested in the Axiom reader
and remain outside this proof.

### Import decisions across clients

Run [the shared import checks](../compiler/README.md#one-import-policy)
to compare the actual program with Lean. The report uses one line per
input. There are 256 file queries, 60 export queries, eight local ones
and 16 reference queries. Even contradictory input flags have a defined
priority. `ImportPolicy.exhaustive` proves that each query round trips
through its assigned row. `accepted_line` checks both the decision and
the code at that position. Altered, missing or additional rows fail.

The premises include correct parsing and lookup in the caller. A line
with no finding does not by itself establish that an import was valid.
`checked_name` separately requires a named, available export, the
proper file form and no collision. Position conversion, identity of
the executed program and behavior of the generated Rust and TypeScript
are tested separately from the proof.

The workspace model in `NativeIssueIndex` ensures a free slot for up to
12,006 occupied slots in a table of 12,007. `indexed` proves totality for
at most 12,006 named records. `accepted` proves that any successful build
has the stated counts even when more records share keys. The implementation
stops before a new key would fill the last slot. The model assumes exact
key comparison and a successful insertion for every retained record.
It compares a spelling together with its owner and probes across
the end of the table. `indexed` and `counted` relate the result to the
source records. `nearest` chooses the first matching scope in a finite
chain. `supplied` establishes presence only. `final_count` and
`path_issue` distinguish missing, unique and ambiguous declarations
after a chain of unique owners. A namespace on its own denotes one file.
An anonymous request checks a file without adding a name. A complete
unsupported alias counts toward a collision and supplies no definition.

`NativeWorkspaceRecords` proves the allocation formula, disjoint fields,
exact traversal and ownership across both storage regions. It assumes an
ordered allocation cursor beyond the input and its sentinels. It does
not establish that file loading or all notation conversions supply that
cursor. The model for executable projects keeps the fixed table.

These results assume valid records and token boundaries, stable names,
faithful sibling lists, a finite parent chain and exclusive use of the
workspace storage during the check. Parsing the records and placing
diagnostics are outside this model.

### Finite decision tables

`ProductCases.complete` connects the final bit mask to a duplicate-free
table covering every tuple. `routed_once` shows that the ordinal
comparisons pick exactly one row for each typed input. The size guard
checks division before multiplication. The largest permitted table
sets bits 0 through 61. The examples include the four origins and two
ages in the problem model. These results assume accurate domain sizes,
typed inputs and patterns, and the expected slot layout. Parsing,
resolving names, compiling the bodies and executing the emitted branch
instructions are separate obligations.

### Named finite subsets

The `Subsets` results model an ordinal mask within a single owner.
Two declarations of the same subset can reuse one descriptor. The
subset in the shipping example uses bits 0 and 2. The parent also has
bit 1. Inclusion allows the shipping result to flow into the parent
while preserving its ordinal. A literal is checked individually.
The model assumes accurate owner resolution, a valid descriptor pool
and typed incoming values. Its dispatch result concerns the sequence of
comparisons, leaving parsing, machine control flow and row bodies open.

### Source stamps

The generator hashes the exact byte interval in the packed archive.
`SourceDigest` checks the bounds on padding, bit length encoding,
the message schedule, intermediate sums and output digits. Its
four-bit tables implement parity, choice and majority on 32-bit
vectors. The arithmetic for the two updated state words agrees with
wrapping arithmetic. Scratch uses cells 1500000 through 1504263 after
verification, when there is no live render tree or instruction stream.
These results assume initialized tables and the correct loaded input.
They do not establish a complete digest specification, authenticity,
or equivalence of generated TypeScript with its source.

### Text and external data

`Tagged.raw_key` strips one or three delimiters at either end of the
body. `Tagged.equality` compares IDs within a single compilation.
Links from cell 96 lead to successively older descriptors. An existing
key can be reused even after the shared ID counter reaches 8191.
Passing a Json value as a Snippet preserves the same word. These
proofs assume validated tokens and a monotone shared counter. They
exclude syntax, body validation and assembly.

The dynamic text proof starts at `Axiom.Native.TextPool.join_result`.
It checks the 32,768 offset slots, the eight-byte length header, padding
and the 8 MiB byte limit. A successful join copies both inputs and
publishes a fresh handle. `permanent` preserves earlier descriptors and
payloads across later joins before a region is released. `byte_exact` and `equality_exact` cover
indexing and content comparison, including empty text. The model assumes
serial execution, disjoint aligned state, pool and literal allocations,
bounded literal inputs and forward byte loops. It models aligned headers
separately from payload bytes. It does not verify helper calls, register
use, instruction flags, byte encoding or literal interning.

The separate `checked_workspace_helpers` theorem covers the emitted
workspace helper block. Run `lake env lean --run CheckWorkspaceGuards.lean
TARGET PATH/TO/switch.s` in this directory using the switch fixture from
`compiler/test-workspace-io.sh`. It checks the original listing and then
removes one line at a time to require rejection.

The workspace proof separates lexical normalization from host lookup.
`Axiom.Native.Path.every_prefix` proves that no prefix of an accepted
relative path ascends past the supplied root, even when later components
would bring its final depth back into range. `child_prefix` treats the
stricter directory-child grammar. The model starts with a valid directory
or the empty root. It excludes module selection, suffix policy and library
mapping.

`Axiom.Native.Workspace.normalized_input` connects one byte per cell to
the checked sequence of names. `workspace_scope` also covers direct calls
with arbitrary cells. It assumes each successful lookup of a checked name
returns a child of the current node. It does not prove that assumption
about the OS, library calls, symbolic links or the file system. The
address proofs assume valid, disjoint allocations for cells, the argument
vector and the private stack buffer. The model groups the checks by their
effect on accepted input. It excludes partial buffer writes on failure,
descriptor handling and the correspondence to emitted instructions.

The queue model takes the canonical bytes and the standard-library flag
as a key. `Axiom.Native.Queue.finite_scan` bounds discovery by 1,024 visits
even on cycles. An exhausted row or byte budget stops discovery.
`exact_reachability` applies to a completed scan. It assumes a finite list
of accepted import keys for each file and that processing each row
finishes. It does not identify filesystem aliases.

`Axiom.Native.Imports.nearest` and `qualified_exact` use a completed
declaration index. Only the first name can ascend the supplied scope
chain. Subsequent names must be unique direct declarations. `isolated`
identifies the local and target names on which a lookup depends.
These results assume correctly decoded rows, name bytes, parent links
and import leaves. They exclude import parsing, file reads and the
construction of the index.

`Axiom.Native.Instances.identity` compares the set required by the field
with the instance's declared set. The annotation, reference and instance
type each resolve in their own scope. `named_or_qualified` covers named
and namespace imports of the same declaration. `unknown_exact` requires
a unique parent, a marked set, at least one declared value field and
comparable names that all differ. Ambiguous or opaque matches cannot
justify an unknown-field finding. The model assumes correctly parsed
paths, markers, names and unique record numbers across all files.
It excludes the later scalar checks that can follow an open result.

For named records the `Record.Named` model uses the descriptor cursor
in cell 348304. Each scalar field occupies two words in the compiled
constant. The model proves safety of a checked reservation and of
copying into a fresh range. The projection theorem starts with a typed
record tree and resolved field path. It assumes correct layout and
scalar encoding. It does not certify the parser or machine instructions.

`Axiom.Native.Record.Rebind.assigned` models whole-record assignment
to an existing local with the same nominal type. It consumes one handle
and leaves the rest of the stack and the arena intact. Constructing a
literal first uses temporary slots above all live names. `replacement`
checks the order of its leaves, allocation and restoration of the stack.
`alias_kept` preserves every read through another name for the old value.
`invalid_read` covers negative and out-of-range handles and indices.

This assumes ordinary assignment outside a parallel loop, distinct live
slots, correct static types and already evaluated leaves. The runtime
checks bounds on reads. The compiler tracks the type separately from
the handle. The proof excludes the parser, evaluation of field expressions
and changes to anonymous scratch after it goes out of scope.

`Axiom.Native.Deltas.done_exact` checks a target tree with up to 16
levels of parts. Every retained leaf must state something, and every
retained step must be reached. `gap_exact` compares fields and canonical
values across descendants. `surplus_exact` checks field names alone.
`twice_exact` requires two distinct immediate branches and deduplicates
findings by displayed text. `status_exact` and `inherited` cover sibling
dependencies and holds. The last sibling of a given name supplies its
completion flag. Missing dependencies do not block work. `native_stuck`
connects the two flags used by the native loop to the Rust rule for
unfinished parts. `row_fields` checks the 6,061 metadata rows.
`path_pair` and `decoded_pair` recover both positions in a packed
scope path and separate a Unicode scalar from its exclusive byte end.
The model assumes a correctly resolved tree, selected current states
and canonical values. It excludes parsing, construction of the linked
index, normalization of values, source locations and output formatting.

`Axiom.Native.Reliability.wire_flips` quantifies over every 64-bit
payload and every flip location across the 64 data and eight check bits. The model
uses the seven Hamming positions and overall parity. It checks the
fixed column map by finite reduction and proves the error laws for
arbitrary payloads. `double_no_call` and `rejected` describe calls made
by the Rust dispatch wrapper. The Axiom library returns a decision for
its caller to enforce. `signed_step` and `sign_bit` check the signed
arithmetic at the boundaries of the native bit loops.

This assumes trusted encoding, correct execution, pure validation and
at most two changed bits in a single encoded word. Byte serialization,
compiler lowering, other command state and backend internals are outside
the model. This error code does not authenticate data or protect against
arbitrary corruption.

`Axiom.Native.Distribution.total_exact` checks signed accumulation.
Negative weights, a zero total and sums above 2⁶³ − 1 are rejected.
`interval` gives each index exactly the tickets from the sum of earlier
weights up to, but excluding, that sum plus its weight. Zero-weight
entries receive no tickets. `chance_at` checks the Euclidean loop and
the reduced fraction, including a strictly positive denominator.

The structural checker measures probabilities in units of 10⁻¹⁸.
`exact_total` proves that clamping excess to one extra unit cannot
turn an incorrect sum into an accepted one. `coverage_exact` assumes
duplicate-free names and one correctly matched slot per distinct name.
It checks both missing and unexpected outcomes for a declared set.
The proof covers slot bounds, probe coverage and packed source positions.
It assumes valid parsed decimals and identifiers, completed allocation
and separate lifetimes for the path buffers and distribution table.
It does not verify parsing, diagnostic order or random sampling.

`Axiom.Native.Svg.extend` and `combine_good` start with valid operands
and preserve the table invariant. Equal IDs may be reused for union
and intersection. Subtraction charges both references. `acyclic` proves
every nonempty path leads to a smaller ID. `rendering` unfolds the
references independently of the stored budgets. Every accepted node
expands to at most 2,048 occurrences and depth 32, with leaf depth zero.
This is separate from the parser's limit of 24 nested calls.

The model bounds the 256 eight-cell nodes, the declaration cache and
8,192 bytes of string scratch. It assumes correct indexing and separate
use of that scratch. A primitive supplies a Boolean coverage value at
one point. The mask proof excludes antialiasing and browser behavior.
`path_commands` covers the ASCII command table and `operand_groups`
checks commas and arity for a single command after tokenization.
Name resolution, literal parsing, numeric limits and SVG serialization
are outside these proofs.

The executable project proofs start at
`Axiom.Native.ProjectBuffer.readback`. Every structural byte at position
`p` remains readable at `p + 1023`, including spellings inside imports.
The project stores the validated intervals separately. `Project.skip_exact`
checks the jump to the exclusive end before scanning resumes.
`skip_same_ranges` proves that searching the same disjoint ranges in
another order gives the same result. For example, an imported settings
file can occupy an earlier position than its importer even when its row
comes later. The executable buffer has two final sentinel bytes at
capacity. Instruction triples stop below 1552000. The
`packed_during_emit` theorem shows that instruction writes preserve every
packed byte, even when the next triple no longer fits.
`Project.Probe.phase_boundary`
preserves the file order, paths, aliases, file rows and saved intervals
across the modeled packing, table writes and instruction writes.

`Axiom.Native.Project.DFS.project_order` checks the depth-first traversal
of a finite, validated snapshot. Each iteration consumes one record or
completes the active file. A child already active or completed cannot
be scheduled again. `storage` bounds the stack and output even on cycles.
The proof counts at most 1,024 rows and 6,060 non-root records per row
to bound the number of iterations. The compiler uses no extra counter.
The ordinary order follows file completion and excludes only the standard
library's `effects.axiom`. A workspace file with the same name stays in
the order. The proof assumes the loader supplies the correct records in
source order, valid child links and correctly decoded file keys.

The graph used for ordinary execution has only source edges.
`Project.Documents.first_order` connects single-root reachability to
the traversal above. `source_only` excludes document rows on every
prefix of either visit, including a second root for rendering.
`document_irrelevance` preserves the scheduled source payloads when
only non-source bytes change and keys, status and graph are fixed.
The selector proof connects packed import fields to lookup in the
final lexical scope. It assumes accurate interning and the canonical
directory. It covers neither file opening nor machine-code generation.

`Project.Probe.visible_insert` proves that a successful insertion after
clearing changes only its own lookup, including when probes wrap around.
`Project.own_exact` rejects missing targets, imported targets and main.
`audit_exact` applies that check even to unused named imports. Local
value lookup keeps the raw spelling when a binder matches. In the
absence of a table entry the parser may also receive the raw token.
`fallback` proves that an interned spelling cannot identify a dynamically
allocated declaration or anonymous set under the shared counter rule.
Built-in grammar IDs such as Storage have separate rules.

These proofs assume valid file rows and spelling positions, pairwise
disjoint import ranges, complete spelling comparisons, recognized
reference sites and the stated phase order for reused storage. They do
not verify import recognition, all writes by the driver,
the intern table implementation, or how later parsing interprets each ID.

The quoted text proof starts at a list of already validated literals.
`TextChoices.parse_exact` shows that a complete fold admits one through
255 leaves. The order and multiplicity of entries affect the tree but
not membership. `same_verdict` relates interned ordinals to the text
pool comparison for equal decoded payloads. `folded_branch` preserves
the original candidate and earlier operands on either outgoing edge.
`preserves` covers intersections, differences and unions with a partial
regular-expression oracle. It assumes readable handles, accurate bytes
and sufficient operand space. It does not check the tokenization, the
regular-expression engine or the actual machine-code emitter.

The filename model checks arithmetic for 2,048 pattern scalars, 512
basename scalars, 700 nodes and 1,158 frames. `stack_invariant` tracks
saved group pointers across pushes, group completion and backtracking.
`push_storage` protects the live stack even on a rejected push.
`file_bound` limits matcher and class iterations to 200,000 combined.
The decreasing measure also accounts for skipped frames and new starting
positions. It assumes phase separation from bracket matching, valid
input slices and links, and the modeled stack and budget transitions.
It does not establish regex equivalence or prove how the parser builds
the links and the matcher chooses transitions.

The text model starts with decoded Unicode scalars and one sequence of
literals, character classes, dots and anchors. `Pattern.Text.full`
requires both ends of the candidate. `search_found` characterizes the
first successful search, and `shared_budget` charges all earlier misses.
The last of 200,000 ticks can prove a match. A miss on the last tick
leaves the answer open. Neither Boolean literal is then published.
Text dot excludes LF. The model checks the whitespace table, class
negation, decimal membership in the word class and the independence
of the input budget from character values.

The model assumes correct decoding, parsed links, the Unicode properties
and exclusive use of scratch shared with numeric checks. It checks
surrogate arithmetic, buffer separation and the progress of an empty
repetition against its minimum. The observable-result proof excludes
groups, repetitions and alternation. The general stack and step bounds
above still apply under their trace assumptions.

The executable pattern proof starts from a nondeterministic graph with
at most 256 states. Its epsilon edges consume no input. Closure must
include the seeds, follow every enabled epsilon edge and include only
reachable states. `Dfa.full` and `Dfa.find` prove equivalence to accepting
paths over the full input or a substring, including empty matches.
Anchors refer to the boundaries of the entire input. `generated_exact`
allows search to add the entry state when storing each destination.

`generated_fragment` allows a character representative with the same
transition tests. `interval_constant` checks one interval when neither
cut lies strictly inside the fragment. `state_bit` and `key_exact`
check five 60-bit words and the start flag. The layout proof covers
512 eight-cell rows, the graph, queues and fragment storage. These
results assume successful construction within the limits, correct
character tests and decoded input.

[The Unicode key model](Axiom/NativePatternKeys.lean) checks that the
upper bound in an ordered vector of adjusted endpoints is odd exactly
inside an interval. Eleven binary probes suffice for 796 intervals.
The model bounds byte reads and proves that three representatives,
including absent entries, fit inside one signed word and can be
recovered. Agreement on the requested categories and the explicit
tests permits substitution of a representative in the DFA. Correct
table contents and selection of the first representative in each
interval are tested separately. The generated search loop has no
whole-machine proof.

`Dfa.Epsilon.implementation` proves the three closure obligations for
the queue model. The processed prefix and pending suffix share a single
stamp per state. `saturation` proves that a full queue can receive only
duplicates. `completion` bounds traversal by 256 visits even on cycles.
`acceptance` and `movement` characterize the final flag and the list of
consuming states. `independent` allows different fresh epochs for the
same closure. `execution` applies the queue result to deterministic
traversal. The model assumes valid graph links, valid allocated roots
and exclusive storage. The translation from pattern syntax, the code
that builds the state table and the emitted instructions remain outside
these proofs.

The notation proof starts with classified tokens. It assumes the same
token boundaries and name positions on rereading. The target dictionary
must be unambiguous and ordinary names must not acquire operator meanings.
`Axiom.Native.Notation.roundtrip` recovers canonical tokens. Synonyms may
return as the preferred spelling. `english_valid` checks the listed
English pairs directly. It does not check their extraction from a later
library revision.

`Axiom.Native.Rewrite.convert_exact` checks the ordered copies, spelling
writes, inserted spaces and single-space rewinds selected for ranges.
Input and scratch are disjoint. Overflow can leave earlier writes in
private scratch. Only a complete result is published. `view_replace`
also covers copying the low bytes back and writing three sentinels.
Token classification, scanner lookahead, choice of spans and whitespace,
and exact round trips of arbitrary source text remain outside the proof.

The fractional constant model assumes normalized decimal coefficients
with at most 18 fractional places. It proves the factor removal and
cross-multiplied equality, including the examples −22.5 and 0.25.
The literal parser, the assembler's rounding and floating-point
operations remain outside this proof.

The numeric model starts with resolved descriptors. In
`Axiom.Native.Numeric.checked_membership`, comparisons and Euclidean
remainders use the ARM64 and x86-64 arithmetic model. Constants must
fit signed 64 bits. `branch_result` checks the two exits using abstract
continuations and a preserved candidate. `compiled_chain` covers
nested integer shifts, subtraction and nonzero multiplication on
discrete sets. Zero propagation requires sound occupancy information.

`continuous` and `fractional` project exact units onto whole-number
queries. The gcd reduction uses a supplied solution. The separate
`reduction_exact` theorem covers completed traces of the two- and
five-factor algorithm, assuming exact splits of a decimal scale.
`half_compilation` checks the halved stepped range in sketch 61.
These results exclude parsing, alias resolution, scale selection,
the construction and lifetime of the descriptor table and the mapping
from the branch model to assembly labels.

The grid model checks row-major addressing and the append-only region
layout. `Axiom.Native.Grid.copy_result` proves the forward loop preserves
all existing words and copies every cell into a fresh region.
`write_isolated` applies in either direction, including after further
allocations. `rounds_disjoint` assumes the write sites of one outer grid
have correctly identified direct uses of the loop variable. It rules out
conflicting writes by distinct rounds. Reads may still depend on another
round. The model assumes disjoint storage and serial execution. Source
typing, when the compiler requests copies and the meaning of the element
bits, including floating-point arithmetic, are outside the proof.

The parser, symbol and label resolution in the executable compiler,
general calls between functions,
external I/O, other forms of control flow and the link from the model to
emitted assembly remain outside the proof.

## Checking the inventory

The inventory in [Axiom.lean](Axiom.lean) imports three sections in order.
They cover [execution](Axiom/Audit/Execution.lean),
[workspaces](Axiom/Audit/Workspace.lean) and
[analysis](Axiom/Audit/Analyses.lean). The remaining names appear directly
in the entry point. Add each claimed theorem to one section. Building
`Axiom` checks them all through the same `#rests_on_nothing_assumed`
command in [Axiom/Rests.lean](Axiom/Rests.lean). Warnings fail the build.
The project forbids `sorry` and the Lean keyword `axiom`. Each source
file explains its model and exclusions. The results apply to these
models and leave conformance of the Rust core unproved.

## Direct Linux images

Use a native GNU/Linux host for one architecture and an executable
runner for the other. This example uses an x86-64 host and a wrapper
that runs ARM64 programs with the appropriate loader and libraries.

```sh
export AXIOM_SLOTS="$PWD/target/direct-slots"
AXIOM_TARGET=x86_64-linux-elf compiler/build-project.sh "$AXIOM_SLOTS/x86_64"
AXIOM_TARGET=aarch64-linux-elf AXIOM_RUNNER="$ARM_RUNNER" \
  compiler/build-project.sh "$AXIOM_SLOTS/arm64"
"$AXIOM_SLOTS/x86_64/axiomc" flow --project compiler statements.ax > "$AXIOM_SLOTS/compiler.flow"
npm run proofs
(cd proofs && lake env lean -DwarningAsError=true CheckLinux.lean &&
  lake env lean -DwarningAsError=true CheckRustSlots.lean)
```

[CheckLinux.lean](CheckLinux.lean) reads the executable headers and uses
`nm` to locate the cell store, lists, grid counters and data, and text
state and payload. The file-backed data ends at the cell store. The
text pool ends at the writable segment boundary. Given the two observed
segment lengths, the kernel compares all eight program headers with the
[model](Axiom/NativeLinux.lean). Every valid cell access stays beyond
the executable section and ends before the list counter, at any load
address where the store fits. The model assumes the loader supplies the
declared mappings. It covers the storage profile of the compiler itself.
[CheckRustSlots.lean](CheckRustSlots.lean) separately checks the machine
bytes for the declaration table address calculation, the opening
predicate and the short-circuit decision. Correctness of the entire
ELF writer and all emitted instructions remains open.

### Direct branches and calls

After `npm run proofs`, run the following from the repository root on
Linux with GNU binutils and a native project compiler.

```sh
compiler/test-branches.sh target/direct/axiomc target
```

[CheckBranches.lean](CheckBranches.lean) checks the flow and reads the
signature manifest in definition order. The [Axiom replay](../compiler/elf/offsets.ax)
uses the Linux compiler's workspace and extended storage profile. It
measures operations relative to the first function. A label inside a
loop can be after the save instructions and before the restore instructions.
The checker anchors each function to its ELF symbol and the last offset
to the end of the executable mapping.

For flow opcodes 3, 5 and 14 it reads the actual conditional sequence,
jump or call, decodes the signed displacement and compares the destination
with the corresponding label or function. [NativeBranches](Axiom/NativeBranches.lean)
proves that at a fixed site two distinct admitted displacement fields
cannot decode to the same address. The byte scan runs as a Lean program.
It trusts the layout replay, the manifests, `nm` and the instruction
semantics. It excludes runtime stubs, branches internal to arithmetic
fragments, indirect transfers and the effects of callees. The test flips
one bit of a conditional opcode or operand and one of the displacement
in separate copies for each architecture. It never runs the altered files.
