import Axiom.NativeQueue

/-!
# Visibility in the workspace declaration index

This models the workspace branch of moduleBinding in `compiler/modules.ax`
and valueLookup/valuePath in `compiler/values-index.ax`. A completed index
supplies the entries of each scope and its finite parent chain. Aliases
have their local spelling and their original source name. A file key is
the canonical key of the designated row. The model assumes those links,
names and markers have been decoded correctly. It does not parse imports
or prove the construction of the linked index in memory.
-/

namespace Axiom.Native.Imports
open Queue

abbrev Name := Bytes

inductive Binding where
  | declared (record : Nat)
  | imported (target : Key) (wanted : Option Name)
  | document
  deriving DecidableEq

structure Entry where
  name : Name
  binding : Binding

/-- Only named entries participate. Nameless uses and root records
are not siblings considered by the name search. -/
abbrev Siblings := List Entry

inductive FileState where
  | indexed (root : Nat)
  | draft | missing | document | queued

structure Index where
  members : Nat → Siblings
  state : Key → FileState

inductive Ref where
  | value (record : Nat)
  | space (root : Nat)
  deriving DecidableEq

inductive Choice where
  | absent
  | single (binding : Binding)
  | ambiguous
  deriving DecidableEq

/-- Stop as soon as a second match is found, even an identical alias. -/
def scan (name : Name) (found : Option Binding) : Siblings → Choice
  | [] => match found with
    | none => .absent
    | some b => .single b
  | e :: rest =>
    if e.name = name then
      match found with
      | some _ => .ambiguous
      | none => scan name (some e.binding) rest
    else scan name found rest

def candidates (name : Name) (members : Siblings) :=
  (members.filter (fun e => e.name == name)).map Entry.binding

def classify : List Binding → Choice
  | [] => .absent
  | [b] => .single b
  | _ :: _ :: _ => .ambiguous

theorem scan_exact (name : Name) (found : Option Binding) (members : Siblings) :
    scan name found members = classify (found.toList ++ candidates name members) := by
  induction members generalizing found with
  | nil => cases found <;> rfl
  | cons e rest ih =>
    by_cases same : e.name = name
    · cases found <;> simp [scan, same, ih, candidates, classify]
    · simp [scan, same, ih, candidates]

def direct (index : Index) (scope : Nat) (name : Name) : Option Nat :=
  match scan name none (index.members scope) with
  | .single (.declared r) => some r
  | _ => none

def link (index : Index) : Binding → Option Ref
  | .declared r => some (.value r)
  | .document => none
  | .imported key source =>
    match index.state key with
    | .indexed root =>
      match source with
      | none => some (.space root)
      | some name => (direct index root name).map Ref.value
    | _ => none

/-- Only the first name may ascend. A local ambiguity, failed import
or opaque document cannot cause a fallback to the outer scope. -/
def lookup (index : Index) (name : Name) : List Nat → Option Ref
  | [] => none
  | scope :: rest =>
    match scan name none (index.members scope) with
    | .absent => lookup index name rest
    | .ambiguous => none
    | .single b => link index b

def Ref.scope : Ref → Nat
  | .value r => r
  | .space root => root

def qualified (index : Index) (base : Ref) : List Name → Option Nat
  | [] => match base with
    | .value r => some r
    | .space _ => none
  | field :: rest =>
    (direct index base.scope field).bind (fun r => qualified index (.value r) rest)

def resolve (index : Index) (parents : List Nat) (name : Name) (tail : List Name) :=
  (lookup index name parents).bind (fun base => qualified index base tail)

variable {index : Index} {scope root r : Nat} {name alias : Name}
  {key : Key} {target : Ref} {parents : List Nat}

theorem direct_exact (index : Index) (scope : Nat) (name : Name) (r : Nat) :
    direct index scope name = some r ↔
    candidates name (index.members scope) = [.declared r] := by
  rw [direct, scan_exact]
  simp only [Option.toList_none, List.nil_append]
  cases candidates name (index.members scope) with
  | nil => simp [classify]
  | cons b tail => cases tail <;> cases b <;> simp [classify]

