import Std

/-! Ordered model of caseImage. A row is its source index. The caller
has already checked input coverage and assigned a key to each result.
The remaining list models the set bits in ascending order. -/
namespace Axiom.Native.CaseImage

variable {V : Type} [DecidableEq V]

def different (f : Nat → V) (x : Nat) (xs : List Nat) := xs.filter (fun i => f i != f x)

def fibres (f : Nat → V) : List Nat → List (List Nat)
  | [] => []
  | x :: xs =>
    (x :: xs.filter (fun i => f i == f x)) ::
      fibres f (different f x xs)
termination_by rows => rows.length
decreasing_by
  unfold different
  exact Nat.lt_succ_of_le (List.length_filter_le _ _)

/-- Every row selects exactly one group, containing exactly its inverse
image in source order. An absent row selects no group. -/
theorem lookup (f : Nat → V) (rows : List Nat) (y : Nat) :
    (fibres f rows).filter (fun g => g.contains y) =
      if y ∈ rows then [rows.filter fun i => f i == f y] else [] := by
  induction rows using (measure (fun l : List Nat => l.length)).wf.induction with
  | h rows ih =>
    cases rows with
    | nil => simp [fibres]
    | cons x xs =>
      let rest := xs.filter fun i => f i != f x
      have next := ih rest (Nat.lt_succ_of_le (List.length_filter_le _ _))
      rw [fibres, List.filter_cons, different, next]
      by_cases h : f y = f x
      · simp [rest, h]
      · have diff : y ≠ x := fun e => h (congrArg f e)
        have keep : rest.filter (fun i => f i == f y) = xs.filter (fun i => f i == f y) := by
          unfold rest
          rw [List.filter_filter]
          apply List.filter_congr
          intro z _
          by_cases eq : f z = f y
          · simp [eq, h]
          · simp [eq]
        rw [keep]
        simp [diff, h, Ne.symm h, show y ∈ rest ↔ y ∈ xs by simp [rest, h]]

/-- The checked second table indexes each key at a row carrying that
key. Composing through that index preserves every source occurrence,
including when two intermediate keys have the same final result. -/
theorem composed (rows : List Nat) (via key index : Nat → Nat) (result : Nat → V)
    (checked : ∀ i ∈ rows, key (index (via i)) = via i) (y : Nat) (hy : y ∈ rows) :
    (fibres (fun i => result (key (index (via i)))) rows).filter (fun g => g.contains y) =
      [rows.filter fun i => result (via i) == result (via y)] := by
  rw [lookup, if_pos hy]
  apply congrArg (fun xs => [xs])
  apply List.filter_congr
  intro i hi
  rw [checked i hi, checked y hy]

private theorem recover (x : Nat) (xs : List Nat) (h : x ∈ xs) :
    xs[xs.idxOf x]?.getD 0 = x := by
  induction xs with
  | nil => simp at h
  | cons a xs ih =>
    by_cases eq : a = x
    · simp [eq]
    · have h' : x ∈ xs := by simpa [Ne.symm eq] using h
      have ne : (a == x) = false := by simp [eq]
      simpa [List.idxOf_cons, ne] using ih h'

-- A concrete finite-table specification for the inverse key index.
-- Every requested key occurs in the domain. Reordering that domain
-- never changes the ordered inverse image of a displayed value.
theorem permuted (rows domain keys : List Nat)
    (via : Nat → Nat) (result : Nat → V) (perm : keys.Perm domain)
    (valid : ∀ i ∈ rows, via i ∈ domain) (y : Nat) (hy : y ∈ rows) :
    (fibres (fun i => result (keys[keys.idxOf (via i)]?.getD 0)) rows).filter
        (fun group => group.contains y) =
      [rows.filter fun i => result (via i) == result (via y)] := by
  apply composed rows via (fun j => keys[j]?.getD 0) keys.idxOf result _ y hy
  intro i hi
  have occurs : via i ∈ keys := perm.mem_iff.mpr (valid i hi)
  exact recover (via i) keys occurs

end Axiom.Native.CaseImage
