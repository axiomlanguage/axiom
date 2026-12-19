import Axiom.NativeProjectNames
import Axiom.NativeSubsets
import Axiom.NativeRenderWords

/-!
# State supplied by a component's own file

The project table selects a declaration ID. We model initialized scalar
signatures in the checking pass of compiler/file-state.ax. Reuse during
rendering assumes the same checked inputs. The tables for
numeric restrictions, validated decimal lexemes, decoded texts and
finite member spellings are supplied by the checker. The host must
provide the correct file and declaration metadata for the current part.
Text and truth here are plain Text and Bool. Pattern types, singleton
truth refinements, unions and snippets are outside this projection.

An event is a separate, pure transition on the model. Checking or
rendering does not invoke it. Expressions below are partial functions
of the values before a press. We do not verify the expression evaluator,
the parser, destination support or interactive code generation here.
-/
namespace Axiom.Native.FileState

inductive Domain where
  | integer (ty : Nat)
  | number | text | truth
  | choice (d : Subsets.Domain)
  | other
  deriving DecidableEq

/-- No constructor in the data passed to a field carries a source
address. Decimal spelling is recovered before publication. -/
inductive Value where
  | integer (n : Int)
  | number (positive : Bool) (digits : String)
  | text (content : String)
  | truth (b : Bool)
  | member (owner ordinal : Nat) (spelling : String)
  deriving DecidableEq, Repr

structure Catalog where
  numeric : Nat → Int → Bool
  decimal : Nat → Nat → Option String
  validNumber : String → Bool
  literal : Nat → Option String
  label : Nat → Nat → Option String

def accepts (c : Catalog) : Domain → Value → Bool
  | .integer ty, .integer n => decide (-(2^63) ≤ n ∧ n < 2^63) && c.numeric ty n
  | .number, .number positive s => c.validNumber (if positive then s else "-" ++ s)
  | .text, .text _ | .truth, .truth _ => true
  | .choice d, .member owner i name =>
    Subsets.literal d owner i == some i && c.label owner i == some name
  | _, _ => false

theorem member_exact (c : Catalog) (d : Subsets.Domain) (owner i : Nat) (name : String) :
    accepts c (.choice d) (.member owner i name) = true ↔
      owner = d.owner ∧ i < 62 ∧ Subsets.Member d i ∧ c.label owner i = some name := by
  simp only [accepts, Bool.and_eq_true, beq_iff_eq, Subsets.literal_exact,
    Int.toNat_natCast, Int.natCast_nonneg, and_true, true_and]
  simp [and_assoc]
  omega

theorem same_family {c : Catalog} {a b : Subsets.Domain} {v : Value}
    (source : accepts c (.choice a) v = true) (dest : accepts c (.choice b) v = true) :
    a.owner = b.owner ∧ ∃ i s, v = .member a.owner i s ∧
      Subsets.Member a i ∧ Subsets.Member b i ∧ c.label a.owner i = some s := by
  cases v <;> try contradiction
  rw [member_exact] at source dest
  obtain ⟨rfl, _, first, named⟩ := source
  exact ⟨dest.1, _, _, rfl, first, dest.2.2.1, named⟩

/-- Only Number uses an encoded pair of source offsets. Each interval
must be an actual decimal token. Negative codes retain the minus sign. -/
def decimal (c : Catalog) (code : Int) : Option Value := do
  let first := code.natAbs / 2000000
  let last := code.natAbs % 2000000
  guard (1024 ≤ first ∧ first < last ∧ last ≤ 1941020)
  let digits ← c.decimal first last
  return .number (code > 0) digits

def decode (c : Catalog) (d : Domain) (n : Int) : Option Value :=
  match d with
  | .integer _ => some (.integer n)
  | .number => decimal c n
  | .text => if n < 0 then none else (c.literal n.toNat).map Value.text
  | .truth => if n = 0 ∨ n = 1 then some (.truth (n = 1)) else none
  | .choice family => do
    let i ← Subsets.literal family family.owner n
    let name ← c.label family.owner i
    return .member family.owner i name
  | .other => none

