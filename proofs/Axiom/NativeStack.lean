import Axiom.NativeCompiler

/-!
# Stack limits and frame layout

`compiler/instructions.ax` checks the net change in operand count. A
binary operation consumes two operands but its net change is only −1.
For the code produced by `compile` in NativeCompiler, checking net change
suffices, because expression structure supplies both operands. This would
be false for arbitrary instruction lists.

`compiler/contracts.ax`, `arm.ax`, `x86.ax` and `emit.ax` use 32 local
slots, 16-byte operand slots and a depth counter. The layout claims here
concern frame-relative byte offsets with a valid incoming stack. They do
not establish that a host has enough stack, that local bindings were
initialized, or that all control-flow paths respect calling conventions.
-/

namespace Axiom.Native

/-- Additional slots needed, including the left operand kept while
evaluating the right. -/
def peak : Expr → Nat
  | .atom _ => 1
  | .read _ index => peak index
  | .pair _ left right => max (peak left) (1 + peak right)

theorem peak_positive (e : Expr) : 0 < peak e := by
  induction e with
  | atom => exact Nat.zero_lt_succ 0
  | read _ _ ih => exact ih
  | pair => simp only [peak]; omega

/-- Net change check in `adjust`, for the instructions of this fragment.
Precondition at the entry is a count between zero and 64. -/
def count : Code → Nat → Option Nat
  | [], n => some n
  | .push _ :: tail, n => if n < 64 then count tail (n + 1) else none
  | .fetch _ :: tail, n => if n ≤ 64 then count tail n else none
  | .combine _ :: tail, n => if 1 ≤ n ∧ n ≤ 65 then count tail (n - 1) else none

/-- The actual requirement on every operand access. -/
def Safe : Code → Nat → Prop
  | [], n => n ≤ 64
  | .push _ :: tail, n => n < 64 ∧ Safe tail (n + 1)
  | .fetch _ :: tail, n => 1 ≤ n ∧ n ≤ 64 ∧ Safe tail n
  | .combine _ :: tail, n => 2 ≤ n ∧ n ≤ 64 ∧ Safe tail (n - 1)

theorem count_exact (e : Expr) (tail : Code) (n : Nat) :
    count (compile e tail) n =
      if n + peak e ≤ 64 then count tail (n + 1) else none := by
  induction e generalizing n tail with
  | atom a =>
    rw [compile, count, peak]
    split <;> split <;> first | rfl | omega
  | read r index ih =>
    rw [compile, ih, count, peak]
    have := peak_positive index
    split
    · exact if_pos (by omega)
    · rfl
  | pair f left right ihl ihr =>
    rw [compile, ihl, ihr, count, peak, Nat.add_sub_cancel]
    have := peak_positive right
    repeat' first | rfl | split | omega

theorem safety_exact (e : Expr) (tail : Code) (n : Nat) :
    Safe (compile e tail) n ↔ n + peak e ≤ 64 ∧ Safe tail (n + 1) := by
  induction e generalizing n tail with
  | atom a =>
    rw [compile, Safe, peak]
    exact and_congr_left_iff.mpr (fun _ => by omega)
  | read r index ih =>
    rw [compile, ih, Safe, peak]
    have := peak_positive index
    constructor
    · rintro ⟨fit, _, _, safe⟩
      exact ⟨fit, safe⟩
    · rintro ⟨fit, safe⟩
      exact ⟨fit, by omega, by omega, safe⟩
  | pair f left right ihl ihr =>
    rw [compile, ihl, ihr, Safe, peak, Nat.add_sub_cancel]
    have := peak_positive right
    constructor
    · rintro ⟨_, _, _, _, safe⟩
      exact ⟨by omega, safe⟩
    · rintro ⟨_, safe⟩
      exact ⟨by omega, by omega, by omega, by omega, safe⟩

/-- Every accepted expression has its operands at every step and leaves
one extra slot in use. -/
theorem checked_stack (e : Expr) (n final : Nat)
    (ok : count (compile e []) n = some final) :
    Safe (compile e []) n ∧ final = n + 1 := by
  rw [count_exact, count] at ok
  have := peak_positive e
  rw [safety_exact, Safe]
  split at ok
  · next fits => exact ⟨⟨fits, by omega⟩, (Option.some.inj ok).symm⟩
  · contradiction

