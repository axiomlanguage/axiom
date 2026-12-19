import Axiom.NativeNumeric

/-!
# Projecting exact units onto integer candidates

`compiler/set-exact.ax` represents a decimal by an integer number of
units and a positive scale. `setProject` in `set-code.ax` projects these
leaves before testing a candidate. All products involving the candidate
in the specification below are mathematical. The projected predicate
requires only signed comparisons and an optional remainder at runtime.
-/

namespace Axiom.Native.Numeric

def setFloor (n scale : Int) :=
  if n < 0 ∧ n % scale ≠ 0 then n.tdiv scale - 1 else n.tdiv scale

def setCeiling (n scale : Int) :=
  if 0 < n ∧ n % scale ≠ 0 then n.tdiv scale + 1 else n.tdiv scale

theorem floor_exact (n scale : Int) (positive : 0 < scale) :
    setFloor n scale = n / scale := by
  simp only [setFloor, Int.tdiv_eq_ediv, Int.dvd_iff_emod_eq_zero, Int.sign_eq_one_of_pos positive]
  split <;> split <;> omega

theorem ceiling_exact (n scale : Int) (positive : 0 < scale) :
    setCeiling n scale = -((-n) / scale) := by
  have zero : n = 0 → n % scale = 0 := by rintro rfl; simp
  simp only [setCeiling, Int.tdiv_eq_ediv, Int.neg_ediv, Int.dvd_iff_emod_eq_zero,
    Int.sign_eq_one_of_pos positive]
  split <;> split <;> split <;> omega

theorem lower_project (x endpoint scale : Int) (positive : 0 < scale) :
    setCeiling endpoint scale ≤ x ↔ endpoint ≤ x * scale := by
  have negative := Int.le_ediv_iff_mul_le (a := -x) (b := -endpoint) positive
  rw [Int.neg_mul] at negative
  rw [ceiling_exact _ _ positive]
  omega

theorem upper_project (x endpoint scale : Int) (positive : 0 < scale) :
    x ≤ setFloor endpoint scale ↔ x * scale ≤ endpoint := by
  rw [floor_exact _ _ positive, Int.le_ediv_iff_mul_le positive]

def period (scale stride : Int) := stride / (Int.gcd stride scale : Int)

theorem period_positive (scale stride : Int) (positive : 0 < stride) :
    0 < period scale stride :=
  Int.ediv_pos_of_pos_of_dvd positive (Int.natCast_nonneg _) (Int.gcd_dvd_left _ _)

/-- Any particular solution determines the entire residue class.
Existence of that solution already implies that the gcd divides the
anchor. No modular-inverse algorithm is assumed. -/
theorem gcd_reduction (x scale stride anchor solution : Int)
    (positive : 0 < stride) (solves : solution * scale % stride = anchor % stride) :
    x * scale % stride = anchor % stride ↔
      x % period scale stride = solution % period scale stride := by
  have g := Int.gcd_pos_of_ne_zero_left scale (by omega : stride ≠ 0)
  have nz : (Int.gcd stride scale : Int) ≠ 0 := by omega
  rw [← solves, Int.emod_eq_emod_iff_emod_sub_eq_zero,
    Int.emod_eq_emod_iff_emod_sub_eq_zero, ← Int.dvd_iff_emod_eq_zero,
    ← Int.dvd_iff_emod_eq_zero, ← Int.sub_mul, Int.mul_comm _ scale, period,
    Int.ediv_dvd_iff_dvd_mul (Int.gcd_dvd_left _ _) nz,
    Int.dvd_gcd_mul_iff_dvd_mul]

theorem gcd_necessary {x scale stride anchor : Int}
    (solves : x * scale % stride = anchor % stride) :
    (Int.gcd stride scale : Int) ∣ anchor := by
  have diff : stride ∣ x * scale - anchor :=
    Int.dvd_iff_emod_eq_zero.mpr (Int.emod_eq_emod_iff_emod_sub_eq_zero.mp solves)
  have common := Int.dvd_trans (Int.gcd_dvd_left stride scale) diff
  exact (Int.dvd_iff_dvd_of_dvd_sub common).mp (Int.dvd_mul_of_dvd_right (Int.gcd_dvd_right _ _))