/-- A boundary lookup can never expose an import in the target scope,
even when an ordinary declaration collides with the imported spelling. -/
theorem no_reexport {source : Option Name}
    (imported : Binding.imported key source ∈ candidates name (index.members scope)) :
    direct index scope name = none := by
  cases hit : direct index scope name with
  | none => rfl
  | some record =>
    rw [(direct_exact _ _ _ _).mp hit] at imported
    simp at imported

theorem no_parent_fallback (index : Index) (scope : Nat) (name : Name)
    (absent : candidates name (index.members scope) = []) :
    direct index scope name = none := by
  simp [direct, scan_exact, absent, classify]

theorem lexical_parent (absent : candidates name (index.members scope) = []) :
    lookup index name (scope :: parents) = lookup index name parents := by
  simp [lookup, scan_exact, absent, classify]

theorem ambiguous {a b : Binding} {more : List Binding}
    (duplicate : candidates name (index.members scope) = a :: b :: more) :
    lookup index name (scope :: parents) = none ∧ direct index scope name = none := by
  simp [lookup, direct, scan_exact, duplicate, classify]

theorem shadowing {b : Binding} (unique : candidates name (index.members scope) = [b]) :
    lookup index name (scope :: parents) = link index b := by
  simp [lookup, scan_exact, unique, classify]

/-- Missing, draft, opaque and still-queued sources contribute no
Axiom declarations. A document marker is also never a value. -/
theorem unavailable (blocked : ∀ root, index.state key ≠ .indexed root)
    (source : Option Name) :
    link index (.imported key source) = none ∧ link index .document = none := by
  cases state : index.state key with
  | indexed row => exact False.elim (blocked row state)
  | draft | missing | document | queued => simp [link, state]

theorem named_alias (binding : candidates alias (index.members scope) =
      [.imported key (some name)]) (ready : index.state key = .indexed root) :
    lookup index alias (scope :: parents) = some (.value r) ↔
    candidates name (index.members root) = [.declared r] := by
  rw [shadowing binding]
  simp [link, ready, direct_exact]

theorem namespace_alias (binding : candidates alias (index.members scope) =
      [.imported key none]) (ready : index.state key = .indexed root) :
    resolve index (scope :: parents) alias [] = none ∧
    ∀ field r, resolve index (scope :: parents) alias [field] = some r ↔
      candidates field (index.members root) = [.declared r] := by
  simp [resolve, shadowing binding, link, ready, qualified, Ref.scope, direct_exact]

theorem imported_alias_hidden {other : Key} {source : Option Name}
    (binding : candidates alias (index.members scope) = [.imported key (some name)])
    (ready : index.state key = .indexed root)
    (indirect : Binding.imported other source ∈ candidates name (index.members root)) :
    lookup index alias (scope :: parents) = none := by
  rw [shadowing binding]
  simp [link, ready, no_reexport indirect]

/-- A successful first name comes from the first scope containing a
match. Every earlier (more local) scope had no matching sibling. -/
theorem nearest (ok : lookup index name parents = some target) :
    ∃ skipped scope rest binding,
      parents = skipped ++ scope :: rest ∧
      (∀ s ∈ skipped, candidates name (index.members s) = []) ∧
      candidates name (index.members scope) = [binding] ∧ link index binding = some target := by
  induction parents with
  | nil => contradiction
  | cons scope tail ih =>
    cases hits : candidates name (index.members scope) with
    | nil =>
      rw [lexical_parent hits] at ok
      obtain ⟨missing, parent, rest, b, rfl, empty, chosen, result⟩ := ih ok
      exact ⟨scope :: missing, parent, rest, b, rfl, by simp [hits]; exact empty, chosen, result⟩
    | cons b rest =>
      cases rest with
      | nil =>
        rw [shadowing hits] at ok
        exact ⟨[], scope, tail, b, rfl, by simp, hits, ok⟩
      | cons b' more =>
        rw [(ambiguous hits).1] at ok
        contradiction

