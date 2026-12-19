import Axiom.NativePacked

/-!
# Source stamps in the native generator

Model the arithmetic in compiler/digest-core.ax, the scratch layout in
compiler/digest-input.ax and the native span checks in compiler/source-digest.ax.
Assume generation uses extended storage after instruction verification,
with no live render tree in the retired instruction area. Input is the
packed, loaded source. The caller supplies its checked half-open span.
Operations below use nonnegative integers. Bounds justify the corresponding
signed additions and multiplications. Tables are initialized before use.

The results concern implementation invariants. They do not check the
constant strings, prove the entire digest against an external specification,
or establish any cryptographic or authenticity property.
-/

namespace Axiom.Native.SourceDigest

def padded (size : Nat) := (size + 72) / 64 * 64

/-- The smallest complete block count leaving room for 0x80 and eight
length bytes. At residue 56 a second block is already necessary. -/
theorem padding (size : Nat) (bound : size ≤ 1939996) :
    padded size % 64 = 0 ∧ size + 9 ≤ padded size ∧ padded size < size + 73 ∧
    padded size ≤ 1940032 ∧ size * 8 < 2^63 ∧
    (∀ n, n % 64 = 0 → size + 9 ≤ n → padded size ≤ n) ∧
    padded size = (size / 64 + (if size % 64 < 56 then 1 else 2)) * 64 := by
  unfold padded
  split <;> refine ⟨by omega, by omega, by omega, by omega, by omega, ?_, by omega⟩ <;>
    intro n _ _ <;> omega

theorem schedule_offset (size block i j : Nat) (aligned : block % 64 = 0)
    (active : block < padded size) (word : i < 16) (byte : j < 4) :
    block + 64 ≤ padded size ∧ block + 4 * i + j < padded size ∧
    (block + 4 * i + j) / 64 = block / 64 ∧ (block + 4 * i + j) % 64 / 4 = i ∧
    (block + 4 * i + j) % 4 = j := by
  unfold padded at *
  omega

def shiftBytes (n : Nat) : Nat → Nat
  | 0 => n
  | count + 1 => shiftBytes n count / 256

theorem shift_bytes (n count : Nat) : shiftBytes n count = n / 256^count := by
  induction count with
  | zero => simp [shiftBytes]
  | succ count ih => rw [shiftBytes, ih, Nat.div_div_eq_div_mul, Nat.pow_succ]

/-- Split the final byte from the upper seven before scaling the
    length. Even the largest byte-aligned SHA-256 input is safe. -/
theorem length_parts (size : Nat) (bound : size < 2^61) :
    (size % 32) * 8 = size * 8 % 256 ∧
    size / 32 < 2^56 ∧
    ∀ k : Nat, shiftBytes (size / 32) k = shiftBytes (size * 8) (k + 1) := by
  refine ⟨by omega, by omega, ?_⟩
  intro k
  induction k with
  | zero =>
    simp only [shiftBytes]
    omega
  | succ k ih => exact congrArg (fun n : Nat => n / 256) ih

/-- A complete block can read four adjacent bytes per word without
    consulting the padding branch. -/
theorem full_word (block size : Nat) (full : block + 64 ≤ size)
    (i : Fin 16) (a b c d : Fin 256) :
    block + 4 * i.val + 3 < size ∧
    (a.val * 256 + b.val) * 65536 + (c.val * 256 + d.val) =
      ((a.val * 256 + b.val) * 256 + c.val) * 256 + d.val := by
  constructor <;> omega

def shaByte (m : Memory) (first size offset : Nat) : Option Nat :=
  if offset < size then Packed.sourceByte m (first + offset)
  else if offset = size then some 128
  else if offset < padded size - 8 then some 0
  else some (shiftBytes (size * 8) (padded size - (offset + 1)) % 256)

