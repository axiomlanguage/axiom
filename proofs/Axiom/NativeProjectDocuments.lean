import Axiom.NativeImportPolicy
import Axiom.NativeProjectDFS
import Axiom.NativeScopes

/-!
# Whole documents in executable projects

The loader supplies a finite snapshot, validated paths, canonical row
indices, decoded records, interned raw names and final scope links.
We model decisions on that snapshot, not file reads or syntax. Files
reaching executable traversal must have passed projectValidate. An
explicit root must be a source. A document supplies neither tokens nor
executable declarations. A document binding has no requested member.
-/

namespace Axiom.Native.Project.Documents
open ImportPolicy ImportPolicy.ImportIssue

abbrev Status := File → Nat

/-- bindingDecision in workspace-issues.ax. A missing path has no row;
an unavailable file with a canonical row has status 5. -/
def decision (status : Status) (target : Option File) (whole : Bool) :=
  let code := (target.map status).getD 0
  importDecision ⟨true, true, target.isSome, decide (code ≠ 0 ∧ code ≠ 5),
    code == 3, code == 4, whole, whole⟩

theorem document_form (status : Status) (target : Option File) (whole : Bool) :
    decision status target whole = importOk ↔
      whole = true ∧ ∃ i, target = some i ∧ status i = 4 := by
  unfold decision
  rw [(forms _).1]
  cases target <;> simp [Ready] <;> grind

theorem visit_form (status : Status) (i : File) (whole : Bool)
    (validated : status i = 2 ∨ status i = 4) :
    decision status (some i) whole = inspectExports ↔ status i = 2 ∧ whole = false := by
  unfold decision
  rw [(forms _).2.2.2]
  rcases validated with h | h <;> simp [Ready, h]

/-- Imports with the wrong form fail before publishing a selector. -/
theorem malformed (status : Status) (i : File) (whole : Bool) :
    decision status none whole = unsupportedPath ∧
    (status i = 5 → decision status (some i) whole = unavailableFile) ∧
    (status i = 3 → decision status (some i) whole = draftFile) ∧
    (status i = 4 → decision status (some i) false = wholeDocumentRequired) ∧
    (status i = 2 → decision status (some i) true = sourceAsDocument) := by
  refine ⟨rfl, ?_, ?_, ?_, ?_⟩ <;> intro h <;> simp [decision, importDecision, h]

/- A checked binding that does not push a child still consumes one
record. DFS.none represents that visit just like any non-import row.
Projection is used only after the caller has rejected failed decisions. -/
def edge (status : Status) : Option File → Option File
  | none => none
  | some i => if status i = 2 then some i else none

theorem checked_edge (status : Status) (i : File) (whole : Bool)
    (validated : status i = 2 ∨ status i = 4)
    (allowed : decision status (some i) whole = inspectExports ∨
      decision status (some i) whole = importOk) :
    (edge status (some i) = some i ↔ whole = false) ∧
    (edge status (some i) = none ↔ whole = true ∧ status i = 4) := by
  rw [visit_form status i whole validated, document_form] at allowed
  simp only [edge]
  grind

theorem edge_iff (status : Status) (records : DFS.Records) (i : File) :
    some i ∈ records.map (edge status) ↔ some i ∈ records ∧ status i = 2 := by
  rw [List.mem_map]
  constructor
  · rintro ⟨_ | j, mem, same⟩
    · contradiction
    · simp only [edge] at same
      split at same
      · cases Option.some.inj same
        exact ⟨mem, by assumption⟩
      · contradiction
  · rintro ⟨mem, source⟩
    exact ⟨some i, mem, by simp [edge, source]⟩

def executable (g : DFS.Graph) (status : Status) : DFS.Graph where
  rows := g.rows
  records x := (g.records x).map (edge status)
  standard := g.standard
  path := g.path
  entry := g.entry
  capacity := g.capacity
  bound x hx := by simpa using g.bound x hx
  links x hx y hy := g.links x hx y ((edge_iff _ _ _).mp hy).1

/-- Single-root coverage with explicit cycle handling from projectOrder.
Documents cannot be used as intermediate hops either. -/
inductive Via (g : DFS.Graph) (status : Status) : File → Prop
  | entry : Via g status 0
  | child (seen : Via g status x) (link : some y ∈ g.records x)
      (source : status y = 2) : Via g status y

theorem via_exact (g : DFS.Graph) (status : Status) (i : File) :
    DFS.Reach (executable g status) i ↔ Via g status i := by
  constructor
  · intro reach
    induction reach with
    | entry => exact .entry
    | child _ link ih =>
      have h := (edge_iff _ _ _).mp link
      exact .child ih h.1 h.2
  · intro via
    induction via with
    | entry => exact .entry
    | child _ link source ih => exact .child ih ((edge_iff _ _ _).mpr ⟨link, source⟩)

