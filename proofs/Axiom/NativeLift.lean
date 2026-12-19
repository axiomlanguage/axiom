import Axiom.NativeNumeric

/-!
# Applying an operator to each member

Sketch 61. The proof models addition, subtraction and nonzero scaling as
affine images over mathematical integers. The same transformation visits
all leaves, swapping endpoints when order reverses. Origin and bounds
are independent. This permits unbounded progressions and prevents a
rounded endpoint from changing the residue class. A separate partial
operation handles zero because the injectivity argument no longer applies.
-/

namespace Axiom.Native.Numeric

structure Affine where
  factor : Int
  offset : Int
  nonzero : factor ≠ 0

def Affine.apply (f : Affine) (x : Int) := x * f.factor + f.offset
def Affine.magnitude (f : Affine) := if f.factor < 0 then -f.factor else f.factor

theorem positive_magnitude (f : Affine) : 0 < f.magnitude := by
  have := f.nonzero
  unfold Affine.magnitude
  split <;> omega

theorem injective (f : Affine) {a b : Int} (eq : f.apply a = f.apply b) : a = b := by
  unfold Affine.apply at eq
  exact Int.eq_of_mul_eq_mul_right f.nonzero (by omega)

def move (f : Affine) (r : Band) : Band where
  low := (if f.factor < 0 then r.high else r.low).map f.apply
  high := (if f.factor < 0 then r.low else r.high).map f.apply
  origin := f.apply r.origin
  step := r.step * f.magnitude
  positive := Int.mul_pos r.positive (positive_magnitude f)

theorem order_preserved (f : Affine) (positive : 0 < f.factor) (x y : Int) :
    f.apply x ≤ f.apply y ↔ x ≤ y := by
  have := Int.mul_le_mul_iff_of_pos_right (b := x) (c := y) positive
  unfold Affine.apply; omega

theorem order_reversed (f : Affine) (negative : f.factor < 0) (x y : Int) :
    f.apply x ≤ f.apply y ↔ y ≤ x := by
  have eq := Int.mul_le_mul_iff_of_pos_right (b := y) (c := x) (by omega : 0 < -f.factor)
  rw [Int.mul_neg, Int.mul_neg] at eq
  unfold Affine.apply; omega

theorem moved_bounds (f : Affine) (r : Band) (x : Int) :
    above (move f r).low (f.apply x) ∧ below (move f r).high (f.apply x) ↔
    above r.low x ∧ below r.high x := by
  by_cases negative : f.factor < 0
  · cases low : r.low <;> cases high : r.high <;>
      simp [above, below, move, low, high, negative, order_reversed f negative, and_comm]
  · have positive : 0 < f.factor := by have := f.nonzero; omega
    cases low : r.low <;> cases high : r.high <;>
      simp [above, below, move, low, high, negative, order_preserved f positive]

/-- For a negative multiplier the same progression is traversed in
reverse order. The stored stride remains strictly positive. -/
def counter (f : Affine) (i : Int) := if f.factor < 0 then -i else i

theorem moved_member (f : Affine) (r : Band) (i : Int) :
    f.apply (r.origin + r.step * i) =
      (move f r).origin + (move f r).step * counter f i := by
  simp only [move, Affine.apply, Affine.magnitude, counter]
  split <;> grind

theorem move_exact (f : Affine) (r : Band) (y : Int) :
    (move f r).has y ↔ ∃ x, r.has x ∧ y = f.apply x := by
  constructor
  · rintro ⟨lo, hi, k, here⟩
    let x := r.origin + r.step * counter f k
    have again : counter f (counter f k) = k := by unfold counter; split <;> omega
    have inverted : y = f.apply x := by
      unfold x
      rw [moved_member, again, ← here]
    rw [inverted] at lo hi
    obtain ⟨left, right⟩ := (moved_bounds f r x).mp ⟨lo, hi⟩
    exact ⟨x, ⟨left, right, counter f k, rfl⟩, inverted⟩
  · rintro ⟨x, ⟨lo, hi, k, eq⟩, rfl⟩
    obtain ⟨left, right⟩ := (moved_bounds f r x).mpr ⟨lo, hi⟩
    exact ⟨left, right, counter f k, by rw [eq, moved_member]⟩

