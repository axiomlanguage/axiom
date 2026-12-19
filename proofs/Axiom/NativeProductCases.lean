import Axiom.NativeExpectedLabels
import Axiom.NativeStorageSelection

/-!
# Exhaustive routes over finite products

Axes are already resolved signature entries. A pattern and an input carry
the declared domain beside each ordinal. At runtime only the ordinals are
compared. The model assumes accurate domain sizes, correct binding and
well-typed values. It covers the product guard, ordinal encoding, coverage
mask and the comparisons before each arm. It does not verify parsing,
binder lookahead, arm bodies, emitted jumps or the assembly.
-/

namespace Axiom.Native.ProductCases

structure Axis where
  domain : Nat
  radix : Nat
  deriving DecidableEq

abbrev Value := Nat × Nat
abbrev Tuple := List Value

def eligible (types : ExpectedLabels.Types) (a : Axis) : Bool :=
  if a.domain = 313 then a.radix == 2
  else ExpectedLabels.named types a.domain && decide (1 ≤ a.radix ∧ a.radix ≤ 62)

theorem axis_exact (types : ExpectedLabels.Types) (a : Axis) :
    eligible types a = true ↔
    (a.domain = 313 ∧ a.radix = 2) ∨
    (344 < a.domain ∧ a.domain < 8192 ∧ types.kind a.domain = -1 ∧
      types.flag a.domain = 0 ∧ 1 ≤ a.radix ∧ a.radix ≤ 62) := by
  unfold eligible
  split <;> simp only [ExpectedLabels.named, ExpectedLabels.finite, Bool.and_eq_true,
    decide_eq_true_eq, beq_iff_eq] <;> omega

/-- A declaration's client must supply the actual member bound. Selection
itself is over the expected domain, even for an overloaded spelling. -/
theorem named_axis {types : ExpectedLabels.Types} {a : Axis} {high : Nat}
    {members : List ExpectedLabels.Member} {owner ordinal : Nat}
    (ok : eligible types a) (well : ExpectedLabels.Valid high members)
    (sizes : ∀ m ∈ members, m.domain = a.domain → m.ordinal < a.radix)
    (chosen : ExpectedLabels.choose types members (some a.domain) = some (owner, ordinal)) :
    owner = a.domain ∧ ExpectedLabels.named types owner = true ∧ ordinal < a.radix := by
  obtain ⟨finite, rfl, m, inTable, same, rfl⟩ :=
    (ExpectedLabels.value_exact well _ _ _).mp chosen
  have named := (axis_exact _ _).mp ok
  simp only [ExpectedLabels.named, ExpectedLabels.finite, Bool.and_eq_true,
    decide_eq_true_eq, beq_iff_eq] at *
  exact ⟨trivial, by grind, sizes m inTable same⟩

def boolean (b : Bool) : Value := (313, if b then 1 else 0)

def Typed : List Axis → Tuple → Prop
  | [], [] => True
  | a :: axes, v :: vs => v.1 = a.domain ∧ v.2 < a.radix ∧ Typed axes vs
  | _, _ => False

theorem bool_axis (b : Bool) : Typed [⟨313, 2⟩] [boolean b] ∧
    ((boolean b).2 = 1 ↔ b = true) := by cases b <;> simp [boolean, Typed]

def width (count : Nat) : List Axis → Nat
  | [] => count
  | a :: axes => width (count * a.radix) axes

/-- Division is performed before multiplying the running product. -/
def checked (types : ExpectedLabels.Types) (count : Nat) : List Axis → Option Nat
  | [] => some count
  | a :: axes =>
    if eligible types a && count ≤ 62 / a.radix then checked types (count * a.radix) axes
    else none

def product (types : ExpectedLabels.Types) (axes : List Axis) : Option Nat :=
  if 2 ≤ axes.length ∧ axes.length ≤ 6 then checked types 1 axes else none

def Admitted (types : ExpectedLabels.Types) (axes : List Axis) :=
  ∀ a ∈ axes, eligible types a = true

variable {types : ExpectedLabels.Types} {axes : List Axis} {a : Axis}

