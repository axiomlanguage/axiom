import Axiom.NativeSource
import Axiom.NativeCalls

/-!
# Checking control flow on emitted instruction triples

A certificate from compiler/verify.ax records the incoming state, *after*
mergeEdge at a label and *after* copying parameters at a function entry.
The edge checker does not trust a dead-code mark or the reported masks.
It checks every possible successor, including back edges, without unrolling
loops. The execution relation below does not consult the reported masks,
depths or reachability. It allows either outcome of every conditional.

We reason about the stack effects of compiler/instructions.ax at instruction
boundaries. Native execution of the individual operations, value typing,
failure paths that stop execution, and the correspondence of the supplied
triples to assembler text are outside this model.
-/
namespace Axiom.Native.Flow

structure Row where
  op : Nat
  a : Nat
  b : Nat
  owner : Nat
  live : Bool
  depth : Nat
  mask : Nat

structure Program where
  code : Array Row
  labels : Array Nat
  functions : Array Nat

def label (p : Program) (n : Nat) := p.labels[n]?.getD p.code.size
def entry (p : Program) (n : Nat) := p.functions[n]?.getD p.code.size

/-- Pop count for verifyStep, checkSlot, verifyCall and verifyNumeric.
Calling a function consumes its arguments only when it returns. -/
def taken (r : Row) : Nat :=
  match r.op with
  | 1 | 4 | 5 | 6 | 10 | 11 | 12 | 26 => 0
  | 2 | 18 | 22 | 23 | 25 | 36 | 37 => 2
  | 14 => r.b
  | 15 => if r.a = 4 ∨ r.a = 7 then 2 else 1
  | 20 => r.a
  | 29 | 32 | 38 => 3
  | 33 => 4
  | 35 => if r.a = 350 ∨ r.a = 351 then 2 else 1
  | _ => 1

def given (r : Row) : Nat :=
  match r.op with
  | 3 | 4 | 5 | 7 | 9 | 10 | 11 | 12 | 13 | 33 => 0
  | 8 => 2
  | _ => 1

def post (r : Row) (depth : Nat) := depth - taken r + given r
def writtenMask (r : Row) := if r.op = 7 then r.mask ||| 2^r.a else r.mask

abbrev Falls (r : Row) : Prop := r.op ≠ 5 ∧ r.op ≠ 10 ∧ r.op ≠ 12 ∧ r.op ≠ 13
abbrev Jumps (r : Row) : Prop := r.op = 3 ∨ r.op = 5

/-- A checked destination must exist. Every live incoming edge has the
same operand height and supplies every local required at the destination.
An intersection can discard information but never introduce it. -/
abbrev Edge (r dest : Row) : Prop :=
  dest.owner = r.owner ∧ dest.op ≠ 11 ∧ dest.live = true ∧
  dest.depth = post r r.depth ∧ (writtenMask r &&& dest.mask) = dest.mask

abbrev Demand (r : Row) : Prop :=
  r.op ≠ 12 ∧ taken r ≤ r.depth ∧ post r r.depth ≤ 64 ∧
  (r.op = 6 → r.mask.testBit r.a = true) ∧ (r.op = 13 → r.depth = 1)

abbrev Bounds (r : Row) : Prop :=
  1 ≤ r.op ∧ r.op ≤ 38 ∧ 302 ≤ r.owner ∧ r.owner < 8192 ∧
  r.depth ≤ 64 ∧ r.mask < 2^32 ∧
  (r.op = 6 ∨ r.op = 7 → r.a < 32) ∧
  (r.op = 20 → r.a ≤ 31) ∧ (r.op = 15 → 1 ≤ r.a ∧ r.a ≤ 8) ∧
  (r.op = 11 ∨ r.op = 14 → 302 ≤ r.a ∧ r.a < 8192 ∧ 1 ≤ r.b ∧ r.b ≤ 6) ∧
  (r.op = 4 ∨ Jumps r → 1 ≤ r.a ∧ r.a ≤ 62324) ∧
  (r.op = 38 → r.a ≤ 1 ∧ r.b = 0)

abbrev Defined (p : Program) (pc : Nat) (r : Row) : Prop :=
  (r.op = 11 → entry p r.a = pc ∧ r.owner = r.a ∧ r.live = true ∧
    r.depth = 0 ∧ r.mask = 2^r.b - 1) ∧
  (r.op = 4 → label p r.a = pc)

def checkAt (p : Program) (pc : Nat) (test : Row → Bool) :=
  (p.code[pc]?).any test