theorem decimal_exact (c : Catalog) (first last : Nat) (lo : 1024 ≤ first)
    (ord : first < last) (hi : last ≤ 1941020) (s : String)
    (checked : c.decimal first last = some s) :
    let code : Int := Render.span first last
    decode c .number code = some (.number true s) ∧
      decode c .number (-code) = some (.number false s) := by
  obtain ⟨positive, _, start, stop, _⟩ := Render.span_exact lo ord hi
  simp [decode, decimal, guard, start, stop, lo, ord, hi, checked, positive]

/-- Even an integer equal to a valid packed span or descriptor index
has no dependence on the text and decimal tables. -/
theorem integer_data (c : Catalog) (ty : Nat) (n : Int) :
    decode c (.integer ty) n = some (.integer n) ∧
      accepts c .number (.integer n) = false ∧ accepts c .text (.integer n) = false ∧
      ∀ d, accepts c (.choice d) (.integer n) = false := ⟨rfl, rfl, rfl, fun _ => rfl⟩

structure Declaration where
  file : Project.File
  top : Bool  -- positive top-level spelling at signature + 8
  kind : Int
  domain : Domain

structure Link where
  raw : Nat
  id : Nat

structure Context where
  file : Project.File
  table : Memory
  catalog : Catalog
  declaration : Nat → Declaration
  eventField : Nat → Nat → Bool

abbrev State := Nat → Option Value
abbrev Snapshot := Link → Option Value

def initialized (c : Context) (payload : Nat → Option Int) : State := fun id => do
  let n ← payload id
  decode c.catalog (c.declaration id).domain n

def localValue (c : Context) (s : State) (a : Link) :=
  let d := c.declaration a.id
  if 301 ≤ a.raw ∧ a.raw < 8192 ∧ 364 < a.id ∧ d.file = c.file ∧ d.top ∧ d.kind = -3 ∧
      Project.own c.table (Project.key c.file a.raw) = some a.id then
    (s a.id).filter (accepts c.catalog d.domain)
  else none

/- stateWhole sees digits of a validated decimal span without the
leading sign. A decimal point or exponent is not a digit. -/
def floorLimit (positive : Bool) : Int :=
  if positive then -9223372036854775807 else -9223372036854775808

def digitStep (positive : Bool) (n d : Int) : Option Int :=
  if d < 0 ∨ 9 < d ∨ n < -922337203685477580 ∨
      (n = -922337203685477580 ∧ (8 < d ∨ (7 < d ∧ positive))) then none
  else some (n * 10 - d)

theorem digit_exact (positive : Bool) (n d out : Int) (sign : n ≤ 0) :
    digitStep positive n d = some out ↔
      0 ≤ d ∧ d ≤ 9 ∧ out = n * 10 - d ∧ floorLimit positive ≤ out := by
  cases positive <;> simp [digitStep, floorLimit] <;> omega

theorem digit_safe {positive : Bool} {n d out : Int} (sign : n ≤ 0)
    (step : digitStep positive n d = some out) :
    -(2^63) ≤ n * 10 ∧ n * 10 ≤ 0 ∧ -(2^63) ≤ out ∧ out ≤ 0 ∧
    (positive = true → -out < 2^63) := by
  have := (digit_exact positive n d out sign).mp step
  cases positive <;> simp [floorLimit] at * <;> omega

def digits (xs : List Int) := ∀ d ∈ xs, 0 ≤ d ∧ d ≤ 9

def mathematical (n : Int) : List Int → Int
  | [] => n
  | d :: ds => mathematical (n * 10 - d) ds

def accumulate (positive : Bool) (n : Int) : List Int → Option Int
  | [] => some n
  | d :: ds => (digitStep positive n d).bind (fun next => accumulate positive next ds)

