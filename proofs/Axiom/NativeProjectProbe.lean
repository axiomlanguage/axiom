import Axiom.NativeProjectLayout

/-!
# Exact project symbol lookup under collisions

Model the scoped table as cells with a key and a nonzero selector.
A bounded linear probe stops at its first matching key or empty slot.
The table is cleared after the old workspace records are no longer live.
Insertion is into fresh keys only. The caller separately checks the
meaning of a selector and whether a repeated declaration is permitted.
-/

namespace Axiom.Native.Project.Probe

abbrev size : Nat := 32749
abbrev base : Nat := 2000010
abbrev radix : Nat := 100000000

def pos (key step : Nat) := base + (key + step) % size

theorem advance (key step : Nat) :
    pos key 0 = base + key % size ∧
    pos key (step + 1) = base + ((pos key step - base) + 1) % size ∧
    base ≤ pos key step ∧ pos key step < 2032759 := by
  unfold pos base size
  rw [Nat.add_sub_cancel_left, Nat.mod_add_mod, Nat.add_assoc]
  omega

theorem cycle (key i j : Nat) (a : i < size) (b : j < size) :
    pos key i = pos key j ↔ i = j := by
  unfold pos size
  unfold size at *
  omega

theorem covers (key p : Nat) (slot : base ≤ p ∧ p < base + size) :
    ∃ i < size, pos key i = p := by
  refine ⟨(p - base + size - key % size) % size, Nat.mod_lt _ (by decide), ?_⟩
  unfold pos
  rw [Nat.add_mod_mod, ← Nat.mod_add_mod key]
  unfold base size at *
  omega

def word (key value : Nat) : Word := BitVec.ofNat 64 (key * radix + value)
def Valid (key value : Nat) := 301 ≤ key ∧ key < 8388608 ∧ 1 ≤ value ∧ value ≤ 20001023

theorem fields {key value : Nat} (valid : Valid key value) :
    word key value ≠ 0#64 ∧ (word key value).toNat < 2^63 ∧
    (word key value).toNat / radix = key ∧ (word key value).toNat % radix = value := by
  unfold Valid at valid
  have fits : key * radix + value < 2^64 := by unfold radix; omega
  simp only [word, ne_eq, ← BitVec.toNat_inj, BitVec.toNat_ofNat, Nat.mod_eq_of_lt fits]
  unfold radix
  omega

def Stop (m : Memory) (key p : Nat) : Prop :=
  m p = 0#64 ∨ (m p).toNat / radix = key

instance (m : Memory) (key p : Nat) : Decidable (Stop m key p) := by
  unfold Stop
  infer_instance

def scan (m : Memory) (key i : Nat) : Nat → Option Nat
  | 0 => none
  | n + 1 =>
    let p := pos key i
    if Stop m key p then some p else scan m key (i + 1) n

theorem first_match (m : Memory) (key i n p : Nat) :
    scan m key i n = some p ↔
    ∃ j, i ≤ j ∧ j < i + n ∧ pos key j = p ∧ Stop m key p ∧
      ∀ h, i ≤ h → h < j → ¬Stop m key (pos key h) := by
  induction n generalizing i with
  | zero =>
    rw [scan]
    constructor
    · intro bad; contradiction
    · rintro ⟨j, lo, hi, _⟩; omega
  | succ n ih =>
    simp only [scan]
    split
    · next found =>
      rw [Option.some.injEq]
      constructor
      · rintro rfl
        exact ⟨i, by omega, by omega, rfl, found, fun h a b => by omega⟩
      · rintro ⟨j, lo, hi, same, ok, prior⟩
        by_cases here : i = j
        · exact here ▸ same
        · exact False.elim (prior i (by omega) (by omega) found)
    · next miss =>
      rw [ih]
      constructor
      · rintro ⟨j, lo, hi, same, ok, prior⟩
        refine ⟨j, by omega, by omega, same, ok, ?_⟩
        intro h a b
        by_cases here : h = i
        · exact here ▸ miss
        · exact prior h (by omega) b
      · rintro ⟨j, lo, hi, same, ok, prior⟩
        have ne : j ≠ i := by rintro rfl; subst p; contradiction
        exact ⟨j, by omega, by omega, same, ok, fun h a b => prior h (by omega) b⟩

private theorem missed (m : Memory) (key i n : Nat) (fail : scan m key i n = none)
    (j : Nat) (lo : i ≤ j) (hi : j < i + n) : ¬Stop m key (pos key j) := by
  induction n generalizing i with
  | zero => omega
  | succ n ih =>
    simp only [scan] at fail
    split at fail
    · contradiction
    · next miss =>
      by_cases here : j = i
      · exact here ▸ miss
      · exact ih _ fail (by omega) (by omega)