def nextOK (p : Program) (pc : Nat) (r : Row) :=
  checkAt p (pc + 1) fun t => decide (Edge r t)

def branchOK (p : Program) (r : Row) :=
  checkAt p (label p r.a) fun t =>
    decide (t.op = 4 ∧ t.a = r.a ∧ t.owner = r.owner ∧ (r.live = true → Edge r t))

def callOK (p : Program) (id arity : Nat) :=
  checkAt p (entry p id) fun t => decide (t.op = 11 ∧ t.a = id ∧ t.b = arity)

abbrev Rules (p : Program) (pc : Nat) (r : Row) : Prop :=
  Bounds r ∧ Defined p pc r ∧ (Jumps r → branchOK p r = true) ∧
  (r.op = 14 → callOK p r.a r.b = true) ∧
  (r.live = true → Demand r ∧ (Falls r → nextOK p pc r = true))

set_option synthInstance.maxSize 1024

def boundary (p : Program) (pc : Nat) (r : Row) : Bool :=
  if r.op = 12 then pc + 1 == p.code.size || checkAt p (pc + 1) fun t => t.op == 11
  else checkAt p (pc + 1) fun t => decide (t.op ≠ 11 ∧ t.owner = r.owner)

def accepts (p : Program) : Bool :=
  p.code.size ≤ 384000 && (checkAt p 0 fun r => r.op == 11) && callOK p 302 1 &&
    (List.range p.code.size).all fun pc => checkAt p pc fun r =>
      boundary p pc r && decide (Rules p pc r)

private theorem checkedAt {p : Program} {pc : Nat} {test : Row → Bool}
    (checked : checkAt p pc test = true) :
    ∃ r, p.code[pc]? = some r ∧ test r = true := by
  unfold checkAt at checked
  cases found : p.code[pc]? with
  | none => simp [found] at checked
  | some r => exact ⟨r, rfl, by simpa [found] using checked⟩

theorem checked {p : Program} {pc : Nat} {r : Row} (ok : accepts p = true)
    (atPc : p.code[pc]? = some r) : boundary p pc r = true ∧ Rules p pc r := by
  have all := (Bool.and_eq_true _ _).mp ok |>.2
  obtain ⟨lt, _⟩ := Array.getElem?_eq_some_iff.mp atPc
  obtain ⟨row, found, passed⟩ := checkedAt (List.all_eq_true.mp all pc (List.mem_range.mpr lt))
  rw [atPc] at found
  cases Option.some.inj found
  obtain ⟨edge, rest⟩ := (Bool.and_eq_true _ _).mp passed
  exact ⟨edge, of_decide_eq_true rest⟩

theorem rules {p : Program} {pc : Nat} {r : Row} (ok : accepts p = true)
    (atPc : p.code[pc]? = some r) : Rules p pc r := (checked ok atPc).2

/-- Opcode 38 always consumes the root argument, offset and length,
then supplies one status word. Its mode is checked even in dead code. -/
theorem workspace_mode {p : Program} {pc : Nat} {r : Row} (ok : accepts p = true)
    (atPc : p.code[pc]? = some r) (op : r.op = 38) :
    (r.a = 0 ∨ r.a = 1) ∧ r.b = 0 ∧ taken r = 3 ∧ given r = 1 ∧
    (r.live = true → 3 ≤ r.depth ∧ post r r.depth + 2 = r.depth) := by
  have checkedRow := rules ok atPc
  obtain ⟨_, _, _, _, _, _, _, _, _, _, _, mode⟩ := checkedRow.1
  obtain ⟨selector, spare⟩ := mode op
  have operands : taken r = 3 := by simp [taken, op]
  have result : given r = 1 := by simp [given, op]
  refine ⟨by omega, spare, operands, result, fun live => ?_⟩
  have enough := ((checkedRow.2.2.2.2 live).1).2.1
  rw [operands] at enough
  rw [post, operands, result]
  omega

theorem label_unique {p : Program} (ok : accepts p = true)
    {pc q : Nat} {r t : Row} (a : p.code[pc]? = some r) (b : p.code[q]? = some t)
    (ra : r.op = 4) (tb : t.op = 4) (same : r.a = t.a) : pc = q := by
  rw [← (rules ok a).2.1.2 ra, ← (rules ok b).2.1.2 tb, same]