theorem gcd_impossible (x scale stride anchor : Int)
    (impossible : ¬(Int.gcd stride scale : Int) ∣ anchor) :
    x * scale % stride ≠ anchor % stride := fun solved => impossible (gcd_necessary solved)

/-- Optional bounds model open ends. A zero stride denotes a continuous
leaf before projection. Its integer projection has unit stride. -/
structure Units where
  lo : Option Int
  hi : Option Int
  anchor : Int
  stride : Int
  scale : Int
  positive : 0 < scale

def Units.has (r : Units) (x : Int) :=
  above r.lo (x * r.scale) ∧ below r.hi (x * r.scale) ∧
    (r.stride = 0 ∨ x * r.scale % r.stride = r.anchor % r.stride)

def project (r : Units) (step residue : Int) (positive : 0 < step) : Band :=
  ⟨r.lo.map (fun n => setCeiling n r.scale), r.hi.map (fun n => setFloor n r.scale),
    residue, step, positive⟩

theorem projected (r : Units) (step residue x : Int) (positive : 0 < step)
    (test : (r.stride = 0 ∨ x * r.scale % r.stride = r.anchor % r.stride) ↔
      x % step = residue % step) :
    (project r step residue positive).has x ↔ r.has x := by
  simp only [Band.has, Units.has, project, ← residue_exact, test]
  cases lower : r.lo <;> cases upper : r.hi <;>
    simp [above, below, lower_project _ _ _ r.positive, upper_project _ _ _ r.positive]

theorem continuous (r : Units) (x : Int) (unstepped : r.stride = 0) :
    (project r 1 0 (by decide)).has x ↔ r.has x :=
  projected _ _ _ _ _ (by simp [unstepped])

theorem fractional (r : Units) (solution x : Int) (step : 0 < r.stride)
    (solved : solution * r.scale % r.stride = r.anchor % r.stride) :
    (project r (period r.scale r.stride) solution (period_positive _ _ step)).has x ↔
    r.has x := by
  apply projected
  rw [or_iff_right (by omega : r.stride ≠ 0), gcd_reduction x _ _ _ _ step solved]

/-- A fractional singleton has no integer witness unless the scale
divides its numerator. -/
theorem exact_point (numerator scale x : Int) (positive : 0 < scale) :
    setCeiling numerator scale ≤ x ∧ x ≤ setFloor numerator scale ↔
    scale ∣ numerator ∧ x = numerator.tdiv scale := by
  rw [lower_project _ _ _ positive, upper_project _ _ _ positive]
  constructor
  · intro bounds
    have eq : numerator = x * scale := by omega
    have d : scale ∣ numerator := ⟨x, by rw [eq, Int.mul_comm]⟩
    exact ⟨d, by rw [Int.tdiv_eq_ediv_of_dvd d, eq, Int.mul_ediv_cancel _ (by omega)]⟩
  · rintro ⟨d, rfl⟩
    rw [Int.tdiv_eq_ediv_of_dvd d, Int.ediv_mul_cancel_of_emod_eq_zero (Int.emod_eq_zero_of_dvd d)]
    exact ⟨Int.le_refl _, Int.le_refl _⟩

/-- The common-factor branch divides the candidate multiplier, stride
and current residue together. The alternative branch detects a miss. -/
theorem factor_drop (x stride residue f : Int) (positive : 0 < f)
    (ds : f ∣ stride) (dr : f ∣ residue) :
    (x * f) % stride = residue ↔ x % (stride / f) = residue / f := by
  obtain ⟨d, rfl⟩ := ds
  obtain ⟨r, rfl⟩ := dr
  rw [Int.mul_comm x f, Int.mul_emod_mul_of_pos _ _ positive,
    Int.mul_eq_mul_left_iff (by omega), Int.mul_ediv_cancel_left _ (by omega),
    Int.mul_ediv_cancel_left _ (by omega)]

theorem factor_miss (x stride residue f : Int) (ds : f ∣ stride) (miss : ¬ f ∣ residue) :
    (x * f) % stride ≠ residue := by
  rintro rfl
  apply miss
  rw [Int.emod_def]
  exact Int.dvd_sub (Int.dvd_mul_of_dvd_right (Int.dvd_refl f)) (Int.dvd_mul_of_dvd_left ds)

