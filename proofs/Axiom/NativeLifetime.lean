import Axiom.NativeArena
import Axiom.NativeGrid
import Axiom.NativeTextPool

/-!
# Reclaiming a scalar call's private allocations

`compiler/lifetime.ax` saves five published lengths after evaluating
arguments. Lists, records and union values share one immutable arena.
Grid descriptors are immutable, but their scalar cells may change.
Joined text has immutable payloads. Static text has no pool ordinal.

This model gives runtime words their checked types. It assumes correct
typing, no casts from integers to handles, serial execution, separate
regions, initialized payloads at publication and no hidden references
through external calls. It models logical contents within the length
of a published object. Padding and expired slots need not be erased.
Frame instructions, byte-level writes and the source type checker are
outside this proof. The global payload admission test is proved in
NativeArena. Here we reason about references after a successful allocation.
-/

namespace Axiom.Native.Lifetime

structure Mark where
  objects : Nat
  grids : Nat
  words : Nat
  texts : Nat
  bytes : Nat
  deriving DecidableEq

def Bounded (m : Mark) : Prop :=
  m.objects ≤ 32768 ∧ m.grids ≤ 32768 ∧ m.words ≤ 1048576 ∧
  m.texts ≤ 32768 ∧ m.bytes ≤ 8388608 ∧ m.bytes % 8 = 0

def Below (a b : Mark) : Prop :=
  a.objects ≤ b.objects ∧ a.grids ≤ b.grids ∧ a.words ≤ b.words ∧
  a.texts ≤ b.texts ∧ a.bytes ≤ b.bytes

inductive Value where
  | scalar (bits : Word)
  | literal (index : Nat)
  | object (id : Nat)
  | grid (id : Nat)
  | text (id : Nat)

def Live (m : Mark) : Value → Prop
  | .scalar _ | .literal _ => True
  | .object i => i < m.objects
  | .grid i => i < m.grids
  | .text i => i < m.texts

structure Shape where
  width : Nat
  height : Nat

def Shape.area (s : Shape) := s.height * s.width

/-- There is no reference-valued grid update or integer store.
A published grid has an initialized word at every in-bounds index. -/
abbrev Pixels (s : Shape) := Fin s.area → Word

inductive Payload where
  | object (fields : List Value)
  | grid (shape : Shape) (data : Pixels shape)
  | text (bytes : Bytes)

structure Heap where
  mark : Mark
  object : Nat → List Value
  grid : Nat → Nat × Shape
  pixels : Nat → Nat → Word
  text : Nat → Nat × Bytes
  cells : Cells

structure Safe (s : Heap) : Prop where
  limits : Bounded s.mark
  objects : ∀ i, i < s.mark.objects →
    (s.object i).length ≤ Arena.payloadWords ∧ ∀ v ∈ s.object i, Live s.mark v
  grids : ∀ i, i < s.mark.grids →
    Grid.Shape (s.grid i).2.width (s.grid i).2.height ∧
    (s.grid i).1 + (s.grid i).2.area ≤ s.mark.words
  texts : ∀ i, i < s.mark.texts →
    (s.text i).1 % 8 = 0 ∧ (s.text i).1 + 8 + (s.text i).2.length ≤ s.mark.bytes

/-- Only immutable published data must agree. In particular this allows
ordinary effects on integer storage and on scalar grid contents. -/
structure Extends (s t : Heap) : Prop where
  bounds : Below s.mark t.mark
  objects : ∀ i, i < s.mark.objects → t.object i = s.object i
  grids : ∀ i, i < s.mark.grids → t.grid i = s.grid i
  texts : ∀ i, i < s.mark.texts → t.text i = s.text i

theorem trans {s t u : Heap} (a : Extends s t) (b : Extends t u) : Extends s u := by
  have x := a.bounds
  have y := b.bounds
  unfold Below at x y
  exact ⟨by unfold Below; omega,
    fun i h => (b.objects i (by omega)).trans (a.objects i h),
    fun i h => (b.grids i (by omega)).trans (a.grids i h),
    fun i h => (b.texts i (by omega)).trans (a.texts i h)⟩

