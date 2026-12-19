import Axiom.NativeMemory

/-!
# Decimal literals and compiler storage

`compiler/scan.ax` checks a bound before multiplying the accumulator.
`compiler/arm.ax` builds a nonnegative literal in 16-bit pieces.
`compiler/scan.ax`, `contracts.ax`, `records.ax`, `verify.ax` and `instructions.ax` partition the
compiler's own cells. The offset bounds below are conditional on those
files' limits. They do not prove control flow, parsing, table contents,
or that every caller enforces its preconditions.
-/

namespace Axiom.Native

/-- Append one digit if the mathematical result is still representable. -/
def appendDigit (n : Nat) (d : Fin 10) : Option Nat :=
  if n > (9223372036854775807 - d.val) / 10 then none else some (n * 10 + d.val)

theorem digit_guard (n : Nat) (d : Fin 10) :
    appendDigit n d = if n * 10 + d.val < 2^63 then some (n * 10 + d.val) else none := by
  unfold appendDigit
  split <;> split <;> first | rfl | omega

/-- Neither the intermediate multiplication nor the addition overflows. -/
theorem digit_steps_fit (n result : Nat) (d : Fin 10) (ok : appendDigit n d = some result) :
    n * 10 < 2^63 ∧ result < 2^63 := by
  rw [digit_guard] at ok
  split at ok
  · rw [← Option.some.inj ok]
    omega
  · contradiction

/-- The low chunk goes into MOVZ, the others into MOVK at 16, 32 and
48 bits. Stopping when the quotient becomes zero leaves those bits clear. -/
def chunks : Nat → Nat → Nat
  | 0, _ => 0
  | slots + 1, n =>
    if n = 0 then 0 else n % 65536 + 65536 * chunks slots (n / 65536)

private theorem chunks_fit (slots n : Nat) (fit : n < 65536^slots) :
    chunks slots n = n := by
  induction slots generalizing n with
  | zero => simp [chunks]; omega
  | succ k ih =>
    rw [Nat.pow_succ] at fit
    rw [chunks]
    split
    · omega
    · rw [ih (n / 65536) (by omega), Nat.mod_add_div]

theorem literal_chunks (n : Nat) (ok : n < 2^63) :
    chunks 4 n = n ∧ n / 65536 / 65536 / 65536 / 65536 = 0 :=
  ⟨chunks_fit 4 n (by omega), by omega⟩

/-- The executable scanner uses virtual byte offsets. The structural
reader and vocabulary continue to use one cell per byte. -/
def sourceCell (offset : Nat) := 1552000 + (offset - 1024) / 5

/-- Token 260 is a signature arrow. Enter only at a sign boundary.
No conversion is performed on the remaining bytes. -/
def readArrow : List UInt8 → Option (Nat × List UInt8)
  | 45 :: 62 :: tail => some (260, tail)
  | 226 :: 134 :: 146 :: tail => some (260, tail)
  | _ => none

theorem arrow_exact (input rest : List UInt8) (token : Nat) :
    readArrow input = some (token, rest) ↔ token = 260 ∧
      (input = (String.utf8EncodeChar '-' ++ String.utf8EncodeChar '>') ++ rest ∨
       input = String.utf8EncodeChar '→' ++ rest) := by
  have ascii : String.utf8EncodeChar '-' ++ String.utf8EncodeChar '>' = [45, 62] := by decide
  have arrow : String.utf8EncodeChar '→' = [226, 134, 146] := by decide
  rw [ascii, arrow]
  constructor
  · intro h
    unfold readArrow at h
    split at h <;> simp_all
  · rintro ⟨rfl, rfl | rfl⟩ <;> rfl

/-- The two lookahead bytes fit even when the current byte is the last
one in a maximum-size packed input. The final cells contain sentinels. -/
theorem arrow_lookahead (p i : Nat) (valid : 1024 ≤ p ∧ p < 1941020)
    (byte : i ≤ 2) :
    p + i ≤ 1941021 ∧ 1552000 ≤ sourceCell (p + i) ∧ sourceCell (p + i) < 1940000 := by
  unfold sourceCell
  omega

def byteScale (offset : Nat) := 256 ^ ((offset - 1024) % 5)

def pack (bytes : Nat → Fin 256) : Nat → Nat
  | 0 => 0
  | n + 1 => pack bytes n + (bytes n).val * 256^n

theorem pack_bound (bytes : Nat → Fin 256) (n : Nat) : pack bytes n < 256^n := by
  induction n with
  | zero => simp [pack]
  | succ k ih =>
    have d : (bytes k).val ≤ 255 := by omega
    have limit := Nat.mul_le_mul_right (256^k) d
    rw [pack, Nat.pow_succ]
    omega

