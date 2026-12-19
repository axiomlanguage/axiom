import Axiom.NativeResolution

/-!
# Editor navigation in compiler/navigation-index.ax

The host supplies a finite batch of consistent file ordinals and
injectively interned spelling IDs. Model the numeric reader, hash
probe sequence, layout, continuation scratch and the list behind one
slot. A row has an ordinal, a next pointer and a slot. The latter is
irrelevant to reading the ordinal list. The model assumes fresh
storage, a valid link on entry to append and no concurrent writers.
NativeResolution deals separately with the choice of a name. URL
parsing, interning and decoding the host response are outside this file.
-/

namespace Axiom.Native.Navigation

def file (i : Nat) := 1024 + 4 * i
def bucket (owner name : Nat) := (owner * 131 + name) % 65521
def probe (first n : Nat) := (first + n) % 65521
def slot (i : Nat) := 70000 + 10 * i
def link (i : Nat) := 900000 + 3 * i

theorem digit_bound (n d : Nat) (hn : n ≤ 2147483647) (hd : d ≤ 9) :
    n * 10 + d ≤ 21474836479 ∧ n * 10 + d < 9223372036854775808 := by
  omega

theorem exact_file (i : Nat) (pos : 0 < i) (cap : i ≤ 16384) :
    1028 ≤ file i ∧ file i + 3 < 70000 ∧ (file i - 1024) / 4 = i := by
  unfold file
  omega

theorem disjoint (i j k : Nat) (fi : i ≤ 16384) (sj : j < 65521)
    (lk : k < 333333) (a : Fin 4) (b : Fin 10) (c : Fin 3) :
    file i + a.val < slot j ∧ slot j + b.val < 800000 ∧
    805000 < link k ∧ link k + c.val < 1900000 ∧ 1900000 < 2048507 ∧
    2048507 < 2097152 := by
  unfold file slot link
  omega

theorem distinct_slots (i j : Nat) (a b : Fin 10)
    (atSame : slot i + a.val = slot j + b.val) : i = j ∧ a = b := by
  unfold slot at atSame
  exact ⟨by omega, Fin.ext (by omega)⟩

theorem link_limit (n : Nat) : link n + 3 ≤ 1900000 ↔ n < 333333 := by
  unfold link
  omega

theorem scratch (width levels part : Nat) (limit : width ≤ 512)
    (depth : levels ≤ 64) (inQuery : part < 4096) :
    800000 + part < 805000 ∧ 800000 ≤ 805000 - (width + levels) ∧
    805000 - (width + levels) + width + levels = 805000 := by
  omega

theorem hash_bound (owner name n : Nat) (root : owner < 725210)
    (spelling : name ≤ 2147483647) :
    owner * 131 + name < 9223372036854775808 ∧
    bucket owner name < 65521 ∧ probe (bucket owner name) n < 65521 := by
  unfold bucket probe
  exact ⟨by omega, Nat.mod_lt _ (by decide), Nat.mod_lt _ (by decide)⟩

theorem probe_step (start n : Nat) :
    (probe start n + 1) % 65521 = probe start (n + 1) := by
  unfold probe
  omega

/-- Each vacant slot is reached by the bounded search, including
a vacant slot before the initial bucket. -/
theorem hits_vacancy (start empty : Nat) (hs : start < 65521) (he : empty < 65521) :
    ∃ n < 65521, probe start n = empty := by
  by_cases h : start ≤ empty
  · refine ⟨empty - start, by omega, ?_⟩
    unfold probe
    omega
  · refine ⟨65521 - start + empty, by omega, ?_⟩
    unfold probe
    omega

theorem unique_probe (start i j : Nat) (a : i < 65521) (b : j < 65521)
    (same : probe start i = probe start j) : i = j := by
  unfold probe at same
  omega

structure Cell where
  ordinal : Nat
  next : Nat

abbrev Store := Nat → Cell

/-- The list begins at first and ends at last, with every pointer
increasing by at least the width of a row. -/
inductive Chain (m : Store) : Nat → Nat → List Nat → Prop
  | single {p v} : m p = ⟨v, 0⟩ → Chain m p p [v]
  | cons {p next last v vs} : m p = ⟨v, next⟩ → p + 3 ≤ next →
      Chain m next last vs → Chain m p last (v :: vs)

theorem increasing {m : Store} {first last xs} (h : Chain m first last xs) :
    first + 3 * xs.length ≤ last + 3 := by
  induction h with
  | single => simp
  | cons _ step _ ih => simp only [List.length_cons]; omega

theorem row_order {m : Store} {first last xs} (h : Chain m first last xs) :
    first ≤ last := by
  induction h with
  | single => exact Nat.le_refl _
  | cons _ step _ ih => omega

def append (m : Store) (last fresh value : Nat) : Store := fun p =>
  if p = fresh then ⟨value, 0⟩ else
  if p = last then ⟨(m p).ordinal, fresh⟩ else m p

theorem other_row (m : Store) (last fresh value p : Nat)
    (old : p ≠ last) (new : p ≠ fresh) : append m last fresh value p = m p := by
  simp [append, old, new]

theorem append_correct {m : Store} {first last xs fresh} (h : Chain m first last xs)
    (space : last + 3 ≤ fresh) (value : Nat) :
    Chain (append m last fresh value) first fresh (xs ++ [value]) := by
  induction h with
  | @single p v cell =>
    have different : p ≠ fresh := by omega
    exact .cons (by simp [append, different, cell]) space (.single (by simp [append]))
  | @cons p next last v vs cell step tail ih =>
    have order := row_order tail
    exact .cons ((other_row m last fresh value p (by omega) (by omega)).trans cell)
      step (ih space)

def collect (m : Store) (p : Nat) : Nat → Option (List Nat)
  | 0 => if p = 0 then some [] else none
  | n + 1 => if p = 0 then none else
      (collect m (m p).next n).map ((m p).ordinal :: ·)

theorem collect_exact {m : Store} {first last xs} (h : Chain m first last xs)
    (live : 0 < first) : collect m first xs.length = some xs := by
  induction h with
  | single cell => simp [collect, Nat.ne_of_gt live, cell]
  | cons cell step _ ih =>
    simp [collect, Nat.ne_of_gt live, cell, ih (by omega)]

theorem emit_after_append {m : Store} {first last xs fresh} (h : Chain m first last xs)
    (live : 0 < first) (space : last + 3 ≤ fresh) (value : Nat) :
    collect (append m last fresh value) first (xs.length + 1) = some (xs ++ [value]) := by
  simpa using collect_exact (append_correct h space value) live

def target (a b : Nat) (library : Bool) : Option Nat :=
  if library || a == b then some b else none

theorem cross_group (a b : Nat) (other : a ≠ b) (library : Bool) :
    target a b library = some b ↔ library = true := by
  cases library <;> simp [target, other]

end Axiom.Native.Navigation