theorem live_later {a b : Mark} (le : Below a b) {v : Value} (live : Live a v) :
    Live b v := by
  unfold Below at le
  cases v <;> simp only [Live] at live ⊢ <;> omega

inductive Reach (s : Heap) (root : Value) : Value → Prop where
  | here : Reach s root root
  | field {i v} (previous : Reach s root (.object i))
      (inside : i < s.mark.objects) (member : v ∈ s.object i) : Reach s root v

variable {s t u : Heap} {root v : Value}

/-- Following any number of aggregate fields from an old root cannot
reach a newly allocated object, grid or text. This includes arguments
allocated just before the callee saved its counters. -/
theorem no_new_edge (safe : Safe s) (growth : Extends s t) (live : Live s.mark root)
    (path : Reach t root v) : Live s.mark v ∧ Reach s root v := by
  induction path with
  | here => exact ⟨live, .here⟩
  | @field i child _ _ member ih =>
    have old : i < s.mark.objects := ih.1
    rw [growth.objects i old] at member
    exact ⟨(safe.objects i old).2 _ member, .field ih.2 old member⟩

theorem paths_retained (growth : Extends s t) (path : Reach s root v) : Reach t root v := by
  induction path with
  | here => exact .here
  | field _ inside member ih =>
    exact .field ih (Nat.lt_of_lt_of_le inside growth.bounds.1)
      (by rw [growth.objects _ inside]; exact member)

def gridPayload (d : Shape) (f : Nat → Word) := Payload.grid d (fun j => f j.val)

/-- The observable contents of a dynamic handle. Scalar and literal
values already contain their result and need no dynamic lookup. -/
def inspect (s : Heap) : Value → Option Payload
  | .object i => if i < s.mark.objects then some (.object (s.object i)) else none
  | .grid i => if i < s.mark.grids then some (gridPayload (s.grid i).2 (s.pixels i)) else none
  | .text i => if i < s.mark.texts then some (.text (s.text i).2) else none
  | _ => none

def restore (m : Mark) (t : Heap) : Heap := { t with mark := m }

theorem restored (safe : Safe s) (growth : Extends s t) :
    Safe (restore s.mark t) ∧ Extends s (restore s.mark t) := by
  refine ⟨⟨safe.limits, ?_, ?_, ?_⟩,
    ⟨by simp [Below, restore], growth.objects, growth.grids, growth.texts⟩⟩
  · intro i h; simpa only [restore, growth.objects i h] using safe.objects i h
  · intro i h; simpa only [restore, growth.grids i h] using safe.grids i h
  · intro i h; simpa only [restore, growth.texts i h] using safe.texts i h

/-- Cleanup preserves observations at return, including the current
values of grids, which can differ from their contents at entry. -/
theorem rollback (safe : Safe s) (growth : Extends s t) (live : Live s.mark root)
    (path : Reach t root v) :
    Reach (restore s.mark t) root v ∧ Live (restore s.mark t).mark v ∧
    inspect (restore s.mark t) v = inspect t v ∧ (restore s.mark t).cells = t.cells := by
  obtain ⟨old, pre⟩ := no_new_edge safe growth live path
  have later := live_later growth.bounds old
  refine ⟨paths_retained (restored safe growth).2 pre, old, ?_, rfl⟩
  cases v <;> simp only [Live] at old later <;> simp [inspect, restore, old, later]

/-- Classify the same return tags as scalarResult and setNumericType.
Tags and signatures are resolved at compile time. -/
structure Result where
  tag : Int
  kind : Int
  aliasTag : Int
  aliasKind : Int

def numericAlias (r : Result) : Prop :=
  r.aliasTag = 301 ∨ r.aliasTag = 312 ∨
    (344 < r.aliasTag ∧ r.aliasTag < 8192 ∧ r.aliasKind = -2)

instance (r : Result) : Decidable (numericAlias r) := by unfold numericAlias; infer_instance

def reclaim (r : Result) : Bool :=
  decide (r.tag = 344 ∨ r.tag = 313 ∨ r.tag = 8192 ∨ r.tag = 8193 ∨
    r.tag = 362 ∨ r.tag = 363 ∨ r.tag = 301 ∨ r.tag = 312 ∨
    (344 < r.tag ∧ r.tag < 8192 ∧
      (r.kind = -2 ∨ (r.kind = -5 ∧ numericAlias r) ∨ r.kind = -1 ∨ r.kind = -14)))