theorem radix_bound (ok : eligible types a) : 1 ≤ a.radix ∧ a.radix ≤ 62 := by
  have := (axis_exact _ _).mp ok
  omega

theorem width_grows (ok : Admitted types axes) (count : Nat) : count ≤ width count axes := by
  induction axes generalizing count with
  | nil => exact Nat.le_refl _
  | cons a axes ih =>
    have large := (radix_bound (ok a (by simp))).1
    rw [width]
    exact Nat.le_trans (Nat.le_mul_of_pos_right count large)
      (ih (fun b mem => ok b (by simp [mem])) _)

theorem checked_exact (count total : Nat) (bound : count ≤ 62) :
    checked types count axes = some total ↔
      Admitted types axes ∧ width count axes ≤ 62 ∧ width count axes = total := by
  induction axes generalizing count with
  | nil => simp [checked, Admitted, width, bound]
  | cons a axes ih =>
    rw [checked, width]
    have guard : eligible types a = true → (count ≤ 62 / a.radix ↔ count * a.radix ≤ 62) :=
      fun h => Nat.le_div_iff_mul_le (radix_bound h).1
    have pair : Admitted types (a :: axes) ↔ eligible types a ∧ Admitted types axes := by
      simp only [Admitted, List.forall_mem_cons]
    rw [pair]
    split
    · next pass =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at pass
      rw [ih _ ((guard pass.1).mp pass.2)]
      simp [pass.1]
    · next fail =>
      simp only [Bool.and_eq_true, decide_eq_true_eq] at fail
      refine iff_of_false (by simp) ?_
      rintro ⟨⟨yes, rest⟩, size, _⟩
      exact fail ⟨yes, (guard yes).mpr (Nat.le_trans (width_grows rest _) size)⟩

theorem product_exact (total : Nat) :
    product types axes = some total ↔
      2 ≤ axes.length ∧ axes.length ≤ 6 ∧ Admitted types axes ∧
      width 1 axes ≤ 62 ∧ width 1 axes = total := by
  unfold product
  split
  · next size => simp [checked_exact 1 total (by decide), size.1, size.2]
  · next fail => simp; grind

/-- The two total functions below are used only for Typed rows. -/
def mix (prior : Nat) : List Axis → Tuple → Nat
  | a :: tail, v :: vs => mix (prior * a.radix + v.2) tail vs
  | _, _ => prior

def index (axes : List Axis) (row : Tuple) := mix 0 axes row

theorem digit_bound {prior count digit radix : Nat} (acc : prior < count)
    (valid : digit < radix) : prior * radix + digit < count * radix := by
  have := Nat.mul_le_mul_right radix (Nat.succ_le_of_lt acc)
  rw [Nat.succ_mul] at this
  omega

theorem step_safe {prior count digit radix : Nat}
    (acc : prior < count) (valid : digit < radix) (guard : count ≤ 62 / radix) :
    prior * radix ≤ prior * radix + digit ∧ prior * radix + digit < count * radix ∧
      count * radix ≤ 62 ∧ 2^(prior * radix + digit) < (2:Nat)^62 := by
  have bound := Nat.mul_le_of_le_div radix count 62 guard
  have lt := digit_bound acc valid
  exact ⟨Nat.le_add_right _ _, lt, bound,
    Nat.pow_lt_pow_right (by decide) (Nat.lt_of_lt_of_le lt bound)⟩

theorem mix_bound {vs : Tuple} {prior count : Nat} (typed : Typed axes vs)
    (acc : prior < count) : mix prior axes vs < width count axes := by
  induction axes generalizing prior count vs with
  | nil => cases vs <;> simp_all [Typed, mix, width]
  | cons a axes ih =>
    cases vs with
    | nil => contradiction
    | cons v vs => exact ih typed.2.2 (digit_bound acc typed.2.1)

theorem last_digit {digit radix : Nat} (prior : Nat) (valid : digit < radix) :
    (prior * radix + digit) / radix = prior ∧ (prior * radix + digit) % radix = digit := by
  have pos : 0 < radix := by omega
  rw [Nat.mul_comm prior radix, Nat.mul_add_div pos, Nat.div_eq_of_lt valid, Nat.add_zero,
    Nat.mul_add_mod, Nat.mod_eq_of_lt valid]
  exact ⟨rfl, rfl⟩

