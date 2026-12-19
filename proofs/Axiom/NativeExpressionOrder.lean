import Axiom.NativeRustSlots

/-!
# Expression order in the compiler and editor

Input operands are already delimited. An integer level is on the
pending stack exactly while its right side is being read. The bound
assumes ranks 1 to 5 and correct token classification. The linked
certificate separately checks skipRight for a Boolean second argument
under the instruction and calling assumptions of NativeRustSlots.
-/

namespace Axiom.Native.ExpressionOrder

/-- A shift first discharges every operator with equal or greater
binding strength. The most recent pending operator is at the head. -/
def shift (rank : Nat) (pending : List Nat) :=
  rank :: pending.dropWhile (fun top => decide (rank ≤ top))

inductive Ordered : Nat → List Nat → Prop
  | empty (n : Nat) : Ordered n []
  | next {n r rest} : 0 < r → r ≤ n → Ordered (r - 1) rest → Ordered n (r :: rest)

theorem discharge {stack : List Nat} {n : Nat} (ok : Ordered n stack) (r : Nat) :
    Ordered (r - 1) (stack.dropWhile (fun top => decide (r ≤ top))) := by
  induction ok with
  | empty => exact .empty _
  | @next n top rest pos _ tail ih =>
    by_cases h : r ≤ top
    · simpa [h] using ih
    · simpa [h] using (Ordered.next (n := r-1) (r := top) pos (by omega) tail)

theorem ordered (r : Nat) (valid : 1 ≤ r ∧ r ≤ 5) {stack : List Nat} (ok : Ordered 5 stack) :
    Ordered 5 (shift r stack) := .next valid.1 valid.2 (discharge ok r)

theorem space {stack : List Nat} {n : Nat} (ok : Ordered n stack) : stack.length ≤ n := by
  induction ok <;> simp only [List.length_cons, List.length_nil] <;> omega

/-- Apply a truncating remainder, as in C++ and TypeScript, then
correct a negative result without negating a signed divisor. -/
def corrected (a b : Int) : Int :=
  let r := a.tmod b
  if r < 0 then (if b < 0 then r - b else r + b) else r

theorem correction (a b : Int) (nz : b ≠ 0) : corrected a b = a % b := by
  have := Int.emod_nonneg a nz
  have := Int.emod_lt a nz
  unfold corrected
  rw [Int.tmod_eq_emod]
  simp only
  split <;> split <;> try omega
  all_goals split <;> omega

theorem result_bound (a b : Int) (nz : b ≠ 0) (lo : -(2^63) ≤ b) (hi : b < 2^63) :
    0 ≤ corrected a b ∧ corrected a b < 2^63 := by
  rw [correction a b nz]
  have := Int.emod_lt a nz
  exact ⟨Int.emod_nonneg a nz, by omega⟩

-- Each operand can observe and update the state, which can include an
-- event log. Compare recursive left-to-right evaluation to saving each
-- result in a fresh slot and reading the slots back in source order.
section Captures
variable {σ α : Type}

def evaluateArgs : List (σ → α × σ) → σ → List α × σ
  | [], s => ([], s)
  | f :: fs, s =>
    let (x, t) := f s
    let (xs, u) := evaluateArgs fs t
    (x :: xs, u)

def captureArgs : List (σ → α × σ) → σ → List α → List α × σ
  | [], s, slots => (slots.reverse, s)
  | f :: fs, s, slots =>
    let (x, t) := f s
    captureArgs fs t (x :: slots)

theorem captureState (fs : List (σ → α × σ)) (s : σ) (slots : List α) :
    captureArgs fs s slots =
      (slots.reverse ++ (evaluateArgs fs s).1, (evaluateArgs fs s).2) := by
  induction fs generalizing s slots with
  | nil => simp [captureArgs, evaluateArgs]
  | cons f fs ih =>
    simp [captureArgs, evaluateArgs, ih, List.reverse_cons, List.append_assoc]

theorem captureExact (fs : List (σ → α × σ)) (s : σ) :
    captureArgs fs s [] = evaluateArgs fs s := by
  simp [captureState]

end Captures

open RustSlots RustSlots.Op

def short (op : Int) (left : Bool) := (op == 317 && left) || (op == 316 && !left)

theorem demand (op : Int) (left : Bool) (logical : op = 316 ∨ op = 317) :
    short op left = true ↔
    ∀ right : Bool, (if op = 316 then left && right else left || right) = left := by
  rcases logical with rfl | rfl <;> cases left <;> decide

def code : List Op :=
  [enterPair, arg, lit 317, Op.eq, dup, ifZero 2, popTop, argTwo,
   dup, lit 0, Op.eq, ifZero 10, popTop, arg, lit 316, Op.eq, dup,
   ifZero 4, popTop, argTwo, lit 0, Op.eq, ret, endFn]

def bit (b : Bool) : Int := if b then 1 else 0