private theorem decreasing (xs : List Int) (good : digits xs) (n : Int) (sign : n ≤ 0) :
    mathematical n xs ≤ n := by
  induction xs generalizing n with
  | nil => exact Int.le_refl _
  | cons d ds ih =>
    rw [digits, List.forall_mem_cons] at good
    exact Int.le_trans (ih good.2 _ (by omega)) (by omega)

/-- Overflow cannot disappear at a later digit. Hence checking each
prefix admits exactly the representable final mathematical values. -/
theorem accumulate_exact (positive : Bool) (xs : List Int) (n out : Int)
    (sign : n ≤ 0) (bound : floorLimit positive ≤ n) :
    accumulate positive n xs = some out ↔
      digits xs ∧ out = mathematical n xs ∧ floorLimit positive ≤ out := by
  induction xs generalizing n with
  | nil => simp [accumulate, mathematical, digits]; grind
  | cons d ds ih =>
    rw [accumulate, Option.bind_eq_some_iff, mathematical]
    constructor
    · rintro ⟨next, step, done⟩
      obtain ⟨lo, hi, rfl, limit⟩ := (digit_exact _ _ _ _ sign).mp step
      obtain ⟨tail, eq, fits⟩ := (ih _ (by omega) limit).mp done
      exact ⟨List.forall_mem_cons.mpr ⟨⟨lo, hi⟩, tail⟩, eq, fits⟩
    · rintro ⟨all, rfl, fits⟩
      rw [digits, List.forall_mem_cons] at all
      have neg : n * 10 - d ≤ 0 := by omega
      have limit := Int.le_trans fits (decreasing ds all.2 _ neg)
      exact ⟨_, (digit_exact _ _ _ _ sign).mpr ⟨all.1.1, all.1.2, rfl, limit⟩,
        (ih _ neg limit).mpr ⟨all.2, rfl, fits⟩⟩

def stateWhole (test : Int → Bool) (positive : Bool) (xs : List Int) :=
  !xs.isEmpty && (accumulate positive 0 xs).any (fun n => test (if positive then -n else n))

theorem whole_exact (test : Int → Bool) (positive : Bool) (xs : List Int) :
    let value := if positive then -(mathematical 0 xs) else mathematical 0 xs
    stateWhole test positive xs = true ↔
      xs ≠ [] ∧ digits xs ∧ -(2^63) ≤ value ∧ value < 2^63 ∧ test value = true := by
  have bound : floorLimit positive ≤ 0 := by cases positive <;> decide
  simp only [stateWhole, Bool.and_eq_true, Option.any_eq_true,
    accumulate_exact positive xs 0 _ (Int.le_refl _) bound]
  have sign := decreasing xs
  have notEmpty : (!xs.isEmpty) = true ↔ xs ≠ [] := by cases xs <;> simp
  rw [notEmpty]
  cases positive <;> simp only [floorLimit, Bool.false_eq_true, ↓reduceIte] <;> grind

def textDigits (s : String) := s.toList.map fun ch => (ch.toNat : Int) - 48

/-- Integer widening changes the receiving field only. stateValue
continues to use the source representation when rendering it. -/
def fieldFits (c : Catalog) (source required : Domain) (v : Value) : Bool :=
  match source, required, v with
  | .integer _, .integer ty, .integer n => c.numeric ty n
  | .number, .integer ty, .number positive s => stateWhole (c.numeric ty) positive (textDigits s)
  | .integer _, .number, .integer _ => true
  | .choice _, .choice _, _ => accepts c required v
  | _, _, _ => source == required

def bind (c : Context) (s : State) (a : Link) (field : Domain) :=
  (localValue c s a).filter (fieldFits c.catalog (c.declaration a.id).domain field)

variable {c : Context} {s : State} {a : Link} {v : Value} {field : Domain}