theorem injective {xs ys : Tuple} {i j : Nat}
    (left : Typed axes xs) (right : Typed axes ys) (same : mix i axes xs = mix j axes ys) :
    i = j ∧ xs = ys := by
  induction axes generalizing xs ys i j with
  | nil => cases xs <;> cases ys <;> simp_all [Typed, mix]
  | cons a axes ih =>
    cases xs with
    | nil => contradiction
    | cons x xs =>
      cases ys with
      | nil => contradiction
      | cons y ys =>
        rw [mix, mix] at same
        obtain ⟨digit, tail⟩ := ih left.2.2 right.2.2 same
        have a := last_digit i left.2.1
        have b := last_digit j right.2.1
        rw [digit] at a
        have head : x = y := Prod.ext (left.1.trans right.1.symm) (a.2.symm.trans b.2)
        exact ⟨a.1.symm.trans b.1, by rw [head, tail]⟩

/-- Division recovers the prior index and remainder recovers the final
ordinal. Applying this from the end constructs a tuple for every index. -/

theorem decompose (ok : Admitted types axes) (count k : Nat)
    (below : k < width count axes) :
    ∃ prior < count, ∃ xs, Typed axes xs ∧ mix prior axes xs = k := by
  induction axes generalizing count with
  | nil => exact ⟨k, below, [], trivial, rfl⟩
  | cons a axes ih =>
    have pos := (radix_bound (ok a (by simp))).1
    obtain ⟨j, small, xs, good, mixEq⟩ :=
      ih (fun b mem => ok b (by simp [mem])) (count * a.radix) below
    have reconstruct : j / a.radix * a.radix + j % a.radix = j := by
      rw [Nat.mul_comm, Nat.add_comm, Nat.mod_add_div]
    refine ⟨j / a.radix, (Nat.div_lt_iff_lt_mul pos).mpr small,
      (a.domain, j % a.radix) :: xs, ⟨rfl, Nat.mod_lt _ pos, good⟩, ?_⟩
    simp only [mix, reconstruct, mixEq]

theorem index_range (ok : Admitted types axes) (k : Nat) :
    k < width 1 axes ↔ ∃ xs, Typed axes xs ∧ index axes xs = k := by
  constructor
  · intro h
    obtain ⟨prior, small, xs, typed, same⟩ := decompose ok _ _ h
    rw [show prior = 0 by omega] at same
    exact ⟨xs, typed, same⟩
  · rintro ⟨xs, typed, rfl⟩
    exact mix_bound typed (by decide : 0 < 1)

/-- A mask uses the actual quotient and remainder test before adding
a power of two. A repeated bit terminates with no result. -/
def cover (mask : Nat) : List Nat → Option Nat
  | [] => some mask
  | i :: rest =>
    if mask / 2^i % 2 ≠ 0 then none
    else cover (mask + 2^i) rest

theorem coverage_accepts (mask : Nat) (indices : List Nat) :
    (cover mask indices).isSome ↔ indices.Nodup ∧
      ∀ i ∈ indices, mask.testBit i = false := by
  induction indices generalizing mask with
  | nil => simp [cover]
  | cons i is ih =>
    rw [cover]
    split
    · next repeated =>
      have hit : mask.testBit i = true := by
        simp only [Nat.testBit_eq_decide_div_mod_eq, decide_eq_true_eq]
        omega
      simp [hit]
    · next fresh =>
      have free : mask.testBit i = false := by
        simp only [Nat.testBit_eq_decide_div_mod_eq, decide_eq_false_iff_not]
        omega
      rw [ih, List.nodup_cons, List.forall_mem_cons]
      have added := fun j => StorageSelection.insert_bit mask i j free
      grind

theorem coverage_bits {mask out : Nat} {indices : List Nat}
    (ok : cover mask indices = some out) (j : Nat) :
    out.testBit j = true ↔ j ∈ indices ∨ mask.testBit j = true := by
  induction indices generalizing mask with
  | nil => simp [cover] at ok; simp [ok]
  | cons i is ih =>
    rw [cover] at ok
    split at ok
    · contradiction
    · next fresh =>
      have free : mask.testBit i = false := by
        simp only [Nat.testBit_eq_decide_div_mod_eq, decide_eq_false_iff_not]
        omega
      rw [ih ok, StorageSelection.insert_bit mask i j free, List.mem_cons]
      grind