set_option maxRecDepth 4096 in
theorem decision (op : Int) (left : Bool) :
    runWith op (bit left) 0 24 code [] = .returned (bit (short op left)) := by
  by_cases o : op = 317
  · subst op; cases left <;> decide
  by_cases a : op = 316
  · subst op; cases left <;> decide
  cases left <;> simp [runWith, code, bit, short, o, a]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (op : Word)
    (left : Bool) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (runWith op.toInt (bit left) 0 24 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (op : Word) (left : Bool) :
    evaluate cpu l image op left = some (.returned (bit (short op.toInt left))) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (op : Word) (left : Bool) :
    evaluate cpu l image op left = none := by simp [evaluate, bad]

-- The ith element of the destination list belongs to source variant i.
-- A key includes its kind, so a payload and a member cannot coincide.
section Widen
variable {Key : Type} [DecidableEq Key]

def destinations (target : List Key) : List Key → Option (List Nat)
  | [] => some []
  | k :: ks => if k ∈ target then (destinations target ks).map (target.idxOf k :: ·) else none

theorem covers (source target : List Key) :
    (destinations target source).isSome = true ↔ ∀ k ∈ source, k ∈ target := by
  induction source with
  | nil => simp [destinations]
  | cons k ks ih =>
    by_cases h : k ∈ target <;> simp [destinations, h, ih]

private theorem keyAt (k : Key) (target : List Key) (present : k ∈ target) :
    target[target.idxOf k]? = some k := by
  induction target with
  | nil => simp at present
  | cons a xs ih =>
    by_cases eq : a = k
    · simp [eq]
    · have h : k ∈ xs := by simpa [Ne.symm eq] using present
      have ne : (a == k) = false := by simp [eq]
      simpa [List.idxOf_cons, ne] using ih h

theorem widenKeys (source target : List Key) (indices : List Nat)
    (ok : destinations target source = some indices) :
    indices.map (fun i => target[i]?) = source.map some := by
  induction source generalizing indices with
  | nil => simp [destinations] at ok; simp [← ok]
  | cons k ks ih =>
    by_cases h : k ∈ target
    · cases rest : destinations target ks with
      | none => simp [destinations, h, rest] at ok
      | some tail =>
        simp [destinations, h, rest] at ok
        subst indices
        simp [keyAt k target h, ih tail rest]
    · simp [destinations, h] at ok

end Widen

-- Formal and actual arguments have different names and types. Compare
-- their roles after removing the receiver supplied by method syntax.
namespace Signature

inductive Role where
  | input (position : Nat)
  | effects
  | host
  deriving DecidableEq

inductive Path where
  | method
  | plain
  | withHost
  deriving DecidableEq

def path (body reaches : Bool) : Path :=
  if !body then .method else if reaches then .withHost else .plain

def formal (n : Nat) (body reaches effects : Bool) : List Role :=
  let explicit := (List.range n).map Role.input
  let tail := if body && reaches then [Role.host] else []
  explicit ++ (if effects then Role.effects :: tail else tail)

def actual (n : Nat) (p : Path) (effects : Bool) : List Role :=
  let given := (List.range n).map Role.input ++ (if effects then [Role.effects] else [])
  if p = .withHost then given ++ [Role.host] else given

theorem agree (n : Nat) (body reaches effects : Bool) :
    actual n (path body reaches) effects = formal n body reaches effects := by
  cases body <;> cases reaches <;> cases effects <;> simp [actual, formal, path]

-- A method receives the host through its receiver. A forwarding
-- function uses its last argument. A closed function needs neither.
theorem hostCount (n : Nat) (body reaches effects : Bool) :
    let p := path body reaches
    (actual n p effects).count Role.host + (if p = .method then 1 else 0) =
      if !body || reaches then 1 else 0 := by
  have inputs : ((List.range n).map Role.input).count Role.host = 0 := by
    simp [List.count_eq_zero]
  cases body <;> cases reaches <;> cases effects <;> simp [path, actual, inputs]

end Signature

namespace Defaults

variable {Key Value : Type}

def supplied (fields : List (Key × Option Value)) : List (Key × Value) :=
  fields.filterMap fun (k, v) => v.map fun x => (k, x)

theorem keys (fields : List (Key × Option Value)) :
    (supplied fields).map Prod.fst =
      (fields.filter fun f => f.2.isSome).map Prod.fst := by
  induction fields with
  | nil => rfl
  | cons f fs ih =>
    obtain ⟨k, v⟩ := f
    cases v <;> simp [supplied] at ih ⊢ <;> exact ih

theorem complete (fields : List (Key × Option Value)) :
    (supplied fields).length = fields.length ↔ ∀ f ∈ fields, f.2.isSome = true := by
  rw [← List.length_map (f := Prod.fst), keys, List.length_map]
  exact List.length_filter_eq_length_iff

end Defaults

namespace TextMember

-- A C++ literal includes a final zero. Its view stops at the supplied
-- byte count, including any earlier zeros, even in the last position.
def view (bytes : List UInt8) := (bytes ++ [0]).take bytes.length

theorem recover (bytes : List UInt8) : view bytes = bytes := by
  simp [view]

theorem roundTrip (members : List (List UInt8)) (distinct : members.Nodup)
    (i : Fin members.length) :
    (members.map view).idxOf (view members[i]) = i.val := by
  have eq : view = id := funext recover
  rw [eq, List.map_id]
  change members.idxOf members[i.val] = i.val
  induction members with
  | nil => exact Fin.elim0 i
  | cons x xs ih =>
    obtain ⟨n, hn⟩ := i
    cases n with
    | zero => simp
    | succ n =>
      have h : n < xs.length := Nat.lt_of_succ_lt_succ hn
      have ne : x ≠ xs[n] := fun e =>
        (List.nodup_cons.mp distinct).1 (e.symm ▸ List.getElem_mem h)
      have neq : (x == xs[n]) = false := by simp [ne]
      simpa [List.idxOf_cons, neq] using ih (List.nodup_cons.mp distinct).2 ⟨n, h⟩

end TextMember

namespace Literal

-- A direct union edge adds no runtime tag in TypeScript. Acceptance
-- requires a finite derivation ending at a member or a typed leaf.
variable {V A : Type} (edge : V → V → Prop) (leaf : V → A → Prop)

inductive Accepts : V → A → Prop where
  | stop {v x} : leaf v x → Accepts v x
  | step {v w x} : edge v w → Accepts w x → Accepts v x

inductive Path : V → V → Prop where
  | refl (v) : Path v v
  | cons {v w z} : edge v w → Path w z → Path v z

theorem propagate {v w : V} (p : Path edge v w) {x : A} :
    Accepts edge leaf w x → Accepts edge leaf v x := by
  induction p with
  | refl => exact id
  | cons h _ ih => exact fun a => .step h (ih a)

theorem sameComponent {v w : V} (p : Path edge v w) (q : Path edge w v) :
    Accepts edge leaf v = Accepts edge leaf w := by
  funext x
  exact propext ⟨propagate edge leaf q, propagate edge leaf p⟩

theorem exit {v : V} {x : A} :
    Accepts edge leaf v x ↔ ∃ w, Path edge v w ∧ leaf w x := by
  constructor
  · intro a
    induction a with
    | stop h => exact ⟨_, .refl _, h⟩
    | step h _ ih =>
      obtain ⟨w, p, found⟩ := ih
      exact ⟨w, .cons h p, found⟩
  · rintro ⟨w, p, h⟩
    exact propagate edge leaf p (.stop h)

end Literal

namespace Ordinal

def index (prior position : Int) := if prior = 0 then position + 1 else prior

def select (slot : Int) (consume : Bool) : Int × Int :=
  if slot = 0 then (-1, 0)
  else if slot < 0 then (-2, slot)
  else (slot - 1, if consume then -slot else slot)

theorem first (i j : Nat) : index (index 0 i) j = (i : Int) + 1 := by
  simp [index, show (i : Int) + 1 ≠ 0 by omega]

theorem reusable (i : Nat) :
    select (index 0 i) false = ((i : Int), index 0 i) := by
  simp [index, select, show (i : Int) + 1 ≠ 0 by omega, show ¬((i : Int) + 1 < 0) by omega]

theorem once (i : Nat) :
    let s := select (index 0 i) true
    s.1 = i ∧ select s.2 true = (-2, s.2) := by
  simp [index, select, show (i : Int) + 1 ≠ 0 by omega, show ¬((i : Int) + 1 < 0) by omega]

end Ordinal

namespace ListSum

/- Each checked element expression is one opaque token. Its internal
   commas are already delimited. Model the top-level separator inserted
   by commaPair and tsAppend, before the outer brackets are written. -/
variable {α : Type}

def items : List α → List (Option α)
  | [] => []
  | x :: xs => some x :: xs.flatMap (fun y => [none, some y])

def splice (left right : List (Option α)) : List (Option α) :=
  match left, right with
  | [], _ => right
  | _, [] => left
  | _ :: _, _ :: _ => left ++ none :: right

theorem append (xs ys : List α) :
    splice (items xs) (items ys) = items (xs ++ ys) := by
  cases xs <;> cases ys <;> simp [items, splice, List.flatMap_append]

theorem recover (xs : List α) : (items xs).filterMap id = xs := by
  cases xs with
  | nil => rfl
  | cons x xs =>
    have tail : (xs.flatMap (fun y => [none, some y])).filterMap id = xs := by
      induction xs with
      | nil => rfl
      | cons a as ih => simp [ih]
    simp [items, tail]

theorem dense (xs ys : List α) :
    let stream := splice (items xs) (items ys)
    stream.filterMap id = xs ++ ys ∧ stream.head? ≠ some none := by
  rw [append]
  exact ⟨recover _, by cases xs ++ ys <;> simp [items]⟩

end ListSum

end Axiom.Native.ExpressionOrder