theorem local_exact : localValue c s a = some v ↔
    let d := c.declaration a.id
    Project.Raw a.raw ∧ 364 < a.id ∧ d.file = c.file ∧ d.top ∧ d.kind = -3 ∧
    Project.Probe.lookup c.table (Project.key c.file a.raw) = some a.id ∧
    a.id < 8192 ∧
    s a.id = some v ∧ accepts c.catalog d.domain v := by
  simp only [localValue, Project.Raw, Project.own_exact]
  split <;> simp [Option.filter_eq_some_iff] <;> grind

theorem binding_exact : bind c s a field = some v ↔
    localValue c s a = some v ∧ fieldFits c.catalog (c.declaration a.id).domain field v := by
  simp [bind, Option.filter_eq_some_iff]

theorem blocked (c : Context) (s : State) (a : Link) (field : Domain)
    (bad : (c.declaration a.id).file ≠ c.file ∨ (c.declaration a.id).top = false ∨
      (c.declaration a.id).kind ≠ -3 ∨ s a.id = none ∨
      ∃ selector, 10000000 ≤ selector ∧
        Project.Probe.lookup c.table (Project.key c.file a.raw) = some selector) :
    bind c s a field = none := by
  cases h : bind c s a field with
  | none => rfl
  | some data =>
    have valid := local_exact.mp (binding_exact.mp h).1
    grind

theorem crossing {payload : Nat → Option Int}
    (ok : bind c (initialized c payload) a field = some v) :
    ∃ n, payload a.id = some n ∧ decode c.catalog (c.declaration a.id).domain n = some v ∧
      accepts c.catalog (c.declaration a.id).domain v ∧
      fieldFits c.catalog (c.declaration a.id).domain field v := by
  obtain ⟨own, fits⟩ := binding_exact.mp ok
  obtain ⟨_, _, _, _, _, _, _, value, prior⟩ := local_exact.mp own
  obtain ⟨n, supplied, decoded⟩ := Option.bind_eq_some_iff.mp value
  exact ⟨n, supplied, decoded, prior, fits⟩

def display : Value → String
  | .integer n => toString n
  | .number positive s => if positive then s else "-" ++ s
  | .text t => t
  | .truth b => if b then "true" else "false"
  | .member _ _ spelling => spelling

theorem numeric_render {payload : Nat → Option Int} {ty : Nat}
    (numeric : (c.declaration a.id).domain = .integer ty)
    (ok : bind c (initialized c payload) a field = some v) :
    ∃ n, payload a.id = some n ∧ -(2^63) ≤ n ∧ n < 2^63 ∧
      v = .integer n ∧ display v = toString n ∧
      (field = .number ∨ ∃ expected, field = .integer expected ∧ c.catalog.numeric expected n) := by
  obtain ⟨n, value, raw, checked, fit⟩ := crossing ok
  rw [numeric, decode, Option.some.injEq] at raw
  subst v
  rw [numeric] at checked fit
  have valid := (Bool.and_eq_true _ _).mp checked
  obtain ⟨lo, hi⟩ := of_decide_eq_true valid.1
  refine ⟨n, value, lo, hi, rfl, rfl, ?_⟩
  unfold fieldFits at fit
  cases field <;> simp_all

/-- No fractional spelling or out-of-domain integral value may narrow. -/
theorem narrowing (ty : Nat) (positive : Bool) (spelling : String)
    (source : (c.declaration a.id).domain = .number) :
    let xs := textDigits spelling
    let n := if positive then -(mathematical 0 xs) else mathematical 0 xs
    bind c s a (.integer ty) = some (.number positive spelling) ↔
      localValue c s a = some (.number positive spelling) ∧
      xs ≠ [] ∧ digits xs ∧ -(2^63) ≤ n ∧ n < 2^63 ∧ c.catalog.numeric ty n = true := by
  rw [binding_exact, source]
  exact and_congr_right fun _ => whole_exact (c.catalog.numeric ty) positive (textDigits spelling)

