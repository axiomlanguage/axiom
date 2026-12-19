import Axiom.NativeProjectLayout

/-!
# Iterative postorder on a finite project snapshot

Model `projectPush` and `projectOrder` in `compiler/project-reader.ax`.
A frame's pending list is the suffix beginning at its record cursor.
A binding record supplies a checked child row. Other records still cost
one iteration. The file table is immutable throughout this phase.

The loader supplies at most 1024 rows, including entry zero. A file
contains at most 6060 non-root records, from the 6061-record workspace
capacity. We assume correctly decoded rows, record kinds, endpoints,
file keys and links. The proof does not verify these decoders.
-/

namespace Axiom.Native.Project.DFS

abbrev Records := List (Option File)

structure Graph where
  rows : List File
  records : File → Records
  standard : File → Bool
  path : File → Bytes
  entry : 0 ∈ rows
  capacity : rows.length ≤ 1024
  bound : ∀ x ∈ rows, (records x).length ≤ 6060
  links : ∀ x ∈ rows, ∀ y, some y ∈ records x → y ∈ rows

inductive Reach (g : Graph) : File → Prop
  | entry : Reach g 0
  | child (parent : Reach g x) (edge : some y ∈ g.records x) : Reach g y

theorem live {g : Graph} {x : File} (reached : Reach g x) : x ∈ g.rows := by
  induction reached with
  | entry => exact g.entry
  | child _ edge ih => exact g.links _ ih _ edge

structure Frame where
  owner : File
  pending : Records

structure State where
  done : List File
  stack : List Frame

/-- Color two means completed, one means active, zero means neither.
The completion history includes the built-in effects module, whose
declarations are processed separately from the ordinary output. -/
def State.marked (s : State) := s.done ++ s.stack.map Frame.owner
def color (s : State) (x : File) : Nat :=
  if x ∈ s.done then 2 else if x ∈ s.marked then 1 else 0

def start (g : Graph) : State := ⟨[], [⟨0, g.records 0⟩]⟩

def step (g : Graph) (s : State) : State :=
  match s.stack with
  | [] => s
  | ⟨x, []⟩ :: rest => ⟨s.done ++ [x], rest⟩
  | ⟨x, record :: records⟩ :: rest =>
    let tail := Frame.mk x records :: rest
    match record with
    | none => ⟨s.done, tail⟩
    | some y =>
      if y ∈ s.marked then ⟨s.done, tail⟩
      else ⟨s.done, ⟨y, g.records y⟩ :: tail⟩

/-- Fuel counts iterations in the proof. Execution stabilizes when
the stack empties. The compiler itself has no fuel counter. -/
def run (g : Graph) (s : State) : Nat → State
  | 0 => s
  | n + 1 => run g (step g s) n

/-- Every pending edge belongs to this file. All edges not remaining
in its suffix have already reached a marked file. -/
def Pending (g : Graph) (marked : List File) (f : Frame) : Prop :=
  (∀ y, some y ∈ f.pending → some y ∈ g.records f.owner) ∧
  ∀ y, some y ∈ g.records f.owner → y ∈ marked ∨ some y ∈ f.pending

structure Valid (g : Graph) (s : State) : Prop where
  unique : s.marked.Nodup
  root : 0 ∈ s.marked
  sound : ∀ x ∈ s.marked, Reach g x
  closed : ∀ x ∈ s.done, ∀ y, some y ∈ g.records x → y ∈ s.marked
  pending : ∀ f ∈ s.stack, Pending g s.marked f

theorem initial (g : Graph) : Valid g (start g) := by
  refine ⟨by simp [start, State.marked], by simp [start, State.marked], ?_, ?_, ?_⟩
  · intro x present
    obtain rfl : x = 0 := by simpa [start, State.marked] using present
    exact .entry
  · intro x present; cases present
  · intro f present
    obtain rfl : f = ⟨0, g.records 0⟩ := by simpa [start] using present
    exact ⟨fun _ h => h, fun _ h => Or.inr h⟩

private theorem count_le {xs ys : List File} (unique : xs.Nodup)
    (subset : ∀ i ∈ xs, i ∈ ys) : xs.length ≤ ys.length := by
  induction xs generalizing ys with
  | nil => simp
  | cons x rest ih =>
    obtain ⟨fresh, tail⟩ := List.nodup_cons.mp unique
    obtain ⟨a, b, rfl⟩ := List.mem_iff_append.mp (subset x (by simp))
    have smaller : rest.length ≤ (a ++ b).length := by
      apply ih tail
      intro i inside
      have member := subset i (by simp [inside])
      have ne : i ≠ x := by intro eq; subst i; contradiction
      simpa [ne] using member
    simp only [List.length_append, List.length_cons] at smaller ⊢
    omega

