import Axiom.NativeRustSlots
import Axiom.NativeSource

/-!
# Executable names

The interval is validated before scanning. This proves the width of
a complete scalar and its packed reads, given its first position.
The encoding theorem models the byte escape shared by the generators.
It does not cover the target-specific changes to plain ASCII names.
-/
namespace Axiom.Native.Identifiers
open RustSlots RustSlots.Op

def width (b : Int) : Nat :=
  if b < 128 then 1 else if b < 224 then 2 else if b < 240 then 3 else 4

def lead (c : Char) := (String.utf8EncodeChar c).headD 0

theorem scalar (c : Char) :
    width (lead c).toNat = (String.utf8EncodeChar c).length := by
  unfold lead
  simp only [String.utf8EncodeChar]
  split
  · change width (UInt8.ofNat c.val.toNat).toNat = 1
    rw [UInt8.toNat_ofNat']
    unfold width
    split <;> omega
  · split
    · simp [List.headD, UInt8.toNat_ofNat', width]
      repeat' first | omega | split
    · split <;> simp [List.headD, UInt8.toNat_ofNat', width] <;>
        repeat' first | omega | split

/-- Each byte chooses its own word and lane, including a scalar that
begins in the fifth lane and finishes in the following word. -/
theorem packed_read (c : Char) (p endPos i : Nat) (source : Nat → Fin 256)
    (start : 1024 ≤ p) (whole : p + (String.utf8EncodeChar c).length ≤ endPos)
    (size : endPos ≤ 1941020) (part : i < width (lead c).toNat) :
    let pos := p + i
    let base := 1024 + (pos - 1024) / 5 * 5
    let cells := fun j => source (base + j)
    pos < endPos ∧ 1552000 ≤ sourceCell pos ∧ sourceCell pos < 1940000 ∧
    pack cells (min 5 (endPos - base)) / byteScale pos % 256 = (source pos).val := by
  rw [scalar] at part
  intro pos base cells
  refine ⟨by unfold pos; omega, ?_, ?_, ?_⟩
  · unfold sourceCell; omega
  · unfold sourceCell pos; omega
  · rw [(packed_source cells (min 5 (endPos - base)) pos (by omega)).2]
    have lane : base + (pos-1024) % 5 = pos := by unfold base pos; omega
    have used : (pos-1024) % 5 < min 5 (endPos - base) := by unfold pos at *; omega
    simp [used, cells, lane]

-- The reader can get the first byte or the decoded scalar. Both
-- programs use the same branches with different cutoffs.
def widthFor (mid high : Nat) (b : Int) : Nat :=
  if b < 128 then 1 else if b < mid then 2 else if b < high then 3 else 4

theorem decoded (c : Char) :
    widthFor 2048 65536 c.val.toNat = (String.utf8EncodeChar c).length := by
  simp only [String.utf8EncodeChar, widthFor]
  repeat' first | omega | split | simp only [List.length_cons, List.length_nil]

theorem advance (c : Char) (p limit : Nat)
    (whole : p + (String.utf8EncodeChar c).length ≤ limit) :
    p < p + widthFor 2048 65536 c.val.toNat ∧
    p + widthFor 2048 65536 c.val.toNat ≤ limit ∧
    widthFor 2048 65536 c.val.toNat = width (lead c).toNat := by
  refine ⟨?_, by rwa [decoded], by rw [decoded, scalar]⟩
  unfold widthFor
  repeat' first | omega | split

def code (mid high : Nat) : List Op :=
  [enter, arg, lit 128, Op.lt, ifZero 3, lit 1, ret, jumpNext,
   arg, lit mid, Op.lt, ifZero 3, lit 2, ret, jumpNext,
   arg, lit high, Op.lt, ifZero 3, lit 3, ret, jumpNext, lit 4, ret, endFn]

set_option maxRecDepth 4096 in
theorem decision (mid high : Nat) (b : Int) :
    run b 25 (code mid high) [] = .returned (widthFor mid high b) := by
  by_cases one : b < 128
  · simp [run, runWith, code, widthFor, one]
  by_cases two : b < mid
  · simp [run, runWith, code, widthFor, one, two]
  by_cases three : b < high <;> simp [run, runWith, code, widthFor, one, two, three]

def bytes (mid high : Nat) (cpu : Target) (l : Link) := encode cpu l l.entry (code mid high)

def evaluate (mid high : Nat) (cpu : Target) (l : Link) (image : RustSlots.Bytes) (b : Word) : Option Outcome :=
  if mid < 2^32 ∧ high < 2^32 ∧ fits cpu l ∧ image = bytes mid high cpu l then
    some (run b.toInt 25 (code mid high) [])
  else none

theorem machine (mid high : Nat) (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (m : mid < 2^32) (h : high < 2^32)
    (valid : fits cpu l) (same : image = bytes mid high cpu l) (b : Word) :
    evaluate mid high cpu l image b = some (.returned (widthFor mid high b.toInt)) := by
  simp [evaluate, valid, same, decision, m, h]

theorem changed (mid high : Nat) (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes mid high cpu l) (b : Word) : evaluate mid high cpu l image b = none := by
  simp [evaluate, bad]

/-- The two digits are emitted most significant first. -/
def hex (n : Nat) := if n < 10 then 48+n else 87+n
def digit (c : Nat) := if c < 58 then c-48 else c-87

def digits : List Nat → List Nat
  | [] => []
  | b :: xs => hex (b/16) :: hex (b%16) :: digits xs

def undigits : List Nat → List Nat
  | a :: b :: xs => (16 * digit a + digit b) :: undigits xs
  | _ => []

theorem digit_inverse (n : Nat) : digit (hex n) = n := by
  unfold digit hex
  repeat' first | omega | split

theorem exact_digits (xs : List Nat) :
    undigits (digits xs) = xs ∧ (digits xs).length = 2 * xs.length := by
  induction xs with
  | nil => simp [digits, undigits]
  | cons b xs ih =>
    simp only [digits, undigits, digit_inverse, ih.1, List.length_cons, ih.2]
    constructor
    · congr 1; omega
    · omega

def marker (capital : Bool) : List Nat := [if capital then 65 else 97, 120, 117, 48]
def reserved (xs : List Nat) : Bool :=
  xs.take 4 == marker false || xs.take 4 == marker true

def spell (capital : Bool) (xs : List Nat) : List Nat :=
  if reserved xs || xs.any (· ≥ 128) then marker capital ++ digits xs else xs

def restore (xs : List Nat) := if reserved xs then undigits (xs.drop 4) else xs

theorem round_trip (capital : Bool) (xs : List Nat) :
    restore (spell capital xs) = xs := by
  unfold spell
  split
  · cases capital <;> simp [restore, reserved, marker, (exact_digits xs).1]
  · rename_i h
    have free : reserved xs = false := by simpa using (Bool.or_eq_false_iff.mp (Bool.not_eq_true _ |>.mp h)).1
    simp [restore, free]

theorem injective (left right : Bool) (xs ys : List Nat)
    (same : spell left xs = spell right ys) : xs = ys := by
  rw [← round_trip left xs, same, round_trip]

theorem output_bound (capital : Bool) (xs : List Nat) :
    (spell capital xs).length ≤ 4 + 2 * xs.length := by
  unfold spell
  split
  · simp [marker, (exact_digits xs).2]
    omega
  · omega

end Axiom.Native.Identifiers