theorem function_unique {p : Program} (ok : accepts p = true)
    {pc q : Nat} {r t : Row} (a : p.code[pc]? = some r) (b : p.code[q]? = some t)
    (ra : r.op = 11) (tb : t.op = 11) (same : r.a = t.a) : pc = q := by
  rw [← ((rules ok a).2.1.1 ra).1, ← ((rules ok b).2.1.1 tb).1, same]

theorem branch_target {p : Program} {pc : Nat} {r : Row}
    (ok : accepts p = true) (atPc : p.code[pc]? = some r) (jump : Jumps r) :
    ∃ t, p.code[label p r.a]? = some t ∧ t.op = 4 ∧ t.a = r.a ∧
      t.owner = r.owner ∧ (r.live = true → Edge r t) := by
  obtain ⟨t, found, good⟩ := checkedAt ((rules ok atPc).2.2.1 jump)
  exact ⟨t, found, of_decide_eq_true good⟩

theorem call_target {p : Program} {pc : Nat} {r : Row}
    (ok : accepts p = true) (atPc : p.code[pc]? = some r) (call : r.op = 14) :
    ∃ t, p.code[entry p r.a]? = some t ∧ t.op = 11 ∧ t.a = r.a ∧ t.b = r.b := by
  obtain ⟨t, found, good⟩ := checkedAt ((rules ok atPc).2.2.2.1 call)
  exact ⟨t, found, of_decide_eq_true good⟩

/-- Physical ownership follows from independent checks on consecutive
instructions. A forged owner cannot make a label after another routine's
entry usable as a destination in this routine. -/
theorem physical_owner {p : Program} {pc : Nat} {r : Row} (ok : accepts p = true)
    (atPc : p.code[pc]? = some r) :
    let start := entry p r.owner
    start ≤ pc ∧ (∃ head, p.code[start]? = some head ∧ head.op = 11 ∧ head.a = r.owner) ∧
    ∀ q t, start ≤ q → q < pc → p.code[q]? = some t → t.op ≠ 12 := by
  induction pc generalizing r
  all_goals
    intro start
    by_cases fn : r.op = 11
    · obtain ⟨addr, same, _⟩ := (rules ok atPc).2.1.1 fn
      unfold start
      rw [same, addr]
      exact ⟨Nat.le_refl _, ⟨r, atPc, fn, rfl⟩, by intros; omega⟩
  · have begin := (Bool.and_eq_true _ _).mp
      ((Bool.and_eq_true _ _).mp ((Bool.and_eq_true _ _).mp ok).1).1 |>.2
    obtain ⟨row, hit, op⟩ := checkedAt begin
    rw [atPc] at hit
    cases Option.some.inj hit
    exact False.elim (fn (eq_of_beq op))
  · rename_i pc ih
    obtain ⟨bound, _⟩ := Array.getElem?_eq_some_iff.mp atPc
    have lt : pc < p.code.size := by omega
    have prev := Array.getElem?_eq_getElem lt
    have earlier := (checked ok prev).1
    unfold boundary at earlier
    split at earlier
    · have next := (Bool.or_eq_true _ _).mp earlier
      rcases next with last | next
      · have := eq_of_beq last
        omega
      · obtain ⟨row, hit, op⟩ := checkedAt next
        rw [atPc] at hit
        cases Option.some.inj hit
        exact False.elim (fn (eq_of_beq op))
    · rename_i more
      obtain ⟨row, hit, same⟩ := checkedAt earlier
      rw [atPc] at hit
      cases Option.some.inj hit
      unfold start
      rw [(of_decide_eq_true same).2]
      obtain ⟨lo, head, before⟩ := ih prev
      refine ⟨by omega, head, ?_⟩
      intro q t fromStart within found
      by_cases last : q = pc
      · subst q
        rw [prev] at found
        exact Option.some.inj found ▸ more
      · exact before q t fromStart (by omega) found

/-- The execution state stores an actual set of assigned locals. The
certificate may mark fewer, as happens on paths through a join. -/
structure Frame where
  pc : Nat
  depth : Nat
  assigned : Nat → Prop

def fresh (pc arity : Nat) : Frame := ⟨pc, 0, fun j => j < arity⟩

def resume (f : Frame) (r : Row) (pc : Nat) : Frame :=
  ⟨pc, post r f.depth, fun i => f.assigned i ∨ (r.op = 7 ∧ i = r.a)⟩

def Covers (f : Frame) (r : Row) : Prop :=
  r.live = true ∧ f.depth = r.depth ∧ ∀ i, r.mask.testBit i = true → f.assigned i