/-- Stack locations relative to the current frame pointer. The first 16
nonnegative offsets are saved control state. -/
def localByte (slot : Fin 32) (byte : Fin 8) : Int :=
  -8 * (slot.val + 1 : Int) + byte.val

def operandByte (slot : Fin 64) (byte : Fin 8) : Int :=
  -304 - 16 * (slot.val + 1 : Int) + byte.val

def argumentByte {arity : Nat} (slot : Fin arity) (byte : Fin 8) : Int :=
  16 * ((arity : Int) - slot.val) + byte.val

/-- Locals and operand writes cannot touch each other, frame control
state, or the caller's incoming argument slots. -/
theorem frame_layout (l : Fin 32) (s : Fin 64) (b c : Fin 8)
    {arity : Nat} (a : Fin arity) (d : Fin 8) :
    -1328 ≤ operandByte s b ∧ operandByte s b < -304 ∧
    -256 ≤ localByte l c ∧ localByte l c < 0 ∧
    16 ≤ argumentByte a d ∧ argumentByte a d < 16 * ((arity : Int) + 1) := by
  unfold operandByte localByte argumentByte
  omega

theorem local_bytes_disjoint (l k : Fin 32) (b c : Fin 8)
    (same : localByte l b = localByte k c) : l = k ∧ b = c := by
  unfold localByte at same
  constructor <;> apply Fin.ext <;> omega

theorem operand_bytes_disjoint (s t : Fin 64) (b c : Fin 8)
    (same : operandByte s b = operandByte t c) : s = t ∧ b = c := by
  unfold operandByte at same
  constructor <;> apply Fin.ext <;> omega

/-- Five saved allocation counters, leaving the second word for padding.
Both architectures use the same offsets. -/
def counterByte (slot : Fin 5) (byte : Fin 8) : Int :=
  -304 + 8 * ((slot.val : Int) + if slot.val = 0 then 0 else 1) + byte.val

theorem counter_layout (i : Fin 5) (b : Fin 8) (l : Fin 32) (s : Fin 64) (a c : Fin 8) :
    -304 ≤ counterByte i b ∧ counterByte i b < -256 ∧
    (counterByte i b < -296 ∨ -288 ≤ counterByte i b) ∧
    operandByte s a < counterByte i b ∧ counterByte i b < localByte l c := by
  unfold operandByte counterByte localByte
  split <;> omega

theorem counter_bytes_disjoint (s t : Fin 5) (b c : Fin 8)
    (same : counterByte s b = counterByte t c) : s = t ∧ b = c := by
  unfold counterByte at same
  split at same <;> split at same <;> constructor <;> apply Fin.ext <;> omega

theorem counter_positions :
    (List.finRange 5).map (fun i => counterByte i 0) =
      [-304, -288, -280, -272, -264] := by decide

/-- On entry the saved register is decremented. The sign flag detects
when the budget of 512 frames has just been exhausted. -/
def enter (counter : Word) : Option Word :=
  let left := counter - 1#64
  if left.msb then none else some left

theorem call_limit (used : Nat) (bounded : used ≤ 512) :
    enter (BitVec.ofNat 64 (512 - used)) =
      if used < 512 then some (BitVec.ofNat 64 (512 - (used + 1))) else none := by
  simp only [enter, BitVec.msb_eq_toNat, BitVec.toNat_sub, BitVec.toNat_ofNat,
    decide_eq_true_eq]
  split <;> split
  · omega
  · rfl
  · rw [Option.some.injEq, ← BitVec.toNat_inj, BitVec.toNat_sub, BitVec.toNat_ofNat,
      BitVec.toNat_ofNat]
    simp only [BitVec.toNat_ofNat]
    omega
  · omega

theorem return_restores (before after : Word) (ok : enter before = some after) :
    after + 1#64 = before := by
  unfold enter at ok
  simp only at ok
  split at ok
  · contradiction
  · rw [← Option.some.inj ok, BitVec.sub_add_cancel]

end Axiom.Native
