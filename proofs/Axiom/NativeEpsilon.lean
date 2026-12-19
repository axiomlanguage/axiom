import Axiom.NativeDfa

/-!
# Epsilon closure with a bounded FIFO and epoch stamps

`compiler/pattern-states.ax` stores the processed prefix followed by
pending states in a 256-cell array. They share one set of stamps, so
an epsilon cycle cannot re-enqueue an already processed state. A fresh
epoch is used for each call, including the two end flags of one row.

Assume graph construction produced valid state IDs and the queue has
exclusive use of its buffers. The finite model pads the allocated graph
to 256 states. Raw roots and edges of a compiled graph must stay inside
its allocated prefix. This file proves the closure interface used by
NativeDfa, not graph construction or the emitted instruction stream.
-/

namespace Axiom.Native.Dfa.Epsilon

inductive Node where
  | accept
  | consume (test : CodePoint → Bool) (dest : State)
  | split (left right : State)
  | start (dest : State)
  | finish (dest : State)

def Node.edges (first last : Bool) : Node → List State
  | .split a b => [a, b]
  | .start a => if first then [a] else []
  | .finish a => if last then [a] else []
  | _ => []

def Node.reads : Node → Bool
  | .consume _ _ => true
  | _ => false

def Node.test : Node → CodePoint → State → Bool
  | .consume f dest, c, q => f c && dest == q
  | _, _, _ => false

def Node.final : Node → Bool
  | .accept => true
  | _ => false

structure Graph where
  entry : State
  node : State → Node

def machine (g : Graph) : Nfa where
  entry := g.entry
  final := fun p => (g.node p).final
  epsilon := fun first last p q => decide (q ∈ (g.node p).edges first last)
  consumes := fun p => (g.node p).test

abbrev Stamps := State → Nat

structure Queue where
  done : List State
  todo : List State
  stamp : Stamps
  failed : Bool

def Queue.ids (q : Queue) := q.done ++ q.todo

structure Good (epoch : Nat) (q : Queue) : Prop where
  ok : q.failed = false
  unique : q.ids.Nodup
  seen : ∀ i, q.stamp i = epoch ↔ i ∈ q.ids
  bound : ∀ i, q.stamp i ≤ epoch

def enqueue (epoch : Nat) (q : Queue) (i : State) : Queue :=
  if q.stamp i = epoch then q
  else if q.ids.length ≥ 256 then { q with failed := true }
  else { q with todo := q.todo ++ [i], stamp := fun j => if j = i then epoch else q.stamp j }

private theorem count_le {xs ys : List State} (unique : xs.Nodup)
    (subset : ∀ i ∈ xs, i ∈ ys) : xs.length ≤ ys.length := by
  induction xs generalizing ys with
  | nil => simp
  | cons i rest ih =>
    obtain ⟨fresh, tail⟩ := List.nodup_cons.mp unique
    obtain ⟨a, b, rfl⟩ := List.mem_iff_append.mp (subset i (by simp))
    have smaller : rest.length ≤ (a ++ b).length := by
      apply ih tail
      intro j member
      have live := subset j (by simp [member])
      have ne : j ≠ i := by intro eq; subst j; contradiction
      simpa [ne] using live
    simp only [List.length_append, List.length_cons] at smaller ⊢
    omega

private theorem finite {xs : List State} (unique : xs.Nodup) : xs.length ≤ 256 := by
  have size := count_le (ys := List.finRange 256) unique (by intros; simp)
  simpa using size

private theorem extend {xs : List State} (unique : xs.Nodup)
    {i : State} (fresh : i ∉ xs) : (xs ++ [i]).Nodup := by
  simp only [List.nodup_append, List.mem_singleton]
  refine ⟨unique, by simp, ?_⟩
  rintro a member b rfl rfl
  contradiction

variable {epoch : Nat} {q : Queue}

theorem capacity (ok : Good epoch q) :
    q.ids.length ≤ 256 ∧ q.done.length + q.todo.length ≤ 256 := by
  have size := finite ok.unique
  exact ⟨size, by simpa [Queue.ids] using size⟩

/-- The count guard cannot reject an unseen state. A saturated queue
already contains every state, including the next one requested. -/
theorem saturation (ok : Good epoch q) (full : 256 ≤ q.ids.length) (i : State) :
    q.stamp i = epoch ∧ enqueue epoch q i = q := by
  have known : q.stamp i = epoch := by
    apply (ok.seen i).mpr
    by_cases seen : i ∈ q.ids
    · exact seen
    · have tooMany := finite (extend ok.unique seen)
      simp only [List.length_append, List.length_cons, List.length_nil] at tooMany
      omega
  exact ⟨known, by rw [enqueue, if_pos known]⟩

