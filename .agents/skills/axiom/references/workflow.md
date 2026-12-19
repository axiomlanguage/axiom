# Authoring, implementation and review workflow

## First inspect what exists

Read the user's actual request, existing project/module/contract files and the
relevant implementation. Find the existing ownership and names before choosing
new ones. Reuse imports and source anchors. A feature request is not permission
to create another product, repository, deployment or whole language feature.

Do not force all requests into the same artifact template. An architecture request
needs structural elements; an algorithm request needs behavior. A plan describes
work to perform, not an inventory of imaginary runtime components.

## Design an interface

Start with the user's action. Model its initial value, event and observable
result. For example, this view keeps the choice in one place.

```axiom
import { Column, Switch, Label, Flag } from "axiom:ui"

automatic: Flag = off

Column Output {
    Switch "Auto-select output" { checked = automatic }
    Label "Auto-select is $automatic"
}
```

Use `Input` with `text` for edits, `Switch` with `checked` for a flag,
and a `Button` with a `press` block for an explicit change. Assignments
in one press read the previous values. Build a reusable component with
a pure function returning library parts when the same layout recurs.

Run `axiom check` and render the named view. Try the control in the editor
and in each requested export. For the example, turn the switch on and off
and check the label both times. Check the actual layout at the target size.
A successful render alone says nothing about which events work.

If a control fails, test a smaller composition first. If the target still
cannot perform the action or the layout has a severe visual defect, keep
any custom rendering or host adapter local to that gap. Record what you
observed and what remains untested. Moving a whole page into a destination
or a separate web file still bypasses the model. Generated output from the
standard renderer is expected and should be regenerated from the source.

## Draft an algorithm the user can review

Start with input, result and effect sets. State meaningful states, not only the
happy path. Bind a value from the input domain and describe the path it follows:
normalize/compute, test a condition, invoke a helper, handle or forward its result,
and return. Show loops, intermediate values and failure exits where they affect
understanding. Keep helper internals abstract where their contracts suffice.

For every match, show the subject's known result domain immediately after `:`;
check nested headers independently against their helper contracts. Do not derive
that domain from the branches, since that would hide omitted cases. Prefer flat
prerequisite checks with failure returns and explicit no-op `pass` cases. Preserve
conditional evaluation and effect order. Keep genuine subalgorithms nested;
`pass` does not lift case-local bindings or skip later statements.

Use the accepted ASCII notation in [algorithms](algorithms.md) and its complete
examples. Until the checker supports that grammar, keep complete design files
in `@draft` and label the manual review. This delivers the requested logic without
pretending the current parser verifies it. It is not acceptable to replace the
algorithm with only `component Save { doc "Save the note" }`.

### Review example: save a note

| Input / subresult | Expected path | Result |
| --- | --- | --- |
| `null` | Do not normalize or persist | `invalid` |
| Draft, validation rejects | Normalize then validate; no persistence | `invalid` |
| Draft, valid, storage succeeds | Normalize, validate, persist | `saved` |
| Draft, valid, storage unavailable | Same validated path, forward failure | `unavailable` |

These rows review the proposal under its helper contracts. They do not prove
that the helpers exist or satisfy those contracts. Unspecified behavior, such as
normalization details or storage durability, remains explicitly unspecified.
An author can request `todo[refine]` at the selected detail; other abstract helpers
need no new task.

## Turning the proposal into implementation

Map the named operations into existing code instead of transcribing each Axiom block
into a new class/package/service. Keep the project's libraries and conventions.
A Axiom module describes cohesion, not a demand for a new runtime boundary.

For the save proposal, implementation review should check:

- The null/invalid routes cannot accidentally reach the write operation.
- Every match exposes its subject domain; a `pass` path reaches the following
  step, while a returned failure prevents later checks/effects.
- Validation sees the same normalized value that persistence receives.
- Success and unavailable results are returned or deliberately mapped as specified.
- External operations fit the declared allowed effects; no surprise email/network
  action is introduced under a storage-only contract.
- All terminal paths return an admitted result. For loops, include empty input,
  a skipped loop, exhausted retries and assumptions behind termination.

Do not assume every listed result must be observed in tests to make it reachable;
a declared codomain and an exact set of reachable results are different claims.
For numeric algorithms, also check the target runtime's representation and overflow.
For retries, review idempotency and failure classification rather than inventing
a universal retry policy from the teaching example.

Add targeted tests based on the cases and meaningful ordering/effect constraints.
For invalid input, check both the `invalid` result and that the operation skipped persistence.

## Link code to the existing contract

Place an optional link next to the real implementation:

```ts
// @axiom implements "../spec/note-saving.spec.axiom#NoteSaving.save"
```

The path is relative to the code file. Use the actual path and declaration name,
not a guessed project prefix. Do not create a fake `project` merely to make the
anchor target look formal. Warn on broken/ambiguous links; do not turn absent
implementations into mandatory coverage requirements for all abstract descriptions.

The included [TypeScript example](../assets/mini-project/save.ts) is intentionally
a throwing stub. Its valid anchor proves target resolution only. It must never be
reported as completed saving logic.

## Keep a useful work plan

A `.plan.axiom` can describe review, implementation and verification with a
`namespace` and ordinary status/order fields. It is not another application.
Use the [plan example](../assets/mini-project/delivery.plan.axiom) only when the
request benefits from a structured plan; do not create files/containers per
checkbox by default. Long implementation rationale stays linked Markdown.

Do not confuse these states:

- Intentional abstraction: enough information at this level; no automatic task.
- Explicit todo/refinement: requested work remains to be done.
- Missing reference: a definition is not available; independent checks continue.
- Proven supported contradiction: supplied values conflict under an understood rule.
- Unchecked statement: outside tool support or missing needed evidence.

Completing a task does not make every referenced abstract operation implemented.
A body appearing does not automatically close a refinement request. Review whether
the requested question was actually answered and whether callers still fit.

## Delivery checklist

Report the artifact's owner and purpose, the contracts/paths actually described,
parser-supported checks performed, any manual algorithm review, and the exact
implementation tests run. Mention unresolved assumptions without fabricating
placeholders to remove diagnostics. Do not invent a grade of overall correctness.

For plugin changes verify the entire canonical and distributed skill trees match,
all internal relative documentation links exist in an isolated installed copy,
checked examples expose the intended declarations/imports/anchors, and draft
examples remain explicit drafts with no claimed exports. A structural assertion
on example text is not an algorithm execution test.

Changes in `plugin.json`, `skills/axiom` and the Copilot agent affect agent
instructions. A repo update/PR is not proof that every already-installed plugin
cache has refreshed. Do not modify unrelated user caches or claim immediate fleet
activation. The plugin and the editor VSIX are separate installations.