/-- Drop matching low bits. The caller bounds the mask by 62 bits. -/
def firstGap : Nat → Nat → Nat → Option Nat
  | 0, _, _ => none
  | fuel + 1, want, seen =>
    if want = seen then none
    else if want % 2 ≠ seen % 2 then some 0
    else (firstGap fuel (want / 2) (seen / 2)).map Nat.succ

private theorem nextBit (n i : Nat) :
    (n / 2).testBit i = n.testBit (i + 1) := by
  rw [show 2 = (2:Nat)^1 by decide, Nat.testBit_div_two_pow]

/-- For a proper submask the first difference is a required, absent
    ordinal, even if the domain skips some of its owner's labels. -/
theorem firstGap_exact (fuel want seen : Nat) (bound : want < 2^fuel)
    (diff : want ≠ seen) (sub : ∀ i, seen.testBit i = true → want.testBit i = true) :
    ∃ i, firstGap fuel want seen = some i ∧ i < fuel ∧
      want.testBit i = true ∧ seen.testBit i = false ∧
      ∀ j < i, want.testBit j = seen.testBit j := by
  induction fuel generalizing want seen with
  | zero =>
    simp at bound
    subst want
    apply False.elim
    apply diff
    apply Nat.eq_of_testBit_eq
    intro i
    specialize sub i
    simp_all
  | succ fuel ih =>
    rw [firstGap, if_neg diff]
    by_cases low : want % 2 ≠ seen % 2
    · rw [if_pos low]
      refine ⟨0, rfl, Nat.succ_pos _, ?_, ?_, by simp⟩ <;>
        specialize sub 0 <;> simp [Nat.testBit_eq_decide_div_mod_eq] at * <;> omega
    · rw [if_neg low]
      rw [Nat.pow_succ] at bound
      obtain ⟨i, found, small, needed, absent, prior⟩ :=
        ih (want / 2) (seen / 2) (by omega) (by omega)
          (fun j => by simp only [nextBit]; exact sub (j + 1))
      rw [nextBit] at needed absent
      refine ⟨i + 1, by simp [found], by omega, needed, absent, ?_⟩
      intro j hj
      cases j with
      | zero => simp [Nat.testBit_eq_decide_div_mod_eq, show want % 2 = seen % 2 by omega]
      | succ j => simpa only [nextBit] using prior j (by omega)

theorem coverage_exact (indices : List Nat) (total : Nat) :
    cover 0 indices = some (2^total - 1) ↔
      indices.Nodup ∧ ∀ i, i ∈ indices ↔ i < total := by
  constructor
  · intro ok
    have accepted := (coverage_accepts _ _).mp (by rw [ok]; rfl)
    refine ⟨accepted.1, ?_⟩
    intro i
    simpa [Nat.testBit_two_pow_sub_one] using (coverage_bits ok i).symm
  · rintro ⟨unique, complete⟩
    have accepted := (coverage_accepts 0 indices).mpr ⟨unique, by simp⟩
    obtain ⟨out, ok⟩ := Option.isSome_iff_exists.mp accepted
    rw [ok]
    congr 1
    apply Nat.eq_of_testBit_eq
    intro i
    apply Bool.eq_iff_iff.mpr
    simp [coverage_bits ok, complete, Nat.testBit_two_pow_sub_one]

/-- Exactly the productCases check after productRadix. The running
product starts at one, so a radix above 62 is already rejected by division. -/

def productRadix (types : ExpectedLabels.Types) (a : Axis) : Nat :=
  if a.domain = 313 then 2 else if ExpectedLabels.named types a.domain then a.radix else 0

