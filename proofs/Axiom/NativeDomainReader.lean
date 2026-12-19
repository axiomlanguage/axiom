import Axiom.NativeExpressionOrder
import Axiom.NativeLift

/-!
# Domain operators in compiler/domain-reader.ax

Assume the normalized token stream and the calling convention of
NativeRustSlots. Parentheses delimit independent runs of operators.
An explicit frame limit also applies to the markers themselves.
The arithmetic lemmas assume exact conversion to a common scale.
The rank, symbol and finite plan routines are compared with both linked images.
-/

namespace Axiom.Native.DomainReader
open ExpressionOrder

-- Lower and upper endpoints may be absent independently. Values
-- here are already known to be finite on one exact integer scale.
def outside (lo hi : Option Int) (x : Int) : Prop :=
  (∃ l, lo = some l ∧ x < l) ∨ (∃ h, hi = some h ∧ h < x)

theorem inclusive (lo hi : Option Int) (x : Int) :
    ¬ outside lo hi x ↔ (∀ l ∈ lo, l ≤ x) ∧ (∀ h ∈ hi, x ≤ h) := by
  cases lo <;> cases hi <;> simp [outside]

-- C++ and JavaScript take a truncating remainder twice. Rust takes a
-- Euclidean remainder once. The intermediate sum fits a signed word.
theorem emittedResidue (n p : Int) (pos : 0 < p) (small : p < 2^52) :
    0 ≤ n.tmod p + p ∧ n.tmod p + p < 2^53 ∧
      (n.tmod p + p).tmod p = n % p := by
  have h := Int.emod_nonneg n (by omega : p ≠ 0)
  have lt := Int.emod_lt_of_pos n pos
  have eq := ExpressionOrder.correction n p (by omega)
  simp only [ExpressionOrder.corrected, if_neg (show ¬p < 0 by omega)] at eq
  have range : 0 ≤ n.tmod p + p ∧ n.tmod p + p < 2^53 := by
    split at eq <;> omega
  refine ⟨range.1, range.2, ?_⟩
  rw [Int.tmod_eq_emod]
  simp [range.1]
  split at eq <;> simpa using congrArg (fun x => x % p) eq

-- Possible answers for a well-formed predicate. A missing alias or an
-- exhausted parse budget is a structural failure, outside this model.
inductive Operation where
  | union | intersection | difference

inductive Answer where
  | inside | outside | pending
  deriving DecidableEq

def possible : Answer → List Bool
  | .inside => [true]
  | .outside => [false]
  | .pending => [false, true]

def applySet : Operation → Bool → Bool → Bool
  | .union, a, b => a || b
  | .intersection, a, b => a && b
  | .difference, a, b => a && !b

def membership (op : Operation) (a b : Answer) : Answer :=
  match op with
  | .union =>
    if a = .inside ∨ b = .inside then .inside
    else if a = .outside ∧ b = .outside then .outside else .pending
  | _ =>
    let right := match op, b with
      | .difference, .inside => Answer.outside
      | .difference, .outside => Answer.inside
      | _, result => result
    if a = .outside ∨ right = .outside then .outside
    else if a = .inside ∧ right = .inside then .inside else .pending

/-- The decision is exact for the information available about two
independent operands. Each possible answer has an actual completion. -/
theorem completions (op : Operation) (a b : Answer) (result : Bool) :
    result ∈ possible (membership op a b) ↔
      result ∈ (possible a).flatMap (fun x => (possible b).map (applySet op x)) := by
  cases op <;> cases a <;> cases b <;> cases result <;> decide

theorem removed (a : Answer) : membership .difference a .inside = .outside := by
  cases a <;> decide

def rank (op : Int) : Nat :=
  if op = 124 then 1 else if op = 38 ∨ op = 92 then 2 else 0

theorem level (op : Int) : rank op ≤ 2 := by
  unfold rank
  split
  · decide
  · split <;> decide

