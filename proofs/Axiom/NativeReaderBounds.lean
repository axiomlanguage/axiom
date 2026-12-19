import Std

namespace Axiom.Native.ReaderBounds

/- The visit stack carries one bit per pending function. Assume the
   closed group really is strongly connected and all edges leaving it
   are resolved. Each such edge contributes the callee's host bit. -/
def needsHost (reachable : Nat → Nat → Prop) (usesHost : Nat → Bool) (f : Nat) : Prop :=
  ∃ callee, reachable f callee ∧ usesHost callee = true

theorem group_host (reachable : Nat → Nat → Prop)
    (transitive : ∀ a b c, reachable a b → reachable b c → reachable a c)
    (group : List Nat) (usesHost localBit : Nat → Bool) (f : Nat)
    (connected : ∀ g ∈ group, reachable f g)
    (sound : ∀ g ∈ group, localBit g = true → needsHost reachable usesHost g)
    (exits : ∀ h, reachable f h → usesHost h = true →
      ∃ g ∈ group, localBit g = true) :
    group.any localBit = true ↔ needsHost reachable usesHost f := by
  rw [List.any_eq_true]
  constructor
  · rintro ⟨g, member, bit⟩
    obtain ⟨h, edge, host⟩ := sound g member bit
    exact ⟨h, transitive f g h (connected g member) edge, host⟩
  · rintro ⟨h, edge, host⟩
    exact exits h edge host

theorem pending_slot (i : Nat) (positive : 1 ≤ i) (bounded : i ≤ 8191) :
    1175535 < 1180000 + i ∧ 1180000 + i < 1200000 := by omega

/-- A table charges all rows including the header before emitting cells.
    A refused table consumes no budget. -/
def charge (used cells : Nat) : Nat :=
  if cells ≤ 262144 - used then used + cells else used

theorem table_budget (costs : List Nat) (used : Nat) (bound : used ≤ 262144) :
    costs.foldl charge used ≤ 262144 := by
  induction costs generalizing used with
  | nil => exact bound
  | cons c cs ih =>
    rw [List.foldl_cons]
    apply ih
    unfold charge
    split <;> omega

theorem table_multiply (rows width : Nat) (r : rows ≤ 262144) (w : width ≤ 262145) :
    rows * width < 2^63 := by
  exact Nat.lt_of_le_of_lt (Nat.mul_le_mul r w) (by decide)

end Axiom.Native.ReaderBounds
