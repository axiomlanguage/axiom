import Axiom.NativeCalls
import Axiom.NativeFlow
import Axiom.NativeLifetime

/-!
# Allocation scopes on loop edges

The type checker supplies the types of stores. A write below the loop's
local boundary must carry a scalar. A return from the function bypasses
the reset. The heap model permits writes to older grids and Storage.
The independent trace check below checks scope boundaries and jumps.
It does not recover binding types from the untyped instruction stream.
-/

namespace Axiom.Native.LoopRegions

open Lifetime

structure Write where
  slot : Nat
  type : Lifetime.Result
  value : Value

abbrev Locals := Nat → Value

def keep (outer : Nat) (w : Write) : Bool :=
  decide (outer ≤ w.slot) || reclaim w.type

def assign (env : Locals) (w : Write) : Locals :=
  fun i => if w.slot = i then w.value else env i

/-- Only slots declared before the loop are read after a reset. -/
theorem survives (outer : Nat) (m : Mark) (env : Locals) (writes : List Write)
    (before : ∀ i, i < outer → Live m (env i))
    (typed : ∀ w ∈ writes, compatible w.type w.value)
    (accepted : writes.all (keep outer) = true) :
    ∀ i, i < outer → Live m (writes.foldl assign env i) := by
  induction writes generalizing env with
  | nil => exact before
  | cons w rest ih =>
    rw [List.all_cons, Bool.and_eq_true] at accepted
    obtain ⟨head, tail⟩ := accepted
    refine ih (assign env w) ?_ (fun v h => typed v (List.mem_cons_of_mem _ h)) tail
    intro i hi
    unfold assign
    split
    · next same =>
      have scalar : reclaim w.type = true := by
        simpa [keep, same, Nat.not_le.mpr hi] using head
      have legal := typed w (by simp)
      cases h : w.value with
      | scalar => trivial
      | _ =>
        rw [h] at legal
        have bad := Lifetime.retained (r := w.type) legal
        simp [scalar] at bad
    · exact before i hi

/-- Every still reachable subvalue has the same observation it had
at the end of the iteration. Scalar writes and effects survive. -/
theorem reset {entry last : Heap} (safe : Lifetime.Safe entry) (body : Run entry last)
    (outer : Nat) (env : Locals) (writes : List Write)
    (before : ∀ i, i < outer → Live entry.mark (env i))
    (typed : ∀ w ∈ writes, compatible w.type w.value)
    (accepted : writes.all (keep outer) = true) :
    let out := restore entry.mark last
    Run entry out ∧ Lifetime.Safe out ∧ out.mark = entry.mark ∧ out.cells = last.cells ∧
    out.pixels = last.pixels ∧
    ∀ i, i < outer → ∀ v, Reach last (writes.foldl assign env i) v →
      Reach out (writes.foldl assign env i) v ∧ Live out.mark v ∧
      inspect out v = inspect last v := by
  have growth := (run_safe safe body).2
  have run : Run entry (restore entry.mark last) :=
    Run.call (r := ⟨301, 0, 0, 0⟩) (result := .scalar 0) .idle body trivial trivial
  refine ⟨run, (restored safe growth).1, rfl, rfl, rfl, ?_⟩
  intro i hi v path
  have live := survives outer _ env writes before typed accepted i hi
  have saved := rollback safe growth live path
  exact ⟨saved.1, saved.2.1, saved.2.2.1⟩

/-- The native save area is below every older mark. Operands start
below this one. The parallel Wasm slots start above the label selector. -/
theorem layout (fp : Int) (aligned : fp % 16 = 0) (depth peak : Nat)
    (active : 1 ≤ depth ∧ depth ≤ peak ∧ peak ≤ 48) (word : Fin 5) :
    let top := fp - 304 - 48 * (depth : Int)
    let slot := 96 + 5 * depth + word.val + 1
    top % 16 = 0 ∧ fp - 2608 ≤ top ∧ top + 48 ≤ fp - 304 ∧
    top + 48 = fp - 304 - 48 * ((depth : Int) - 1) ∧
    102 ≤ slot ∧ slot < 102 + 5 * peak ∧ slot < 342 := by
  dsimp
  omega

