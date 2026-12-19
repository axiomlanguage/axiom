import Axiom.NativeControl
import Axiom.NativeStack

/-!
# Native Axiom calls

The two targets in `compiler/arm.ax`, `x86.ax` and `emit.ax` agree on this
layout. The top of stack is just below the caller's live operands. Arguments
are already evaluated. A downward push takes 16 bytes. A call saves the
frame pointer and return address in the next 16 bytes. Offsets below that
frame pointer hold 32 locals, 48 bytes of counters and the operand stack.

The stack is a map from byte offsets to aligned words. It is assumed to fit
on the host, separately from the cell allocation. The nesting proof is about
properly paired entries and returns with these permitted writes. The body
proof uses NativeControl for a single function, with its own assumptions.
These results do not link arbitrary call instructions to their definitions
or prove termination, foreign calls or an assembler.
-/

namespace Axiom.Native.Call

abbrev Tape := Int → Word

structure Site where
  top : Int
  parent : Word
  returnAddress : Word
  args : List Word
  nonempty : 1 ≤ args.length
  bounded : args.length ≤ 6

def Site.fp (s : Site) : Int := s.top - 16 * (s.args.length + 1 : Int)

/-- Every word at or above the boundary is unchanged. -/
def Above (boundary : Int) (before after : Tape) : Prop :=
  ∀ p, boundary ≤ p → after p = before p

def push : List Word → Int → Tape → Tape
  | [], _, m => m
  | x :: xs, top, m => push xs (top - 16) (written m (top - 16) x)

private theorem earlier (xs : List Word) (top : Int) (m : Tape) :
    Above top m (push xs top m) := by
  induction xs generalizing top m with
  | nil => exact fun _ _ => rfl
  | cons x xs ih =>
    intro p ge
    rw [push, ih _ _ p (by omega)]
    exact if_neg (by omega)

private theorem pushed (xs : List Word) (top : Int) (m : Tape) (i : Nat)
    (ok : i < xs.length) : push xs top m (top - 16 * (i + 1 : Int)) = xs[i] := by
  induction xs generalizing top m i with
  | nil => contradiction
  | cons x xs ih =>
    rw [push]
    cases i with
    | zero =>
      rw [earlier xs _ _ _ (by omega)]
      simp [written]
    | succ k =>
      rw [show top - 16 * ((k + 1 : Nat) + 1 : Int) =
        top - 16 - 16 * (k + 1 : Int) by omega, ih _ _ k (by simpa using ok)]
      rfl

def saved (s : Site) (m : Tape) : Tape :=
  written (written (push s.args s.top m) (s.fp + 8) s.returnAddress) s.fp s.parent

/-- Copy arguments into locals in the prologue. Each read uses the current
stack, so an incorrect earlier store could spoil a later argument. -/
def copyArgs (s : Site) (m : Tape) : Nat → Tape
  | 0 => m
  | n + 1 =>
    let prior := copyArgs s m n
    written prior (s.fp - 8 * (n + 1 : Int))
      (prior (s.fp + 16 * ((s.args.length : Int) - n)))

def openFrame (s : Site) (m : Tape) : Tape := copyArgs s (saved s m) s.args.length

private theorem copy_above (s : Site) (m : Tape) (n : Nat) :
    Above s.fp m (copyArgs s m n) := by
  intro p ge
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [copyArgs, written, if_neg (show p ≠ s.fp - 8 * (n + 1 : Int) by omega), ih]

/-- The callee reads the slot reached by the corresponding caller push,
in source order rather than top-of-stack order. -/
theorem incoming (s : Site) (m : Tape) (i : Fin s.args.length) :
    saved s m (s.fp + argumentByte i 0) = s.args[i.val] := by
  have pos : 16 ≤ argumentByte i 0 := by unfold argumentByte; omega
  rw [saved, written, if_neg (by omega), written, if_neg (by omega),
    show s.fp + argumentByte i 0 = s.top - 16 * (i.val + 1 : Int) by
      unfold Site.fp argumentByte; simp; omega]
  exact pushed s.args s.top m _ i.isLt

private theorem copied (s : Site) (m : Tape) (n : Nat) (limit : n ≤ s.args.length)
    (i : Nat) (ok : i < n) :
    copyArgs s (saved s m) n (s.fp - 8 * (i + 1 : Int)) = s.args[i]'(by omega) := by
  induction n with
  | zero => omega
  | succ n ih =>
    simp only [copyArgs, written]
    by_cases last : i = n
    · subst i
      rw [if_pos rfl, copy_above s _ n _ (by omega)]
      simpa [argumentByte] using incoming s m ⟨n, by omega⟩
    · rw [if_neg (by omega), ih (by omega) (by omega)]