def Certified (p : Program) (f : Frame) : Prop :=
  ∃ r, p.code[f.pc]? = some r ∧ Covers f r

theorem function_start {p : Program} {pc : Nat} {r : Row}
    (ok : accepts p = true) (atPc : p.code[pc]? = some r) (start : r.op = 11) :
    Certified p (fresh pc r.b) := by
  obtain ⟨_, _, live, depth, mask⟩ := (rules ok atPc).2.1.1 start
  refine ⟨r, atPc, live, depth.symm, ?_⟩
  intro i bit
  rw [mask, Nat.testBit_two_pow_sub_one] at bit
  change i < r.b
  exact of_decide_eq_true bit

theorem main_start {p : Program} (ok : accepts p = true) :
    Certified p (fresh (entry p 302) 1) := by
  have main := (Bool.and_eq_true _ _).mp ((Bool.and_eq_true _ _).mp ok).1 |>.2
  obtain ⟨r, atPc, check⟩ := checkedAt main
  obtain ⟨start, _, arity⟩ := of_decide_eq_true check
  rw [← arity]
  exact function_start ok atPc start

theorem transfer {f : Frame} {r dest : Row} (q : Nat) (before : Covers f r)
    (edge : Edge r dest) : Covers (resume f r q) dest := by
  obtain ⟨_, _, live, eq, bits⟩ := edge
  refine ⟨live, by simp only [resume, before.2.1, eq], ?_⟩
  intro i bit
  have both := congrArg (fun n : Nat => n.testBit i) bits
  simp only [Nat.testBit_and, bit, Bool.and_true] at both
  by_cases store : r.op = 7
  · simp only [writtenMask, if_pos store, Nat.testBit_or, Nat.testBit_two_pow,
      Bool.or_eq_true, decide_eq_true_eq] at both
    exact both.imp (before.2.2 i) (fun same => ⟨store, same.symm⟩)
  · rw [writtenMask, if_neg store] at both
    exact Or.inl (before.2.2 i both)

private theorem cover {p : Program} {f : Frame} {r : Row}
    (current : Certified p f) (atPc : p.code[f.pc]? = some r) : Covers f r := by
  obtain ⟨v, hit, ready⟩ := current
  rw [atPc] at hit
  exact Option.some.inj hit ▸ ready

theorem fallthrough {p : Program} {f : Frame} {r : Row}
    (ok : accepts p = true) (current : Certified p f)
    (atPc : p.code[f.pc]? = some r) (more : Falls r) :
    Certified p (resume f r (f.pc + 1)) := by
  have before := cover current atPc
  have next := ((rules ok atPc).2.2.2.2 before.1).2 more
  obtain ⟨t, found, edge⟩ := checkedAt next
  exact ⟨t, found, transfer _ before (of_decide_eq_true edge)⟩

/-- The stack stores pending caller continuations as they will be once
one return word replaces their arguments. A failed call or trap does not
resume a continuation. The depth guard has no successor at 512 frames. -/
inductive Reach (p : Program) : Frame → List Frame → Prop where
  | main : Reach p (fresh (entry p 302) 1) []
  | step {f stack r} : Reach p f stack → p.code[f.pc]? = some r →
      Falls r → r.op ≠ 14 → Reach p (resume f r (f.pc + 1)) stack
  | jump {f stack r} : Reach p f stack → p.code[f.pc]? = some r →
      Jumps r → Reach p (resume f r (label p r.a)) stack
  | call {f stack r} : Reach p f stack → p.code[f.pc]? = some r →
      r.op = 14 → stack.length + 1 < 512 →
      Reach p (fresh (entry p r.a) r.b) (resume f r (f.pc + 1) :: stack)
  | back {f suspended stack r} : Reach p f (suspended :: stack) →
      p.code[f.pc]? = some r → r.op = 13 → Reach p suspended stack