/-- The only branch reading the source is strictly within its span. -/
theorem payload (m : Memory) (first last offset : Nat)
    (lo : 1024 ≤ first) (hi : last ≤ 1941020) (read : offset < last - first) :
    first + offset < last ∧
    shaByte m first (last - first) offset = Packed.sourceByte m (first + offset) ∧
    1552000 ≤ sourceCell (first + offset) ∧ sourceCell (first + offset) < 1940000 ∧
    ∃ b < 256, shaByte m first (last - first) offset = some b := by
  obtain ⟨a, b, _⟩ := Packed.access_bounds (first + offset) (by omega)
  rw [shaByte, if_pos read]
  refine ⟨by omega, rfl, a, b, ?_⟩
  rw [Packed.sourceByte, if_neg (by omega), if_neg (by omega)]
  exact ⟨_, Nat.mod_lt _ (by decide), rfl⟩

theorem padding_bytes (m : Memory) (first size : Nat) (bound : size ≤ 1939996) :
    shaByte m first size size = some 128 ∧
    (∀ i, size < i → i < padded size - 8 → shaByte m first size i = some 0) ∧
    ∀ j : Fin 8, shaByte m first size (padded size - 8 + j.val) =
      some ((size * 8) / 256^(7 - j.val) % 256) := by
  have := padding size bound
  refine ⟨by simp [shaByte], ?_, ?_⟩
  · intro i lo hi
    rw [shaByte, if_neg (by omega), if_neg (by omega), if_pos hi]
  · intro j
    rw [shaByte, if_neg (by omega), if_neg (by omega), if_neg (by omega), shift_bytes,
      show padded size - (padded size - 8 + j.val + 1) = 7 - j.val by omega]

/-- Each of the four bytes is appended in big-endian order. -/
theorem schedule_word (a b c d : Fin 256) :
    let w := ((a.val * 256 + b.val) * 256 + c.val) * 256 + d.val
    w < 2^32 ∧ w / 16777216 = a ∧ w / 65536 % 256 = b ∧
      w / 256 % 256 = c ∧ w % 256 = d := by
  dsimp
  omega

theorem scratch (h : Fin 8) (k w : Fin 64) (power : Fin 32) (key : Fin 4096) :
    1500000 + h.val < 1500008 ∧ 1500008 + k.val < 1500072 ∧
    1500072 + w.val < 1500136 ∧ 1500136 + power.val < 1500168 ∧
    1500168 + key.val < 1504264 ∧ 1504264 ≤ 1552000 ∧
    1504264 ≤ Storage.words .extended := by
  rw [Storage.words]
  omega

theorem schedule_reads (i : Nat) (round : 16 ≤ i ∧ i < 64) :
    let p := 1500072 + i
    p < 1500136 ∧ 1500072 ≤ p - 16 ∧ p - 16 < p - 15 ∧
      p - 15 < p - 7 ∧ p - 7 < p - 2 ∧ p - 2 < p := by
  dsimp
  omega

theorem scratch_preserves (m : Memory) (p : Nat) (v : Word)
    (inside : 1500000 ≤ p ∧ p < 1504264) :
    (∀ i, i < 1500000 ∨ 1504264 ≤ i → written m p v i = m i) ∧
    ∀ q, 1024 ≤ q → q ≤ 1941021 → Packed.sourceByte (written m p v) q = Packed.sourceByte m q := by
  constructor
  · intro i _
    exact if_neg (by omega)
  · intro q lo hi
    have := Packed.access_bounds q ⟨lo, hi⟩
    simp [Packed.sourceByte, written, show sourceCell q ≠ p by omega, show ¬ q < 1024 by omega]

def rotate (x n : Nat) := x / 2^n + (x % 2^n) * (2^32 / 2^n)

/-- The two summands do not overlap. This includes the identity at n = 0. -/
theorem rotation (x : BitVec 32) (n : Nat) (small : n < 32) :
    rotate x.toNat n = (x.rotateRight n).toNat := by
  have split : 2^(32 - n) * 2^n = (2:Nat)^32 := by
    rw [← Nat.pow_add, Nat.sub_add_cancel (by omega)]
  have div : 2^32 / 2^n = (2:Nat)^(32 - n) := by
    rw [← split, Nat.mul_div_cancel _ (Nat.two_pow_pos _)]
  have low : x.toNat / 2^n < 2^(32 - n) := by
    rw [Nat.div_lt_iff_lt_mul (Nat.two_pow_pos _), split]
    exact x.isLt
  have high : x.toNat * 2^(32 - n) % 2^32 = x.toNat % 2^n * 2^(32 - n) := by
    rw [← split, Nat.mul_comm (2^(32 - n)), Nat.mul_mod_mul_right]
  rw [rotate, div, BitVec.toNat_rotateRight, Nat.mod_eq_of_lt small,
    Nat.shiftRight_eq_div_pow, Nat.shiftLeft_eq, high,
    Nat.mul_comm (x.toNat % 2^n), Nat.add_comm, Nat.two_pow_add_eq_or_of_lt low, Nat.or_comm]

