import Axiom.NativeProjection

/-!
# Exact fractional constants

For n / 10^k, remove one factor of five per decimal place. A successful
test supplies a signed coefficient with no more than 53 significant bits
over 2^k. This represents an exact dyadic number. The host assembler's
conversion of the original literal is tested separately.
-/

namespace Axiom.Native.Fraction

def strip : Nat → Int → Option Int
  | 0, n => some n
  | k+1, n => if n % 5 = 0 then strip k (n / 5) else none

theorem strip_exact (k : Nat) (n c : Int) :
    strip k n = some c ↔ n = c * 5^k := by
  induction k generalizing n with
  | zero => simp [strip]
  | succ k ih =>
    rw [strip, Int.pow_succ, ← Int.mul_assoc]
    split
    · rw [ih]
      omega
    · simp
      omega

def allowed (k : Nat) (n : Int) : Option Int := do
  let c ← strip k n
  if k ≤ 18 ∧ -9007199254740991 ≤ c ∧ c ≤ 9007199254740991 then some c else none

theorem allowed_exact (k : Nat) (n c : Int) :
    allowed k n = some c ↔
    n = c * 5^k ∧ k ≤ 18 ∧ -9007199254740991 ≤ c ∧ c ≤ 9007199254740991 := by
  rw [← strip_exact]
  unfold allowed
  cases h : strip k n with
  | none => simp
  | some x =>
    simp only [Option.bind_eq_bind, Option.bind_some, Option.some.injEq]
    split <;> simp_all <;> omega

theorem decimal_factor (k : Nat) : (10 : Int)^k = 5^k * 2^k := by
  induction k with
  | zero => decide
  | succ k ih =>
    simp only [Int.pow_succ, ih]
    rw [show (10 : Int) = 5 * 2 by decide]
    ac_rfl

/-- Cross-multiplication states equality without depending on floating
point operations or adding a library of rationals. -/
theorem dyadic_value {k : Nat} {n c : Int} (ok : allowed k n = some c) :
    n * 2^k = c * 10^k ∧ -(2^53) < c ∧ c < 2^53 ∧ k ≤ 18 := by
  obtain ⟨eq, bound, lo, hi⟩ := (allowed_exact k n c).mp ok
  refine ⟨?_, by omega, by omega, bound⟩
  rw [eq, decimal_factor, Int.mul_assoc]

theorem rejected_fifth {k : Nat} {n : Int} (miss : n % 5 ≠ 0) :
    allowed (k+1) n = none := by
  simp [allowed, strip, miss]

theorem example_angle : allowed 1 (-225) = some (-45) := by decide
theorem example_share : allowed 2 25 = some 1 := by decide

example : allowed 1 1 = none := by decide
example : allowed 19 0 = none := by decide

end Axiom.Native.Fraction
