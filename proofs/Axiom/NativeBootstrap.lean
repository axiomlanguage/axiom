/-!
# Reproducing a compiler

Fix a snapshot and a target. Each function includes all inputs from
its environment, so the model assumes that repeating a build on those
inputs is deterministic. In particular a change of assembler, link
flags or compiler sources starts a new comparison.
-/
namespace Axiom.Native.Bootstrap

def builds {α : Type} (step : α → Option α) (first : α) : Nat → Option α
  | 0 => some first
  | n + 1 => (builds step first n).bind step

/-- The first generation may still have the parent's instruction
    selection. A stable pair in the following generations is enough. -/
theorem reproducible {α : Type} {step : α → Option α} {candidate output : α}
    (produced : step candidate = some output) (checked : step output = some output)
    (n : Nat) : builds step candidate (n + 1) = some output := by
  induction n with
  | zero => exact produced
  | succ n ih => rw [builds, ih]; exact checked

/-- Assembly equality suffices even when the seed was a module or
    a different executable. Reassemble before every compilation. -/
theorem native {Image Listing : Type}
    (assemble : Listing → Option Image) (compile : Image → Option Listing)
    {first final : Listing} {compiler next : Image}
    (linked : assemble first = some compiler)
    (produced : compile compiler = some final)
    (relinked : assemble final = some next)
    (matched : compile next = some final)
    (n : Nat) :
    builds (fun text => (assemble text).bind compile) first (n + 1) = some final := by
  apply reproducible
  · simp [linked, produced]
  · simp [relinked, matched]

/-- If an assembly or compilation fails, later stages cannot recover
    inside this chain. Choosing another seed starts a separate chain. -/
theorem failure {α : Type} {step : α → Option α} {first : α} {n : Nat}
    (failed : builds step first n = none) (more : Nat) :
    builds step first (n + more) = none := by
  induction more with
  | zero => exact failed
  | succ m ih => rw [Nat.add_succ, builds, ih]; rfl

/-- Two different trusted parents which reach the same fixed point
    give the same observable output at every later build. -/
theorem agreement {α β : Type} {step : α → Option α} {left right result : α}
    (a : step left = some result) (b : step right = some result)
    (checked : step result = some result) (observe : α → β) (i j : Nat) :
    (builds step left (i + 1)).map observe = (builds step right (j + 1)).map observe := by
  rw [reproducible a checked, reproducible b checked]

end Axiom.Native.Bootstrap
