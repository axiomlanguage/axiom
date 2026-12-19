import Axiom.NativeMemory

/-!
# Checked grids and fresh copies

The model follows `compiler/grid.ax`. Dimensions, indices and opaque handles
are checked as unsigned 64-bit words. A descriptor names a nonempty interval
of the live pool. NativeLifetime models shrinking the pool at scalar returns.
The values in that interval can change. Copies
use a forward loop that reads the current memory on each step. We assume
single-threaded execution and disjoint, aligned loader allocations. The
model does not verify which bindings the front end allows to mutate or
which source expressions request a copy. Element words are opaque here.
-/

namespace Axiom.Native.Grid

structure Region where
  first : Nat
  width : Nat
  height : Nat

def Region.area (r : Region) := r.height * r.width

abbrev Shape (w h : Nat) := 0 < w ∧ w ≤ 1048576 ∧ 0 < h ∧ h ≤ 1048576

def Region.valid (r : Region) (used : Nat) :=
  Shape r.width r.height ∧ r.first < used ∧ r.area ≤ used - r.first

theorem shape_guard (w h : Word) :
    Shape w.toNat h.toNat ↔
    0 < w.toInt ∧ w.toInt ≤ 1048576 ∧ 0 < h.toInt ∧ h.toInt ≤ 1048576 := by
  have := w.isLt
  have := h.isLt
  simp only [Shape, BitVec.toInt_eq_toNat_cond]
  split <;> split <;> omega

/-- Multiplication and addition are safe even before comparing the
prospective end with the data limit. -/
theorem area_exact (w h used : Word) (shape : Shape w.toNat h.toNat)
    (limit : used.toNat ≤ 1048576) :
    0 < (w * h).toNat ∧ (w * h).toNat ≤ 2^40 ∧
    (used + w * h).toNat = used.toNat + h.toNat * w.toNat := by
  have small := Nat.mul_le_mul shape.2.1 shape.2.2.2
  have pos := Nat.mul_pos shape.1 shape.2.2.1
  rw [BitVec.toNat_add, BitVec.toNat_mul, Nat.mul_comm h.toNat w.toNat]
  omega

/-- The same bound covers reading a published descriptor and writing
a fresh one. Each entry occupies 32 bytes, including the spare word. -/
theorem descriptor_address (base id : Word) (room : base.toNat + 1048576 ≤ 2^64)
    (inside : id.toNat < 32768) :
    (base + (id <<< 5)).toNat = base.toNat + id.toNat * 32 ∧
    (base + (id <<< 5)).toNat + 31 < base.toNat + 1048576 := by
  rw [BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq]
  omega

def Region.offset (r : Region) (x y : Nat) := y * r.width + x

def Region.index (r : Region) (x y : Word) : Option Nat :=
  if x.toNat < r.width ∧ y.toNat < r.height then
    some (r.first + r.offset x.toNat y.toNat)
  else none

theorem index_guard {r : Region} {used : Nat} (valid : r.valid used) (x y : Word) :
    r.index x y ≠ none ↔
    0 ≤ x.toInt ∧ x.toInt < r.width ∧ 0 ≤ y.toInt ∧ y.toInt < r.height := by
  obtain ⟨_, _, _, _⟩ := valid.1
  have := x.isLt
  have := y.isLt
  have ok : r.index x y ≠ none ↔ x.toNat < r.width ∧ y.toNat < r.height := by
    unfold Region.index
    split <;> simp_all
  rw [ok]
  simp only [BitVec.toInt_eq_toNat_cond]
  split <;> split <;> omega

theorem row_major (r : Region) {x y : Nat} (column : x < r.width) (row : y < r.height) :
    r.offset x y < r.area := by
  have limit := Nat.mul_le_mul_right r.width row
  rw [Nat.succ_mul] at limit
  unfold Region.offset Region.area
  omega

theorem coordinates_unique (r : Region) {x y u v : Nat}
    (left : x < r.width) (right : u < r.width) (eq : r.offset x y = r.offset u v) :
    x = u ∧ y = v := by
  unfold Region.offset at eq
  rcases Nat.lt_trichotomy y v with less | equal | greater
  · have := Nat.mul_le_mul_right r.width less
    rw [Nat.succ_mul] at this
    omega
  · subst v; omega
  · have := Nat.mul_le_mul_right r.width greater
    rw [Nat.succ_mul] at this
    omega

