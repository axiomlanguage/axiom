# Support levels: design, parser, editor and implementation

Documentation can describe a valid **design direction** before the checker can
verify it. Do not omit required algorithm detail merely because the parser is
small; do not claim that documenting a construct implements it either.

This matrix is grounded in Axiom source version 0.6.0 as inspected for the authoring
update. The Agent Plugin's 0.6.2 instruction version does not add language runtime
capabilities. Later source/tests can supersede these bounds.

| Concern | Existing tooling | Authoring/review obligation |
| --- | --- | --- |
| Standalone `axiom check` | Native Rust; shared core with editor; exits 0/1/2 | Treat I/O/limit failures separately from language errors; no source execution |
| `project`/`module`/`component`/`namespace`/`service`/`config` | Scoped declarations and references | Choose honest roles; a feature is not a new project |
| Named input/result/effect contracts | Parsed signatures and referenced domains/effects | State all three; abstract bodies are allowed |
| Finite literal assignments/set operations | Bounded scalar consistency checks | Do not infer arbitrary expressions, generics or theorem proving |
| Relative Axiom and Markdown imports | Same-workspace resolution and opaque doc modules | Preserve scope; don't execute imported text |
| `todo "..."` | Informational open description in supported places | Only mark known open work |
| ASCII `=>` input mappings, sequential algorithms, loops | Accepted design; not a complete body parser/checker | Use draft design files and manually review cases/order/results |
| `axiom gen` of a body to TypeScript, Rust and C++ | `let`/`var`, assignment, `for` over a list or `a..b by s`, `each` over `a..b` (OpenMP in C++, and MPI with `-DAXIOM_MPI`), `while`, `if`, `match`, `return`; `Grid(T)` with `t[i, j]`; `+ - * / %`, `sqrt`, `abs`, `min`, `max`; a step it cannot read is named and fails when run | Generated code that compiles is not a proof of the algorithm; test what it computes |
| Explicit `match expression: Domain` header and `pass` | Accepted design; no full parser/domain agreement or no-op flow checks yet | Show contract-derived domains at every match; keep flat checks ordered |
| `todo[refine]` | Accepted workflow modifier; no implemented task semantics | Mark selected work, not all abstract operations |
| Case exhaustiveness, result coverage and effect propagation | No general proof | Report the review and unproven assumptions separately |
| Probability/LLM operators, general effect handlers | Future design | Do not invent callable operators or model guarantees |
| Configuration inspection | Source-backed, passive JSON snapshot and profile warnings | Not an installer, export/apply pipeline or live deployment map |
| `@axiom implements` | Exact target identity, warnings, F12 and CodeLens | Link existing code, then inspect/test its behavior |
| Graph core and custom IDE view | Structural declarations/imports/refs, including explicit uncertainty | Not a control-flow graph, mutable source editor or observed infrastructure |
| `@draft` file | Lexical-only view; no checked definitions, completion or semantic tokens | Never advertise a draft body as machine-validated |

## Evidence vocabulary

Use statements such as "the declared contract accepts null", "the parser resolved
this import", "the proposed paths cover the documented cases under these helper
contracts", or "the implementation test exercised the unavailable result".
They are different claims, and each needs its own evidence.

Do not replace them with "verified" merely because a file compiles in another
language, a graph draws, a field says `verified`, or the checker returns no errors.
An anchor that resolves is not a signature/effect/behavior proof. A passing unit
test is not a proof of every runtime path either; state what it actually covers.

## Practical arrangement while algorithm support is pending

Keep checked structural contracts separate from draft algorithm descriptions when
consumers need stable completion/navigation. A draft can link/import the checked
contract for a human review but contributes no checked exports. Do not claim the
current implementation merges a draft body into a checked function automatically.
No per-expression or per-body `@draft` mode exists.

Retain incomplete source even when some later consumer cannot export/apply it.
That boundary may require more information, but the editor and design document
must not invent or discard open parts to satisfy it.

## Sources to inspect in a checkout

`crates/axiom-core/src/parser.rs`, `syntax.rs`, and `analysis.rs` define the
parser/checker subset; `imports.rs` defines exact import/name resolution;
`traceability.rs` handles anchors and `configuration.rs` reads config profiles.
`crates/axiom-cli` provides native `axiom check`. The editor uses that same Rust core
as WebAssembly through typed TypeScript adapters. `src/editor.ts` and
`src/extension.ts` present editor features; `src/graph.ts` projects structure.
Their tests establish narrower capabilities than general language terminology.
