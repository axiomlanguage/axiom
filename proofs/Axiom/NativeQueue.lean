import Axiom.NativePath

/-!
# Workspace discovery with cycles

The queue in `compiler/workspace-paths.ax` and `workspace.ax` stores a
canonical sequence of bytes and a separate standard-library flag. The
model starts after spelling and suffix checks. It assumes a finite list
of accepted import keys per file. Draft, opaque and missing files supply
no outgoing imports. Processing one row is assumed to finish. A failed
capacity check stops the scan. Its unobserved partial additions to the
last batch are omitted. No assumptions about acyclicity or file identity
on disk are required.
-/

namespace Axiom.Native.Queue

structure Key where
  standard : Bool
  path : Bytes
  deriving DecidableEq

abbrev Entries := List Key

/-- Relative imports retain the owner's standard-library flag. A
separate explicit library specifier is resolved before this function. -/
def relative (owner : Key) (raw : Bytes) : Option Key :=
  (Path.relativeTo (Path.pieces owner.path) raw).map fun parts =>
    ⟨owner.standard, Path.render parts⟩

theorem relative_key (owner : Key) (raw : Bytes) (dir : Path.Parts)
    (directory : (Path.pieces owner.path).dropLast = dir) (valid : Path.Valid dir)
    {key : Key} (ok : relative owner raw = some key) :
    key.standard = owner.standard ∧ Path.check key.path = some (Path.pieces key.path) := by
  unfold relative Path.relativeTo at ok
  rw [directory] at ok
  cases norm : Path.normalize dir raw with
  | none => rw [norm] at ok; contradiction
  | some parts =>
    rw [norm, Option.map_some, Option.some.injEq] at ok
    subst key
    obtain ⟨_, nonempty, checked⟩ := Path.normalized valid norm
    have clean := ((Path.check_exact _ _).mp checked).2.1
    exact ⟨rfl, by simpa [Path.pieces_render parts nonempty clean] using checked⟩

/-- Distinct storage namespaces stay distinct even for the same bytes. -/
theorem separate (localName libraryName : Bytes) :
    (⟨false, localName⟩ : Key) ≠ ⟨true, libraryName⟩ := by simp

theorem canonical (standard : Bool) (a b : Path.Parts)
    (left : a ≠ [] ∧ Path.Clean a) (right : b ≠ [] ∧ Path.Clean b) :
    (⟨standard, Path.render a⟩ : Key) = ⟨standard, Path.render b⟩ ↔ a = b := by
  constructor
  · intro same
    have bytes := congrArg Key.path same
    have exact := congrArg Path.pieces bytes
    simpa [Path.pieces_render a left.1 left.2, Path.pieces_render b right.1 right.2] using exact
  · rintro rfl; rfl

def cost (q : Entries) := (q.map fun k => k.path.length).sum

structure Valid (budget : Nat) (q : Entries) : Prop where
  distinct : q.Nodup
  capacity : q.length ≤ 1024
  storage : cost q ≤ budget

theorem empty_valid (budget : Nat) : Valid budget [] := by
  constructor <;> simp [cost]

/-- workspaceAdd checks a duplicate before checking either capacity. -/
def add (budget : Nat) (q : Entries) (key : Key) : Option Entries :=
  if key ∈ q then some q
  else if q.length < 1024 ∧ cost q + key.path.length ≤ budget
    then some (q ++ [key]) else none

theorem reuse (budget : Nat) (q : Entries) (key : Key) (present : key ∈ q) :
    add budget q key = some q := by simp [add, present]

theorem limit (budget : Nat) (q : Entries) (key : Key) :
    add budget q key = none ↔
    key ∉ q ∧ (1024 ≤ q.length ∨ budget < cost q + key.path.length) := by
  by_cases old : key ∈ q
  · simp [add, old]
  · simp only [add, if_neg old]
    split <;> simp [old] <;> omega

