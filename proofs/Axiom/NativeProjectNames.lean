import Axiom.NativeProjectProbe

/-!
# File-owned executable names

This models `project-symbols.ax` after validation of rows and spelling
positions. The project key uses the owner's row ordinal and the interned
raw spelling. The spelling table must compare complete names. Built-in
grammar names, declaration kinds and the enclosing parser's acceptance
of a returned ID are separate concerns. An ordinary miss can fall back
to the raw token. A missing import target cannot.
-/

namespace Axiom.Native.Project

def Raw (id : Nat) := 301 ≤ id ∧ id < 8192
def key (owner : File) (raw : Nat) := owner.val * 8192 + raw

theorem scoped_key (owner : File) (raw : Nat) (valid : Raw raw) :
    301 ≤ key owner raw ∧ key owner raw < 8388608 ∧
    key owner raw / 8192 = owner.val ∧ key owner raw % 8192 = raw := by
  unfold Raw at valid
  unfold key
  omega

theorem key_exact (a b : File) (x y : Nat) (left : Raw x) (right : Raw y) :
    key a x = key b y ↔ a = b ∧ x = y := by
  unfold Raw at *
  unfold key
  rw [Fin.ext_iff]
  omega

/-- Represent successful interning on the finite vocabulary. Neither
a hash match nor a shared prefix implies equal spellings. -/
structure Dictionary where
  spelling : Nat → Bytes
  unique : ∀ a b, Raw a → Raw b → spelling a = spelling b → a = b

theorem identity (d : Dictionary) (a b : File) (x y : Nat) (left : Raw x) (right : Raw y) :
    key a x = key b y ↔ a = b ∧ d.spelling x = d.spelling y := by
  rw [key_exact a b x y left right]
  exact and_congr_right fun _ => ⟨congrArg d.spelling, d.unique x y left right⟩

def named (owner : File) (raw : Nat) := 10000000 + key owner raw
def space (owner : File) := 20000000 + owner.val

theorem selectors (slot dest : File) (label wanted id : Nat) (name : Raw label)
    (target : Raw wanted) (owned : 1 ≤ id ∧ id < 8192) :
    Probe.Valid (key slot label) id ∧
    Probe.Valid (key slot label) (named dest wanted) ∧
    Probe.Valid (key slot label) (space dest) ∧
    id < 10000000 ∧ 10000000 ≤ named dest wanted ∧ named dest wanted < 20000000 ∧
    named dest wanted - 10000000 = key dest wanted ∧
    20000000 ≤ space dest ∧ space dest - 20000000 = dest.val := by
  have := scoped_key slot label name
  have := scoped_key dest wanted target
  unfold Probe.Valid named space
  omega

/-- A full-table miss fails. Only a genuinely empty slot returns zero. -/
def find (m : Memory) (k : Nat) : Option Nat :=
  (Probe.scan m k 0 Probe.size).map fun p => (m p).toNat % Probe.radix

theorem found (m : Memory) (k v : Nat) (positive : v > 0) :
    find m k = some v ↔ Probe.lookup m k = some v := by
  unfold find Probe.lookup
  cases Probe.scan m k 0 Probe.size with
  | none => simp
  | some p =>
    by_cases vacant : m p = 0#64
    · simp [vacant]; omega
    · simp [vacant]

def own (m : Memory) (k : Nat) : Option Nat := do
  let id ← find m k
  if id = 0 ∨ 8192 ≤ id ∨ id = 302 then none else some id

theorem own_exact (m : Memory) (k id : Nat) :
    own m k = some id ↔
    Probe.lookup m k = some id ∧ 1 ≤ id ∧ id < 8192 ∧ id ≠ 302 := by
  have same : own m k = some id ↔
      find m k = some id ∧ 1 ≤ id ∧ id < 8192 ∧ id ≠ 302 := by
    unfold own
    cases find m k with
    | none => simp
    | some v =>
      by_cases invalid : v = 0 ∨ 8192 ≤ v ∨ v = 302
      · simp [invalid]; omega
      · simp [invalid]; omega
  rw [same]
  by_cases positive : id > 0
  · rw [found m k id positive]
  · have bad : ¬1 ≤ id := by omega
    simp [bad]

theorem no_reexport (m : Memory) (k selector : Nat) (alias : 10000000 ≤ selector)
    (stored : Probe.lookup m k = some selector) : own m k = none := by
  cases result : own m k with
  | none => rfl
  | some id =>
    obtain ⟨lookup, _, small, _⟩ := (own_exact _ _ _).mp result
    rw [stored, Option.some.injEq] at lookup
    omega

/-- A local slot retains the original raw ID. The remaining names
are ordinary record fields, consumed only by the separate field reader. -/
abbrev Result := Nat × List Nat

def reference (m : Memory) (owner : File) (raw : Nat) (fields : List Nat) :
    Option Result := do
  let v ← find m (key owner raw)
  if v = 0 then
    if raw = 302 ∧ owner.val ≠ 0 then none else some (raw, fields)
  else if 20000000 ≤ v then
    match fields with
    | [] => none
    | member :: rest =>
      if member < 301 ∨ member = 302 then none
      else (own m ((v - 20000000) * 8192 + member)).map fun id => (id, rest)
  else if 10000000 ≤ v then
    (own m (v - 10000000)).map fun id => (id, fields)
  else some (v, fields)

