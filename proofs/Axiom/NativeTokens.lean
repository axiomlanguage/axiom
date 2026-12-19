import Axiom.NativeArithmetic
import Axiom.NativeArguments

/-!
# Structural source bytes and descriptors in the same cell

Model `treeByte`, `readTreeToken`, `writeTreeToken` and byte writes
in `compiler/structure-lex.ax`, including the formatter's 999 marker and
`streamClear` in `lines-write.ax`. Positions here are physical cell
indices. The executable compiler has a separate five-byte packing scheme.

The byte stream from the host is finite. The model stops before a rejected
write. It does not model diagnostic side effects, choose token boundaries
or prove each caller has performed its own bounds checks.
-/

namespace Axiom.Native.Tokens

abbrev radix : Nat := 2000000000

def token (next kind : Nat) := next * 1000 + kind

theorem token_exact (next kind : Nat) (position : next ≤ 1939997) (valid : kind < 1000) :
    token next kind < radix ∧ token next kind / 1000 = next ∧
    token next kind % 1000 = kind := by
  unfold token radix
  omega

theorem distinct_markers (next kind : Nat) (positive : 1 ≤ next) (valid : kind ≤ 258) :
    999 < token next kind ∧ token next kind % 1000 ≠ 999 ∧
    token 0 999 = 999 ∧ token 0 0 = 0 := by
  unfold token
  omega

def low (w : Word) : Word := BitVec.ofNat 64 (w.toNat % 256)
def bytes (m : Memory) : Memory := fun p => low (m p)
def get (m : Memory) (p : Nat) := (m p).toNat / 256

theorem byte_exact (w : Word) :
    (low w).toNat = w.toNat % 256 ∧ (low w).toNat < 256 ∧ low (low w) = low w := by
  simp only [low, BitVec.toNat_ofNat, ← BitVec.toNat_inj]
  omega

