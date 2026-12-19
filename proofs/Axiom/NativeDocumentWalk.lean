import Axiom.NativeDocument

/-!
# The document loop and the local flag stack

A step represents a call to walkStep on either kind of cursor. It can
choose any signed result and change arbitrary adapter state. The bound
is on calls to a returning step. It does not bound work inside a call
or assert that the adapter recognises the intended syntax.
-/

namespace Axiom.Native.DocumentWalk

inductive Verdict where
  | complete | declined | exhausted
  deriving DecidableEq

/-- Fuel makes a stuck traversal distinguishable from declining an edit. -/
def run {σ : Type} (step : σ → Nat → σ × Int) (limit : Nat)
    (s : σ) (p : Nat) : Nat → Verdict × Nat
  | 0 => (if p = limit then .complete else .exhausted, 0)
  | fuel + 1 =>
    if p = limit then (.complete, 0) else
    let next := step s p
    if next.2 ≤ (p : Int) ∨ (limit : Int) < next.2 then (.declined, 1) else
    let rest := run step limit next.1 next.2.toNat fuel
    (rest.1, rest.2 + 1)

/-- Including a possible final refusal, the loop needs at most one call
per remaining byte or token. Negative results are tested before conversion. -/
theorem sufficient {σ : Type} (step : σ → Nat → σ × Int) (limit : Nat)
    (s : σ) (p fuel : Nat) (valid : p ≤ limit) (enough : limit - p ≤ fuel) :
    (run step limit s p fuel).1 ≠ .exhausted ∧
    (run step limit s p fuel).2 ≤ limit - p := by
  induction fuel generalizing s p with
  | zero =>
    have done : p = limit := by omega
    simp [run, done]
  | succ fuel ih =>
    by_cases done : p = limit
    · simp [run, done]
    by_cases bad : (step s p).2 ≤ (p : Int) ∨ (limit : Int) < (step s p).2
    · simp only [run, if_neg done, if_pos bad]
      exact ⟨by decide, by omega⟩
    have next := ih (step s p).1 (step s p).2.toNat (by omega) (by omega)
    simp only [run, if_neg done, if_neg bad]
    exact ⟨next.1, by omega⟩

/-- A failed step never runs again, even if the adapter has changed. -/
theorem refused {σ : Type} (step : σ → Nat → σ × Int) (limit : Nat)
    (s : σ) (p fuel : Nat) (active : p < limit)
    (bad : (step s p).2 ≤ (p : Int) ∨ (limit : Int) < (step s p).2) :
    run step limit s p (fuel + 1) = (.declined, 1) := by
  simp only [run, if_neg (Nat.ne_of_lt active), if_pos bad]

abbrev Cells := Nat → Bool
def slot (d : Nat) := 1975138 + d
def put (m : Cells) (d : Nat) (b : Bool) : Cells :=
  fun i => if i = slot d then b else m i

/-- Innermost scope first. An ordinary block inherits function context. -/
def inFunction : List Bool → Bool
  | [] => false
  | fn :: outer => fn || inFunction outer

inductive Saved (m : Cells) : List Bool → Prop
  | root : m (slot 0) = false → Saved m []
  | nested {outer fn} : Saved m outer →
      m (slot (outer.length + 1)) = inFunction (fn :: outer) → Saved m (fn :: outer)

theorem read {m : Cells} {path} (h : Saved m path) :
    m (slot path.length) = inFunction path := by
  cases h with
  | root base => exact base
  | nested _ value => exact value

theorem unchanged {m later : Cells} {path} (h : Saved m path)
    (same : ∀ i ≤ slot path.length, later i = m i) : Saved later path := by
  induction h with
  | root base => exact .root ((same _ (Nat.le_refl _)).trans base)
  | @nested outer fn _ value ih =>
    rw [List.length_cons] at same
    exact .nested (ih fun i le => same i (by unfold slot at *; omega))
      ((same _ (Nat.le_refl _)).trans value)

/-- The installed flag equals the result of searching the entire scope
path. Popping the child needs no write to restore the enclosing flag. -/
theorem push_pop {m : Cells} {path} (h : Saved m path) (fn : Bool) :
    let after := put m (path.length + 1) (fn || m (slot path.length))
    Saved after (fn :: path) ∧ Saved after path ∧
      after (slot path.length) = inFunction path := by
  dsimp only
  have keep : Saved (put m (path.length + 1) (fn || m (slot path.length))) path :=
    unchanged h (by
      intro i le
      simp only [put, if_neg (show i ≠ slot (path.length + 1) by unfold slot at *; omega)])
  exact ⟨.nested keep (by simp [put, inFunction, read h]), keep, read keep⟩

/-- Fresh root initialization removes any dependence on previous edits. -/
theorem fresh (old : Cells) : Saved (put old 0 false) [] := by
  exact .root (by simp [put])

/-- Depth 128 is readable. Only smaller depths may install a child.
The path printer and the following table are both outside this slice. -/
theorem separated (i depth : Nat) (path : i < 128) (limit : depth ≤ 128) :
    Document.slot (Document.index 1939997) < 1975010 + i ∧
    1975010 + i < slot 0 ∧ slot 0 ≤ slot depth ∧ slot depth ≤ 1975266 ∧
    (depth < 128 → slot depth < slot (depth + 1) ∧ slot (depth + 1) < 1985102) := by
  unfold Document.slot Document.index slot
  omega

end Axiom.Native.DocumentWalk
