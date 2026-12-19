import Axiom.NativeTagged
import Axiom.NativeLifetime
import Axiom.NativeProjectNames

/-!
# Language names and literal tags

This models the -14 descriptor scan over resolved signature entries,
the constant and runtime type checks, and widening to Snippet. It assumes
valid tag spellings, exact source-byte comparison, unique shared IDs,
and a JSON syntax check on every json-tagged body. It makes no claim
about the syntax or safety of the text itself.
-/

namespace Axiom.Native.Languages

open Tagged

inductive Domain where
  | snippet
  | checkedJson
  | named (tag : Bytes)
  deriving DecidableEq

def fits (given required : Domain) : Bool :=
  decide (given = required ∨ required = .snippet ∨
    (given = .checkedJson ∧ required = .named json))

def accepts (tag : Bytes) : Domain → Bool
  | .snippet => true
  | .checkedJson => tag == json
  | .named name => tag == [] || tag == name

theorem widening_safe (given required : Domain) (tag : Bytes)
    (present : accepts tag given) (allowed : fits given required) :
    accepts tag required := by
  simp only [fits, decide_eq_true_eq] at allowed
  rcases allowed with rfl | rfl | ⟨rfl, rfl⟩
  · exact present
  · rfl
  · simp [accepts] at present
    simp [accepts, present]

theorem narrow_constant (tag name : Bytes) (known : tag ≠ []) :
    accepts tag (.named name) ↔ tag = name := by simp [accepts, known]

theorem plain (name : Bytes) :
    accepts [] (.named name) ∧ ¬accepts [] .checkedJson := by
  simp [accepts, json]

theorem json_only :
    fits .checkedJson (.named json) ∧ ¬fits (.named json) .checkedJson ∧
    ¬fits .snippet .checkedJson ∧ ¬fits .snippet (.named json) := by decide

theorem tag_unique (tag a b : Bytes) (known : tag ≠ [])
    (x : accepts tag (.named a)) (y : accepts tag (.named b)) : a = b := by
  rw [← (narrow_constant tag a known).mp x, ← (narrow_constant tag b known).mp y]

theorem same_identity (e : Entry) (given required : Domain)
    (live : accepts e.literal.tag given) (ok : fits given required) :
    accepts e.literal.tag required ∧ pass 363 e = some e.word :=
  ⟨widening_safe _ _ _ live ok, (widening e).2.1⟩

theorem scalar_descriptor (id : Int) (low : 364 ≤ id) (high : id < 8192) :
    Lifetime.reclaim ⟨id, -14, 0, 0⟩ = true := by simp [Lifetime.reclaim]; omega

/-- Positions 364 through high, in order. A word owned by a spelling,
another declaration or a literal has no language descriptor. -/
abbrev Rows := List (Option Bytes)

def findTag (name : Bytes) (rows : Rows) : Nat :=
  364 + rows.idxOf (some name)

def internTag (name : Bytes) (rows : Rows) : Option (Nat × Rows) :=
  let id := findTag name rows
  if id ≥ 8192 then none
  else if id < 364 + rows.length then some (id, rows)
  else some (id, rows ++ [some name])

theorem search_bound (rows : Rows) (tag : Bytes) :
    364 ≤ findTag tag rows ∧ findTag tag rows ≤ 364 + rows.length := by
  have := List.idxOf_le_length (a := some tag) (l := rows)
  unfold findTag
  omega

private theorem at_index (rows : Rows) (tag : Bytes) (existing : some tag ∈ rows) :
    rows[rows.idxOf (some tag)]? = some (some tag) := by
  induction rows with
  | nil => contradiction
  | cons x xs ih =>
    by_cases same : x = some tag
    · subst x; simp
    · have inTail : some tag ∈ xs := by simpa [Ne.symm same] using existing
      have miss : (x == some tag) = false := by simp [same]
      rw [List.idxOf_cons, miss]
      exact ih inTail

theorem found (rows : Rows) (tag : Bytes) (existing : some tag ∈ rows) :
    findTag tag rows < 364 + rows.length ∧
      rows[findTag tag rows - 364]? = some (some tag) := by
  have lt := List.idxOf_lt_length_iff.mpr existing
  simp only [findTag, Nat.add_sub_cancel_left]
  exact ⟨Nat.add_lt_add_left lt _, at_index rows tag existing⟩

theorem reuse (rows : Rows) (capacity : 364 + rows.length ≤ 8192) (tag : Bytes)
    (existing : some tag ∈ rows) :
    internTag tag rows = some (findTag tag rows, rows) := by
  have lt := (found rows tag existing).1
  exact (if_neg (show ¬findTag tag rows ≥ 8192 by omega)).trans (if_pos lt)

theorem fresh (rows : Rows) (tag : Bytes) (missing : some tag ∉ rows) :
    findTag tag rows = 364 + rows.length ∧
    internTag tag rows = if 364 + rows.length ≥ 8192 then none
      else some (364 + rows.length, rows ++ [some tag]) := by
  simp [internTag, findTag, List.idxOf_eq_length missing]

theorem identity (rows : Rows) (a b : Bytes) (first : some a ∈ rows) (second : some b ∈ rows) :
    findTag a rows = findTag b rows ↔ a = b := by
  constructor
  · intro ids
    have left := (found rows a first).2
    rw [ids, (found rows b second).2] at left
    exact (Option.some.inj (Option.some.inj left)).symm
  · intro h
    rw [h]

theorem descriptor_bound (rows : Rows) (tag : Bytes) (id : Nat) (next : Rows)
    (ok : internTag tag rows = some (id, next)) :
    364 ≤ id ∧ id < 8192 ∧ base id + 11 < 348304 := by
  have low := (search_bound rows tag).1
  unfold internTag at ok
  simp only at ok
  split at ok
  · contradiction
  · split at ok <;> simp only [Option.some.injEq, Prod.mk.injEq] at ok <;>
      unfold base <;> omega

theorem imports :
    (∀ label, label = 362 ∨ label = 363 → ∀ want, ¬Project.allowed label want) ∧
    Project.allowed 319 (some 319) := by
  constructor
  · intro label h want
    cases want <;> simp [Project.allowed, Project.reserved] <;> omega
  · simp [Project.allowed, Project.reserved]

end Axiom.Native.Languages