/-- The active local prefix is listed from newest to oldest, as inspected
by slotOf. For choosing between raw and scoped lookup, only presence matters. -/
def value (m : Memory) (owner : File) (locals : List Nat) (raw : Nat) (fields : List Nat) :=
  if raw ∈ locals then some (raw, fields) else reference m owner raw fields

theorem shadow (d : Dictionary) (m : Memory) (owner : File) (locals fields : List Nat)
    (binder raw : Nat) (bound : Raw binder) (requested : Raw raw) :
    value m owner (binder :: locals) raw fields =
      if d.spelling binder = d.spelling raw then some (raw, fields)
      else value m owner locals raw fields := by
  by_cases same : d.spelling binder = d.spelling raw
  · obtain rfl := d.unique binder raw bound requested same
    simp [value]
  · have different : raw ≠ binder := fun e => same (congrArg _ e.symm)
    simp [value, different, same]

theorem declared (m : Memory) (owner : File) (raw id : Nat) (fields : List Nat)
    (stored : Probe.lookup m (key owner raw) = some id) (live : 1 ≤ id ∧ id < 8192) :
    reference m owner raw fields = some (id, fields) := by
  have read := (found _ _ _ (by omega : id > 0)).mpr stored
  simp [reference, read, show id ≠ 0 by omega, show ¬20000000 ≤ id by omega,
    show ¬10000000 ≤ id by omega]

theorem named_alias (m : Memory) (owner dest : File) (label wanted : Nat)
    (fields : List Nat) (requested : Raw wanted)
    (stored : Probe.lookup m (key owner label) = some (named dest wanted)) :
    reference m owner label fields =
      (own m (key dest wanted)).map fun id => (id, fields) := by
  have := scoped_key dest wanted requested
  have read := (found _ _ _ (by unfold named; omega : named dest wanted > 0)).mpr stored
  simp [reference, read, named, show ¬20000000 ≤ 10000000 + key dest wanted by omega]

theorem namespace_alias (m : Memory) (owner dest : File) (label : Nat)
    (stored : Probe.lookup m (key owner label) = some (space dest)) :
    reference m owner label [] = none ∧
    ∀ member rest, reference m owner label (member :: rest) =
      if member < 301 ∨ member = 302 then none
      else (own m (key dest member)).map fun id => (id, rest) := by
  have read := (found _ _ _ (by unfold space; omega : space dest > 0)).mpr stored
  simp only [reference, read]
  simp [space, key]

/-- No other file can capture this owned name even if its insertion
uses the same raw ID. A probe can cross any number of occupied slots. -/
theorem isolated {m next : Memory} {owner other : File} {raw id selector : Nat}
    (separate : owner ≠ other) (valid : Raw raw) (live : 1 ≤ id ∧ id < 8192)
    (stored : Probe.lookup m (key owner raw) = some id)
    (added : Probe.insert m (key other raw) selector = some next) (fields : List Nat) :
    key owner raw ≠ key other raw ∧ reference next owner raw fields = some (id, fields) := by
  refine ⟨fun eq => separate ((key_exact _ _ _ _ valid valid).mp eq).1, ?_⟩
  exact declared _ _ _ _ _ (Probe.kept added stored) live

/-- Reserved names permitted as an unchanged import are the four
fixed effect spellings and the finite choice `pass`. A namespace cannot use a reserved spelling. -/
def reserved (raw : Nat) : Prop := raw ≤ 344 ∨ raw = 355 ∨ raw = 356 ∨ raw = 357 ∨ raw = 362 ∨ raw = 363

def allowed (label : Nat) (request : Option Nat) : Prop :=
  label ≠ 302 ∧ match request with
    | none => ¬reserved label
    | some wanted => wanted ≠ 302 ∧ (reserved label →
      label = wanted ∧ (label = 310 ∨ label = 311 ∨ label = 319 ∨ label = 338 ∨ label = 341))

theorem main_hidden (label : Nat) (wanted : Option Nat) :
    ¬allowed 302 wanted ∧ ¬allowed label (some 302) := by simp [allowed]

theorem entry_only (owner : File) :
    (row owner = 1985200 ↔ owner.val = 0) ∧
    ∀ m fields, find m (key owner 302) = some 0 →
      reference m owner 302 fields = if owner.val = 0 then some (302, fields) else none := by
  refine ⟨(file_row owner 0).2.2.2, ?_⟩
  intro m fields absent
  by_cases entry : owner.val = 0 <;> simp [reference, absent, entry]

/-- An unused named import faces the same direct-definition check.
Namespaces defer member selection until a reference supplies a name. -/
def audit (m : Memory) : List (Option Nat) → Bool
  | [] => true
  | none :: rest => audit m rest
  | some k :: rest => (own m k).isSome && audit m rest

theorem audit_exact (m : Memory) (aliases : List (Option Nat)) :
    audit m aliases = true ↔ ∀ k, some k ∈ aliases →
      ∃ id, Probe.lookup m k = some id ∧ 1 ≤ id ∧ id < 8192 ∧ id ≠ 302 := by
  induction aliases with
  | nil => simp [audit]
  | cons head rest ih =>
    cases head with
    | none => simp [audit, ih]
    | some k => simp [audit, ih, Option.isSome_iff_exists, own_exact, or_imp, forall_and]

end Axiom.Native.Project
