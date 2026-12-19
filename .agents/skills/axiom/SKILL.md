---
name: axiom
description: Write and review Axiom (.ax or .axiom) models, interactive UI designs, contracts, algorithms, architecture and plans. Use set-based notation and distinguish what the checker verifies from design.
---

# Axiom authoring

Use Axiom for structured specs, algorithm descriptions, contracts, architecture,
configuration and plans. Respect the user's requested format and the existing
repository. Axiom describes systems at the requested level of detail; it is not
just a project inventory, a checklist language or executable application code.

## Design interfaces with axiom:ui first

Build screens, menus and prototypes with `axiom:ui`. Declare state as
Axiom values. Bind controls to those values and write events such as
`press` in Axiom. Compose missing controls from library parts first.
Render the design and exercise its transitions in the intended viewer.

Use hand-written HTML, CSS or JavaScript, including a custom destination
or an external helper, only if a required interaction cannot be expressed
or the rendered result has a substantial visual defect. Verify the limit
with a small example. Isolate the exception, keep state and events in
Axiom, and explain the specific limitation. A minor styling difference
or convenience alone does not justify it. A standard renderer may emit
web code. See the [UI workflow](references/workflow.md).

## Keep this skill current

Use the bundled references directly in ChatGPT and Claude. When the user
asks for the Axiom workbench, inspect the available tools. With the ChatGPT
app, start from `axiom_examples`, open `axiom_open_workbench` for CAD or UI,
and use `axiom_shader_preview` for GLSL. A pending `axiom_render` request
still needs its returned image before you can describe it.

With only MCP, use `axiom_guide` if available. Start with `part: "model"`
and read references by their base name. Use `part: "problem-model"` for the
second skill and `part: "problem-model.axiom"` for its decision model.
The CLI has the same parts under `axiom guide --list`. Use only tools the
host offers. If there is no local Axiom installation, use the packaged
instructions and skip local updates. Say which checks you could run.

In a local development session with the installed command and access to
the Axiom repository, run this once when you start work with Axiom:

```sh
axiom update --skill
```

It brings the files of this skill, and of the skill `problem-model` that is
installed with it, to the newest version of the Axiom
repository, says which commit they are of, changes nothing when they are
current and deletes nothing. Read the files again when it wrote any. A command
that does not know `--skill` is older than 2026-12-11: run `axiom update`
once, which brings the command and the skill up to date. If the command still
does not know `--skill` after that, or there is no GitHub sign-in that may
read the repository, the skill stays as installed: go on with it and say so.
Do not run either command a second time in the same session.

## The model comes first

Axiom is an idea before it is a notation: models, maps between them and the
laws those maps keep. Read [the model of Axiom](references/model.md) before
anything else. In short:

- A **model** is a block of sets, maps and laws. An **atom** is a value
  without parts in its model; what has parts follows from how its set is
  written, and nothing is marked as atomic.
- A **law** is a map into `{true}`. One model **stands on** another when its
  values are written there and read back, and its maps are **carried**. The
  hierarchy is read from those laws.
- A **change** of a state is one map from state to state, seen whole.
- **No new words.** Write a concept as a set, a map, a law or a name a file
  declares. Never invent or propose a keyword. The words the checker reads
  today stay valid.

The model is accepted direction; much of it is not decided by the checker
yet. The reference says which part is which.

## Start with the existing subject, not a new project

**Do not create a `project` for every feature, algorithm, issue, plan or file.**
First inspect the existing Axiom files, implementation and task scope. Reuse the
actual application/project identity, existing names and relative imports.

| What is being described? | Default choice |
| --- | --- |
| A real application, product or system boundary | Existing `project`; introduce a new one only when that boundary is actually new |
| A feature or cohesive group of operations in that system | `module`, or just its named functions/sets |
| An actual architectural part or service | `component` or `service`; do not invent deployment boundaries |
| A work plan or purely organizational grouping | `namespace`, with tasks only where useful; not a fake project or component per checkbox |
| Input/output rules and behavior | Named sets and function contracts, plus algorithm detail when requested |
| Concrete settings | `config`, with values/references; repository/deployment metadata belongs to the real project |

