import Axiom.NativeEscapes

/-!
# Inclusive integer loops

One snapshot of the three operands drives every iteration. Model
the guard in lowering.ax and expression-order.ax with an arbitrary
upper machine limit. The body can change its own state, including the
variables from which the snapshot was read. We count entries assuming
the body completes each time. This does not model early returns.
-/
namespace Axiom.Native.Ranges

structure Bounds where
  first : Int
  last : Int
  step : Int

inductive Cursor where
  | invalid
  | done
  | atValue (i : Int)
  deriving DecidableEq, Repr
open Cursor

def start (r : Bounds) : Cursor :=
  if r.step ≤ 0 then invalid else if r.first ≤ r.last then atValue r.first else done

def advance (r : Bounds) (cap : Int) : Cursor → Cursor
  | atValue i =>
    if i ≤ cap - r.step then
      if i + r.step ≤ r.last then atValue (i + r.step) else done
    else done
  | other => other

def roundAt (r : Bounds) (cap : Int) : Nat → Cursor
  | 0 => start r
  | n + 1 => advance r cap (roundAt r cap n)

theorem reject (r : Bounds) (cap : Int) (bad : r.step ≤ 0) (n : Nat) :
    roundAt r cap n = invalid := by
  induction n with
  | zero => simp [roundAt, start, bad]
  | succ n ih => simp [roundAt, ih, advance]

theorem increment (r : Bounds) (cap i : Int) (positive : 0 < r.step)
    (bounded : r.last ≤ cap) (within : r.first ≤ i) :
    (i ≤ cap - r.step → r.first ≤ i + r.step ∧ i + r.step ≤ cap ∧
      (i + r.step ≤ r.last → (r.last - (i + r.step)).toNat < (r.last - i).toNat)) ∧
    (cap - r.step < i → r.last < i + r.step) := by
  omega

/-- No missing last element, no wrap-around element, no entry for
a reversed interval. The multiplication is mathematical, never
performed by the emitter. -/
theorem exact_round (r : Bounds) (cap : Int) (positive : 0 < r.step)
    (bounded : r.last ≤ cap) (n : Nat) :
    let i := r.first + (n : Int) * r.step
    roundAt r cap n = if i ≤ r.last then atValue i else done := by
  induction n with
  | zero => simp [roundAt, start, Int.not_le.mpr positive]
  | succ n ih =>
    dsimp only at ih ⊢
    rw [roundAt, ih, Int.natCast_succ, Int.add_mul, Int.one_mul, ← Int.add_assoc]
    split <;> simp only [advance] <;> split <;> first | rfl | omega | split <;> first | rfl | omega

/-- The natural number of successful entries is independent of the
chosen machine limit as long as both bounds fit. -/
def count (r : Bounds) : Nat :=
  ((r.last - r.first) / r.step + 1).toNat

theorem exact_count (r : Bounds) (cap : Int) (positive : 0 < r.step)
    (bounded : r.last ≤ cap) (n : Nat) :
    roundAt r cap n = if n < count r then atValue (r.first + (n : Int) * r.step) else done := by
  rw [exact_round r cap positive bounded]
  have h := Int.le_ediv_iff_mul_le positive (a := (n : Int)) (b := r.last - r.first)
  unfold count
  split <;> split <;> first | rfl | omega

def outer : Bounds := ⟨55296, 56319, 1⟩
def inner : Bounds := ⟨56320, 57343, 1⟩

theorem pair_counts : count outer = 1024 ∧ count inner = 1024 ∧
    count outer * count inner = 1048576 := by decide

def high (k : Nat) : Word := BitVec.ofNat 64 (55296 + k / 1024)
def low (k : Nat) : Word := BitVec.ofNat 64 (56320 + k % 1024)

