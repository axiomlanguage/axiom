import Std

namespace Axiom.ParallelRanges

def cut (n r p : Nat) := n / p * r + n % p * r / p

theorem exactCut (n r p : Nat) (hp : 0 < p) : cut n r p = n * r / p := by
  have split : n * r = n % p * r + p * (n / p * r) := by
    rw [← Nat.mul_assoc, ← Nat.add_mul, Nat.mod_add_div]
  unfold cut
  rw [split, Nat.add_mul_div_left _ _ hp, Nat.add_comm]

theorem ordered (n a b p : Nat) (hp : 0 < p) (h : a ≤ b) :
    cut n a p ≤ cut n b p := by
  rw [exactCut _ _ _ hp, exactCut _ _ _ hp]
  exact Nat.div_le_div_right (Nat.mul_le_mul_left n h)

theorem lastCut (n p : Nat) (hp : 0 < p) : cut n p p = n := by
  rw [exactCut _ _ _ hp, Nat.mul_div_cancel _ hp]

theorem covers (n p k : Nat) (hp : 0 < p) (hk : k < n) :
    ∃ r < p, cut n r p ≤ k ∧ k < cut n (r + 1) p := by
  suffices ∀ b, k < cut n b p → ∃ r < b, cut n r p ≤ k ∧ k < cut n (r + 1) p by
    exact this p (by rwa [lastCut _ _ hp])
  intro b
  induction b with
  | zero => simp [cut]
  | succ b ih =>
    intro h
    by_cases hb : k < cut n b p
    · obtain ⟨r, hr, block⟩ := ih hb
      exact ⟨r, Nat.lt_succ_of_lt hr, block⟩
    · exact ⟨b, Nat.lt_succ_self _, Nat.le_of_not_lt hb, h⟩

theorem disjoint (n a b p k : Nat) (hp : 0 < p) (h : a < b)
    (ha : k < cut n (a + 1) p) (hb : cut n b p ≤ k) : False :=
  Nat.not_le_of_lt ha (Nat.le_trans (ordered n (a+1) b p hp h) hb)

theorem byteLimit (lines across width : Nat) (ha : 0 < across) (hw : 0 < width) :
    lines ≤ 2147483647 / width / across ↔ lines * across * width ≤ 2147483647 := by
  rw [Nat.le_div_iff_mul_le ha, Nat.le_div_iff_mul_le hw]

-- For first < 0 ≤ last, a = -(first + 1) and b = last.
theorem crossing (a b d : Nat) (hd : 0 < d) :
    (a + 1 + b) / d + 1 =
      a / d + b / d + (if b % d ≥ d - 1 - a % d then 2 else 1) := by
  have ha := Nat.mod_lt a hd
  have hb := Nat.mod_lt b hd
  have h : a + 1 + b = (a % d + 1 + b % d) + d * (a / d + b / d) := by
    rw [Nat.mul_add]
    have := Nat.mod_add_div a d
    have := Nat.mod_add_div b d
    omega
  rw [h, Nat.add_mul_div_left _ _ hd]
  split
  · have q : (a % d + 1 + b % d) / d = 1 := by
      apply Nat.div_eq_of_lt_le <;> omega
    omega
  · rw [Nat.div_eq_of_lt (by omega : a % d + 1 + b % d < d)]
    omega

end Axiom.ParallelRanges
