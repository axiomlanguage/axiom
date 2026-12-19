import Axiom.NativeProjectNames

/-!
# Shared identifier allocation

The executable scanner, project declarations and anonymous numeric or
finite sets increment the same counter. We tag each allocation with its
origin for the proof. These tags do not occupy runtime cells. The model
starts at 300. It assumes existing spelling hits reuse their ID and
that calls which allocate use this one counter without resetting it
during the project. Grammar IDs such as main and Storage have special
rules and are not fresh file-owned IDs.
-/

namespace Axiom.Native.Project

inductive Origin where
  | spelling (name : Bytes)
  | definition (owner : File) (raw : Nat)
  | anonymous

structure Pool where
  last : Nat
  origin : Nat → Option Origin

def initial : Pool := ⟨300, fun _ => none⟩

def Pool.Valid (pool : Pool) :=
  300 ≤ pool.last ∧ pool.last < 8192 ∧
  ∀ i, (pool.origin i).isSome ↔ 301 ≤ i ∧ i ≤ pool.last

theorem initial_valid : initial.Valid := by
  simp [Pool.Valid, initial]
  omega

def allocate (pool : Pool) (origin : Origin) : Option Pool :=
  let id := pool.last + 1
  if 8192 ≤ id then none
  else some ⟨id, fun i => if i = id then some origin else pool.origin i⟩

theorem allocation_limit (pool : Pool) (origin : Origin) :
    (allocate pool origin).isSome ↔ pool.last < 8191 := by
  unfold allocate
  simp only
  split <;> simp <;> omega

theorem fresh {pool later : Pool} {origin : Origin} (valid : pool.Valid)
    (ok : allocate pool origin = some later) :
    later.Valid ∧ later.last = pool.last + 1 ∧ Raw later.last ∧
    pool.origin later.last = none ∧ later.origin later.last = some origin ∧
    ∀ i, i ≠ later.last → later.origin i = pool.origin i := by
  obtain ⟨lo, hi, live⟩ := valid
  have free : pool.origin (pool.last + 1) = none := by
    cases status : pool.origin (pool.last + 1) with
    | none => rfl
    | some tag =>
      have bound := (live _).mp (by simp [status] : (pool.origin (pool.last + 1)).isSome)
      omega
  simp only [allocate] at ok
  split at ok
  · contradiction
  · obtain rfl := Option.some.inj ok
    have issued : Raw (pool.last + 1) := by unfold Raw; omega
    have lower : 300 ≤ pool.last + 1 := by omega
    refine ⟨⟨lower, issued.2, ?_⟩, rfl, issued, free,
      if_pos rfl, fun _ ne => if_neg ne⟩
    intro i
    simp only
    split
    · simp; omega
    · rw [live]; omega

inductive Later : Pool → Pool → Prop
  | same : Later pool pool
  | step (before : Later pool next) (ok : allocate next origin = some last) : Later pool last

theorem permanent {pool last : Pool} (valid : pool.Valid) (trace : Later pool last) :
    last.Valid ∧ pool.last ≤ last.last ∧ ∀ i ≤ pool.last, last.origin i = pool.origin i := by
  induction trace with
  | same => exact ⟨valid, Nat.le_refl _, fun _ _ => rfl⟩
  | step _ ok ih =>
    obtain ⟨current, prior, stable⟩ := ih
    obtain ⟨new, higher, _, _, _, kept⟩ := fresh current ok
    exact ⟨new, by omega, fun i le => (kept i (by omega)).trans (stable i le)⟩

/-- Even after any further successful allocations, a raw spelling that
falls back unchanged cannot designate a fresh file-owned declaration
or an anonymous set. The language can still interpret a built-in ID. -/
theorem fallback {pool last : Pool} (valid : pool.Valid) (trace : Later pool last)
    {m : Memory} {owner : File} {raw : Nat} {bytes : Bytes} (fields : List Nat)
    (spelling : pool.origin raw = some (.spelling bytes))
    (absent : find m (key owner raw) = some 0) (ordinary : raw ≠ 302) :
    reference m owner raw fields = some (raw, fields) ∧
    last.origin raw ≠ some .anonymous ∧
    ∀ file name, last.origin raw ≠ some (.definition file name) := by
  have live := (valid.2.2 raw).mp (by simp [spelling])
  have same := (permanent valid trace).2.2 raw live.2
  simp [reference, absent, ordinary, same, spelling]

/-- The same spelling in two distinct files cannot share a freshly
allocated declaration ID. The anonymous allocator obeys the same rule. -/
theorem distinct_owners (pool : Pool) (owner other : File) (raw i j : Nat)
    (different : owner ≠ other)
    (left : pool.origin i = some (.definition owner raw))
    (right : pool.origin j = some (.definition other raw)) : i ≠ j := by
  intro eq
  subst j
  rw [left] at right
  simp [different] at right

instance (raw : Nat) : Decidable (reserved raw) := by unfold reserved; infer_instance

