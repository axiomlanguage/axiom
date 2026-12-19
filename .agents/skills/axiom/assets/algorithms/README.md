# Worked algorithm designs

These standalone `.axiom` files use the user-approved ASCII algorithm notation.
Every file starts with `@draft`: the current checker does not validate its body,
exports or case/effect coverage. The examples are **design documents, not executable
Axiom programs**. Their tests check explicit draft packaging and source structure,
not numerical execution or behavior proofs.

| Example | What to learn | Manual review cases |
| --- | --- | --- |
| [save.axiom](save.axiom) | Input-set partition, sequential `let`, explicit match domain, flat `pass` continuation, direct result forwarding | Null; invalid draft; valid + saved; valid + unavailable |
| [sum.axiom](sum.axiom) | One list as input, mutable local accumulator, `for`, pure effect set | Empty list; repeated values; several values |
| [persist.axiom](persist.axiom) | Refining one operation, `while`, finite retry bound, explicit match domain, no-op failed attempt, one selected todo | Durable first attempt; later success; all three attempts fail |
| [clamp.axiom](clamp.axiom) | `if`/`else` and branch-refined integer domain | Negative input; zero; positive input |
| [tea.axiom](tea.axiom) | Flat ordered prerequisite checks, explicit domains, `pass`, final operation | Low water skips heat/pour; heater unavailable skips pour; hot water reaches pour |
| [activity.axiom](activity.axiom) | Meaningful nesting with a separate full domain at each decision | Wet skips energy check; dry/high chooses walk; dry/low chooses rest |

Every match header states the matched helper's complete declared finite result
set, including the nested activity decision. `pass` means no operation at that
point, not a jump over later statements or an implicit return. These small new
scenarios are fictional teaching examples, not application integrations.

Only `persist` contains an explicit requested `todo[refine]`. Abstract helper
contracts in the other files do not automatically create todos. No example creates
a `project` for the algorithm. Numbers and runtime details are pedagogical, not
configuration for an existing product.

Read [algorithms](../../references/algorithms.md) for the intended semantics and
[support](../../references/support.md) for the tooling limits. Keep production
contracts authoritative in their existing files; do not copy these examples into
multiple independent definitions of a real operation.