def reference (r : Result) : Prop :=
  r.tag = 336 ∨ 10000 ≤ r.tag ∨
  (344 < r.tag ∧ r.tag ≠ 362 ∧ r.tag ≠ 363 ∧ r.tag < 8192 ∧
    (r.kind = -6 ∨ r.kind = -8 ∨ r.kind = -11 ∨ (r.kind = -5 ∧ ¬numericAlias r)))

theorem retained {r : Result} (ref : reference r) : reclaim r = false := by
  simp only [reclaim, decide_eq_false_iff_not]
  unfold reference numericAlias at *
  omega

/-- A spelling below the two tagged types may resolve to a record.
The compiler checks its signature even in the built-in name range. -/
theorem named_record (id : Int) (spell : 345 ≤ id ∧ id ≤ 361) :
    reference ⟨id, -6, 0, 0⟩ ∧ reclaim ⟨id, -6, 0, 0⟩ = false := by
  have h : reference ⟨id, -6, 0, 0⟩ := by simp [reference]; omega
  exact ⟨h, retained h⟩

def compatible (r : Result) : Value → Prop
  | .scalar _ => True
  | _ => reference r

def leave (r : Result) (entry : Mark) (body : Heap) :=
  if reclaim r then restore entry body else body

theorem result_safe (before : Safe s) (after : Safe t) (growth : Extends s t)
    {r : Result} (typed : compatible r v) (live : Live t.mark v) :
    let out := leave r s.mark t
    Safe out ∧ Extends s out ∧ Live out.mark v ∧ inspect out v = inspect t v ∧
    out.cells = t.cells ∧ (reclaim r = true → ∃ w, v = .scalar w) ∧
    (reference r → out = t) := by
  unfold leave
  split
  · next scalar =>
    have no : ¬reference r := fun ref => by rw [retained ref] at scalar; contradiction
    obtain ⟨safe, extension⟩ := restored before growth
    cases v <;> simp [compatible, no] at typed
    exact ⟨safe, extension, trivial, rfl, rfl, fun _ => ⟨_, rfl⟩, fun ref => (no ref).elim⟩
  · next kept =>
    exact ⟨after, growth, live, rfl, rfl, fun bad => (kept bad).elim, fun _ => rfl⟩

/-- Integer storage can contain the same bit pattern as an ordinal.
A load returns a scalar, with no field edge to a reclaimed object. -/
theorem integer_storage (t : Heap) (m : Mark) (i : Cell) {v : Value}
    (path : Reach (restore m t) (.scalar (t.cells i)) v) : v = .scalar (t.cells i) := by
  have aux {a b : Value} (walk : Reach (restore m t) a b) :
      ∀ w, a = .scalar w → b = .scalar w := by
    induction walk with
    | here => exact fun _ eq => eq
    | field _ _ _ ih => intro w eq; cases ih w eq
  exact aux path _ rfl

/-- A payload is complete when its count is published. The grid data
map retains arbitrary words outside the new area. For arrays and text
the list denotes exactly the initialized words or bytes. -/
def Ready (m : Mark) : Payload → Prop
  | .object xs => m.objects < 32768 ∧ xs.length ≤ Arena.payloadWords ∧ ∀ v ∈ xs, Live m v
  | .grid d _ => m.grids < 32768 ∧ Grid.Shape d.width d.height ∧ m.words + d.area ≤ 1048576
  | .text xs => m.texts < 32768 ∧ m.bytes + 8 + xs.length ≤ 8388608

def fresh (m : Mark) : Payload → Value
  | .object _ => .object m.objects
  | .grid _ _ => .grid m.grids
  | .text _ => .text m.texts

def bump (m : Mark) : Payload → Mark
  | .object _ => {m with objects := m.objects + 1}
  | .grid d _ => {m with grids := m.grids + 1, words := m.words + d.area}
  | .text xs => {m with texts := m.texts + 1, bytes := TextPool.rounded m.bytes xs.length}