theorem capacity {g : Graph} {s : State} (ok : Valid g s) :
    s.done.length + s.stack.length ≤ 1024 := by
  have count := count_le (ys := g.rows) ok.unique (fun i h => live (ok.sound i h))
  simpa [State.marked] using Nat.le_trans count g.capacity

/-- A completed frame contributes exactly one final iteration. Every
unseen file reserves its maximum record count plus that iteration. -/
def remaining : List Frame → Nat
  | [] => 0
  | f :: rest => f.pending.length + 1 + remaining rest

def work (s : State) :=
  (1024 - (s.done.length + s.stack.length)) * 6061 + remaining s.stack

structure Progress (g : Graph) (s t : State) : Prop where
  valid : Valid g t
  less : work t < work s
  marked : ∀ x ∈ s.marked, x ∈ t.marked
  completed : ∀ x ∈ s.done, x ∈ t.done

variable {g : Graph} {x y : File} {done : List File} {rest : List Frame} {rs : Records}

private theorem finish (ok : Valid g ⟨done, ⟨x, []⟩ :: rest⟩) :
    Progress g ⟨done, ⟨x, []⟩ :: rest⟩ ⟨done ++ [x], rest⟩ := by
  have same : (State.mk (done ++ [x]) rest).marked =
      (State.mk done (⟨x, []⟩ :: rest)).marked := by simp [State.marked, List.append_assoc]
  have seen := ok.pending ⟨x, []⟩ (by simp)
  refine ⟨⟨same.symm ▸ ok.unique, same.symm ▸ ok.root, ?_, ?_, ?_⟩,
    ?_, fun _ h => same.symm ▸ h, fun _ h => by simp [h]⟩
  · rw [same]; exact ok.sound
  · intro i member j edge
    rw [same]
    rcases List.mem_append.mp member with prior | last
    · exact ok.closed i prior j edge
    · have eq : i = x := by simpa using last
      subst i
      exact (seen.2 j edge).resolve_right (by simp)
  · intro f pending
    rw [same]
    exact ok.pending f (by simp [pending])
  · simp only [work, remaining, List.length_append, List.length_cons, List.length_nil]
    omega

private theorem consume {r : Option File} (ok : Valid g ⟨done, ⟨x, r :: rs⟩ :: rest⟩)
    (processed : ∀ z, r = some z → z ∈ (State.mk done (⟨x, r :: rs⟩ :: rest)).marked) :
    Progress g ⟨done, ⟨x, r :: rs⟩ :: rest⟩ ⟨done, ⟨x, rs⟩ :: rest⟩ := by
  refine ⟨⟨ok.unique, ok.root, ok.sound, ok.closed, ?_⟩,
    ?_, fun _ h => h, fun _ h => h⟩
  · intro f member
    rcases List.mem_cons.mp member with rfl | later
    · have current := ok.pending ⟨x, r :: rs⟩ (by simp)
      refine ⟨fun z h => current.1 z (List.mem_cons_of_mem _ h), ?_⟩
      intro z edge
      rcases current.2 z edge with marked | pending
      · exact Or.inl marked
      · rcases List.mem_cons.mp pending with eq | tail
        · exact Or.inl (processed z eq.symm)
        · exact Or.inr tail
    · exact ok.pending f (List.mem_cons_of_mem _ later)
  · simp only [work, remaining, List.length_cons]
    omega