/-- Adding a fresh byte recovers that byte and leaves all earlier ones
unchanged. In particular, a partially filled cell still has zeroes in
its unused positions. -/
theorem pack_roundtrip (bytes : Nat → Fin 256) (n i : Nat) :
    pack bytes n / 256^i % 256 = if i < n then (bytes i).val else 0 := by
  by_cases active : i < n
  · rw [if_pos active]
    induction n with
    | zero => omega
    | succ k ih =>
      rw [pack]
      by_cases last : i = k
      · subst i
        rw [Nat.add_mul_div_right _ _ (Nat.pow_pos (by decide)), Nat.div_eq_of_lt (pack_bound _ _),
          Nat.zero_add, Nat.mod_eq_of_lt (bytes k).isLt]
      · have old : i < k := by omega
        have power : (256:Nat)^k = 256^(k-i-1) * 256 * 256^i := by
          rw [← Nat.pow_succ, ← Nat.pow_add, show k - i - 1 + 1 + i = k by omega]
        rw [power, ← Nat.mul_assoc, Nat.add_mul_div_right _ _ (Nat.pow_pos (by decide)),
          ← Nat.mul_assoc, Nat.add_mul_mod_self_right, ih old]
  · have size := Nat.pow_le_pow_right (by decide : 0 < 256) (Nat.le_of_not_gt active)
    rw [Nat.div_eq_of_lt (Nat.lt_of_lt_of_le (pack_bound bytes n) size), if_neg active]

theorem packed_source (bytes : Nat → Fin 256) (n offset : Nat) (width : n ≤ 5) :
    pack bytes n < 2^40 ∧ pack bytes n / byteScale offset % 256 =
      let lane := (offset - 1024) % 5
      if lane < n then (bytes lane).val else 0 := by
  have size := Nat.pow_le_pow_right (by decide : 0 < 256) width
  exact ⟨Nat.lt_of_lt_of_le (pack_bound bytes n) size, pack_roundtrip bytes n _⟩

/-- `numbers.ax` and `set-exact.ax` preserve a decimal's spelling and
sign before lowering. Both source offsets fit below the radix, including
the exclusive end at capacity. Neither negation encounters INT64_MIN. -/
theorem decimal_pair (first stop : Int) (negative : Bool)
    (span : 1024 ≤ first ∧ first < stop ∧ stop ≤ 1941020) :
    let magnitude := first * 2000000 + stop
    let packed := if negative then -magnitude else magnitude
    let restored := if packed < 0 then -packed else packed
    0 < first * 2000000 ∧ first * 2000000 < 2^63 ∧
    0 < magnitude ∧ magnitude < 2^63 ∧ -(2^63) < packed ∧ packed < 2^63 ∧
    (packed < 0 ↔ negative = true) ∧ restored = magnitude ∧
    restored.tdiv 2000000 = first ∧ restored % 2000000 = stop := by
  intro magnitude packed restored
  have bounded : 0 < magnitude ∧ magnitude < 2^63 := by unfold magnitude; omega
  have range : -(2^63) < packed ∧ packed < 2^63 := by unfold packed; split <;> omega
  have sign : packed < 0 ↔ negative = true := by
    unfold packed
    split
    · next yes => exact ⟨fun _ => yes, fun _ => by omega⟩
    · next no => exact ⟨fun _ => by omega, fun h => absurd h no⟩
  have same : restored = magnitude := by
    unfold restored packed
    split <;> split <;> omega
  refine ⟨by omega, by omega, bounded.1, bounded.2, range.1, range.2, sign, same, ?_, ?_⟩
  · rw [same, Int.tdiv_eq_ediv]
    unfold magnitude at *
    split <;> omega
  · rw [same]
    unfold magnitude
    omega

/-- Separate the vocabulary, input including its two sentinel bytes,
hash records, signatures, record descriptors, label entries and instructions.
A complete triple fits even at the last accepted offset. -/
theorem compiler_regions (v cursor hash id field label pc : Nat)
    (word : v < 510) (input : 1024 ≤ cursor ∧ cursor ≤ 1941020)
    (bucket : hash < 16381) (name : id < 8192)
    (descriptor : 348305 ≤ field ∧ field + 3 ≤ 350000) (valid : 1 ≤ label ∧ label ≤ 62324)
    (atPC : 400000 ≤ pc ∧ pc ≤ 1551997) :
    512 + v < 1024 ∧ 1552000 ≤ sourceCell cursor ∧ sourceCell cursor < 1940000 ∧
    1552000 ≤ sourceCell (cursor + 1) ∧ sourceCell (cursor + 1) < 1940000 ∧
    200000 + hash * 3 + 2 < 250000 ∧ 250000 + id * 12 + 11 < 348304 ∧
    348304 < field ∧ field + 2 < 350000 ∧
    2048 < 2048 + 3 * label ∧ 2048 + 3 * label + 2 < 189024 ∧
    pc + 2 < 1552000 := by unfold sourceCell; omega

