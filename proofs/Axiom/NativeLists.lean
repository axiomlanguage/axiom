import Axiom.NativeStack

/-!
# A local list cannot select another local

`compiler/lists.ax` keeps a list in a contiguous group of fixed locals.
The compiler emits a chain of equality tests instead of an unchecked
address calculation. We start after binding has reserved the slots, with
the elements in evaluation order. We assume references are lexical and
cannot escape the frame. The parser, the emitter text, the order of
computing the initializer expressions, and execution of the loop body
are outside this model.
-/

namespace Axiom.Native

structure LocalList where
  first : Fin 32
  size : Nat
  room : first.val + size ≤ 32

/-- Start at index k, with n equality tests left. None is the trap after
the last miss. Every success selects a compile-time slot number. -/
def selectSlot (first : Nat) (i : Word) : Nat → Nat → Option Nat
  | _, 0 => none
  | k, n + 1 =>
    if i = BitVec.ofNat 64 k then some (first + k)
    else selectSlot first i (k + 1) n

private theorem scan_exact (first : Nat) (i : Word) (k n : Nat) (bound : k + n ≤ 32) :
    selectSlot first i k n =
      if k ≤ i.toInt ∧ i.toInt < k + (n : Int)
      then some (first + i.toInt.toNat)
      else none := by
  induction n generalizing k with
  | zero =>
    rw [selectSlot, if_neg (by omega)]
  | succ n ih =>
    have exactWord : (BitVec.ofNat 64 k).toInt = (k : Int) := by
      rw [← BitVec.ofInt_natCast]
      exact BitVec.toInt_ofInt_eq_self (by decide) (by omega) (by omega)
    rw [selectSlot, ih (k+1) (by omega)]
    simp only [← BitVec.toInt_inj, exactWord]
    split
    · next eq => rw [if_pos (by omega), eq, Int.toNat_natCast]
    · split <;> split <;> first | rfl | omega

/-- A dynamic index, even a negative word or one at the end, yields a
slot exactly when it names a member of the list. -/
theorem list_selection (xs : LocalList) (i : Word) :
    selectSlot xs.first.val i 0 xs.size =
      if 0 ≤ i.toInt ∧ i.toInt < xs.size
      then some (xs.first.val + i.toInt.toNat)
      else none := by
  have := xs.room
  simpa using scan_exact xs.first.val i 0 xs.size (by omega)

theorem list_confined (xs : LocalList) (i : Word) (slot : Nat)
    (hit : selectSlot xs.first.val i 0 xs.size = some slot) :
    xs.first.val ≤ slot ∧ slot < xs.first.val + xs.size ∧ slot < 32 := by
  rw [list_selection] at hit
  have := xs.room
  split at hit
  · rw [← Option.some.inj hit]
    omega
  · contradiction

/-- The end state of binding all elements to the designated slots. -/
def install (xs : LocalList) (items : Fin xs.size → Word) (locals : Locals) : Locals :=
  fun slot =>
    if h : xs.first.val ≤ slot.val ∧ slot.val < xs.first.val + xs.size then
      items ⟨slot.val - xs.first.val, by omega⟩
    else locals slot

theorem list_local (xs : LocalList) (items : Fin xs.size → Word) (locals : Locals)
    (slot : Fin 32) (outside : slot.val < xs.first.val ∨ xs.first.val + xs.size ≤ slot.val) :
    install xs items locals slot = locals slot := by
  rw [install, dif_neg (by omega)]

/-- The loop compares an increasing counter with the list length
before entering. The slot chosen at every visited index yields exactly
the original element, even if other elements have the same value. -/
theorem list_visit (xs : LocalList) (items : Fin xs.size → Word) (locals : Locals)
    (index : Fin xs.size) :
    ∃ slot : Fin 32,
      selectSlot xs.first.val (BitVec.ofNat 64 index.val) 0 xs.size = some slot.val ∧
      install xs items locals slot = items index := by
  have := xs.room
  refine ⟨⟨xs.first.val + index.val, by omega⟩, ?_, ?_⟩
  · have exactWord : (BitVec.ofNat 64 index.val).toInt = (index.val : Int) := by
      rw [← BitVec.ofInt_natCast]
      exact BitVec.toInt_ofInt_eq_self (by decide) (by omega) (by omega)
    rw [list_selection, exactWord, if_pos (by omega), Int.toNat_natCast]
  · rw [install, dif_pos (by simp only; omega)]
    congr 1
    apply Fin.ext
    simp

/-- The signed test and increment in the loop both stay exact for every
possible list length, including the empty list. -/
theorem list_step (target : Target) (xs : LocalList) (i : Nat) (bound : i ≤ xs.size) :
    let current := BitVec.ofNat 64 i
    (operate target .lt current (BitVec.ofNat 64 xs.size)).map BitVec.toInt =
      some (if i < xs.size then 1 else 0) ∧
    (i < xs.size → (operate target .add current 1#64).map BitVec.toInt = some (i + 1 : Int)) := by
  have := xs.room
  have exactWord (n : Nat) (fits : n ≤ xs.size) :
      (BitVec.ofNat 64 n).toInt = (n : Int) := by
    rw [← BitVec.ofInt_natCast]
    exact BitVec.toInt_ofInt_eq_self (by decide) (by omega) (by omega)
  simp only [operation_exact, exactWord i bound, exactWord xs.size (Nat.le_refl _),
    BitVec.toInt_one (w := 64) (by decide), math, Int.ofNat_lt, checked]
  exact ⟨trivial, fun _ => if_neg (by omega)⟩

end Axiom.Native
