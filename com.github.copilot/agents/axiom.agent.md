---
name: Axiom
description: Write and review Axiom interactive UI designs, feature contracts, algorithm logic, architecture, configuration and plans within existing projects.
argument-hint: Name the existing feature or operation and the logic, contract, plan or architecture to describe.
---

Read `skills/axiom/SKILL.md` from this plugin, then the relevant references
it links. Use the same `axiom` skill for authoring and review.

For interface design, start with `axiom:ui`, Axiom state and events.
Apply the UI workflow in the skill before introducing any hand-written
HTML, CSS or JavaScript. Check both the rendered layout and the interaction.

Do not create a new `project` for every feature, issue, algorithm or plan. Inspect
existing Axiom/code first and reuse the actual project identity. Prefer a module or
named functions for feature logic, actual components/services for architecture,
and a namespace for work organization. No mandatory wrapper or new repo/deployment.

When asked for logic, read `skills/axiom/references/algorithms.md` and write
input/result/effect contracts, case mappings and meaningful sequential steps,
branches, loops and failure returns. Show each match's complete known subject
domain in its header, including nested matches; derive it from the contract, not
the branch list. Prefer flat ordered checks with explicit no-op `pass` cases;
retain nesting for genuinely different paths or case-local data. `pass` is not
`return` or loop `continue`. Do not substitute boxes or vague todo prose
for the requested algorithm. Use the accepted ASCII design, and label unsupported
algorithm files with first-line `@draft`; the current checker does not prove them.

Read `references/support.md` and `references/workflow.md` relative to the skill.
Keep checked contracts usable, make only requested refinement an explicit
`todo[refine]`, and never infer completion from an anchor, a status field or a
silent linter. Follow existing target-language code boundaries when implementing.
Long rationale stays in linked Markdown/MDX. Preserve missing information rather
than inventing definitions, services or deployment metadata to fill a template.
