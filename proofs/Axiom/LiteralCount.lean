import Std

/-! Model the literal fragment of patternAccepts and domainSize. Assume
one entry per decoded spelling in the pool and resolved leaf identities.
The pool may also contain unrelated literals. -/
namespace Axiom.Native.LiteralCount

inductive Domain where
  | literal (id : Nat)
  | union (a b : Domain)
  | meet (a b : Domain)
  | diff (a b : Domain)

def accepts : Domain → Nat → Bool
  | .literal n, x => n == x
  | .union a b, x => accepts a x || accepts b x
  | .meet a b, x => accepts a x && accepts b x
  | .diff a b, x => accepts a x && !accepts b x

def registered (pool : List Nat) : Domain → Prop
  | .literal n => n ∈ pool
  | .union a b | .meet a b | .diff a b => registered pool a ∧ registered pool b

theorem candidate (pool : List Nat) (d : Domain) (h : registered pool d)
    (x : Nat) (hit : accepts d x) : x ∈ pool := by
  induction d with
  | literal n => simp [accepts] at hit; exact hit ▸ h
  | union a b left right =>
    simp only [accepts, Bool.or_eq_true] at hit
    exact hit.elim (left h.1) (right h.2)
  | meet a b left _ | diff a b left _ =>
    simp only [accepts, Bool.and_eq_true] at hit
    exact left h.1 hit.1

def size (pool : List Nat) (d : Domain) := (pool.filter (accepts d)).length

theorem exactCount (pool : List Nat) (d : Domain) (h : registered pool d)
    (distinct : pool.Nodup) :
    (pool.filter (accepts d)).Nodup ∧
    ∀ x, x ∈ pool.filter (accepts d) ↔ accepts d x := by
  refine ⟨distinct.filter _, fun x => ?_⟩
  rw [List.mem_filter]
  exact ⟨And.right, fun hit => ⟨candidate pool d h x hit, hit⟩⟩

theorem empty (pool : List Nat) (d : Domain) (h : registered pool d) :
    size pool d = 0 ↔ ∀ x, accepts d x = false := by
  simp only [size, List.length_eq_zero_iff, List.filter_eq_nil_iff]
  constructor
  · intro none x
    cases hit : accepts d x with
    | false => rfl
    | true => exact absurd hit (none x (candidate pool d h x hit))
  · intro none x _
    simp [none]

theorem subset (pool : List Nat) (a b : Domain) (h : registered pool (.diff a b)) :
    size pool (.diff a b) = 0 ↔ ∀ x, accepts a x → accepts b x := by
  rw [empty pool _ h]
  apply forall_congr'
  intro x
  simp only [accepts]
  cases accepts a x <;> cases accepts b x <;> decide

theorem disjoint (pool : List Nat) (a b : Domain) (h : registered pool (.meet a b)) :
    size pool (.meet a b) = 0 ↔ ∀ x, ¬(accepts a x ∧ accepts b x) := by
  rw [empty pool _ h]
  apply forall_congr'
  intro x
  simp only [accepts]
  cases accepts a x <;> cases accepts b x <;> decide

end Axiom.Native.LiteralCount