theorem product_guard {count : Nat} (positive : 0 < count)
    (boolSize : a.domain = 313 → a.radix = 2) :
    let r := productRadix types a
    (1 ≤ r ∧ count ≤ 62 / r) ↔ eligible types a ∧ count * a.radix ≤ 62 := by
  unfold productRadix eligible
  by_cases boolean : a.domain = 313
  · simp [boolean, boolSize boolean]
    omega
  · simp only [if_neg boolean]
    by_cases named : ExpectedLabels.named types a.domain = true
    · simp only [if_true, named, Bool.true_and, decide_eq_true_eq]
      by_cases pos : 0 < a.radix
      · rw [Nat.le_div_iff_mul_le pos]
        have le := Nat.le_mul_of_pos_left a.radix positive
        omega
      · omega
    · simp [named]

def RowsTyped (axes : List Axis) (rows : List Tuple) := ∀ xs ∈ rows, Typed axes xs

theorem code_member {rows : List Tuple} (allRows : RowsTyped axes rows)
    {xs : Tuple} (valid : Typed axes xs) :
    index axes xs ∈ rows.map (index axes) ↔ xs ∈ rows := by
  rw [List.mem_map]
  constructor
  · rintro ⟨ys, present, same⟩
    exact (injective (allRows _ present) valid same).2 ▸ present
  · exact fun present => ⟨xs, present, rfl⟩

theorem distinct {rows : List Tuple} (allRows : RowsTyped axes rows) :
    (rows.map (index axes)).Nodup ↔ rows.Nodup := by
  induction rows with
  | nil => simp
  | cons x xs ih =>
    have good := allRows x (by simp)
    have rest : RowsTyped axes xs := fun y member => allRows y (by simp [member])
    rw [List.map_cons, List.nodup_cons, List.nodup_cons, code_member rest good, ih rest]

theorem duplicate_rejected {rows : List Tuple} (typed : RowsTyped axes rows)
    (repeated : ¬ rows.Nodup) : cover 0 (rows.map (index axes)) = none := by
  cases run : cover 0 (rows.map (index axes)) with
  | none => rfl
  | some out =>
    have seen := (coverage_accepts _ _).mp (by rw [run]; rfl)
    exact False.elim (repeated ((distinct typed).mp seen.1))

/-- A successful mask is a certificate of both completeness and uniqueness.
The reverse implication covers arbitrary arm order. -/
theorem complete {rows : List Tuple} {size : Nat} (guard : product types axes = some size)
    (allRows : RowsTyped axes rows) :
    cover 0 (rows.map (index axes)) = some (2^size - 1) ↔
      rows.Nodup ∧ ∀ xs, Typed axes xs → xs ∈ rows := by
  obtain ⟨_, _, admitted, _, rfl⟩ := (product_exact _).mp guard
  rw [coverage_exact, distinct allRows]
  constructor
  · rintro ⟨unique, hits⟩
    refine ⟨unique, fun xs valid => (code_member allRows valid).mp ?_⟩
    exact (hits _).mpr ((index_range admitted _).mpr ⟨xs, valid, rfl⟩)
  · rintro ⟨unique, every⟩
    refine ⟨unique, fun i => ?_⟩
    rw [List.mem_map, index_range admitted]
    constructor
    · rintro ⟨xs, present, rfl⟩
      exact ⟨xs, allRows xs present, rfl⟩
    · rintro ⟨xs, valid, rfl⟩
      exact ⟨xs, every xs valid, rfl⟩

theorem mask_bound {rows : List Tuple} {size mask : Nat}
    (guard : product types axes = some size) (typed : RowsTyped axes rows)
    (ok : cover 0 (rows.map (index axes)) = some mask) :
    mask < 2^size ∧ 2^size < (2:Nat)^63 := by
  obtain ⟨_, _, admitted, bound, rfl⟩ := (product_exact _).mp guard
  refine ⟨Nat.lt_pow_two_of_testBit _ ?_, Nat.pow_lt_pow_right (by decide) (by omega)⟩
  intro i large
  cases hit : mask.testBit i with
  | false => rfl
  | true =>
    have set := (coverage_bits ok i).mp hit
    simp only [Nat.zero_testBit, Bool.false_eq_true, or_false] at set
    obtain ⟨xs, present, rfl⟩ := List.mem_map.mp set
    exact False.elim ((Nat.not_lt_of_ge large)
      ((index_range admitted _).mpr ⟨_, typed _ present, rfl⟩))