def distribute (f : Affine) : Form → Form
  | .empty => .empty
  | .single n => .single (f.apply n)
  | .band r => .band (move f r)
  | .union a b => .union (distribute f a) (distribute f b)
  | .both a b => .both (distribute f a) (distribute f b)
  | .diff a b => .diff (distribute f a) (distribute f b)

/-- Intersection and difference use injectivity. No disjointness,
finiteness or assumption about the shape of either operand is needed. -/
theorem distribute_exact (f : Affine) (s : Form) (y : Int) :
    member y (distribute f s) ↔ ∃ x, member x s ∧ y = f.apply x := by
  induction s with
  | empty | single => simp [distribute, member]
  | band r => exact move_exact f r y
  | union a b ia ib =>
    simp only [distribute, member, ia, ib]
    constructor
    · rintro (⟨x, left, rfl⟩ | ⟨x, right, rfl⟩)
      · exact ⟨x, .inl left, rfl⟩
      · exact ⟨x, .inr right, rfl⟩
    · rintro ⟨x, left | right, rfl⟩
      · exact .inl ⟨x, left, rfl⟩
      · exact .inr ⟨x, right, rfl⟩
  | both a b ia ib =>
    simp only [distribute, member, ia, ib]
    constructor
    · rintro ⟨⟨x, left, eq⟩, ⟨z, right, same⟩⟩
      obtain rfl := injective f (eq.symm.trans same)
      exact ⟨x, ⟨left, right⟩, eq⟩
    · rintro ⟨x, ⟨left, right⟩, rfl⟩
      exact ⟨⟨x, left, rfl⟩, ⟨x, right, rfl⟩⟩
  | diff a b ia ib =>
    simp only [distribute, member, ia, ib]
    constructor
    · rintro ⟨⟨x, left, eq⟩, missing⟩
      exact ⟨x, ⟨left, fun right => missing ⟨x, right, eq⟩⟩, eq⟩
    · rintro ⟨x, ⟨left, missing⟩, rfl⟩
      refine ⟨⟨x, left, rfl⟩, ?_⟩
      rintro ⟨z, right, same⟩
      obtain rfl := injective f same
      exact missing right

def add (n : Int) : Affine := ⟨1, n, by decide⟩
def subtract (n : Int) : Affine := ⟨1, -n, by decide⟩
def multiply (n : Int) (nz : n ≠ 0) : Affine := ⟨n, 0, nz⟩

def chain (s : Form) : List Affine → Form
  | [] => s
  | f :: rest => chain (distribute f s) rest

def applyAll (x : Int) : List Affine → Int
  | [] => x
  | f :: rest => applyAll (f.apply x) rest

theorem chain_exact (s : Form) (ops : List Affine) (y : Int) :
    member y (chain s ops) ↔ ∃ x, member x s ∧ y = applyAll x ops := by
  induction ops generalizing s with
  | nil => simp [chain, applyAll]
  | cons f rest ih =>
    rw [chain, ih]
    constructor
    · rintro ⟨z, inSet, eq⟩
      obtain ⟨x, original, rfl⟩ := (distribute_exact f s z).mp inSet
      exact ⟨x, original, eq⟩
    · rintro ⟨x, original, eq⟩
      exact ⟨_, (distribute_exact _ _ _).mpr ⟨x, original, rfl⟩, eq⟩

theorem compiled_chain (target : Target) (s : Form) (ops : List Affine)
    (fits : (chain s ops).fits) (y : Word) :
    machine target y (compile (chain s ops)) = some true ↔
    ∃ x, member x s ∧ y.toInt = applyAll x ops := by
  rw [(checked_membership target y _ fits).2, chain_exact]

/-- setScale subtracts residues before applying the last remainder.
The difference of two signed endpoints need not be representable. -/
def aligned (lo hi step : Int) := hi - ((hi % step - lo % step) % step)

theorem aligned_formula (lo hi step : Int) :
    aligned lo hi step = hi - (hi - lo) % step := by
  rw [aligned, Int.emod_sub_emod, (Int.emod_sub_cancel_left hi).mpr (Int.emod_emod lo step)]