theorem arguments_in_locals (s : Site) (m : Tape) (i : Fin s.args.length) :
    let slot : Fin 32 := ⟨i.val, by have := s.bounded; omega⟩
    openFrame s m (s.fp + localByte slot 0) = s.args[i.val] := by
  simp only [openFrame, localByte]
  rw [show s.fp + (-8 * (i.val + 1 : Int) + (↑(0 : Fin 8).val : Int)) =
    s.fp - 8 * (i.val + 1 : Int) by simp; omega]
  exact copied s m s.args.length (Nat.le_refl _) _ i.isLt

theorem prologue_preserves (s : Site) (m : Tape) :
    Above s.top m (openFrame s m) := by
  intro p ge
  have below : s.fp + 8 < s.top := by unfold Site.fp; omega
  rw [openFrame, copy_above s _ _ _ (by omega), saved, written, if_neg (by omega),
    written, if_neg (by omega), earlier _ _ _ _ ge]

theorem saved_control (s : Site) (m : Tape) :
    openFrame s m s.fp = s.parent ∧ openFrame s m (s.fp + 8) = s.returnAddress := by
  rw [openFrame, copy_above s _ _ _ (by omega), copy_above s _ _ _ (by omega)]
  simp [saved, written, show s.fp + 8 ≠ s.fp by omega]

/-- Return consumes the saved pair and the argument slots, then pushes a
single word. The stack position is relative to the original caller. -/
def resultAt (s : Site) : Int := s.fp + 16 + s.args.length * (16 : Int) - 16

theorem result_slot (s : Site) : resultAt s = s.top - 16 := by
  unfold resultAt Site.fp
  omega

/-- Values in a caller's active region are delimited by five counters.
Only words between the locals and the operand stack may be saved.
A missing pool or a retaining function can leave old frame words there. -/
def saveRegion (fp : Int) (m counters : Tape) : Tape :=
  fun p => if fp - 304 ≤ p ∧ p < fp - 256 then counters p else m p

theorem save_region_above (fp : Int) (m counters : Tape) :
    Above (fp - 256) m (saveRegion fp m counters) := by
  intro p h
  exact if_neg (by omega)

theorem saved_argument (s : Site) (m counters : Tape) (i : Fin s.args.length) :
    let slot : Fin 32 := ⟨i.val, by have := s.bounded; omega⟩
    saveRegion s.fp (openFrame s m) counters (s.fp + localByte slot 0) = s.args[i.val] := by
  intro slot
  rw [save_region_above _ _ _ _ (by unfold localByte; omega)]
  exact arguments_in_locals s m i

/-- A finite well-nested trace of stack writes in a function. The last
number counts the maximum extra depth. Each child call uses an available
set of operand slots and obtains its own frame. A trap does not return. -/
inductive Activity : Int → Tape → Word → Tape → Word → Nat → Prop where
  | done : Activity fp m budget m budget 0
  | localWrite (i : Fin 32) (v : Word)
      (next : Activity fp (written m (fp + localByte i 0) v) budget t left maxDepth) :
    Activity fp m budget t left maxDepth
  | pushWord (i : Fin 64) (v : Word)
      (next : Activity fp (written m (fp + operandByte i 0) v) budget t left maxDepth) :
    Activity fp m budget t left maxDepth
  | nested (child : Site) (pending : Nat) (result : Word) (counters : Tape)
      (room : pending + child.args.length ≤ 64)
      (whereAt : child.top = fp - 304 - 16 * pending)
      (admitCall : enter budget = some fresh)
      (body : Activity child.fp (saveRegion child.fp (openFrame child m) counters) fresh inside counter innerPeak)
      (next : Activity fp (written inside (resultAt child) result) (counter + 1)
        t left restPeak) :
    Activity fp m budget t left (max (innerPeak + 1) restPeak)

def remaining (used : Nat) := BitVec.ofNat 64 (512 - used)

private theorem accepted {used : Nat} {fresh : Word} (depth : used ≤ 512)
    (ok : enter (remaining used) = some fresh) :
    used < 512 ∧ fresh = remaining (used + 1) := by
  rw [remaining, call_limit used depth] at ok
  split at ok
  · next room => exact ⟨room, (Option.some.inj ok).symm⟩
  · contradiction

private theorem above_write {fp slot : Int} {m t : Tape} {v : Word}
    (below : slot < fp) (h : Above fp (written m slot v) t) : Above fp m t := by
  intro p ge
  rw [h p ge]
  exact if_neg (by omega)