theorem rotation_bounds (x : BitVec 32) (n : Nat) (small : n < 32) :
    0 < 2^n ∧ 2^n * 2 ≤ (2:Nat)^32 ∧
    (x.toNat % 2^n) * (2^32 / 2^n) < 2^32 ∧ rotate x.toNat n < 2^32 := by
  have ok : rotate x.toNat n < 2^32 := by rw [rotation x n small]; exact BitVec.isLt _
  have pow : 2^n * 2 ≤ (2:Nat)^32 := by
    rw [← Nat.pow_succ]
    exact Nat.pow_le_pow_right (by decide) small
  unfold rotate at *
  exact ⟨Nat.two_pow_pos _, pow, Nat.lt_of_le_of_lt (Nat.le_add_left _ _) ok, ok⟩

theorem round_bounds (h s1 choice k w s0 majority d : BitVec 32) :
    let t1 := h.toNat + s1.toNat + choice.toNat + k.toNat + w.toNat
    let t2 := s0.toNat + majority.toNat
    t1 < 2^35 ∧ t2 < 2^35 ∧ d.toNat + t1 < 2^35 ∧ t1 + t2 < 2^35 ∧
    (d.toNat + t1) % 4294967296 < 2^32 ∧ (t1 + t2) % 4294967296 < 2^32 ∧
    2^35 < (2:Nat)^63 := by
  dsimp
  omega

/- The 4096-entry lookup table. Each entry packs three independent
four-bit results into one nonnegative word. -/

inductive Operation where
  | parity | choose | majority
  deriving DecidableEq

def slot : Operation → Nat
  | .parity => 1
  | .choose => 16
  | .majority => 256

def truth (op : Operation) (x y z : Bool) : Bool :=
  match op with
  | .parity => (x != y) != z
  | .choose => if x then y else z
  | .majority => (x && y) || (x && z) || (y && z)

def lane (op : Operation) (key : Nat) :=
  let x := key / 256 % 2
  let y := key / 16 % 2
  let z := key % 2
  match op with
  | .parity => (x + y + z) % 2
  | .choose => x * y + (1 - x) * z
  | .majority => (x + y + z) / 2

theorem binary_lane (op : Operation) (key : Nat) :
    lane op key ≤ 1 ∧ (lane op key = 1 ↔
      truth op ((key / 256).testBit 0) ((key / 16).testBit 0) (key.testBit 0) = true) := by
  simp only [lane, Nat.testBit_eq_decide_div_mod_eq, Nat.pow_zero, Nat.div_one]
  have two (n : Nat) : n % 2 = 0 ∨ n % 2 = 1 := by omega
  rcases two (key / 256) with h | h <;> rcases two (key / 16) with k | k <;>
    rcases two key with j | j <;> rw [h, k, j] <;> cases op <;> decide