/-- No signed addition can overflow before a rejected duplicate or the next
successful arm. This bound holds for every successfully accumulated prefix. -/
theorem bit_step {rows : List Tuple} {size mask : Nat} {xs : Tuple}
    (guard : product types axes = some size) (typed : RowsTyped axes rows)
    (ok : cover 0 (rows.map (index axes)) = some mask) (row : Typed axes xs) :
    0 < 2^index axes xs ∧ 2^index axes xs < (2:Nat)^size ∧
      mask + 2^index axes xs < (2:Nat)^63 := by
  obtain ⟨_, _, admitted, bound, same⟩ := (product_exact _).mp guard
  have prior := (mask_bound guard typed ok).1
  have lt : index axes xs < size := same ▸ (index_range admitted _).mpr ⟨xs, row, rfl⟩
  have power : 2^index axes xs < (2:Nat)^size := Nat.pow_lt_pow_right (by decide) lt
  have cap : 2^size ≤ (2:Nat)^62 := Nat.pow_le_pow_right (by decide) (by omega)
  exact ⟨Nat.two_pow_pos _, power, by omega⟩

/-- Each emitted equality compares only the two 64-bit ordinals. Failure
of any one comparison transfers to the next row. -/
def comparisons : Tuple → Tuple → Bool
  | [], [] => true
  | x :: xs, y :: ys =>
    BitVec.ofNat 64 x.2 == BitVec.ofNat 64 y.2 && comparisons xs ys
  | _, _ => false

theorem matching {xs ys : Tuple} (admitAxes : Admitted types axes)
    (input : Typed axes xs) (pattern : Typed axes ys) :
    comparisons xs ys = true ↔ xs = ys := by
  induction axes generalizing xs ys with
  | nil => cases xs <;> cases ys <;> simp_all [Typed, comparisons]
  | cons a axes ih =>
    cases xs with
    | nil => contradiction
    | cons x xs =>
      cases ys with
      | nil => contradiction
      | cons y ys =>
        have small := (radix_bound (admitAxes a (by simp))).2
        have rest : Admitted types axes := fun b member => admitAxes b (by simp [member])
        rw [comparisons, Bool.and_eq_true, beq_iff_eq, ih rest input.2.2 pattern.2.2]
        have eq : BitVec.ofNat 64 x.2 = BitVec.ofNat 64 y.2 ↔ x.2 = y.2 := by
          rw [← BitVec.toNat_inj, BitVec.toNat_ofNat, BitVec.toNat_ofNat,
            Nat.mod_eq_of_lt (by have := input.2.1; omega),
            Nat.mod_eq_of_lt (by have := pattern.2.1; omega)]
        rw [eq, List.cons.injEq]
        exact and_congr ⟨fun h => Prod.ext (input.1.trans pattern.1.symm) h,
          fun h => congrArg Prod.snd h⟩ Iff.rfl

/-- Equal ordinals alone cannot distinguish different sets. This is
why the expected-domain premise is required before erasing the tags. -/
theorem wrong_domain (owner digit : Nat) (other : owner ≠ a.domain) :
    ¬ Typed [a] [(owner, digit)] ∧ comparisons [(a.domain, digit)] [(owner, digit)] = true := by
  simp [Typed, comparisons, other]

/-- Every typed input passes exactly one row of comparisons. Thus a
complete sequence of these tests cannot reach the final rejectValue. -/

theorem routed_once {rows : List Tuple} {size : Nat} {xs : Tuple}
    (guard : product types axes = some size) (typed : RowsTyped axes rows)
    (coverage : cover 0 (rows.map (index axes)) = some (2^size - 1))
    (input : Typed axes xs) : rows.filter (comparisons xs) = [xs] := by
  have good := ((product_exact _).mp guard).2.2.1
  obtain ⟨unique, existsRow⟩ := (complete guard typed).mp coverage
  have hit := existsRow _ input
  clear coverage existsRow
  induction rows with
  | nil => contradiction
  | cons y rows ih =>
    have yes := matching good input (typed y (by simp))
    have rest : RowsTyped axes rows := fun a mem => typed a (by simp [mem])
    obtain ⟨fresh, nodup⟩ := List.nodup_cons.mp unique
    by_cases same : xs = y
    · rw [List.filter_cons_of_pos (yes.mpr same)]
      have absent : rows.filter (comparisons xs) = [] := by
        apply List.filter_eq_nil_iff.mpr
        intro a mem selected
        have eq := (matching good input (rest a mem)).mp selected
        exact fresh ((eq.symm.trans same) ▸ mem)
      rw [absent, same]
    · rw [List.filter_cons_of_neg (mt yes.mp same)]
      exact ih rest nodup ((List.mem_cons.mp hit).resolve_left same)

