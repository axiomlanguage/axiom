import Axiom.NativeReport

/-!
# A single document in compiler/document-items.ax and document.ax

The input is immutable validated UTF-8. A source position is one-based
and may be the position just after the last byte. The scratch stack is
reused after pairing. A fresh row writes only its own parent link and
never rewrites an existing link. We model that column of the row table,
the active chain and the offset table, independently of name parsing,
which tokens open regions, the host bridge and JSON serialisation.
-/

namespace Axiom.Native.Document

def edge (i : Nat) := i * 64
def slot (i : Nat) := 1944100 + i
def index (p : Nat) := (p - 1) / 64

def checkpoint (bs : Report.Bytes) : Nat → Nat
  | 0 => 0
  | i + 1 => checkpoint bs i + Report.scan bs (edge i) (edge (i + 1))

def offset (bs : Report.Bytes) (p : Nat) :=
  checkpoint bs (index p) + Report.scan bs (edge (index p)) (p - 1)

theorem stored (bs : Report.Bytes) (i : Nat) :
    checkpoint bs i = Report.units bs (edge i) := by
  induction i with
  | zero => simp [checkpoint, Report.units, Report.deltaUnits, edge]
  | succ i ih =>
    rw [checkpoint, ih]
    exact Report.cut _ _ _ (by unfold edge; omega)

theorem exact_offset (bs : Report.Bytes) (p : Nat) :
    offset bs p = Report.units bs (p - 1) := by
  unfold offset
  rw [stored]
  exact Report.cut _ _ _ (by unfold edge index; omega)

theorem utf16_boundary (before after : List Char) :
    offset (Report.encode (before ++ after)) ((Report.encode before).length + 1) =
      Report.utf16 before := by
  rw [exact_offset, Nat.add_sub_cancel]
  exact Report.boundary before after

theorem interval (a b c : List Char) :
    let bs := Report.encode (a ++ b ++ c)
    offset bs ((Report.encode (a ++ b)).length + 1) =
      offset bs ((Report.encode a).length + 1) + Report.utf16 b := by
  dsimp only
  rw [utf16_boundary (a ++ b) c, List.append_assoc, utf16_boundary a (b ++ c)]
  simp [Report.utf16, List.sum_append]

/-- Every query reads one initialised slot and scans at most 63 bytes.
The last store is before bracket scratch, even at maximum input. -/
theorem range (p limit : Nat) (lo : 1 ≤ p) (hi : p ≤ limit) (fit : limit ≤ 1939997) :
    1944095 < slot (index p) ∧ slot (index p) ≤ slot (index limit) ∧
    slot (index limit) < 1975010 ∧ 1 + edge (index p) ≤ p ∧
    p - (1 + edge (index p)) < 64 ∧
    (∀ i, i < index limit → 1 + edge i + 64 ≤ limit) ∧
    limit < 1 + edge (index limit) + 64 := by
  unfold slot index edge
  refine ⟨by omega, by omega, by omega, by omega, by omega, ?_, by omega⟩
  intro i bound
  omega

theorem counters (bs : Report.Bytes) (p : Nat) (hi : p ≤ 1939997) :
    offset bs p ≤ 3879992 := by
  rw [exact_offset]
  have := Report.bounded bs (p - 1)
  omega

abbrev Parents := Nat → Nat
def root : Nat := 2000010
def link (m : Parents) (child owner : Nat) : Parents :=
  fun i => if i = child then owner else m i

/-- The list is in display order. A split body and an ordinary region
both record one parent, irrespective of how their names are printed. -/
inductive Chain (m : Parents) : Nat → List Nat → Prop
  | base : Chain m root []
  | push {outer path inner} : Chain m outer path → outer < inner →
      inner + 8 ≤ 2048500 → m inner = outer → Chain m inner (path ++ [inner])

theorem bounds {m : Parents} {owner path} (h : Chain m owner path) :
    root ≤ owner ∧ owner + 8 ≤ 2048500 := by
  induction h with
  | base => exact ⟨Nat.le_refl _, by decide⟩
  | push _ larger space _ ih => exact ⟨by omega, space⟩

/-- Writing later records preserves the active path. -/
theorem stable {m m' : Parents} {owner path} (h : Chain m owner path)
    (same : ∀ i ≤ owner, m' i = m i) : Chain m' owner path := by
  induction h with
  | base => exact .base
  | @push outer path inner _ larger space parent ih =>
    exact .push (ih fun i le => same i (by omega)) larger space
      ((same inner (Nat.le_refl _)).trans parent)

theorem enter_leave {m : Parents} {owner path child} (h : Chain m owner path)
    (fresh : owner < child) (space : child + 8 ≤ 2048500) :
    let next := link m child owner
    Chain next child (path ++ [child]) ∧ next child = owner ∧
      Chain next (next child) path := by
  have keep : Chain (link m child owner) owner path := stable h (by
    intro i le
    simp [link, show i ≠ child by omega])
  have eq : link m child owner child = owner := by simp [link]
  exact ⟨.push keep fresh space eq, eq, eq.symm ▸ keep⟩

/-- A child can contain arbitrarily many additional regions. Restoring
its parent still gives the same path if those writes are above it. -/
theorem after_descendants {m later : Parents} {owner path child} (h : Chain m owner path)
    (fresh : owner < child)
    (above : ∀ i ≤ child, later i = link m child owner i) :
    later child = owner ∧ Chain later (later child) path := by
  have eq := above child (Nat.le_refl _)
  simp [link] at eq
  rw [eq]
  refine ⟨rfl, stable h ?_⟩
  intro i le
  rw [above i (by omega)]
  simp [link, show i ≠ child by omega]

/-- Reading the parent column puts the innermost record on the stack
first. A missing level of scratch space declines the entire path. -/
def walk (m : Parents) (current : Nat) : Nat → Option (List Nat)
  | 0 => if current = root then some [] else none
  | n + 1 => if current = root then some [] else
      (walk m (m current) n).map (current :: ·)

theorem walk_spec {m : Parents} {owner path} (h : Chain m owner path) (fuel : Nat) :
    walk m owner fuel = if path.length ≤ fuel then some path.reverse else none := by
  induction h generalizing fuel with
  | base => cases fuel <;> simp [walk]
  | @push outer path inner prior larger _ parent ih =>
    have low := (bounds prior).1
    have different : inner ≠ root := by omega
    cases fuel with
    | zero => simp [walk, different]
    | succ n =>
      simp only [walk, if_neg different, parent, ih, List.length_append,
        List.length_cons, List.length_nil, Nat.zero_add, Nat.add_le_add_iff_right,
        List.reverse_append, List.reverse_cons, List.reverse_nil, List.nil_append, List.cons_append]
      split <;> simp_all

theorem scope_exact {m : Parents} {owner path} (h : Chain m owner path) :
    (walk m owner 128).map List.reverse = if path.length ≤ 128 then some path else none := by
  rw [walk_spec h]
  split <;> simp

theorem scratch (n : Nat) (small : n < 128) (row : Nat) (low : root ≤ row)
    (fit : row + 8 ≤ 2048500) (field : Fin 8) :
    slot (index 1939997) < 1975010 + n ∧ 1975010 + n < row ∧
    row + field.val < 2048500 ∧ 2048500 < 2097152 := by
  unfold root at low
  unfold slot index
  omega

end Axiom.Native.Document