/-- The induction includes siblings and recursively nested calls. A successful
child returns its exact budget, and its frame cannot clobber its parent. -/
theorem balanced {fp : Int} {m t : Tape} {budget left : Word} {peak : Nat}
    (body : Activity fp m budget t left peak) (used : Nat) (depth : used ≤ 512)
    (start : budget = remaining used) :
    Above fp m t ∧ left = budget ∧ used + peak ≤ 512 := by
  induction body generalizing used with
  | done => exact ⟨fun _ _ => rfl, rfl, depth⟩
  | localWrite i v next ih =>
    obtain ⟨above, restored, bound⟩ := ih used depth start
    exact ⟨above_write (by unfold localByte; omega) above, restored, bound⟩
  | pushWord i v next ih =>
    obtain ⟨above, restored, bound⟩ := ih used depth start
    exact ⟨above_write (by unfold operandByte; omega) above, restored, bound⟩
  | nested child pending result counters room whereAt admitCall body next ihChild ihNext =>
    have ok := admitCall
    rw [start] at ok
    obtain ⟨space, fresh⟩ := accepted depth ok
    obtain ⟨inside, counter, bound⟩ := ihChild (used + 1) space fresh
    have restore := return_restores _ _ admitCall
    rw [← counter] at restore
    obtain ⟨after, budget, peak⟩ := ihNext used depth (restore.trans start)
    refine ⟨?_, budget.trans restore, by omega⟩
    intro p ge
    have below : child.fp < child.top := by unfold Site.fp; omega
    rw [after p ge, written, result_slot, if_neg (by omega), inside p (by omega),
      save_region_above _ _ _ p (by omega), prologue_preserves child _ p (by omega)]

/-- Stack writes stay below the current frame even without a hypothesis
about how much of the recursion budget has already been spent. -/
theorem untouched {fp : Int} {m t : Tape} {budget left : Word} {peak : Nat}
    (body : Activity fp m budget t left peak) : Above fp m t := by
  induction body with
  | done => exact fun _ _ => rfl
  | localWrite i v next ih => exact above_write (by unfold localByte; omega) ih
  | pushWord i v next ih => exact above_write (by unfold operandByte; omega) ih
  | nested child pending result counters room whereAt admitCall body next ihChild ihNext =>
    intro p ge
    have below : child.fp < child.top := by unfold Site.fp; omega
    rw [ihNext p ge, written, result_slot, if_neg (by omega), ihChild p (by omega),
      save_region_above _ _ _ p (by omega), prologue_preserves child _ p (by omega)]

/-- Callee locals, all pending operands and the complete writes of nested
calls preserve all five snapshots. In particular this also holds when a
child takes all the remaining stack budget. -/
theorem region_preserved {fp : Int} {m t : Tape} {budget left : Word} {peak : Nat}
    (body : Activity fp m budget t left peak) (i : Fin 5) :
    t (fp + counterByte i 0) = m (fp + counterByte i 0) := by
  induction body with
  | done => rfl
  | localWrite j v next ih =>
    have := (counter_layout i 0 j 0 0 0).2.2.2.2
    rw [ih, written, if_neg (by omega)]
  | pushWord j v next ih =>
    have := (counter_layout i 0 0 j 0 0).2.2.2.1
    rw [ih, written, if_neg (by omega)]
  | nested child pending result counters room whereAt admitCall body next ihChild ihNext =>
    -- The child's own snapshot is distinct from the parent's.
    have h := (counter_layout i 0 0 0 0 0).1
    have below : child.fp < child.top := by unfold Site.fp; omega
    have upper := untouched body
    rw [ihNext, written, result_slot, if_neg (by omega), upper _ (by omega),
      save_region_above _ _ _ _ (by omega), prologue_preserves child _ _ (by omega)]

theorem restore_snapshot (fp : Int) (m counters t : Tape) (budget left : Word)
    (peak : Nat) (body : Activity fp (saveRegion fp m counters) budget t left peak)
    (i : Fin 5) : t (fp + counterByte i 0) = counters (fp + counterByte i 0) := by
  have h := counter_layout i 0 0 0 0 0
  rw [region_preserved body i, saveRegion, if_pos (by omega)]

