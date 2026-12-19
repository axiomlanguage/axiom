import Axiom.NativeCompiler

/-!
# From a statement tree to jumps between basic blocks

`compiler/lowering.ax`, `instructions.ax` and `emit.ax`. Each block
is an unconditional jump or a compiled expression followed by one use of
its result. Jump destinations are absolute block indices. This models
the labels after resolution, not instruction encodings or byte offsets.
The proof applies to finite runs of assignments, discarded expressions,
returns, conditional branches, sequencing and while loops. A block budget
is a proof parameter. The native runtime does not enforce this budget.

We assume name binding, initialization, contract checks and stack capacity
at entry to each block. The model excludes calls, external I/O, match,
short-circuit expressions and lowering of range and list loops. It does
not check the parser, the Axiom implementation or the assembly text.
-/

namespace Axiom.Native.Control

/-- What to do with the value of an expression. -/
inductive Use where
  | save (slot : Fin 32)
  | discard
  | leave

inductive Statement where
  | skip
  | action (use : Use) (expr : Expr)
  | seq (first second : Statement)
  | choose (test : Expr) (yes no : Statement)
  | loop (test : Expr) (body : Statement)

inductive Exit where
  | next
  | stopped (value : Option Word)  -- none on a trap, some on a return

def effect (use : Use) (locals : Locals) (v : Option Word) : Exit × Locals :=
  match v with
  | none => (.stopped none, locals)
  | some x =>
    match use with
    | .save slot => (.next, written locals slot x)
    | .discard => (.next, locals)
    | .leave => (.stopped (some x), locals)

/-- A finite source derivation. The last argument is a sufficient block
budget. The true arm of a conditional reserves a step to skip its else
arm, even when a trap or return makes that step idle. Only normal exits
can reach a later statement or the next iteration. -/
inductive Executes : Statement → Locals → Cells → Exit → Locals → Cells → Nat → Prop where
  | skip : Executes .skip l c .next l c 0
  | action (eval : evaluate l e c = (v, d)) :
    Executes (.action u e) l c (effect u l v).1 (effect u l v).2 d 1
  | seq (left : Executes a l c .next k d n) (right : Executes b k d out j f m) :
    Executes (.seq a b) l c out j f (n + m)
  | stop (left : Executes a l c (.stopped v) k d n) :
    Executes (.seq a b) l c (.stopped v) k d n
  | badTest (eval : evaluate l test c = (none, d)) :
    Executes (.choose test a b) l c (.stopped none) l d 1
  | yes (eval : evaluate l test c = (some x, d)) (take : x ≠ 0)
      (arm : Executes a l d out k f n) :
    Executes (.choose test a b) l c out k f (1 + n + 1)
  | no (eval : evaluate l test c = (some 0, d)) (arm : Executes b l d out k f n) :
    Executes (.choose test a b) l c out k f (1 + n)
  | badLoop (eval : evaluate l test c = (none, d)) :
    Executes (.loop test body) l c (.stopped none) l d 1
  | done (eval : evaluate l test c = (some 0, d)) :
    Executes (.loop test body) l c .next l d 1
  | again (eval : evaluate l test c = (some x, d)) (take : x ≠ 0)
      (iteration : Executes body l d .next k f n)
      (rest : Executes (.loop test body) k f out j g m) :
    Executes (.loop test body) l c out j g (1 + n + 1 + m)
  | leave (eval : evaluate l test c = (some x, d)) (take : x ≠ 0)
      (iteration : Executes body l d (.stopped v) k f n) :
    Executes (.loop test body) l c (.stopped v) k f (1 + n)

inductive Block where
  | action (use : Use) (code : Code)
  | branchZero (code : Code) (destination : Nat)
  | jump (destination : Nat)

abbrev Program := List Block

def size : Statement → Nat
  | .skip => 0
  | .action _ _ => 1
  | .seq a b => size a + size b
  | .choose _ a b => 1 + size a + 1 + size b
  | .loop _ body => 1 + size body + 1