theorem insertion (ok : Good epoch q) (i : State) :
    Good epoch (enqueue epoch q i) ∧ (enqueue epoch q i).done = q.done ∧
    (enqueue epoch q i).ids = if i ∈ q.ids then q.ids else q.ids ++ [i] := by
  by_cases known : q.stamp i = epoch
  · rw [enqueue, if_pos known, if_pos ((ok.seen i).mp known)]
    exact ⟨ok, rfl, rfl⟩
  have fresh : i ∉ q.ids := fun h => known ((ok.seen i).mpr h)
  have room : ¬256 ≤ q.ids.length := fun h => known (saturation ok h i).1
  rw [enqueue, if_neg known, if_neg room, if_neg fresh]
  refine ⟨⟨ok.ok, ?_, ?_, ?_⟩, rfl, ?_⟩
  · simpa [Queue.ids, List.append_assoc] using extend ok.unique fresh
  · intro j
    by_cases same : j = i
    · simp [same, Queue.ids]
    · simpa [Queue.ids, same] using ok.seen j
  · intro j
    simp only
    split
    · exact Nat.le_refl _
    · exact ok.bound _
  · simp [Queue.ids, List.append_assoc]

def batch (epoch : Nat) (q : Queue) : List State → Queue
  | [] => q
  | i :: rest => batch epoch (enqueue epoch q i) rest

theorem inserted_all (ok : Good epoch q) (roots : List State) :
    Good epoch (batch epoch q roots) ∧ (batch epoch q roots).done = q.done ∧
    ∀ j, j ∈ (batch epoch q roots).ids ↔ j ∈ q.ids ∨ j ∈ roots := by
  induction roots generalizing q with
  | nil => exact ⟨ok, rfl, by simp [batch]⟩
  | cons i rest ih =>
    obtain ⟨good, done, ids⟩ := insertion ok i
    obtain ⟨safe, processed, members⟩ := ih good
    refine ⟨safe, processed.trans done, ?_⟩
    intro j
    have one : j ∈ (enqueue epoch q i).ids ↔ j ∈ q.ids ∨ j = i := by
      rw [ids]
      split
      · next old =>
        exact ⟨Or.inl, fun h => h.elim id (fun eq => eq.symm ▸ old)⟩
      · simp
    rw [batch, members, one, List.mem_cons, or_assoc]

structure Job where
  graph : Graph
  first : Bool
  last : Bool
  raw : States
  epoch : Nat

def Job.edges (job : Job) (p : State) := (job.graph.node p).edges job.first job.last

def Job.reachable (job : Job) (p : State) :=
  ∃ root, job.raw root = true ∧ Reach (machine job.graph) job.first job.last root p

structure Valid (job : Job) (q : Queue) : Prop where
  good : Good job.epoch q
  roots : ∀ i, job.raw i = true → i ∈ q.ids
  followed : ∀ i ∈ q.done, ∀ j ∈ job.edges i, j ∈ q.ids
  paths : ∀ i ∈ q.ids, job.reachable i

/-- The five words are read in increasing bit order. Zero high bits
do not generate queue entries. -/
def seedsFromKey (raw : States) :=
  (List.finRange 256).filter fun i => chunk raw (i.val / 60) / 2^(i.val % 60) % 2 == 1

theorem roots_exact (raw : States) (i : State) : i ∈ seedsFromKey raw ↔ raw i = true := by
  rw [seedsFromKey, List.mem_filter, readback]
  cases raw i <;> simp

def beginQueue (job : Job) (old : Stamps) :=
  batch job.epoch ⟨[], [], old, false⟩ (seedsFromKey job.raw)

theorem started (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) :
    Valid job (beginQueue job old) ∧ (beginQueue job old).done = [] := by
  have clean : Good job.epoch ⟨[], [], old, false⟩ := by
    refine ⟨rfl, by simp [Queue.ids], ?_, fun i => Nat.le_of_lt (prior i)⟩
    intro i
    simp [Queue.ids, Nat.ne_of_lt (prior i)]
  obtain ⟨good, done, members⟩ := inserted_all clean (seedsFromKey job.raw)
  have exactRoots (i : State) : i ∈ (beginQueue job old).ids ↔ job.raw i = true := by
    rw [beginQueue, members, roots_exact]
    simp [Queue.ids]
  refine ⟨⟨good, fun i h => (exactRoots i).mpr h, ?_, ?_⟩, done⟩
  · intro i inside
    rw [beginQueue, done] at inside
    cases inside
  · intro i seen
    exact ⟨i, (exactRoots i).mp seen, .stay⟩

def pop (q : Queue) (i : State) (rest : List State) : Queue :=
  { q with done := q.done ++ [i], todo := rest }