/-- A child and its result stay below even the newest mark. Applying
the ordinary call layout at the shifted operand base does not move the
parent frame or its locals. -/
theorem child (s : Call.Site) (fp : Int) (depth pending : Nat)
    (limit : depth ≤ 48) (aligned : fp % 16 = 0)
    (room : pending + s.args.length ≤ 64)
    (top : s.top = fp - 304 - 48 * depth - 16 * pending) :
    fp - 3648 ≤ s.fp ∧ s.fp + 16 ≤ fp - 304 - 48 * depth ∧
    s.fp % 16 = 0 ∧ Call.resultAt s + 8 < fp - 304 - 48 * depth := by
  have h := Call.nested_layout s (fp - 48 * depth) pending room (by omega) (by omega)
  omega

/-- The low six bits of the label scan hold the peak depth. -/
theorem locals (labels peak arity : Nat) (bounded : peak ≤ 48)
    (args : 1 ≤ arity ∧ arity ≤ 6) :
    (labels * 64 + peak) / 64 = labels ∧ (labels * 64 + peak) % 64 = peak ∧
    arity + (102 + 5 * peak - arity) = 102 + 5 * peak := by omega

theorem owner (a b x y : Nat) (xid : x < 8192) (yid : y < 8192) :
    x + 8192 * a = y + 8192 * b ↔ a = b ∧ x = y := by omega

theorem link (parent tag : Nat) (address : parent < 1552000)
    (header : 2 ≤ tag ∧ tag ≤ 34) :
    let packed := parent * 64 + tag
    packed < 2^63 ∧ packed % 64 = tag ∧ packed / 64 = parent := by
  dsimp
  omega

/-- Each point records the full stack of open header IDs and local
counts. Both labels belong to the loop. Only fallthrough can push a
mark before the first label or pop one after the second. -/
abbrev Stack := List (Nat × Nat)

def opening (r : Flow.Row) := r.op == 4 && 1 < r.b
def closing (r : Flow.Row) := r.op == 4 && r.b == 1

def scopes (p : Flow.Program) : Array Stack := Id.run do
  let mut stack : Stack := []
  let mut points := Array.emptyWithCapacity p.code.size
  for r in p.code do
    if opening r then stack := (r.a, r.b - 2) :: stack
    points := points.push stack
    if closing r then stack := stack.drop 1
  return points

def before (r : Flow.Row) (s : Stack) := if opening r then s.drop 1 else s
def after (r : Flow.Row) (s : Stack) := if closing r then s.drop 1 else s

def boundary (r : Flow.Row) (s : Stack) : Bool :=
  if r.op == 11 || r.op == 12 then s.isEmpty
  else if r.op != 4 || r.b == 0 then true
  else match s with
    | [] => false
    | (id, slots) :: _ =>
      slots ≤ 32 && r.depth == 0 && r.mask < 2^slots &&
        (if opening r then r.a == id && r.b == 2 + slots else r.a == id + 1)

def valid (p : Flow.Program) (points : Array Stack) : Bool :=
  points.size == p.code.size && (List.range p.code.size).all fun i =>
    (p.code[i]?).any fun r =>
      let s := points[i]?.getD []
      s.length ≤ 48 && boundary r s &&
      (if r.op == 3 || r.op == 5 then points[Flow.label p r.a]? == some s else true) &&
      (match p.code[i+1]? with
       | none => (after r s).isEmpty
       | some t => after r s == before t (points[i+1]?.getD []))

def accepts (p : Flow.Program) := valid p (scopes p)

variable {p : Flow.Program} {i : Nat} {r : Flow.Row} {points : Array Stack}

theorem checked (ok : valid p points = true) (hit : p.code[i]? = some r) :
    let s := points[i]?.getD []
    s.length ≤ 48 ∧ boundary r s = true ∧
    (Flow.Jumps r → points[Flow.label p r.a]? = some s) ∧
    ∀ t, p.code[i+1]? = some t → after r s = before t (points[i+1]?.getD []) := by
  have atPoint := List.all_eq_true.mp (Bool.and_eq_true _ _ |>.mp ok).2 i
    (List.mem_range.mpr (Array.getElem?_eq_some_iff.mp hit).1)
  rw [hit] at atPoint
  simp only [Option.any_some, Bool.and_eq_true, decide_eq_true_eq] at atPoint
  refine ⟨atPoint.1.1.1, atPoint.1.1.2, ?_, ?_⟩
  · intro branch
    have b := atPoint.1.2
    rcases branch with h | h <;> simpa [h] using b
  · intro t h
    simpa [h] using atPoint.2

end Axiom.Native.LoopRegions
