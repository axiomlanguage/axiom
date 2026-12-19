# Modeling projects, features and work

These are authoring conventions grounded in the user's design. The parser knows
structural block kinds; it cannot decide whether an agent chose an honest project
boundary. That decision belongs to the author and reviewer.

## The subject determines the declaration

A `project` is a real application, product or system that the user intends to
model. Its identity can own repository/deployment metadata. It is not a synonym
for a request, feature, task, Markdown heading or source file. One feature can
span several existing projects; one project can have several repositories or
deployments. Do not invent a one-to-one mapping just to fit a template.

For an existing notes application, "add saving" does not create a second product:

```text
// WRONG for a feature in an existing application:
project AddNoteSaving {
    config repo { url = "new-repository-that-was-not-requested" }
}
```

The useful feature-level artifact is a contract/module, not a new project:

```axiom
Draft
effect Storage
SaveInput = Draft | {null}
SaveResult = {saved, invalid, unavailable}

module NoteSaving {
    save: SaveInput -> SaveResult ! {Storage}
}
```

No project wrapper is required. A single standalone function/set would be even
smaller when there is nothing to group. `module NoteSaving` describes a cohesive
feature; it does not demand a new source package, process or deployment.

Use `component` for a real architectural responsibility such as an existing
editor or planner. Use `service` only when a service boundary is meant, not as
a more impressive spelling of a helper function. `namespace` groups names without
asserting that each work item is a runtime component. Named sets define
allowed values; function contracts and bodies describe behavior; `config` describes
settings. Do not use architecture boxes in place of an algorithm.

## Extend the existing project without duplicating its identity

Inspect the real root artifact first. If it owns `project Notes`, change that
existing declaration when necessary; do not create another `project Notes` in
some new file and assume the language merges them. Imports are file-scoped and
same-name declarations are not automatic partial classes or augmentation.

A feature can live separately, and the existing root can reference it. This is
an illustrative pair, not a requirement to create a new root for every change:

`note-saving.spec.axiom`:

```axiom
Draft
effect Storage
module NoteSaving {
    save: Draft | {null} -> {saved, invalid, unavailable} ! {Storage}
}
```

`notes.arch.axiom`, **the existing project's root**:

```axiom
import { NoteSaving } from "./note-saving.spec.axiom"

project Notes {
    uses NoteSaving
}
```

`uses` records an explicit relationship; it is not a scheduler, function call or
proof that the code imports a particular module. Only edit the root if that
relationship is actually relevant. A self-contained feature spec does not require
a global inventory change.

## Work plans are not new applications

Use named work only as far as useful for the request. For a multi-step delivery
plan, a namespace can hold milestones and explicitly documented dependencies:

```axiom
import { NoteSaving } from "./contract.spec.axiom"

namespace SaveNotePlan {
    status: {proposed, inProgress, reviewed} = proposed

    namespace Contract {
        uses NoteSaving
        doc "Review accepted inputs, result cases and allowed effects."
    }
    namespace Implement {
        uses Contract
        doc "Implement the existing feature and collect behavioral tests."
        todo "Wire the operation into the existing save path."
    }
}
```

`status` and `order` are ordinary fields, not task-engine commands. A `uses Contract`
reference may *describe* a prerequisite in this plan; Axiom does not enforce it.
A work namespace is not a deployed service, and moving a card to `reviewed` does
not verify code. Do not make a `component` for each checklist item unless those
components genuinely exist. A short plan may just use local todos and Markdown
rationale; no mandatory namespace tree either.

The bundled [feature example](../assets/mini-project/rationale.md) contains a
checked contract and a plan with **no `project` declarations**. Its source anchor
resolves without claiming the throwing TypeScript stub is a real implementation.

## Files and scopes

A filename is a role, not a semantic boundary. `.plan.axiom`, `.spec.axiom`,
`.config.axiom` and `.arch.axiom` do not limit allowed constructs. Create the fewest
files that keep the description reviewable. Use relative imports for dependencies;
sharing a folder never makes `.axiom` names implicitly global. Imported bindings
are not re-exported automatically.

Moving an existing declaration changes paths used by imports and anchors. Do not
rename the user's models simply to conform to these improved examples. First
identify consumers; make a requested migration explicitly and review those links.
The current graph's URI/path identity is not a permanent ID across rename/move.

## Configuration belongs to its actual owner

An actual project may own this supported shape:

```axiom
config HostTarget {
    name: Text = "example-host"
}
project Notes {
    config repo {
        url: Text = "https://example.test/notes.git"
    }
    config deployments {
        config development {
            host = HostTarget
            runtime: {native, container} = container
        }
    }
}
```

All values here are illustrative. A host reference shares identity instead of
copying settings. `repo`, `deployments`, `host` and `runtime` are profile names,
not new provider keywords. Missing metadata is permitted. Do not invent a branch,
host, public URL, environment, secret or new repository to fill a template.

A feature module normally has **no independent repo/deployment configuration**.
Describe those at project level only when the task calls for them. Reading a
configuration never clones code or deploys a service. The inspection command is
not an installer/exporter; source files remain authoritative.

## Three different deliverables

| User asks for | Include | Do not substitute |
| --- | --- | --- |
| "Plan this feature" | Actual work, dependencies, acceptance evidence, open decisions | A new fictional application |
| "Describe the algorithm" | Input/result/effect contract, case paths, intermediate steps, failure behavior | Components and a `doc` string saying "implement it" |
| "Map the architecture" | Actual components, interfaces/references, relevant config and project boundary | A control-flow graph inferred from `uses` |

A task may need more than one, but no task automatically needs all three. Start
with the existing subject and preserve its architecture. Depth is chosen per
part; abstraction alone is not an outstanding-work marker.