/-- The exhaustive search in setResidue never needs k = factor. -/
theorem carry_found (stride residue f : Int) (factor : f = 2 ∨ f = 5)
    (coprime : stride % f ≠ 0) :
    ∃ k : Int, 0 ≤ k ∧ k < f ∧ (residue % f + k * (stride % f)) % f = 0 := by
  rcases factor with rfl | rfl
  · by_cases first : residue % 2 = 0
    · exact ⟨0, by omega, by omega, by omega⟩
    · exact ⟨1, by omega, by omega, by omega⟩
  · have cases : residue % 5 = 0 ∨ (residue % 5 + stride % 5) % 5 = 0 ∨
        (residue % 5 + 2 * (stride % 5)) % 5 = 0 ∨
        (residue % 5 + 3 * (stride % 5)) % 5 = 0 ∨
        (residue % 5 + 4 * (stride % 5)) % 5 = 0 := by
      have alternatives : ∀ a b : Fin 5, (b.val : Int) ≠ 0 →
          (a.val : Int) = 0 ∨
          ((a.val : Int) + b.val) % 5 = 0 ∨
          ((a.val : Int) + 2 * b.val) % 5 = 0 ∨
          ((a.val : Int) + 3 * b.val) % 5 = 0 ∨
          ((a.val : Int) + 4 * b.val) % 5 = 0 := by decide
      have finite := alternatives ⟨(residue % 5).toNat, by omega⟩
        ⟨(stride % 5).toNat, by omega⟩
      simp only [Int.toNat_of_nonneg (Int.emod_nonneg _ (by decide : (5:Int) ≠ 0))] at finite
      exact finite coprime
    rcases cases with first | one | two | three | four
    · exact ⟨0, by omega, by omega, by omega⟩
    · exact ⟨1, by omega, by omega, by omega⟩
    · exact ⟨2, by omega, by omega, two⟩
    · exact ⟨3, by omega, by omega, three⟩
    · exact ⟨4, by omega, by omega, four⟩

theorem factor_coprime (stride f : Int) (positive : 0 < stride) (factor : f = 2 ∨ f = 5)
    (miss : stride % f ≠ 0) : Int.gcd stride f = 1 := by
  rw [Int.gcd_eq_natAbs_gcd_natAbs, Nat.gcd_comm, Nat.gcd_rec]
  rcases factor with rfl | rfl
  · change Nat.gcd (stride.natAbs % 2) 2 = 1
    rw [show stride.natAbs % 2 = 1 by omega]
    decide
  · change Nat.gcd (stride.natAbs % 5) 5 = 1
    have cases : stride.natAbs % 5 = 1 ∨ stride.natAbs % 5 = 2 ∨
      stride.natAbs % 5 = 3 ∨ stride.natAbs % 5 = 4 := by omega
    rcases cases with h | h | h | h <;> rw [h] <;> decide

def carry (stride residue f k : Int) :=
  residue / f + k * (stride / f) + (residue % f + k * (stride % f)) / f

/-- Divide the two summands first. The equality mentions a potentially
large mathematical sum which the native calculation never needs. -/
theorem carry_exact (stride residue f k : Int)
    (found : (residue % f + k * (stride % f)) % f = 0) :
    carry stride residue f k * f = residue + k * stride := by
  have digits := Int.ediv_mul_cancel_of_emod_eq_zero found
  have left := Int.emod_add_ediv_mul residue f
  have right := congrArg (k * ·) (Int.emod_add_ediv_mul stride f)
  unfold carry
  rw [Int.add_mul, Int.add_mul, digits, Int.mul_assoc k]
  simp only [Int.mul_add] at right
  omega

theorem carry_safe (stride residue f k : Int) (factor : f = 2 ∨ f = 5)
    (bounds : 0 ≤ residue ∧ residue < stride ∧ stride < 2^63)
    (tried : 0 ≤ k ∧ k < f) :
    0 ≤ residue % f + k * (stride % f) ∧ residue % f + k * (stride % f) < 25 ∧
    0 ≤ k * (stride / f) ∧ residue / f + k * (stride / f) < 2^63 ∧
    0 ≤ carry stride residue f k ∧ carry stride residue f k < stride := by
  unfold carry
  have choices : k = 0 ∨ k = 1 ∨ k = 2 ∨ k = 3 ∨ k = 4 := by omega
  rcases factor with rfl | rfl <;>
    rcases choices with rfl | rfl | rfl | rfl | rfl <;> omega