private theorem push (ok : Valid g ⟨done, ⟨x, some y :: rs⟩ :: rest⟩)
    (fresh : y ∉ (State.mk done (⟨x, some y :: rs⟩ :: rest)).marked) :
    Progress g ⟨done, ⟨x, some y :: rs⟩ :: rest⟩
      ⟨done, ⟨y, g.records y⟩ :: ⟨x, rs⟩ :: rest⟩ := by
  let s := State.mk done (⟨x, some y :: rs⟩ :: rest)
  let t := State.mk done (⟨y, g.records y⟩ :: ⟨x, rs⟩ :: rest)
  have current := ok.pending ⟨x, some y :: rs⟩ (by simp)
  have source := ok.sound x (by simp [State.marked])
  have found : Reach g y := .child source (current.1 y (by simp))
  have membership (i : File) : i ∈ t.marked ↔ i = y ∨ i ∈ s.marked := by
    simp only [s, t, State.marked, List.map_cons, List.mem_append, List.mem_cons]
    exact or_left_comm
  have grow (i : File) (old : i ∈ s.marked) : i ∈ t.marked :=
    (membership i).mpr (.inr old)
  have add : y ∈ t.marked := (membership y).mpr (.inl rfl)
  have unique : t.marked.Nodup := by
    have prior := ok.unique
    simp only [State.marked, List.map_cons, List.nodup_append] at prior
    simp only [State.marked, List.map_cons, List.mem_append, not_or] at fresh
    simp only [t, State.marked, List.map_cons, List.nodup_append]
    refine ⟨prior.1, List.nodup_cons.mpr ⟨fresh.2, prior.2.1⟩, ?_⟩
    intro a ha b hb same
    rcases List.mem_cons.mp hb with rfl | later
    · exact fresh.1 (same ▸ ha)
    · exact prior.2.2 a ha b later same
  have next : Valid g t := by
    refine ⟨unique, grow _ ok.root, ?_, ?_, ?_⟩
    · intro i member
      rcases (membership i).mp member with rfl | old
      · exact found
      · exact ok.sound _ old
    · intro i member z edge
      exact grow _ (ok.closed i member z edge)
    · intro f member
      rcases List.mem_cons.mp member with rfl | tail
      · exact ⟨fun _ h => h, fun _ h => Or.inr h⟩
      rcases List.mem_cons.mp tail with rfl | later
      · refine ⟨fun z h => current.1 z (List.mem_cons_of_mem _ h), ?_⟩
        intro z edge
        rcases current.2 z edge with old | items
        · exact Or.inl (grow _ old)
        rcases List.mem_cons.mp items with eq | still
        · exact Or.inl (Option.some.inj eq ▸ add)
        · exact Or.inr still
      · have prior := ok.pending f (by simp [later])
        exact ⟨prior.1, fun z edge => (prior.2 z edge).imp_left (grow z)⟩
  refine ⟨next, ?_, grow, fun _ h => h⟩
  have bound := g.bound y (live found)
  have room := capacity next
  simp only [t, work, remaining, List.length_cons] at room ⊢
  omega

theorem progress {s : State} (ok : Valid g s) (active : s.stack ≠ []) :
    Progress g s (step g s) := by
  obtain ⟨done, stack⟩ := s
  cases stack with
  | nil => contradiction
  | cons f rest =>
    obtain ⟨owner, records⟩ := f
    cases records with
    | nil => exact finish ok
    | cons record rs =>
      cases record with
      | none => exact consume ok (fun _ h => by contradiction)
      | some child =>
        simp only [step]
        split
        · next seen =>
          exact consume ok (fun _ eq => Option.some.inj eq ▸ seen)
        · next fresh => exact push ok fresh

/-- A terminal state is a fixed point. -/
private theorem idle (g : Graph) (s : State) (empty : s.stack = []) :
    step g s = s := by simp [step, empty]

private theorem stable (g : Graph) (s : State) (empty : s.stack = []) (n : Nat) :
    run g s n = s := by
  induction n with
  | zero => rfl
  | succ n ih => rw [run, idle g s empty, ih]

/-- Completed files remain completed and marked files never turn white.
In particular a back edge cannot schedule the same row twice. -/
theorem colors {s : State} (ok : Valid g s) (x : File) :
    color s x ≤ color (step g s) x := by
  by_cases empty : s.stack = []
  · rw [idle g s empty]; exact Nat.le_refl _
  have p := progress ok empty
  unfold color
  by_cases done : x ∈ s.done
  · rw [if_pos done, if_pos (p.completed x done)]; exact Nat.le_refl _
  rw [if_neg done]
  by_cases seen : x ∈ s.marked
  · rw [if_pos seen, if_pos (p.marked x seen)]
    split <;> omega
  · rw [if_neg seen]
    exact Nat.zero_le _

theorem invariant {s : State} (ok : Valid g s) (n : Nat) :
    Valid g (run g s n) := by
  induction n generalizing s with
  | zero => exact ok
  | succ n ih =>
    rw [run]
    apply ih
    by_cases empty : s.stack = []
    · rw [idle g s empty]; exact ok
    · exact (progress ok empty).valid

theorem terminates {s : State} (ok : Valid g s) (fuel : Nat) (enough : work s ≤ fuel) :
    (run g s fuel).stack = [] := by
  induction fuel generalizing s with
  | zero =>
    by_cases empty : s.stack = []
    · exact empty
    · have := (progress ok empty).less
      omega
  | succ n ih =>
    rw [run]
    by_cases empty : s.stack = []
    · rw [idle g s empty, stable g s empty n]
      exact empty
    · have p := progress ok empty
      exact ih p.valid (Nat.le_of_lt_succ (Nat.lt_of_lt_of_le p.less enough))