theorem bound_choice {given wanted : Subsets.Domain}
    (source : (c.declaration a.id).domain = .choice given)
    (ok : bind c s a (.choice wanted) = some v) :
    given.owner = wanted.owner ∧ ∃ i, Subsets.Member given i ∧ Subsets.Member wanted i ∧
      c.catalog.label given.owner i = some (display v) := by
  obtain ⟨here, fits⟩ := binding_exact.mp ok
  obtain ⟨_, _, _, _, _, _, _, _, checked⟩ := local_exact.mp here
  rw [source] at fits checked
  obtain ⟨owner, i, _, rfl, left, right, name⟩ := same_family (b := wanted) checked fits
  exact ⟨owner, i, left, right, name⟩

/-- Link the parent's checked Text by field name, but take the labels
from the child's own finite type. Titles are already decoded. -/
structure Flag where
  domain : Subsets.Domain
  onIndex : Nat
  offIndex : Nat

def Flag.value (f : Flag) (b : Bool) :=
  if b then Value.member f.domain.owner f.onIndex "on"
  else Value.member f.domain.owner f.offIndex "off"

def childFlag (c : Context) (s : State) (f : Flag) (name : Nat) (title : String)
    (explicit : Option Value) (parent : Option (Nat × Link)) : Option Value := do
  let candidate ← match explicit with
    | some d => some d
    | none => do
      let (key, link) ← parent
      guard (key = name)
      let .text current ← bind c s link .text | none
      pure (f.value (title == current))
  if accepts c.catalog (.choice f.domain) candidate then some candidate else none

theorem explicit_first (c : Context) (s : State) (f : Flag) (name : Nat) (title : String)
    (value : Value) (parent : Option (Nat × Link)) :
    childFlag c s f name title (some value) parent =
      if accepts c.catalog (.choice f.domain) value then some value else none := by
  simp [childFlag]

theorem inherited (f : Flag) (name : Nat) (title text : String)
    (checked : ∀ b, accepts c.catalog (.choice f.domain) (f.value b) = true)
    (parent : bind c s a .text = some (.text text)) :
    let chosen := childFlag c s f name title none (some (name, a))
    (chosen = some (f.value true) ↔ title = text) ∧
    (chosen = some (f.value false) ↔ title ≠ text) := by
  have selected : childFlag c s f name title none (some (name, a)) =
      some (f.value (title == text)) := by simp [childFlag, guard, parent, checked]
  simp only [selected]
  by_cases eq : title = text <;> simp [eq, Flag.value]

theorem unrelated_field (c : Context) (s : State) (f : Flag) (name key : Nat)
    (title : String) (a : Link) (different : key ≠ name) :
    childFlag c s f name title none (some (key, a)) = none := by
  simp [childFlag, guard, different]

/-- A resolved event line. Every reader sees only checked states.
An implicit write from a bound control uses the same list as a block. -/
structure Action where
  target : Link
  rhs : Snapshot → Option Value

def destination (a : Action) := a.target.id
def allowed (c : Context) (s : State) (a : Action) :=
  (localValue c s a.target).isSome &&
    (a.rhs (localValue c s)).any (accepts c.catalog (c.declaration (destination a)).domain)

def enabled (c : Context) (s : State) (ty key : Nat) (actions : List Action) :=
  c.eventField ty key && decide (actions.map destination).Nodup && actions.all (allowed c s)

/-- Only the output state changes during application. Each right
side sees the same input, even when it mentions another target. -/
def applyAll (before : Snapshot) (old : State) : List Action → State
  | [] => old
  | a :: rest => fun id =>
    if id = destination a then a.rhs before else applyAll before old rest id

def press (c : Context) (s : State) (ty key : Nat) (actions : List Action) : Option State :=
  if enabled c s ty key actions then some (applyAll (localValue c s) s actions) else none

variable {ty key : Nat} {actions : List Action} {out : State}