theorem first_order (g : DFS.Graph) (status : Status) (entry : status 0 = 2)
    (fuel : Nat) (enough : 1024 * 6061 ≤ fuel) :
    let graph := executable g status
    let final := DFS.run graph (DFS.start graph) fuel
    final.stack = [] ∧ (DFS.output graph final).Nodup ∧
    ∀ i, i ∈ DFS.output graph final ↔
      Via g status i ∧ status i = 2 ∧ DFS.builtin g i = false := by
  intro graph final
  obtain ⟨empty, _, unique, _, covers⟩ :=
    DFS.project_order graph fuel (Nat.le_trans (DFS.budget graph) enough)
  refine ⟨empty, unique, fun i => ?_⟩
  rw [covers i, via_exact]
  change (Via g status i ∧ DFS.builtin g i = false) ↔ _
  constructor
  · rintro ⟨via, emitted⟩
    refine ⟨via, ?_, emitted⟩
    cases via with
    | entry => exact entry
    | child _ _ source => exact source
  · exact fun h => ⟨h.1, h.2.2⟩

/-- The optional second root reuses the first visit's completed rows.
Every active frame and every pending edge must remain source-only. -/
def ReadyStack (status : Status) (s : DFS.State) :=
  (∀ i ∈ s.done, status i = 2) ∧
  ∀ f ∈ s.stack, status f.owner = 2 ∧ ∀ i, some i ∈ f.pending → status i = 2

private theorem ready_frame (g : DFS.Graph) (status : Status) (i : File) :
    ∀ j, some j ∈ (executable g status).records i → status j = 2 :=
  fun j edgeMem => ((edge_iff status (g.records i) j).mp edgeMem).2

theorem step_sources (g : DFS.Graph) (status : Status) (s : DFS.State)
    (ok : ReadyStack status s) : ReadyStack status (DFS.step (executable g status) s) := by
  obtain ⟨done, stack⟩ := s
  cases stack with
  | nil => exact ok
  | cons f rest =>
    obtain ⟨owner, records⟩ := f
    cases records with
    | nil =>
      simp only [ReadyStack, DFS.step, List.forall_mem_cons, List.mem_append,
        List.mem_singleton] at *
      grind
    | cons r rs =>
      simp only [ReadyStack, List.forall_mem_cons] at ok
      have tail : ∀ i, some i ∈ rs → status i = 2 :=
        fun i mem => ok.2.1.2 i (List.mem_cons_of_mem _ mem)
      cases r with
      | none =>
        exact ⟨ok.1, List.forall_mem_cons.mpr ⟨⟨ok.2.1.1, tail⟩, ok.2.2⟩⟩
      | some i =>
        have source := ok.2.1.2 i (by simp)
        simp only [DFS.step]
        split
        · exact ⟨ok.1, List.forall_mem_cons.mpr ⟨⟨ok.2.1.1, tail⟩, ok.2.2⟩⟩
        · exact ⟨ok.1, List.forall_mem_cons.mpr ⟨⟨source, ready_frame g status i⟩,
            List.forall_mem_cons.mpr ⟨⟨ok.2.1.1, tail⟩, ok.2.2⟩⟩⟩

theorem run_sources (g : DFS.Graph) (status : Status) (s : DFS.State)
    (ok : ReadyStack status s) (fuel : Nat) :
    ReadyStack status (DFS.run (executable g status) s fuel) := by
  induction fuel generalizing s with
  | zero => exact ok
  | succ n ih => exact ih _ (step_sources g status s ok)

def projectOrder (g : DFS.Graph) (status : Status) (extra : Bool) (firstFuel n : Nat) :=
  let graph := executable g status
  let done := (DFS.run graph (DFS.start graph) firstFuel).done
  let seed : DFS.State := ⟨done, [⟨1, graph.records 1⟩]⟩
  let final := if extra ∧ 1 ∉ done then DFS.run graph seed n else DFS.State.mk done []
  DFS.output graph final