/-- Running out of probes is possible only if every slot is occupied
by a different key, including slots before the starting bucket. -/
theorem exhausted (m : Memory) (key : Nat) (fail : scan m key 0 size = none)
    (p : Nat) (slot : base ≤ p ∧ p < base + size) :
    m p ≠ 0#64 ∧ (m p).toNat / radix ≠ key := by
  obtain ⟨i, hi, rfl⟩ := covers key p slot
  exact not_or.mp (missed m key 0 size fail i (by omega) (by omega))

def lookup (m : Memory) (key : Nat) : Option Nat := do
  let p ← scan m key 0 size
  if m p = 0#64 then none else some ((m p).toNat % radix)

def insert (m : Memory) (key value : Nat) : Option Memory := do
  let p ← scan m key 0 size
  if m p = 0#64 then some (written m p (word key value)) else none

theorem hit (m : Memory) (key value : Nat) :
    lookup m key = some value ↔
    ∃ p, scan m key 0 size = some p ∧ m p ≠ 0#64 ∧
      (m p).toNat / radix = key ∧ (m p).toNat % radix = value := by
  unfold lookup
  cases selected : scan m key 0 size with
  | none => simp
  | some p =>
    obtain ⟨_, _, _, _, stop, _⟩ := (first_match _ _ _ _ _).mp selected
    by_cases free : m p = 0#64
    · simp [free]
    · simp [free, Or.resolve_left stop free]

theorem occupied (m : Memory) (key old value : Nat) (found : lookup m key = some old) :
    insert m key value = none := by
  obtain ⟨p, selected, live, _⟩ := (hit m key old).mp found
  simp [insert, selected, live]

private theorem inserted {m next : Memory} {key value : Nat}
    (ok : insert m key value = some next) :
    ∃ p, scan m key 0 size = some p ∧ m p = 0#64 ∧ next = written m p (word key value) := by
  unfold insert at ok
  cases selected : scan m key 0 size with
  | none => simp [selected] at ok
  | some p =>
    by_cases empty : m p = 0#64
    · simp [selected, empty] at ok
      exact ⟨p, rfl, empty, ok.symm⟩
    · simp [selected, empty] at ok

