import Axiom.NativeReliability

namespace Axiom.Native.Reliability.Columns

abbrev Counts := Nat → Nat

def pack : Nat → Counts → Nat
  | 0, _ => 0
  | n + 1, f => f 0 + 64 * pack n (fun i => f (i+1))

def total (blocks : List Counts) (i : Nat) := (blocks.map (· i)).sum

theorem linear (blocks : List Counts) (n : Nat) :
    (blocks.map (pack n)).sum = pack n (total blocks) := by
  have add (f g : Counts) : pack n (fun i => f i + g i) = pack n f + pack n g := by
    induction n generalizing f g with
    | zero => simp [pack]
    | succ k ih =>
      have h := ih (fun i => f (i+1)) (fun i => g (i+1))
      simp only [pack]
      omega
  induction blocks with
  | nil =>
    simp only [List.map_nil, List.sum_nil]
    clear add
    induction n with
    | zero => rfl
    | succ k ih =>
      change 0 = 0 + 64 * pack k (total [])
      rw [← ih, Nat.mul_zero, Nat.zero_add]
  | cons h t ih =>
    rw [List.map_cons, List.sum_cons, ih]
    exact (add h (total t)).symm

theorem digit {n i : Nat} (f : Counts) (small : ∀ j < n, f j < 64) (hi : i < n) :
    pack n f / 64^i % 64 = f i := by
  induction n generalizing f i with
  | zero => omega
  | succ n ih =>
    have low := small 0 (by omega)
    cases i with
    | zero => simp [pack, Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt low]
    | succ i =>
      rw [pack, Nat.pow_succ', ← Nat.div_div_eq_div_mul, Nat.add_mul_div_left _ _ (by decide : 0 < 64),
          Nat.div_eq_of_lt low, Nat.zero_add]
      exact ih _ (fun j h => small (j+1) (by omega)) (by omega)

theorem bounded (n : Nat) (f : Counts) (small : ∀ j < n, f j < 64) :
    pack n f < 64^n := by
  induction n generalizing f with
  | zero => simp [pack]
  | succ n ih =>
    have low := small 0 (by omega)
    have rest := ih (fun i => f (i+1)) (fun j h => small (j+1) (by omega))
    rw [pack, Nat.pow_succ']
    omega

theorem no_carry (blocks : List Counts) (size : blocks.length ≤ 9)
    (small : ∀ f ∈ blocks, ∀ j < 8, f j ≤ 4) :
    let word := (blocks.map (pack 8)).sum
    word < 2^48 ∧ ∀ j < 8, word / 64^j % 64 = total blocks j := by
  have fits : ∀ j < 8, total blocks j < 64 := by
    intro j hj
    suffices total blocks j ≤ 4 * blocks.length by omega
    clear size
    induction blocks with
    | nil => simp [total]
    | cons h t ih =>
      have a := small h (by simp) j hj
      have b := ih (fun f hf => small f (by simp [hf]))
      simp only [total, List.map_cons, List.sum_cons, List.length_cons] at *
      omega
  rw [linear]
  exact ⟨bounded 8 _ fits, fun _ h => digit _ fits h⟩

-- Every coefficient accepted by blockChecks fits the bound of no_carry.
def blockDigit (byte group lane : Nat) :=
  let b := fun i => byte / 2^i % 2
  let odd := (b 0 + b 1 + b 2 + b 3 + b 4 + b 5 + b 6 + b 7) % 2
  match lane with
  | 0 => b 1 + b 3 + b 5 + b 7
  | 1 => b 2 + b 3 + b 6 + b 7
  | 2 => b 4 + b 5 + b 6 + b 7
  | 7 => odd
  | n => group / 2^(n-3) % 2 * odd

theorem block_bound (byte group lane : Nat) : blockDigit byte group lane ≤ 4 := by
  unfold blockDigit
  dsimp only
  split
  · omega
  · omega
  · omega
  · omega
  · exact Nat.le_trans (Nat.mul_le_mul (by omega : group / 2^(lane-3) % 2 ≤ 1)
      (show _ ≤ 1 by omega)) (by decide)

theorem exact_counts (blocks : List (Nat × Nat)) (size : blocks.length ≤ 9) :
    let rows := blocks.map (fun p => blockDigit p.1 p.2)
    let word := (rows.map (pack 8)).sum
    word < 2^48 ∧ ∀ j < 8, word / 64^j % 64 = total rows j := by
  apply no_carry _ (by simpa using size)
  intro f hf j _
  obtain ⟨p, _, rfl⟩ := List.mem_map.mp hf
  exact block_bound _ _ _

-- The three low check columns select the four offsets listed by blockChecks.
theorem offset_columns : ∀ g : Fin 9, ∀ i : Fin 8,
    let p := 8 * g.val + i.val
    (p.testBit 0 = decide (i.val ∈ [1,3,5,7])) ∧
    (p.testBit 1 = decide (i.val ∈ [2,3,6,7])) ∧
    (p.testBit 2 = decide (i.val ∈ [4,5,6,7])) ∧
    ∀ k : Fin 4, p.testBit (3+k.val) = g.val.testBit k.val := by decide

-- The high columns see the same group bit on every selected offset.
theorem high_parity (ones : Nat) (bit : Bool) :
    (ones * bit.toNat) % 2 = ones % 2 * bit.toNat := by
  cases bit <;> simp

theorem payload_index : ∀ i : Fin 64,
    let p := position i
    let skipped := [1,2,4,8,16,32,64].countP (· < p)
    p - 1 - skipped = i.val ∧ (p = 71 ↔ i.val = 63) := by decide

end Axiom.Native.Reliability.Columns