theorem aligned_residue (lo hi step : Int) :
    aligned lo hi step % step = lo % step := by
  rw [aligned_formula, Int.emod_eq_emod_iff_emod_sub_eq_zero, ← Int.dvd_iff_emod_eq_zero]
  rw [show hi - (hi - lo) % step - lo = (hi - lo) - (hi - lo) % step by omega]
  exact Int.dvd_self_sub_emod

theorem last_reachable {lo hi step x : Int} (positive : 0 < step)
    (same : x % step = lo % step) :
    x ≤ aligned lo hi step ↔ x ≤ hi := by
  rw [aligned_formula, ← (Int.emod_sub_cancel_left hi).mpr same]
  have := Int.emod_nonneg (hi - x) (by omega : step ≠ 0)
  constructor
  · omega
  · intro le
    have product := Int.mul_nonneg (by omega : 0 ≤ step)
      (Int.ediv_nonneg (by omega : 0 ≤ hi - x) (by omega : 0 ≤ step))
    have := Int.mul_ediv_add_emod (hi - x) step
    omega

theorem aligned_safe {lo hi step : Int} (bounds : lo ≤ hi)
    (low : Signed lo) (high : Signed hi) (stride : 0 < step ∧ step < 2^63) :
    Signed (hi % step - lo % step) ∧ Signed (aligned lo hi step) ∧
    lo ≤ aligned lo hi step ∧ aligned lo hi step ≤ hi := by
  have start := (last_reachable stride.1 (lo := lo) (hi := hi) rfl).mpr bounds
  have finish := (last_reachable stride.1 (hi := hi) (aligned_residue lo hi step)).mp
    (Int.le_refl _)
  have := Int.emod_lt_of_pos lo stride.1
  have := Int.emod_lt_of_pos hi stride.1
  have := Int.emod_nonneg lo (by omega : step ≠ 0)
  have := Int.emod_nonneg hi (by omega : step ≠ 0)
  unfold Signed at *
  omega

