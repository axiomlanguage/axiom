import Axiom.NativeView

/-!
# Group adjacent parameters without losing the signature

The model starts after structural scanning. A name and a type are
decoded byte strings. Only a whole-input binding with matching types
is eligible. Comments, branching bodies and lexical recognition are
separate obligations of the reader and its round-trip tests.
-/
namespace Axiom.Native.Compact

abbrev Bytes := List UInt8
abbrev Parameter := Bytes × Bytes

structure Group where
  names : List Bytes
  domain : Bytes

def expand : List Group → List Parameter
  | [] => []
  | g :: gs => g.names.map (fun n => (n, g.domain)) ++ expand gs

def group : List Parameter → List Group
  | [] => []
  | (n,t) :: tail =>
    match group tail with
    | [] => [⟨[n], t⟩]
    | g :: gs =>
      if g.domain = t then ⟨n :: g.names, t⟩ :: gs
      else ⟨[n], t⟩ :: g :: gs

theorem restore (ps : List Parameter) : expand (group ps) = ps := by
  induction ps with
  | nil => rfl
  | cons p rest ih =>
    obtain ⟨n, t⟩ := p
    simp only [group]
    cases eq : group rest with
    | nil => rw [eq] at ih; simp [expand] at ih ⊢; exact ih
    | cons g gs =>
      rw [eq] at ih
      by_cases same : g.domain = t
      · subst t
        simp [expand] at ih ⊢
        exact ih
      · simp [expand, same] at ih ⊢
        exact ih

theorem unambiguous {ps qs : List Parameter} (same : group ps = group qs) : ps = qs := by
  rw [← restore ps, ← restore qs, same]

theorem no_reordering (ps : List Parameter) :
    (expand (group ps)).map Prod.fst = ps.map Prod.fst ∧
    (expand (group ps)).map Prod.snd = ps.map Prod.snd ∧
    (expand (group ps)).length = ps.length := by simp [restore]

theorem count_groups (ps : List Parameter) : (group ps).length ≤ ps.length := by
  induction ps with
  | nil => simp [group]
  | cons p rest ih =>
    obtain ⟨n, t⟩ := p
    rw [group]
    cases eq : group rest with
    | nil => simp
    | cons g gs =>
      rw [eq] at ih
      by_cases same : g.domain = t <;> simp [same] at * <;> omega

/-- An exact agreement gate is necessary even though the output has
only one type per name. A mismatched explicit annotation is retained. -/
def shorten (names types repeated : List Bytes) : Option (List Group) :=
  if types = repeated ∧ names.length = types.length ∧
      0 < names.length ∧ names.length ≤ 6 then some (group (names.zip types))
  else none

theorem checked {ns ts src : List Bytes} {gs : List Group}
    (accepted : shorten ns ts src = some gs) :
    ts = src ∧ 0 < ns.length ∧ ns.length ≤ 6 ∧
    ns.length = ts.length ∧ expand gs = ns.zip ts := by
  unfold shorten at accepted
  split at accepted
  · rename_i ok
    cases Option.some.inj accepted
    exact ⟨ok.1, ok.2.2.1, ok.2.2.2, ok.2.1, restore _⟩
  · contradiction

theorem slots (n i : Nat) (size : n ≤ 6) (atParam : i < n) :
    let slot := 1975010 + i * 2
    1939999 < slot ∧ slot + 1 < 1975022 ∧ 1975022 < 1985010 ∧
    (i + 1 < n → slot + 3 < 1975022) := by omega

theorem output (first last dest width : Nat)
    (input : 1 ≤ first ∧ first ≤ last ∧ last ≤ 1939997)
    (space : last + 3 ≤ dest ∧ width ≤ 1939997 - dest ∧ dest ≤ 1939997) :
    first + width < dest + width ∧ dest + width ≤ 1939997 ∧
    ∀ i, i < width → last + 2 < dest + i ∧ dest + i < 1939997 := by
  refine ⟨by omega, by omega, ?_⟩
  intro i lt
  omega

end Axiom.Native.Compact