theorem factor_carry (x stride residue f k : Int) (factor : f = 2 ∨ f = 5)
    (bounds : 0 ≤ residue ∧ residue < stride ∧ stride < 2^63)
    (miss : stride % f ≠ 0) (tried : 0 ≤ k ∧ k < f)
    (found : (residue % f + k * (stride % f)) % f = 0) :
    (x * f) % stride = residue ↔ x % stride = carry stride residue f k := by
  have pos : 0 < stride := by omega
  have solution : carry stride residue f k * f % stride = residue % stride := by
    rw [carry_exact _ _ _ _ found, Int.add_mul_emod_self_right]
  have eq := gcd_reduction x _ _ _ _ pos solution
  have small := (carry_safe stride residue f k factor bounds tried).2.2.2.2
  rw [period, factor_coprime _ _ pos factor miss, Int.natCast_one, Int.ediv_one,
    Int.emod_eq_of_lt bounds.1 bounds.2.1, Int.emod_eq_of_lt small.1 small.2] at eq
  exact eq

/-- One completed trace of the decimal reduction loop. A product
remaining*f records the exact split of the multiplier at each step.
The carry case allows any successful search result, since uniqueness
of a chosen k is unnecessary for correctness. None is an impossible
congruence. -/
inductive Reduction : Int → Int → Int → Option (Int × Int) → Prop where
  | done : Reduction 1 s r (some (s, r))
  | unit : Reduction scale 1 0 (some (1, 0))
  | miss (ds : f ∣ s) (bad : ¬ f ∣ r) : Reduction (q * f) s r none
  | drop (pos : 0 < f) (ds : f ∣ s) (dr : f ∣ r)
      (tail : Reduction q (s / f) (r / f) result) : Reduction (q * f) s r result
  | adjust (factor : f = 2 ∨ f = 5)
      (bounds : 0 ≤ r ∧ r < s ∧ s < 2^63)
      (miss : s % f ≠ 0) (tried : 0 ≤ k ∧ k < f)
      (found : (r % f + k * (s % f)) % f = 0)
      (tail : Reduction q s (carry s r f k) result) : Reduction (q * f) s r result

def reducedTest (x : Int) : Option (Int × Int) → Prop
  | none => False
  | some (step, rest) => x % step = rest

theorem reduction_exact {scale stride residue : Int} {result : Option (Int × Int)}
    (trace : Reduction scale stride residue result) (x : Int) :
    x * scale % stride = residue ↔ reducedTest x result := by
  induction trace with
  | done | unit => simp [reducedTest]
  | miss ds bad =>
    rw [← Int.mul_assoc]
    exact iff_false_intro (factor_miss _ _ _ _ ds bad)
  | drop pos ds dr _ ih => rw [← Int.mul_assoc, factor_drop _ _ _ _ pos ds dr, ih]
  | adjust factor bounds miss tried found _ ih =>
    rw [← Int.mul_assoc, factor_carry _ _ _ _ _ factor bounds miss tried found, ih]

/-- The residual test after every completed factor step can directly
replace the scaled input comparison, including the divisibility miss. -/
theorem reduction_projected (r : Units) (x step residue : Int)
    (positive : 0 < r.stride) (good : 0 < step) (small : 0 ≤ residue ∧ residue < step)
    (trace : Reduction r.scale r.stride (r.anchor % r.stride) (some (step, residue))) :
    (project r step residue good).has x ↔ r.has x := by
  apply projected
  rw [or_iff_right (by omega : r.stride ≠ 0), reduction_exact trace, reducedTest,
    Int.emod_eq_of_lt small.1 small.2]

theorem reduction_empty (r : Units) (x : Int) (positive : 0 < r.stride)
    (trace : Reduction r.scale r.stride (r.anchor % r.stride) none) :
    ¬ r.has x := by
  rintro ⟨_, _, zero | eq⟩
  · omega
  · exact (reduction_exact trace x).mp eq

/-- Multiplying all three progression parameters by the same positive
common-denominator factor preserves the residue test. This also justifies
removing a common power of ten from a descriptor. -/
theorem common_factor (x step origin f : Int) (pos : 0 < f) :
    (x * f) % (step * f) = (origin * f) % (step * f) ↔ x % step = origin % step := by
  rw [Int.mul_comm x, Int.mul_comm step, Int.mul_comm origin, Int.mul_emod_mul_of_pos _ _ pos,
    Int.mul_emod_mul_of_pos _ _ pos, Int.mul_eq_mul_left_iff (by omega)]

