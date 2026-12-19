import Axiom.NativeArithmetic

/-!
# Whole-number set membership

Sketch 61. The source interpretation uses arithmetic progressions,
including unbounded ones, and mathematical set operations. The target
tests bounds and compares Euclidean residues, avoiding the possibly
overflowing subtraction of two signed inputs. This model starts with
resolved set descriptors. It does not parse declarations or verify
the actual instruction stream or the allocation order of the descriptors.
-/

namespace Axiom.Native.Numeric

/-- Bounds are inclusive. The origin fixes the congruence class and
need not itself be a bound. -/
structure Band where
  low : Option Int
  high : Option Int
  origin : Int
  step : Int
  positive : 0 < step

def above (lo : Option Int) (x : Int) := ∀ a, lo = some a → a ≤ x
def below (hi : Option Int) (x : Int) := ∀ b, hi = some b → x ≤ b

def Band.has (r : Band) (x : Int) :=
  above r.low x ∧ below r.high x ∧ ∃ k : Int, x = r.origin + r.step * k

inductive Form where
  | empty
  | single (n : Int)
  | band (r : Band)
  | union (a b : Form)
  | both (a b : Form)
  | diff (a b : Form)

def member (x : Int) : Form → Prop
  | .empty => False
  | .single n => x = n
  | .band r => r.has x
  | .union a b => member x a ∨ member x b
  | .both a b => member x a ∧ member x b
  | .diff a b => member x a ∧ ¬ member x b

def finite : List Int → Form
  | [] => .empty
  | n :: rest => .union (.single n) (finite rest)

def integer : Form := .band ⟨none, none, 0, 1, by decide⟩
def natural : Form := .band ⟨some 0, none, 0, 1, by decide⟩

def interval (lo hi step : Int) (positive : 0 < step) : Band :=
  ⟨some lo, some hi, lo, step, positive⟩

theorem finite_members (xs : List Int) (n : Int) :
    member n (finite xs) ↔ n ∈ xs := by
  induction xs <;> simp [finite, member, *]

theorem integer_members (x : Int) : member x integer := by
  simp [integer, member, Band.has, above, below]

theorem natural_members (x : Int) : member x natural ↔ 0 ≤ x := by
  simp [natural, member, Band.has, above, below]

/-- The Euclidean identity is valid for negative anchors and negative
queries. The mathematical subtraction is used only in the proof. -/
theorem residue_exact (x origin step : Int) :
    x % step = origin % step ↔ ∃ k : Int, x = origin + step * k := by
  rw [Int.emod_eq_emod_iff_emod_sub_eq_zero, ← Int.dvd_iff_emod_eq_zero]
  constructor
  · rintro ⟨k, eq⟩; exact ⟨k, by omega⟩
  · rintro ⟨k, eq⟩; exact ⟨k, by omega⟩

/-- Count from the lower endpoint by a nonnegative number of steps. -/
theorem interval_members (lo hi step : Int) (positive : 0 < step) (x : Int) :
    (interval lo hi step positive).has x ↔
      x ≤ hi ∧ ∃ k : Nat, x = lo + step * k := by
  simp only [interval, Band.has, above, below, Option.some.injEq]
  constructor
  · rintro ⟨lower, upper, k, eq⟩
    have start := lower lo rfl
    have nonneg : 0 ≤ k := Int.le_of_mul_le_mul_left
      (by rw [Int.mul_zero]; omega) positive
    exact ⟨upper hi rfl, k.toNat, by rw [Int.toNat_of_nonneg nonneg, ← eq]⟩
  · rintro ⟨upper, k, eq⟩
    have := Int.mul_nonneg (by omega : 0 ≤ step) (Int.natCast_nonneg k)
    exact ⟨by intro a h; omega, by intro b h; omega, k, eq⟩

/-- Predicates are applied to the same candidate throughout. A difference
negates the right predicate. -/
inductive Test where
  | yes | no
  | eq (v : Int)
  | ge (v : Int)
  | le (v : Int)
  | residue (step rest : Int)
  | all (a b : Test)
  | any (a b : Test)
  | invert (p : Test)

def run (x : Int) : Test → Bool
  | .yes => true
  | .no => false
  | .eq v => x == v
  | .ge v => decide (v ≤ x)
  | .le v => decide (x ≤ v)
  | .residue step rest => x % step == rest
  | .all a b => run x a && run x b
  | .any a b => run x a || run x b
  | .invert p => !(run x p)

def lower : Option Int → Test
  | none => .yes
  | some n => .ge n

def upper : Option Int → Test
  | none => .yes
  | some n => .le n

def bandTest (r : Band) : Test :=
  .all (lower r.low) (.all (upper r.high)
    (if r.step = 1 then .yes else .residue r.step (r.origin % r.step)))

def compile : Form → Test
  | .empty => .no
  | .single n => .eq n
  | .band r => bandTest r
  | .union a b => .any (compile a) (compile b)
  | .both a b => .all (compile a) (compile b)
  | .diff a b => .all (compile a) (.invert (compile b))

