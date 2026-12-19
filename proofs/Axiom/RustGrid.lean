import Axiom.NativeGrid
import Axiom.SurfacePlan

/-! The native cell offset and the emitted Rust index for an admitted
grid. Assume a checked positive product and a trusted backing length.
This does not verify code generation or Rust allocation. -/
namespace Axiom.Native.RustGrid
open Grid

def checked (r : Region) (length x y : Nat) : Option Nat :=
  if length = r.area ∧ x < r.width ∧ y < r.height then some (r.offset x y) else none

theorem admitted (r : Region) (length x y i : Nat) (cap : r.area ≤ 1048576)
    (hit : checked r length x y = some i) :
    i < length ∧ i < 1048576 ∧ i = y * r.width + x := by
  unfold checked at hit
  split at hit
  · rename_i guard
    obtain ⟨same, column, row⟩ := guard
    have := row_major r column row
    cases hit
    exact ⟨same.symm ▸ this, Nat.lt_of_lt_of_le this cap, rfl⟩
  · contradiction

theorem matches_native (r : Region) (x y : BitVec 64) :
    (checked r r.area x.toNat y.toNat).map (r.first + ·) = r.index x y := by
  simp only [checked, Region.index, true_and]
  split <;> rfl

/-- The indentation stack uses the first row of a 256 by 1 grid. -/
theorem stack_access {cols : Nat → Nat} {depth : Nat} (ok : SurfacePlan.valid cols depth) :
    checked ⟨0, 256, 1⟩ 256 depth 0 = some depth ∧
    (checked ⟨0, 256, 1⟩ 256 (depth + 1) 0 = some (depth + 1) ↔ depth < 255) ∧
    checked ⟨0, 256, 1⟩ 256 depth 1 = none := by
  have := ok.1
  simp [checked, Region.area, Region.offset, this]

/-- The decimal conversion uses two independent 151-word scratch
banks between the active Rust effect table and inline result index. -/
theorem decimal_scratch {i j : Nat} (a : i ≤ 150) (b : j ≤ 150) :
    1230025 < 1230100 + i ∧ 1230100 + i < 1230300 + j ∧
    1230300 + j < 1240000 := by omega

end Axiom.Native.RustGrid
