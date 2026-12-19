import Lean

/-!
# What a proof rests on

`#rests_on_nothing_assumed a b …` fails when one of the named theorems rests
on something that is assumed and not proved: a `sorry`, or an `axiom` of this
folder. The three that Lean itself is built on are allowed (`propext`,
`Classical.choice`, `Quot.sound`).

The keyword `axiom` of Lean assumes a statement without a proof. It has
nothing to do with the name of the language, and no file here uses it.
-/
open Lean Elab Command in
/-- Fails when a named theorem rests on something assumed. -/
elab "#rests_on_nothing_assumed " names:ident+ : command => do
  for name in names do
    let theorem_ ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo name
    for assumed in ← collectAxioms theorem_ do
      unless assumed ∈ [``propext, ``Classical.choice, ``Quot.sound] do
        throwError "{theorem_} rests on {assumed}, which is assumed and not proved."
