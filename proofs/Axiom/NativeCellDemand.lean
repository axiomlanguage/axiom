import Axiom.NativeFlow
import Axiom.NativeGuards

/-!
# Which emitted instructions need cells?

The pass for native assembly visits every verified row. It does not prune
unreachable functions. Model cell 69 as the three states 0, 1 and 2.
The second check compares the actual flow and assembly with each other.
It assumes the two input files describe the same translation. Layout
selection from effects is the separate storage selection theorem.
-/

namespace Axiom.Native.CellDemand
open Flow Guards

def uses (r : Row) := r.op == 38 || (r.op == 15 && (r.a == 3 || r.a == 4))

def step (mark : Nat) (r : Row) : Nat :=
  if r.op = 38 then 1
  else if r.op = 15 ∧ (r.a = 3 ∨ r.a = 4) ∧ mark = 0 then 2 else mark

theorem one (k : Nat) (bound : k ≤ 2) (r : Row) :
    step k r ≤ 2 ∧
    (step k r = 1 ↔ k = 1 ∨ r.op = 38) ∧
    (step k r ≠ 0 ↔ k ≠ 0 ∨ uses r = true) := by
  simp only [uses, Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq, step]
  split <;> grind

theorem scan_rows (k : Nat) (bound : k ≤ 2) (rows : List Row) :
    let last := rows.foldl step k
    last ≤ 2 ∧ (last = 1 ↔ k = 1 ∨ ∃ r ∈ rows, r.op = 38) ∧
    (last ≠ 0 ↔ k ≠ 0 ∨ ∃ r ∈ rows, uses r = true) := by
  induction rows generalizing k with
  | nil => simp [bound]
  | cons r rest ih =>
    obtain ⟨b, ws, need⟩ := one k bound r
    have result := ih _ b
    simpa [ws, need, or_assoc] using result

theorem allocation (rows : List Row) :
    (rows.foldl step 0 ≠ 0 ↔ ∃ r ∈ rows, uses r = true) ∧
    (rows.foldl step 0 = 1 ↔ ∃ r ∈ rows, r.op = 38) := by
  have h := scan_rows 0 (by decide) rows
  simpa using And.intro h.2.2 h.2.1

def agree (target : Platform) (rows : List Row) (lines : Lines) :=
  cellsMatch target lines && (needsCells lines == rows.any uses) &&
    (WorkspaceWindows.needed lines == rows.any (·.op == 38))

theorem agreement {target : Platform} {rows : List Row} {lines : Lines}
    (ok : agree target rows lines = true) :
    (needsCells lines = true ↔ rows.foldl step 0 ≠ 0) ∧
    (WorkspaceWindows.needed lines = true ↔ rows.foldl step 0 = 1) ∧
    (if rows.foldl step 0 = 0 then ∀ l ∈ lines, l.contains "AxCells" = false
     else lines.countP cellSite = 1 ∧
       cellDeclaration target.mac (layout target lines) <+: atCells lines) := by
  simp only [agree, Bool.and_eq_true, beq_iff_eq] at ok
  obtain ⟨⟨valid, cells⟩, service⟩ := ok
  have cf : needsCells lines = true ↔ rows.foldl step 0 ≠ 0 := by
    rw [cells, List.any_eq_true, (allocation rows).1]
  have wf : WorkspaceWindows.needed lines = true ↔ rows.foldl step 0 = 1 := by
    simp [service, List.any_eq_true, (allocation rows).2]
  refine ⟨cf, wf, ?_⟩
  split
  · rename_i absent
    have miss : needsCells lines = false := Bool.eq_false_iff.mpr (by simp [cf, absent])
    simpa [cellsMatch, miss] using valid
  · rename_i present
    simpa [cellsMatch, cf.mpr present, List.isPrefixOf_iff_prefix] using valid

end Axiom.Native.CellDemand
