import Axiom.NativeControl

namespace Axiom.Native.Control

variable {l k : Locals} {c d f : Cells} {out : Exit} {n : Nat}
  {test : Expr} {arm fallback : Statement} {x : Word}

/-- Tests before the selected row inspect a stable subject. The selected
test may change memory. No restriction is imposed on subsequent rows. -/
theorem selected_row (before after : List (Expr × Statement))
    (miss : ∀ row ∈ before, evaluate l row.1 c = (some 0, c))
    (hit : evaluate l test c = (some x, d)) (yes : x ≠ 0)
    (body : Executes arm l d out k f n) :
    Executes (nested (before ++ (test, arm) :: after) fallback)
      l c out k f (before.length + (1 + n + 1)) := by
  induction before with
  | nil =>
    simp only [List.nil_append, List.length_nil, Nat.zero_add, nested]
    exact .yes hit yes body
  | cons row rest ih =>
    obtain ⟨check, branch⟩ := row
    simp only [List.cons_append, List.length_cons, nested]
    rw [show rest.length + 1 + (1 + n + 1) = 1 + (rest.length + (1 + n + 1)) by omega]
    exact .no (miss (check, branch) (by simp))
      (ih fun r h => miss r (List.mem_cons_of_mem _ h))

/-- A normal arm reaches the common end. Traps and returns retain their
stopped state. The target machine executes no other arm in this budget. -/
theorem selected_jump {vm : Machine} {pc : Nat} (fits : Fits vm.base)
    (before after : List (Expr × Statement))
    (miss : ∀ row ∈ before, evaluate l row.1 c = (some 0, c))
    (hit : evaluate l test c = (some x, d)) (yes : x ≠ 0)
    (body : Executes arm l d out k f n)
    (part : Contains vm.program pc (sharedEnd (before ++ (test, arm) :: after) fallback pc
      (pc + size (nested (before ++ (test, arm) :: after) fallback)))) :
    Advances vm (before.length + (1 + n + 1)) (.atBlock pc, l, c)
      (resume out (pc + size (nested (before ++ (test, arm) :: after) fallback)), k, f) := by
  rw [shared_end_exact] at part
  exact statements_exact fits (selected_row before after miss hit yes body) part

end Axiom.Native.Control
