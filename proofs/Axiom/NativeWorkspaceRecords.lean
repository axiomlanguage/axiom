import Axiom.NativeProjectLayout

/-!
# Per-file workspace records in the input store

A file first receives the available fixed records. When that table
fills, the current file can use a suffix after the source sentinels.
Subsequent files keep all their rows after their own input. The index
owns the resulting cells until reporting ends. Project packing and
commands with a fixed map never see the extra rows.

Assume a validated file range and a cursor beyond all earlier live
data, including any settings snapshot. The model takes the number of
records as input. A failed space check must interrupt the report.
-/

namespace Axiom.Native.WorkspaceRecords

abbrev base := 2000010
abbrev stop := 2048498
abbrev ceiling := 1940000

/-- One file. The start of an empty segment is immaterial. -/
structure File where
  top : Nat
  fixed : Nat
  tailStart : Nat
  extra : Nat
  present : 0 < fixed + extra
  high : base ≤ top ∧ top + 8 * fixed ≤ stop
  low : 1 ≤ tailStart ∧ tailStart + 8 * extra ≤ ceiling
  splitAt : 0 < fixed → 0 < extra → top + 8 * fixed = stop

def length (f : File) := f.fixed + f.extra
def pos (f : File) (i : Nat) :=
  if i < f.fixed ∨ f.extra = 0 then f.top + 8*i
  else f.tailStart + 8 * (i - f.fixed)

def limit (f : File) := pos f (length f)

/-- Value of 1985107 only matters when this file crosses the boundary. -/
def Saved (f : File) (jump : Nat) : Prop :=
  0 < f.fixed → 0 < f.extra → jump = f.tailStart

def advance (jump finish p : Nat) :=
  if p = 2048490 ∧ finish < base then jump else p + 8

def owns (jump start finish p : Nat) : Prop :=
  if start < finish then start ≤ p ∧ p < finish
  else (start ≤ p ∧ p < stop) ∨ (jump ≤ p ∧ p < finish)

theorem fixed_table (i : Nat) :
    (base + 8*i + 8 ≤ 2048500 ↔ i < 6061) ∧
    base + 8*6061 = stop ∧ stop < 2048500 := by
  unfold base stop
  omega

/-- Allocate the largest available prefix. The rest is charged to
unused input cells. If both are used, the prefix reaches stop. -/
theorem allocate (taken next n : Nat) (valid : taken ≤ 6061)
    (afterText : 1 ≤ next) (nonempty : 0 < n)
    (fits : next + 8 * (n - (6061 - taken)) ≤ ceiling) :
    ∃ f : File, f.top = base + 8*taken ∧ f.tailStart = next ∧
      length f = n ∧ f.fixed = min n (6061 - taken) ∧
      f.extra = n - (6061 - taken) := by
  refine ⟨⟨base + 8*taken, min n (6061 - taken), next, n - (6061 - taken),
    by omega, ?_, ⟨afterText, fits⟩, ?_⟩, rfl, rfl, ?_, rfl, rfl⟩
  · unfold base stop; omega
  · unfold base stop; omega
  · simp only [length]; omega

theorem endpoints (f : File) :
    pos f 0 = (if f.fixed = 0 then f.tailStart else f.top) ∧
    limit f = (if f.extra = 0 then f.top + 8 * f.fixed else f.tailStart + 8 * f.extra) ∧
    (limit f < base ↔ 0 < f.extra) := by
  have h := f.high
  have l := f.low
  have n := f.present
  unfold limit pos length
  unfold ceiling base stop at *
  repeat' first | omega | split

theorem address (f : File) (i : Nat) (valid : i < length f) :
    (base ≤ pos f i ∧ pos f i + 8 ≤ stop) ∨
    (f.tailStart ≤ pos f i ∧ pos f i + 8 ≤ f.tailStart + 8 * f.extra ∧
      pos f i + 8 ≤ ceiling) := by
  have h := f.high
  have l := f.low
  unfold length at valid
  unfold pos
  split <;> omega

theorem disjoint (f : File) (i j : Nat) (left : i < length f) (right : j < length f)
    (a b : Fin 8) :
    pos f i + a.val = pos f j + b.val ↔ i = j ∧ a = b := by
  have h := f.high
  have l := f.low
  unfold length at left right
  simp only [pos, Fin.ext_iff]
  unfold ceiling stop base at *
  repeat' first | omega | split

theorem step (f : File) (jump i : Nat) (saved : Saved f jump) (valid : i < length f) :
    advance jump (limit f) (pos f i) = pos f (i+1) := by
  have h := f.high
  have l := f.low
  have splitAt := f.splitAt
  have endLow := (endpoints f).2.2
  unfold Saved at saved
  unfold length at valid
  unfold advance pos
  unfold ceiling base stop at *
  repeat' first | omega | split