theorem band_exact (x : Int) (r : Band) : run x (bandTest r) = true ↔ r.has x := by
  have lo : run x (lower r.low) = true ↔ above r.low x := by
    cases r.low <;> simp [run, lower, above]
  have hi : run x (upper r.high) = true ↔ below r.high x := by
    cases r.high <;> simp [run, upper, below]
  simp only [bandTest, run, Bool.and_eq_true, lo, hi, Band.has, ← residue_exact]
  split
  · next one => simp [run, one]
  · simp [run]

theorem compilation (x : Int) (s : Form) : run x (compile s) = true ↔ member x s := by
  induction s with
  | empty | single => simp [compile, run, member]
  | band r => exact band_exact x r
  | union a b ia ib | both a b ia ib => simp [compile, member, run, ia, ib]
  | diff a b ia ib =>
    simp only [compile, member, run, Bool.and_eq_true, Bool.not_eq_true', ia, ← ib]
    cases run x (compile b) <;> simp

abbrev Signed (v : Int) := -2^63 ≤ v ∧ v < 2^63

def Test.safe : Test → Prop
  | .yes | .no => True
  | .eq v | .ge v | .le v => Signed v
  | .residue step rest => 0 < step ∧ step < 2^63 ∧ 0 ≤ rest ∧ rest < step
  | .all a b | .any a b => a.safe ∧ b.safe
  | .invert p => p.safe

def Form.fits : Form → Prop
  | .empty => True
  | .single n => Signed n
  | .band r => (∀ n, r.low = some n → Signed n) ∧
      (∀ n, r.high = some n → Signed n) ∧ r.step < 2^63
  | .union a b | .both a b | .diff a b => a.fits ∧ b.fits

theorem safe_tests (s : Form) (fits : s.fits) : (compile s).safe := by
  induction s with
  | empty | single => exact fits
  | band r =>
    obtain ⟨lo, hi, bound⟩ := fits
    have pos := r.positive
    refine ⟨?_, ?_, ?_⟩
    · cases h : r.low with
      | none => trivial
      | some value => exact lo value h
    · cases h : r.high with
      | none => trivial
      | some value => exact hi value h
    · split
      · trivial
      · exact ⟨pos, bound, Int.emod_nonneg _ (by omega), Int.emod_lt_of_pos _ pos⟩
  | union a b ia ib | both a b ia ib | diff a b ia ib => exact ⟨ia fits.1, ib fits.2⟩

/-- Comparisons and the remainder use the bit-vector operations of
NativeArithmetic. Boolean connectives combine already checked results. -/
def flag (target : Target) (op : Op) (x : Word) (y : Int) : Option Bool :=
  ((operate target op x (BitVec.ofInt 64 y)).map BitVec.toInt).map (· == 1)

def machine (target : Target) (x : Word) : Test → Option Bool
  | .yes => some true
  | .no => some false
  | .eq n => flag target .eq x n
  | .ge n => flag target .ge x n
  | .le n => flag target .le x n
  | .residue step rest =>
    (operate target .rem x (BitVec.ofInt 64 step)).bind fun r => flag target .eq r rest
  | .all a b => do
    let left ← machine target x a
    if left then machine target x b else some false
  | .any a b => do
    let left ← machine target x a
    if left then some true else machine target x b
  | .invert p => (machine target x p).map Bool.not

private theorem signed_word (v : Int) (fits : Signed v) :
    (BitVec.ofInt 64 v).toInt = v :=
  BitVec.toInt_ofInt_eq_self (by decide) fits.1 fits.2

private theorem equal_flag (target : Target) (x : Word) (y : Int) (fits : Signed y) :
    flag target .eq x y = some (x.toInt == y) := by
  rw [flag, operation_exact, signed_word y fits, math]
  split <;> simp_all

/-- A positive representable step excludes both division traps for
every signed candidate, including the minimum signed integer. -/
theorem machine_residue (target : Target) (x : Word) (step rest : Int)
    (valid : 0 < step ∧ step < 2^63 ∧ 0 ≤ rest ∧ rest < step) :
    machine target x (.residue step rest) = some (x.toInt % step == rest) := by
  have rem := operation_exact target .rem x (BitVec.ofInt 64 step)
  rw [signed_word step (by unfold Signed; omega), math, if_neg (by omega)] at rem
  rw [machine]
  cases actual : operate target .rem x (BitVec.ofInt 64 step) with
  | none => rw [actual] at rem; contradiction
  | some value =>
    rw [actual, Option.map_some, Option.some.injEq] at rem
    exact (equal_flag target value rest (by unfold Signed; omega)).trans (by rw [rem])

theorem machine_exact (target : Target) (x : Word) (p : Test) (safe : p.safe) :
    machine target x p = some (run x.toInt p) := by
  induction p with
  | yes | no => rfl
  | eq n => exact equal_flag _ _ _ safe
  | ge n | le n =>
    rw [machine, flag, operation_exact, signed_word n safe, math]
    split <;> simp [run, *]
  | residue step rest => exact machine_residue _ _ _ _ safe
  | all a b ia ib | any a b ia ib =>
    simp only [machine, ia safe.1, ib safe.2, run]
    cases run x.toInt a <;> rfl
  | invert p ih => rw [machine, ih safe, Option.map_some]; rfl

/-- A compiled membership test with representable operands cannot
trap. Its truth value agrees with mathematical membership. -/
theorem checked_membership (target : Target) (x : Word) (s : Form) (fits : s.fits) :
    machine target x (compile s) ≠ none ∧
    (machine target x (compile s) = some true ↔ member x.toInt s) := by
  rw [machine_exact target x _ (safe_tests _ fits), Option.some.injEq]
  exact ⟨by simp, compilation _ _⟩

/-- Descriptor slots are live only until the verifier reuses this
region. This gives the spatial bound, conditional on that phase order. -/
theorem descriptor_slot (n : Nat) (field : Fin 8) :
    let first := 350000 + 8 * n
    (first + 8 ≤ 400000 ↔ n < 6250) ∧
    (n < 6250 → 350000 ≤ first + field.val ∧ first + field.val < 400000) := by omega

/-- The two exit labels from setBranch are represented by continuations.
Joining routes a left miss into the right test. Sharing and subtraction
route a left hit there, and subtraction exchanges the last two exits. -/
inductive Branch where
  | exit (label : Nat)
  | inspect (predicate : Test) (hit miss : Branch)

def branch : Form → Branch → Branch → Branch
  | .empty, _, miss => miss
  | .single n, hit, miss => .inspect (.eq n) hit miss
  | .band r, hit, miss => .inspect (bandTest r) hit miss
  | .union a b, hit, miss => branch a hit (branch b hit miss)
  | .both a b, hit, miss => branch a (branch b hit miss) miss
  | .diff a b, hit, miss => branch a (branch b miss hit) miss

/-- A predicate inspects a copy of the top value. Missing operands and
failed machine tests are explicit failures. Actual labels and concrete
stack offsets are abstracted away. -/
def dispatch (t : Target) (stack : List Word) : Branch → Option (Nat × List Word)
  | .exit label => some (label, stack)
  | .inspect predicate hit miss => do
    let copy ← stack.head?
    let result ← machine t copy predicate
    if result then dispatch t stack hit else dispatch t stack miss

theorem branch_correct (t : Target) (x : Word) (tail : List Word) (s : Form)
    (fits : s.fits) (yes no : Branch) :
    dispatch t (x :: tail) (branch s yes no) =
      if run x.toInt (compile s) then dispatch t (x :: tail) yes else dispatch t (x :: tail) no := by
  induction s generalizing yes no with
  | empty => rfl
  | single n =>
    have test := machine_exact t x (.eq n) fits
    simp [branch, dispatch, test, compile]
  | band r =>
    have safe : (bandTest r).safe := safe_tests (.band r) fits
    have test := machine_exact t x _ safe
    simp [branch, dispatch, test, compile]
  | union a b ia ib | both a b ia ib | diff a b ia ib =>
    rw [branch, ia fits.1, ib fits.2]
    cases left : run x.toInt (compile a) <;> cases right : run x.toInt (compile b) <;>
      simp [compile, run, left, right]

theorem branch_result (t : Target) (x : Word) (tail : List Word) (s : Form)
    (fits : s.fits) (yes no : Nat) :
    ∃ label, dispatch t (x :: tail) (branch s (.exit yes) (.exit no)) =
      some (label, x :: tail) ∧ (member x.toInt s → label = yes) ∧
      (¬member x.toInt s → label = no) := by
  rw [branch_correct _ _ _ _ fits]
  have same := compilation x.toInt s
  split
  · next found => exact ⟨yes, rfl, fun _ => rfl, fun bad => False.elim (bad (same.mp found))⟩
  · next missing => exact ⟨no, rfl, fun bad => False.elim (missing (same.mpr bad)), fun _ => rfl⟩

/-- The same residue predicate used for constants has the same answer
as the compiled membership check for either target. -/
theorem constant_agreement (t : Target) (x : Word) (s : Form) (fits : s.fits) :
    machine t x (compile s) = some (run x.toInt (compile s)) :=
  machine_exact _ _ _ (safe_tests s fits)

/-- setNode computes the expanded weight even when both child
descriptors point to the same definition. -/
theorem descriptor_limits (leftDepth rightDepth leftWeight rightWeight : Nat)
    (d : leftDepth ≤ 48 ∧ rightDepth ≤ 48) (w : leftWeight ≤ 8191 ∧ rightWeight ≤ 8191) :
    let next := leftDepth + 1
    let depth := if rightDepth ≥ next then rightDepth + 1 else next
    let weight := 1 + leftWeight + rightWeight
    depth = max leftDepth rightDepth + 1 ∧ depth ≤ 49 ∧ weight ≤ 16383 ∧
    (depth ≤ 48 ∧ weight ≤ 8191 ↔
      leftDepth < 48 ∧ rightDepth < 48 ∧ leftWeight + rightWeight ≤ 8190) := by
  simp only
  split <;> omega

end Axiom.Native.Numeric