variable {budget : Nat} {q next : Entries}

theorem insertion {key : Key} (valid : Valid budget q)
    (ok : add budget q key = some next) :
    Valid budget next ∧ q <+: next ∧ ∀ k, k ∈ next ↔ k ∈ q ∨ k = key := by
  unfold add at ok
  split at ok
  · next old =>
    obtain rfl := Option.some.inj ok
    refine ⟨valid, List.prefix_refl _, ?_⟩
    intro k
    exact ⟨Or.inl, fun h => h.elim id (fun eq => eq.symm ▸ old)⟩
  · next fresh =>
    split at ok
    · next fits =>
      obtain rfl := Option.some.inj ok
      refine ⟨⟨?_, by simp; omega, ?_⟩, List.prefix_append _ _, by simp⟩
      · simp only [List.nodup_append, List.mem_singleton]
        refine ⟨valid.distinct, by simp, ?_⟩
        rintro a member b rfl rfl
        contradiction
      · simpa [cost] using fits.2
    · contradiction

def enqueue (budget : Nat) (q : Entries) : Entries → Option Entries
  | [] => some q
  | key :: tail => (add budget q key).bind (fun larger => enqueue budget larger tail)

theorem batch {keys : Entries} (valid : Valid budget q)
    (ok : enqueue budget q keys = some next) :
    Valid budget next ∧ q <+: next ∧ ∀ k, k ∈ next ↔ k ∈ q ∨ k ∈ keys := by
  induction keys generalizing q with
  | nil =>
    obtain rfl := Option.some.inj ok
    exact ⟨valid, List.prefix_refl _, by simp⟩
  | cons key rest ih =>
    obtain ⟨mid, moved, done⟩ := Option.bind_eq_some_iff.mp ok
    obtain ⟨safe, grew, inserted⟩ := insertion valid moved
    obtain ⟨last, more, finished⟩ := ih safe done
    exact ⟨last, grew.trans more, by simp [finished, inserted, or_assoc]⟩

/-- The negative import key in moduleBinding continues to designate
the same row when discovery later appends more files. -/
theorem stable_row {keys : Entries} (valid : Valid budget q)
    (ok : enqueue budget q keys = some next) (i : Nat) (existsRow : i < q.length) :
    next[i]? = q[i]? := by
  have same := List.prefix_iff_getElem?.mp (batch valid ok).2.1 i existsRow
  rw [List.getElem?_eq_getElem existsRow]
  exact same

/-- Scan time is counted in completed or attempted rows. The fuel field
is proof instrumentation. The compiler advances one cursor eight cells
at a time until the cursor reaches the current end. -/
inductive Stop where
  | done | limit | timeout
  deriving DecidableEq

structure Report where
  rows : Entries
  visits : Entries
  status : Stop

abbrev Dependencies := Key → Entries

def run (budget : Nat) (deps : Dependencies) (i : Nat) (q : Entries) : Nat → Report
  | 0 => ⟨q, [], if i < q.length then .timeout else .done⟩
  | fuel + 1 =>
    match q[i]? with
    | none => ⟨q, [], .done⟩
    | some key =>
      match enqueue budget q (deps key) with
      | none => ⟨q, [key], .limit⟩
      | some larger =>
        let later := run budget deps (i + 1) larger fuel
        { later with visits := key :: later.visits }

inductive Reachable (roots : Entries) (deps : Dependencies) : Key → Prop
  | root (present : k ∈ roots) : Reachable roots deps k
  | link (prior : Reachable roots deps k) (edge : child ∈ deps k) :
      Reachable roots deps child

structure Scan (budget : Nat) (roots : Entries) (deps : Dependencies)
    (i : Nat) (q : Entries) (r : Report) : Prop where
  safe : Valid budget r.rows
  old : q <+: r.rows
  only : ∀ k ∈ r.rows, Reachable roots deps k
  visited : r.visits <+: r.rows.drop i
  halted : r.status ≠ .timeout
  complete : r.status = .done →
    r.visits = r.rows.drop i ∧ ∀ k ∈ r.visits, ∀ d ∈ deps k, d ∈ r.rows