def publish (s : Heap) (p : Payload) : Heap :=
  let m := s.mark
  let next := bump m p
  match p with
  | .object xs =>
    {s with mark := next, object := fun i => if i = m.objects then xs else s.object i}
  | .grid d pixels =>
    {s with mark := next
            grid := fun i => if i = m.grids then (m.words, d) else s.grid i
            pixels := fun i j =>
              if h : i = m.grids ∧ j < d.area then pixels ⟨j, h.2⟩ else s.pixels i j}
  | .text xs =>
    {s with mark := next, text := fun i => if i = m.texts then (m.bytes, xs) else s.text i}

theorem counters (m : Mark) (p : Payload) (valid : Bounded m) (room : Ready m p) :
    Below m (bump m p) ∧ Bounded (bump m p) := by
  cases p <;> simp only [Ready, bump, Bounded, Below, TextPool.rounded] at * <;> omega

theorem published (s : Heap) (p : Payload) :
    (publish s p).mark = bump s.mark p ∧
    ¬Live s.mark (fresh s.mark p) ∧ Live (publish s p).mark (fresh s.mark p) ∧
    inspect s (fresh s.mark p) = none ∧
    inspect (publish s p) (fresh s.mark p) = some p := by
  cases p <;> simp [publish, Live, inspect, fresh, bump]
  rename_i d pixels
  apply congrArg (Payload.grid d)
  funext j
  simp [j.isLt]

theorem grows (s : Heap) (p : Payload) : Extends s (publish s p) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · rw [(published s p).1]
    cases p <;> simp only [Below, bump, TextPool.rounded] <;> omega
  all_goals
    intro i live
    cases p <;> simp [publish, Nat.ne_of_lt live]

theorem initialized (safe : Safe s) (p : Payload) (room : Ready s.mark p) :
    Safe (publish s p) := by
  have growth := grows s p
  have larger := growth.bounds
  refine ⟨by rw [(published s p).1]; exact (counters _ _ safe.limits room).2, ?_, ?_, ?_⟩
  · intro i live
    by_cases old : i < s.mark.objects
    · rw [growth.objects i old]
      have prior := safe.objects i old
      exact ⟨prior.1, fun v h => live_later larger (prior.2 v h)⟩
    rw [(published s p).1] at live
    cases p with
    | object xs =>
      have eq : i = s.mark.objects := by simp only [bump] at live; omega
      rw [show (publish s (.object xs)).object i = xs by simp [publish, eq]]
      exact ⟨room.2.1, fun v h => live_later larger (room.2.2 v h)⟩
    | _ => exact False.elim (old live)
  · intro i live
    by_cases old : i < s.mark.grids
    · rw [growth.grids i old]
      have prior := safe.grids i old
      exact ⟨prior.1, Nat.le_trans prior.2 larger.2.2.1⟩
    rw [(published s p).1] at live
    cases p with
    | grid d pixels =>
      have eq : i = s.mark.grids := by simp only [bump] at live; omega
      simp [publish, bump, eq]
      exact room.2.1
    | _ => exact False.elim (old live)
  · intro i live
    by_cases old : i < s.mark.texts
    · rw [growth.texts i old]
      have prior := safe.texts i old
      exact ⟨prior.1, Nat.le_trans prior.2 larger.2.2.2.2⟩
    rw [(published s p).1] at live
    cases p with
    | text xs =>
      have eq : i = s.mark.texts := by simp only [bump] at live; omega
      simp [publish, bump, eq, safe.limits.2.2.2.2.2, (TextPool.round_bounds _ xs.length).1]
    | _ => exact False.elim (old live)

/-- Every reused descriptor and every in-bounds field or byte reads
back the replacement, regardless of what the expired slots held. -/
theorem reuse (safe : Safe s) (growth : Extends s t) (p : Payload) (room : Ready s.mark p) :
    let back := restore s.mark t
    let id := fresh s.mark p
    let next := publish back p
    inspect back id = none ∧ inspect next id = some p ∧ Safe next ∧ Extends s next := by
  have valid := restored safe growth
  have ready := published (restore s.mark t) p
  exact ⟨ready.2.2.2.1, ready.2.2.2.2, initialized valid.1 p room,
    trans valid.2 (grows _ _)⟩