/-- Adding unrelated files or siblings cannot change lookup. For an
alias the only additional dependency is the exact target row and the
requested name at that file's root. No outer target scope is read. -/
theorem isolated {other : Index}
    (same : ∀ scope ∈ parents,
      candidates name (index.members scope) = candidates name (other.members scope))
    (links : ∀ scope ∈ parents, ∀ k wanted,
      candidates name (index.members scope) = [.imported k wanted] →
      index.state k = other.state k ∧
      ∀ root n, index.state k = .indexed root → wanted = some n →
        candidates n (index.members root) = candidates n (other.members root)) :
    lookup index name parents = lookup other name parents := by
  induction parents with
  | nil => rfl
  | cons scope tail ih =>
    have here := same scope (by simp)
    cases matchesHere : candidates name (index.members scope) with
    | nil =>
      rw [lexical_parent matchesHere, lexical_parent (here.symm.trans matchesHere)]
      exact ih (fun n h => same n (by simp [h])) (fun n h => links n (by simp [h]))
    | cons b rest =>
      cases rest with
      | cons b' more =>
        rw [(ambiguous matchesHere).1, (ambiguous (here.symm.trans matchesHere)).1]
      | nil =>
        rw [shadowing matchesHere, shadowing (here.symm.trans matchesHere)]
        cases b with
        | declared | document => rfl
        | imported k wanted =>
          obtain ⟨state, visible⟩ := links scope (by simp) _ _ matchesHere
          simp only [link, ← state]
          cases status : index.state k with
          | draft | missing | document | queued => rfl
          | indexed root =>
            cases wanted with
            | none => rfl
            | some field =>
              simp [direct, scan_exact, visible root field status rfl]

/-- Every dotted segment traverses a single owned declaration. The
final result has a name, so an unqualified file namespace cannot be
returned as a value. -/
inductive Owned (index : Index) : Ref → List Name → Nat → Prop
  | stop : Owned index (.value record) [] record
  | next (own : candidates field (index.members base.scope) = [.declared child])
      (tail : Owned index (.value child) rest result) : Owned index base (field :: rest) result

theorem qualified_exact (index : Index) (base : Ref) (tail : List Name) (r : Nat) :
    qualified index base tail = some r ↔ Owned index base tail r := by
  constructor
  · intro hit
    induction tail generalizing base with
    | nil =>
      cases base with
      | space => contradiction
      | value record => obtain rfl := Option.some.inj hit; exact .stop
    | cons field rest ih =>
      obtain ⟨child, found, later⟩ := Option.bind_eq_some_iff.mp hit
      exact .next ((direct_exact _ _ _ _).mp found) (ih _ later)
  · intro chain
    induction chain with
    | stop => rfl
    | next own tail ih =>
      rw [qualified, (direct_exact _ _ _ _).mpr own]
      exact ih

theorem resolve_provenance {tail : List Name}
    (ok : resolve index parents name tail = some r) :
    ∃ scope ∈ parents, ∃ binding first,
      candidates name (index.members scope) = [binding] ∧
      link index binding = some first ∧ Owned index first tail r := by
  obtain ⟨first, selected, later⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨before, scope, rest, binding, rfl, _, unique, found⟩ := nearest selected
  exact ⟨scope, by simp, binding, first, unique, found, (qualified_exact _ _ _ _).mp later⟩

/-- workspaceAdd's negative key permits the two field reads in
moduleBinding and cannot be confused with a positive quoted key. -/
theorem row_key (slot : Nat) (live : slot < 1024) :
    let row : Int := 1985200 + slot * 8
    let target := -row
    (-(2^63) < target) ∧ target < 0 ∧
    3 - target = row + 3 ∧ 6 - target = row + 6 ∧
    1985200 ≤ 3 - target ∧ 6 - target < 1993392 := by omega

