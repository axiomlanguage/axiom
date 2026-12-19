# Axiom language and authoring guide

Axiom describes **what a system is, which values and effects are allowed, and how
its operations behave**, at the level of detail the author needs. It is not only
a list of projects. A feature in an existing application normally becomes a
module or named function, not a new `project`.

## Read by task

The detailed guides are maintained with the portable skill so the same material
ships inside the Agent Plugin. They can also be read directly from the repository:

| Task | Guide |
| --- | --- |
| Understand the idea: models, maps between them, laws, and where a notation or a programming language stands | [The model of Axiom](../.agents/skills/axiom/references/model.md) |
| Choose project, feature, component or work-plan structure | [Modeling](../.agents/skills/axiom/references/modeling.md) |
| Write actual algorithm logic | [Algorithms and worked paths](../.agents/skills/axiom/references/algorithms.md) |
| Look up declarations, sets, imports, docs and configuration | [Current syntax reference](../.agents/skills/axiom/references/syntax.md) |
| Implement/review a Axiom description in existing code | [Workflow and evidence](../.agents/skills/axiom/references/workflow.md) |
| Distinguish accepted language design from implemented tooling | [Support matrix](../.agents/skills/axiom/references/support.md) |
| Inspect repository/deployment configuration | [Project profile and API](project-configuration.md) |
| Design a UI and test its events | [Start with axiom:ui](../.agents/skills/axiom/references/workflow.md#design-an-interface) |
| Understand the graph data and its limits | [Structural graph](graph.md) |

## Feature-level contract, not another project

```axiom
Draft
effect Storage
SaveInput = Draft | {null}
SaveResult = {saved, invalid, unavailable}

module NoteSaving {
    save: SaveInput -> SaveResult ! {Storage}
}
```

This example supplies the contract for a feature of an existing application.
`Draft` is its opaque non-null draft domain. No repository, deployment or project
has been invented. A work plan for that feature can use `namespace SaveNotePlan`.
The enclosing real project can refer to the module through an explicit import.

## A case can contain a whole algorithm

The accepted design puts sequential steps **inside the input mapping**, not in
an unrelated project definition. A complete example is available as a file:
[save.axiom](../.agents/skills/axiom/assets/algorithms/save.axiom).

```text
save: SaveInput -> SaveResult ! {Storage} = {
    null => invalid
    draft in Draft => {
        let normalized = normalize(draft)
        match validate(normalized): {valid, invalid} {
            invalid => return invalid
            valid => pass
        }

        return persist(normalized)
    }
}
```

This excerpt is **accepted target syntax, not a newly implemented body checker**.
The standalone example has first-line `@draft` and declares the helper contracts.
All declared input cases need a path, but helper internals may remain abstract.
Forwarding `persist` results counts as handling them. Local `let`/`var`, conditions,
loops and early returns make the logic inspectable without requiring a compiler.

Each match now shows its own subject result domain directly in its header,
including nested matches. It must agree with the helper's contract, not merely
repeat the cases already written. `pass` marks a handled case with no action;
the next statement in the normal sequence still runs. Flat early-return checks
avoid unnecessary nesting, while actual alternative subalgorithms remain nested.
These are accepted syntax rules; this documentation does not implement them.

Read the algorithm guide for a loop accumulator, bounded retry refinement,
conditional branches, result/effect review, and the explicit workflow marker
`todo[refine]`. Only requested detail gets that marker; not every abstract helper.

## Copyable examples and their status

- [Feature contract and work plan](../.agents/skills/axiom/assets/mini-project/rationale.md):
  checked declarations/imports and one example implementation link; **no new project**.
- [Worked algorithm designs](../.agents/skills/axiom/assets/algorithms/README.md):
  explicit draft sources for saving, accumulation, retries, conditions, flat
  checks and meaningful nesting; manually review their paths, do not advertise them as executable or automatically proven.
- [Actual project configuration shape](../examples/projects/application.axiom):
  a project owns repo/deployment data, references a host and describes real boundaries.

## Authoring principles

Use ASCII for new syntax (`->`, `=>`, `in`, set operators and builtin domain
names); descriptions can use any language. Do not add a mandatory `spec`/project
wrapper. Long rationale remains Markdown/MDX; short `doc` belongs near its subject.
Explicit `$Name` references are links, not string interpolation or behavioral proof.

Keep the existing project identity and target-language architecture. Missing refs
stay visible; a known contradiction and an unavailable definition are different.
`@draft` disables the whole file's semantic analysis; it must not silently disable
an existing shared contract just because one new body is being designed.

Neither this documentation update nor the plugin version makes the accepted
algorithm syntax executable. The 0.6 checker remains bounded; structural graphs
are not algorithm/control-flow proofs. Real code behavior needs inspection and
appropriate tests, even when an implementation anchor resolves correctly.

## Agent Plugin delivery

The installed plugin discovers `skills/axiom/SKILL.md` and its local
`references/` and `assets/`. `.agents/skills/axiom` is the canonical source;
`npm run test:skill` verifies complete tree equality and documentation/example
contracts. `com.github.copilot/agents/axiom.agent.md` routes the Axiom agent to these
same guides. Updating only a standalone home-directory skill would not update
the plugin. Updating repository content does not prove an already installed
plugin cache has refreshed.

Plugin version 0.6.2 versions these expanded instructions. The editor extension
remains 0.6.0; installation/discovery and checker capabilities are separate.