/-- Both directory entries of an old handle precede the next end entry.
The text range includes the length word before its payload. -/
theorem payload_ranges (safe : Safe s) (i : Nat) :
    (i < s.mark.objects → 4 * (i + 1) + 3 < 4 * (s.mark.objects + 1)) ∧
    (i < s.mark.grids → (s.grid i).1 + (s.grid i).2.area ≤ s.mark.words) ∧
    (i < s.mark.texts → (s.text i).1 + 8 + (s.text i).2.length ≤ s.mark.bytes) :=
  ⟨by omega, fun h => (safe.grids i h).2, fun h => (safe.texts i h).2⟩

theorem publish_preserves (p : Payload) (live : Live s.mark v) :
    inspect (publish s p) v = inspect s v := by
  cases v with
  | scalar | literal => rfl
  | object i | grid i | text i =>
    have later := live_later (grows s p).bounds live
    simp only [Live] at live later
    simp only [inspect, if_pos live, if_pos later]
    cases p <;> simp [publish, Nat.ne_of_lt live]

/-- A finite computation can contain nested calls. Its mutable effects
are overapproximated by arbitrary updates to scalar maps. Arguments and
all other live roots belong to the caller before a nested call begins. -/
inductive Run : Heap → Heap → Prop where
  | idle : Run h h
  | make (before : Run h k) (ready : Ready k.mark p) : Run h (publish k p)
  | effects (before : Run h k) (mem : Cells) (data : Nat → Nat → Word) :
      Run h {k with cells := mem, pixels := data}
  | call (before : Run h k) (body : Run k bodyEnd) (typed : compatible r result)
      (live : Live bodyEnd.mark result) : Run h (leave r k.mark bodyEnd)

theorem run_safe (safe : Safe s) (steps : Run s t) : Safe t ∧ Extends s t := by
  induction steps with
  | idle =>
    exact ⟨safe, ⟨by simp [Below], fun _ _ => rfl, fun _ _ => rfl, fun _ _ => rfl⟩⟩
  | make _ ready ih =>
    have prior := ih safe
    exact ⟨initialized prior.1 _ ready, trans prior.2 (grows _ _)⟩
  | effects _ _ _ ih =>
    obtain ⟨good, forward⟩ := ih safe
    exact ⟨⟨good.limits, good.objects, good.grids, good.texts⟩,
      ⟨forward.bounds, forward.objects, forward.grids, forward.texts⟩⟩
  | call _ _ typed live ih body =>
    obtain ⟨entry, prior⟩ := ih safe
    obtain ⟨after, growth⟩ := body entry
    have exit := result_safe entry after growth typed live
    exact ⟨exit.1, trans prior exit.2.1⟩

/-- Caller arguments can themselves have been allocated during another
call. All their nested observations survive cleanup of the inner call. -/
theorem nested (safe : Safe s) (arguments : Run s t) (body : Run t u)
    (saved : Live t.mark root) (path : Reach u root v)
    {r : Result} (scalar : reclaim r = true) :
    let out := leave r t.mark u
    Safe out ∧ Extends s out ∧ out.mark = t.mark ∧
    Reach out root v ∧ Live out.mark v ∧ inspect out v = inspect u v ∧ out.cells = u.cells := by
  obtain ⟨entry, first⟩ := run_safe safe arguments
  have forward := (run_safe entry body).2
  obtain ⟨valid, later⟩ := restored entry forward
  rw [leave, if_pos scalar]
  exact ⟨valid, trans first later, rfl, rollback entry forward saved path⟩

/-- The same successful temporary allocation fits on each repetition,
even for a count exceeding the capacity of any one arena. -/
def repeatCall (p : Payload) (s : Heap) : Nat → Heap
  | 0 => s
  | n + 1 =>
    let prior := repeatCall p s n
    restore prior.mark (publish prior p)