/-- The low byte agrees with Euclidean remainder even on old scratch
containing a negative word. Descriptor division is used on nonnegative cells. -/
theorem read_fields (t : Target) (w : Word) :
    (operate t .rem w 256#64).map BitVec.toInt = some (low w).toNat ∧
    (w.toNat < 2^63 →
      (operate t .div w 256#64).map BitVec.toInt = some (↑(w.toNat / 256) : Int)) := by
  rw [operation_exact, operation_exact, (byte_exact w).1,
    show (256#64).toInt = 256 by decide]
  constructor
  · simp only [math, BitVec.toInt_eq_toNat_cond]
    split <;> simp <;> omega
  · intro positive
    rw [BitVec.toInt_eq_toNat_of_lt (x := w) (by omega)]
    simp [math, Int.tdiv_eq_ediv]

def replacement (old : Word) (v : Nat) : Word :=
  low old + 256#64 * BitVec.ofNat 64 v

def put (m : Memory) (p v : Nat) := written m p (replacement (m p) v)

/-- The guards precede any load. On rejection no update is produced. -/
def checkedPut (m : Memory) (p v : Int) : Option Memory :=
  if p < 1 ∨ 1939996 < p ∨ v < 0 ∨ 2000000000 ≤ v then none
  else some (put m p.toNat v.toNat)

theorem write_guard (m : Memory) (p v : Int) :
    (checkedPut m p v).isSome ↔ 1 ≤ p ∧ p ≤ 1939996 ∧ 0 ≤ v ∧ v < 2000000000 := by
  unfold checkedPut
  split <;> simp <;> omega

theorem replacement_fits (old : Word) (v : Nat) (valid : v < radix) :
    (replacement old v).toNat = old.toNat % 256 + 256 * v ∧
    (replacement old v).toNat ≤ 511999999999 ∧ 256 * v < 2^63 ∧
    (replacement old v).toNat < 2^63 := by
  unfold radix at valid
  simp only [replacement, BitVec.toNat_add, BitVec.toNat_mul, (byte_exact old).1,
    show (256#64).toNat = 256 by decide, BitVec.toNat_ofNat]
  omega

/-- No target-specific arithmetic failure can intervene in descriptor
construction. Multiplication precedes addition. -/
theorem arithmetic (t : Target) (old : Word) (v : Nat) (valid : v < radix) :
    (operate t .mul 256#64 (BitVec.ofNat 64 v)).map BitVec.toInt = some (↑(256 * v) : Int) ∧
    (operate t .add (low old) (256#64 * BitVec.ofNat 64 v)).map BitVec.toInt =
      some (replacement old v).toInt := by
  obtain ⟨value, _, scale, total⟩ := replacement_fits old v valid
  have digit := byte_exact old
  have input : (BitVec.ofNat 64 v).toNat = v := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by unfold radix at valid; omega)]
  have product : (256#64 * BitVec.ofNat 64 v).toNat = 256 * v := by
    rw [BitVec.toNat_mul, input, show (256#64).toNat = 256 by decide, Nat.mod_eq_of_lt (by omega)]
  rw [operation_exact, operation_exact, show (256#64).toInt = 256 by decide,
    BitVec.toInt_eq_toNat_of_lt (x := BitVec.ofNat 64 v) (by omega), input,
    BitVec.toInt_eq_toNat_of_lt (x := low old) (by omega),
    BitVec.toInt_eq_toNat_of_lt (x := 256#64 * BitVec.ofNat 64 v) (by omega), product,
    BitVec.toInt_eq_toNat_of_lt (x := replacement old v) (by omega), value, digit.1]
  simp only [math, checked, if_neg (by omega : ¬(256 * (v : Int) ≥ 2^63 ∨ 256 * (v : Int) < -2^63))]
  split <;> simp <;> omega

def checkedGet (m : Memory) (p : Int) : Option Int :=
  if p < 0 ∨ 1939999 < p then none else some ((m p.toNat).toInt.tdiv 256)

theorem read_guard (m : Memory) (p : Int) :
    (checkedGet m p).isSome ↔ 0 ≤ p ∧ p.toNat < 1940000 := by
  unfold checkedGet
  split <;> simp <;> omega

/-- All byte reads are unchanged. Every other cell, including its token,
is unchanged as a full word. The selected descriptor reads back exactly. -/
theorem put_get (m : Memory) (p v q : Nat) (valid : v < radix) :
    bytes (put m p v) q = bytes m q ∧
    get (put m p v) q = (if q = p then v else get m q) ∧
    (q ≠ p → put m p v q = m q) := by
  by_cases same : q = p
  · subst q
    simp only [bytes, get, put, written, ↓reduceIte, ← BitVec.toNat_inj, (byte_exact _).1,
      (replacement_fits _ _ valid).1]
    omega
  · simp [bytes, get, put, written, same]

theorem stored_token (t : Target) (base : Word) (fits : Storage.Fits .extended base)
    (m : Memory) (p v : Int) (next : Memory) (ok : checkedPut m p v = some next) :
    let k := p.toNat
    (Storage.address .extended t base (BitVec.ofNat 64 k)).map BitVec.toNat = some (base.toNat + k * 8) ∧
    base.toNat + 8 ≤ base.toNat + k * 8 ∧
    base.toNat + k * 8 + 7 < base.toNat + 1940000 * 8 ∧
    bytes next = bytes m ∧ get next k = v.toNat ∧
    ∀ i, i ≠ k → next i = m i := by
  obtain ⟨lo, hi, nonneg, bound⟩ := (write_guard m p v).mp (by simp [ok])
  have valid : v.toNat < radix := by unfold radix; omega
  rw [checkedPut, if_neg (by omega), Option.some.injEq] at ok
  subst next
  have exact := Storage.indexed .extended t base fits p.toNat (by change p.toNat < 2097152; omega)
  exact ⟨exact.1, by omega, by omega, funext fun i => (put_get m _ _ i valid).1,
    (put_get m p.toNat _ p.toNat valid).2.1.trans (if_pos rfl),
    fun i => (put_get m _ _ i valid).2.2⟩

/-- Connecting both signed guards with the nonnegative descriptor
invariant established by a successful store. -/
theorem checked_roundtrip (m : Memory) (p v : Int) (next : Memory)
    (ok : checkedPut m p v = some next) :
    checkedGet next p = some v := by
  obtain ⟨lo, hi, nonneg, bound⟩ := (write_guard m p v).mp (by simp [ok])
  have valid : v.toNat < radix := by unfold radix; omega
  rw [checkedPut, if_neg (by omega), Option.some.injEq] at ok
  subst next
  have fit := replacement_fits (m p.toNat) v.toNat valid
  rw [checkedGet, if_neg (by omega), put, written, if_pos rfl,
    BitVec.toInt_eq_toNat_of_lt (x := replacement (m p.toNat) v.toNat) (by omega)]
  simp [Int.tdiv_eq_ediv]
  omega

/-- A byte store deliberately invalidates any old descriptor, including
a marker. The same operation installs a zero sentinel. -/
theorem byte_store (m : Memory) (p : Nat) (b : BitVec 8) :
    let next := written m p (b.zeroExtend 64)
    (bytes next p).toNat = b.toNat ∧ get next p = 0 ∧
    ∀ q, q ≠ p → next q = m q := by
  have := b.isLt
  simp only [bytes, low, get, written, ↓reduceIte, BitVec.toNat_ofNat, BitVec.toNat_setWidth]
  exact ⟨by omega, by omega, fun _ ne => if_neg ne⟩

def clear (m : Memory) (first : Nat) : Nat → Memory
  | 0 => m
  | n + 1 => put (clear m first n) (first + n) 0

theorem clear_exact (m : Memory) (first n i : Nat) :
    clear m first n i = if first ≤ i ∧ i < first + n then bytes m i else m i := by
  induction n with
  | zero => rw [clear, if_neg (by omega)]
  | succ n ih =>
    simp only [clear, put, written]
    by_cases same : i = first + n
    · subst i
      rw [if_pos rfl, if_pos (by omega), ih, if_neg (by omega)]
      simp [replacement, bytes]
    · rw [if_neg same, ih]
      split <;> split <;> first | rfl | omega

theorem clear_safe (m : Memory) (first n : Nat)
    (start : 1 ≤ first) (stop : first + n ≤ 1939997) :
    bytes (clear m first n) = bytes m ∧
    ∀ i < n, 1 ≤ first + i ∧ first + i ≤ 1939996 ∧ get (clear m first n) (first + i) = 0 := by
  constructor
  · funext i
    rw [bytes, clear_exact]
    split
    · exact (byte_exact _).2.2
    · rfl
  · intro i inside
    refine ⟨by omega, by omega, ?_⟩
    rw [get, clear_exact, if_pos (by omega)]
    exact Nat.div_eq_of_lt (byte_exact _).2.1

example : checkedGet (put (fun _ => 0#64) 1939996 (token 1939997 258)) 1939996 =
    some (token 1939997 258) := by decide
example : checkedGet (fun _ => 0#64) 1940000 = none := by decide
example : (checkedPut (fun _ => 0#64) 1939997 999).isSome = false := by decide
example : (checkedPut (fun _ => 0#64) 1 2000000000).isSome = false := by decide
example : (replacement (-1#64) 1999999999).toNat = 511999999999 := by decide

end Axiom.Native.Tokens