def walk (jump finish start : Nat) : Nat → Nat
  | 0 => start
  | n+1 => advance jump finish (walk jump finish start n)

/-- Iterating the native cursor visits every logical record in order,
even if the root is the last fixed record. -/
theorem iteration (f : File) (jump i : Nat) (saved : Saved f jump) (valid : i ≤ length f) :
    walk jump (limit f) (pos f 0) i = pos f i := by
  induction i with
  | zero => rfl
  | succ i ih =>
    rw [walk, ih (by omega), step f jump i saved (by omega)]

theorem membership (f : File) (jump p : Nat) (saved : Saved f jump) :
    owns jump (pos f 0) (limit f) p ↔
      (f.top ≤ p ∧ p < f.top + 8*f.fixed) ∨
      (f.tailStart ≤ p ∧ p < f.tailStart + 8*f.extra) := by
  have h := f.high
  have l := f.low
  have n := f.present
  have splitAt := f.splitAt
  unfold Saved at saved
  rw [(endpoints f).1, (endpoints f).2.1]
  unfold owns
  unfold ceiling base stop at *
  repeat' first | omega | split

theorem exit_exact (f : File) (jump i : Nat) (saved : Saved f jump) (valid : i ≤ length f) :
    (walk jump (limit f) (pos f 0) i = limit f ↔ i = length f) ∧
    (owns jump (pos f 0) (limit f) (walk jump (limit f) (pos f 0) i) ↔ i < length f) := by
  rw [iteration f jump i saved valid, membership f jump _ saved, (endpoints f).2.1]
  have h := f.high
  have l := f.low
  unfold pos length at *
  unfold ceiling base stop at *
  repeat' first | omega | split

theorem preserved (f : File) (i : Nat) (field : Fin 8) (valid : i < length f)
    (endByte : Nat) (sentinels : endByte + 3 ≤ f.tailStart) :
    endByte + 2 < pos f i + field.val ∧ pos f i + field.val < 2048500 ∧
    (pos f i + field.val < f.tailStart + 8*f.extra ∨ base ≤ pos f i + field.val) := by
  have h := address f i valid
  have l := f.low
  unfold ceiling base stop at *
  omega

theorem distinct_files (f g : File) (i j : Nat) (a b : Fin 8)
    (left : i < length f) (right : j < length g)
    (fixedOrder : f.top + 8*f.fixed ≤ g.top)
    (inputOrder : f.tailStart + 8*f.extra ≤ g.tailStart) :
    pos f i + a.val ≠ pos g j + b.val := by
  have h := f.high
  have l := f.low
  have h' := g.high
  have l' := g.low
  unfold length at left right
  unfold pos
  unfold ceiling base stop at *
  repeat' first | omega | split

theorem unique_crossing (f g : File) (prefixOrder : f.top + 8*f.fixed ≤ g.top)
    (head : 0 < f.fixed) (tailPart : 0 < f.extra) : g.fixed = 0 := by
  have full := f.splitAt head tailPart
  have bound := g.high
  omega

/-- The lookupRank adapter changes only the measure of termination.
The fixed table has lower ranks even though its addresses are higher. -/
def rank (p : Nat) : Nat :=
  if 0 < p ∧ p < ceiling then p + stop else p

theorem rank_bounds (f : File) (i : Nat) (row : i < length f) :
    rank 0 = 0 ∧ 0 < rank (pos f i) ∧ rank (pos f i) < 2^63 := by
  have bounds := address f i row
  have positive := f.low
  unfold rank ceiling base stop at *
  repeat' first | omega | split

theorem rank_order (f : File) (i j : Nat) (left : i < length f) (right : j < length f) :
    rank (pos f i) < rank (pos f j) ↔ i < j := by
  have h := f.high
  have l := f.low
  unfold length at left right
  unfold rank pos
  unfold ceiling stop base at *
  repeat' first | omega | split

theorem crossing_parent (f : File) (parent child : Nat) (saved : parent < f.fixed)
    (after : f.fixed ≤ child) (live : child < length f) :
    pos f child < pos f parent ∧ rank (pos f parent) < rank (pos f child) := by
  have valid : parent < length f := by omega
  refine ⟨?_, (rank_order f _ _ valid live).mpr (by omega)⟩
  have h := f.high
  have l := f.low
  unfold length at live
  unfold pos ceiling base at *
  repeat' first | omega | split

end Axiom.Native.WorkspaceRecords