/-- In the negative image of a bounded range, use the old last actual
member for both the new low endpoint and the new step origin. -/
theorem reversed_interval (lo hi step k y : Int) (positive : 0 < step) (negative : k < 0) :
    (interval (aligned lo hi step * k) (lo * k) (step * -k)
      (Int.mul_pos positive (by omega))).has y ↔
      ∃ x, (interval lo hi step positive).has x ∧ y = x * k := by
  let r := interval lo (aligned lo hi step) step positive
  let f := multiply k (by omega)
  have exactRange (x : Int) : r.has x ↔ (interval lo hi step positive).has x := by
    simp only [r, interval, Band.has, above, below, ← residue_exact]
    simp only [Option.some.injEq, forall_eq']
    constructor
    · rintro ⟨l, h, residue⟩
      exact ⟨l, (last_reachable positive residue).mp h, residue⟩
    · rintro ⟨l, h, residue⟩
      exact ⟨l, (last_reachable positive residue).mpr h, residue⟩
  have same : (aligned lo hi step * k) % (step * -k) = (lo * k) % (step * -k) := by
    obtain ⟨i, here⟩ := (residue_exact _ _ _).mp (aligned_residue lo hi step)
    apply (residue_exact _ _ _).mpr
    exact ⟨-i, by rw [here]; grind⟩
  have result := move_exact f r y
  simp only [exactRange] at result
  simpa only [Band.has, move, r, interval, f, multiply, Affine.magnitude, Affine.apply,
    if_pos negative, Option.map_some, Int.add_zero, ← residue_exact, same] using result

/-- setOccupied uses three answers: nonempty, empty and unknown.
The shared flag represents repeated use of exactly the same descriptor. -/
inductive Join where
  | union | both | diff

def occupied (op : Join) (shared : Bool) (left right : Option Bool) : Option Bool :=
  match op with
  | .union => if shared then left else
      if left = some true ∨ right = some true then some true
      else if left = some false ∧ right = some false then some false else none
  | .both => if shared then left else
      if left = some false ∨ right = some false then some false else none
  | .diff => if shared then some false else
      if left = some false ∨ right = some false then left else none

def joinSets {α : Type} (op : Join) (a b : α → Prop) (x : α) :=
  match op with
  | .union => a x ∨ b x
  | .both => a x ∧ b x
  | .diff => a x ∧ ¬ b x

def Sound {α : Type} (p : α → Prop) (status : Option Bool) :=
  ∀ b, status = some b → (b = true ↔ ∃ x, p x)

/-- This argument works for arbitrary underlying domains, before any
restriction of the membership query to machine integers. -/
theorem occupied_sound {α : Type} (op : Join) (same : Bool) (a b : α → Prop)
    (left right : Option Bool) (identical : same = true → a = b)
    (la : Sound a left) (rb : Sound b right) :
    Sound (joinSets op a b) (occupied op same left right) := by
  intro value chosen
  have lt := la true
  have lf := la false
  have rt := rb true
  have rf := rb false
  have lv := la value
  cases same
  · cases op <;> simp [occupied, joinSets] at chosen ⊢ <;> grind
  · have eq := identical rfl
    subst b
    cases op <;> simp [occupied, joinSets] at chosen ⊢ <;> grind

def collapse (answer : Option Bool) : Option Form :=
  answer.map fun b => if b then .single 0 else .empty

theorem zero_exact (s : Form) (answer : Option Bool) (valid : Sound (fun x => member x s) answer)
    {result : Form} (ok : collapse answer = some result) (y : Int) :
    member y result ↔ ∃ x, member x s ∧ y = x * 0 := by
  obtain ⟨b, found, rfl⟩ := Option.map_eq_some_iff.mp ok
  have witness := valid b found
  cases b <;> simp [member] at witness ⊢ <;> grind

theorem zero_rejected : collapse (occupied .both false (some true) (some true)) = none ∧
    collapse (occupied .diff false (some true) (some true)) = none := by decide

theorem finite_status (xs : List Int) :
    Sound (fun x => member x (finite xs)) (some (!xs.isEmpty)) := by
  intro b chosen
  obtain rfl := Option.some.inj chosen
  simp only [finite_members]
  cases xs <;> simp

theorem band_status (r : Band) (low : above r.low r.origin) (high : below r.high r.origin) :
    Sound (fun x => member x (.band r)) (some true) := by
  intro b chosen
  obtain rfl := Option.some.inj chosen
  exact iff_of_true rfl ⟨r.origin, low, high, 0, by simp⟩

theorem finite_zero (xs : List Int) :
    collapse (some (!xs.isEmpty)) = some (if xs.isEmpty then .empty else .single 0) := by
  cases xs <;> rfl

/- Sketch 61 and the signed range regressions in test-set-code.sh. -/
private def shifted := distribute (add 10) (.band (interval 0 10 1 (by decide)))
private def pair := distribute (multiply 3 (by decide)) (finite [1, 2])
private def odd := chain natural [multiply 2 (by decide), add 1]
private def bothRanges := distribute (add 1) (.union (.band (interval 0 9 1 (by decide)))
    (.band (interval 20 29 1 (by decide))))
private def reversed := distribute (multiply (-1) (by decide))
    (.band (interval 0 5 2 (by decide)))
private def nested := chain (.diff (.both (.band (interval 0 10 1 (by decide)))
    (.band (interval 1 5 1 (by decide)))) (finite [3])) [subtract 4, multiply (-2) (by decide)]

example : run 15 (compile shifted) = true := by decide
example : run 9 (compile shifted) = false := by decide
example : run 6 (compile pair) = true := by decide
example : run 2 (compile pair) = false := by decide
example : run 7 (compile odd) = true := by decide
example : run 8 (compile odd) = false := by decide
example : run 25 (compile bothRanges) = true := by decide
example : run 15 (compile bothRanges) = false := by decide
example : aligned 0 5 2 = 4 := by decide
example : run (-4) (compile reversed) = true := by decide
example : run (-5) (compile reversed) = false := by decide
example : run 2 (compile nested) = false := by decide
example : run (-2) (compile nested) = true := by decide
example : occupied .diff true (some true) (some true) = some false := rfl
example : occupied .both false none (some false) = some false := rfl

end Axiom.Native.Numeric
