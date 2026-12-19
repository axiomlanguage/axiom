import Axiom.NativeMemory

/-!
# Bounds for the gallery layout

A model of compiler/targets/gallery.ax. Signed remainders in Axiom are
Euclidean. Integer expressions here denote mathematical integers.
The proofs give bounds for every sum the implementation actually
evaluates. They do not identify Swift machine instructions.
-/
namespace Axiom.Native.Gallery

def reduced (a n : Int) := 0 ≤ a ∧ a < n

def add (a b n : Int) := if a ≥ n - b then a - (n - b) else a + b

theorem addition {a b n : Int} (left : reduced a n) (right : reduced b n) :
    reduced (add a b n) n ∧ add a b n = (a + b) % n ∧ 0 < n - b ∧ n - b ≤ n := by
  unfold reduced at *
  unfold add
  split
  · rw [show a - (n - b) = a + b - n by omega]
    have r := Int.sub_emod_right (a + b) n
    rw [Int.emod_eq_of_lt (by omega) (by omega)] at r
    exact ⟨by omega, r, by omega⟩
  · exact ⟨by omega, (Int.emod_eq_of_lt (by omega) (by omega)).symm, by omega⟩

/-- Exactly one iteration of the doubling loop for each binary digit.
Positive factors use nonnegative quotients and remainders. -/
def run (total term n : Int) (factor : Nat) : Int :=
  if factor = 0 then total
  else run (if factor % 2 = 1 then add total term n else total)
    (add term term n) n (factor / 2)
termination_by factor
decreasing_by omega

theorem step {a b n : Int} (x : reduced a n) (y : reduced b n) (k : Nat) :
    let c := if k % 2 = 1 then add a b n else a
    let d := add b b n
    reduced c n ∧ reduced d n ∧
    (c + d * (↑(k/2) : Int)) % n = (a + b * (k : Int)) % n := by
  intro c d
  obtain ⟨ra, ea, _⟩ := addition x y
  obtain ⟨rb, eb, _⟩ := addition y y
  have first : reduced c n := by unfold c; split <;> assumption
  refine ⟨first, rb, ?_⟩
  have change : (d * (↑(k/2) : Int)) % n = ((b + b) * (↑(k/2) : Int)) % n := by
    rw [show d = (b + b) % n from eb, Int.mul_emod, Int.emod_emod, ← Int.mul_emod]
  rw [Int.add_emod, change]
  unfold c
  split
  · rename_i odd
    rw [ea, Int.emod_emod, ← Int.add_emod]
    have key : (k : Int) = 1 + 2 * (↑(k/2) : Int) := by omega
    congr 1
    rw [key]
    grind
  · rename_i even
    rw [← Int.add_emod]
    have key : (k : Int) = 2 * (↑(k/2) : Int) := by omega
    congr 1
    rw [key]
    grind

theorem multiply {a b n : Int} (x : reduced a n) (y : reduced b n) (k : Nat) :
    reduced (run a b n k) n ∧ run a b n k = (a + b * (k : Int)) % n := by
  induction k using Nat.strongRecOn generalizing a b with
  | ind k ih =>
    rw [run]
    split
    · rename_i zero
      subst k
      simp [x, Int.emod_eq_of_lt x.1 x.2]
    · obtain ⟨left, right, eq⟩ := step x y k
      exact ⟨(ih (k/2) (by omega) left right).1, (ih (k/2) (by omega) left right).2.trans eq⟩

def index (i j n : Int) :=
  if n ≤ 0 then -1
  else
    let x := i % n
    let y := j % n
    if n ≤ 461168601842738791 then (7 * x + 13 * y) % n
    else add (run 0 x n 7) (run 0 y n 13) n

theorem no_item (i j n : Int) (empty : n ≤ 0) : index i j n = -1 := by
  simp [index, empty]

theorem fast_path {x y n : Int} (h : n ≤ 461168601842738791)
    (a : reduced x n) (b : reduced y n) :
    0 ≤ 7 * x ∧ 0 ≤ 13 * y ∧ 7 * x + 13 * y ≤ 9223372036854775807 := by
  unfold reduced at *
  omega

theorem exact_index (i j n : Int) (positive : 0 < n) :
    reduced (index i j n) n ∧ index i j n = (7 * i + 13 * j) % n := by
  have red (v : Int) : reduced (v % n) n :=
    ⟨Int.emod_nonneg _ (by omega), Int.emod_lt_of_pos _ positive⟩
  have scale (v k : Int) : (v % n * k) % n = (k * v) % n := by
    rw [Int.mul_emod, Int.emod_emod, ← Int.mul_emod, Int.mul_comm v]
  have exact : index i j n = (7 * i + 13 * j) % n := by
    unfold index
    rw [if_neg (by omega)]
    dsimp
    split
    · rw [Int.add_emod, Int.mul_comm 7, Int.mul_comm 13, scale, scale, ← Int.add_emod]
    · have z : reduced 0 n := ⟨by omega, positive⟩
      obtain ⟨rx, ex⟩ := multiply z (red i) 7
      obtain ⟨ry, ey⟩ := multiply z (red j) 13
      rw [(addition rx ry).2.1, ex, ey, Int.zero_add, Int.zero_add, scale, scale, ← Int.add_emod]
      rfl
  rw [exact]
  exact ⟨red _, rfl⟩

end Axiom.Native.Gallery