theorem accepted (ok : press c s ty key actions = some out) :
    c.eventField ty key = true ∧ (actions.map destination).Nodup ∧
    (∀ line ∈ actions, allowed c s line = true) ∧ out = applyAll (localValue c s) s actions := by
  unfold press at ok
  split at ok
  · rename_i checked
    simp only [enabled, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at checked
    exact ⟨checked.1.1, checked.1.2, checked.2, (Option.some.inj ok).symm⟩
  · contradiction

theorem rejected (c : Context) (s : State) (ty key : Nat) (actions : List Action) :
    press c s ty key actions = none ↔ c.eventField ty key = false ∨
      ¬ (actions.map destination).Nodup ∨ ∃ line ∈ actions, allowed c s line = false := by
  simp [press, enabled, List.all_eq_true]
  grind

theorem duplicate (c : Context) (s : State) (ty key : Nat) (a b : Action)
    (before between after : List Action) (same : destination a = destination b) :
    press c s ty key (before ++ a :: between ++ b :: after) = none := by
  apply (rejected ..).mpr
  right; left
  rw [List.append_assoc, List.map_append]
  intro bad
  have later := (List.nodup_append.mp bad).2.1
  simp [List.nodup_cons, same] at later

theorem applied (before : Snapshot) (s : State)
    (distinct : (actions.map destination).Nodup) (a : Action) (present : a ∈ actions) :
    applyAll before s actions (destination a) = a.rhs before := by
  induction actions with
  | nil => contradiction
  | cons b rest ih =>
    rw [List.map_cons, List.nodup_cons] at distinct
    simp only [applyAll]
    rcases List.mem_cons.mp present with rfl | mem
    · rw [if_pos rfl]
    · have ne : destination a ≠ destination b :=
        fun eq => distinct.1 (List.mem_map.mpr ⟨a, mem, eq⟩)
      rw [if_neg ne]
      exact ih distinct.2 mem

theorem untouched (before : Snapshot) (s : State) (id : Nat)
    (other : id ∉ actions.map destination) : applyAll before s actions id = s id := by
  induction actions with
  | nil => rfl
  | cons a rest ih =>
    simp only [List.map_cons, List.mem_cons, not_or] at other
    simp only [applyAll, if_neg other.1, ih other.2]

/-- A temporary records its destination together with the result
of reading the original store. The second pass is a sequence of
ordinary writes in source order, with no more expression evaluation. -/
def capture (before : Snapshot) (actions : List Action) :=
  actions.map (fun a => (destination a, a.rhs before))

def storeTemps (s : State) : List (Nat × Option Value) → State
  | [] => s
  | (key, value) :: rest =>
    storeTemps (fun i => if i = key then value else s i) rest

theorem staged (before : Snapshot) (s : State)
    (distinct : (actions.map destination).Nodup) :
    storeTemps s (capture before actions) = applyAll before s actions := by
  induction actions generalizing s with
  | nil => rfl
  | cons a rest ih =>
    rw [List.map_cons, List.nodup_cons] at distinct
    let next : State := fun i => if i = destination a then a.rhs before else s i
    change storeTemps next (capture before rest) = _
    rw [ih next distinct.2]
    funext i
    by_cases same : i = destination a
    · subst i
      rw [untouched before next _ distinct.1]
      simp [next, applyAll]
    · simp only [applyAll, if_neg same]
      by_cases present : i ∈ rest.map destination
      · obtain ⟨b, inside, rfl⟩ := List.mem_map.mp present
        rw [applied before next distinct.2 b inside, applied before s distinct.2 b inside]
      · rw [untouched before next _ present, untouched before s _ present]
        simp [next, same]

theorem native_update (ok : press c s ty key actions = some out) :
    let temps := capture (localValue c s) actions
    temps.length = actions.length ∧
    (∀ entry ∈ temps, entry.2.isSome = true) ∧ storeTemps s temps = out := by
  obtain ⟨_, distinct, valid, eq⟩ := accepted ok
  refine ⟨by simp [capture], ?_, (staged _ _ distinct).trans eq.symm⟩
  intro entry member
  obtain ⟨a, inside, rfl⟩ := List.mem_map.mp member
  have typed := valid a inside
  simp only [allowed, Bool.and_eq_true, Option.any_eq_true] at typed
  obtain ⟨value, read, _⟩ := typed.2
  simp [read]

theorem snapshot (ok : press c s ty key actions = some out)
    (a : Action) (present : a ∈ actions) :
    ∃ old new, localValue c s a.target = some old ∧
      a.rhs (localValue c s) = some new ∧ out (destination a) = some new ∧
      accepts c.catalog (c.declaration (destination a)).domain new = true ∧
      localValue c out a.target = some new := by
  obtain ⟨_, distinct, safe, committed⟩ := accepted ok
  have valid := safe a present
  simp only [allowed, Bool.and_eq_true, Option.isSome_iff_exists, Option.any_eq_true] at valid
  obtain ⟨⟨old, source⟩, new, read, typed⟩ := valid
  have written : out (destination a) = some new := by
    rw [committed, applied _ _ distinct a present, read]
  refine ⟨old, new, source, read, written, typed, local_exact.mpr ?_⟩
  obtain ⟨raw, id, file, top, kind, slot, small, _⟩ := local_exact.mp source
  exact ⟨raw, id, file, top, kind, slot, small, written, typed⟩

/-- Even read/write overlap between two lines does not affect order.
All checks and evaluations use the input state. Reordering an invalid
event also preserves failure. -/
theorem order_independent (c : Context) (s : State) (ty key : Nat)
    {left right : List Action} (same : left.Perm right) :
    press c s ty key left = press c s ty key right := by
  have ids := same.map destination
  have valid : enabled c s ty key left = enabled c s ty key right := by
    apply Bool.eq_iff_iff.mpr
    simp only [enabled, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
      ids.nodup_iff, same.mem_iff]
  unfold press
  rw [valid]
  split
  · rename_i passed
    simp only [enabled, Bool.and_eq_true, decide_eq_true_eq] at passed
    have unique := passed.1.2
    apply congrArg some
    funext id
    by_cases present : id ∈ left.map destination
    · obtain ⟨line, member, rfl⟩ := List.mem_map.mp present
      rw [applied _ _ (ids.nodup_iff.mpr unique) line member,
        applied _ _ unique line (same.mem_iff.mp member)]
    · rw [untouched _ _ id present, untouched _ _ id (mt ids.mem_iff.mpr present)]
  · rfl

theorem only_targets (ok : press c s ty key actions = some out) (id : Nat)
    (changed : out id ≠ s id) :
    ∃ line ∈ actions, destination line = id ∧
      (c.declaration id).file = c.file ∧ (c.declaration id).top ∧
      (c.declaration id).kind = -3 ∧ (s id).isSome := by
  by_cases present : id ∈ actions.map destination
  · obtain ⟨line, member, rfl⟩ := List.mem_map.mp present
    obtain ⟨old, _, read, _⟩ := snapshot ok line member
    obtain ⟨_, _, owner, top, kind, _, _, value, _⟩ := local_exact.mp read
    exact ⟨line, member, rfl, owner, top, kind, Option.isSome_iff_exists.mpr ⟨old, value⟩⟩
  · rw [(accepted ok).2.2.2, untouched _ _ _ present] at changed
    contradiction

#guard stateWhole (fun n => n == -(2^63)) false (textDigits "9223372036854775808")
#guard stateWhole (fun n => n == 2^63 - 1) true (textDigits "9223372036854775807")
#guard !stateWhole (fun _ => true) true (textDigits "9223372036854775808")
#guard !stateWhole (fun _ => true) false (textDigits "9223372036854775809")
#guard !stateWhole (fun _ => true) true (textDigits "1.0")
#guard !stateWhole (fun n => n < 10) true (textDigits "10")

end Axiom.Native.FileState
