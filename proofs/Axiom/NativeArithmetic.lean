import Axiom.NativeMemory

/-!
# The integer operations of the native compiler

`compiler/arm.ax` and `compiler/x86.ax`, binary operations. Compare the
mathematical answer, with explicit error cases, to the signed value of a
64-bit result. A trap has no result. Bit vectors model the instructions
on their operands, including the high product and remainder adjustment.
They do not model instruction decoding, flags outside each operation or
allocation of registers. The proof concerns these maps, not emitted text.
-/

namespace Axiom.Native

inductive Op where
  | add | sub | mul | div | rem | eq | ne | lt | le | gt | ge

def checked (z : Int) : Option Int :=
  if z ≥ 2^63 ∨ z < -2^63 then none else some z

/-- Integer division truncates toward zero. Remainder is Euclidean.
Both reject the one nonzero divisor pair whose quotient does not fit. -/
def math (op : Op) (a b : Int) : Option Int :=
  match op with
  | .add => checked (a + b)
  | .sub => checked (a - b)
  | .mul => checked (a * b)
  | .div => if b = 0 ∨ (a = -2^63 ∧ b = -1) then none else some (a.tdiv b)
  | .rem => if b = 0 ∨ (a = -2^63 ∧ b = -1) then none else some (a % b)
  | .eq => some (if a = b then 1 else 0)
  | .ne => some (if a ≠ b then 1 else 0)
  | .lt => some (if a < b then 1 else 0)
  | .le => some (if a ≤ b then 1 else 0)
  | .gt => some (if a > b then 1 else 0)
  | .ge => some (if a ≥ b then 1 else 0)

/-- Signed overflow bits tested by JO and B.VC. -/
def addOverflow (x y : Word) : Bool :=
  x.msb == y.msb && !((x + y).msb == x.msb)

def subOverflow (x y : Word) : Bool :=
  (!x.msb && y.msb && (x - y).msb) || (x.msb && !y.msb && !(x - y).msb)

theorem signed_flags (x y : Word) :
    addOverflow x y = x.saddOverflow y ∧ subOverflow x y = x.ssubOverflow y :=
  ⟨(BitVec.saddOverflow_eq x y).symm, (BitVec.ssubOverflow_eq x y).symm⟩

/-- ARM uses SMULH to obtain the top half of the signed product, then
compares it to all copies of the sign bit of the bottom half. -/
def mulOverflow (target : Target) (x y : Word) : Bool :=
  match target with
  | .x86_64 => x.smulOverflow y
  | .arm64 =>
    let wide := x.signExtend 128 * y.signExtend 128
    (wide >>> 64).setWidth 64 != (x * y).sshiftRight 63

private theorem high_test (p : BitVec 128) :
    ((p >>> 64).setWidth 64 != (p.setWidth 64).sshiftRight 63) =
      (((BitVec.intMax 64).signExtend 128 |>.slt p) ||
       p.slt ((BitVec.intMin 64).signExtend 128)) := by
  apply Bool.eq_iff_iff.mpr
  have := p.isLt
  simp only [bne_iff_ne, ne_eq, ← BitVec.toNat_inj, Bool.or_eq_true,
    BitVec.slt_iff_toInt_lt, BitVec.toInt_signExtend_of_le (by decide : 64 ≤ 128),
    BitVec.toNat_sshiftRight, BitVec.msb_eq_toNat, decide_eq_true_eq,
    BitVec.toNat_setWidth, BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow,
    show (BitVec.intMax 64).toInt = 2^63 - 1 by decide,
    show (BitVec.intMin 64).toInt = -2^63 by decide, BitVec.toInt_eq_toNat_cond]
  split <;> split <;> omega

theorem multiply_guard (target : Target) (x y : Word) :
    mulOverflow target x y = x.smulOverflow y := by
  cases target with
  | x86_64 => rfl
  | arm64 =>
    have low (a : Word) : (a.signExtend 128).setWidth 64 = a := by
      ext i hi
      simp [BitVec.getElem_setWidth, BitVec.getElem_signExtend, hi, show i < 128 by omega]
    have h := high_test (x.signExtend 128 * y.signExtend 128)
    rw [BitVec.setWidth_mul _ _ (by decide), low, low] at h
    rw [mulOverflow, h, BitVec.smulOverflow_eq]
    rfl

def badDiv (x y : Word) : Prop :=
  y = 0#64 ∨ (x = BitVec.intMin 64 ∧ y = -1#64)

instance (x y : Word) : Decidable (badDiv x y) := by unfold badDiv; infer_instance