theorem repeated (safe : Safe s) (p : Payload) (ready : Ready s.mark p) (n : Nat) :
    let out := repeatCall p s n
    Safe out ∧ out.mark = s.mark ∧ Ready out.mark p ∧
    ∀ v, Live s.mark v → inspect out v = inspect s v := by
  induction n with
  | zero => exact ⟨safe, rfl, ready, fun _ _ => rfl⟩
  | succ n ih =>
    obtain ⟨valid, same, room, previous⟩ := ih
    have growth := grows (repeatCall p s n) p
    refine ⟨(restored valid growth).1, same, room, ?_⟩
    intro v live
    have old : Live (repeatCall p s n).mark v := same.symm ▸ live
    exact ((rollback valid growth old .here).2.2.1).trans
      ((publish_preserves p old).trans (previous v live))

/-- These repetitions are actual calls of the model returning Integer.
The initial stack of caller roots may be nonempty. -/
theorem repeated_execution (safe : Safe s) (p : Payload) (ready : Ready s.mark p) (n : Nat) :
    Run s (repeatCall p s n) := by
  induction n with
  | zero => exact .idle
  | succ n ih =>
    have again := (repeated safe p ready n).2.2.1
    exact Run.call (r := ⟨301, 0, 0, 0⟩) (result := .scalar 0) ih (.make .idle again)
      trivial trivial

def empty : Heap where
  mark := ⟨0, 0, 0, 0, 0⟩
  object := fun _ => []
  grid := fun _ => (0, ⟨0, 0⟩)
  pixels := fun _ _ => 0
  text := fun _ => (0, [])
  cells := fun _ => 0

theorem empty_safe : Safe empty := by
  constructor <;> simp [empty, Bounded]

/-- A caller allocates a text and wraps it in an aggregate. An inner
call can repeatedly use a temporary grid without invalidating either. -/
theorem nested_example (n : Nat) :
    let text := publish empty (.text [65, 66])
    let args := publish text (.object [.text 0])
    let temp := Payload.grid ⟨1, 1⟩ (fun _ => 5)
    let out := repeatCall temp args n
    Run empty args ∧ Run args out ∧ out.mark = args.mark ∧
    Reach out (.object 0) (.text 0) ∧ inspect out (.text 0) = some (.text [65, 66]) := by
  intro text args temp out
  have textReady : Ready empty.mark (.text [65, 66]) := by simp [Ready, empty]
  have argsReady : Ready text.mark (.object [.text 0]) := by
    simp [Ready, text, empty, publish, bump, Live, Arena.payloadWords]
  have built : Run empty args := .make (.make .idle textReady) argsReady
  have safe := (run_safe empty_safe built).1
  have room : Ready args.mark temp := by
    simp [Ready, args, temp, text, empty, publish, bump, Shape.area, Grid.Shape]
  have path : Reach args (.object 0) (.text 0) :=
    .field .here (by simp [args, publish, text, empty, bump])
      (by simp [args, publish, text, empty, bump])
  have rounds := repeated_execution safe temp room n
  have invariant := repeated safe temp room n
  exact ⟨built, rounds, invariant.2.1, paths_retained (run_safe safe rounds).2 path,
    invariant.2.2.2 (.text 0) (show 0 < args.mark.texts by simp [args, text, publish, bump, empty])⟩

/-- Reclaiming a returned aggregate would invalidate its handle.
After reuse the stale ordinal would even name different contents.
The real reference-return rule keeps the original payload reachable. -/
theorem escape_example :
    let a := Payload.object [.scalar 17]
    let b := Payload.object [.scalar 42]
    let first := publish empty a
    let stale := Value.object 0
    let wrong := restore empty.mark first
    let actual := leave ⟨10001, 0, 0, 0⟩ empty.mark first
    Ready empty.mark a ∧ Ready wrong.mark b ∧ Run empty first ∧
    inspect actual stale = some a ∧ inspect wrong stale = none ∧
    inspect (publish wrong b) stale = some b ∧ inspect (publish wrong b) stale ≠ some a := by
  intro a b first stale wrong actual
  have ready : Ready empty.mark a := by simp [a, Ready, empty, Live, Arena.payloadWords]
  exact ⟨ready, by simp [wrong, restore, b, Ready, empty, Live, Arena.payloadWords], .make .idle ready,
    rfl, rfl, rfl, by simp [wrong, restore, publish, empty, stale, inspect, bump, b, a]⟩

end Axiom.Native.Lifetime
