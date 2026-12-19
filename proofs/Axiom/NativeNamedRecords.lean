import Axiom.NativeRecords

/-!
# Packed, immutable record constants

Model recordSpace, namedEnd, namedField and readNamedRecord in
compiler/named-records.ax. Descriptors use three words per field. Each
scalar leaf of a named instance uses a type tag and a payload word.
All addresses below are word indices. The model starts at a validated
record tree, with field paths, widths and scalar encodings already known.
It does not implement parsing or the emission of individual constants.
-/

namespace Axiom.Native.Record.Named

def allocate (cursor size : Nat) : Option (Nat × Nat) :=
  let first := if cursor = 0 then 348305 else cursor
  if 348305 ≤ first ∧ 1 ≤ size ∧ first + size ≤ 350000 then
    some (first, first + size)
  else none

theorem allocated {cursor size first last : Nat}
    (h : allocate cursor size = some (first, last)) :
    348305 ≤ first ∧ cursor ≤ first ∧ 1 ≤ size ∧
    last = first + size ∧ last ≤ 350000 := by
  unfold allocate at h
  dsimp only at h
  generalize he : (if cursor = 0 then 348305 else cursor) = start at h
  split at h
  · have same := Option.some.inj h
    have x := congrArg Prod.fst same
    have y := congrArg Prod.snd same
    dsimp only at x y
    split at he <;> omega
  · contradiction

theorem fresh {cursor a b first middle next last : Nat}
    (left : allocate cursor a = some (first, middle))
    (right : allocate middle b = some (next, last)) :
    first + a ≤ next ∧ next + b ≤ 350000 := by
  have := allocated left
  have := allocated right
  omega

theorem capacity : allocate 0 3 = some (348305, 348308) ∧
    allocate 348308 (846 * 2) = some (348308, 350000) ∧
    allocate 350000 2 = none ∧ allocate 348308 (847 * 2) = none := by decide

/-- The runtime uses signed subtraction in the guard. The mathematical
bound is on the exclusive end, including both words of the last leaf. -/
def fits (n first limit : Nat) : Prop :=
  1 ≤ n ∧ n ≤ 31 ∧ 348305 ≤ first ∧ limit ≤ 350000 ∧ first + 2 * n ≤ limit

theorem guard (n first limit : Nat) :
    fits n first limit ↔
    1 ≤ n ∧ n ≤ 31 ∧ 348305 ≤ first ∧ limit ≤ 350000 ∧
      (first : Int) ≤ (limit : Int) - 2 * (n : Int) := by
  unfold fits
  omega

theorem width_positive (t : Tree) : 1 ≤ width t := by
  induction t <;> simp only [width] <;> omega

theorem projection {tree part : Tree} {path : List Bool} {i first limit : Nat}
    (whole : fits (width tree) first limit) (p : Path tree path i part) :
    fits (width part) (first + 2 * i) (first + 2 * width tree) ∧
    first + 2 * (i + width part) ≤ limit := by
  have := within_record p
  have := width_positive part
  unfold fits at *
  omega

theorem leaf_words {tree part : Tree} {path : List Bool} {i first limit j : Nat}
    (whole : fits (width tree) first limit) (p : Path tree path i part)
    (inside : j < width part) :
    let tag := first + 2 * i + 2 * j
    348304 < tag ∧ tag + 1 < limit ∧ tag + 1 < 350000 ∧
    (flatten tree)[i + j]? = (flatten part)[j]? := by
  have := projection whole p
  unfold fits at *
  dsimp only
  refine ⟨by omega, by omega, by omega, ?_⟩
  exact flatten_exact p j inside

/-- Reuse the local record copy algorithm without its 32-slot frame
bound. The target here is the compiler's declaration area. -/
theorem copy_interval (src dst : Nat) (before : Nat → Word) (n : Nat)
    (freshArea : src + n ≤ dst) (k : Nat) :
    copy src dst before n k =
      if dst ≤ k ∧ k < dst + n then before (src + (k - dst)) else before k := by
  induction n generalizing k with
  | zero => rw [copy, if_neg (by omega)]
  | succ n ih =>
    rw [copy]
    simp only [written]
    split
    · next eq =>
      rw [ih (by omega), if_neg (by omega), if_pos (by omega),
        eq, Nat.add_sub_cancel_left]
    · rw [ih (by omega)]
      split <;> split <;> first | rfl | omega

theorem copy_pair {src dst limit n j : Nat} (before : Nat → Word)
    (source : fits n src dst) (target : fits n dst limit) (inside : j < n) :
    let after := copy src dst before (2 * n)
    after (dst + 2 * j) = before (src + 2 * j) ∧
    after (dst + 2 * j + 1) = before (src + 2 * j + 1) ∧
    dst + 2 * j + 1 < limit ∧
    ∀ k, k < dst ∨ limit ≤ k → after k = before k := by
  unfold fits at *
  dsimp only
  have ok : src + 2 * n ≤ dst := by omega
  rw [copy_interval _ _ _ _ ok, if_pos (by omega), Nat.add_sub_cancel_left]
  rw [copy_interval _ _ _ _ ok, if_pos (by omega)]
  refine ⟨rfl, ?_, by omega, ?_⟩
  · congr 1
    omega
  · intro k outside
    rw [copy_interval _ _ _ _ ok, if_neg (by omega)]

end Axiom.Native.Record.Named
