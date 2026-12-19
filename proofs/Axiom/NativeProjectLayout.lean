import Axiom.NativeProjectBuffer

/-!
# Project phase storage and import descriptors

The structural pass supplies a validated snapshot. Positions refer to
that snapshot, with the first byte at 1. Parsing uses the same positions
shifted by 1023. The model takes checked, pairwise disjoint import
spans as input. The path scratch, bracket stack, filename scratch and
declaration index must be retired before their respective regions are
reused. File order and import validity are supplied by the workspace.
-/

namespace Axiom.Native.Project

abbrev File := Fin 1024

def row (owner : File) := 1985200 + 8 * owner.val

theorem file_row (owner : File) (field : Fin 8) :
    1985200 ≤ row owner + field.val ∧ row owner + field.val < 1993392 ∧
    (row owner - 1985200) / 8 = owner.val ∧ (row owner = 1985200 ↔ owner.val = 0) := by
  unfold row
  omega

/-- Postorder, traversal colors, pending rows and record cursors fit
below the entry-name buffer. A push at depth 1024 must be rejected. -/
theorem traversal (i depth : Nat) (slot : i < 1024) (push : depth < 1024) :
    1940000 ≤ 1940000 + i ∧ 1940000 + i < 1941024 ∧
    1941024 + i < 1942048 ∧ 1942048 + depth < 1943072 ∧
    1943072 + depth < 1944096 ∧ 1944096 < 1948192 ∧
    1985010 ≤ 1985116 ∧ 1985119 < 1985200 := by omega

/-- Alias and range snapshots are disjoint from the file table,
traversal stack and the scoped lookup slots. -/
theorem tables (aliasSlot spanSlot probe : Nat) (aliasOk : aliasSlot < 10000)
    (spanOk : spanSlot < 6500) (probeOk : probe < 32749) :
    1975000 ≤ 1975010 + aliasSlot ∧ 1975010 + aliasSlot < 1985010 ∧
    1993392 ≤ 1993500 + spanSlot ∧ 1993500 + spanSlot < 2000000 ∧
    2000000 < 2000010 + probe ∧ 2000010 + probe < 2032759 ∧
    2032759 < 2048576 := by omega

def aliasWord (owner target : File) (label wanted : Nat) :=
  ((owner.val * 1024 + target.val) * 2000000 + label) * 2000000 + wanted

/-- The requested position can be zero only as a namespace tag. All
arithmetic, including intermediate products, fits a signed word. -/
theorem alias_fields (owner target : File) (label wanted : Nat)
    (valid : 1 ≤ label ∧ label ≤ 1939996) (requested : wanted ≤ 1939996) :
    let w := aliasWord owner target label wanted
    0 < w ∧ w < 2^63 ∧
    (owner.val * 1024 + target.val) * 2000000 < 2^63 ∧
    ((owner.val * 1024 + target.val) * 2000000 + label) * 2000000 < 2^63 ∧
    w / 4000000000000 / 1024 = owner.val ∧
    w / 4000000000000 % 1024 = target.val ∧
    w / 2000000 % 2000000 = label ∧ w % 2000000 = wanted ∧
    1024 ≤ label + 1023 ∧ label + 1023 ≤ 1941019 ∧
    (wanted ≠ 0 → 1024 ≤ wanted + 1023 ∧ wanted + 1023 ≤ 1941019) := by
  unfold aliasWord
  omega

structure Span where
  first : Nat
  stop : Nat
  valid : 1 ≤ first ∧ first < stop ∧ stop ≤ 1939997

def Span.word (s : Span) := s.first * 2000000 + s.stop

def Span.here (s : Span) := s.first + 1023
def Span.after (s : Span) := s.stop + 1023

/-- Marker 998 and a table entry both carry the validated exclusive end.
The new tag differs from grammar tokens and the formatter marker. -/
theorem marked (m : Memory) (s : Span) :
    let v := Tokens.token s.stop 998
    let changed := Tokens.put m s.first v
    v < Tokens.radix ∧ Tokens.get changed s.first % 1000 = 998 ∧
    Tokens.get changed s.first / 1000 = s.stop ∧
    Tokens.bytes changed = Tokens.bytes m ∧ s.first ≤ 1939996 ∧
    s.word < 2^63 ∧ s.word / 2000000 = s.first ∧ s.word % 2000000 = s.stop ∧
    1024 ≤ s.here ∧ s.here < s.after ∧ s.after ≤ 1941020 := by
  have := s.valid
  obtain ⟨ok, next, kind⟩ := Tokens.token_exact s.stop 998 (by omega) (by decide)
  have decoded := (Tokens.put_get m s.first _ s.first ok).2.1.trans (if_pos rfl)
  refine ⟨ok, by rw [decoded, kind], by rw [decoded, next],
    funext fun i => (Tokens.put_get m s.first _ i ok).1, ?_⟩
  unfold Span.word Span.here Span.after
  omega

