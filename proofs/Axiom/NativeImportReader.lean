import Axiom.NativeDocumentWalk

/-!
# Directory imports in compiler/import-reader.ax and import-input.ax

A group here already has token boundaries. An invalid child includes a
failed alias or a rejected path. Folder bytes include the final separator.
The model compares a growing prefix buffer and a saved byte count with
qualification in a tree of immutable names. Emission is observable only
after validation of the whole group. Tokenization, decoding, file access
and the output adapters are separate assumptions.
-/

namespace Axiom.Native.ImportReader

structure Frame where
  close : Nat
  base : Nat
  path : Nat

abbrev Store := Nat → Nat
def slot (depth : Nat) := 1975267 + (depth - 1) * 3

def save (m : Store) (depth : Nat) (f : Frame) : Store :=
  fun i => if i = slot depth then f.close else
    if i = slot depth + 1 then f.base else
    if i = slot depth + 2 then f.path else m i

def restore (m : Store) (depth : Nat) : Frame :=
  ⟨m (slot depth), m (slot depth + 1), m (slot depth + 2)⟩

/-- The active group has no saved row. Only depths 1 through 31
suspend a parent. None of those 93 cells overlaps a scope flag. -/
theorem frame_bounds {d : Nat} (lo : 1 ≤ d) (hi : d < 32) :
    DocumentWalk.slot 128 < slot d ∧ slot d + 2 ≤ 1975359 ∧
    slot d + 2 < 1985010 := by
  unfold DocumentWalk.slot slot
  omega

theorem roundtrip (m : Store) (d : Nat) (f : Frame) :
    restore (save m d f) d = f := by
  simp [restore, save]

/-- A subtree can write the same deeper row many times. -/
inductive Deeper (d : Nat) (initial : Store) : Store → Prop where
  | start : Deeper d initial initial
  | write {m level f} : Deeper d initial m → d < level → level < 32 →
      Deeper d initial (save m level f)

theorem no_clobber {d : Nat} (lo : 1 ≤ d) {m later : Store}
    (writes : Deeper d m later) : restore later d = restore m d := by
  induction writes with
  | start => rfl
  | @write current level f _ deeper _ ih =>
    have gap : slot d + 2 < slot level := by unfold slot; omega
    have keep (i : Nat) (hi : i ≤ slot d + 2) : save current level f i = current i := by
      simp [save, show i ≠ slot level by omega, show i ≠ slot level + 1 by omega,
        show i ≠ slot level + 2 by omega]
    rw [← ih]
    simp only [restore, keep _ (show slot d ≤ slot d + 2 by omega),
      keep _ (show slot d + 1 ≤ slot d + 2 by omega), keep _ (Nat.le_refl _)]

theorem resume_parent {d : Nat} (lo : 1 ≤ d) {m later : Store} {f : Frame}
    (writes : Deeper d (save m d f) later) : restore later d = f :=
  (no_clobber lo writes).trans (roundtrip m d f)

abbrev Path := List UInt8

inductive Group where
  | invalid
  | file (name : Path)
  | pair (left right : Group)
  | folder (name : Path) (children : Group)

/-- Start at depth 1. The check precedes each descent. -/
def accepts : Group → Nat → Bool
  | .invalid, _ => false
  | .file _, _ => true
  | .pair a b, d => accepts a d && accepts b d
  | .folder _ children, d => decide (d < 32) && accepts children (d + 1)

def wrap (name : Path) : List Path → Group
  | [] => .file name
  | dir :: rest => .folder dir (wrap name rest)

theorem depth_limit (name : Path) (dirs : List Path) (d : Nat) (entry : d ≤ 32) :
    accepts (wrap name dirs) d = true ↔ d + dirs.length ≤ 32 := by
  induction dirs generalizing d with
  | nil => simp [accepts, wrap, entry]
  | cons dir dirs ih =>
    by_cases below : d < 32
    · simp [wrap, accepts, below, ih (d + 1) below]
      omega
    · simp [wrap, accepts, below]
      omega

def qualify : Group → Path → List Path
  | .invalid, _ => []
  | .file name, parent => [parent ++ name]
  | .pair a b, parent => qualify a parent ++ qualify b parent
  | .folder name children, parent => qualify children (parent ++ name)

/-- Only the saved length is restored between siblings. The previous
child's suffix may still occupy the rest of the scratch buffer. -/
def stage : Group → Nat → Nat → Path → List Path → Option (Path × List Path)
  | .invalid, _, _, _, _ => none
  | .file name, _, n, buf, seen =>
      let full := buf.take n ++ name
      some (full, seen ++ [full])
  | .pair a b, d, n, buf, seen => do
      let (after, items) ← stage a d n buf seen
      stage b d n after items
  | .folder name children, d, n, buf, seen =>
      if d < 32 then
        let sub := buf.take n ++ name
        stage children (d + 1) sub.length sub seen
      else none

/-- Every accepted subtree leaves its original prefix intact, appends
all and only the qualified leaves in source order, and keeps duplicates.
A failure discards even the complete siblings accumulated before it. -/
theorem stage_spec (g : Group) (d : Nat) (parent extra : Path) (seen : List Path) :
    let result := stage g d parent.length (parent ++ extra) seen
    if accepts g d then
      ∃ tail, result = some (parent ++ tail, seen ++ qualify g parent)
    else result = none := by
  induction g generalizing d parent extra seen with
  | invalid => simp [stage, accepts]
  | file name =>
    simp only [accepts, if_true, stage, List.take_left, qualify]
    exact ⟨name, rfl⟩
  | pair a b left right =>
    have first := left d parent extra seen
    cases ha : accepts a d with
    | false =>
      simp [ha] at first
      simp [stage, accepts, ha, first]
    | true =>
      simp only [ha, if_true] at first
      obtain ⟨tail, eq⟩ := first
      simpa [stage, accepts, ha, eq, qualify, List.append_assoc] using
        right d parent tail (seen ++ qualify a parent)
  | folder name children ih =>
    by_cases depth : d < 32
    · have sub := ih (d + 1) (parent ++ name) [] seen
      cases ha : accepts children (d + 1) with
      | false =>
        simp [ha] at sub
        simp [accepts, depth, stage, ha, sub]
      | true =>
        simp only [ha, if_true, List.append_nil] at sub
        obtain ⟨tail, eq⟩ := sub
        simp only [accepts, depth, decide_true, Bool.true_and, ha, if_true, stage,
          List.take_left, qualify, eq]
        exact ⟨name ++ tail, by simp [List.append_assoc]⟩
    · simp [accepts, depth, stage]

def published (g : Group) (root : Path) :=
  match stage g 1 root.length root [] with
  | none => []
  | some (_, items) => items

theorem all_or_none (g : Group) (root : Path) :
    published g root = if accepts g 1 then qualify g root else [] := by
  have h := stage_spec g 1 root [] []
  cases valid : accepts g 1 with
  | false =>
    simp [valid] at h
    simp [published, h]
  | true =>
    simp only [valid, if_true, List.append_nil, List.nil_append] at h
    obtain ⟨tail, eq⟩ := h
    simp [published, eq]

end Axiom.Native.ImportReader