/-- Fold in the lowest bit, then double the remaining contribution.
This is the unrolled sum with weights 1, 2, 4 and 8 in shaEntry. -/
def column (op : Operation) (key : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => lane op key + 2 * column op (key / 2) n

def entry (key : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => lane .parity key + 16 * lane .choose key + 256 * lane .majority key +
      2 * entry (key / 2) n

theorem column_bound (op : Operation) (key n : Nat) : column op key n < 2^n := by
  induction n generalizing key with
  | zero => simp [column]
  | succ n ih =>
    rw [column, Nat.pow_succ]
    have := (binary_lane op key).1
    specialize ih (key / 2)
    omega

theorem entry_decomposition (key n : Nat) :
    entry key n = column .parity key n + 16 * column .choose key n + 256 * column .majority key n := by
  induction n generalizing key with
  | zero => rfl
  | succ n ih =>
    simp only [entry, column, ih]
    omega

theorem entry_bound (key n : Nat) (steps : n ≤ 4) :
    entry key n ≤ 4095 ∧ 2^n ≤ (16 : Nat) := by
  rw [entry_decomposition]
  have := column_bound .parity key n
  have := column_bound .choose key n
  have := column_bound .majority key n
  have small : 2^n ≤ (2:Nat)^4 := Nat.pow_le_pow_right (by decide) steps
  omega

theorem table_digit (op : Operation) (key : Nat) :
    entry key 4 / slot op % 16 = column op key 4 := by
  rw [entry_decomposition]
  have := column_bound .parity key 4
  have := column_bound .choose key 4
  have := column_bound .majority key 4
  cases op <;> simp only [slot] <;> omega

theorem column_bits (op : Operation) (key n i : Nat) (inside : i < n) :
    (column op key n).testBit i =
      truth op ((key / 256).testBit i) ((key / 16).testBit i) (key.testBit i) := by
  induction n generalizing i key with
  | zero => omega
  | succ n ih =>
    obtain ⟨small, agrees⟩ := binary_lane op key
    rw [column]
    cases i with
    | zero =>
      apply Bool.eq_iff_iff.mpr
      rw [← agrees, ← Nat.mod_two_eq_one_iff_testBit_zero]
      omega
    | succ i =>
      have shr : (lane op key + 2 * column op (key / 2) n) / 2 =
          column op (key / 2) n := by omega
      simp only [Nat.testBit_add_one, shr, ih (key / 2) i (by omega)]
      simp only [Nat.div_div_eq_div_mul]

def keyOf (x y z : Nat) := x % 16 * 256 + y % 16 * 16 + z % 16

theorem table_index (x y z : Nat) :
    let k := keyOf x y z
    1500168 + k < 1504264 ∧ k / 256 % 16 = x % 16 ∧
    k / 16 % 16 = y % 16 ∧ k % 16 = z % 16 := by
  unfold keyOf
  dsimp
  omega

def digit (op : Operation) (x y z : Nat) := entry (keyOf x y z) 4 / slot op % 16

theorem digit_bits (op : Operation) (x y z i : Nat) (inside : i < 4) :
    (digit op x y z).testBit i = truth op (x.testBit i) (y.testBit i) (z.testBit i) := by
  have same (a b : Nat) (modEq : a % 16 = b % 16) : a.testBit i = b.testBit i := by
    change a % 2^4 = b % 2^4 at modEq
    have h := congrArg (fun v => Nat.testBit v i) modEq
    simpa only [Nat.testBit_mod_two_pow, decide_eq_true inside, Bool.true_and] using h
  obtain ⟨_, a, b, c⟩ := table_index x y z
  rw [digit, table_digit, column_bits _ _ _ i inside, same _ _ a, same _ _ b, same _ _ c]

/- Iterate the table lookup one nibble at a time. -/

def logic (op : Operation) (x y z : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => digit op x y z + 16 * logic op (x / 16) (y / 16) (z / 16) n

theorem logic_bound (op : Operation) (x y z n : Nat) :
    logic op x y z n < 16^n := by
  induction n generalizing x y z with
  | zero => simp [logic]
  | succ n ih =>
    have lo : digit op x y z < 16 := Nat.mod_lt _ (by decide)
    specialize ih (x / 16) (y / 16) (z / 16)
    rw [logic, Nat.pow_succ]
    omega

theorem logic_bits (op : Operation) (x y z n i : Nat) (inside : i < 4 * n) :
    (logic op x y z n).testBit i = truth op (x.testBit i) (y.testBit i) (z.testBit i) := by
  induction n generalizing x y z i with
  | zero => omega
  | succ n ih =>
    have lo : digit op x y z < 2^4 := Nat.mod_lt _ (by decide)
    rw [logic, Nat.add_comm]
    rw [Nat.testBit_two_pow_mul_add _ lo]
    split
    · next h => exact digit_bits op x y z i h
    · next h =>
      rw [ih (x / 16) (y / 16) (z / 16) (i - 4) (by omega)]
      have div (a : Nat) : (a / 16).testBit (i - 4) = a.testBit i := by
        rw [show 16 = (2:Nat)^4 by decide, Nat.testBit_div_two_pow, Nat.sub_add_cancel (by omega)]
      rw [div, div, div]

/-- A Boolean specification for a whole 32-bit result, independent of
the table contents, lookup indices and packed-digit algorithm. -/
def reference (op : Operation) (x y z : BitVec 32) : BitVec 32 :=
  match op with
  | .parity => x ^^^ y ^^^ z
  | .choose => (x &&& y) ^^^ (~~~x &&& z)
  | .majority => (x &&& y) ^^^ (x &&& z) ^^^ (y &&& z)

theorem logic_exact (op : Operation) (x y z : BitVec 32) :
    logic op x.toNat y.toNat z.toNat 8 = (reference op x y z).toNat := by
  apply Nat.eq_of_testBit_eq
  intro i
  by_cases h : i < 32
  · rw [logic_bits op _ _ _ 8 i h]
    simp only [BitVec.testBit_toNat]
    cases op <;>
      simp only [reference, truth, BitVec.getLsbD_xor, BitVec.getLsbD_and, BitVec.getLsbD_not,
        decide_eq_true h, Bool.true_and] <;>
      cases x.getLsbD i <;> cases y.getLsbD i <;> cases z.getLsbD i <;> decide
  · have le := Nat.pow_le_pow_right (by decide : 0 < 2) (by omega : 32 ≤ i)
    have small : logic op x.toNat y.toNat z.toNat 8 < 2^32 := logic_bound _ _ _ _ _
    rw [Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le small le),
      Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le (BitVec.isLt _) le)]

/- Relate the scaled loops in the implementation to these recurrences. -/

def entryLoop (key scale acc : Nat) : Nat → Nat
  | 0 => acc
  | n + 1 =>
    let d := lane .parity key + 16 * lane .choose key + 256 * lane .majority key
    entryLoop (key / 2) (scale * 2) (acc + d * scale) n

theorem entry_loop (key scale acc n : Nat) :
    entryLoop key scale acc n = acc + entry key n * scale := by
  induction n generalizing key scale acc with
  | zero => simp [entryLoop, entry]
  | succ n ih =>
    rw [entryLoop, ih, entry, Nat.add_mul _ (2 * _)]
    ac_rfl

theorem entry_step (key acc scale : Nat) (active : 1 ≤ scale ∧ scale ≤ 8)
    (prior : acc ≤ 273 * (scale - 1)) :
    let d := lane .parity key + 16 * lane .choose key + 256 * lane .majority key
    acc + d * scale ≤ 273 * (scale * 2 - 1) ∧ acc + d * scale < 4096 := by
  intro d
  have a := (binary_lane .parity key).1
  have b := (binary_lane .choose key).1
  have c := (binary_lane .majority key).1
  have := Nat.mul_le_mul_right scale (show d ≤ 273 by unfold d; omega)
  omega

def logicLoop (op : Operation) (x y z scale acc : Nat) : Nat → Nat
  | 0 => acc
  | n + 1 =>
    logicLoop op (x / 16) (y / 16) (z / 16) (scale * 16)
      (acc + digit op x y z * scale) n

theorem logic_loop (op : Operation) (x y z scale acc n : Nat) :
    logicLoop op x y z scale acc n = acc + logic op x y z n * scale := by
  induction n generalizing x y z scale acc with
  | zero => simp [logicLoop, logic]
  | succ n ih =>
    rw [logicLoop, ih, logic, Nat.add_mul _ (16 * _)]
    ac_rfl

theorem logic_step (op : Operation) (x y z scale acc : Nat)
    (active : scale ≤ 16^7) (prior : acc < scale) :
    acc + digit op x y z * scale < scale * 16 ∧ scale * 16 ≤ 2^32 := by
  have bound : digit op x y z ≤ 15 := Nat.le_of_lt_succ (Nat.mod_lt _ (by decide))
  have := Nat.mul_le_mul_right scale bound
  omega

/-- The four-term schedule recurrence agrees with 32-bit wrapping
addition after the prescribed rotations and logical right shifts. -/
theorem schedule_exact (x y before earlier : BitVec 32) :
    let s0 := logic .parity (rotate x.toNat 7) (rotate x.toNat 18) (x.toNat / 8) 8
    let s1 := logic .parity (rotate y.toNat 17) (rotate y.toNat 19) (y.toNat / 1024) 8
    let sum := before.toNat + s0 + earlier.toNat + s1
    let a := x.rotateRight 7 ^^^ x.rotateRight 18 ^^^ (x >>> 3)
    let b := y.rotateRight 17 ^^^ y.rotateRight 19 ^^^ (y >>> 10)
    sum < 2^34 ∧ sum % 2^32 = (before + a + earlier + b).toNat := by
  dsimp only
  have dx : x.toNat / 8 = (x >>> 3).toNat := by
    rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]
  have dy : y.toNat / 1024 = (y >>> 10).toNat := by
    rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]
  rw [rotation x 7 (by decide), rotation x 18 (by decide),
    rotation y 17 (by decide), rotation y 19 (by decide), dx, dy, logic_exact, logic_exact]
  constructor
  · omega
  · simp only [reference, BitVec.toNat_add, Nat.mod_add_mod]

