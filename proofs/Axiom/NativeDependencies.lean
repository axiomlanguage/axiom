import Std

namespace Axiom.Dependencies

theorem distinctSlots (v w f g : Nat) (hf : f < 7) (hg : g < 7)
    (same : 1 + 7 * v + f = 1 + 7 * w + g) : v = w ∧ f = g := by
  omega

theorem beforeOffsets (v n f : Nat) (hv : v < n) (hf : f < 7) :
    1 + 7 * v + f < 1 + 7 * n := by
  omega

theorem sampleEdge (n edge : Nat) (hn : n ≤ 255) (he : edge < n * 255) :
    1 + 7 * n + n + 1 + edge < 1048576 := by
  omega

def merge (a b : Nat) : Nat :=
  (if a % 2 = 1 ∨ b % 2 = 1 then 1 else 0) +
  (if a ≥ 2 ∨ b ≥ 2 then 2 else 0)

theorem unionFacts (a b : Nat) :
    merge a b < 4 ∧
    (merge a b % 2 = 1 ↔ a % 2 = 1 ∨ b % 2 = 1) ∧
    (merge a b ≥ 2 ↔ a ≥ 2 ∨ b ≥ 2) := by
  unfold merge
  split <;> split <;> omega

-- Terminal and already opened names form the seed set. A terminal's
-- outgoing edge is irrelevant, since zero steps already suffice.
variable {α : Type} (next : α → α) (seed : α → Prop)

inductive Resolved : α → Prop where
  | terminal {x} : seed x → Resolved x
  | predecessor {x} : Resolved (next x) → Resolved x

def follow (x : α) : Nat → α
  | 0 => x
  | n + 1 => follow (next x) n

theorem aliasClosure (x : α) :
    Resolved next seed x ↔ ∃ n, seed (follow next x n) := by
  constructor
  · intro h
    induction h with
    | terminal hx => exact ⟨0, hx⟩
    | predecessor _ ih =>
      obtain ⟨n, hn⟩ := ih
      exact ⟨n + 1, hn⟩
  · rintro ⟨n, hn⟩
    induction n generalizing x with
    | zero => exact .terminal hn
    | succ n ih => exact .predecessor (ih (next x) hn)

theorem aliasLeast (closed : α → Prop) (base : ∀ x, seed x → closed x)
    (step : ∀ x, closed (next x) → closed x) (x : α)
    (hx : Resolved next seed x) : closed x := by
  induction hx with
  | terminal h => exact base _ h
  | predecessor _ ih => exact step _ ih

-- The component numbering is assumed to characterize mutual reachability.
-- A nonempty cycle must start with an actual edge, even for a singleton.
inductive Path (edge : α → α → Prop) : α → α → Prop where
  | stay (x : α) : Path edge x x
  | step {x y z} : edge x y → Path edge y z → Path edge x z

theorem cycleWitness (edge : α → α → Prop) (group : α → Nat)
    (components : ∀ x y, group x = group y ↔ Path edge x y ∧ Path edge y x)
    (v : α) :
    (∃ w, edge v w ∧ group v = group w) ↔ (∃ w, edge v w ∧ Path edge w v) := by
  constructor
  · rintro ⟨w, first, same⟩
    exact ⟨w, first, ((components v w).mp same).2⟩
  · rintro ⟨w, first, back⟩
    exact ⟨w, first, (components v w).mpr ⟨.step first (.stay w), back⟩⟩

end Axiom.Dependencies
