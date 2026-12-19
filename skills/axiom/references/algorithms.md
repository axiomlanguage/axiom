# Writing algorithm logic in Axiom

This guide documents the **accepted algorithm design**, not new compiler support.
The current 0.6 editor checks the subset in [syntax](syntax.md); it does not fully
parse/validate the case-body language below. Do write useful algorithm descriptions
when requested. Do not replace the requested behavior with a project inventory.
Use first-line `@draft` for complete algorithm-design files as in the bundled
[worked examples](../assets/algorithms/README.md). Their semantics are reviewed by
the author/agent, not proven by the current checker.

## 1. State the contract before the steps

```text
f: Input -> Result ! Effects
```

The function receives **one value from `Input`**. `Input` is a domain, not a
collection argument by itself. A call receiving several conceptual inputs can
use a named aggregate input set; field/tuple destructuring syntax is not settled
by this guide. Do not replace the domain with `arg?` parameters or invent a record
syntax and call it supported.

```text
SaveInput = Draft | {null}
SaveResult = {saved, invalid, unavailable}
save: SaveInput -> SaveResult ! {Storage}
```

`Draft` denotes a set of possible draft values, while `{null}` is a singleton.
`{Draft, null}` would not mean the same thing: finite braces list state/value
members, not a union of a set and a value. A bare state such as `saved`
has no hidden payload. Model payload-carrying states explicitly when needed;
never assume a state tag secretly contains a record.

Every intended function specifies input, output and effects, even a helper left
abstract. Missing annotations are still editable incomplete information in the
current tool, not a reason to fabricate a contract. `! {}` describes a pure
operation. Effects are an allowed upper bound; do not add an unknown effect or
silently treat an external call as pure.

## 2. Map the input cases, then describe each path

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

`draft in Draft` binds the actual incoming value. It is not a second signature,
a loop over all drafts, or a request to pass the set itself. The two outer cases
cover `Draft | {null}`, assuming `Draft` is the non-null draft domain described
by the contract. State that assumption where a nominal/opaque domain requires it.

The right side of `=>` may be an expression or a sequential block. A short **outer
function case** `null => invalid` abbreviates a block returning `invalid`. Inside
statement-form `match`, use explicit `return` when exiting the function, so a
branch performing local work can continue after the match without ambiguity.
Do not infer evaluation order between separate outer cases; only the matching
case handles that input. Within its block, steps are described in source order.

The standalone [save example](../assets/algorithms/save.axiom) includes contracts
for `normalize`, `validate` and `persist`. Their bodies may remain abstract.
`normalize` returning `Draft` does not silently establish that the result is valid;
`validate` explicitly determines the next case.

### Show the subject's full domain at every match

The accepted spelling is `match expression: Domain { ... }`. For a known finite
result set, write its members directly in the header so review does not require
jumping to another definition. This applies independently to **every nested
match**, not just the outermost decision:

```text
match weather(day): {dry, wet} {
    wet => return indoor
    dry => {
        match energy(day): {high, low} {
            high => return walk
            low => return rest
        }
    }
}
```

The complete [activity example](../assets/algorithms/activity.axiom) supplies the
contracts. `dry` describes the weather outcome; it does not preselect the energy
outcome. The inner header therefore still exposes `{high, low}` in full.

The annotation describes the **matched expression's result domain**, not the
function's returned result set. It is not a cast, a filter, an executable check
or a way to omit inconvenient states. Read the helper's contract first, including
any justified refinement at that location. The header should describe that domain,
not merely repeat whichever branches the author happened to write. For example,
if `weather` declares `{dry, wet}`, writing only `{dry}` in the header does not
remove the obligation to handle `wet`. Likewise, a complete header without a
`wet` branch exposes an unhandled case.

For an opaque, large or non-finite domain, show its meaningful domain expression
or alias rather than inventing a finite enumeration. `Item | {null}` is different
from `{Item, null}`. If the expression's contract is unavailable, mark the local
annotation/coverage as unverified; do not infer completeness from the branch list.
A future editor can offer contract-derived annotations or hints, but no automatic
insertion, equality check or inlay-hint implementation is delivered by this guide.