/-- One induction covers arbitrary runs of the program, including
mutual recursion, repeated returns and loop iterations. -/
theorem preservation {p : Program} {f : Frame} {stack : List Frame}
    (ok : accepts p = true) (run : Reach p f stack) :
    Certified p f ∧ (∀ k ∈ stack, Certified p k) ∧ stack.length + 1 ≤ 512 := by
  induction run with
  | main => exact ⟨main_start ok, by simp, by decide⟩
  | step _ hit more _ ih => exact ⟨fallthrough ok ih.1 hit more, ih.2⟩
  | jump _ hit branch ih =>
    obtain ⟨t, dst, _, _, _, edge⟩ := branch_target ok hit branch
    have before := cover ih.1 hit
    exact ⟨⟨t, dst, transfer _ before (edge before.1)⟩, ih.2⟩
  | @call f stack r _ hit op bound ih =>
    obtain ⟨t, dst, start, _, arity⟩ := call_target ok hit op
    have suspended := fallthrough ok ih.1 hit (by unfold Falls; omega)
    have child := function_start ok dst start
    rw [arity] at child
    exact ⟨child, List.forall_mem_cons.mpr ⟨suspended, ih.2.1⟩, by simp; omega⟩
  | back _ _ _ ih =>
    obtain ⟨_, paused, count⟩ := ih
    simp only [List.forall_mem_cons, List.length_cons] at paused count
    exact ⟨paused.1, paused.2, by omega⟩

/-- No reachable instruction is missing, has a dead mark, or falls into
the end marker. Stack reads fit the old height, writes fit the frame,
and every local read is of an argument or an earlier assignment. -/
theorem reachable_safe {p : Program} {f : Frame} {stack : List Frame}
    (ok : accepts p = true) (run : Reach p f stack) :
    ∃ r, p.code[f.pc]? = some r ∧ r.live = true ∧ r.op ≠ 12 ∧
      f.depth ≤ 64 ∧ taken r ≤ f.depth ∧ post r f.depth ≤ 64 ∧
      (r.op = 6 ∨ r.op = 7 → r.a < 32) ∧
      (r.op = 6 → f.assigned r.a) ∧ (r.op = 13 → f.depth = 1) := by
  obtain ⟨r, found, live, size, bits⟩ := (preservation ok run).1
  have rule := rules ok found
  obtain ⟨_, _, _, _, bounded, _, slots, _⟩ := rule.1
  obtain ⟨openBody, enough, room, ready, result⟩ := (rule.2.2.2.2 live).1
  refine ⟨r, found, live, openBody, ?_⟩
  rw [size]
  exact ⟨bounded, enough, room, slots, fun fetch => bits r.a (ready fetch), result⟩

theorem nested {p : Program} {f : Frame} {stack : List Frame} {r : Row}
    (ok : accepts p = true) (run : Reach p f stack)
    (hit : p.code[f.pc]? = some r) (op : r.op = 14)
    (site : Call.Site) (arity : site.args.length = r.b) (fp : Int)
    (top : site.top = fp - 304 - 16 * ((f.depth - r.b : Nat) : Int))
    (aligned : fp % 16 = 0) :
    r.b ≤ f.depth ∧ fp - 1344 ≤ site.fp ∧ site.fp + 16 ≤ fp - 304 ∧
    site.fp % 16 = 0 ∧ Call.resultAt site = fp - 304 - 16 * (post r f.depth : Int) ∧
    fp - 1328 ≤ Call.resultAt site ∧ Call.resultAt site + 8 < fp - 304 := by
  obtain ⟨t, atPc, _, _, bound, enough, _⟩ := reachable_safe ok run
  rw [hit] at atPc
  cases Option.some.inj atPc
  have pop : taken r = r.b := by simp [taken, op]
  rw [pop] at enough
  have room : f.depth - r.b + site.args.length ≤ 64 := by omega
  have size : post r f.depth = f.depth - r.b + 1 := by simp [post, pop, given, op]
  rw [size, Int.natCast_add, Int.natCast_one]
  exact ⟨enough, Call.nested_layout site fp _ room top aligned⟩

/-- The verifier's arithmetic hasSlot and the run's initialized set
agree on every read. All eight bytes of that slot lie inside the local
area, below the frame pointer and above the saved region counters. -/
theorem local_read {p : Program} {f : Frame} {stack : List Frame} {r : Row}
    (ok : accepts p = true) (run : Reach p f stack)
    (hit : p.code[f.pc]? = some r) (op : r.op = 6) :
    ∃ slot : Fin 32, slot.val = r.a ∧ hasSlot r.mask slot ∧ f.assigned slot.val ∧
      ∀ b : Fin 8, -256 ≤ localByte slot b ∧ localByte slot b < 0 := by
  have covers := cover (preservation ok run).1 hit
  have info := rules ok hit
  obtain ⟨_, _, _, _, _, _, bound, _⟩ := info.1
  have bit := ((info.2.2.2.2 covers.1).1).2.2.2.1 op
  let slot : Fin 32 := ⟨r.a, bound (Or.inl op)⟩
  refine ⟨slot, rfl, ?_, covers.2.2 _ bit, ?_⟩
  · rw [Nat.testBit_eq_decide_div_mod_eq] at bit
    change r.mask / 2^r.a % 2 = 1
    exact of_decide_eq_true bit
  · intro b
    obtain ⟨_, _, lo, hi, _⟩ := frame_layout slot 0 0 b (0 : Fin 1) 0
    exact ⟨lo, hi⟩