variable {roots : Entries} {deps : Dependencies}

private theorem atEnd {i : Nat} (safe : Valid budget q) (ended : q.length ≤ i)
    (prior : ∀ k ∈ q, Reachable roots deps k) :
    Scan budget roots deps i q ⟨q, [], .done⟩ := by
  exact ⟨safe, List.prefix_refl _, prior, by simp, by simp,
    by simp [List.drop_of_length_le ended]⟩

private theorem front {i : Nat} {key : Key} (old : q <+: next) (selected : q[i]? = some key) :
    next.drop i = key :: next.drop (i + 1) := by
  obtain ⟨valid, eq⟩ := List.getElem?_eq_some_iff.mp selected
  have atIndex := List.prefix_iff_getElem?.mp old i valid
  rw [eq] at atIndex
  obtain ⟨ok, val⟩ := List.getElem?_eq_some_iff.mp atIndex
  rw [List.drop_eq_getElem_cons ok, val]

theorem scan {fuel i : Nat} (enough : 1024 ≤ fuel + i) (safe : Valid budget q)
    (prior : ∀ k ∈ q, Reachable roots deps k) :
    Scan budget roots deps i q (run budget deps i q fuel) := by
  induction fuel generalizing i q with
  | zero =>
    have := safe.capacity
    have ended : q.length ≤ i := by omega
    rw [run, if_neg (by omega)]
    exact atEnd safe ended prior
  | succ fuel ih =>
    rw [run]
    cases selected : q[i]? with
    | none =>
      have ended : q.length ≤ i := by
        by_cases inside : i < q.length
        · rw [List.getElem?_eq_getElem inside] at selected
          contradiction
        · omega
      exact atEnd safe ended prior
    | some key =>
      simp only
      cases added : enqueue budget q (deps key) with
      | none =>
        simp only
        refine ⟨safe, List.prefix_refl _, prior, ?_, by simp, by simp⟩
        simp [front (List.prefix_refl _) selected]
      | some larger =>
        simp only
        obtain ⟨valid, grew, members⟩ := batch safe added
        have seen := prior key (List.mem_of_getElem? selected)
        have reachable : ∀ k ∈ larger, Reachable roots deps k := by
          intro k member
          rcases (members k).mp member with old | child
          · exact prior k old
          · exact .link seen child
        have later := ih (by omega : 1024 ≤ fuel + (i + 1)) valid reachable
        have extended := grew.trans later.old
        refine ⟨later.safe, extended, later.only, ?_, later.halted, ?_⟩
        · rw [front extended selected]
          exact List.cons_prefix_cons.mpr ⟨rfl, later.visited⟩
        · intro done
          obtain ⟨all, closed⟩ := later.complete done
          refine ⟨?_, ?_⟩
          · rw [front extended selected]; exact congrArg (key :: ·) all
          · intro k member d edge
            rcases List.mem_cons.mp member with rfl | other
            · exact later.old.subset ((members d).mpr (.inr edge))
            · exact closed k other d edge

/-- Entrypoints may be supplied more than once. Retaining their first
positions is enough for the reachability proof. -/
theorem initialized (created : enqueue budget [] roots = some q) :
    Valid budget q ∧ ∀ k, k ∈ q ↔ k ∈ roots := by
  obtain ⟨valid, _, all⟩ := batch (empty_valid _) created
  exact ⟨valid, by simpa using all⟩

