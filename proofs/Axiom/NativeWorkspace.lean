import Axiom.NativePath

/-!
# workspaceInput and workspaceDirectory

The native entry in `compiler/workspace-io.ax` checks the unsigned
arguments against the selected storage layout before scanning AxCells.
It copies one byte per cell into a
4096-byte stack buffer and replaces separators with NUL. This
model groups the checks by effect. It covers accepted paths, the result
of narrowing each word, and the bounds of each possible access. It
does not model partial private-buffer writes on failure or the OS.
-/

namespace Axiom.Native.Workspace

open Path

/-- Both targets pre-check the two operands separately, then check
the machine sum against the end of the store. -/
abbrev preliminary (s : Storage.Layout) (offset size : Word) :=
  offset.toNat < Storage.words s ∧ size.toNat ≠ 0 ∧ size.toNat ≤ 4095

abbrev region (s : Storage.Layout) (offset size : Word) :=
  preliminary s offset size ∧ (offset + size).toNat ≤ Storage.words s

theorem sum_exact (s : Storage.Layout) {offset size : Word} (guards : preliminary s offset size) :
    (offset + size).toNat = offset.toNat + size.toNat ∧
    (offset + size).toNat < 2^63 := by
  have := Storage.capacity s
  rw [BitVec.toNat_add]
  omega

theorem region_exact (s : Storage.Layout) (offset size : Word) :
    region s offset size ↔
      0 ≤ offset.toInt ∧ 1 ≤ size.toInt ∧ size.toInt ≤ 4095 ∧
      offset.toInt + size.toInt ≤ (Storage.words s : Int) := by
  have := Storage.capacity s
  have := offset.isLt
  have := size.isLt
  simp only [region, preliminary, BitVec.toNat_add, BitVec.toInt_eq_toNat_cond]
  split <;> split <;> omega

theorem region_nat (s : Storage.Layout) (offset size : Word) :
    region s offset size ↔
      1 ≤ size.toNat ∧ size.toNat ≤ 4095 ∧ offset.toNat + size.toNat ≤ Storage.words s := by
  have := Storage.capacity s
  simp only [region, preliminary, BitVec.toNat_add]
  omega

/-- This applies even to a scan that will later fail at a bad byte.
The one-past-end index is never loaded. -/
theorem cell_index (s : Storage.Layout) {offset size : Word} (accepted : region s offset size)
    (i : Nat) (beforeEnd : i < size.toNat) :
    (offset + BitVec.ofNat 64 i).toNat = offset.toNat + i ∧
    offset.toNat + i < Storage.words s ∧ offset.toNat + i + 1 ≤ (offset + size).toNat := by
  have := Storage.capacity s
  have := (region_nat s _ _).mp accepted
  rw [BitVec.toNat_add, BitVec.toNat_ofNat, (sum_exact s accepted.1).1]
  omega

/-- The copy loop uses a shifted index on ARM and a scaled index on x86.
Both addresses denote the intended cell and all its bytes are in range. -/
def pointer (t : Target) (base index : Word) : Word :=
  match t with
  | .arm64 => base + (index <<< 3)
  | .x86_64 => base + index * 8#64

