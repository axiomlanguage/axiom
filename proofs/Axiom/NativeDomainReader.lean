import Axiom.NativeExpressionOrder
import Axiom.NativeLift

/-!
# Domain operators in compiler/domain-reader.ax

Assume the normalized token stream and the calling convention of
NativeRustSlots. Parentheses delimit independent runs of operators.
An explicit frame limit also applies to the markers themselves.
The arithmetic lemmas assume exact conversion to a common scale.
Only the rank function is compared with both linked images.
-/

namespace Axiom.Native.DomainReader
open ExpressionOrder

def rank (op : Int) : Nat :=
  if op = 124 then 1 else if op = 38 ∨ op = 92 then 2 else 0

theorem level (op : Int) : rank op ≤ 2 := by
  unfold rank
  split
  · decide
  · split <;> decide

/-- Before the next operand, no more than two pending operators can
remain above the most recent opening parenthesis. -/
theorem push (op : Int) (binary : 0 < rank op) {pending : List Nat}
    (ok : Ordered 2 pending) :
    Ordered 2 (shift (rank op) pending) ∧ (shift (rank op) pending).length ≤ 2 := by
  have next : Ordered 2 (shift (rank op) pending) :=
    .next binary (level op) (discharge ok _)
  exact ⟨next, space next⟩

/-- The open-low case has no mathematical lower bound. The last
aligned point may itself be below the machine minimum. The guard
at valueAlignLast is exact even in that case. -/
theorem open_low (hi step : Int) (positive : 0 < step) (limit : step < 2^63)
    (top : hi < 2^63) :
    let gap := (hi % step - 0 % step) % step
    let last := hi - gap
    gap < 2^63 ∧ (-(2^63-1) + gap ≤ hi ↔ -(2^63-1) ≤ last ∧ last < 2^63) ∧
    last % step = 0 ∧ last ≤ hi ∧
    ∀ x : Int, x % step = 0 → x ≤ hi → x ≤ last := by
  have hz : step ≠ 0 := by omega
  have nonneg := Int.emod_nonneg hi hz
  have lt := Int.emod_lt_of_pos hi positive
  simp only [Int.zero_emod, Int.sub_zero, Int.emod_emod]
  refine ⟨by omega, ⟨by omega, by omega⟩, by simp, by omega, ?_⟩
  intro x hx hxhi
  have same : x % step = 0 % step := by simpa using hx
  simpa [Numeric.aligned] using (Numeric.last_reachable positive same).mpr hxhi

open RustSlots RustSlots.Op

def code : List RustSlots.Op :=
  [enter, arg, lit 124, RustSlots.Op.eq, ifZero 3, lit 1, ret, jumpNext,
   arg, lit 38, RustSlots.Op.eq, dup, lit 0, RustSlots.Op.eq, ifZero 4, popTop, arg, lit 92, RustSlots.Op.eq,
   ifZero 3, lit 2, ret, jumpNext, lit 0, ret, endFn]

set_option maxRecDepth 8192 in
theorem decision (op : Int) : run op 26 code [] = .returned (rank op) := by
  by_cases u : op = 124
  · subst op; decide
  by_cases i : op = 38
  · subst op; decide
  by_cases d : op = 92
  · subst op; decide
  simp [run, runWith, code, rank, u, i, d]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (op : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (run op.toInt 26 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (op : Word) :
    evaluate cpu l image op = some (.returned (rank op.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (op : Word) : evaluate cpu l image op = none := by
  simp [evaluate, bad]

end Axiom.Native.DomainReader