/-- Both updated words agree with wrapping the two temporaries before
the final additions, as in the Rust source stamp. -/
theorem compress_exact (a b c d e f g h k w : BitVec 32) :
    let s1 := logic .parity (rotate e.toNat 6) (rotate e.toNat 11) (rotate e.toNat 25) 8
    let s0 := logic .parity (rotate a.toNat 2) (rotate a.toNat 13) (rotate a.toNat 22) 8
    let p := h.toNat + s1 + logic .choose e.toNat f.toNat g.toNat 8 + k.toNat + w.toNat
    let q := s0 + logic .majority a.toNat b.toNat c.toNat 8
    let t1 := h + (e.rotateRight 6 ^^^ e.rotateRight 11 ^^^ e.rotateRight 25) +
      ((e &&& f) ^^^ (~~~e &&& g)) + k + w
    let t2 := (a.rotateRight 2 ^^^ a.rotateRight 13 ^^^ a.rotateRight 22) +
      ((a &&& b) ^^^ (a &&& c) ^^^ (b &&& c))
    (d.toNat + p) % 2^32 = (d + t1).toNat ∧ (p + q) % 2^32 = (t1 + t2).toNat := by
  dsimp only
  rw [rotation e 6 (by decide), rotation e 11 (by decide), rotation e 25 (by decide),
    rotation a 2 (by decide), rotation a 13 (by decide), rotation a 22 (by decide)]
  simp only [logic_exact, reference, BitVec.toNat_add, Nat.add_mod_mod, Nat.mod_add_mod,
    and_self]