/-- A function that enters and returns normally preserves both saved
words, the depth counter, and every live caller word. Its return value
takes the place of the first argument. -/
theorem function_boundary (s : Site) (m t : Tape) (used peak : Nat)
    (fresh left value : Word) (depth : used ≤ 512)
    (ok : enter (remaining used) = some fresh)
    (body : Activity s.fp (openFrame s m) fresh t left peak) :
    let returned := written t (resultAt s) value
    used + 1 + peak ≤ 512 ∧ left + 1 = remaining used ∧
    t s.fp = s.parent ∧ t (s.fp + 8) = s.returnAddress ∧
    returned (s.top - 16) = value ∧ Above s.top m returned := by
  obtain ⟨space, initial⟩ := accepted depth ok
  obtain ⟨above, count, bound⟩ := balanced body (used + 1) space initial
  obtain ⟨parent, ret⟩ := saved_control s m
  refine ⟨bound, count ▸ return_restores _ _ ok, (above _ (by omega)).trans parent,
    (above _ (by omega)).trans ret, ?_, ?_⟩
  · simp [result_slot, written]
  · intro p ge
    rw [written, result_slot, if_neg (by omega), above p (by unfold Site.fp; omega),
      prologue_preserves s m p ge]

/-- The pending operands and arguments fit in a single caller frame.
Both the child frame pointer and its result use 16-byte boundaries. -/
theorem nested_layout (s : Site) (fp : Int) (pending : Nat)
    (room : pending + s.args.length ≤ 64)
    (whereAt : s.top = fp - 304 - 16 * pending) (aligned : fp % 16 = 0) :
    fp - 1344 ≤ s.fp ∧ s.fp + 16 ≤ fp - 304 ∧ s.fp % 16 = 0 ∧
    resultAt s = fp - 304 - 16 * ((pending : Int) + 1) ∧
    fp - 1328 ≤ resultAt s ∧ resultAt s + 8 < fp - 304 := by
  have := s.nonempty
  rw [result_slot]
  unfold Site.fp
  omega

/-- Each function starts with its arguments in order. Uninitialized
slots are arbitrary. The body must be checked before they may be read. -/
def frameLocals (s : Site) (m : Tape) : Locals :=
  fun i => openFrame s m (s.fp + localByte i 0)

def inputs (s : Site) (scratch : Locals) : Locals :=
  fun i => if h : i.val < s.args.length then s.args[i.val] else scratch i

theorem arguments_exact (s : Site) (m : Tape) :
    frameLocals s m = inputs s (frameLocals s m) := by
  funext i
  rw [inputs]
  split
  · next inRange => exact arguments_in_locals s m ⟨i.val, inRange⟩
  · rfl

open Control in
/-- Connect the prologue to the ordinary statement compiler. For every
terminating derivation of a non-calling body, entry with the physical
arguments produces the same return value or trap and the same cell effects.
The separate nesting result concerns the stack discipline across calls. -/
theorem function_body (s : Site) (stack : Tape) (body : Statement)
    (target : Target) (base : Word) (fits : Fits base)
    (before : Memory) (after : Cells) (locals : Locals) (v : Option Word) (fuel : Nat)
    (exec : Executes body (inputs s (frameLocals s stack)) (view base before)
      (.stopped v) locals after fuel) :
    let vm : Machine := ⟨target, base, lower body 0⟩
    ∃ final, Preserves base before final ∧ view base final = after ∧
      ∀ extra, vm.drive (fuel + extra) (.atBlock 0, frameLocals s stack, before) =
        (.stopped v, locals, final) := by
  let vm : Machine := ⟨target, base, lower body 0⟩
  have all : Contains vm.program 0 (lower body 0) := by
    intro i b hit
    rw [Nat.zero_add]
    exact hit
  rw [← arguments_exact] at exec
  obtain ⟨final, keep, cells, exactRun⟩ := statements_exact fits exec all before rfl
  refine ⟨final, keep, cells, fun extra => ?_⟩
  rw [drive_add, exactRun]
  exact halted vm v locals final extra

/- The six arguments are distinguishable. A one-argument nested call
runs at depth 512 with one temporarily live operand in its parent. -/
section Examples

private def six : Site :=
  ⟨0, 11, 22, [10, 20, 30, 40, 50, 60], by decide, by decide⟩

example : frameLocals six (fun _ => 0) 0 = 10 := by rfl
example : frameLocals six (fun _ => 0) 5 = 60 := by rfl
example : enter (remaining 512) = none := by rfl

private def lastChild : Site :=
  ⟨six.fp - 304 - 16, 33, 44, [9], by decide, by decide⟩

example (m : Tape) :
    Activity six.fp m (remaining 511)
      (written (saveRegion lastChild.fp (openFrame lastChild m) (openFrame lastChild m))
        (resultAt lastChild) 42) (remaining 511) 1 := by
  exact .nested lastChild 1 42 (openFrame lastChild m) (by decide) rfl (fresh := 0) rfl
    (innerPeak := 0) (restPeak := 0) .done .done

end Examples

end Axiom.Native.Call