private def publishOwned (m : Memory) (pool : Pool) (owner : File) (raw : Nat) :
    Option (Memory × Pool × Nat) := do
  let later ← allocate pool (.definition owner raw)
  let next ← Probe.insert m (key owner raw) later.last
  return (next, later, later.last)

/-- The ordinary (non-choice) projectDeclare branch once the owner and raw ID have been
checked. No insertion is made for the entry point. -/
def declare (m : Memory) (pool : Pool) (owner : File) (raw : Nat) :
    Option (Memory × Pool × Nat) :=
  if raw = 302 then
    if owner.val = 0 then some (m, pool, 302) else none
  else if raw = 311 then
    (Probe.insert m (key owner raw) raw).map fun next => (next, pool, raw)
  else if reserved raw then none
  else publishOwned m pool owner raw

theorem main_entry (m : Memory) (pool : Pool) (owner : File) :
    declare m pool owner 302 =
      if row owner = 1985200 then some (m, pool, 302) else none := by
  simp [declare, (file_row owner 0).2.2.2]

private theorem issued {m next : Memory} {pool later : Pool} {owner : File} {raw id : Nat}
    (valid : pool.Valid) (spelling : Raw raw)
    (ok : publishOwned m pool owner raw = some (next, later, id)) :
    later.Valid ∧ later.origin id = some (.definition owner raw) ∧
    id = pool.last + 1 ∧ Probe.lookup next (key owner raw) = some id ∧
    ∀ fields, reference next owner raw fields = some (id, fields) := by
  unfold publishOwned at ok
  obtain ⟨s, step, installed⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨after, inserted, same⟩ := Option.bind_eq_some_iff.mp installed
  change some (after, s, s.last) = some (next, later, id) at same
  simp only [Option.some.injEq, Prod.mk.injEq] at same
  obtain ⟨rfl, rfl, rfl⟩ := same
  obtain ⟨new, inc, range, _, tag, _⟩ := fresh valid step
  have bound := scoped_key owner raw spelling
  unfold Raw at range
  have stored := (Probe.placed (by unfold Probe.Valid; omega) inserted).1
  exact ⟨new, tag, inc, stored, fun fields => declared _ _ _ _ fields stored (by omega)⟩

theorem publish_fresh {m next : Memory} {pool later : Pool} {owner : File} {raw id : Nat}
    (valid : pool.Valid) (spelling : Raw raw) (dynamic : ¬reserved raw)
    (ok : declare m pool owner raw = some (next, later, id)) :
    later.Valid ∧ later.origin id = some (.definition owner raw) ∧
    id = pool.last + 1 ∧ Probe.lookup next (key owner raw) = some id ∧
    ∀ fields, reference next owner raw fields = some (id, fields) := by
  have notMain : raw ≠ 302 := by unfold reserved at dynamic; omega
  have notStorage : raw ≠ 311 := by unfold reserved at dynamic; omega
  rw [declare, if_neg notMain, if_neg notStorage, if_neg dynamic] at ok
  exact issued valid spelling ok

private theorem occupied_key {m : Memory} {pool : Pool} {owner : File} {raw prior : Nat}
    (used : Probe.lookup m (key owner raw) = some prior) :
    publishOwned m pool owner raw = none := by
  unfold publishOwned
  cases allocate pool (.definition owner raw) with
  | none => rfl
  | some s => simp [Probe.occupied _ _ _ _ used]

theorem collision {m : Memory} {pool : Pool} {owner : File} {raw prior : Nat}
    (notMain : raw ≠ 302)
    (used : Probe.lookup m (key owner raw) = some prior) :
    declare m pool owner raw = none := by
  rw [declare, if_neg notMain]
  by_cases storage : raw = 311
  · rw [if_pos storage, Probe.occupied _ _ _ _ used]; rfl
  rw [if_neg storage]
  split
  · rfl
  · exact occupied_key used

/-- Cell 198 while reading the contracts of one file. A qualified or
renamed effect has a different first spelling, even when it resolves to
the host ID. Files are visited in contiguous declaration passes. -/
def noteFiles (owner : File) (previous spelling resolved : Nat) : Nat :=
  if spelling = 341 ∧ resolved = 341 then row owner else previous

/-- Only the project-level bare type declaration enters mode 2. The parser
must also confirm a declaration boundary after the spelling. -/
def declareFiles (m : Memory) (pool : Pool) (owner : File) (lastUse : Nat) (bare : Bool) :
    Option (Memory × Pool × Nat) :=
  if bare = true ∧ lastUse ≠ row owner then publishOwned m pool owner 341 else none

theorem files_shadow (m : Memory) (pool : Pool) (owner : File) (prior : Nat) :
    declareFiles m pool owner (noteFiles owner prior 341 341) true = none ∧
    declareFiles m pool owner prior false = none ∧
    declare m pool owner 341 = none ∧
    ∀ spelling, spelling ≠ 341 → noteFiles owner prior spelling 341 = prior := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp [declareFiles, noteFiles]
  · simp [declareFiles]
  · simp [declare, reserved]
  · intro spelling different
    simp [noteFiles, different]

