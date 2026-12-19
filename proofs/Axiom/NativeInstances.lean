import Axiom.NativeImports

/-!
# Nominal instances and constrained fields

This models `valueInstance` and `instanceField` in `compiler/instances.ax`.
Assume a decoded index with globally unique record IDs, the markers at
+2 and +7, and correctly scoped paths. A path is supplied only for a
direct reference, with an optional pointer already stripped. Resolution
uses the declaration index in NativeImports. An open nominal check may
still be handled by the separate scalar checker in `values.ax`.
-/

namespace Axiom.Native.Instances
open Imports

structure PathRef where
  scopes : List Nat
  head : Name
  tail : List Name

def resolveAt (index : Index) (ref : PathRef) :=
  resolve index ref.scopes ref.head ref.tail

structure Book where
  index : Index
  annotation : Nat → Int
  kind : Nat → Int
  plain : Nat → Bool
  typePath : Nat → PathRef

def nominal (b : Book) (id : Nat) : Bool :=
  decide (0 < id ∧ b.kind id = 0 ∧ b.annotation id = -1)

/-- The subject's own declaring scope supplies the type path. A new
local type with the same name cannot change this lookup. -/
def actual (b : Book) (subject : Nat) : Option Nat :=
  if 0 < subject ∧ 0 < b.kind subject then resolveAt b.index (b.typePath subject)
  else none

inductive Verdict where
  | valid | invalid | unresolved
  deriving DecidableEq

def compareIDs (b : Book) : Option Nat → Option Nat → Verdict
  | some required, some given =>
    if nominal b required && nominal b given then
      if required = given then .valid else .invalid
    else .unresolved
  | _, _ => .unresolved

def check (b : Book) (field caller : PathRef) :=
  compareIDs b (resolveAt b.index field) ((resolveAt b.index caller).bind (actual b))

variable {b : Book} {field caller : PathRef} {required subject given : Nat}

theorem identity (need : resolveAt b.index field = some required)
    (value : resolveAt b.index caller = some subject) (model : actual b subject = some given)
    (left : nominal b required) (right : nominal b given) :
    check b field caller = if required = given then .valid else .invalid := by
  simp [check, need, value, model, compareIDs, left, right]

/-- Distinct identities remain distinct even when the spelling and
the complete field lists are identical in the two scopes. -/
theorem different_records (need : resolveAt b.index field = some required)
    (value : resolveAt b.index caller = some subject) (model : actual b subject = some given)
    (left : nominal b required) (right : nominal b given) (distinct : required ≠ given) :
    check b field caller = .invalid := by
  rw [identity need value model left right, if_neg distinct]

theorem unresolved (missing : resolveAt b.index field = none ∨
    resolveAt b.index caller = none ∨
    (∃ id, resolveAt b.index caller = some id ∧ actual b id = none)) :
    check b field caller = .unresolved := by
  rcases missing with absent | absent | ⟨id, selected, absent⟩
  · simp [check, absent, compareIDs]
  · unfold check
    rw [absent]
    cases resolveAt b.index field <;> rfl
  · unfold check
    rw [selected]
    change compareIDs b _ (actual b id) = _
    rw [absent]
    cases resolveAt b.index field <;> rfl

theorem ambiguous_value {scope : Nat} {parents : List Nat} {label : Name}
    {first second : Binding} {rest : List Binding} (tail : List Name)
    (multiple : candidates label (b.index.members scope) = first :: second :: rest) :
    check b field ⟨scope :: parents, label, tail⟩ = .unresolved := by
  apply unresolved
  exact .inr (.inl (by simp [resolveAt, resolve, (ambiguous (parents := parents) multiple).1]))