abbrev high : Int := 2^63 - 1
abbrev low : Int := -(2^63)

/-- The guards in set-exact.ax use representable thresholds before
performing the requested operation. -/
theorem add_guard (a b : Int) (left : Signed a) (right : Signed b) :
    (¬((0 < b ∧ high - b < a) ∨ (b < 0 ∧ a < low - b)) ↔ Signed (a + b)) ∧
    (0 < b → Signed (high - b)) ∧ (b < 0 → Signed (low - b)) := by
  simp only [Signed, high, low] at *
  omega

theorem subtract_guard (a b : Int) (left : Signed a) (right : Signed b) :
    (¬((0 < b ∧ a < low + b) ∨ (b < 0 ∧ high + b < a)) ↔ Signed (a - b)) ∧
    (0 < b → Signed (low + b)) ∧ (b < 0 → Signed (high + b)) := by
  simp only [Signed, high, low] at *
  omega

def productAllowed (a b : Int) : Prop :=
  if b = 0 ∨ a = 0 then True else
  if 0 < b then low.tdiv b ≤ a ∧ a ≤ high.tdiv b else
  if a < 0 then high.tdiv b ≤ a else low.tdiv a ≤ b

private theorem lower_quotient (a b : Int) (pos : 0 < b) :
    low.tdiv b ≤ a ↔ low ≤ a * b := by
  simpa [setCeiling, low] using lower_project a low b pos

private theorem upper_quotient (a b : Int) (pos : 0 < b) :
    a ≤ high.tdiv b ↔ a * b ≤ high := by
  simpa [setFloor, high] using upper_project a high b pos

theorem product_guard (a b : Int) :
    productAllowed a b ↔ Signed (a * b) := by
  unfold productAllowed Signed
  split
  · next zero => rcases zero with rfl | rfl <;> simp
  · next nz =>
    split
    · next pos => rw [lower_quotient _ _ pos, upper_quotient _ _ pos]; unfold low high; omega
    · next negative =>
      split
      · next lt =>
        have test := upper_quotient (-a) (-b) (by omega)
        rw [Int.tdiv_neg, Int.neg_mul_neg] at test
        have nonnegative := Int.mul_nonneg_of_nonpos_of_nonpos
          (by omega : a ≤ 0) (by omega : b ≤ 0)
        unfold high at *
        omega
      · have test := lower_quotient b a (by omega)
        rw [Int.mul_comm b a] at test
        have nonpositive := Int.mul_nonpos_of_nonneg_of_nonpos
          (by omega : 0 ≤ a) (by omega : b ≤ 0)
        unfold low at *
        omega

/-- Sketch 61: 0..10 by 2 times 0.5 in tenths, before cancelling
a common power of ten. No floating-point operation is involved. -/
def half : Units := ⟨some 0, some 50, 0, 10, 10, by decide⟩

theorem half_values (x : Int) : half.has x ↔ 0 ≤ x ∧ x ≤ 5 := by
  simp [half, Units.has, above, below]
  omega

theorem half_reduction : Reduction 10 10 0 (some (1, 0)) :=
  .drop (q := 5) (f := 2) (by decide) (by decide) (by decide)
    (.drop (q := 1) (f := 5) (by decide) (by decide) (by decide) .done)

theorem half_compilation (x : Int) :
    run x (compile (.band (project half 1 0 (by decide)))) = true ↔ 0 ≤ x ∧ x ≤ 5 := by
  rw [compilation, member, reduction_projected half x _ _ (by decide) _ (by decide)
    half_reduction, half_values]

example : setCeiling (-19) 10 = -1 := by decide
example : setFloor (-19) 10 = -2 := by decide
example : setCeiling 19 10 = 2 := by decide
example : setFloor 19 10 = 1 := by decide
example : period 10 6 = 3 := by decide
example : carry 7 1 5 2 = 3 := by decide
example : run (-1) (bandTest (interval (-2^63) (2^63-1) (2^63-1) (by decide))) = true :=
  by decide
example : run 0 (bandTest (interval (-2^63) (2^63-1) (2^63-1) (by decide))) = false :=
  by decide

end Axiom.Native.Numeric