/-- Every prefix, including a run about to push its last frame, fits
the four arrays. The full completion history bounds the filtered output.
The top row and cursor are addressed at depth minus one. -/
theorem storage (g : Graph) (n : Nat) :
    let s := run g (start g) n
    s.done.length + s.stack.length ≤ 1024 ∧
    (s.stack ≠ [] →
      s.done.length < 1024 ∧ 1940000 + s.done.length < 1941024 ∧
      1942048 ≤ 1942048 + (s.stack.length - 1) ∧ 1942048 + (s.stack.length - 1) < 1943072 ∧
      1943072 + (s.stack.length - 1) < 1944096) ∧
    ((step g s).stack.length > s.stack.length → s.stack.length < 1024) := by
  intro s
  have ok : Valid g s := invariant (initial g) n
  have bound := capacity ok
  refine ⟨bound, ?_, ?_⟩
  · intro active
    have nonzero : 0 < s.stack.length := List.length_pos_iff.mpr active
    omega
  · intro more
    have live : s.stack ≠ [] := by
      intro empty
      rw [idle g s empty] at more
      omega
    have next := capacity (progress ok live).valid
    omega

/-- A stopped traversal visits all reachable rows, regardless of cycles. -/
theorem complete {s : State} (ok : Valid g s) (empty : s.stack = []) :
    s.done.Nodup ∧ ∀ i, i ∈ s.done ↔ Reach g i := by
  have same : s.marked = s.done := by simp [State.marked, empty]
  have unique := ok.unique
  have root := ok.root
  have sound := ok.sound
  have closed := ok.closed
  rw [same] at unique root sound closed
  refine ⟨unique, fun i => ⟨sound i, ?_⟩⟩
  intro reaches
  induction reaches with
  | entry => exact root
  | child _ edge ih => exact closed _ ih _ edge

def effectsPath : Bytes := "effects.axiom".toList.map (fun c => BitVec.ofNat 8 c.toNat)
def builtin (g : Graph) (i : File) := g.standard i && g.path i == effectsPath

def output (g : Graph) (s : State) := s.done.filter (fun i => !builtin g i)

theorem ordinary_effects (g : Graph) (i : File) (workspace : g.standard i = false) :
    builtin g i = false := by simp [builtin, workspace]

theorem project_order (g : Graph) (fuel : Nat) (enough : work (start g) ≤ fuel) :
    let s := run g (start g) fuel
    s.stack = [] ∧ s.done.Nodup ∧ (output g s).Nodup ∧ (output g s).length ≤ 1024 ∧
    ∀ i, i ∈ output g s ↔ Reach g i ∧ builtin g i = false := by
  intro s
  have ok : Valid g s := invariant (initial g) fuel
  have empty : s.stack = [] := terminates (initial g) fuel enough
  obtain ⟨unique, covers⟩ := complete ok empty
  have kept : List.Sublist (output g s) s.done := List.filter_sublist
  have count := capacity ok
  refine ⟨empty, unique, kept.nodup unique, Nat.le_trans kept.length_le (by omega), ?_⟩
  intro i
  simp [output, covers]

theorem budget (g : Graph) : work (start g) ≤ 1024 * 6061 := by
  have := g.bound 0 g.entry
  simp only [start, work, remaining, List.length_cons, List.length_nil]
  omega

/- One cycle, two routes to the built-in effects, a repeated edge and
a non-import record. A local effects.axiom stays in the ordinary order. -/
private def exampleRecords (i : File) : Records :=
  if i = 0 then [some 1, none, some 2, some 1]
  else if i = 1 then [some 0, some 2]
  else []

private def exampleGraph : Graph where
  rows := [0, 1, 2]
  records := exampleRecords
  standard := fun i => i == 2
  path := fun _ => effectsPath
  entry := by simp
  capacity := by decide
  bound := by
    intro i _
    unfold exampleRecords
    split <;> first | decide | split <;> decide
  links := by
    intro i _ child edge
    unfold exampleRecords at edge
    split at edge
    · simp at edge ⊢
      grind
    · split at edge
      · simp at edge ⊢
        grind
      · contradiction

example : (run exampleGraph (start exampleGraph) 9).done = [2, 1, 0] := by decide
example : output exampleGraph (run exampleGraph (start exampleGraph) 9) = [1, 0] := by decide

end Axiom.Native.Project.DFS