/-- Even partial tables and duplicates give the same ordered hits
    for the editor's ordinal lookup and the compiler's comparisons.
    Unknown rows must be handled separately by the caller. -/
theorem editor_hits {rows : List Tuple} {xs : Tuple}
    (admitAxes : Admitted types axes) (typed : RowsTyped axes rows)
    (input : Typed axes xs) :
    rows.filter (fun ys => index axes xs == index axes ys) =
      rows.filter (comparisons xs) := by
  induction rows with
  | nil => rfl
  | cons y rows ih =>
    have valid := typed y (by simp)
    have rest : RowsTyped axes rows := fun a mem => typed a (by simp [mem])
    have same : (index axes xs == index axes y) = comparisons xs y := by
      apply Bool.eq_iff_iff.mpr
      rw [beq_iff_eq, matching admitAxes input valid]
      exact ⟨fun h => (injective input valid h).2, fun h => h ▸ rfl⟩
    simp only [List.filter_cons, same, ih rest]

/-- The combination recurrence checks the previous row count and both
    dimensions before the multiply. This also bounds singleton inputs. -/
theorem combination_step {rows members i : Nat}
    (r : rows ≤ 512) (m : members ≤ 512) (k : i ≤ 512) :
    rows * (members + i - 1) ≤ 523776 := by
  exact Nat.mul_le_mul r (show members + i - 1 ≤ 1023 by omega)

/-- The successor copies the prefix before p and fills the suffix
    with the incremented digit. Coordinates are zero-based. -/
def raised (row : Nat → Nat) (p i : Nat) : Nat :=
  if i < p then row i else row p + 1

def orderedRow (n : Nat) (row : Nat → Nat) : Prop :=
  ∀ i j, i ≤ j → j < n → row i ≤ row j

def earlierRow (n : Nat) (a b : Nat → Nat) : Prop :=
  ∃ i, i < n ∧ (∀ j, j < i → a j = b j) ∧ a i < b i

/-- Given the rightmost movable digit, the successor is legal,
    strictly later and no legal row can lie strictly between them. -/