/-- Starting from the deduplicated entries, any sequence of import
edges, including cycles, gives at most 1024 distinct visits. The scan
either completes or stops at a capacity guard. -/
theorem finite_scan (created : enqueue budget [] roots = some q) (deps : Dependencies) :
    let r := run budget deps 0 q 1024
    (r.status = .done ∨ r.status = .limit) ∧ r.visits.Nodup ∧
    r.visits.length ≤ 1024 ∧ cost r.rows ≤ budget := by
  obtain ⟨safe, members⟩ := initialized created
  have result := scan (roots := roots) (deps := deps) (fuel := 1024) (i := 0)
    (by decide) safe (fun k h => .root ((members k).mp h))
  have visited := result.visited
  rw [List.drop_zero] at visited
  refine ⟨?_, visited.sublist.nodup result.safe.distinct,
    Nat.le_trans visited.length_le result.safe.capacity, result.safe.storage⟩
  have stops := result.halted
  generalize (run budget deps 0 q 1024).status = status at *
  cases status <;> simp_all

/-- A completed queue is exactly the transitive closure of the initial
entries under the accepted imports. It cannot skip a dependency or
invent an unreachable file. -/
theorem exact_reachability (created : enqueue budget [] roots = some q)
    (done : (run budget deps 0 q 1024).status = .done) :
    let r := run budget deps 0 q 1024
    r.visits = r.rows ∧ r.visits.Nodup ∧
    ∀ k, k ∈ r.visits ↔ Reachable roots deps k := by
  obtain ⟨safe, members⟩ := initialized created
  have result := scan (roots := roots) (deps := deps) (fuel := 1024) (i := 0)
    (by decide) safe (fun k h => .root ((members k).mp h))
  obtain ⟨all, closed⟩ := result.complete done
  rw [List.drop_zero] at all
  rw [all] at closed
  refine ⟨all, (finite_scan created deps).2.1, ?_⟩
  intro k
  rw [all]
  constructor
  · exact result.only k
  · intro reachable
    induction reachable with
    | root given => exact result.old.subset ((members _).mpr given)
    | link previous edge ih => exact closed _ ih _ edge

/-- The new path region is [1948192,1975000). It cannot overflow on an
accepted insertion, and eight-word rows follow the cursor in order. -/
theorem placement (key : Key)
    (fresh : key ∉ q) (accepted : add (1975000 - 1948192) q key = some next)
    (slot : Fin 8) :
    1948192 + cost q + key.path.length ≤ 1975000 ∧
    1985200 + q.length * 8 + slot.val < 1993392 := by
  rw [add, if_neg fresh] at accepted
  split at accepted
  · omega
  · contradiction

/-- `workspaceRead` routes standard keys exclusively to libraryLookup.
Failure in that namespace never substitutes a local file. -/
def source {α : Type} (library workspace : Bytes → Option α) (key : Key) :=
  if key.standard then library key.path else workspace key.path

theorem no_fallback {α : Type} (library workspace : Bytes → Option α) (path : Bytes)
    (missing : library path = none) :
    source library workspace ⟨true, path⟩ = none ∧
    source library workspace ⟨false, path⟩ = workspace path := by
  simp [source, missing]

/- The a.ax / b.ax cycle from test-workspace.sh, after normalization.
Testing with two units of fuel also exercises the exact stopping case. -/
private def a : Key := ⟨false, [97#8, 46#8, 97#8, 120#8]⟩
private def b : Key := ⟨false, [98#8, 46#8, 97#8, 120#8]⟩
private def cycle : Dependencies := fun key => if key = a then [b] else [a]

example : relative b [46, 47, 115, 114, 99, 47, 46, 46, 47, 97, 46, 97, 120] =
    some a := by decide
example : enqueue 8 [] [a, a, b, a] = some [a, b] := by decide
example : (run 8 cycle 0 [a] 2).visits = [a, b] := by decide
example : (run 8 cycle 0 [a] 2).status = .done := by decide
example : (run 7 cycle 0 [a] 2).status = .limit := by decide
example : add 4 [a] a = some [a] := by decide
example : add 4 [a] ⟨true, a.path⟩ = none := by decide

end Axiom.Native.Queue
