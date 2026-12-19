import Axiom.NativeRustSlots

/-!
# Language hints in the shared folder reader

Assume the counts from the scalar traversal. This covers the selection of
a warning, including ties and insufficient evidence. A dictionary entry or
the classification of a particular character is outside the theorem.
-/
namespace Axiom.Native.FolderWords
open RustSlots RustSlots.Op

-- The digits are 1 through 255. A zero byte therefore ends the key.
def pack : List (Fin 255) → Nat
  | [] => 0
  | x :: xs => x.val + 1 + 256 * pack xs

theorem unpack (x : Fin 255) (xs : List (Fin 255)) :
    pack (x :: xs) % 256 = x.val + 1 ∧ pack (x :: xs) / 256 = pack xs := by
  simp only [pack]
  omega

theorem distinct (xs ys : List (Fin 255)) (same : pack xs = pack ys) : xs = ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp_all [pack] <;> omega
  | cons x xs ih =>
    cases ys with
    | nil => simp [pack] at same
    | cons y ys =>
      have left := unpack x xs
      have right := unpack y ys
      rw [same] at left
      rw [show x = y from Fin.ext (by omega), ih ys (by omega)]

theorem key_bound (xs : List (Fin 255)) (small : xs.length ≤ 6) : pack xs < 2^48 := by
  have bound (ys : List (Fin 255)) : pack ys < 256 ^ ys.length := by
    induction ys with
    | nil => decide
    | cons y ys ih =>
      simp only [pack, List.length_cons, Nat.pow_succ]
      omega
  exact Nat.lt_of_lt_of_le (bound xs) (Nat.pow_le_pow_right (by decide : 0 < 256) small)

/-- A run has count + 1 entries. Its last key is included. The
stride-two form can also contain keys with no mapping. -/
def lookup (first last value step key : Nat) :=
  if first ≤ key ∧ key ≤ last ∧ (key - first) % step = 0 then
    value + (key - first)
  else key

theorem member (first value count step i : Nat) (inside : i ≤ count) :
    lookup first (first + count * step) value step (first + i * step) =
      value + i * step := by
  have h := Nat.mul_le_mul_right step inside
  simp [lookup, h]

theorem gap (first last value i : Nat) :
    lookup first last value 2 (first + 2*i + 1) = first + 2*i + 1 := by
  unfold lookup
  split <;> omega

theorem interval (first last value step key : Nat)
    (bounded : value + (last - first) < 1114112) (valid : key < 1114112) :
    lookup first last value step key < 1114112 := by
  unfold lookup
  split <;> omega

def hint (total en de : Int) : Int :=
  if total < 4 then 0
  else if en ≥ 2 ∧ en > de then 1
  else if de ≥ 2 ∧ de > en then 2
  else 0

theorem exact (total en de : Int) :
    (hint total en de = 1 ↔ total ≥ 4 ∧ en ≥ 2 ∧ en > de) ∧
    (hint total en de = 2 ↔ total ≥ 4 ∧ de ≥ 2 ∧ de > en) ∧
    (hint total en de = 0 ↔ total < 4 ∨ en = de ∨ (en < 2 ∧ de < 2)) := by
  unfold hint
  repeat' first | omega | split

theorem exclusive (total en de : Int) :
    hint total en de = 1 ↔ hint total de en = 2 := by
  rw [(exact total en de).1, (exact total de en).2.1]

def code : List Op :=
  [enterTriple, arg, lit 4, Op.lt, ifZero 3, lit 0, ret, jumpNext,
   argTwo, lit 2, Op.ge, dup, ifZero 4, popTop, argTwo, argThree, Op.gt,
   ifZero 3, lit 1, ret, jumpNext,
   argThree, lit 2, Op.ge, dup, ifZero 4, popTop, argThree, argTwo, Op.gt,
   ifZero 3, lit 2, ret, jumpNext, lit 0, ret, endFn]

set_option maxRecDepth 4096 in
set_option maxHeartbeats 1000000 in
theorem decision (total en de : Int) :
    runWith total en de 37 code [] = .returned (hint total en de) := by
  by_cases short : total < 4
  · simp [runWith, code, hint, short]
  by_cases e : en ≥ 2
  · by_cases a : en > de
    · simp [runWith, code, hint, short, e, a]
    have g : de ≥ 2 := by omega
    by_cases b : de > en <;> simp [runWith, code, hint, short, e, a, g, b]
  by_cases g : de ≥ 2
  · have b : de > en := by omega
    simp [runWith, code, hint, short, e, g, b]
  simp [runWith, code, hint, short, e, g]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (total en de : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then
    some (runWith total.toInt en.toInt de.toInt 37 code [])
  else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (total en de : Word) :
    evaluate cpu l image total en de = some (.returned (hint total.toInt en.toInt de.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (total en de : Word) :
    evaluate cpu l image total en de = none := by
  simp [evaluate, bad]

end Axiom.Native.FolderWords