theorem finish_word (old value : BitVec 32) :
    old.toNat + value.toNat < 2^33 ∧
    (old.toNat + value.toNat) % 4294967296 = (old + value).toNat := by
  rw [BitVec.toNat_add]
  exact ⟨by omega, rfl⟩

/-- Each initialized constant occupies one word and consumes eight
hexadecimal characters. There are nine groups including the initial state. -/
theorem constant_step (group : Fin 9) (i j : Fin 8) (word c : Nat)
    (prior : word < 16^j.val) (hex : (48 ≤ c ∧ c ≤ 57) ∨ (97 ≤ c ∧ c ≤ 102)) :
    let v := if 97 ≤ c then c - 87 else c - 48
    8 * i.val + j.val < 64 ∧ 1500000 + 8 * group.val + i.val < 1500072 ∧
    v < 16 ∧ word * 16 + v < 16^(j.val + 1) ∧ word * 16 + v < 2^32 := by
  have lim : 16^j.val ≤ (16:Nat)^7 := Nat.pow_le_pow_right (by decide) (by omega)
  intro v
  rw [Nat.pow_succ]
  unfold v
  split <;> omega

theorem hex_output (x : BitVec 32) (index : Fin 8) :
    let scale := 16^(7 - index.val)
    0 < scale ∧ x.toNat / scale % 16 < 16 ∧
    (scale / 16 = 0 ↔ index.val = 7) := by
  intro scale
  refine ⟨Nat.pow_pos (by decide), Nat.mod_lt _ (by decide), ?_⟩
  unfold scale
  by_cases final : index.val = 7
  · simp [final]
  · have hi : 16^1 ≤ (16:Nat)^(7 - index.val) :=
      Nat.pow_le_pow_right (by decide) (by omega)
    omega

end Axiom.Native.SourceDigest