### Keep simple prerequisite checks flat

When a case only allows the next operation to proceed, write `pass` instead of
nesting the rest of the algorithm under that case. In the accepted design, `pass`
is an explicit no-op: the case is deliberately handled without an action there.
Execution then follows the normal sequence of statements. It is **not `return`,
not loop `continue`, not `break`, and not fallthrough into another match case**.
Statements after `pass` in the same branch still run; at the end of that branch,
execution resumes after the match. It is not a wildcard or an implicit success
value. A later statement must still return a result on every terminal path.

The save example above returns early for invalid input and calls `persist` once
after the match. The separate [tea example](../assets/algorithms/tea.axiom) has two
ordered prerequisite checks with explicit result domains and then pours the tea.
The later check is not evaluated after an earlier failure. Do not replace ordered
checks with an eager tuple of calls or accidentally change their effect order.

Use nesting when different outcomes really need different subalgorithms, as in
activity selection, or when a nested scope owns data required by that path. A
binding local to a case does not automatically escape its scope because a branch
uses `pass`. Flattening must preserve those dependencies and evaluation order.
The rule is **flat prerequisites, nested alternative algorithms**, not a ban on
nesting or a requirement to split each check into another helper.

The `: Domain` header and `pass` belong to the accepted algorithm design. Their
full parser, exhaustiveness and editor support are still pending. Keep that
boundary explicit without removing the useful detail from the description.

## 3. Intermediate values, conditions and loops

| Construct | Intended behavior |
| --- | --- |
| `let x = expression` | Bind an immutable local intermediate result |
| `var x = expression` | Bind an explicitly mutable local |
| `x = expression` | Update that mutable local; no implicit variable creation |
| `match expression: Domain { ... }` | Show the subject domain locally and handle all its cases |
| `pass` | Explicit no-op; normal sequential execution continues, without exiting a function or loop |
| `if condition { ... } else { ... }` | Branch on a condition; both paths must be considered |
| `for item in values { ... }` | Visit elements of the actual collection value |
| `while condition { ... }` | Repeat while the condition holds |
| `return expression` | Exit the entire function, including nested loops/matches |

Bindings stay local to their block/case; sibling cases do not share their locals.
This is intended scope semantics, not a claim about today's partial body parser.
Prefer returning from all terminal paths rather than inventing implicit `null`,
implicit success or a last-expression-return rule for blocks. No `break`/`continue`,
async/await, exception or concurrency semantics are introduced by this guide.

An accumulator illustrates the difference between a domain and a collection:

```text
sum: List(Natural) -> Natural ! {} = {
    values in List(Natural) => {
        var total = 0
        for value in values {
            total = total + value
        }
        return total
    }
}
```

The function accepts one finite list from `List(Natural)`. For an empty list,
`total` remains zero. Repeated entries are counted; this is a list, not a set.
The accumulator is private and does not escape, so its mutation alone requires
no external effect. A real target-language implementation must separately consider
numeric limits/overflow and the concrete list representation.

A conditional example is in [clamp.axiom](../assets/algorithms/clamp.axiom): negative
integers become zero, all others are returned. The branch refines what is known
about the value; the current checker does not prove arithmetic refinements.

## 4. Results and subcalls must fit their caller

`return persist(normalized)` already handles the call's `{saved, unavailable}`
results by forwarding them. Do not create redundant `saved => saved` and
`unavailable => unavailable` branches merely to look exhaustive. Use `match` when
you actually inspect, transform or recover from the result.

Review these questions separately:

1. **Input coverage:** does every declared input have a path? A missing `null`
   case is not excused by the user's choice to keep helper internals abstract.
   Check every match header against the subject contract, independently of its
   branch list; inner matches need their own domains.
2. **Overlap:** could two cases handle the same input? There is no implicit
   first-match-wins rule. Make the partition explicit; do not rely on ordering.
3. **Return paths:** can a path fall off a block without a result? Consider empty
   loops, skipped branches and retries exhausted, not only the happy path.