/-- Within the first 1024 cells, slot names, mutability, type tags and
the vocabulary cannot overwrite each other. -/
theorem compiler_locals (slot : Fin 32) :
    100 + slot.val < 132 ∧ 132 + slot.val < 164 ∧ 164 + slot.val < 196 ∧ 196 < 512 := by omega

/-- The intersection loop of `verify.ax`. A budget counts iterations only
in this proof. Running out or overflowing signed arithmetic returns none. -/
def maskLoop : Nat → Nat → Nat → Nat → Nat → Option Nat
  | 0, a, b, _, both => if a = 0 ∨ b = 0 then some both else none
  | n + 1, a, b, power, both =>
    if a = 0 ∨ b = 0 then some both else
      let next := if a % 2 = 1 ∧ b % 2 = 1 then both + power else both
      if power * 2 ≥ 2^63 ∨ next ≥ 2^63 then none
      else maskLoop n (a / 2) (b / 2) (power * 2) next

private theorem mask_loop (n a b power both : Nat) (left : a < 2^n) (right : b < 2^n)
    (low : both < power) (high : power * 2^n ≤ 2^32) :
    maskLoop n a b power both = some (both + power * (a &&& b)) := by
  induction n generalizing a b power both with
  | zero => simp [maskLoop, show a = 0 by omega]
  | succ n ih =>
    rw [Nat.pow_succ] at left right
    rw [maskLoop]
    split
    · next zero => rcases zero with rfl | rfl <;> simp
    · have smaller : power * 2 * 2^n ≤ 2^32 := by
        rw [Nat.mul_assoc, Nat.mul_comm 2, ← Nat.pow_succ]
        exact high
      have bounded := Nat.mul_le_mul_left (power * 2) (show 1 ≤ 2^n from Nat.one_le_two_pow)
      simp only [Nat.mul_one] at bounded
      have nextLow : (if a % 2 = 1 ∧ b % 2 = 1 then both + power else both) < power * 2 := by
        split <;> omega
      simp only [if_neg (show ¬(power * 2 ≥ 2^63 ∨
        (if a % 2 = 1 ∧ b % 2 = 1 then both + power else both) ≥ 2^63) by omega)]
      rw [ih _ _ _ _ (by omega) (by omega) nextLow smaller, ← Nat.and_div_two]
      simp only [← Nat.and_mod_two_eq_one]
      have decomposition := Nat.mod_add_div (a &&& b) 2
      have scaled := congrArg (power * ·) decomposition
      simp only [Nat.mul_add, ← Nat.mul_assoc] at scaled
      split
      · next bit => rw [bit, Nat.mul_one] at scaled; rw [Nat.add_assoc, scaled]
      · next bit =>
        rw [show (a &&& b) % 2 = 0 by omega, Nat.mul_zero, Nat.zero_add] at scaled
        rw [scaled]

def intersection (a b : Nat) : Option Nat :=
  if a = b then some a else maskLoop 32 a b 1 0

def hasSlot (mask : Nat) (slot : Fin 32) : Prop := mask / 2^slot.val % 2 = 1

/-- Two initialized-local masks need at most 32 iterations to merge.
The result is still a mask and marks exactly the common slots. -/
theorem merge_slots (a b : Nat) (left : a < 2^32) (right : b < 2^32) :
    intersection a b = some (a &&& b) ∧ (a &&& b) < 2^32 ∧
    ∀ slot, hasSlot (a &&& b) slot ↔ hasSlot a slot ∧ hasSlot b slot := by
  refine ⟨?_, Nat.and_lt_two_pow a right, ?_⟩
  · unfold intersection
    split
    · next eq => simp [eq]
    · simp [mask_loop 32 a b 1 0 left right (by decide) (by decide)]
  · intro slot
    rw [hasSlot, Nat.and_div_two_pow, Nat.and_mod_two_eq_one]
    rfl

/-- A back edge accepted by mergeEdge cannot drop any initialization
on which the loop header relies. -/
theorem initialized_back_edge (incoming header : Nat)
    (fromBody : incoming < 2^32) (fromHeader : header < 2^32)
    (accepted : intersection incoming header = some header) (slot : Fin 32)
    (needed : hasSlot header slot) : hasSlot incoming slot := by
  obtain ⟨eq, _, common⟩ := merge_slots incoming header fromBody fromHeader
  have same := Option.some.inj (eq.symm.trans accepted)
  exact ((common slot).mp (same.symm ▸ needed)).1

end Axiom.Native