/-- Before the next operand, no more than two pending operators can
remain above the most recent opening parenthesis. -/
theorem push (op : Int) (binary : 0 < rank op) {pending : List Nat}
    (ok : Ordered 2 pending) :
    Ordered 2 (shift (rank op) pending) ∧ (shift (rank op) pending).length ≤ 2 := by
  have next : Ordered 2 (shift (rank op) pending) :=
    .next binary (level op) (discharge ok _)
  exact ⟨next, space next⟩

/-- The open-low case has no mathematical lower bound. The last
aligned point may itself be below the machine minimum. The guard
at valueAlignLast is exact even in that case. -/
theorem open_low (hi step : Int) (positive : 0 < step) (limit : step < 2^63)
    (top : hi < 2^63) :
    let gap := (hi % step - 0 % step) % step
    let last := hi - gap
    gap < 2^63 ∧ (-(2^63-1) + gap ≤ hi ↔ -(2^63-1) ≤ last ∧ last < 2^63) ∧
    last % step = 0 ∧ last ≤ hi ∧
    ∀ x : Int, x % step = 0 → x ≤ hi → x ≤ last := by
  have hz : step ≠ 0 := by omega
  have nonneg := Int.emod_nonneg hi hz
  have lt := Int.emod_lt_of_pos hi positive
  simp only [Int.zero_emod, Int.sub_zero, Int.emod_emod]
  refine ⟨by omega, ⟨by omega, by omega⟩, by simp, by omega, ?_⟩
  intro x hx hxhi
  have same : x % step = 0 % step := by simpa using hx
  simpa [Numeric.aligned] using (Numeric.last_reachable positive same).mpr hxhi

open RustSlots RustSlots.Op

def code : List RustSlots.Op :=
  [enter, arg, lit 124, RustSlots.Op.eq, ifZero 3, lit 1, ret, jumpNext,
   arg, lit 38, RustSlots.Op.eq, dup, lit 0, RustSlots.Op.eq, ifZero 4, popTop, arg, lit 92, RustSlots.Op.eq,
   ifZero 3, lit 2, ret, jumpNext, lit 0, ret, endFn]