/-- Translating a cursor and suppressing the half-open interval
commute. The first byte after the import is not skipped. -/
theorem shifted (s : Span) (p : Nat) :
    (s.here ≤ p + 1023 ∧ p + 1023 < s.after ↔ s.first ≤ p ∧ p < s.stop) ∧
    s.after - s.here = s.stop - s.first ∧ s.after - 1023 = s.stop := by
  unfold Span.here Span.after
  omega

/-- The cursor test subtracts 1023 from the packed position, then adds
it to the exclusive structural end before invoking advance. -/
def skip (p : Nat) : List Span → Option Nat
  | [] => none
  | s :: rest =>
    if s.word / 2000000 = p - 1023 then some (s.word % 2000000 + 1023)
    else skip p rest

/-- A settings snapshot can be read before the entry file and then
imported by it. File row order need not match source position order. -/
def Separated (spans : List Span) : Prop :=
  spans.Pairwise (fun a b => a.stop ≤ b.first ∨ b.stop ≤ a.first)

theorem skip_exact (spans : List Span) (p q : Nat) (ok : Separated spans) :
    skip p spans = some q ↔ ∃ s ∈ spans, s.here = p ∧ s.after = q := by
  induction spans with
  | nil => simp [skip]
  | cons s rest ih =>
    obtain ⟨prior, valid⟩ := List.pairwise_cons.mp ok
    have sOk := s.valid
    have key : s.word / 2000000 = p - 1023 ↔ s.here = p := by unfold Span.word Span.here; omega
    have value : s.word % 2000000 + 1023 = s.after := by unfold Span.word Span.after; omega
    simp only [skip, key, value]
    by_cases first : s.here = p
    · rw [if_pos first, Option.some.injEq]
      constructor
      · intro h; exact ⟨s, by simp, first, h⟩
      · rintro ⟨t, member, same, result⟩
        rcases List.mem_cons.mp member with rfl | later
        · exact result
        · have before := prior t later
          have tOk := t.valid
          unfold Span.here at same first
          omega
    · rw [if_neg first, ih valid]
      simp [List.mem_cons, or_and_right, exists_or, first]

theorem skip_advances (spans : List Span) (p q : Nat) (ok : Separated spans)
    (selected : skip p spans = some q) :
    1024 ≤ p ∧ p < q ∧ q ≤ 1941020 ∧
    ∀ next ∈ spans, p < next.here → q ≤ next.here := by
  obtain ⟨s, member, rfl, rfl⟩ := (skip_exact _ _ _ ok).mp selected
  have h := s.valid
  refine ⟨by unfold Span.here; omega, by unfold Span.here Span.after; omega,
    by unfold Span.after; omega, ?_⟩
  intro next live later
  have hn := next.valid
  unfold Span.here Span.after at *
  clear selected
  induction spans with
  | nil => contradiction
  | cons head rest ih =>
    obtain ⟨first, tail⟩ := List.pairwise_cons.mp ok
    rcases List.mem_cons.mp member with rfl | left <;>
      rcases List.mem_cons.mp live with rfl | right
    · omega
    · have := first next right; omega
    · have := first s left; omega
    · exact ih tail left right

/-- Searching the same disjoint ranges in another order preserves
both successful jumps and misses. -/
theorem skip_same_ranges (xs ys : List Span) (left : Separated xs) (right : Separated ys)
    (same : ∀ s, s ∈ xs ↔ s ∈ ys) (p : Nat) : skip p xs = skip p ys := by
  have found (q : Nat) : skip p xs = some q ↔ skip p ys = some q := by
    rw [skip_exact xs p q left, skip_exact ys p q right]
    simp only [same]
  cases hx : skip p xs with
  | some q => exact ((found q).mp hx).symm
  | none =>
    cases hy : skip p ys with
    | none => rfl
    | some q =>
      have present := (found q).mpr hy
      rw [hx] at present
      contradiction

/- The entry imports a preloaded axiom.ax. Its own import comes
first in the table even though the cached file begins at byte one. -/
private def entryImport : Span := ⟨80, 110, by decide⟩
private def cachedImport : Span := ⟨1, 30, by decide⟩

example : Separated [entryImport, cachedImport] ∧
    skip 1024 [entryImport, cachedImport] = some 1053 ∧
    skip 1103 [entryImport, cachedImport] = some 1133 ∧
    skip 1053 [entryImport, cachedImport] = none := by
  refine ⟨?_, by decide⟩
  refine List.pairwise_cons.mpr ⟨?_, List.pairwise_cons.mpr ⟨?_, .nil⟩⟩
  · intro s member
    have same : s = cachedImport := by simpa using member
    subst s
    exact Or.inr (by decide)
  · intro s member
    cases member

end Axiom.Native.Project
