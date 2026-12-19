import Axiom.NativeMemory

/-!
# Passing process arguments into Axiom

`compiler/arm.ax` and `compiler/x86.ax`, argumentByte. Model argc and
argv as a list of valid, immutable, addressable strings supplied by the
host. Each argument contains a finite byte prefix without NUL followed
by a readable terminator and arbitrary trailing bytes. The model proves
the two unsigned tests, the logical length up to that first terminator,
and the returned signed word. It does not verify the C library's strlen
implementation or the host pointers and allocations.
-/

namespace Axiom.Native

abbrev Bytes := List (BitVec 8)

structure Argument where
  text : Bytes
  noNul : 0#8 ∉ text
  size : text.length ≤ 2^63
  trailing : Bytes

structure Arguments where
  argv : List Argument
  argc : argv.length < 2^31

def Argument.storage (arg : Argument) : Bytes := arg.text ++ 0#8 :: arg.trailing

/-- Missing a terminator gives no length. The ABI precondition above
ensures that a valid argument always supplies one. -/
def cLength : Bytes → Option Nat
  | [] => none
  | b :: rest => if b = 0#8 then some 0 else (cLength rest).map Nat.succ

theorem first_nul (arg : Argument) : cLength arg.storage = some arg.text.length := by
  obtain ⟨bytes, valid, size, trailing⟩ := arg
  simp only [Argument.storage]
  clear size
  induction bytes with
  | nil => simp [cLength]
  | cons b rest ih =>
    simp only [List.mem_cons, not_or] at valid
    simp [cLength, Ne.symm valid.1, ih valid.2]

/-- Signed indexing in the source language. -/
def signedAt {α : Type} (values : List α) (i : Word) : Option α :=
  if 0 ≤ i.toInt then values[i.toInt.toNat]? else none

def argumentValue (args : Arguments) (i j : Word) : Word :=
  match signedAt args.argv i with
  | none => -2#64
  | some arg =>
    match signedAt arg.text j with
    | none => -1#64
    | some byte => byte.zeroExtend 64

/-- Read argv only below argc. Then read one byte only below strlen.
The first miss yields -2, the second yields -1. -/
def argumentLoad (args : Arguments) (i j : Word) : Option Word :=
  if valid : i.toNat < args.argv.length then
    let arg := args.argv[i.toNat]
    match cLength arg.storage with
    | none => none
    | some length =>
      if j.toNat < length then arg.storage[j.toNat]?.map (BitVec.zeroExtend 64)
      else some (-1#64)
  else some (-2#64)

theorem unsigned_index {α : Type} (values : List α) (bound : values.length ≤ 2^63)
    (i : Word) :
    signedAt values i = if h : i.toNat < values.length then some values[i.toNat] else none := by
  have := i.isLt
  rw [signedAt, BitVec.toInt_eq_toNat_cond]
  by_cases h : i.toNat < values.length
  · rw [dif_pos h, if_pos (by omega), if_pos (by omega), Int.toNat_natCast,
      List.getElem?_eq_getElem h]
  · rw [dif_neg h]
    split
    · rw [if_pos (by omega), Int.toNat_natCast, List.getElem?_eq_none (by omega)]
    · rw [if_neg (by omega)]

/-- All eight bytes of the chosen pointer are inside the argument vector.
The ABI is required to supply the vector without address wraparound. -/
theorem argv_bounds (args : Arguments) (base i : Word) (byte : Fin 8)
    (fits : base.toNat + args.argv.length * 8 ≤ 2^64)
    (hit : i.toNat < args.argv.length) :
    0 ≤ i.toInt ∧
    (base + i * 8#64).toNat = base.toNat + i.toNat * 8 ∧
    (base + i * 8#64).toNat + byte.val < base.toNat + args.argv.length * 8 ∧
    (base + (i <<< 3)).toNat = base.toNat + i.toNat * 8 := by
  have := args.argc
  have mult : i.toNat * 8 < 2^64 := by omega
  have plus : base.toNat + i.toNat * 8 < 2^64 := by omega
  rw [BitVec.toInt_eq_toNat_of_lt (by omega)]
  simp only [BitVec.toNat_add, BitVec.toNat_mul, show (8#64).toNat = 8 by decide,
    BitVec.toNat_shiftLeft, Nat.shiftLeft_eq, show 2^3 = 8 by decide,
    Nat.mod_eq_of_lt mult, Nat.mod_eq_of_lt plus, true_and, and_true]
  omega

/-- A successful byte read precedes the terminator and cannot wrap. -/
theorem argument_byte_bounds (arg : Argument) (base j : Word)
    (fits : base.toNat + arg.text.length < 2^64)
    (hit : j.toNat < arg.text.length) :
    0 ≤ j.toInt ∧ (base + j).toNat = base.toNat + j.toNat ∧
    (base + j).toNat < base.toNat + arg.text.length := by
  have := arg.size
  rw [BitVec.toInt_eq_toNat_of_lt (by omega), BitVec.toNat_add, Nat.mod_eq_of_lt (by omega)]
  omega

theorem argument_exact (args : Arguments) (i j : Word) :
    argumentLoad args i j = some (argumentValue args i j) := by
  have := args.argc
  rw [argumentLoad, argumentValue, unsigned_index args.argv (by omega)]
  split
  · next hit =>
    let arg := args.argv[i.toNat]
    simp only [first_nul]
    rw [unsigned_index arg.text arg.size]
    split
    · next inside =>
      rw [Argument.storage, List.getElem?_append_left inside,
        List.getElem?_eq_getElem inside]
      rfl
    · rfl
  · rfl

/-- The caller can observe only a byte or a missing-value code. -/
theorem argument_range (args : Arguments) (i j : Word) :
    let v := (argumentValue args i j).toInt
    v = -2 ∨ v = -1 ∨ (0 ≤ v ∧ v < 256) := by
  simp only [argumentValue]
  split
  · decide
  · split
    · decide
    · next b _ =>
      have bound := b.isLt
      have widened : (b.zeroExtend 64).toNat = b.toNat :=
        BitVec.toNat_setWidth_of_le (by decide)
      rw [BitVec.toInt_eq_toNat_of_lt (by rw [widened]; omega), widened]
      omega

end Axiom.Native