theorem source_address (s : Storage.Layout) (t : Target) (base : Word) (room : Storage.Fits s base)
    {offset size : Word} (accepted : region s offset size) (i : Nat)
    (beforeEnd : i < size.toNat) :
    let k := offset + BitVec.ofNat 64 i
    let p := pointer t base k
    p.toNat = base.toNat + (offset.toNat + i) * 8 ∧
    base.toNat ≤ p.toNat ∧ p.toNat + 7 < base.toNat + Storage.bytes s ∧ p.toNat + 7 < 2^64 := by
  obtain ⟨same, bound, _⟩ := cell_index s accepted i beforeEnd
  unfold Storage.Fits Storage.bytes at room
  unfold Storage.bytes
  cases t <;> simp only [pointer, BitVec.toNat_add, BitVec.toNat_mul,
    BitVec.toNat_shiftLeft, Nat.shiftLeft_eq, BitVec.toNat_ofNat,
    show (8#64).toNat = 8 by decide] <;> omega

/-- If sp is the low end of the reserved buffer, even the final NUL
cannot touch the first saved register. -/
theorem buffer_address (s : Storage.Layout) (sp : Word) (room : sp.toNat + 4096 ≤ 2^64)
    {offset size : Word} (accepted : region s offset size)
    (i : Nat) (throughEnd : i ≤ size.toNat) :
    (sp + BitVec.ofNat 64 i).toNat = sp.toNat + i ∧
    sp.toNat + i < sp.toNat + 4096 ∧ sp.toNat + i < 2^64 := by
  rw [BitVec.toNat_add, BitVec.toNat_ofNat]
  omega

/-- Reading the first byte of a nonempty component, and the second
only when its length is two, stays below the terminator. -/
theorem separator_bounds (s : Storage.Layout) {offset size : Word} (accepted : region s offset size)
    (first endAt : Nat) (nonempty : first < endAt) (last : endAt ≤ size.toNat) :
    first < 4095 ∧ endAt < 4096 ∧
    (endAt - first = 2 → first + 1 < endAt ∧ first + 1 < 4095) := by omega

def byte (v : Word) : Option (BitVec 8) :=
  if v.toNat = 0 ∨ 255 < v.toNat ∨ v.toNat = 92 then none
  else some (BitVec.ofNat 8 v.toNat)

/-- The full 64-bit word is checked before narrowing. A high word
cannot pass by having a permissible low byte. -/
theorem byte_exact (v : Word) (c : BitVec 8) :
    byte v = some c ↔ v.toNat = c.toNat ∧ c ≠ 0#8 ∧ c ≠ 92#8 := by
  have := c.isLt
  have zero : c = 0#8 ↔ c.toNat = 0 := by
    exact ⟨fun h => h ▸ rfl, fun h => BitVec.eq_of_toNat_eq h⟩
  have back : c = 92#8 ↔ c.toNat = 92 := by
    exact ⟨fun h => h ▸ rfl, fun h => BitVec.eq_of_toNat_eq h⟩
  rw [Ne, Ne, zero, back, byte]
  split
  · simp; omega
  · rw [Option.some.injEq]
    constructor
    · rintro rfl; rw [BitVec.toNat_ofNat]; omega
    · rintro ⟨eq, _, _⟩
      apply BitVec.eq_of_toNat_eq
      rw [BitVec.toNat_ofNat]
      omega

/-- The cell map is indexed by the cell number, not a byte address. -/
def collect (m : Memory) (start : Nat) : Nat → Option Bytes
  | 0 => some []
  | n + 1 => do
    let c ← byte (m start)
    let tail ← collect m (start + 1) n
    some (c :: tail)

theorem collect_exact (m : Memory) (start n : Nat) (raw : Bytes) :
    collect m start n = some raw ↔ raw.length = n ∧
    ∀ i c, raw[i]? = some c →
      (m (start + i)).toNat = c.toNat ∧ c ≠ 0#8 ∧ c ≠ 92#8 := by
  induction n generalizing start raw with
  | zero => cases raw <;> simp [collect]
  | succ n ih =>
    constructor
    · intro ok
      obtain ⟨c, first, tailOk⟩ := Option.bind_eq_some_iff.mp ok
      obtain ⟨tail, rest, joined⟩ := Option.bind_eq_some_iff.mp tailOk
      obtain rfl := Option.some.inj joined
      obtain ⟨len, valid⟩ := (ih _ _).mp rest
      refine ⟨by simp [len], ?_⟩
      intro i x found
      cases i with
      | zero =>
        have eq : c = x := Option.some.inj found
        subst x; exact (byte_exact _ _).mp first
      | succ i =>
        rw [show start + (i + 1) = start + 1 + i by omega]
        exact valid _ _ found
    · rintro ⟨len, valid⟩
      cases raw with
      | nil => contradiction
      | cons c tail =>
        have first : byte (m start) = some c := (byte_exact _ _).mpr (valid 0 c rfl)
        have rest : collect m (start + 1) n = some tail := by
          apply (ih _ _).mpr
          refine ⟨by simpa using len, ?_⟩
          intro i x found
          rw [show start + 1 + i = start + (i + 1) by omega]
          exact valid (i + 1) x found
        simp [collect, first, rest]

/-- The runtime replaces every slash with a NUL and also writes one
at the end. Header names and the final filename use the same layout. -/
def replaceSlash (c : BitVec 8) : BitVec 8 := if c = slash then 0#8 else c
def buffer (raw : Bytes) := raw.map replaceSlash ++ [0#8]
def fields : Parts → Bytes
  | [] => []
  | name :: tail => name ++ 0#8 :: fields tail

private theorem intact {name : Bytes} (ok : clean name = true) : name.map replaceSlash = name := by
  have good := ((component _).mp ok).2.2.2
  have unchanged : ∀ c ∈ name, replaceSlash c = id c := by
    intro c member
    rw [replaceSlash, if_neg (good _ member).2.2]
    rfl
  simpa using List.map_congr_left unchanged

private theorem encoded {parts : Parts} (nonempty : parts ≠ []) (valid : Clean parts) :
    buffer (render parts) = fields parts := by
  induction parts with
  | nil => contradiction
  | cons name tail ih =>
    have copied := intact (valid name (by simp))
    cases tail with
    | nil => simp [render, buffer, fields, copied]
    | cons next rest =>
      have later := ih (by simp) (fun n h => valid n (by simp [h]))
      rw [fields, ← later, render]
      simp [buffer, copied, show replaceSlash slash = 0#8 by rfl]

theorem buffer_exact {raw : Bytes} {parts : Parts}
    (ok : check raw = some parts) (bound : raw.length ≤ 4095) :
    buffer raw = fields parts ∧ (buffer raw).length = raw.length + 1 ∧
    (buffer raw).length ≤ 4096 ∧ ∀ name ∈ parts, 0#8 ∉ name := by
  obtain ⟨present, valid, rfl⟩ := (check_exact _ _).mp ok
  refine ⟨encoded present valid, by simp [buffer], by simp [buffer]; omega, ?_⟩
  intro name member hasZero
  exact ((component _).mp (valid name member)).2.2.2 _ hasZero |>.1 rfl

/-- Every field, including its NUL, fits in the buffer. In particular
a traversal looking for that NUL need not inspect a later field. -/
theorem field_bounds {raw : Bytes} {before after : Parts} {name : Bytes}
    (ok : check raw = some (before ++ name :: after)) (bound : raw.length ≤ 4095) :
    let first := (fields before).length
    first < first + name.length ∧ first + name.length < 4096 ∧
    (buffer raw)[first + name.length]? = some 0#8 ∧ 0#8 ∉ name := by
  have member : name ∈ before ++ name :: after := by simp
  have nonempty := ((component _).mp (((check_exact _ _).mp ok).2.1 _ member)).1
  have := List.length_pos_iff.mpr nonempty
  have shape : fields (before ++ name :: after) =
      fields before ++ name ++ 0#8 :: fields after := by
    clear ok member
    induction before with
    | nil => simp [fields]
    | cons n prior ih =>
      simp [fields, ih, List.append_assoc]
  obtain ⟨eq, _, size, noNul⟩ := buffer_exact ok bound
  rw [eq, shape] at size ⊢
  simp only [List.length_append, List.length_cons] at size
  refine ⟨by omega, by omega, ?_, noNul _ member⟩
  rw [← List.length_append, List.getElem?_append_right (by omega), Nat.sub_self]
  rfl

def rootArgument (args : Arguments) (key : Word) : Option Argument :=
  if key.toNat = 0 ∨ args.argv.length ≤ key.toNat then none else args.argv[key.toNat]?

theorem root_guard (args : Arguments) (key : Word) :
    (rootArgument args key).isSome ↔ 0 < key.toInt ∧ key.toInt < args.argv.length := by
  have := key.isLt
  have := args.argc
  rw [rootArgument, BitVec.toInt_eq_toNat_cond]
  split
  · simp only [Option.isSome_none, Bool.false_eq_true, false_iff]; split <;> omega
  · rw [List.getElem?_eq_getElem (by omega)]
    simp only [Option.isSome_some, true_iff]
    split <;> omega

theorem root_address (args : Arguments) (base key : Word)
    (room : base.toNat + args.argv.length * 8 ≤ 2^64)
    (accepted : (rootArgument args key).isSome) :
    0 < key.toNat ∧ (base + (key <<< 3)).toNat = base.toNat + key.toNat * 8 ∧
    (base + key * 8#64).toNat = base.toNat + key.toNat * 8 ∧
    base.toNat + key.toNat * 8 + 7 < base.toNat + args.argv.length * 8 := by
  unfold rootArgument at accepted
  split at accepted
  · contradiction
  · have hit : key.toNat < args.argv.length := by omega
    obtain ⟨_, x86, last, arm⟩ := argv_bounds args base key 7 room hit
    rw [x86] at last
    exact ⟨by omega, arm, x86, last⟩

variable {Node : Type} {args : Arguments} {m : Memory} {rootArg offset size : Word}
  {openRoot : Argument → Option Node} {openName : Node → Bytes → Option Node}

/-- This groups the checks before opening the root. The child predicate
below is the host's obligation on successful individual opens. -/
def workspaceInput (s : Storage.Layout) (args : Arguments) (m : Memory) (rootArg offset size : Word)
    (openRoot : Argument → Option Node) (openName : Node → Bytes → Option Node) :
    Option Node := do
  if region s offset size then
    let raw ← collect m offset.toNat size.toNat
    let parts ← check raw
    let arg ← rootArgument args rootArg
    let root ← openRoot arg
    descend openName root parts
  else none

/-- End-to-end result for arbitrary cells, including bytes supplied by
code that did not use the high-level normalizer. -/
theorem workspace_scope (s : Storage.Layout) {child : Node → Node → Prop}
    (trusted : ChildOpens openName child) {dest : Node}
    (ok : workspaceInput s args m rootArg offset size openRoot openName = some dest) :
    region s offset size ∧ 0 < rootArg.toInt ∧ rootArg.toInt < args.argv.length ∧
    ∃ arg root parts, rootArgument args rootArg = some arg ∧ openRoot arg = some root ∧
      collect m offset.toNat size.toNat = some (render parts) ∧
      (fields parts).length ≤ 4096 ∧ Clean parts ∧ 0 < parts.length ∧
      Below child root parts.length dest := by
  unfold workspaceInput at ok
  split at ok
  · next accepted =>
    obtain ⟨raw, copied, checked⟩ := Option.bind_eq_some_iff.mp ok
    obtain ⟨parts, good, selected⟩ := Option.bind_eq_some_iff.mp checked
    obtain ⟨arg, key, opened⟩ := Option.bind_eq_some_iff.mp selected
    obtain ⟨root, gotRoot, result⟩ := Option.bind_eq_some_iff.mp opened
    have len := ((collect_exact _ _ _ _).mp copied).1
    have bound := (region_nat s _ _).mp accepted
    obtain ⟨same, _, fits, _⟩ := buffer_exact good (by omega)
    obtain ⟨present, valid, canonical⟩ := (check_exact _ _).mp good
    rw [canonical] at copied
    rw [same] at fits
    obtain ⟨positive, live⟩ := (root_guard args rootArg).mp (by simp [key])
    exact ⟨accepted, positive, live, arg, root, parts, key, gotRoot, copied, fits, valid,
      List.length_pos_iff.mpr present, child_steps trusted valid result⟩
  · contradiction

/-- The x86 helper saves its four-byte mode above the entire path and
stat buffer. On ARM the mode lives in callee-saved register x24. -/
theorem mode_slot (sp : Word) (room : sp.toNat + 4112 ≤ 2^64) (i : Fin 4096) (j : Fin 4) :
    (sp + 4096#64).toNat = sp.toNat + 4096 ∧
    sp.toNat + i.val < (sp + 4096#64).toNat + j.val ∧
    (sp + 4096#64).toNat + j.val < sp.toNat + 4112 := by
  rw [BitVec.toNat_add, show (4096#64).toNat = 4096 by decide]
  omega

/-- Both csel and cmovnel first select from the path cursor comparison,
then override the result for directory mode. The OS supplies the flags. -/
theorem open_flags (mode : Nat) (last : Bool) (file directory : Word) :
    (if mode = 0 then (if last then file else directory) else directory) =
      (if mode = 0 ∧ last then file else directory) := by
  cases last <;> simp

/-- `workspaceInput` above models the common path walk with the supplied
host operation. For mode one this requires directory opens even at the
leaf. `asFile` includes the regular-file check and fdopen. -/
def finish {Stream : Type} (mode : Nat) (walk : Option Node) (old : Stream)
    (asFile : Node → Option Stream) (close : Node → Bool) : Bool × Stream :=
  match walk with
  | none => (false, old)
  | some fd =>
    if mode = 0 then
      match asFile fd with
      | none => (false, old)
      | some fresh => (true, fresh)
    else (close fd, old)

variable {Stream : Type} {old : Stream} {asFile : Node → Option Stream} {close : Node → Bool}

theorem preserves_stream (mode : Nat) (walk : Option Node)
    (kept : mode = 1 ∨ (finish mode walk old asFile close).1 = false) :
    (finish mode walk old asFile close).2 = old := by
  unfold finish at *
  split <;> grind

/-- Success in directory mode entails both a checked nonempty path
under the supplied root and successful close of the last descriptor. -/
theorem directory_scope (s : Storage.Layout) {child : Node → Node → Prop}
    (trusted : ChildOpens openName child)
    (ok : (finish 1 (workspaceInput s args m rootArg offset size openRoot openName)
      old asFile close).1 = true) :
    region s offset size ∧ 0 < rootArg.toInt ∧ rootArg.toInt < args.argv.length ∧
    ∃ arg root parts fd, rootArgument args rootArg = some arg ∧ openRoot arg = some root ∧
      collect m offset.toNat size.toNat = some (render parts) ∧ Clean parts ∧
      0 < parts.length ∧ Below child root parts.length fd ∧ close fd = true := by
  cases walk : workspaceInput s args m rootArg offset size openRoot openName with
  | none => rw [walk] at ok; contradiction
  | some fd =>
    rw [walk] at ok
    obtain ⟨bounds, lo, hi, arg, root, parts, key, opened, read, _, clean, pos, below⟩ :=
      workspace_scope s trusted walk
    exact ⟨bounds, lo, hi, arg, root, parts, fd, key, opened, read, clean, pos, below, ok⟩

private theorem safe_render {parts : Parts} (valid : Clean parts) :
    ∀ c ∈ render parts, c ≠ 0#8 ∧ c ≠ 92#8 := by
  induction parts with
  | nil => simp [render]
  | cons name tail ih =>
    have field : ∀ c ∈ name, c ≠ 0#8 ∧ c ≠ 92#8 := by
      intro c member
      obtain ⟨zero, back, _⟩ := ((component name).mp (valid name (by simp))).2.2.2 c member
      exact ⟨zero, back⟩
    cases tail with
    | nil => exact field
    | cons next rest =>
      intro c member
      rw [render, List.mem_append, List.mem_cons] at member
      rcases member with head | rfl | later
      · exact field c head
      · decide
      · exact ih (fun n h => valid n (by simp [h])) c later

/-- With the normalized output stored one byte per cell, the runtime
checks accept exactly these names and open them in order. The host may
still decline the root or any component. -/
theorem normalized_input (s : Storage.Layout) {directory parts : Parts} {raw : Bytes}
    (valid : Valid directory) (ok : normalize directory raw = some parts)
    (placed : offset.toNat + size.toNat ≤ Storage.words s)
    (sizeOk : size.toNat = (render parts).length)
    (stored : ∀ i c, (render parts)[i]? = some c → (m (offset.toNat + i)).toNat = c.toNat) :
    workspaceInput s args m rootArg offset size openRoot openName =
    (rootArgument args rootArg).bind fun arg => (openRoot arg).bind fun root =>
      descend openName root parts := by
  obtain ⟨_, _, checked⟩ := normalized valid ok
  have len := normalized_size valid ok
  have accepted : region s offset size := (region_nat s _ _).mpr (by omega)
  have safe := safe_render ((check_exact _ _).mp checked).2.1
  have copied : collect m offset.toNat size.toNat = some (render parts) := by
    refine (collect_exact _ _ _ _).mpr ⟨sizeOk.symm, ?_⟩
    intro i c selected
    exact ⟨stored _ _ selected, safe c (List.mem_of_getElem? selected)⟩
  rw [workspaceInput, if_pos accepted, copied]
  simp [checked]

/-- Structural bytes share cells with descriptors. Both the workspace
stack and the standalone stack lie beyond every byte and sentinel. The
standalone stack is used in a separate phase from declaration indexing. -/
theorem scanner_separation (pos depth : Nat) (source : pos ≤ 1939999)
    (inside : depth < 10000) :
    pos < 1940000 ∧ 1975000 < 1975010 + depth ∧ 1975010 + depth < 1985010 ∧
    1985010 < 1985100 ∧ 1993392 < 2000010 + depth ∧
    2000010 + depth < 2010010 ∧ 2010010 ≤ 2048576 := by omega

/-- workspaceEntries and pathPart use separate 4095-word scratch areas.
A separator may be stored before the later length check fails. -/
theorem scratch_regions (index : Nat) (within : index < 4095) :
    1939999 < 1940000 + index ∧ 1940000 + index < 1944096 ∧
    1944096 + index < 1948192 ∧ 1948192 < 2048576 := by omega

/-- The pathPart check is the encoded byte count including one separator
for a nonempty base. Thus it agrees with the bound used by Path.step. -/
theorem path_part (directory : Parts) (name : Bytes)
    (valid : Valid directory) (nonempty : name ≠ []) :
    let size := (render directory).length
    let next := if size = 0 then 0 else size + 1
    (size < 4095 ∧ name.length ≤ 4095 - next) ↔
      (render (directory ++ [name])).length ≤ 4095 := by
  have componentLength := List.length_pos_iff.mpr nonempty
  have size := valid.2
  rw [render_child]
  cases directory with
  | nil => simp [render]
  | cons first rest =>
    have value := valid.1 first (by simp)
    have present := List.length_pos_iff.mpr
      (((component first).mp ((ordinary_exact first).mp value).1).1)
    have pos : 0 < (render (first :: rest)).length := by
      cases rest <;> simp [render] <;> omega
    simp only [if_neg (Nat.ne_of_gt pos), List.cons_ne_nil, ↓reduceIte,
      List.length_append, List.length_cons]
    omega

/-- Rows in workspaceAdd begin at 1985200, advance by eight words and
stop before 1993392. The path store starts at 1948192 and the last key ends before
the bracket stack. The checked length also satisfies the runtime ABI. -/
theorem workspace_regions (slot key size i : Nat)
    (row : 1985200 + slot * 8 < 1993392) (start : 1948192 ≤ key)
    (len : 1 ≤ size ∧ size ≤ 4095) (capacity : key + size ≤ 1975000) (index : i < size) :
    slot < 1024 ∧ 1985200 + slot * 8 + 7 < 1993392 ∧
    1948192 ≤ key + i ∧ key + i < 1975000 ∧
    region .extended (BitVec.ofNat 64 key) (BitVec.ofNat 64 size) := by
  rw [region_nat, BitVec.toNat_ofNat, BitVec.toNat_ofNat, Storage.words]
  omega

/-- A permitted library key leaves room for the six-byte suffix. -/
theorem library_capacity (keyLength i : Nat) (limit : keyLength ≤ 4089) (byte : i < 6) :
    keyLength + 6 ≤ 4095 ∧ 1940000 + keyLength + i < 1944096 := by omega

/- Concrete regressions for the two distinct path grammars and both ends
of the unsigned ABI checks. All sample strings below are ASCII. -/
private def ascii (s : String) : Bytes := s.toList.map (fun c => BitVec.ofNat 8 c.toNat)
private def modules : Parts := [ascii "lib", ascii "io", ascii "main.ax"]

example : relativeTo modules (ascii ".././data//sub/../a.ax") =
    some [ascii "lib", ascii "data", ascii "a.ax"] := by decide
example : relativeTo modules (ascii "../../../root.ax") = none := by decide
example : normalize [] (ascii "/root.ax") = none := by decide
example : normalize [] (ascii "a/..") = none := by decide
example : normalize [] (ascii "./x:y") = none := by decide
example : normalize [] [127#8] = none := by decide
example : normalize [] (ascii "a/%2e%2e") =
    some [ascii "a", ascii "%2e%2e"] := by decide
example : childPath [ascii "lib"] (ascii "a/../x") = none := by decide
example : childPath [] (ascii "a//x") = none := by decide
example : check (ascii "a/./x") = none := by decide
example : check (ascii "a/../x") = none := by decide
example : check (ascii "a//x") = none := by decide
example : check (ascii "a/") = none := by decide
example : check [97#8, 0#8, 98#8] = none := by decide
example : check [97#8, 92#8, 98#8] = none := by decide
example : buffer [97#8, slash, 98#8] = [97#8, 0#8, 98#8, 0#8] := by decide
example : byte 303#64 = none := by decide
example : byte 255#64 = some 255#8 := by decide
example : byte (-1#64) = none := by decide
example : region .standard 1048575#64 1#64 := by decide
example : region .standard 1044481#64 4095#64 := by decide
example : ¬ region .standard 1044482#64 4095#64 := by decide
example : ¬ region .standard 0#64 4096#64 := by decide
example : ¬ region .standard 0#64 0#64 := by decide
example : ¬ region .standard (-1#64) 1#64 := by decide
example : ¬ region .standard 1#64 (-1#64) := by decide

theorem storage_boundary :
    ¬ region .standard 1048576#64 1#64 ∧ region .extended 1048576#64 1#64 ∧
    region .extended 2097151#64 1#64 ∧ region .extended 2093057#64 4095#64 ∧
    ¬ region .extended 2093058#64 4095#64 ∧ ¬ region .extended 2097152#64 1#64 ∧
    ¬ region .extended (-1#64) 2#64 ∧ ¬ region .extended 0#64 4096#64 := by decide

end Axiom.Native.Workspace