def visit (job : Job) (q : Queue) (i : State) (rest : List State) :=
  batch job.epoch (pop q i rest) (job.edges i)

theorem visited {job : Job} (valid : Valid job q) {i : State} {rest : List State}
    (next : q.todo = i :: rest) :
    Valid job (visit job q i rest) ∧ (visit job q i rest).done = q.done ++ [i] := by
  have same : (pop q i rest).ids = q.ids := by simp [Queue.ids, pop, next, List.append_assoc]
  have base : Good job.epoch (pop q i rest) :=
    ⟨valid.good.ok, same.symm ▸ valid.good.unique,
      fun j => by rw [same]; exact valid.good.seen j, valid.good.bound⟩
  obtain ⟨good, done, members⟩ := inserted_all base (job.edges i)
  have found (j : State) : j ∈ (visit job q i rest).ids ↔ j ∈ q.ids ∨ j ∈ job.edges i := by
    rw [visit, members, same]
  have processed : (visit job q i rest).done = q.done ++ [i] := done
  refine ⟨⟨good, fun j h => (found j).mpr (.inl (valid.roots j h)), ?_, ?_⟩, processed⟩
  · intro p seen j edge
    rw [processed, List.mem_append, List.mem_singleton] at seen
    apply (found j).mpr
    rcases seen with old | rfl
    · exact .inl (valid.followed _ old j edge)
    · exact .inr edge
  · intro j live
    rcases (found j).mp live with old | edge
    · exact valid.paths j old
    · have here : i ∈ q.ids := by simp [Queue.ids, next]
      obtain ⟨root, seed, path⟩ := valid.paths i here
      exact ⟨root, seed, .step path (decide_eq_true edge)⟩

/-- Each iteration processes exactly one more distinct state. The
recursion bound is a proof device, including for cyclic graphs. -/
def drain (job : Job) : Nat → Queue → Queue
  | 0, q => q
  | fuel + 1, q =>
    match q.todo with
    | [] => q
    | i :: rest => drain job fuel (visit job q i rest)

theorem completion {job : Job} (valid : Valid job q) (fuel : Nat)
    (enough : 256 ≤ q.done.length + fuel) :
    Valid job (drain job fuel q) ∧ (drain job fuel q).todo = [] := by
  induction fuel generalizing q with
  | zero =>
    rw [drain]
    have bound := (capacity valid.good).2
    exact ⟨valid, List.length_eq_zero_iff.mp (by omega)⟩
  | succ fuel ih =>
    rw [drain]
    cases next : q.todo with
    | nil => exact ⟨valid, next⟩
    | cons i rest =>
      obtain ⟨safe, processed⟩ := visited valid next
      apply ih safe
      rw [processed, List.length_append]
      simp only [List.length_cons, List.length_nil]
      omega

def result (job : Job) (old : Stamps) := drain job 256 (beginQueue job old)

theorem finished (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) :
    Valid job (result job old) ∧ (result job old).todo = [] :=
  completion (started job old prior).1 256 (by omega)

/-- At completion the processed prefix equals the whole queue.
The failed-capacity branch was never taken. -/
theorem processed (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) :
    let out := result job old
    out.ids = out.done ∧ out.done.Nodup ∧ out.done.length ≤ 256 ∧ out.failed = false ∧
    ∀ i, out.stamp i = job.epoch ↔ i ∈ out.done := by
  intro out
  obtain ⟨safe, stop⟩ := finished job old prior
  have all : out.ids = out.done := by simp [out, Queue.ids, stop]
  rw [← all]
  exact ⟨rfl, safe.good.unique, (capacity safe.good).1, safe.good.ok, safe.good.seen⟩

/-- All three assumptions of the abstract deterministic traversal now
follow from the queue loop for every pair of boundary flags. -/
def implementation (g : Graph) (epoch : Nat) (old : Stamps)
    (prior : ∀ i, old i < epoch) : Closure (machine g) where
  close := fun first last raw i =>
    decide (i ∈ (result ⟨g, first, last, raw, epoch⟩ old).done)
  keeps := by
    intro first last raw p seed
    let job : Job := ⟨g, first, last, raw, epoch⟩
    apply decide_eq_true
    rw [← (processed job old prior).1]
    exact (finished job old prior).1.roots p seed
  closed := by
    intro first last raw p r seen edge
    let job : Job := ⟨g, first, last, raw, epoch⟩
    apply decide_eq_true
    rw [← (processed job old prior).1]
    exact (finished job old prior).1.followed p (of_decide_eq_true seen) r
      (of_decide_eq_true edge)
  sound := by
    intro first last raw p seen
    let job : Job := ⟨g, first, last, raw, epoch⟩
    apply (finished job old prior).1.paths p
    rw [(processed job old prior).1]
    exact of_decide_eq_true seen