4. **Result membership:** is each returned value in the stated result domain?
   The declared union of branch-result sets is not proof that every such result
   is actually reachable. Do not promise surjectivity or an exact runtime image.
5. **Effects:** do subcalls fit the caller's allowed effect set? A helper declaring
   `Storage` cannot be called by a supposedly pure caller without addressing that
   contract. General effect handling/propagation is still future tooling.
6. **Termination and conformance:** do the loops finish under their assumptions,
   and does real code follow the description? These are not consequences of a
   finite input case list or a resolving implementation anchor.

For the save example, manually list `null -> invalid`, non-null invalid draft
`-> invalid`, valid draft and successful persistence `-> saved`, and valid draft
with unavailable persistence `-> unavailable`. That is a review of the proposed
contracts, not an execution result. An unknown helper contract leaves dependent
checks open instead of justifying invented successful behavior.

For `save`, the branches' declared result sets combine as
`{invalid} | {saved, unavailable} = SaveResult`. Review missing or extra declared
outcomes against the intended contract coverage, separately from proving that
every outcome is reachable in real execution. Do not silently broaden a caller
to accept an unexpected result.

Set operators describe sets: `A | B`, `A & B`, `A \ B`. Do not turn `B() | C()`
into an implicit concurrent call, pipeline, boolean OR or nondeterministic choice.
Runtime choice/probability operators require their own defined semantics.

## 5. Refinement is local workflow, not a new function identity

A contract-only `persist` can be entirely sufficient in `save`. Add detail only
where useful or explicitly requested. Refining it should not create another
product, a `persistDetailed` sibling or a cascade of mandatory helper todos.

The [persistence example](../assets/algorithms/persist.axiom) elaborates the **same
intended operation**: encode once, try writing at most three times, return on
confirmed durable success, and return `unavailable` after exhaustion. The helper
contracts remain abstract. Its example assumes retries are idempotent; that is
not a universal storage policy. `durable` is a specified helper outcome, not
proof about a real storage system.

The selected detail request is written at its relevant location:

```text
todo[refine] "Describe write failures and when data becomes durable."
```

It marks outstanding work only because the author asked for that work. It is not
an executable step, a separate `refine` operation, or evidence of broken logic.
Other abstract operations receive no automatic task marker. A body existing does
not resolve the question by itself. Review the requested details before removing
or completing a todo. The current `@draft` file does not yield machine-extracted
todo markers; do not promise that editor behavior yet.

## 6. Keep checked contracts usable during drafting

Today `@draft` applies to the entire file. Its contents have no checked exports,
semantic navigation or completion. Do not put a widely imported checked project
into draft mode to add one experimental body. There is no implemented per-body
opt-out or partial-class merge to rely on.

One practical authoring arrangement is a checked feature contract and a separate
draft algorithm description, with a short link/rationale explaining that it
elaborates the existing operation. Import needed sets/contracts **into the draft**;
do not depend on definitions **exported from the draft**. Avoid maintaining two
independent contracts: keep a reference to the authority and review any repeated
signature against it. The standalone examples here are teaching files, not several
production implementations that must be kept in sync.

When later language support arrives, removing `@draft` must follow review against
the actual parser and tests. A silent checker does not establish that loops,
coverage, effects or generics were understood.

## 7. From Axiom to code

Map each path to the existing target language and module boundaries. Preserve the
input partition, validation order, early returns, subcall outcomes and declared
external effects. Choose idiomatic code, not a literal new wrapper for every Axiom
block. Derive tests for all meaningful cases, including empty collections, failures
and exhausted retries; use mocks only at genuine external boundaries.

Do not replace the entire spec with vague text such as `todo "Implement saving"`
when the user asked to see the algorithm. Conversely, do not expand all abstract
helpers into low-level implementation details without a request. Present the level
of detail the user needs and leave other contracts intentionally abstract.

See [workflow](workflow.md) for anchors, review criteria and completion evidence.
The algorithm contract describes the agreed design. An executable Axiom
implementation is still pending.
