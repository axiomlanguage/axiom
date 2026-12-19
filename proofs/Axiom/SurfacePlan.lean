import Std

/-! Column stack of readIndent in compiler/surface-plan.ax.
The local grid returns the last column saved at each level.
The file starts at column zero. Rows here are logical statements,
after classification of comments, continuations and blank lines. -/
namespace Axiom.Native.SurfacePlan

def valid (cols : Nat → Nat) (depth : Nat) : Prop :=
  depth < 256 ∧ cols 0 = 0 ∧
  ∀ i j, i < j → j ≤ depth → cols i < cols j

def push (cols : Nat → Nat) (depth width i : Nat) :=
  if i = depth + 1 then width else cols i

theorem save {cols : Nat → Nat} {depth width : Nat}
    (ok : valid cols depth) (space : depth < 255) (deeper : cols depth < width) :
    depth + 1 < 256 ∧ valid (push cols depth width) (depth + 1) := by
  refine ⟨by omega, by omega, by simp [push, ok.2.1], ?_⟩
  intro i j lt live
  have before : i ≠ depth + 1 := by omega
  simp only [push, if_neg before]
  split
  · by_cases eq : i = depth
    · exact eq.symm ▸ deeper
    · exact Nat.lt_trans (ok.2.2 i depth (by omega) (by omega)) deeper
  · exact ok.2.2 i j lt (by omega)

def retreat (cols : Nat → Nat) (width : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => if width < cols (n + 1) then retreat cols width n else n + 1

theorem closing (cols : Nat → Nat) (base : cols 0 = 0) (width depth : Nat) :
    let k := retreat cols width depth
    k ≤ depth ∧ cols k ≤ width ∧ ∀ i, k < i → i ≤ depth → width < cols i := by
  induction depth with
  | zero =>
    simp [retreat, base]
    intro i lt eq
    omega
  | succ n ih =>
    dsimp only
    rw [retreat]
    split
    · refine ⟨by omega, ih.2.1, ?_⟩
      intro i later live
      by_cases eq : i = n + 1
      · subst i; assumption
      · exact ih.2.2 i later (by omega)
    · exact ⟨by omega, by omega, fun i later live => by omega⟩

theorem aligned {cols : Nat → Nat} {depth : Nat} (ok : valid cols depth) (width : Nat) :
    let k := retreat cols width depth
    k < 256 ∧ (cols k = width ↔ ∃ i ≤ depth, cols i = width) := by
  obtain ⟨bound, low, high⟩ := closing cols ok.2.1 width depth
  refine ⟨Nat.lt_of_le_of_lt bound ok.1, fun eq => ⟨_, bound, eq⟩, ?_⟩
  rintro ⟨i, live, hit⟩
  rcases Nat.lt_trichotomy i (retreat cols width depth) with lt | eq | gt
  · have := ok.2.2 _ _ lt bound
    omega
  · exact eq ▸ hit
  · have := high i gt live
    omega

end Axiom.Native.SurfacePlan