/-- Emit ordinary branches and a backward jump, without unrolling loops. -/
def lower : Statement → Nat → Program
  | .skip, _ => []
  | .action u e, _ => [.action u (compile e [])]
  | .seq a b, pc => lower a pc ++ lower b (pc + size a)
  | .choose test a b, pc =>
    let other := pc + 1 + size a + 1
    .branchZero (compile test []) other ::
      (lower a (pc + 1) ++ .jump (other + size b) :: lower b other)
  | .loop test body, pc =>
    .branchZero (compile test []) (pc + 1 + size body + 1) ::
      (lower body (pc + 1) ++ [.jump pc])

theorem emitted_size (s : Statement) (pc : Nat) : (lower s pc).length = size s := by
  induction s generalizing pc <;> simp [lower, size, *] <;> omega

inductive PC where
  | atBlock (index : Nat)
  | stopped (value : Option Word)
  | invalid

def resume (out : Exit) (pc : Nat) : PC :=
  match out with
  | .next => .atBlock pc
  | .stopped v => .stopped v

abbrev State := PC × Locals × Memory

structure Machine where
  target : Target
  base : Word
  program : Program

/-- A block takes its one operand from the expression stack. A malformed
stack and an invalid jump are distinct from a checked runtime trap. -/
def Machine.step (vm : Machine) : State → State
  | (.atBlock pc, l, m) =>
    match vm.program[pc]? with
    | none => (.invalid, l, m)
    | some (.jump dest) => (.atBlock dest, l, m)
    | some (.action u code) =>
      match run vm.target vm.base l code [] m with
      | (.trap, d) => (.stopped none, l, d)
      | (.finished [v], d) =>
        match u with
        | .save slot => (.atBlock (pc + 1), written l slot v, d)
        | .discard => (.atBlock (pc + 1), l, d)
        | .leave => (.stopped (some v), l, d)
      | (_, d) => (.invalid, l, d)
    | some (.branchZero code dest) =>
      match run vm.target vm.base l code [] m with
      | (.trap, d) => (.stopped none, l, d)
      | (.finished [v], d) => (.atBlock (if v = 0 then dest else pc + 1), l, d)
      | (_, d) => (.invalid, l, d)
  | state => state

def Machine.drive (vm : Machine) : Nat → State → State
  | 0, state => state
  | n + 1, state => vm.drive n (vm.step state)

theorem drive_add (vm : Machine) (n m : Nat) (state : State) :
    vm.drive (n + m) state = vm.drive m (vm.drive n state) := by
  induction n generalizing state with
  | zero => simp [Machine.drive]
  | succ n ih => rw [Nat.succ_add, Machine.drive, ih, Machine.drive]

/-- Once stopped, every additional budget leaves the whole state alone. -/
theorem halted (vm : Machine) (v : Option Word) (l : Locals) (m : Memory) (fuel : Nat) :
    vm.drive fuel (.stopped v, l, m) = (.stopped v, l, m) := by
  induction fuel <;> simp [Machine.drive, Machine.step, *]

/-- A block sequence embedded at any offset in a larger program. -/
def Contains (program : Program) (pc : Nat) (blocks : Program) : Prop :=
  ∀ i b, blocks[i]? = some b → program[pc + i]? = some b

theorem Contains.head {p : Program} {pc b tail} (h : Contains p pc (b :: tail)) :
    p[pc]? = some b := h 0 b rfl

theorem Contains.tail {p : Program} {pc b tail} (h : Contains p pc (b :: tail)) :
    Contains p (pc + 1) tail := by
  intro i block hit
  rw [Nat.add_assoc, Nat.add_comm 1]
  exact h (i+1) block hit