set_option maxRecDepth 8192 in
theorem decision (op : Int) : run op 26 code [] = .returned (rank op) := by
  by_cases u : op = 124
  · subst op; decide
  by_cases i : op = 38
  · subst op; decide
  by_cases d : op = 92
  · subst op; decide
  simp [run, runWith, code, rank, u, i, d]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (op : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (run op.toInt 26 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (op : Word) :
    evaluate cpu l image op = some (.returned (rank op.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (op : Word) : evaluate cpu l image op = none := by
  simp [evaluate, bad]

namespace Symbols

def table : List (Nat × Nat) := [(8746,124), (8745,38), (8726,92), (8709,8709)]

def lookup (x : Int) : List (Nat × Nat) → Nat
  | [] => 0
  | (key,value) :: rest => if x = key then value else lookup x rest

def body : List (Nat × Nat) → List RustSlots.Op
  | [] => [lit 0, ret, endFn]
  | (key,value) :: rest =>
    arg :: lit key :: RustSlots.Op.eq :: ifZero 3 :: lit value :: ret :: jumpNext :: body rest

-- Four instructions reach the next comparison on a miss. A hit
-- requires two more instructions, regardless of the remaining rows.
theorem dispatch (x : Int) (rows : List (Nat × Nat)) :
    run x (4 * rows.length + 2) (body rows) [] = .returned (lookup x rows) := by
  induction rows with
  | nil => rfl
  | cons pair rest ih =>
    rcases pair with ⟨k,v⟩
    rw [List.length_cons, Nat.mul_add, Nat.add_assoc, show 4 * 1 + 2 = 2 + 4 from rfl, ← Nat.add_assoc]
    by_cases h : x = (k : Int)
    · simp [body, run, runWith, h, lookup]
    · simpa [body, run, runWith, h, lookup] using ih

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry (enter :: body table)

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (x : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then
    some (run x.toInt (4 * table.length + 2 + 1) (enter :: body table) [])
  else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (x : Word) :
    evaluate cpu l image x = some (.returned (lookup x.toInt table)) := by
  unfold evaluate
  rw [if_pos ⟨valid, same⟩]
  exact congrArg some (dispatch x.toInt table)

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (x : Word) : evaluate cpu l image x = none := by
  simp [evaluate, bad]

end Symbols

namespace Plans

-- Ordinals follow PairPlan. The specification groups by operation,
-- independently of the order of tests in the generated program.
def choose (op : Int) (left right : Bool) : Nat :=
  if op = 124 then (if left && right then 0 else 6)
  else if op = 38 then (if left then (if right then 1 else 3) else if right then 4 else 6)
  else if op = 92 then (if left then (if right then 2 else 5) else 6)
  else 6

-- Interpret a plan using two predicates on the same member. For the
-- symbolic fallback the original operation must be retained.
def holds (plan : Nat) (a b : Bool) : Option Bool :=
  match plan with
  | 0 => some (a || b)
  | 1 | 3 => some (a && b)
  | 2 | 5 => some (a && !b)
  | 4 => some (b && a)
  | _ => none

def token : Operation → Int
  | .union => 124
  | .intersection => 38
  | .difference => 92

def enumerable (op : Operation) (left right : Bool) : Bool :=
  match op with
  | .union => left && right
  | .intersection => left || right
  | .difference => left

theorem semantics (op : Operation) (left right a b : Bool) :
    holds (choose (token op) left right) a b =
      if enumerable op left right then some (applySet op a b) else none := by
  cases op <;> cases left <;> cases right <;> cases a <;> cases b <;> decide

theorem merge_members {α : Type} [DecidableEq α] (xs ys : List α) (x : α) :
    x ∈ xs ++ ys.filter (fun y => decide (y ∉ xs)) ↔ x ∈ xs ∨ x ∈ ys := by
  by_cases hx : x ∈ xs <;> simp [hx]

theorem filter_members {α : Type} (xs : List α) (test : α → Bool) (keep : Bool) (x : α) :
    x ∈ xs.filter (fun y => test y == keep) ↔ x ∈ xs ∧ test x = keep := by
  simp

def code : List RustSlots.Op :=
  [enterTriple, argTwo, dup, ifZero 2, popTop, argThree, ifZero 22,
   arg, lit 124, RustSlots.Op.eq, ifZero 3, lit 0, ret, jumpNext,
   arg, lit 38, RustSlots.Op.eq, ifZero 3, lit 1, ret, jumpNext,
   arg, lit 92, RustSlots.Op.eq, ifZero 3, lit 2, ret, jumpNext, jumpNext,
   arg, lit 38, RustSlots.Op.eq, ifZero 11,
   argTwo, ifZero 3, lit 3, ret, jumpNext,
   argThree, ifZero 3, lit 4, ret, jumpNext, jumpNext,
   arg, lit 92, RustSlots.Op.eq, dup, ifZero 2, popTop, argTwo,
   ifZero 3, lit 5, ret, jumpNext, lit 6, ret, endFn]

def executePlan (op : Int) (left right : Bool) :=
  runWith op left.toNat right.toNat 58 code []

set_option maxHeartbeats 2500000 in
set_option maxRecDepth 8192 in
theorem decision (op : Int) (left right : Bool) :
    executePlan op left right = .returned (choose op left right) := by
  by_cases u : op = 124
  · subst op; cases left <;> cases right <;> decide
  by_cases i : op = 38
  · subst op; cases left <;> cases right <;> decide
  by_cases d : op = 92
  · subst op; cases left <;> cases right <;> decide
  cases left <;> cases right <;> simp [executePlan, runWith, code, choose, u, i, d]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (op : Word) (left right : Bool) : Option Outcome :=
  if fitsSpan image.length cpu l ∧ image = bytes cpu l then
    some (executePlan op.toInt left right)
  else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fitsSpan image.length cpu l) (same : image = bytes cpu l)
    (op : Word) (left right : Bool) :
    evaluate cpu l image op left right = some (.returned (choose op.toInt left right)) := by
  unfold evaluate
  rw [if_pos ⟨valid, same⟩, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (op : Word) (left right : Bool) :
    evaluate cpu l image op left right = none := by
  simp [evaluate, bad]

end Plans

end Axiom.Native.DomainReader