theorem reached (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) (p : State) :
    p ∈ (result job old).done ↔ job.reachable p := by
  have h := closure_exact (implementation job.graph job.epoch old prior)
    job.first job.last job.raw p
  change decide (p ∈ (result job old).done) = true ↔ job.reachable p at h
  simpa only [decide_eq_true_eq] using h

/-- A graph with fewer than 256 allocated states is safe when both
its seeds and each enabled edge remain inside its live prefix. -/
theorem allocated {job : Job} (valid : Valid job q) (limit : Nat)
    (roots : ∀ p, job.raw p = true → p.val < limit)
    (edges : ∀ p : State, p.val < limit → ∀ r ∈ job.edges p, r.val < limit)
    (i : State) (member : i ∈ q.ids) : i.val < limit := by
  obtain ⟨root, seed, path⟩ := valid.paths i member
  clear member
  induction path with
  | stay => exact roots root seed
  | step _ edge ih => exact edges _ ih _ (of_decide_eq_true edge)

def consuming (g : Graph) (xs : List State) := xs.filter fun p => (g.node p).reads

/-- The two accumulators maintained by stateClose inspect the queue
in order. The second array stores just the consuming states. -/
theorem accumulators (g : Graph) (done : List State) (i : State) :
    (done ++ [i]).any (machine g).final =
      (done.any (machine g).final || (g.node i).final) ∧
    consuming g (done ++ [i]) =
      if (g.node i).reads then consuming g done ++ [i] else consuming g done := by
  cases h : (g.node i).reads <;> simp [consuming, machine, h]

theorem storage {job : Job} (valid : Valid job q) (i : State) (rest : List State)
    (next : q.todo = i :: rest) :
    let pos := q.done.length
    let n := (consuming job.graph q.done).length
    let node := 192000 + 4 * i.val
    192000 ≤ node ∧ node + 3 < 193024 ∧ 193024 + pos < 193280 ∧
    n ≤ pos ∧ n < 256 ∧ 193280 + n < 193536 := by
  have room := (capacity valid.good).2
  rw [next, List.length_cons] at room
  have smaller : (consuming job.graph q.done).length ≤ q.done.length :=
    List.length_filter_le _ _
  dsimp
  omega

theorem acceptance (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) :
    (result job old).done.any (machine job.graph).final = true ↔
      ∃ p, job.reachable p ∧ (machine job.graph).final p = true := by
  simp only [List.any_eq_true, reached job old prior]

theorem movement (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch)
    (c : CodePoint) (dest : State) :
    (consuming job.graph (result job old).done).any
      (fun p => (machine job.graph).consumes p c dest) = true ↔
    ∃ p, job.reachable p ∧ (machine job.graph).consumes p c dest = true := by
  simp only [List.any_eq_true, consuming, List.mem_filter, reached job old prior]
  constructor
  · rintro ⟨p, ⟨path, _⟩, edge⟩
    exact ⟨p, path, edge⟩
  · rintro ⟨p, path, edge⟩
    refine ⟨p, ⟨path, ?_⟩, edge⟩
    cases h : job.graph.node p <;> simp [machine, h, Node.test, Node.reads] at edge ⊢

/-- An old epoch is never mistaken for this one. A subsequent call
can retain every stamp while increasing the epoch by one. -/
theorem next_epoch (job : Job) (old : Stamps) (prior : ∀ i, old i < job.epoch) :
    ∀ i, (result job old).stamp i < job.epoch + 1 := by
  intro i
  exact Nat.lt_succ_of_le ((finished job old prior).1.good.bound i)

theorem independent (g : Graph) (a b : Nat) (left right : Stamps)
    (first : ∀ i, left i < a) (second : ∀ i, right i < b) :
    (implementation g a left first).close = (implementation g b right second).close := by
  funext start stop raw p
  apply Bool.eq_iff_iff.mpr
  rw [closure_exact, closure_exact]

/-- A new machine starts at epoch zero. Dispatch closes twice per row.
A constant closes once per decoded scalar and once at the end. -/
theorem epoch_bounds (rows length : Nat) (table : rows ≤ 512) (text : length ≤ 1939996) :
    rows * 2 ≤ 1024 ∧ length + 1 ≤ 1939997 ∧ rows * 2 + length + 1 < 2^63 := by omega

theorem execution (g : Graph) (search : Bool) (text : List CodePoint) :
    generated (implementation g 1 (fun _ => 0) (fun _ => Nat.zero_lt_succ 0))
      search (initial (machine g)) text = true ↔
    witness (machine g) search (initial (machine g)) text :=
  generated_exact _ _ _

end Axiom.Native.Dfa.Epsilon