theorem Contains.split {p a b : Program} {pc} (h : Contains p pc (a ++ b)) :
    Contains p pc a ∧ Contains p (pc + a.length) b := by
  constructor
  · intro i block hit
    apply h
    have small : i < a.length := by
      by_cases ge : i < a.length
      · exact ge
      rw [List.getElem?_eq_none (Nat.le_of_not_gt ge)] at hit
      contradiction
    rw [List.getElem?_append_left small, hit]
  · intro i block hit
    rw [Nat.add_assoc]
    apply h
    rw [List.getElem?_append_right (by omega), Nat.add_sub_cancel_left, hit]

/-- Relate the finite map at a program point to every machine memory
that represents it, preserving all words outside the cell allocation. -/
abbrev Point := PC × Locals × Cells

def Advances (vm : Machine) (n : Nat) (a b : Point) : Prop :=
  ∀ m, view vm.base m = a.2.2 → ∃ after, Preserves vm.base m after ∧
    view vm.base after = b.2.2 ∧
    vm.drive n (a.1, a.2.1, m) = (b.1, b.2.1, after)

private theorem Advances.trans {vm : Machine} {n m : Nat} {a b c : Point}
    (ab : Advances vm n a b) (bc : Advances vm m b c) : Advances vm (n + m) a c := by
  intro mem rep
  obtain ⟨first, keep, now, eq⟩ := ab mem rep
  obtain ⟨last, keep', final, eq'⟩ := bc first now
  exact ⟨last, fun p h => (keep' p h).trans (keep p h), final,
    by rw [drive_add, eq, eq']⟩

variable {vm : Machine} {pc dest : Nat} {l : Locals} {c d : Cells}
  {expr : Expr} {v : Option Word} {use : Use}

private theorem expression_step (fits : Fits vm.base)
    (eval : evaluate l expr c = (v, d)) (m : Memory) (rep : view vm.base m = c) :
    ∃ after, Preserves vm.base m after ∧ view vm.base after = d ∧
      run vm.target vm.base l (compile expr []) [] m =
        (match v with | none => Result.trap | some x => .finished [x], after) := by
  have h := compilation_result vm.target vm.base fits l expr [] m
  simp only [rep, eval] at h
  cases v <;> exact ⟨_, h.2.2, h.2.1, Prod.ext h.1 rfl⟩

private theorem action_step (fits : Fits vm.base)
    (found : vm.program[pc]? = some (.action use (compile expr [])))
    (eval : evaluate l expr c = (v, d)) :
    Advances vm 1 (.atBlock pc, l, c)
      (resume (effect use l v).1 (pc + 1), (effect use l v).2, d) := by
  intro m rep
  obtain ⟨after, keep, cells, stack⟩ := expression_step fits eval m rep
  refine ⟨after, keep, cells, ?_⟩
  simp only [Machine.drive, Machine.step, found, stack]
  cases v <;> cases use <;> rfl

private def branch (v : Option Word) (pc dest : Nat) : PC :=
  match v with
  | none => .stopped none
  | some x => .atBlock (if x = 0 then dest else pc + 1)

private theorem branch_step (fits : Fits vm.base)
    (found : vm.program[pc]? = some (.branchZero (compile expr []) dest))
    (eval : evaluate l expr c = (v, d)) :
    Advances vm 1 (.atBlock pc, l, c) (branch v pc dest, l, d) := by
  intro m rep
  obtain ⟨after, keep, cells, stack⟩ := expression_step fits eval m rep
  refine ⟨after, keep, cells, ?_⟩
  simp only [Machine.drive, Machine.step, found, stack]
  cases v <;> rfl

private theorem jump_step (found : vm.program[pc]? = some (.jump dest))
    (out : Exit) (locals : Locals) (cells : Cells) :
    Advances vm 1 (resume out pc, locals, cells) (resume out dest, locals, cells) := by
  intro m rep
  refine ⟨m, fun _ _ => rfl, rep, ?_⟩
  cases out <;> simp [resume, Machine.drive, Machine.step, found]

/-- Any finite derivation is carried by the actual forward and backward
jumps of the block machine. The program may contain unrelated blocks
before or after the statement being proved. -/
theorem statements_exact {s : Statement} {out : Exit} {k : Locals} {n : Nat}
    (fits : Fits vm.base) (derivation : Executes s l c out k d n)
    (part : Contains vm.program pc (lower s pc)) :
    Advances vm n (.atBlock pc, l, c) (resume out (pc + size s), k, d) := by
  induction derivation generalizing pc with
  | skip =>
    intro m rep
    exact ⟨m, fun _ _ => rfl, rep, rfl⟩
  | action eval =>
    rw [lower] at part
    exact action_step fits part.head eval
  | seq left right ihl ihr =>
    rw [lower] at part
    obtain ⟨first, second⟩ := part.split
    rw [emitted_size] at second
    rw [size, ← Nat.add_assoc]
    exact (ihl first).trans (ihr second)
  | stop left ih =>
    rw [lower] at part
    exact ih part.split.1
  | badTest eval =>
    rw [lower] at part
    exact branch_step fits part.head eval
  | yes eval take arm ih =>
    rw [lower] at part
    have test := branch_step fits part.head eval
    rw [branch, if_neg take] at test
    obtain ⟨first, second⟩ := part.tail.split
    rw [emitted_size] at second
    rw [size, ← Nat.add_assoc, ← Nat.add_assoc, ← Nat.add_assoc]
    exact (test.trans (ih first)).trans (jump_step second.head _ _ _)
  | no eval arm ih =>
    rw [lower] at part
    have test := branch_step fits part.head eval
    rw [branch, if_pos rfl] at test
    have second := part.tail.split.2
    rw [emitted_size] at second
    rw [size, ← Nat.add_assoc, ← Nat.add_assoc, ← Nat.add_assoc]
    exact test.trans (ih second.tail)
  | badLoop eval =>
    rw [lower] at part
    exact branch_step fits part.head eval
  | done eval =>
    rw [lower] at part
    have test := branch_step fits part.head eval
    rw [branch, if_pos rfl] at test
    rw [size, ← Nat.add_assoc, ← Nat.add_assoc]
    exact test
  | again eval take iteration rest ihBody ihRest =>
    have again := ihRest part
    rw [lower] at part
    have test := branch_step fits part.head eval
    rw [branch, if_neg take] at test
    obtain ⟨body, back⟩ := part.tail.split
    rw [emitted_size] at back
    exact ((test.trans (ihBody body)).trans (jump_step back.head .next _ _)).trans again
  | leave eval take iteration ih =>
    rw [lower] at part
    have test := branch_step fits part.head eval
    rw [branch, if_neg take] at test
    exact test.trans (ih part.tail.split.1)

/-- A trap skips all later statements, including any writes in them.
Even arbitrarily many extra steps cannot change the exact machine memory
reached at the trap. The same statement holds for an explicit return. -/
theorem no_later_effects {s later : Statement} {k : Locals} {n : Nat}
    (fits : Fits vm.base) (derivation : Executes s l c (.stopped v) k d n)
    (part : Contains vm.program pc (lower (.seq s later) pc))
    (m : Memory) (initial : view vm.base m = c) :
    ∃ after, Preserves vm.base m after ∧ view vm.base after = d ∧
      ∀ extra, vm.drive (n + extra) (.atBlock pc, l, m) = (.stopped v, k, after) := by
  obtain ⟨after, keep, final, steps⟩ :=
    statements_exact fits (.stop derivation) part m initial
  refine ⟨after, keep, final, fun extra => ?_⟩
  rw [drive_add, steps]
  exact halted vm v k after extra

/-- A conservative result check for the common statement subset.
Discarding an expression has a successor. A loop may run zero times,
and an absent else branch is represented by skip. -/
def fallsThrough : Statement → Bool
  | .action .leave _ => false
  | .seq a b => fallsThrough a && fallsThrough b
  | .choose _ a b => fallsThrough a || fallsThrough b
  | _ => true

private theorem action_next (u : Use) (e : Expr) (locals : Locals) (v : Option Word) :
    (effect u locals v).1 = .next → fallsThrough (.action u e) = true := by
  cases u <;> cases v <;> simp [effect, fallsThrough]

/-- Every normal exit has a path through the result check. An infeasible
branch is allowed to make the check conservative. -/
theorem normal_path {s : Statement} {out : Exit} {k : Locals} {n : Nat}
    (run : Executes s l c out k d n) : out = .next → fallsThrough s = true := by
  induction run with
  | action => exact action_next _ _ _ _
  | seq _ _ first second =>
    intro normal
    simp [fallsThrough, first rfl, second normal]
  | yes _ _ _ arm | no _ _ arm =>
    intro normal
    simp [fallsThrough, arm normal]
  | skip | done | again => simp [fallsThrough]
  | stop | badTest | badLoop | leave => simp

/-- For finite executions, a checked body on either target stops with a
return value or a trap. It cannot reach the block after the function. -/
theorem closed_stops {s : Statement} {out : Exit} {k : Locals} {n : Nat}
    (closed : fallsThrough s = false) (fits : Fits vm.base)
    (derivation : Executes s l c out k d n)
    (part : Contains vm.program pc (lower s pc)) :
    ∃ v, out = .stopped v ∧
      Advances vm n (.atBlock pc, l, c) (.stopped v, k, d) := by
  cases out with
  | next => exact absurd (normal_path derivation rfl) (by simp [closed])
  | stopped v => exact ⟨v, rfl, statements_exact fits derivation part⟩

/-- Read a flat list of alternatives as ordinary binary choices.
An absent final else is represented by skip. -/
def nested : List (Expr × Statement) → Statement → Statement
  | [], fallback => fallback
  | (test, arm) :: rest, fallback => .choose test arm (nested rest fallback)

/-- Each failed test targets the next test. Every successful arm
uses the same absolute continuation, including the final test. -/
def sharedEnd : List (Expr × Statement) → Statement → Nat → Nat → Program
  | [], fallback, here, _ => lower fallback here
  | (test, arm) :: rest, fallback, here, finish =>
    let other := here + 1 + size arm + 1
    .branchZero (compile test []) other ::
      (lower arm (here + 1) ++ .jump finish :: sharedEnd rest fallback other finish)

theorem shared_end_exact (arms : List (Expr × Statement)) (fallback : Statement) (here : Nat) :
    sharedEnd arms fallback here (here + size (nested arms fallback)) =
      lower (nested arms fallback) here := by
  induction arms generalizing here with
  | nil => rfl
  | cons pair rest ih =>
    obtain ⟨test, arm⟩ := pair
    simp only [nested, sharedEnd, lower, size]
    rw [show here + (1 + size arm + 1 + size (nested rest fallback)) =
        here + 1 + size arm + 1 + size (nested rest fallback) by omega, ih]

def resultBit (s : Statement) : Nat := if fallsThrough s then 0 else 1

/-- The compiler multiplies the current flag by the result bit of
each arm, starting at one. A missing fallback contributes zero. -/
def tally : List (Expr × Statement) → Statement → Nat → Nat
  | [], fallback, acc => acc * resultBit fallback
  | (_, arm) :: rest, fallback, acc => tally rest fallback (acc * resultBit arm)

theorem tally_exact (arms : List (Expr × Statement)) (fallback : Statement) (acc : Nat) :
    tally arms fallback acc = acc * resultBit (nested arms fallback) := by
  induction arms generalizing acc with
  | nil => rfl
  | cons pair rest ih =>
    obtain ⟨test, arm⟩ := pair
    rw [tally, ih, nested]
    cases ha : fallsThrough arm <;> cases hb : fallsThrough (nested rest fallback) <;>
      simp [resultBit, fallsThrough, ha, hb]

theorem chain_stops (arms : List (Expr × Statement)) (fallback : Statement)
    {out : Exit} {k : Locals} {n : Nat}
    (closed : tally arms fallback 1 = 1) (fits : Fits vm.base)
    (run : Executes (nested arms fallback) l c out k d n)
    (part : Contains vm.program pc
      (sharedEnd arms fallback pc (pc + size (nested arms fallback)))) :
    ∃ v, out = .stopped v ∧
      Advances vm n (.atBlock pc, l, c) (.stopped v, k, d) := by
  rw [shared_end_exact] at part
  rw [tally_exact, Nat.one_mul, resultBit] at closed
  have ends : fallsThrough (nested arms fallback) = false := by
    cases h : fallsThrough (nested arms fallback) <;> simp_all
  exact closed_stops ends fits run part

/- Reduction checks for both successors of a branch, a backward jump,
and a store on each side of a fault. Project only observable values. -/
section Examples

private def number (v : Word) : Expr := .atom (.literal v)
private def counter : Expr := .atom (.readLocal 0)
private def save (i : Word) (e : Expr) : Statement :=
  .action .discard (.pair .store (number i) e)

private def sample : Statement :=
  .seq
    (.loop (.pair (.binary .lt) counter (number 3))
      (.action (.save 0) (.pair (.binary .add) counter (number 1))))
    (.choose (.pair (.binary .eq) counter (number 3))
      (.seq (save 0 counter) (.action .leave counter))
      (.seq (save 0 (number 99)) (.action .leave (number 1))))

private def checkRun (t : Target) (s : Statement) (initial : Word) (budget : Nat) :
    PC × Word × Word :=
  let vm : Machine := ⟨t, 0, lower s 0⟩
  let (status, _, mem) := vm.drive budget (.atBlock 0, fun _ => initial, fun _ => 0)
  (status, mem 0, mem 8)

example : checkRun .arm64 sample 0 9 = (.atBlock 0, 0, 0) := by rfl
example : checkRun .arm64 sample 0 15 = (.stopped (some 3), 3, 0) := by rfl
example : checkRun .x86_64 sample 5 15 = (.stopped (some 1), 99, 0) := by rfl

private def fault : Statement :=
  .seq (.action (.save 0)
    (.pair (.binary .add)
      (.pair .store (number 0) (number 7))
      (.pair (.binary .div) (number 1) (number 0))))
    (save 1 (number 8))

example : Executes fault (fun _ => 0) (fun _ => 0) (.stopped none)
    (fun _ => 0) (written (fun _ => 0) 0 7) 1 := by
  exact .stop (.action (v := none) rfl)

example : checkRun .arm64 fault 0 1 = (.stopped none, 7, 0) := by rfl
example : checkRun .x86_64 fault 0 8 = (.stopped none, 7, 0) := by rfl

end Examples

end Axiom.Native.Control

/-!
## Finishing functions for the two scalar source targets

Model the successful finish steps of `scalarVisit` in swift-source.ax.
The list is newest first. An active or missing target cannot justify
a step. A reused helper contributes its computed height on every edge.
This section assumes the graph contains exactly the checked user calls.
-/
namespace Axiom.Native.CallOrder

def includeDepth (current child : Nat) : Nat :=
  if child ≥ current then child + 1 else current

theorem depth_bound (children : List Nat) (initial limit : Nat) :
    children.foldl includeDepth initial ≤ limit ↔
      initial ≤ limit ∧ ∀ h ∈ children, h < limit := by
  induction children generalizing initial with
  | nil => simp
  | cons x xs ih =>
    rw [List.foldl_cons, ih]
    simp only [List.forall_mem_cons, includeDepth]
    split <;> constructor <;> rintro ⟨h, rest⟩
    · exact ⟨by omega, by omega, rest⟩
    · exact ⟨by have := rest.1; omega, rest.2⟩
    · exact ⟨h, by omega, rest⟩
    · exact ⟨h, rest.2⟩

variable {calls : Nat → List Nat} {depth : Nat → Nat} {order : List Nat}

inductive Finished (calls : Nat → List Nat) (depth : Nat → Nat) : List Nat → Prop where
  | empty : Finished calls depth []
  | finish {f prior} (before : Finished calls depth prior) (fresh : f ∉ prior)
      (done : ∀ g ∈ calls f, g ∈ prior ∧ depth g < 512)
      (value : depth f = ((calls f).map depth).foldl includeDepth 1) :
      Finished calls depth (f :: prior)

/-- Each helper occurs once and is available before its caller. -/
theorem ordered (ok : Finished calls depth order) :
    order.Nodup ∧ ∀ f ∈ order, 1 ≤ depth f ∧ depth f ≤ 512 ∧
      ∀ g ∈ calls f, g ∈ order ∧ depth g < depth f ∧
        ∃ newer older, order = newer ++ f :: older ∧ g ∈ older := by
  induction ok with
  | empty => simp
  | @finish f prior _ fresh done value ih =>
    have own := (depth_bound ((calls f).map depth) 1 (depth f)).mp (Nat.le_of_eq value.symm)
    refine ⟨List.nodup_cons.mpr ⟨fresh, ih.1⟩, ?_⟩
    intro x hx
    rcases List.mem_cons.mp hx with rfl | earlier
    · refine ⟨own.1, ?_, ?_⟩
      · rw [value, depth_bound]
        refine ⟨by decide, ?_⟩
        intro d hd
        obtain ⟨g, hg, rfl⟩ := List.mem_map.mp hd
        exact (done g hg).2
      · intro g hg
        have member := (done g hg).1
        exact ⟨List.mem_cons_of_mem _ member,
          own.2 _ (List.mem_map.mpr ⟨g, hg, rfl⟩), [], prior, rfl, member⟩
    · obtain ⟨lo, hi, edges⟩ := ih.2 x earlier
      refine ⟨lo, hi, ?_⟩
      intro g hg
      obtain ⟨member, lt, newer, older, eq, inside⟩ := edges g hg
      exact ⟨List.mem_cons_of_mem _ member, lt, f :: newer, older, by rw [eq]; rfl, inside⟩

inductive Path (calls : Nat → List Nat) : Nat → Nat → Nat → Prop where
  | here (f) : Path calls f f 0
  | step {f g last n} (edge : g ∈ calls f) (rest : Path calls g last n) :
      Path calls f last (n + 1)

/-- Count both endpoints. Traversing any nonempty cycle is impossible. -/
theorem path_limit (ok : Finished calls depth order) {f g n}
    (start : f ∈ order) (path : Path calls f g n) :
    n + 1 ≤ 512 ∧ (f = g → n = 0) := by
  have descend : ∀ {a b k}, Path calls a b k → a ∈ order →
      b ∈ order ∧ depth b + k ≤ depth a := by
    intro a b k p
    induction p with
    | here => intro mem; exact ⟨mem, by omega⟩
    | step edge _ ih =>
      intro mem
      obtain ⟨child, lt, _⟩ := ((ordered ok).2 _ mem).2.2 _ edge
      obtain ⟨last, shorter⟩ := ih child
      exact ⟨last, by omega⟩
  obtain ⟨last, bound⟩ := descend path start
  have lo := ((ordered ok).2 _ last).1
  have hi := ((ordered ok).2 _ start).2.1
  exact ⟨by omega, by rintro rfl; omega⟩

theorem unpack (position id : Nat) (name : id < 8192) (source : position < 2000000) :
    (position * 8192 + id) % 8192 = id ∧
    (position * 8192 + id) / 8192 = position ∧ position * 8192 + id < 2^63 := by
  omega

end Axiom.Native.CallOrder
