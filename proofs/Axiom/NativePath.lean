import Axiom.NativeArguments

/-!
# Workspace paths as sequences of bytes

This model separates lexical normalization in `compiler/workspace-paths.ax`
from the independent component check on the final path in `workspace-io.ax`.
The caller supplies the enclosing directory of a source file, or the
empty path for the entry point. A slash is the only separator. There is
no decoding of percent escapes. Import selection, extension checks and
mapping of standard modules precede or further restrict this model.
-/

namespace Axiom.Native.Path

abbrev Parts := List Bytes
abbrev slash := 47#8
abbrev dot : Bytes := [46#8]
abbrev parent : Bytes := [46#8, 46#8]

/-- The runtime accepts nonempty individual names. A separator belongs
between names, never within one. -/
def clean (name : Bytes) : Bool :=
  !name.isEmpty && name != dot && name != parent &&
  name.all (fun c => c != 0#8 && c != 92#8 && c != slash)

def Clean (parts : Parts) := ∀ name ∈ parts, clean name = true

theorem component (name : Bytes) :
    clean name = true ↔ name ≠ [] ∧ name ≠ dot ∧ name ≠ parent ∧
    ∀ c ∈ name, c ≠ 0#8 ∧ c ≠ 92#8 ∧ c ≠ slash := by
  simp [clean, and_assoc]

/-- Keep empty fields, so a leading, trailing or repeated slash is
visible to the runtime validator. The normalizer can discard inner
empty fields separately. -/
def split : Bytes → Bytes × Parts
  | [] => ([], [])
  | c :: rest =>
    let (head, tail) := split rest
    if c = slash then ([], head :: tail) else (c :: head, tail)

def pieces (raw : Bytes) : Parts := (split raw).1 :: (split raw).2

def render : Parts → Bytes
  | [] => []
  | [name] => name
  | name :: next :: rest => name ++ slash :: render (next :: rest)

private theorem split_name (name rest : Bytes) (noSlash : slash ∉ name) :
    split (name ++ rest) = (name ++ (split rest).1, (split rest).2) := by
  induction name with
  | nil => simp
  | cons c cs ih =>
    simp only [List.mem_cons, not_or] at noSlash
    simp [split, ih noSlash.2, Ne.symm noSlash.1]

private theorem clean_name {name : Bytes} (ok : clean name = true) : slash ∉ name := by
  intro contains
  exact ((component name).mp ok).2.2.2 slash contains |>.2.2 rfl

theorem render_pieces (raw : Bytes) : render (pieces raw) = raw := by
  induction raw with
  | nil => rfl
  | cons c rest ih =>
    unfold pieces at *
    cases eq : split rest with
    | mk head tail =>
      rw [eq] at ih
      by_cases sep : c = slash
      · subst c
        simp [split, eq, render, ih]
      · cases tail <;> simp [split, eq, render, sep] at ih ⊢ <;> exact ih

theorem pieces_render (parts : Parts) (nonempty : parts ≠ []) (ok : Clean parts) :
    pieces (render parts) = parts := by
  induction parts with
  | nil => contradiction
  | cons name rest ih =>
    have free := clean_name (ok name (by simp))
    cases rest with
    | nil =>
      have one := split_name name [] free
      simp [split] at one
      simp [render, pieces, one]
    | cons next tail =>
      have tailOk := ih (by simp) (fun n h => ok n (by simp [h]))
      rw [render, pieces, split_name _ _ free, split]
      simpa [pieces] using congrArg (name :: ·) tailOk

def check (raw : Bytes) : Option Parts :=
  let parts := pieces raw
  if parts.all clean then some parts else none

/-- Exact acceptance excludes missing names and hidden separators. -/
theorem check_exact (raw : Bytes) (parts : Parts) :
    check raw = some parts ↔ parts ≠ [] ∧ Clean parts ∧ raw = render parts := by
  constructor
  · intro accepted
    simp only [check] at accepted
    split at accepted
    · next valid =>
      obtain rfl := Option.some.inj accepted
      exact ⟨by simp [pieces], List.all_eq_true.mp valid, (render_pieces raw).symm⟩
    · contradiction
  · rintro ⟨nonempty, valid, rfl⟩
    simp [check, pieces_render parts nonempty valid, List.all_eq_true.mpr valid]

/-- The high-level loader additionally rejects control bytes and colons. -/
def ordinary (name : Bytes) : Bool :=
  clean name && name.all (fun c => decide (31 < c.toNat) && c != 58#8 && c != 127#8)

private theorem ordinary_clean {name : Bytes} (ok : ordinary name) : clean name := by
  simp only [ordinary, Bool.and_eq_true] at ok
  exact ok.1

/-- The directory stack has its newest component at the head. Testing
the encoded length on each push prevents oversized temporary paths. -/
def step (stack : Parts) (name : Bytes) : Option Parts :=
  if name = [] ∨ name = dot then some stack
  else if name = parent then stack.tail?
  else if ordinary name ∧ (render (name :: stack).reverse).length ≤ 4095
    then some (name :: stack) else none

def walk (stack : Parts) : Parts → Option Parts
  | [] => some stack
  | name :: rest => (step stack name).bind (fun next => walk next rest)

/-- Only a fresh, nonempty, relative input may enter the reducer. The
empty result would denote the root itself and is rejected as a file. -/
def normalize (directory : Parts) (raw : Bytes) : Option Parts := do
  if raw = [] ∨ raw.head? = some slash then none else
    let stack ← walk directory.reverse (pieces raw)
    if stack = [] then none else some stack.reverse

theorem absolute_rejected (directory : Parts) (tail : Bytes) :
    normalize directory (slash :: tail) = none := by simp [normalize]

theorem root_escape (rest : Parts) : walk [] (parent :: rest) = none := by
  simp [walk, step, parent, dot]

theorem redundant (stack rest : Parts) :
    walk stack ([] :: rest) = walk stack rest ∧ walk stack (dot :: rest) = walk stack rest := by
  simp [walk, step]

theorem cancellation (stack rest : Parts) (name : Bytes) (ok : ordinary name)
    (fits : (render (name :: stack).reverse).length ≤ 4095) :
    walk stack (name :: parent :: rest) = walk stack rest := by
  have valid := (component name).mp (ordinary_clean ok)
  have notSkip : ¬(name = [] ∨ name = dot) := by simp [valid.1, valid.2.1]
  simp only [walk, step, if_neg notSkip, if_neg valid.2.2.1, if_pos (And.intro ok fits)]
  simp [parent, dot]

/-- Validity and byte length of the directory in its natural order. -/
def Valid (parts : Parts) :=
  (∀ name ∈ parts, ordinary name = true) ∧ (render parts).length ≤ 4095

private theorem shorter (parts : Parts) (name : Bytes) :
    (render parts).length ≤ (render (parts ++ [name])).length := by
  induction parts with
  | nil => simp [render]
  | cons h tail ih =>
    cases tail with
    | nil => simp [render]
    | cons x xs =>
      simp only [List.cons_append, render, List.length_append, List.length_cons] at *
      omega

private theorem step_valid {stack next : Parts} {name : Bytes}
    (valid : Valid stack.reverse) (ok : step stack name = some next) :
    Valid next.reverse := by
  unfold step at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    exact valid
  · split at ok
    · cases stack with
      | nil => contradiction
      | cons h tail =>
        have eq : tail = next := Option.some.inj ok
        subst next
        rw [List.reverse_cons] at valid
        exact ⟨fun n mem => valid.1 _ (List.mem_append_left _ mem),
          Nat.le_trans (shorter _ h) valid.2⟩
    · split at ok
      · next accepted =>
        obtain rfl := Option.some.inj ok
        refine ⟨?_, accepted.2⟩
        intro n mem
        rw [List.reverse_cons, List.mem_append, List.mem_singleton] at mem
        rcases mem with old | rfl
        · exact valid.1 _ old
        · exact accepted.1
      · contradiction

theorem walk_valid {stack rest last : Parts}
    (valid : Valid stack.reverse) (ok : walk stack rest = some last) :
    Valid last.reverse := by
  induction rest generalizing stack with
  | nil => obtain rfl := Option.some.inj ok; exact valid
  | cons n tail ih =>
    obtain ⟨next, stepOk, later⟩ := Option.bind_eq_some_iff.mp ok
    exact ih (step_valid valid stepOk) later

/-- Signed balance counts ordinary descents minus parent steps. The
neutral elements are empty fields and single dots. -/
def balance : Parts → Int
  | [] => 0
  | n :: tail =>
    if n = [] ∨ n = dot then balance tail
    else if n = parent then balance tail - 1 else balance tail + 1

theorem walk_depth {stack rest last : Parts} (ok : walk stack rest = some last) :
    (last.length : Int) = stack.length + balance rest := by
  induction rest generalizing stack with
  | nil => obtain rfl := Option.some.inj ok; simp [balance]
  | cons n tail ih =>
    obtain ⟨next, stepOk, later⟩ := Option.bind_eq_some_iff.mp ok
    have depth := ih later
    rw [balance]
    unfold step at stepOk
    split at stepOk
    · next skip =>
      obtain rfl := Option.some.inj stepOk
      rw [if_pos skip]
      exact depth
    · next notSkip =>
      rw [if_neg notSkip]
      split at stepOk
      · next up =>
        rw [if_pos up]
        cases stack with
        | nil => contradiction
        | cons h xs =>
          have eq : xs = next := Option.some.inj stepOk
          subst next
          simp only [List.length_cons]
          omega
      · next down =>
        rw [if_neg down]
        split at stepOk
        · obtain rfl := Option.some.inj stepOk
          simp only [List.length_cons] at depth
          omega
        · contradiction

private theorem walk_append (stack left right : Parts) :
    walk stack (left ++ right) = (walk stack left).bind (fun mid => walk mid right) := by
  induction left generalizing stack with
  | nil => rfl
  | cons n tail ih =>
    simp only [List.cons_append, walk, Option.bind_assoc, ih]

theorem normalized {directory parts : Parts} {raw : Bytes}
    (valid : Valid directory) (ok : normalize directory raw = some parts) :
    Valid parts ∧ parts ≠ [] ∧ check (render parts) = some parts := by
  unfold normalize at ok
  split at ok
  · contradiction
  · obtain ⟨stack, reached, finished⟩ := Option.bind_eq_some_iff.mp ok
    have result := walk_valid (by simpa using valid) reached
    split at finished
    · contradiction
    · next nonempty =>
      obtain rfl := Option.some.inj finished
      have present : stack.reverse ≠ [] := by simpa using nonempty
      exact ⟨result, present, (check_exact _ _).mpr
        ⟨present, fun name mem => ordinary_clean (result.1 name mem), rfl⟩⟩

/-- This includes directory imports whose prefix resolves to the root
itself. Only an actual filename needs a nonempty final result. -/
theorem directory_depth {directory last seen rest : Parts}
    (valid : Valid directory) (ok : walk directory.reverse (seen ++ rest) = some last) :
    0 ≤ (directory.length : Int) + balance seen ∧
    ∃ stack, walk directory.reverse seen = some stack ∧ Valid stack.reverse := by
  rw [walk_append] at ok
  obtain ⟨stack, first, _⟩ := Option.bind_eq_some_iff.mp ok
  have height := walk_depth first
  rw [List.length_reverse] at height
  exact ⟨by omega, stack, first, walk_valid (by simpa using valid) first⟩

/-- Every prefix of an accepted import has nonnegative depth, including
prefixes followed by later descents. Every intermediate stack consists of
valid names and respects the 4095-byte capacity. -/
theorem every_prefix {directory parts seen rest : Parts} {raw : Bytes}
    (valid : Valid directory) (ok : normalize directory raw = some parts)
    (atPrefix : pieces raw = seen ++ rest) :
    0 ≤ (directory.length : Int) + balance seen ∧
    ∃ stack, walk directory.reverse seen = some stack ∧ Valid stack.reverse := by
  unfold normalize at ok
  split at ok
  · contradiction
  · obtain ⟨last, reached, _⟩ := Option.bind_eq_some_iff.mp ok
    rw [atPrefix] at reached
    exact directory_depth valid reached

/-- A successful result is nonempty as bytes, as required by the ABI. -/
theorem normalized_size {directory parts : Parts} {raw : Bytes}
    (valid : Valid directory) (ok : normalize directory raw = some parts) :
    1 ≤ (render parts).length ∧ (render parts).length ≤ 4095 := by
  obtain ⟨ready, nonempty, _⟩ := normalized valid ok
  refine ⟨?_, ready.2⟩
  cases parts with
  | nil => contradiction
  | cons name tail =>
    have nonzero := ((component name).mp (ordinary_clean (ready.1 name (by simp)))).1
    have := List.length_pos_iff.mpr nonzero
    cases tail <;> simp [render] <;> omega

theorem rejected_prefix {directory seen rest : Parts} {raw : Bytes}
    (valid : Valid directory) (atPrefix : pieces raw = seen ++ rest)
    (escape : (directory.length : Int) + balance seen < 0) :
    normalize directory raw = none := by
  cases ok : normalize directory raw with
  | none => rfl
  | some parts => exact False.elim (Int.not_le_of_gt escape (every_prefix valid ok atPrefix).1)

/-- Keep exactly the directory of the importing file. Normalized entry
paths are the special case with an empty directory. -/
def relativeTo (file : Parts) (raw : Bytes) := normalize file.dropLast raw

theorem importer_directory (dir : Parts) (file raw : Bytes) :
    relativeTo (dir ++ [file]) raw = normalize dir raw := by
  simp [relativeTo]

/-- The host returns the next node, or fails. Filesystem semantics are
an explicit hypothesis in the proof below. -/
def descend {Node : Type} (openName : Node → Bytes → Option Node)
    (current : Node) : Parts → Option Node
  | [] => some current
  | n :: rest => (openName current n).bind (fun next => descend openName next rest)

/-- A chain of exactly n child steps from the chosen root. -/
inductive Below {Node : Type} (child : Node → Node → Prop) : Node → Nat → Node → Prop
  | refl : Below child root 0 root
  | step (first : child root mid) (tail : Below child mid n last) :
      Below child root (n + 1) last

variable {Node : Type} {child : Node → Node → Prop} {openName : Node → Bytes → Option Node}
  {root dest : Node}

def ChildOpens (openName : Node → Bytes → Option Node) (child : Node → Node → Prop) :=
  ∀ dir name next, clean name = true → openName dir name = some next → child dir next

theorem child_steps (trusted : ChildOpens openName child) {parts : Parts}
    (ok : Clean parts) (found : descend openName root parts = some dest) :
    Below child root parts.length dest := by
  induction parts generalizing root with
  | nil =>
    obtain rfl := Option.some.inj found
    exact .refl
  | cons n rest ih =>
    obtain ⟨next, opened, later⟩ := Option.bind_eq_some_iff.mp found
    exact .step (trusted root n next (ok n (by simp)) opened)
      (ih (fun name mem => ok name (by simp [mem])) later)

/-- Success requires at least one child step, with precisely the
components of the submitted bytes. -/
theorem checked_scope (trusted : ChildOpens openName child) {raw : Bytes}
    (ok : (check raw).bind (descend openName root) = some dest) :
    ∃ parts : Parts, 0 < parts.length ∧ Clean parts ∧ raw = render parts ∧
      Below child root parts.length dest := by
  obtain ⟨parts, checked, found⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨someName, valid, canonical⟩ := (check_exact raw parts).mp checked
  exact ⟨parts, List.length_pos_iff.mpr someName, valid, canonical, child_steps trusted valid found⟩

theorem normalized_scope (trusted : ChildOpens openName child) {directory parts : Parts}
    {raw : Bytes} (valid : Valid directory) (ok : normalize directory raw = some parts)
    (found : (check (render parts)).bind (descend openName root) = some dest) :
    0 < parts.length ∧ Below child root parts.length dest := by
  obtain ⟨_, present, checked⟩ := normalized valid ok
  rw [checked] at found
  exact ⟨List.length_pos_iff.mpr present,
    child_steps trusted ((check_exact _ _).mp checked).2.1 found⟩

/-- Byte-level high-level policy, including colon, backslash and DEL.
Non-ASCII bytes are preserved without interpretation. -/
theorem ordinary_exact (name : Bytes) :
    ordinary name = true ↔ clean name = true ∧
    ∀ c ∈ name, 31 < c.toNat ∧ c ≠ 58#8 ∧ c ≠ 127#8 := by
  simp [ordinary, and_assoc]

private theorem append_length (dir rest : Parts) :
    (render dir).length ≤ (render (dir ++ rest)).length := by
  induction rest generalizing dir with
  | nil => simp
  | cons name rest ih =>
    have next := ih (dir ++ [name])
    rw [List.append_assoc, List.singleton_append] at next
    exact Nat.le_trans (shorter _ _) next

/-- When every component is an ordinary child, the stack walk appends
them in order. It does not discard or replace any earlier directory. -/
theorem children_walk (dir names : Parts) (ok : ∀ n ∈ names, ordinary n = true)
    (fits : (render (dir ++ names)).length ≤ 4095) :
    walk dir.reverse names = some (dir ++ names).reverse := by
  induction names generalizing dir with
  | nil => simp [walk]
  | cons name names ih =>
    have accepted := ok name (by simp)
    have good := (component name).mp (ordinary_clean accepted)
    have notSkip : ¬(name = [] ∨ name = dot) := by simp [good.1, good.2.1]
    have bound : (render (dir ++ [name] ++ names)).length ≤ 4095 := by simpa
    have first : (render (name :: dir.reverse).reverse).length ≤ 4095 := by
      simpa using Nat.le_trans (append_length _ _) bound
    rw [walk, step, if_neg notSkip, if_neg good.2.2.1, if_pos ⟨accepted, first⟩]
    simpa using ih (dir ++ [name]) (fun n h => ok _ (by simp [h])) bound

/-- Directory imports use pathPart with child = 1. An empty, dot or
parent component fails instead of being interpreted as navigation. -/
def childPath (dir : Parts) (raw : Bytes) : Option Parts :=
  let children := pieces raw
  if children.all ordinary ∧ (render (dir ++ children)).length ≤ 4095
  then some (dir ++ children) else none

theorem child_prefix {dir result : Parts} {raw : Bytes} (valid : Valid dir)
    (ok : childPath dir raw = some result) :
    dir <+: result ∧ dir.length < result.length ∧ Valid result ∧
    walk dir.reverse (pieces raw) = some result.reverse ∧
    check raw = some (pieces raw) := by
  simp only [childPath] at ok
  split at ok
  · next accepted =>
    obtain rfl := Option.some.inj ok
    have names := List.all_eq_true.mp accepted.1
    have cleanChildren : Clean (pieces raw) := fun n h => ordinary_clean (names _ h)
    have nonempty : pieces raw ≠ [] := by simp [pieces]
    have complete := children_walk dir (pieces raw) names accepted.2
    have result := walk_valid (by simpa using valid) complete
    exact ⟨List.prefix_append _ _, by simpa using List.length_pos_iff.mpr nonempty,
      by simpa using result, complete,
      (check_exact _ _).mpr ⟨nonempty, cleanChildren, (render_pieces raw).symm⟩⟩
  · contradiction

theorem render_child (dir : Parts) (name : Bytes) :
    render (dir ++ [name]) =
    if dir = [] then name else render dir ++ slash :: name := by
  induction dir with
  | nil => rfl
  | cons first tail ih =>
    cases tail <;> simp [render, List.append_assoc] at ih ⊢
    exact ih

/-- pathParent scans the bytes backwards until it finds a slash or
reaches position zero. The remaining byte count gives the offset. -/
def parentSize : Bytes → Nat
  | [] => 0
  | c :: rest => if c = slash then rest.length else parentSize rest

private theorem parent_skip (name rest : Bytes) (noSlash : slash ∉ name) :
    parentSize (name ++ rest) = parentSize rest := by
  induction name with
  | nil => rfl
  | cons c more ih =>
    simp only [List.mem_cons, not_or] at noSlash
    simp [parentSize, Ne.symm noSlash.1, ih noSlash.2]

theorem parent_size (dir : Parts) (name : Bytes) (ok : clean name = true) :
    parentSize (render (dir ++ [name])).reverse = (render dir).length := by
  have noSlash : slash ∉ name.reverse := by simpa using clean_name ok
  rw [render_child]
  split
  · next empty =>
    subst dir
    simpa [render, parentSize] using parent_skip name.reverse [] noSlash
  · rw [List.reverse_append, List.reverse_cons, List.append_assoc, parent_skip _ _ noSlash]
    simp [parentSize]

end Axiom.Native.Path
