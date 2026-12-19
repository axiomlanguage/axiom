import Axiom.NativeRustSlots

/-!
# Expression order in the compiler and editor

Input operands are already delimited. An integer level is on the
pending stack exactly while its right side is being read. The bound
assumes ranks 1 to 5 and correct token classification. The linked
certificate separately checks skipRight for a Boolean second argument
under the instruction and calling assumptions of NativeRustSlots.
-/

namespace Axiom.Native.ExpressionOrder

/-- A shift first discharges every operator with equal or greater
binding strength. The most recent pending operator is at the head. -/
def shift (rank : Nat) (pending : List Nat) :=
  rank :: pending.dropWhile (fun top => decide (rank ≤ top))

inductive Ordered : Nat → List Nat → Prop
  | empty (n : Nat) : Ordered n []
  | next {n r rest} : 0 < r → r ≤ n → Ordered (r - 1) rest → Ordered n (r :: rest)

theorem discharge {stack : List Nat} {n : Nat} (ok : Ordered n stack) (r : Nat) :
    Ordered (r - 1) (stack.dropWhile (fun top => decide (r ≤ top))) := by
  induction ok with
  | empty => exact .empty _
  | @next n top rest pos _ tail ih =>
    by_cases h : r ≤ top
    · simpa [h] using ih
    · simpa [h] using (Ordered.next (n := r-1) (r := top) pos (by omega) tail)

theorem ordered (r : Nat) (valid : 1 ≤ r ∧ r ≤ 5) {stack : List Nat} (ok : Ordered 5 stack) :
    Ordered 5 (shift r stack) := .next valid.1 valid.2 (discharge ok r)

theorem space {stack : List Nat} {n : Nat} (ok : Ordered n stack) : stack.length ≤ n := by
  induction ok <;> simp only [List.length_cons, List.length_nil] <;> omega

/-- Apply a truncating remainder, as in C++ and TypeScript, then
correct a negative result without negating a signed divisor. -/
def corrected (a b : Int) : Int :=
  let r := a.tmod b
  if r < 0 then (if b < 0 then r - b else r + b) else r

theorem correction (a b : Int) (nz : b ≠ 0) : corrected a b = a % b := by
  have := Int.emod_nonneg a nz
  have := Int.emod_lt a nz
  unfold corrected
  rw [Int.tmod_eq_emod]
  simp only
  split <;> split <;> try omega
  all_goals split <;> omega

theorem result_bound (a b : Int) (nz : b ≠ 0) (lo : -(2^63) ≤ b) (hi : b < 2^63) :
    0 ≤ corrected a b ∧ corrected a b < 2^63 := by
  rw [correction a b nz]
  have := Int.emod_lt a nz
  exact ⟨Int.emod_nonneg a nz, by omega⟩

open RustSlots RustSlots.Op

def short (op : Int) (left : Bool) := (op == 317 && left) || (op == 316 && !left)

theorem demand (op : Int) (left : Bool) (logical : op = 316 ∨ op = 317) :
    short op left = true ↔
    ∀ right : Bool, (if op = 316 then left && right else left || right) = left := by
  rcases logical with rfl | rfl <;> cases left <;> decide

def code : List Op :=
  [enterPair, arg, lit 317, Op.eq, dup, ifZero 2, popTop, argTwo,
   dup, lit 0, Op.eq, ifZero 10, popTop, arg, lit 316, Op.eq, dup,
   ifZero 4, popTop, argTwo, lit 0, Op.eq, ret, endFn]

def bit (b : Bool) : Int := if b then 1 else 0

set_option maxRecDepth 4096 in
theorem decision (op : Int) (left : Bool) :
    runWith op (bit left) 0 24 code [] = .returned (bit (short op left)) := by
  by_cases o : op = 317
  · subst op; cases left <;> decide
  by_cases a : op = 316
  · subst op; cases left <;> decide
  cases left <;> simp [runWith, code, bit, short, o, a]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (op : Word)
    (left : Bool) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (runWith op.toInt (bit left) 0 24 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (op : Word) (left : Bool) :
    evaluate cpu l image op left = some (.returned (bit (short op.toInt left))) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (op : Word) (left : Bool) :
    evaluate cpu l image op left = none := by simp [evaluate, bad]

end Axiom.Native.ExpressionOrder
