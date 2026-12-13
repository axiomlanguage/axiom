# Source-backed Axiom graph

`src/graph.ts` exports `graphFromAnalysis(analysis, options?)` and
`createAxiomGraph(sources, options?)`. The core imports no editor, filesystem,
network, renderer or runtime execution APIs. Consumers supply already-authorized
source snapshots, including unsaved text when appropriate.

The graph describes the supported structural subset: files, declarations,
containment, imports, exact references and documentation references. Config
fields and host references keep their source identity; an imported declaration
is not copied for each consumer. Node locations use UTF-16 offsets. IDs stay
stable across preceding text edits for an unambiguous URI/path, but are not
persistent IDs across renames or moves.

Missing names become explicit unresolved nodes pointing to their reference site.
Ambiguous names are not arbitrarily resolved. Draft files remain visible as
unvalidated files and export no invented definitions. Markdown/MDX files remain
opaque document nodes. Literal finite states do not become missing entities.

Default projection limits are 300 nodes and 900 edges. Omitted node/edge counts
and `truncated` distinguish a bounded projection from a complete view. Every
emitted edge has both endpoints in the projection. Consumers must also bound
source loading before invoking the parser.

This is not a control-flow graph, execution trace, dependency scheduler,
deployment observation or proof of algorithm behavior. The existing parser does
not fully understand the accepted future case-body language. `reference` means
an authored reference, not an inferred network connection or function call.

The IDE owns layout, selection and navigation, not a second semantic model.
Changing zoom or selection must never rewrite Axiom. Opening a node should recheck
the source snapshot before applying its location to avoid stale navigation.

Regression coverage in `test/graph.test.ts` checks containment/identity, missing
and ambiguous references, draft imports, opaque docs, finite states, module
references, cycles, limits, stable IDs, workspace isolation and non-mutation.