/-- Changing an empty cell preserves the entire prefix of any probe
up to its first stop, since that prefix contains no empty cells. -/
private theorem prefix_stable {m : Memory} {p q key : Nat} {w : Word}
    (empty : m q = 0#64) (selected : scan m key 0 size = some p)
    (stop : Stop (written m q w) key p) : scan (written m q w) key 0 size = some p := by
  obtain ⟨j, lo, hi, same, _, prior⟩ := (first_match _ _ _ _ _).mp selected
  refine (first_match _ _ _ _ _).mpr ⟨j, lo, hi, same, stop, ?_⟩
  intro h a b
  have miss := prior h a b
  have ne : pos key h ≠ q := by
    intro eq
    exact miss (.inl (eq ▸ empty))
  simpa only [Stop, written, if_neg ne] using miss

/-- The result of a successful insertion has the chosen value and
differs only at a previously vacant slot inside the scoped table. -/
theorem placed {m next : Memory} {key value : Nat} (valid : Valid key value)
    (ok : insert m key value = some next) :
    lookup next key = some value ∧
    ∃ p, base ≤ p ∧ p < 2032759 ∧ m p = 0#64 ∧ next p = word key value ∧
      ∀ i, i ≠ p → next i = m i := by
  obtain ⟨p, selected, empty, rfl⟩ := inserted ok
  obtain ⟨j, _, _, rfl, _, _⟩ := (first_match _ _ _ _ _).mp selected
  obtain ⟨live, _, eq, result⟩ := fields valid
  obtain ⟨_, _, lo, hi⟩ := advance key j
  have same : written m (pos key j) (word key value) (pos key j) = word key value :=
    if_pos rfl
  have chosen := prefix_stable (w := word key value) empty selected
    (Or.inr (by rw [same, eq]))
  refine ⟨(hit _ _ _).mpr ⟨_, chosen, ?_⟩, _, lo, hi, empty, same, fun _ ne => if_neg ne⟩
  rw [same]
  exact ⟨live, eq, result⟩

/-- The invariant excludes hidden keys beyond an empty slot and two
different values for one key. It holds after clearing and is preserved
by each checked insertion. -/
def Visible (m : Memory) :=
  ∀ p, base ≤ p → p < 2032759 → m p ≠ 0#64 →
    lookup m ((m p).toNat / radix) = some ((m p).toNat % radix)

theorem cleared (m : Memory) (empty : ∀ p, base ≤ p → p < 2032759 → m p = 0#64) :
    Visible m ∧ ∀ key, lookup m key = none := by
  refine ⟨fun p lo hi live => absurd (empty p lo hi) live, ?_⟩
  intro key
  cases status : lookup m key with
  | none => rfl
  | some value =>
    obtain ⟨p, selected, live, _⟩ := (hit _ _ _).mp status
    obtain ⟨j, _, _, rfl, _⟩ := (first_match _ _ _ _ _).mp selected
    obtain ⟨_, _, lo, hi⟩ := advance key j
    exact absurd (empty _ lo hi) live

theorem kept {m next : Memory} {key value old prior : Nat}
    (ok : insert m key value = some next) (known : lookup m old = some prior) :
    lookup next old = some prior := by
  obtain ⟨q, _, empty, rfl⟩ := inserted ok
  obtain ⟨p, selected, live, eq, result⟩ := (hit _ _ _).mp known
  have ne : p ≠ q := by intro e; subst p; contradiction
  have same : written m q (word key value) p = m p := if_neg ne
  have chosen := prefix_stable (w := word key value) empty selected (Or.inr (by rw [same, eq]))
  refine (hit _ _ _).mpr ⟨_, chosen, ?_⟩
  rw [same]
  exact ⟨live, eq, result⟩

theorem visible_insert {m next : Memory} {key value : Nat} (valid : Valid key value)
    (ok : insert m key value = some next) (prior : Visible m) :
    Visible next ∧ ∀ k, lookup next k = if k = key then some value else lookup m k := by
  obtain ⟨found, p, _, _, _, stored, others⟩ := placed valid ok
  obtain ⟨_, _, eq, result⟩ := fields valid
  constructor
  · intro i lo hi live
    by_cases same : i = p
    · rw [same, stored, eq, result]; exact found
    · rw [others i same] at live ⊢
      exact kept ok (prior i lo hi live)
  · intro k
    by_cases same : k = key
    · simpa [same] using found
    rw [if_neg same]
    cases old : lookup m k with
    | some v => exact kept ok old
    | none =>
      cases fresh : lookup next k with
      | none => rfl
      | some v =>
        obtain ⟨i, selected, live, identity, _⟩ := (hit _ _ _).mp fresh
        have different : i ≠ p := by intro atP; rw [atP, stored, eq] at identity; exact same identity.symm
        rw [others i different] at identity live
        obtain ⟨j, _, _, rfl, _⟩ := (first_match _ _ _ _ _).mp selected
        obtain ⟨_, _, lo, hi⟩ := advance k j
        have previous := prior _ lo hi live
        rw [identity, old] at previous
        contradiction

/-- The initial scoped-table clear is the only retirement of the old
workspace index here. Aliases and definitions are then added in order.
Only the symbol-table writes are included in this trace. -/
def reset (m : Memory) : Memory :=
  fun p => if base ≤ p ∧ p < 2032759 then 0#64 else m p

inductive Published (m : Memory) : Memory → Prop
  | start : Published m (reset m)
  | more (prior : Published m before) (valid : Valid key value)
      (added : insert before key value = some after) : Published m after

theorem installation {m next : Memory} (trace : Published m next) :
    Visible next ∧
    ∀ p, p < base ∨ 2032759 ≤ p → next p = m p := by
  induction trace with
  | start =>
    have empty (p : Nat) (lo : base ≤ p) (hi : p < 2032759) : reset m p = 0#64 :=
      if_pos ⟨lo, hi⟩
    exact ⟨(cleared _ empty).1, fun _ away => if_neg (by omega)⟩
  | more _ valid added ih =>
    obtain ⟨_, p, lo, hi, _, _, unchanged⟩ := placed valid added
    exact ⟨(visible_insert valid added ih.1).1, fun i away =>
      (unchanged i (by omega)).trans (ih.2 i away)⟩

/-- The dependency order, paths, aliases, workspace rows and import
ranges all survive the packed snapshot, symbol writes and instruction
emission. The symbol region itself has deliberately changed owners. -/
theorem phase_boundary {m next : Memory} {len : Nat} (limit : len ≤ 1939996)
    (trace : Published (ProjectBuffer.beginProject m len) next)
    (instructions : List ProjectBuffer.Instruction) (p : Nat)
    (live : 1940000 ≤ p ∧ p < 2000010) :
    ProjectBuffer.emit next 400000 instructions p = m p := by
  rw [ProjectBuffer.separate _ _ _ _ (Or.inr (by omega : 1552000 ≤ p)),
    (installation trace).2 p (Or.inl live.2)]
  exact ProjectBuffer.retained m len p [] limit live.1

end Axiom.Native.Project.Probe
