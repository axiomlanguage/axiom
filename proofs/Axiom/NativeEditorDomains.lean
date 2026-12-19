import Axiom.NativeNumeric
import Axiom.NativeOptions

/-!
# Finite editor lists and interval filters

Model the range part of compiler/navigation-ranges.ax at an exact
common decimal scale. A candidate is a signed word. Membership is
the same inclusive, Euclidean test as in NativeNumeric. Distinct
source spellings have already been grouped by the editor index.
The derivation of the scale, the scanner, the JavaScript bridge and
the emitted assembly bytes are outside this proof.
-/

namespace Axiom.Native.EditorDomains

open Numeric

def tagged (width id : Nat) (gap : Bool) := id + if gap then width else 0

def encoded (id : Nat) (gap : Bool) := tagged 65521 id gap

theorem tag_exact (width id : Nat) (gap : Bool) (valid : 1 ≤ id ∧ id < width) :
    1 ≤ tagged width id gap ∧ tagged width id gap < width + width ∧
    tagged width id gap % width = id ∧ (width ≤ tagged width id gap ↔ gap = true) := by
  have small : id % width = id := Nat.mod_eq_of_lt valid.2
  cases gap
  · simp [tagged, small]
    omega
  · change 1 ≤ id + width ∧ id + width < width + width ∧
      (id + width) % width = id ∧ (width ≤ id + width ↔ true = true)
    rw [Nat.add_mod_right, small]
    simp
    omega

theorem token_bound (id : Nat) (gap : Bool) (valid : 1 ≤ id ∧ id ≤ 65520) :
    1 ≤ encoded id gap ∧ encoded id gap ≤ 131041 ∧
    encoded id gap % 65521 = id ∧ (encoded id gap > 65520 ↔ gap = true) := by
  have h := tag_exact 65521 id gap (by omega)
  exact ⟨h.1, Nat.le_of_lt_succ h.2.1, h.2.2⟩

theorem spelling_bound (code : Nat) (bounded : code ≤ 131041)
    (ok : code % 65521 ≠ 0) :
    805000 < 805000 + code % 65521 ∧ 805000 + code % 65521 < 871000 ∧
    encoded (code % 65521) (decide (code > 65520)) = code := by
  unfold encoded tagged
  simp only [decide_eq_true_eq]
  split <;> omega

theorem interval_cells (lo hi : Nat) (space : Options.gap lo hi)
    (fits : lo + 6 ≤ hi) (i : Fin 3) (field : Fin 2) :
    let p := hi - 6 + 2 * i.val + field.val
    900000 ≤ p ∧ p < hi ∧ p < 1870000 := by
  unfold Options.gap at space
  dsimp
  omega

theorem display_cells (lo hi digits : Nat) (space : Options.gap lo hi)
    (fits : lo + 44 ≤ hi) (len : 1 ≤ digits ∧ digits ≤ 37) :
    let stop := hi - 44 + 40
    let start := stop - digits - 1
    lo ≤ start - 1 ∧ start < stop ∧ stop + 3 < hi ∧ stop < 1870000 := by
  unfold Options.gap at space
  dsimp
  omega

theorem scratch_cells (file : Nat) (cap : file < 82000) :
    1952000 + file < 2048400 ∧ 2048400 + 3 < 2048410 ∧
    2048410 + 1 < 2048412 ∧ 2048412 + 2 < 2048509 ∧ 2048509 < 2097152 := by
  omega

/-- The check is done before multiplying the accumulator by ten. -/
theorem accumulate_guard (n digit : Nat) (bound : digit ≤ 9) :
    n ≤ (9223372036854775807 - digit) / 10 ↔
      10 * n + digit ≤ 9223372036854775807 := by
  omega

theorem safe_sign (n : Int) (bound : 0 ≤ n ∧ n ≤ 9223372036854775807) :
    Signed n ∧ Signed (-n) := by
  unfold Signed
  omega

theorem one_more_place (n : Nat) (guard : n ≤ 922337203685477580) :
    10 * n ≤ 9223372036854775807 := by omega

theorem residue_no_overflow (x origin step : Int) (stride : 0 < step ∧ step < 2^63) :
    Signed (x % step) ∧ Signed (origin % step) ∧
    (x % step = origin % step ↔ ∃ k, x = origin + step * k) := by
  have xlo := Int.emod_nonneg x (by omega : step ≠ 0)
  have olo := Int.emod_nonneg origin (by omega : step ≠ 0)
  have xhi := Int.emod_lt_of_pos x stride.1
  have ohi := Int.emod_lt_of_pos origin stride.1
  exact ⟨by unfold Signed; omega, by unfold Signed; omega, residue_exact _ _ _⟩

/-- A successful filter performs one membership decision per entry.
It does not generate or iterate over the interval. -/
def sieve (s : Form) (keep : Bool) (xs : List Int) :=
  xs.filter fun x => run x (compile s) == keep

theorem intersection (s : Form) (xs : List Int) (x : Int) :
    x ∈ sieve s true xs ↔ member x (.both (finite xs) s) := by
  simp [sieve, member, finite_members, compilation]

theorem difference (s : Form) (xs : List Int) (x : Int) :
    x ∈ sieve s false xs ↔ member x (.diff (finite xs) s) := by
  rw [member, finite_members, ← compilation x s, sieve, List.mem_filter]
  cases run x (compile s) <;> simp

theorem order (s : Form) (keep : Bool) (xs : List Int) :
    (sieve s keep xs).Sublist xs := List.filter_sublist

theorem unique (s : Form) (keep : Bool) (xs : List Int) (distinct : xs.Nodup) :
    (sieve s keep xs).Nodup := (order s keep xs).nodup distinct

theorem size_bound (s : Form) (keep : Bool) (xs : List Int) :
    (sieve s keep xs).length ≤ xs.length := (order s keep xs).length_le

theorem exact_interval (xs : List Int) (lo hi step : Int)
    (pos : 0 < step) (x : Int) :
    x ∈ sieve (.band (interval lo hi step pos)) true xs ↔
    x ∈ xs ∧ x ≤ hi ∧ ∃ k : Nat, x = lo + step * k := by
  rw [intersection, member, finite_members, member, interval_members]

def scan (target : Target) (s : Form) (keep : Bool) : List Word → Option (List Int)
  | [] => some []
  | x :: xs => do
    let hit ← machine target x (compile s)
    let tail ← scan target s keep xs
    return if hit == keep then x.toInt :: tail else tail

/-- Relate the partial machine operations to the mathematical filter,
including the negative answers and the order of the retained list. -/
theorem scan_exact (target : Target) (s : Form) (keep : Bool) (xs : List Word)
    (fits : s.fits) :
    scan target s keep xs = some (sieve s keep (xs.map BitVec.toInt)) := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    simp [scan, machine_exact target x _ (safe_tests _ fits), ih, sieve, List.filter_cons]

theorem no_partial_result (target : Target) (s : Form) (keep : Bool) (x : Word) (xs : List Word)
    (fail : scan target s keep xs = none) :
    scan target s keep (x :: xs) = none := by
  cases h : machine target x (compile s) <;> simp [scan, h, fail]

/-- An explicit empty list and a list collapsed by multiplication
by zero have different results. -/
def zeroImage (xs : List Int) : List Int := if xs.isEmpty then [] else [0]

theorem zero_image (xs : List Int) (y : Int) :
    y ∈ zeroImage xs ↔ ∃ x ∈ xs, y = x * 0 := by
  cases xs <;> simp [zeroImage]

end Axiom.Native.EditorDomains