Before authoring, read [the syntax reference](references/syntax.md). If the Axiom
repository is available, verify uncertain syntax against its current README,
`crates/axiom-core/src/parser.rs`, `crates/axiom-core/src/analysis.rs`,
`crates/axiom-core/src/imports.rs`, `crates/axiom-core/src/traceability.rs`, and tests. Source is
authoritative. Do not invent grammar from highlighting or a future design plan.

Declarations can stand at file level. No mandatory wrapper, no `spec` keyword,
and no new repository/deployment entry merely because a feature is being added.
`project` is not defined as exactly one Git repository or exactly one deployment.

Read [modeling](references/modeling.md) before choosing structure. For behavior,
**also read [algorithms](references/algorithms.md)** and describe the decisions,
state transitions and effects that explain how it works.

## Choose the smallest useful artifact

`.spec.axiom`, `.plan.axiom`, `.arch.axiom` and `.config.axiom` are optional filename roles
of the same language, not four mandatory outputs. A plain `.axiom` file can mix
these concerns. Extend an existing artifact where it fits. Do not move/rename
user files or duplicate an imported project's declaration to simulate extension.

Long rationale stays in `.md`/`.mdx`, imported with `import Guide from "./guide.md"`
and attached using `doc Guide`. Local `doc` text explains a nearby decision;
it is Markdown (`Doc = Markdown` in `axiom:languages`, docs/sketch/53-languages.axiom).
A required Markdown plan index stays a wrapper linking Axiom; preserve existing
plans and repository conventions. A feature plan may be a namespace, not a new
project. See the [checked feature example](assets/mini-project/).

Import everyday words from the standard library instead of declaring them
again: effects from `axiom:effects` (`Files`, `Network`, `Process`, `Terminal`,
`Display`, `Input`, `Human`, `Secrets`, `Clock`, `Random`), values from
`axiom:values` (`Color`, `Url`, `Path`, `Version`, `Revision`, `Bytes`,
`Duration`, `Status`), network values from `axiom:net` (`Hostname`, `Domain`,
`IPv4`, `Cidr`, `Port`, `Endpoint`), and a roadmap's `State`, `Lifecycle` and
`License` from `axiom:project`. Declare an effect or a set yourself only when
the library has none for it.

## Use the agreed language, without inventing checker support

Read [syntax](references/syntax.md) and [support levels](references/support.md).
There are two distinct authoring paths:

- **Checked structural subset:** declarations, contracts, config values, imports,
  documentation references and traceability links. Use this for navigable models.
- **Accepted algorithm design:** ASCII case mappings and sequential bodies,
  `let`/`var`, `match expression: Domain`, `pass`, `if`/`else`, `for`/`while`,
  `return` and `todo[refine]`.
  Teach and write this when behavior is requested. The current 0.6 checker does
  not fully understand it. Put standalone algorithm-design files in first-line
  `@draft` mode, and report that they are unvalidated. This is not a reason to
  omit the algorithm or reduce it to a task list.

`@draft` disables analysis for the **whole file**, including exported definitions,
completion and semantic tokens; only lexical coloring remains. Never add it to
an existing shared checked file merely to quiet diagnostics. A separate draft
can import a checked contract and document which operation it elaborates, but
is not itself a checked extension of that contract. Keep checked contracts usable.
Only actual source/tests establish newly supported behavior, not missing errors.

## Describe the logic

Every intended function contract names input set, result set and allowed effects:

```text
save: Draft | {null} -> {saved, invalid, unavailable} ! {Storage}
```