theorem aliases {field' caller' : PathRef}
    (sameType : resolveAt b.index field = resolveAt b.index field')
    (sameValue : resolveAt b.index caller = resolveAt b.index caller') :
    check b field caller = check b field' caller' := by
  rw [check, check, sameType, sameValue]

/-- A named alias and a namespace-qualified use of that same declaration
give the same answer with any annotation, including one in another file. -/
theorem named_or_qualified {scope root : Nat} {parents : List Nat}
    {alias ns source : Name} {key : Queue.Key}
    (named : candidates alias (b.index.members scope) = [.imported key (some source)])
    (space : candidates ns (b.index.members scope) = [.imported key none])
    (ready : b.index.state key = .indexed root) :
    check b field ⟨scope :: parents, alias, []⟩ =
      check b field ⟨scope :: parents, ns, [source]⟩ := by
  apply aliases rfl
  simp [resolveAt, resolve, shadowing named, shadowing space, link, ready, qualified, Ref.scope]
  cases direct b.index root source <;> rfl

/-- Only declared values with a positive annotation count toward the
closed field list. An opaque spelling cannot justify a mismatch. -/
def eligible (b : Book) (entry : Entry) : Bool :=
  match entry.binding with
  | .declared r => decide (b.kind r = 0 ∧ 0 < b.annotation r)
  | _ => false

def comparable (b : Book) (entry : Entry) : Bool :=
  match entry.binding with
  | .declared r => b.plain r
  | _ => false

def missingField (b : Book) (name : Name) (seen : Bool) : Siblings → Bool
  | [] => seen
  | e :: rest =>
    if eligible b e then
      if comparable b e = false ∨ e.name = name then false
      else missingField b name true rest
    else missingField b name seen rest

theorem missing_exact (b : Book) (name : Name) (seen : Bool) (children : Siblings) :
    missingField b name seen children = true ↔
    (seen = true ∨ ∃ e ∈ children, eligible b e = true) ∧
    ∀ e ∈ children, eligible b e = true → comparable b e = true ∧ e.name ≠ name := by
  induction children generalizing seen with
  | nil => simp [missingField]
  | cons e rest ih =>
    by_cases value : eligible b e = true
    · by_cases opaqueOrSame : comparable b e = false ∨ e.name = name
      · rcases opaqueOrSame with opaqueName | same
        · simp [missingField, value, opaqueName, List.mem_cons]
        · simp [missingField, value, same, List.mem_cons]
      · have plain : comparable b e = true := by
          cases h : comparable b e <;> simp_all
        have other := (not_or.mp opaqueOrSame).2
        simp [missingField, value, plain, other, ih]
    · simp [missingField, value, ih]

inductive FieldResult where
  | typed (id : Nat) | unknown | unresolved
  deriving DecidableEq

def typed (b : Book) (model : Nat) (name : Name) : Option Nat :=
  match direct b.index model name with
  | some r => if 0 < r ∧ 0 < b.annotation r then some r else none
  | none => none

/-- The direct lookup must identify the original parent. Model lookup
and the explicit-annotation shortcut have already happened in valueField. -/
def instanceField (b : Book) (parent model : Nat) (owner : Option Nat)
    (name : Name) (plain : Bool) : FieldResult :=
  if owner ≠ some parent then .unresolved
  else match typed b model name with
    | some r => .typed r
    | none =>
      if nominal b model && plain && missingField b name false (b.index.members model)
      then .unknown else .unresolved

theorem unknown_exact (b : Book) (parent model : Nat) (owner : Option Nat)
    (name : Name) (plain : Bool) :
    instanceField b parent model owner name plain = .unknown ↔
      owner = some parent ∧ typed b model name = none ∧ nominal b model = true ∧ plain = true ∧
      (∃ e ∈ b.index.members model, eligible b e = true) ∧
      ∀ e ∈ b.index.members model, eligible b e = true →
        comparable b e = true ∧ e.name ≠ name := by
  by_cases unique : owner = some parent
  · cases found : typed b model name <;>
      simp [instanceField, unique, found, missing_exact, and_assoc]
    intro _ _
    constructor
    · rintro ⟨e, member, value, others⟩
      exact ⟨⟨e, member, value⟩, others⟩
    · rintro ⟨⟨e, member, value⟩, others⟩
      exact ⟨e, member, value, others⟩
  · simp [instanceField, unique]

theorem ambiguous_field (b : Book) (parent model : Nat) (owner : Option Nat)
    (name : Name) (plain : Bool) (e : Entry)
    (blocked : direct b.index model name = none)
    (present : e ∈ b.index.members model) (value : eligible b e = true)
    (matching : e.name = name) :
    instanceField b parent model owner name plain = .unresolved := by
  have no : missingField b name false (b.index.members model) ≠ true := by
    intro rejected
    exact (((missing_exact _ _ _ _).mp rejected).2 e present value).2 matching
  simp [instanceField, typed, blocked, no]

theorem fieldless (b : Book) (parent model : Nat) (owner : Option Nat)
    (name : Name) (plain : Bool) (empty : ∀ e ∈ b.index.members model, eligible b e = false) :
    instanceField b parent model owner name plain ≠ .unknown := by
  intro rejected
  obtain ⟨_, _, _, _, ⟨e, present, value⟩, _⟩ := (unknown_exact _ _ _ _ _ _).mp rejected
  rw [empty _ present] at value
  contradiction

/- Two Cat records in different scopes, one typed field, and two
ambiguous siblings. -/
private def cat : Name := [67, 97, 116]
private def pet : Name := [112, 101, 116]
private def age : Name := [97, 103, 101]
private def ref (scope : Nat) (n : Name) : PathRef := ⟨[scope], n, []⟩
private def sample : Book where
  index := {
    state := fun _ => .missing
    members
      | 1 => [⟨cat, .declared 10⟩, ⟨pet, .declared 11⟩]
      | 2 => [⟨cat, .declared 20⟩, ⟨pet, .declared 21⟩]
      | 10 => [⟨pet, .declared 12⟩]
      | 3 => [⟨pet, .declared 31⟩, ⟨pet, .declared 32⟩]
      | _ => []
  }
  kind := fun id => if id = 11 ∨ id = 21 ∨ id = 31 ∨ id = 32 then 1 else 0
  annotation := fun id => if id = 10 ∨ id = 20 then -1 else if id = 12 then 1 else 0
  plain := fun _ => true
  typePath := fun id => if id = 11 ∨ id = 31 then ref 1 cat else ref 2 cat

example : check sample (ref 1 cat) (ref 1 pet) = .valid := by decide
example : check sample (ref 1 cat) (ref 2 pet) = .invalid := by decide
example : check sample (ref 1 cat) (ref 3 pet) = .unresolved := by decide
example : instanceField sample 11 10 (some 11) pet true = .typed 12 := by decide
example : instanceField sample 11 10 (some 11) age true = .unknown := by decide
example : instanceField sample 11 10 none age true = .unresolved := by decide
example : instanceField sample 21 20 (some 21) age true = .unresolved := by decide

end Axiom.Native.Instances