/-- The eight-word index begins at 2000010. The count limit is from
valueRecord's exclusive upper bound, independent of the queue limit. -/
theorem index_capacity (slot : Nat) (field : Fin 8) :
    let record := 2000010 + slot * 8
    (record + 8 ≤ 2048500 ↔ slot < 6061) ∧
    (record + 8 ≤ 2048500 → 2000010 ≤ record + field.val ∧ record + field.val < 2048500) := by
  omega

/-- After the first pass over a validated import, each leaf has a
key and a list of names. A rejected leaf invalidates the entire group.
This models the all-or-nothing validation decision in workspace-imports,
assuming the two passes agree. It does not model allocation failures. -/
structure Leaf where
  key : Key
  members : Siblings

def publish (isRoot : Bool) (checked : List (Option Leaf)) : List Leaf :=
  if isRoot && checked.all Option.isSome then checked.filterMap id else []

theorem malformed_group (isRoot : Bool) (before after : List (Option Leaf)) :
    publish isRoot (before ++ none :: after) = [] := by simp [publish]

theorem nested_import (checked : List (Option Leaf)) :
    publish false checked = [] := by simp [publish]

theorem complete_group (leaves : List Leaf) :
    publish true (leaves.map some) = leaves := by
  simp [publish, List.all_eq_true]

/- The cycle, conflicting name and namespace patterns from test-workspace.sh.
The origins are decoded row keys. Record IDs are abstracted to small naturals. -/
private def ascii (s : String) : Bytes := s.toList.map (fun c => BitVec.ofNat 8 c.toNat)
private def fileA : Key := ⟨false, ascii "a.ax"⟩
private def fileB : Key := ⟨false, ascii "b.ax"⟩
private def types : Key := ⟨false, ascii "ui/types.ax"⟩
private def own (name : String) (r : Nat) : Entry := ⟨ascii name, .declared r⟩
private def fromFile (key : Key) (source label : String) : Entry :=
  ⟨ascii label, .imported key (some (ascii source))⟩

private def sample : Index where
  state := fun k =>
    if k = fileA then .indexed 1
    else if k = fileB then .indexed 2
    else if k = types then .indexed 7
    else .missing
  members
    | 1 => [own "A" 11, fromFile fileB "B" "B"]
    | 2 => [own "B" 22, fromFile fileA "A" "A"]
    | 3 => [fromFile fileA "B" "B", ⟨ascii "ViaA", .imported fileA none⟩]
    | 4 => [own "A" 44, fromFile fileA "A" "A"]
    | 5 => [fromFile types "Even" "Count", ⟨ascii "P", .imported types none⟩]
    | 6 => [own "Count" 66]
    | 7 => [own "Tone" 70, own "Even" 71]
    | 8 => [fromFile ⟨true, types.path⟩ "Even" "Count"]
    | 9 => [⟨ascii "Guide", .document⟩]
    | _ => []

example : resolve sample [1] (ascii "B") [] = some 22 := by decide
example : resolve sample [2] (ascii "A") [] = some 11 := by decide
example : resolve sample [3] (ascii "B") [] = none := by decide
example : resolve sample [3] (ascii "ViaA") [ascii "B"] = none := by decide
example : resolve sample [3] (ascii "ViaA") [ascii "A"] = some 11 := by decide
example : resolve sample [4, 1] (ascii "A") [] = none := by decide
example : resolve sample [5] (ascii "P") [] = none := by decide
example : resolve sample [5] (ascii "P") [ascii "Even"] = some 71 := by decide
example : resolve sample [5] (ascii "Count") [] = some 71 := by decide
example : resolve sample [5] (ascii "Even") [] = none := by decide
example : resolve sample [6, 5] (ascii "Count") [] = some 66 := by decide
example : resolve sample [8, 5] (ascii "Count") [] = none := by decide
example : resolve sample [9] (ascii "Guide") [] = none := by decide

end Axiom.Native.Imports