theorem combination_successor {n m p : Nat} {a : Nat → Nat}
    (hp : p < n) (movable : a p + 1 < m)
    (last : ∀ i, p < i → i < n → a i + 1 = m) (ordered : orderedRow n a) :
    orderedRow n (raised a p) ∧ (∀ i, i < n → raised a p i < m) ∧
    earlierRow n a (raised a p) ∧
    ∀ b, orderedRow n b → (∀ i, i < n → b i < m) →
      earlierRow n a b → ¬ earlierRow n b (raised a p) := by
  refine ⟨?_, ?_, ⟨p, hp, ?_, ?_⟩, ?_⟩
  · intro i j ij jn
    unfold raised
    split <;> split
    · exact ordered i j ij jn
    · exact Nat.le.step (ordered i p (by omega) hp)
    · omega
    · exact Nat.le_refl _
  · intro i _
    unfold raised
    split
    · have := ordered i p (by omega) hp
      omega
    · exact movable
  · intro j hj
    simp [raised, hj]
  · simp [raised]
  · rintro b sorted bound ⟨i, hi, left, ai⟩ ⟨j, hj, right, bj⟩
    have bi := bound i hi
    have ip : i ≤ p := by
      by_cases h : p < i
      · have := last i h hi
        omega
      · omega
    by_cases h : j < i
    · rw [← left j h, raised, if_pos (by omega)] at bj
      omega
    have ij : i ≤ j := by omega
    by_cases h' : i < p
    · by_cases eq : i = j
      · subst j
        rw [raised, if_pos h'] at bj
        omega
      · have e := right i (by omega)
        rw [raised, if_pos h'] at e
        omega
    · have e : i = p := by omega
      subst i
      have := sorted p j ij hj
      rw [raised, if_neg (by omega)] at bj
      omega

/-- Scan the saturated suffix from the final column towards zero. -/
def rightmost (a : Nat → Nat) (m : Nat) : Nat → Nat
  | 0 => 0
  | i + 1 => if a (i+1) = m-1 then rightmost a m i else i+1

theorem rightmost_spec {m : Nat} {a : Nat → Nat} (i : Nat)
    (bounds : ∀ j, j ≤ i → a j < m)
    (room : ∃ j, j ≤ i ∧ a j + 1 < m) :
    rightmost a m i ≤ i ∧ a (rightmost a m i) + 1 < m ∧
    ∀ j, rightmost a m i < j → j ≤ i → a j + 1 = m := by
  induction i with
  | zero =>
    obtain ⟨j, hj, ha⟩ := room
    have : j = 0 := by omega
    subst j
    exact ⟨Nat.le_refl _, ha, by intro j hj h; omega⟩
  | succ i ih =>
    rw [rightmost]
    have bound := bounds (i+1) (by omega)
    split
    · rename_i h
      obtain ⟨j, hj, ha⟩ := room
      have ji : j ≤ i := by
        apply Classical.byContradiction
        intro e
        have : j = i+1 := by omega
        subst j
        omega
      obtain ⟨lo, free, after⟩ := ih (fun k hk => bounds k (by omega)) ⟨j, ji, ha⟩
      refine ⟨by omega, free, ?_⟩
      intro k hk kn
      by_cases he : k = i+1
      · subst k
        omega
      exact after k hk (by omega)
    · exact ⟨by omega, by omega, by intro j hj ji; omega⟩

/-- Every sorted row with room to advance has an immediate successor. -/
theorem combination_next {n m : Nat} {a : Nat → Nat}
    (sorted : orderedRow n a) (bounds : ∀ j, j < n → a j < m)
    (room : ∃ j, j < n ∧ a j + 1 < m) :
    let b := raised a (rightmost a m (n-1))
    orderedRow n b ∧ (∀ i, i < n → b i < m) ∧ earlierRow n a b ∧
    ∀ c, orderedRow n c → (∀ i, i < n → c i < m) →
        earlierRow n a c → ¬ earlierRow n c b := by
  obtain ⟨j, hj, ha⟩ := room
  obtain ⟨hp, movable, last⟩ := rightmost_spec (m:=m) (a:=a) (n-1)
    (fun k hk => bounds k (by omega)) ⟨j, by omega, ha⟩
  exact combination_successor (by omega) movable (fun k hk kn => last k hk (by omega)) sorted

/-- Reservations begin at slot zero. The scope flag is beyond all three
32-slot tables, including when the arm body introduces more locals. -/
theorem slot_layout {size : Nat} (guard : product types axes = some size)
    (slot : Nat) (used : slot < axes.length) (base : Nat) :
    slot < 6 ∧ base + 3 + slot < base + 9 ∧ 100 + slot < 132 ∧ 132 + slot < 164 ∧
    164 + slot < 196 ∧ (∀ i < 32, 164 + i < 199) := by
  have := ((product_exact _).mp guard).2.1
  refine ⟨by omega, by omega, by omega, by omega, by omega, ?_⟩
  intro i _
  omega

/-- The 4 × 2 Origin, Age example lists the first column before the
second. A repeat in place of a missing cell is still an error. -/
theorem rule_step :
    let axes : List Axis := [⟨401, 4⟩, ⟨402, 2⟩]
    let codes := ([0, 1] : List Nat).flatMap fun age =>
      ([0, 1, 2, 3] : List Nat).map fun origin => index axes [(401, origin), (402, age)]
    codes = [0, 2, 4, 6, 1, 3, 5, 7] ∧ cover 0 codes = some 255 ∧
    cover 0 [0, 2, 4, 6, 1, 3, 5, 5] = none ∧ cover 0 [0, 2, 4, 6, 1, 3, 5] = some 127 := by
  decide

end Axiom.Native.ProductCases
