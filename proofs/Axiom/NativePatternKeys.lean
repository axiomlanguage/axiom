import Axiom.NativeIndexing
import Axiom.NativeTextPattern
import Axiom.NativeDfa

/-!
# Unicode transitions in executable text patterns

The input is a decoded scalar. The tables are ordered disjoint inclusive
intervals. A sorted vector of adjusted endpoints is the interface to the
binary search. Data generation and the instruction sequences implementing
the search and the decoder are tested separately.
-/
namespace Axiom.Native.PatternKeys
open Indexing

/-- An upper bound index lies inside a pair precisely when it is odd. -/
theorem parity (key : Nat → Int) (x : Int) (n : Nat) (ordered : Sorted key (2*n)) :
    scan key x (2*n) % 2 = 1 ↔
      ∃ i, i < n ∧ key (2*i) ≤ x ∧ x < key (2*i+1) := by
  obtain ⟨bound, side⟩ := boundary key x (2*n) ordered
  constructor
  · intro odd
    let i := scan key x (2*n) / 2
    have inside : i < n := by unfold i; omega
    refine ⟨i, inside, (side _ (by omega)).mpr ?_, ?_⟩
    · unfold i; omega
    have h := side (2*i+1) (by omega)
    unfold i at *
    omega
  · rintro ⟨i, inside, left, right⟩
    have a := side (2*i) (by omega)
    have b := side (2*i+1) (by omega)
    omega

def cuts (raw : Nat → Int) (i : Nat) := raw i + (i % 2 : Nat)

/-- Both tables have at most 796 pairs. The search has at most eleven
steps, including for a scalar beyond the final interval. -/
theorem lookup (raw : Nat → Int) (x : Int) (n : Nat) (size : n ≤ 796)
    (ordered : Sorted (cuts raw) (2*n)) :
    ∃ atIndex, upper (cuts raw) x (2*n) 11 0 (2*n) = some atIndex ∧
      (atIndex % 2 = 1 ↔ ∃ i, i < n ∧ raw (2*i) ≤ x ∧ x ≤ raw (2*i+1)) := by
  refine ⟨_, exact_lookup _ _ _ _ ordered (by omega), ?_⟩
  rw [parity _ _ _ ordered]
  apply exists_congr
  intro i
  unfold cuts
  omega

theorem bytes_safe (i n j : Nat) (bounded : n ≤ 796)
    (probe : i < 2*n) (digit : j < 4) :
    4*i+j < 8*n ∧ 4*i+j < 6368 := by omega

/-- The first scalar plus one is stored, so absent and U+0000 differ. -/
def packed (x y z : Nat) := x + 1114113 * (y + 1114113 * z)

theorem samples (x y z : Nat) (a : x ≤ 1114112) (b : y ≤ 1114112) (c : z ≤ 1114112) :
    packed x y z < 2^63 ∧ packed x y z % 1114113 = x ∧
    packed x y z / 1114113 % 1114113 = y ∧
    packed x y z / (1114113 * 1114113) % 1114113 = z := by
  unfold packed
  omega

open Pattern.Text

/-- On the multibyte path, decimal has priority over word. -/
def band (t : Tables) (digits words : Bool) (c : Nat) : Nat :=
  if digits && t.decimal c then 1 else if words && word t c then 2 else 0

theorem decimal_band (t : Tables) (words : Bool) (c : Nat) :
    band t true words c = 1 ↔ t.decimal c = true := by
  cases h : t.decimal c <;> simp [band, h] <;> split <;> decide

theorem word_band (t : Tables) (digits : Bool) (c : Nat) :
    band t digits true c ≠ 0 ↔ word t c = true := by
  unfold band
  cases h : t.decimal c
  · simp
  · simp [digit_word t c h]
    split <;> decide

theorem agree (t : Tables) (digits words : Bool) (c d : Nat)
    (same : band t digits words c = band t digits words d) :
    (digits = true → t.decimal c = t.decimal d) ∧
    (words = true → word t c = word t d) := by
  constructor
  · rintro rfl
    exact Bool.eq_iff_iff.mpr (by rw [← decimal_band t words, ← decimal_band t words, same])
  · rintro rfl
    exact Bool.eq_iff_iff.mpr (by rw [← word_band t digits, ← word_band t digits, same])

/-- Explicit tests agree between cuts. If the requested categories
also agree, replacing a scalar preserves the whole generated answer. -/
theorem representative {n : Dfa.Nfa} (k : Dfa.Closure n) (t : Tables)
    (digits words : Bool) (c d : Dfa.CodePoint)
    (same : band t digits words c.val = band t digits words d.val)
    (localTests : (digits = true → t.decimal c.val = t.decimal d.val) →
      (words = true → word t c.val = word t d.val) → Dfa.equivalent n c d)
    (search : Bool) (before after : List Dfa.CodePoint) :
    Dfa.generated k search (Dfa.initial n) (before ++ c :: after) =
    Dfa.generated k search (Dfa.initial n) (before ++ d :: after) := by
  obtain ⟨a, b⟩ := agree _ _ _ _ _ same
  exact Dfa.generated_fragment k (localTests a b) search before after

open RustSlots RustSlots.Op

def key (group scalar : Int) := group * 1114112 + scalar

theorem order (a b x y : Int) (sx : 0 ≤ x ∧ x < 1114112) (sy : 0 ≤ y ∧ y < 1114112) :
    key a x < key b y ↔ a < b ∨ (a = b ∧ x < y) := by unfold key; omega

theorem sentinel (group x : Int) (g : 0 ≤ group ∧ group ≤ 2) (s : 0 ≤ x ∧ x < 1114112) :
    0 ≤ key group x ∧ key group x < key 3 0 ∧ key 3 0 = 3342336 := by unfold key; omega

def code : List Op :=
  [enterPair, arg, lit 1114112, Op.mul, argTwo, Op.add, ret, endFn]

def result (a b : Int) : Outcome :=
  if signed (a * 1114112) ∧ signed (key a b) then .returned (key a b) else .trap

theorem decision (group scalar : Int) :
    runWith group scalar 0 8 code [] = result group scalar := by
  by_cases mul : signed (group * 1114112) <;> by_cases add : signed (group * 1114112 + scalar) <;>
    simp [code, runWith, result, key, mul, add]

theorem valid_key (group scalar : Int) (g : 0 ≤ group ∧ group ≤ 3)
    (s : 0 ≤ scalar ∧ scalar < 1114112) :
    result group scalar = .returned (key group scalar) := by
  unfold result signed key
  split <;> first | rfl | omega

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : Bytes) (group scalar : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (runWith group.toInt scalar.toInt 0 8 code []) else none

theorem machine (cpu : Target) (l : Link) (image : Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (group scalar : Word) :
    evaluate cpu l image group scalar = some (result group.toInt scalar.toInt) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : Bytes)
    (bad : image ≠ bytes cpu l) (group scalar : Word) : evaluate cpu l image group scalar = none := by
  simp [evaluate, bad]

end Axiom.Native.PatternKeys
