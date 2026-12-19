# Saving a note in an existing project

This is a feature-level example, not a new application. `NoteSaving` is a module
and `SaveNotePlan` is a work namespace. Neither introduces a new `project`,
repository, deployment, service or component per task. The surrounding existing
project may import this feature; the example does not invent that project's identity.

`Draft` is an opaque, non-null draft domain for this example. The contract admits
its values and explicit null, with saved, invalid and unavailable results.
Only the supported structural contract is included here. The accepted algorithm
notation is taught separately in [the algorithm guide](../../references/algorithms.md)
and [save.axiom](../algorithms/save.axiom), explicitly unvalidated design examples.

Review the contract before implementing persistence. `order`, `status` and `uses`
describe local planning conventions; they do not run a scheduler. The explicit
implementation todo is requested work, not a claim that all abstract helpers need
further detail. Only the given work item has that open marker.

Acceptance requires inspected code and tests for null/invalid input, storage
success/failure and avoiding writes on rejected input. This example supplies no
such runtime evidence. The optional TypeScript stub demonstrates only an exact
anchor to `NoteSaving.save`, not implemented persistence.

This document is imported as opaque Markdown; its prose is not evaluated as Axiom.