An invocation handles **one element** of the input domain. `Draft | {null}` is a
union; it is not the finite set containing the *name* `Draft`. No optional argument
list replaces this contract. Use ordinary keyboard-typable ASCII: `->`, `=>`,
`in`, `|`, `&`, `\`, `{}`, `Natural`, `Integer`. Prose may contain Unicode.

The accepted case body names a value and describes its path:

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

This excerpt is **target syntax**, not a claim that it is checked. The complete
[save design](assets/algorithms/save.axiom) includes its domains and `@draft` marker.
[More worked algorithms](assets/algorithms/README.md) cover accumulation, bounded
retries, conditional branches and selective refinement.

Explain meaningful input cases, intermediate values, branch decisions, failure
results and returned values. All declared inputs must be accounted for; do not
hide missing paths in an invented catch-all. Overlaps have no implicit first-match
rule. Forwarding an allowed result with `return persist(x)` is handling; no identity
match is necessary. `return` exits the entire function. `var` permits local change;
local, non-escaping mutation alone is not an external effect. `! {}` describes a
pure contract, not automatically proven purity.

At **every match**, including nested ones, show the subject's full known result
set as `match expression: {states} { ... }`. Obtain it from the helper contract,
not the existing branches. An unknown contract leaves that annotation unverified;
never hide an omitted case by shrinking the header. For non-finite/opaque domains,
show the actual domain expression rather than inventing states.

Prefer flat, sequential early-return checks over nested success branches. Use
`pass` for an explicitly handled no-op case, then continue the normal sequence.
`pass` is not `return`, loop `continue`, fallthrough or an implicit result. Keep
nesting when different paths or case-local bindings require it. These are authoring
rules for the accepted design, not a claim of newly implemented parser support.

Keep input coverage, result compatibility, effect compatibility, termination and
implementation conformance separate. Do not call a function surjective merely
because its signature lists the result domain. See the algorithm guide for the
complete design-to-code review and unsupported-syntax boundaries.

## Refine only what is requested

An abstract operation with a useful contract is allowed. It does not automatically
need a todo or a new implementation. Requested refinement is workflow metadata:

```text
todo[refine] "Describe write failures and when data becomes durable."
```

This modifier is accepted design, not implemented task semantics. It neither
executes nor changes the contract. Mark only the selected part and the concrete
question to answer. Do not introduce a separate `refine` operation, invent todos
for all abstract calls, or mark a request completed just because a body exists.
When refining, keep the operation's identity and external contract; change a
contract only deliberately and review its callers.

## Connect specification to implementation

Read [workflow](references/workflow.md) when planning, implementing or reviewing.
Map the named operations to the existing target-language code and architecture;
Axiom does not force new services, projects, wrappers or dependencies. Follow the
specified order, state mapping and effects. Preserve alternative implementations
that meet the same contract. Use an exact relative `@axiom implements` comment where
helpful; it checks target identity, not function signatures, effects or behavior.
Evidence comes from inspected code and relevant tests, not from a resolving link,
a green editor, an arbitrary `verified` field or the existence of a draft.

Missing definitions/imports and unfinished descriptions remain visible information,
not fabricated declarations. Concrete supported contradictions are errors. Profile
and implementation-link warnings are distinct from proven contract failures.
Unknown analysis stays unknown. Configuration/doc imports never execute code,
MDX, HTML, commands, lookups or deployments.

## Verify and deliver

When a parser is available, analyze all involved files in the same workspace
scope. Check expected declaration paths, import targets, resolved dependencies,
and exact intended findings, not only the absence of errors. Use the existing
Axiom tests as API examples. The native Rust CLI supports `axiom check .`,
`axiom check path.axiom`, and `axiom check . --json`, without Node.js or VS Code at
runtime. Exit 0 means no language errors, 1 means language errors, and 2 means
usage/I/O/encoding/discovery-limit failure. Missing pieces remain informational,
and implementation anchors produce warnings. Exit 0 does not validate unsupported
syntax or draft contents. JSON ranges are zero-based UTF-16 offsets.

A file check reads transitive relative imports within its workspace root; use a
directory check for legacy `.pseudo` workspace namespaces. Symlink sources and
out-of-root imports are rejected. See the repository README for the discovery
exclusions and limits. Validation never executes or rewrites source/documents.

When working in the Axiom repository, run `cargo test --workspace`,
`npm run check`, and `npm run test:skill`;
follow its AGENTS.md for additional checks. In another repository, use its
available validator and tests. If validation is unavailable, say so and report
manual review separately from parser evidence.

Check exact declarations, roles, imported targets, intended findings and no source
changes, not just an absence of red squiggles. For draft algorithms, describe the
manual path review and open assumptions separately from automated parser tests.
Do not claim graph coverage for draft bodies: the current graph is structural.

In the Axiom repo run `cargo test --workspace`, `npm run check`, `npm run test:skill`,
the applicable Extension Host checks and packaging per AGENTS.md. Elsewhere use
`axiom check` and repository tests for the supported subset; Axiom is not an executable
compiler for the accepted algorithm design.

The plugin loads `skills/axiom`, while `.agents/skills/axiom` is the
canonical authoring source. Keep their complete trees byte-identical, including
all references and assets. Do not fix only a local installed copy. The Copilot
agent entry must route to these same guides. Plugin distribution and VSIX/editor
capabilities are separate; changing instructions does not upgrade the language.

## Reading a file as a stream

An Axiom file can be shown in two surfaces of one tree: `braces` (the stored
form, what `axiom fmt` writes) and `lines` (every line complete; `at <path>`
says where the next lines go, nothing is closed). `axiom view <file> --as lines`
prints the stream form; `axiom view <file> --from lines` reads a stream text and
prints the stored form. Only the stored form is saved. The grammar is
`docs/surfaces.md` in the Axiom repository; `@draft` files are not translated.
A value may point to another value instead of repeating it: `pad: Space = ->
shape.gap` (`→` is the same arrow). `verify` follows the pointer and requires
the value it names to belong to the annotated set. Use sets for anything that
must stay consistent (a scale of spaces, a list of colour names) and annotate
each value with its set. `.ax` is the short spelling of `.axiom`.
`axiom serve [folder]` opens an editor in the browser with the nested, the
indented and the stream view, synced
and saved while the text reads and has no error. To show someone a text that
is in no file, give them a playground link: `<editor address>/#play=<base64url
of the UTF-8 text, without padding>`; the page checks and shows it at once and
writes nothing.
`axiom mcp` is the checker as an MCP server for a program that has no shell:
`axiom_check`, `axiom_show`, `axiom_format` and `axiom_generate` do on a text
it is handed what `axiom verify`, the editor, `axiom fmt` and `axiom gen` do on
a file, and `axiom_guide` hands over this guide. `axiom_show` is for a text the person should read: a
program that shows views draws it in colour with what was found.

While you work in a folder that an editor serves, say what you are doing, so
the people at the editor see it beside the files: `axiom say "<what you do>"
--as <id> --for <person> --on <file>:<line>`, again when it changes, and
`axiom say --leave --as <id>` when you stop. Pick one id for the session
(letters, digits, `.`, `_`, `-`). It is a statement, not a check: exit 2
means no editor answers (`--to` or `AXIOM_EDITOR` names one that is not at
`http://127.0.0.1:4870`), which is no fault of your work, so go on. A session
whose harness already runs `axiom say --hook` is listed without this.