/-- Both targets compute the row-major word number before scaling it.
The descriptor checks are sufficient even without a construction history. -/
def pointer (t : Target) (base : Word) (r : Region) (x y : Word) : Word :=
  let i := y * BitVec.ofNat 64 r.width + x + BitVec.ofNat 64 r.first
  match t with
  | .arm64 => base + (i <<< 3)
  | .x86_64 => base + i * 8#64

theorem cell_address (t : Target) (base : Word) (room : Fits base)
    {r : Region} {used p : Nat} (limit : used ≤ 1048576) (valid : r.valid used)
    (x y : Word) (ok : r.index x y = some p) :
    (pointer t base r x y).toNat = base.toNat + p * 8 ∧ r.first ≤ p ∧
    p < r.first + r.area ∧ base.toNat + p * 8 + 7 < base.toNat + 8388608 := by
  unfold Region.index at ok
  split at ok
  · next inside =>
    have bound := row_major r inside.1 inside.2
    have width := valid.1.2.1
    have start := valid.2.1
    have area := valid.2.2
    simp only [Option.some.injEq, Region.offset] at ok bound
    unfold Fits at room
    cases t <;>
      simp only [pointer, BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
        BitVec.toNat_mul, BitVec.toNat_ofNat, show (8#64).toNat = 8 by decide,
        Nat.mod_eq_of_lt (show r.width < 2^64 by omega)] <;> omega
  · contradiction

/-- The two published counters are the descriptor count and end of data.
No operation removes a descriptor or rewinds either counter. -/
structure Pool where
  entries : List Region
  used : Nat

structure Safe (s : Pool) : Prop where
  count : s.entries.length ≤ 32768
  limit : s.used ≤ 1048576
  inside : ∀ r ∈ s.entries, r.valid s.used
  ordered : ∀ {i j : Nat} {a b : Region}, i < j →
    s.entries[i]? = some a → s.entries[j]? = some b → a.first + a.area ≤ b.first

def empty : Pool := ⟨[], 0⟩

theorem empty_safe : Safe empty := by
  constructor <;> simp [empty]

def lookup (s : Pool) (id : Word) := s.entries[id.toNat]?

/-- An arbitrary input word reaches a descriptor exactly when it is a
nonnegative integer strictly below the published count. Every such
descriptor passes both the shape and the interval checks. -/
theorem handle_guard (s : Pool) (safe : Safe s) (id : Word) :
    (∃ r, lookup s id = some r ∧ r.valid s.used) ↔
    0 ≤ id.toInt ∧ id.toInt < s.entries.length := by
  have count := safe.count
  have := id.isLt
  have test : id.toNat < s.entries.length ↔
      0 ≤ id.toInt ∧ id.toInt < s.entries.length := by
    rw [BitVec.toInt_eq_toNat_cond]; split <;> omega
  rw [← test]
  constructor
  · rintro ⟨r, present, _⟩
    exact (List.getElem?_eq_some_iff.mp present).choose
  · intro within
    exact ⟨_, List.getElem?_eq_getElem within, safe.inside _ (List.getElem_mem within)⟩

def allocate (s : Pool) (w h : Nat) : Option (Word × Pool) :=
  if s.entries.length < 32768 ∧ Shape w h ∧ s.used + h * w ≤ 1048576 then
    some (BitVec.ofNat 64 s.entries.length,
      ⟨s.entries ++ [⟨s.used, w, h⟩], s.used + h * w⟩)
  else none

theorem allocation_limit (s : Pool) (w h : Nat) :
    allocate s w h = none ↔
    32768 ≤ s.entries.length ∨ ¬ Shape w h ∨ 1048576 < s.used + h * w := by
  unfold allocate
  split <;> simp only [Shape, reduceCtorEq] at * <;> simp <;> omega

variable {s next : Pool} {id : Word} {w h : Nat}

/-- Appending one descriptor preserves the bounds of all older grids.
The new grid begins after every previously owned word. -/
theorem safe_allocation (safe : Safe s) (ok : allocate s w h = some (id, next)) :
    Safe next := by
  unfold allocate at ok
  split at ok
  · next available =>
    simp only [Option.some.injEq, Prod.mk.injEq] at ok
    obtain ⟨rfl, rfl⟩ := ok
    have positive := Nat.mul_pos available.2.1.2.2.1 available.2.1.1
    constructor
    · simp; omega
    · exact available.2.2
    · intro r member
      change r.valid (s.used + h * w)
      simp only [List.mem_append, List.mem_singleton] at member
      rcases member with old | rfl
      · obtain ⟨shape, start, size⟩ := safe.inside r old
        exact ⟨shape, by omega, by omega⟩
      · exact ⟨available.2.1, by simpa using positive, by simp [Region.area]⟩
    · intro i j a b earlier first second
      have last := (List.getElem?_eq_some_iff.mp second).choose
      simp only [List.length_append, List.length_cons, List.length_nil] at last
      rw [List.getElem?_append_left (by omega)] at first
      by_cases old : j < s.entries.length
      · rw [List.getElem?_append_left old] at second
        exact safe.ordered earlier first second
      · rw [show j = s.entries.length by omega] at second
        simp at second
        subst b
        obtain ⟨_, start, size⟩ := safe.inside a (List.mem_of_getElem? first)
        change a.first + a.area ≤ s.used
        omega
  · contradiction

theorem fresh_allocation (ok : allocate s w h = some (id, next)) :
    id.toNat = s.entries.length ∧ lookup s id = none ∧
    lookup next id = some ⟨s.used, w, h⟩ ∧ next.used = s.used + h * w ∧
    s.entries <+: next.entries := by
  unfold allocate at ok
  split at ok
  · simp only [Option.some.injEq, Prod.mk.injEq] at ok
    obtain ⟨rfl, rfl⟩ := ok
    simp [lookup, BitVec.toNat_ofNat,
      Nat.mod_eq_of_lt (show s.entries.length < 2^64 by omega)]
  · contradiction

inductive Grows : Pool → Pool → Prop where
  | refl : Grows p p
  | add {handle : Word} (previous : Grows p t)
      (ok : allocate t a b = some (handle, result)) : Grows p result

/-- Arbitrary successful allocations preserve old descriptors and disjoint
intervals. Values can change independently of descriptor history. -/
theorem permanent (safe : Safe s) (steps : Grows s next) :
    Safe next ∧ ∀ handle r, lookup s handle = some r → lookup next handle = some r := by
  induction steps with
  | refl => exact ⟨safe, fun _ _ ok => ok⟩
  | add previous ok ih =>
    refine ⟨safe_allocation ih.1 ok, ?_⟩
    intro handle r prior
    have grows := (fresh_allocation ok).2.2.2.2
    obtain ⟨inside, val⟩ := List.getElem?_eq_some_iff.mp (ih.2 handle r prior)
    have same := List.prefix_iff_getElem?.mp grows handle.toNat inside
    rw [val] at same
    exact same

theorem distinct_regions {i j : Word} {a b : Region}
    (safe : Safe s) (left : lookup s i = some a) (right : lookup s j = some b)
    (different : i ≠ j) :
    a.first + a.area ≤ b.first ∨ b.first + b.area ≤ a.first := by
  rcases Nat.lt_trichotomy i.toNat j.toNat with lt | eq | gt
  · exact .inl (safe.ordered lt left right)
  · exact False.elim (different (BitVec.eq_of_toNat_eq eq))
  · exact .inr (safe.ordered gt right left)

/-- The fill loop either repeats one word or reads successive source
words. Each read observes the current memory, including earlier stores. -/
inductive Initial where
  | constant (v : Word)
  | copy (src : Nat)

def Initial.value (u : Initial) (m : Memory) (i : Nat) :=
  match u with
  | .constant v => v
  | .copy src => m (src + i)

def Initial.ready (u : Initial) (dst n : Nat) :=
  match u with
  | .constant _ => True
  | .copy src => src + n ≤ dst

def fill (u : Initial) (dst : Nat) (before : Memory) : Nat → Memory
  | 0 => before
  | n + 1 =>
    let m := fill u dst before n
    written m (dst + n) (u.value m n)

theorem fill_exact (u : Initial) (dst : Nat) (before : Memory) (n : Nat)
    (ready : u.ready dst n) (k : Nat) :
    fill u dst before n k =
      if dst ≤ k ∧ k < dst + n then u.value before (k - dst) else before k := by
  induction n generalizing k with
  | zero => rw [fill, if_neg (by omega)]
  | succ n ih =>
    have prior : u.ready dst n := by
      cases u <;> simp only [Initial.ready] at * <;> first | trivial | omega
    have value : u.value (fill u dst before n) n = u.value before n := by
      cases u with
      | constant => rfl
      | copy src =>
        simp only [Initial.ready] at ready
        rw [Initial.value, ih prior, if_neg (by omega)]
        rfl
    rw [fill]
    simp only [written, value]
    split
    · next eq => rw [if_pos (by omega), eq, Nat.add_sub_cancel_left]
    · rw [ih prior]
      split <;> split <;> first | rfl | omega

/-- Every step of an accepted fill or copy writes the new interval. A
copy reads only the source region and never a word it just overwrote. -/
theorem copy_bounds {src : Region} {old : Word} (safe : Safe s)
    (live : lookup s old = some src)
    (ok : allocate s src.width src.height = some (id, next))
    (i : Nat) (inside : i < src.area) :
    src.first + i < s.used ∧ s.used ≤ s.used + i ∧
    s.used + i < next.used ∧ next.used ≤ 1048576 := by
  obtain ⟨_, start, size⟩ := safe.inside src (List.mem_of_getElem? live)
  have length := (fresh_allocation ok).2.2.2.1
  have := (safe_allocation safe ok).limit
  unfold Region.area at *
  omega

theorem fill_result (safe : Safe s) (ok : allocate s w h = some (id, next))
    (before : Memory) (v : Word) :
    let after := fill (.constant v) s.used before (h * w)
    (∀ k, k < s.used → after k = before k) ∧
    (∀ k, k < h * w → s.used + k < 1048576 ∧ after (s.used + k) = v) := by
  have length := (fresh_allocation ok).2.2.2.1
  have := (safe_allocation safe ok).limit
  constructor
  · intro k smaller; rw [fill_exact (.constant v) _ _ _ trivial, if_neg (by omega)]
  · intro k inside
    refine ⟨by omega, ?_⟩
    rw [fill_exact (.constant v) _ _ _ trivial, if_pos (by omega)]
    rfl

/-- A completed copy now has its own handle, preserves all earlier
words and reproduces every cell, including identical failures for
out-of-bounds coordinates. -/
theorem copy_result {src : Region} {old : Word} (safe : Safe s)
    (live : lookup s old = some src)
    (ok : allocate s src.width src.height = some (id, next)) (before : Memory) :
    let dst : Region := ⟨s.used, src.width, src.height⟩
    let after := fill (.copy src.first) s.used before src.area
    old ≠ id ∧ lookup next id = some dst ∧ lookup next old = some src ∧
    (∀ k, k < s.used → after k = before k) ∧
    ∀ x y, (dst.index x y).map after = (src.index x y).map before := by
  obtain ⟨_, start, size⟩ := safe.inside src (List.mem_of_getElem? live)
  have ready : (Initial.copy src.first).ready s.used src.area := by
    rw [Initial.ready]; omega
  obtain ⟨_, unused, published, _, _⟩ := fresh_allocation ok
  have stable := (permanent safe (.add .refl ok)).2 old src live
  refine ⟨?_, published, stable, ?_, ?_⟩
  · rintro rfl
    rw [live] at unused
    contradiction
  · intro k smaller; rw [fill_exact _ _ _ _ ready, if_neg (by omega)]
  · intro x y
    simp only [Region.index]
    split
    · next inside =>
      have bound := row_major src inside.1 inside.2
      simp only [Region.offset, Option.map_some] at bound ⊢
      rw [fill_exact _ _ _ _ ready, if_pos (by omega), Nat.add_sub_cancel_left]
      rfl
    · rfl

private theorem owns {r : Region} {x y : Word} {k : Nat}
    (selected : r.index x y = some k) : r.first ≤ k ∧ k < r.first + r.area := by
  unfold Region.index at selected
  split at selected
  · next inside =>
    have := row_major r inside.1 inside.2
    rw [Option.some.injEq] at selected
    omega
  · contradiction

/-- Applies in either direction between an original and its copy, or
any other distinct handles, including after subsequent allocations. -/
theorem write_isolated {a b : Region} {i j x y u v : Word} {p q : Nat}
    (safe : Safe s) (left : lookup s i = some a) (right : lookup s j = some b)
    (different : i ≠ j) (writeAt : a.index x y = some p) (readAt : b.index u v = some q)
    (before : Memory) (value : Word) : written before p value q = before q := by
  have separate := distinct_regions safe left right different
  have := owns writeAt
  have := owns readAt
  exact if_neg (by omega)

/-- For one outer grid in `each`, the pending choice in
`compiler/matrices.ax` begins at 0. A diagonal write permits either
axis. A non-diagonal write fixes the choice for every subsequent write.
The flags denote direct uses of the loop variable, after name resolution. -/
structure Site where
  column : Bool
  row : Bool

def mark (axis : Nat) (site : Site) : Option Nat :=
  let c := site.column.toNat
  let r := site.row.toNat
  if c + r = 0 ∨ (axis = 1 ∧ c = 0) ∨ (axis = 2 ∧ r = 0) then none
  else if axis = 0 ∧ c + r = 1 then some (c + 2 * r) else some axis

inductive Accepted : List Site → Nat → Prop where
  | start : Accepted [] 0
  | add (prior : Accepted sites axis) (step : mark axis site = some finalAxis) :
      Accepted (site :: sites) finalAxis

/-- The accumulator retains a common axis across all writes to one grid.
A zero accumulator means all writes have been diagonal. -/
theorem fixed_axis {sites : List Site} {axis : Nat} (ok : Accepted sites axis) :
    axis ≤ 2 ∧ (axis ≠ 2 → ∀ site ∈ sites, site.column = true) ∧
    (axis ≠ 1 → ∀ site ∈ sites, site.row = true) := by
  induction ok with
  | start => simp
  | @add sites prior site finalAxis accepted step ih =>
    obtain ⟨c, r⟩ := site
    have small : prior = 0 ∨ prior = 1 ∨ prior = 2 := by omega
    rcases small with rfl | rfl | rfl <;> cases c <;> cases r <;>
      simp [mark] at step <;> subst finalAxis <;> simp_all

/-- A marked axis fixes that coordinate in any execution of the site.
Non-marked coordinates may be different expressions in different rounds. -/
def Selects (site : Site) (round x y : Word) :=
  (site.column = true → x = round) ∧ (site.row = true → y = round)

/-- Two distinct rounds of an accepted loop cannot write the same
word of the same checked grid. This places no constraint on reads. -/
theorem rounds_disjoint {sites : List Site} {axis : Nat} {a b : Site}
    (ok : Accepted sites axis) (left : a ∈ sites) (right : b ∈ sites)
    {i j x y u v : Word} (different : i ≠ j)
    (first : Selects a i x y) (second : Selects b j u v)
    {r : Region} {p q : Nat} (one : r.index x y = some p) (two : r.index u v = some q) :
    p ≠ q := by
  rintro rfl
  unfold Region.index at one two
  split at one <;> try contradiction
  next firstInside =>
    split at two <;> try contradiction
    next secondInside =>
      rw [Option.some.injEq] at one two
      obtain ⟨columns, rows⟩ := coordinates_unique r firstInside.1 secondInside.1
        (Nat.add_left_cancel (one.trans two.symm))
      obtain ⟨_, c, h⟩ := fixed_axis ok
      apply different
      by_cases column : axis ≠ 2
      · rw [← first.1 (c column a left), ← second.1 (c column b right)]
        exact BitVec.eq_of_toNat_eq columns
      · have row : axis ≠ 1 := by omega
        rw [← first.2 (h row a left), ← second.2 (h row b right)]
        exact BitVec.eq_of_toNat_eq rows

end Axiom.Native.Grid