theorem source_only (g : DFS.Graph) (status : Status) (extra : Bool) (firstFuel fuel : Nat)
    (entry : status 0 = 2) (second : extra → status 1 = 2) :
    ∀ i ∈ projectOrder g status extra firstFuel fuel, status i = 2 := by
  let graph := executable g status
  have initial : ReadyStack status (DFS.start graph) := by
    simp only [ReadyStack, DFS.start, List.forall_mem_cons]
    exact ⟨by simp, ⟨entry, ready_frame g status 0⟩, by simp⟩
  have done := (run_sources g status _ initial firstFuel).1
  intro i present
  simp only [projectOrder, DFS.output] at present
  split at present
  · rename_i active
    let seed : DFS.State := ⟨(DFS.run graph (DFS.start graph) firstFuel).done,
      [⟨1, graph.records 1⟩]⟩
    have valid : ReadyStack status seed := by
      simp only [ReadyStack, seed, List.forall_mem_cons]
      exact ⟨done, ⟨second active.1, ready_frame g status 1⟩, by simp⟩
    exact (run_sources g status seed valid fuel).1 i (List.mem_filter.mp present).1
  · exact done i (List.mem_filter.mp present).1

/-- No scheduled compiler input can distinguish a change confined to
opaque payloads. This fixes the file table, source rows and bindings. -/
theorem document_irrelevance {α : Type} (g : DFS.Graph) (status : Status)
    (extra : Bool) (firstFuel fuel : Nat) (entry : status 0 = 2) (second : extra → status 1 = 2)
    (before after : File → α) (same : ∀ i, status i = 2 → before i = after i) :
    let order := projectOrder g status extra firstFuel fuel
    order.map before = order.map after := by
  apply List.map_congr_left
  intro i present
  exact same i (source_only g status extra firstFuel fuel entry second i present)

structure Directory where
  count : Nat
  capacity : count ≤ 1024
  status : Status

/-- projectDocument compares the file selector with the end of the
live directory before consulting the status at offset six. -/
def projectDocument (dir : Directory) (selector : Nat) : Option File :=
  if selector < 20000000 then none
  else if h : selector - 20000000 < dir.count then
    let f : File := ⟨selector - 20000000, Nat.lt_of_lt_of_le h dir.capacity⟩
    if dir.status f = 4 then some f else none
  else none

theorem document_exact (dir : Directory) (selector : Nat) (file : File) :
    projectDocument dir selector = some file ↔
      selector = space file ∧ file.val < dir.count ∧ dir.status file = 4 := by
  unfold projectDocument
  split
  · constructor
    · intro impossible; contradiction
    · rintro ⟨eq, _, _⟩
      unfold space at eq
      omega
  · split
    · rename_i good
      let f : File := ⟨selector - 20000000, Nat.lt_of_lt_of_le good dir.capacity⟩
      have eq : f = file ↔ selector = space file := by
        rw [Fin.ext_iff]
        simp only [f, space]
        omega
      change (if dir.status f = 4 then some f else none) = some file ↔ _
      have bound : f.val < dir.count := good
      grind
    · constructor
      · intro impossible; contradiction
      · rintro ⟨eq, live, _⟩
        unfold space at eq
        omega

theorem selector_row (dir : Directory) {selector : Nat} {i : File}
    (ok : projectDocument dir selector = some i) :
    1985200 + (selector - 20000000) * 8 = row i ∧
    row i + 6 < 1985200 + 8 * dir.count ∧ row i + 6 < 1993392 ∧ dir.status i = 4 := by
  obtain ⟨rfl, small, foundDoc⟩ := (document_exact _ _ _).mp ok
  have := dir.capacity
  unfold space row
  omega

/-- Decode the actual projectStash word with requested position zero.
projectAlias keeps both the importing file and the target row. -/
theorem snapshot_selector (dir : Directory) (owner target : File) (label : Nat)
    (spelling : 1 ≤ label ∧ label ≤ 1939996) (live : target.val < dir.count)
    (checked : decision dir.status (some target) true = importOk) :
    let entry := aliasWord owner target label 0
    let pair := entry / 4000000000000
    entry < 2^63 ∧ entry % 2000000 = 0 ∧ entry / 2000000 % 2000000 = label ∧
      pair / 1024 = owner.val ∧ projectDocument dir (20000000 + pair % 1024) = some target := by
  have fields := alias_fields owner target label 0 spelling (by decide)
  have doc : dir.status target = 4 := by
    simpa using ((document_form _ _ _).mp checked).2
  simp only [document_exact, space]
  omega

/-- scopeUse saves the owner, enclosing block and spelling. auditUses
consults the final block table, so even a later declaration can hide
the alias. A File argument witnesses an active project owner. -/
def attach (dir : Directory) (m : Memory) (t : Scopes.Table) (b : Scopes.Blocks)
    (owner : File) (scope raw : Nat) (tail : List Nat) : Option File :=
  if tail ≠ [] ∨ Scopes.search t b raw 8192 scope ≠ none then none
  else (find m (key owner raw)).bind (projectDocument dir)