## The settings of a folder

A folder says how its files are written in `Axiom { }` of a file
`axiom.axiom` (or `axiom.ax`) at its root: `surface` (`braces` or `lines`, the
form its files are shown in), `language` (`en` or `de`, the language of
comments, `doc` and `todo` texts), `files` (a regular expression every file
name has to match) and `names` (the case of declared names by what they are:
`set`, `function`, `member`, `value`, `field`, `structure`; each
`PascalCase`, `camelCase`, `snake_case` or `UPPER_CASE`). Read that file
before you write in a folder and follow it: `axiom check` reports a name in
another case (`name-case`) and a file name that does not match (`file-name`)
as errors, and a text in another language (`language`) as a warning. A folder
without the file is held to nothing. There is no spellchecker and no surface
nested by indentation; do not write settings for them.

## In the Axiom repository itself

The DotNaos/axiom repository describes and plans itself in its own language.
These rules apply there and nowhere else:

- No CI/CD and no issues, milestones or projects on the forge. Everything about
  the project is a file in the repository.
- `README.axiom` is the description of the project: its parts, its commands
  and its working rules as `config Rules`. `work.axiom` is the open work: one
  namespace per piece of work, `doc` for goal and acceptance, `todo` for what is
  still open. `roadmap.axiom` is the order: one stage per state of the project,
  with what it has to show, its `state` and the stages it `uses`. Add to these
  files instead of opening an issue.
- A design that is not accepted yet is a `@draft` sketch under `docs/sketch/`.
- Before a change reaches `main`, run `axiom check .`, `axiom fmt . --check` and
  the checks in the README's development section locally, and say what ran.
- No pull requests: commit on `main` and push it directly once those checks pass.
- `main` only moves forward: no force push, no deletion.