private theorem div_guard (x y : Word) :
    badDiv x y ↔ y.toInt = 0 ∨ (x.toInt = -2^63 ∧ y.toInt = -1) := by
  unfold badDiv
  rw [← BitVec.toInt_inj, ← BitVec.toInt_inj (x := x), ← BitVec.toInt_inj (x := y) (y := -1#64),
    BitVec.toInt_zero, BitVec.toInt_intMin_of_pos (by decide),
    show (-1#64).toInt = -1 by decide]

private theorem safePair {x y : Word} (ok : ¬ badDiv x y) :
    x ≠ BitVec.intMin 64 ∨ y ≠ -1#64 := by
  by_cases hx : x = BitVec.intMin 64
  · exact .inr fun hy => ok (.inr ⟨hx, hy⟩)
  · exact .inl hx

/-- IDIV returns both values. The ARM sequence uses MSUB with the quotient. -/
def rawRem (target : Target) (x y : Word) : Word :=
  match target with
  | .x86_64 => x.srem y
  | .arm64 => x - x.sdiv y * y

theorem raw_remainder_exact (target : Target) (x y : Word) (ok : ¬ badDiv x y) :
    (rawRem target x y).toInt = x.toInt.tmod y.toInt := by
  cases target with
  | x86_64 => exact BitVec.toInt_srem x y
  | arm64 =>
    rw [← BitVec.toInt_srem, BitVec.toInt_inj]
    have rem := congrArg (BitVec.ofInt 64) (BitVec.toInt_srem x y)
    rw [BitVec.ofInt_toInt, Int.tmod_def, Int.mul_comm, Int.sub_eq_add_neg,
      ← BitVec.toInt_sdiv_of_ne_or_ne x y (safePair ok),
      BitVec.ofInt_add, BitVec.ofInt_neg, BitVec.ofInt_mul,
      BitVec.ofInt_toInt, BitVec.ofInt_toInt, BitVec.ofInt_toInt] at rem
    rw [rem, rawRem, BitVec.sub_eq_add_neg]

/-- Adjust a negative remainder without negating the minimum signed word. -/
def euclidean (r d : Word) : Word :=
  if r.msb then
    if d.msb then r - d else r + d
  else r

theorem remainder_exact (target : Target) (x y : Word) (ok : ¬ badDiv x y) :
    (euclidean (rawRem target x y) y).toInt = x.toInt % y.toInt := by
  have nz : y.toInt ≠ 0 := fun h => ok ((div_guard x y).mpr (.inl h))
  have small := Int.emod_lt x.toInt nz
  have positive := Int.emod_nonneg x.toInt nz
  have left := BitVec.le_toInt y
  have right := BitVec.toInt_lt (x := y)
  have raw := raw_remainder_exact target x y ok
  rw [Int.tmod_eq_emod] at raw
  have adjust : (if (rawRem target x y).toInt < 0 then
      if y.toInt < 0 then (rawRem target x y).toInt - y.toInt
      else (rawRem target x y).toInt + y.toInt
    else (rawRem target x y).toInt) = x.toInt % y.toInt := by
    split at raw <;> split <;> try omega
    all_goals split <;> omega
  have same : euclidean (rawRem target x y) y = BitVec.ofInt 64 (x.toInt % y.toInt) := by
    rw [← adjust, euclidean, BitVec.msb_eq_toInt, BitVec.msb_eq_toInt]
    simp only [decide_eq_true_eq]
    split
    · split
      · rw [Int.sub_eq_add_neg, BitVec.ofInt_add, BitVec.ofInt_neg,
          BitVec.ofInt_toInt, BitVec.ofInt_toInt, BitVec.sub_eq_add_neg]
      · rw [BitVec.ofInt_add, BitVec.ofInt_toInt, BitVec.ofInt_toInt]
    · rw [BitVec.ofInt_toInt]
  rw [same, BitVec.toInt_ofInt_eq_self (by decide) (by omega) (by omega)]

/-- Operand-level meaning of both targets. -/
def operate (target : Target) (op : Op) (x y : Word) : Option Word :=
  match op with
  | .add => if addOverflow x y then none else some (x + y)
  | .sub => if subOverflow x y then none else some (x - y)
  | .mul => if mulOverflow target x y then none else some (x * y)
  | .div => if badDiv x y then none else some (x.sdiv y)
  | .rem => if badDiv x y then none else some (euclidean (rawRem target x y) y)
  | .eq => some (if x = y then 1#64 else 0#64)
  | .ne => some (if x ≠ y then 1#64 else 0#64)
  | .lt => some (if x.slt y then 1#64 else 0#64)
  | .le => some (if x.sle y then 1#64 else 0#64)
  | .gt => some (if y.slt x then 1#64 else 0#64)
  | .ge => some (if y.sle x then 1#64 else 0#64)

theorem operation_exact (target : Target) (op : Op) (x y : Word) :
    (operate target op x y).map BitVec.toInt = math op x.toInt y.toInt := by
  cases op with
  | add =>
    rw [operate, (signed_flags x y).1, math, checked]
    split
    · next h => rw [if_pos (by simpa [BitVec.saddOverflow] using h)]; rfl
    · next h =>
      rw [if_neg (by simpa [BitVec.saddOverflow] using h), Option.map_some,
        BitVec.toInt_add_of_not_saddOverflow h]
  | sub =>
    rw [operate, (signed_flags x y).2, math, checked]
    split
    · next h => rw [if_pos (by simpa [BitVec.ssubOverflow] using h)]; rfl
    · next h =>
      rw [if_neg (by simpa [BitVec.ssubOverflow] using h), Option.map_some,
        BitVec.toInt_sub_of_not_ssubOverflow h]
  | mul =>
    rw [operate, multiply_guard, math, checked]
    split
    · next h => rw [if_pos (by simpa [BitVec.smulOverflow] using h)]; rfl
    · next h =>
      rw [if_neg (by simpa [BitVec.smulOverflow] using h), Option.map_some,
        BitVec.toInt_mul_of_not_smulOverflow h]
  | div =>
    simp only [operate, math, ← div_guard]
    split
    · rfl
    · next ok =>
      rw [Option.map_some, BitVec.toInt_sdiv_of_ne_or_ne x y (safePair ok)]
  | rem =>
    simp only [operate, math, ← div_guard]
    split
    · rfl
    · next ok => rw [Option.map_some, remainder_exact target x y ok]
  | eq | ne | lt | le | gt | ge =>
    simp only [operate, math, Option.map_some, BitVec.toInt_inj, ne_eq,
      BitVec.slt_iff_toInt_lt, BitVec.sle_iff_toInt_le, gt_iff_lt, ge_iff_le]
    split <;> simp only [BitVec.toInt_one (w := 64) (by decide), BitVec.toInt_zero]

end Axiom.Native