variable {dir : Directory} {m next : Memory} {t : Scopes.Table} {b : Scopes.Blocks}
  {owner target : File} {scope raw : Nat} {tail : List Nat}

theorem attachment_exact :
    attach dir m t b owner scope raw tail = some target ↔
      tail = [] ∧ Scopes.search t b raw 8192 scope = none ∧
      Probe.lookup m (key owner raw) = some (space target) ∧
      target.val < dir.count ∧ dir.status target = 4 := by
  unfold attach
  split
  · grind
  · rw [Option.bind_eq_some_iff]
    have read := found m (key owner raw) (space target) (by unfold space; omega)
    simp only [document_exact]
    grind

theorem later_shadow {ancestors outer : List Nat} {block id : Nat}
    (route : Scopes.Route b scope (ancestors ++ block :: outer))
    (nearer : ∀ x ∈ ancestors, Scopes.direct t x raw = none)
    (localHit : Scopes.direct t block raw = some id) :
    attach dir m t b owner scope raw tail = none := by
  have blocked := Scopes.closest route nearer localHit
  simp [attach, blocked]

theorem missing (absent : Probe.lookup m (key owner raw) = none) :
    attach dir m t b owner scope raw tail = none := by
  cases result : attach dir m t b owner scope raw tail with
  | none => rfl
  | some file =>
    have linked := (attachment_exact.mp result).2.2.1
    rw [absent] at linked
    contradiction

theorem module_rejected (moduleRow : dir.status target = 2)
    (alias : Probe.lookup m (key owner raw) = some (space target)) :
    attach dir m t b owner scope raw tail = none := by
  cases result : attach dir m t b owner scope raw tail with
  | none => rfl
  | some file =>
    obtain ⟨_, _, stored, _, status⟩ := attachment_exact.mp result
    have same : target = file := by
      have eq : space target = space file := Option.some.inj (alias.symm.trans stored)
      unfold space at eq
      exact Fin.ext (by omega)
    rw [same] at moduleRow
    omega

/-- The new early guard in projectReference precedes any ordinary
namespace member lookup. No declaration at the requested member can
override this test. -/
def runtime (dir : Directory) (m : Memory) (owner : File) (raw : Nat) (fields : List Nat) :=
  if ((find m (key owner raw)).bind (projectDocument dir)).isSome then none
  else reference m owner raw fields

theorem no_runtime (attached : attach dir m t b owner scope raw tail = some target) :
    own m (key owner raw) = none ∧
    ∀ fields, runtime dir m owner raw fields = none := by
  have alias := (attachment_exact.mp attached).2.2.1
  refine ⟨no_reexport _ _ _ (by unfold space; omega) alias, ?_⟩
  unfold attach at attached
  split at attached
  · contradiction
  · intro fields; simp [runtime, attached]

theorem unambiguous (attached : attach dir m t b owner scope raw tail = some target)
    (newSelector : Nat) :
    Probe.insert m (key owner raw) newSelector = none ∧
    ∀ other, attach dir m t b owner scope raw tail = some other → other = target := by
  exact ⟨Probe.occupied _ _ _ _ (attachment_exact.mp attached).2.2.1,
    fun _ result => Option.some.inj (result.symm.trans attached)⟩

theorem installed (valid : Raw raw)
    (put : Probe.insert m (key owner raw) (space target) = some next)
    (live : target.val < dir.count) (doc : dir.status target = 4)
    (clear : Scopes.search t b raw 8192 scope = none) :
    attach dir next t b owner scope raw [] = some target := by
  have range := scoped_key owner raw valid
  have fits : Probe.Valid (key owner raw) (space target) := by
    unfold Probe.Valid space
    omega
  exact attachment_exact.mpr ⟨rfl, clear, (Probe.placed fits put).1, live, doc⟩

/-- A new binding cannot give another file access by the same spelling.
The lookup table is visible, as proved for the installation trace. -/
theorem file_local {other : File} (distinct : owner ≠ other) (valid : Raw raw)
    (visible : Probe.Visible m) (absent : Probe.lookup m (key other raw) = none)
    (put : Probe.insert m (key owner raw) (space target) = some next) :
    attach dir next t b other scope raw tail = none := by
  have range := scoped_key owner raw valid
  have fits : Probe.Valid (key owner raw) (space target) := by
    unfold Probe.Valid space
    omega
  have separate : key other raw ≠ key owner raw :=
    fun eq => distinct ((key_exact _ _ _ _ valid valid).mp eq).1.symm
  apply missing
  rw [(Probe.visible_insert fits put visible).2, if_neg separate, absent]

end Axiom.Native.Project.Documents