theorem files_collision {m : Memory} {owner : File} {prior : Nat} (pool : Pool)
    (lastUse : Nat) (used : Probe.lookup m (key owner 341) = some prior) :
    declareFiles m pool owner lastUse true = none := by
  unfold declareFiles
  split
  · exact occupied_key used
  · rfl

theorem files_fresh {m next : Memory} {pool later : Pool} {owner : File} {lastUse id : Nat}
    (valid : pool.Valid) (vocabulary : 363 ≤ pool.last)
    (ok : declareFiles m pool owner lastUse true = some (next, later, id)) :
    lastUse ≠ row owner ∧ later.Valid ∧ later.origin id = some (.definition owner 341) ∧
    id = pool.last + 1 ∧ id ≠ 341 ∧ own next (key owner 341) = some id ∧
    ∀ fields, reference next owner 341 fields = some (id, fields) := by
  by_cases same : lastUse = row owner
  · simp [declareFiles, same] at ok
  have permit : true = true ∧ lastUse ≠ row owner := ⟨rfl, same⟩
  rw [declareFiles, if_pos permit] at ok
  have spelling : Raw 341 := by unfold Raw; decide
  obtain ⟨live, tag, inc, stored, lookup⟩ := issued valid spelling ok
  have range := (live.2.2 id).mp (by simp [tag])
  have bound := live.2.1
  exact ⟨same, live, tag, inc, by omega,
    (own_exact _ _ _).mpr ⟨stored, by omega⟩, lookup⟩

/-- The named and namespace branches of projectAlias, after interning
both spellings and validating the file rows. -/
def install (m : Memory) (owner dest : File) (label : Nat) (request : Option Nat) :
    Option Memory :=
  let selector := match request with
    | none => space dest
    | some raw => named dest raw
  if label = 302 then none else
    match request with
    | none => if reserved label then none else Probe.insert m (key owner label) selector
    | some raw =>
      if raw = 302 ∨ (reserved label ∧
          (label ≠ raw ∨ (label ≠ 310 ∧ label ≠ 311 ∧ label ≠ 319 ∧ label ≠ 338 ∧ label ≠ 341))) then none
      else Probe.insert m (key owner label) selector

theorem alias_policy (m next : Memory) (owner dest : File) (label : Nat)
    (request : Option Nat) :
    install m owner dest label request = some next ↔
    allowed label request ∧ Probe.insert m (key owner label)
      (match request with | none => space dest | some raw => named dest raw) = some next := by
  cases request with
  | none =>
    simp only [install, allowed, reserved]
    split <;> simp_all <;> split <;> simp_all
  | some raw =>
    simp only [install, allowed, reserved]
    split <;> simp_all <;> intro _ _ <;> omega

theorem alias_conflict (m : Memory) (owner dest : File) (label prior : Nat)
    (request : Option Nat) (occupied : Probe.lookup m (key owner label) = some prior) :
    install m owner dest label request = none := by
  cases result : install m owner dest label request with
  | none => rfl
  | some next =>
    have inserted := ((alias_policy _ _ _ _ _ _).mp result).2
    rw [Probe.occupied _ _ _ _ occupied] at inserted
    contradiction

/- 401 and 4*8192+382 have the same initial bucket. The second spills
to the next slot. File 1 imports the first name and binds file 4 as a
namespace. File 2 can see neither binding through file 1's aliases. -/
private def exampleTable (p : Nat) : Word :=
  if p = Probe.base + 401 then Probe.word 401 512
  else if p = Probe.base + 402 then Probe.word (key 4 382) 513
  else if p = Probe.pos (key 1 404) 0 then Probe.word (key 1 404) (named 0 401)
  else if p = Probe.pos (key 1 405) 0 then Probe.word (key 1 405) (space 4)
  else if p = Probe.pos (key 2 406) 0 then Probe.word (key 2 406) (named 1 404)
  else 0#64

example : reference exampleTable 0 401 [] = some (512, []) := by decide
example : reference exampleTable 4 382 [] = some (513, []) := by decide
example : reference exampleTable 1 404 [430] = some (512, [430]) := by decide
example : reference exampleTable 1 405 [382, 430] = some (513, [430]) := by decide
example : reference exampleTable 1 405 [] = none := by decide
example : reference exampleTable 1 405 [302] = none := by decide
example : reference exampleTable 1 405 [401] = none := by decide
example : value exampleTable 1 [405] 405 [382] = some (405, [382]) := by decide
example : value exampleTable 1 [406] 405 [382] = some (513, []) := by decide
example : reference exampleTable 2 406 [] = none := by decide
example : audit exampleTable [some (key 1 404)] = false := by decide
example : audit exampleTable [some (key 0 401), none, some (key 4 382)] = true := by decide

end Axiom.Native.Project