/-- All instruction triples reached by the execution fit the compiler's
fixed code region, including their second argument. -/
theorem triple {p : Program} {f : Frame} {stack : List Frame}
    (ok : accepts p = true) (run : Reach p f stack) :
    400000 ≤ 400000 + 3 * f.pc ∧ 400000 + 3 * f.pc + 2 < 1552000 := by
  obtain ⟨_, hit, _⟩ := (preservation ok run).1
  obtain ⟨within, _⟩ := Array.getElem?_eq_some_iff.mp hit
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  omega

/-- In the Axiom flow command the just-consumed opcode cell stores
(((mask * 128 + height + 1) * 8192 + owner) * 64 + op). This never
overflows and writeFlow recovers all fields, including the dead marker. -/
theorem flow_word (mask height owner op : Int) (bits : 0 ≤ mask ∧ mask < 2^32)
    (count : -1 ≤ height ∧ height ≤ 64) (who : 302 ≤ owner ∧ owner < 8192)
    (code : 1 ≤ op ∧ op ≤ 38) :
    let state := mask * 128 + height + 1
    let word := (state * 8192 + owner) * 64 + op
    0 ≤ state ∧ state < 2^39 ∧ 0 ≤ word ∧ word < 2^58 ∧
    word % 64 = op ∧ word.tdiv 64 % 8192 = owner ∧
    word.tdiv 524288 % 128 - 1 = height ∧ (word.tdiv 524288).tdiv 128 = mask := by
  intro state word
  have small : 0 ≤ state ∧ state < 2^39 := by unfold state; omega
  have safe : 0 ≤ word ∧ word < 2^58 := by unfold word; omega
  rw [Int.tdiv_eq_ediv_of_nonneg safe.1, Int.tdiv_eq_ediv_of_nonneg safe.1,
    Int.tdiv_eq_ediv_of_nonneg (Int.ediv_nonneg safe.1 (by decide))]
  unfold word state
  omega

/-- Physical ordering comes from the input lines. The tables start with
an impossible destination and record the last definition of each label
and function. Defined requires *every* definition to point to itself,
so duplicate IDs fail even in dead code. -/
def index (rows : Array Row) : Program := Id.run do
  let mut labels := Array.replicate 62325 rows.size
  let mut functions := Array.replicate 8192 rows.size
  for h : i in [:rows.size] do
    let r := rows[i]
    if r.op == 4 then labels := labels.setIfInBounds r.a i
    if r.op == 11 then functions := functions.setIfInBounds r.a i
  return ⟨rows, labels, functions⟩

private def number (s : String) : Option Nat := do
  guard (s.utf8ByteSize ≤ 19)
  let n ← s.toNat?
  guard (n < 2^63 && s == toString n)
  return n

def parseRow (s : String) : Option Row := do
  let [op, a, b, owner, depth, mask] := s.splitOn " " | none
  let live := depth != "-1"
  let height ← if live then number depth else some 0
  let row : Row := ⟨← number op, ← number a, ← number b, ← number owner, live, height, ← number mask⟩
  guard (decide (Bounds row))
  return row

def parse (text : String) : Option Program := do
  guard (text.endsWith "\n")
  let first :: lines := text.dropEnd 1 |>.toString.splitOn "\n" | none
  let ["AxiomFlow", "1", n] := first.splitOn " " | none
  let count ← number n
  guard (count ≤ 384000 && count == lines.length)
  let mut rows := Array.emptyWithCapacity count
  for line in lines do rows := rows.push (← parseRow line)
  return index rows

def check (text : String) : Option Program := do
  let p ← parse text
  if accepts p then return p else none

theorem from_trace {text : String} {p : Program} (hit : check text = some p) :
    parse text = some p ∧ accepts p = true := by
  cases eq : parse text with
  | none => simp [check, eq] at hit
  | some q =>
    by_cases good : accepts q = true
    · simp [check, eq, good] at hit
      subst q
      exact ⟨rfl, good⟩
    · simp [check, eq, good] at hit

end Axiom.Native.Flow
