import Axiom.NativeIdentifiers

/-!
# Decoding escaped text

The scanner supplies two validated UTF-16 units. Check the arithmetic
in the linked pairScalar functions at stack instruction boundaries.
The independent byte model starts with a scalar. Assume that the
scanner selected the right input span and read its hex digits correctly.
-/
namespace Axiom.Native.Escapes
open RustSlots RustSlots.Op

def pair (high low : Int) := 65536 + (high - 55296) * 1024 + low - 56320

def code : List Op :=
  [enterPair, lit 65536, arg, lit 55296, Op.sub, lit 1024, Op.mul, Op.add,
   argTwo, Op.add, lit 56320, Op.sub, ret, endFn]

def result (high low : Int) : Outcome :=
  let h := high - 55296
  let scaled := h * 1024
  let base := 65536 + scaled
  if signed h ∧ signed scaled ∧ signed base ∧ signed (base + low) ∧ signed (pair high low)
    then .returned (pair high low) else .trap

theorem decision (high low : Int) :
    runWith high low 0 14 code [] = result high low := by
  by_cases a : signed (high - 55296)
  · by_cases b : signed ((high - 55296) * 1024)
    · by_cases c : signed (65536 + (high - 55296) * 1024)
      · by_cases d : signed (65536 + (high - 55296) * 1024 + low) <;>
          simp [runWith, code, result, pair, a, b, c, d]
      · simp [runWith, code, result, a, b, c]
    · simp [runWith, code, result, a, b]
  · simp [runWith, code, result, a]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : Bytes) (high low : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (runWith high.toInt low.toInt 0 14 code []) else none

theorem machine (cpu : Target) (l : Link) (image : Bytes) (high low : Word)
    (valid : fits cpu l) (same : image = bytes cpu l) :
    evaluate cpu l image high low = some (result high.toInt low.toInt) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : Bytes) (high low : Word)
    (bad : image ≠ bytes cpu l) : evaluate cpu l image high low = none := by
  simp [evaluate, bad]

theorem recover (h l : Int) (hi : 55296 ≤ h ∧ h ≤ 56319) (lo : 56320 ≤ l ∧ l ≤ 57343) :
    let c := pair h l
    result h l = .returned c ∧ 65536 ≤ c ∧ c ≤ 1114111 ∧
    (c - 65536) / 1024 + 55296 = h ∧ (c - 65536) % 1024 + 56320 = l := by
  unfold result signed pair
  dsimp
  split <;> first | omega | simp; omega

/-- Both four-digit reads lie within the escape. Even a pair crossing
three packed-word boundaries advances without overwriting unread data. -/
theorem window (dest p stop i : Nat) (start : 1 ≤ dest ∧ dest ≤ p)
    (room : p + 12 ≤ stop ∧ stop ≤ 1941020) (digit : i < 4) :
    p + 2 + i < p + 6 ∧ p + 8 + i < stop ∧ dest + 4 ≤ p + 6 ∧
    stop - (p+12) < stop - p ∧ p + 12 < 2000000 := by omega

/-- The pending bytes in utf8Chunk and bytesIn. The first byte is
the low lane. The recurrence collects trailing bytes from the end. -/
def trails : Nat → Nat → Nat → Nat
  | 0, _, acc => acc
  | n+1, v, acc => trails n (v/64) (acc*256 + 128 + v%64)

def chunk (v : Nat) : Nat :=
  if v < 128 then v
  else if v < 2048 then trails 1 v 0 * 256 + 192 + v/64
  else if v < 65536 then trails 2 v 0 * 256 + 224 + v/4096
  else trails 3 v 0 * 256 + 240 + v/262144

def pack : List UInt8 → Nat
  | [] => 0
  | b :: rest => b.toNat + 256 * pack rest

theorem packed (c : Char) :
    chunk c.val.toNat = pack (String.utf8EncodeChar c) ∧ chunk c.val.toNat < 2^32 := by
  have v := c.valid
  simp only [UInt32.isValidChar, Nat.isValidChar] at v
  have tail (n : Nat) : (n % 64 + 128) % 2^8 = n % 64 + 128 := by omega
  have lead (n : Nat) : (n % 8 + 240) % 2^8 = n % 8 + 240 := by omega
  simp only [String.utf8EncodeChar, chunk]
  repeat' split
  all_goals
    simp only [pack, UInt8.toNat_ofNat', trails, Nat.div_div_eq_div_mul, Nat.reduceMul, tail, lead]
    omega

theorem positive (c : Char) (nz : c.val.toNat ≠ 0) :
    ∀ b ∈ String.utf8EncodeChar c, 0 < b.toNat := by
  have v := c.valid
  simp only [UInt32.isValidChar, Nat.isValidChar] at v
  simp only [String.utf8EncodeChar]
  repeat' split
  all_goals
    simp only [List.forall_mem_cons, UInt8.toNat_ofNat', List.not_mem_nil, false_implies,
      implies_true, and_true]
    omega

/-- Removing a byte strictly reduces a nonempty pending word. -/
theorem drain (b : UInt8) (bs : List UInt8) (nz : 0 < b.toNat) :
    pack (b :: bs) % 256 = b.toNat ∧ pack (b :: bs) / 256 = pack bs ∧
      pack bs < pack (b :: bs) := by
  have := b.toNat_lt
  simp only [pack]
  omega

end Axiom.Native.Escapes
