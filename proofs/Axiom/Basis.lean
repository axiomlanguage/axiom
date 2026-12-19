/-!
# The basis: sets and maps

Axiom has sets and maps (docs/sketch/59-sets-and-maps.axiom). A tuple is the
product `(A, B)`; a list `List(A)` is a map from `0..n-1` to `A`
(docs/sketch/64-components.axiom, point 6).

Proved here: a map from `0..n-1` to `A` and a list of `A` are the same
thing, each written as the other and back; and a pair is the product, the
one thing two maps out of a set go through.
-/
namespace Axiom

/-- A list as Axiom says it: a length `n` and a map from `0..n-1`. -/
structure Row (α : Type) where
  length : Nat
  part : Fin length → α

namespace Row

/-- Two rows are one when they are as long and hold the same part at every place. -/
theorem same {a b : Row α} (long : a.length = b.length)
    (parts : ∀ i (ha : i < a.length) (hb : i < b.length), a.part ⟨i, ha⟩ = b.part ⟨i, hb⟩) :
    a = b := by
  cases a with
  | mk n f =>
    cases b with
    | mk m g =>
      simp only at long
      subst long
      congr 1
      funext i
      exact parts i.1 i.2 i.2

/-- The row written out, part after part. -/
def toList (r : Row α) : List α := List.ofFn r.part

/-- A list read as a map from its places. -/
def ofList (l : List α) : Row α := ⟨l.length, fun i => l[i]⟩

theorem length_toList (r : Row α) : r.toList.length = r.length := by
  simp [toList]

/-- Written out and read again, a list is the list it was. -/
theorem toList_ofList (l : List α) : (ofList l).toList = l := by
  apply List.ext_getElem
  · simp [toList, ofList]
  · intro i h₁ h₂
    simp [toList, ofList]

/-- Read from its list, a map from `0..n-1` is the map it was. -/
theorem ofList_toList (r : Row α) : ofList r.toList = r := by
  apply same
  · simp [toList, ofList]
  · intro i ha hb
    simp [toList, ofList]

end Row

/-- A tuple is the product: two maps out of a set go through the pair in one way. -/
theorem pair_is_the_product {A B C : Type} (f : C → A) (g : C → B) (h : C → A × B)
    (first : ∀ c, (h c).1 = f c) (second : ∀ c, (h c).2 = g c) :
    h = fun c => (f c, g c) := by
  funext c
  exact Prod.ext (first c) (second c)

end Axiom
