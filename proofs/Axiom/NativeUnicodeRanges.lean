/-!
# Coalescing the Unicode property ranges

The generator repeatedly consumes the lowest remaining start. It keeps
the last output interval at the highest address. We list it first.
Intervals have inclusive endpoints. No enumeration of the scalar space
is needed to prove preservation of membership.
-/
namespace Axiom.Native.UnicodeRanges

structure Interval where
  low : Nat
  high : Nat

def contains (xs : List Interval) (point : Nat) : Prop :=
  ∃ x ∈ xs, x.low ≤ point ∧ point ≤ x.high

def Ordered (xs : List Interval) : Prop :=
  xs.Pairwise fun x y => x.low ≤ y.low

def Proper (xs : List Interval) : Prop :=
  ∀ x ∈ xs, x.low ≤ x.high

def Packed (xs : List Interval) : Prop :=
  Proper xs ∧ xs.Pairwise (fun x y => y.high + 1 < x.low)

def add (out : List Interval) (x : Interval) : List Interval :=
  match out with
  | [] => [x]
  | y :: ys =>
    if x.low ≤ y.high + 1 then
      ⟨y.low, max y.high x.high⟩ :: ys
    else x :: y :: ys

theorem add_membership (out : List Interval) (x : Interval) (p : Nat)
    (after : ∀ y ∈ out, y.low ≤ x.low) :
    contains (add out x) p ↔ contains (x :: out) p := by
  cases out with
  | nil => rfl
  | cons y ys =>
    have yx := after y (by simp)
    simp only [add]
    split
    · simp only [contains, List.mem_cons, or_and_right, exists_or, exists_eq_left]
      rw [← or_assoc]
      exact or_congr (by omega) Iff.rfl
    · rfl

theorem add_packed (out : List Interval) (x : Interval)
    (ok : Packed out) (hx : x.low ≤ x.high) : Packed (add out x) := by
  cases out with
  | nil => simp [Packed, Proper, add, hx]
  | cons y ys =>
    obtain ⟨proper, sep⟩ := ok
    obtain ⟨gap, rest⟩ := List.pairwise_cons.mp sep
    have hy := proper y (by simp)
    simp only [add]
    split
    · refine ⟨?_, List.pairwise_cons.mpr ⟨gap, rest⟩⟩
      rw [Proper, List.forall_mem_cons]
      exact ⟨Nat.le_trans hy (Nat.le_max_left _ _), fun z hz => proper z (by simp [hz])⟩
    · refine ⟨?_, List.pairwise_cons.mpr ⟨?_, sep⟩⟩
      · exact List.forall_mem_cons.mpr ⟨hx, proper⟩
      · intro z hz
        rcases List.mem_cons.mp hz with rfl | h
        · omega
        · have := gap z h
          omega

theorem add_before (out : List Interval) (x : Interval) (bound : Nat)
    (earlier : ∀ y ∈ out, y.low ≤ bound) (last : x.low ≤ bound) :
    ∀ y ∈ add out x, y.low ≤ bound := by
  cases out with
  | nil => simp [add, last]
  | cons y ys =>
    rw [List.forall_mem_cons] at earlier
    simp only [add]
    split <;> simp [last, earlier.1] <;> exact earlier.2

theorem sweep (xs out : List Interval) (p : Nat) (bounds : Proper xs)
    (order : Ordered xs) (ok : Packed out)
    (before : ∀ x ∈ xs, ∀ y ∈ out, y.low ≤ x.low) :
    Packed (xs.foldl add out) ∧
      (contains (xs.foldl add out) p ↔ contains xs p ∨ contains out p) := by
  induction xs generalizing out with
  | nil => simp [contains, ok]
  | cons x xs ih =>
    obtain ⟨le, remaining⟩ := List.pairwise_cons.mp order
    obtain ⟨hx, tail⟩ := List.forall_mem_cons.mp bounds
    rw [List.forall_mem_cons] at before
    obtain ⟨normalized, hit⟩ := ih (add out x) tail remaining (add_packed out x ok hx)
      (fun y hy => add_before out x y.low (before.2 y hy) (le y hy))
    rw [List.foldl_cons, hit, add_membership out x p before.1]
    refine ⟨normalized, ?_⟩
    simp only [contains, List.mem_cons, or_and_right, exists_or, exists_eq_left]
    rw [or_assoc, or_left_comm]

theorem exact_union (xs : List Interval) (bounds : Proper xs) (order : Ordered xs) :
    Packed (xs.foldl add []) ∧ ∀ p, contains (xs.foldl add []) p ↔ contains xs p := by
  have h := fun p => sweep xs [] p bounds order (by simp [Packed, Proper]) (by simp)
  refine ⟨(h 0).1, fun p => ?_⟩
  simpa [contains] using (h p).2

-- A minimum of the current heads is a minimum of the remaining input.
theorem least_head (x : Interval) (groups : List (List Interval))
    (order : ∀ g ∈ groups, Ordered g)
    (least : ∀ y tail, y :: tail ∈ groups → x.low ≤ y.low) :
    ∀ g ∈ groups, ∀ y ∈ g, x.low ≤ y.low := by
  intro g hg y hy
  cases g with
  | nil => simp at hy
  | cons z zs =>
    have first := least z zs hg
    rcases List.mem_cons.mp hy with rfl | h
    · exact first
    exact Nat.le_trans first ((List.pairwise_cons.mp (order _ hg)).1 y h)

theorem endpoint_digits (n : Nat) (scalar : n ≤ 1114111) :
    n / 42^3 < 42 ∧
    n / 42^3 * 42^3 + n / 42^2 % 42 * 42^2 + n / 42 % 42 * 42 + n % 42 = n := by
  change n / 74088 < 42 ∧
    n / 74088 * 74088 + n / 1764 % 42 * 1764 + n / 42 % 42 * 42 + n % 42 = n
  omega

theorem block_bounds (id cursor : Nat) (lane : 1 ≤ id ∧ id ≤ 19)
    (lo : id * 4096 + 2 ≤ cursor) (hi : cursor + 2 ≤ id * 4096 + 4096) :
    1024 < cursor ∧ cursor + 1 < (id + 1) * 4096 ∧ cursor + 1 < 1048576 := by
  omega

end Axiom.Native.UnicodeRanges