private theorem small (n : Nat) (h : n < 65536) :
    (BitVec.ofNat 64 n).toInt = (n : Int) := by
  rw [BitVec.toInt_eq_toNat_cond, BitVec.toNat_ofNat]
  rw [Nat.mod_eq_of_lt (by omega : n < 2 ^ 64), if_pos (by omega)]

theorem pair_position (k : Nat) (valid : k < 1048576) :
    let h := (high k).toInt
    let l := (low k).toInt
    55296 ≤ h ∧ h ≤ 56319 ∧ 56320 ≤ l ∧ l ≤ 57343 ∧
    Escapes.pair h l = 65536 + (k : Int) := by
  dsimp only [high, low, Escapes.pair]
  rw [small _ (by omega), small _ (by omega)]
  omega

theorem pair_round (cap : Int) (room : 57343 ≤ cap) (k : Nat) (valid : k < 1048576) :
    roundAt outer cap (k / 1024) = atValue (high k).toInt ∧
    roundAt inner cap (k % 1024) = atValue (low k).toInt := by
  rw [exact_count outer cap (by decide) (show 56319 ≤ cap by omega),
      exact_count inner cap (by decide) room, pair_counts.1, pair_counts.2.1,
      if_pos (show k / 1024 < 1024 by omega), if_pos (show k % 1024 < 1024 by omega)]
  dsimp only [outer, inner, high, low]
  rw [small _ (by omega), small _ (by omega)]
  simp

end Axiom.Native.Ranges

/-!
The bounded evaluator never has to add a step that would put the
index past the inclusive limit. The stack machine uses a signed
subtraction with a trap, followed by a signed comparison.
-/
namespace Axiom.Native.Ranges
open RustSlots RustSlots.Op

def safe (i : Int) : Prop := -9007199254740991 ≤ i ∧ i ≤ 9007199254740991

def crosses (value last step : Int) : Int := if value > last - step then 1 else 0

def code : List Op :=
  [enterTriple, arg, argTwo, argThree, Op.sub, Op.gt, ret, endFn]

theorem guard_decision (value last step : Int) :
    runWith value last step 8 code [] =
      if signed (last - step) then .returned (crosses value last step) else .trap := by
  by_cases fits : signed (last - step) <;> simp [code, runWith, crosses, fits]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : Bytes) (v last step : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then
    some (runWith v.toInt last.toInt step.toInt 8 code [])
  else none

theorem guard_machine (cpu : Target) (l : Link) (image : Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (v last step : Word)
    (hi : safe last.toInt) (stride : safe step.toInt) :
    evaluate cpu l image v last step =
      some (.returned (crosses v.toInt last.toInt step.toInt)) := by
  unfold safe at *
  have diff : signed (last.toInt - step.toInt) := by unfold signed; omega
  simp [evaluate, valid, same, guard_decision, diff]

theorem guard_changed (cpu : Target) (l : Link) (image : Bytes)
    (bad : image ≠ bytes cpu l) (v last step : Word) :
    evaluate cpu l image v last step = none := by
  simp [evaluate, bad]

/-- The test selects the same next cursor as the native range rule.
The other branch may form the sum in the exact editor domain. -/
theorem guarded_advance (r : Bounds) (v : Int)
    (lo : safe v) (hi : safe r.last) (positive : 0 < r.step) :
    (crosses v r.last r.step = 1 ↔ r.last < v + r.step) ∧
    (crosses v r.last r.step = 0 → safe (v + r.step)) ∧
    advance r 9007199254740991 (.atValue v) =
      (if crosses v r.last r.step = 1 then .done else .atValue (v + r.step)) := by
  unfold safe at *
  simp only [advance, crosses]
  by_cases over : v > r.last - r.step
  · have past : ¬ v + r.step ≤ r.last := by omega
    simp [over, past] <;> omega
  · have space : v ≤ 9007199254740991 - r.step := by omega
    have within : v + r.step ≤ r.last := by omega
    simp [over, space, within] <;> omega

end Axiom.Native.Ranges
