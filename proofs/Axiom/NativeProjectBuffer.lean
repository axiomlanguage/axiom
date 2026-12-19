import Axiom.NativeView

/-!
# Retaining the workspace index during executable compilation

The project starts with a validated structural snapshot at cell one.
The same in-place pack and backwards relocation as `viewProgram` apply.
This phase clears the unused region only up to 1940000, preserving the
higher workspace tables. The proofs concern the buffer operations and
instruction writes. The caller populates metadata and selects executable
mode separately. File contents and name positions come from the loader.
-/

namespace Axiom.Native.ProjectBuffer

open View

def snapshot (m : Memory) (len : Nat) : Memory :=
  let n := count len
  let packed := compress m 1 len n
  let high := erase packed (1552000 + n) (1940000 - (1552000 + n))
  erase (move high n) 1 1551999

/-- Below the cut, the packed source and cleared compiler scratch agree
with the ordinary conversion model. The cut also covers all move sources,
which all end below the first destination slot. -/
theorem below (m : Memory) (len k : Nat) (limit : len ≤ 1939996) (lo : k < 1940000) :
    snapshot m len k = buffer m 1 len k := by
  have fits : 1552000 + count len ≤ 1940000 := by unfold count; omega
  rw [snapshot, buffer, erased, erased, relocated, relocated]
  have same (i : Nat) (inside : i < 1940000) :
      erase (compress m 1 len (count len)) (1552000 + count len) (1940000 - (1552000 + count len)) i =
      erase (compress m 1 len (count len)) (1552000 + count len) (2048576 - (1552000 + count len)) i := by
    rw [erased, erased]
    split <;> split <;> first | rfl | omega
  rw [same k lo, same (k - 1551999) (by omega)]

theorem above (m : Memory) (len k : Nat) (limit : len ≤ 1939996) (hi : 1940000 ≤ k) :
    snapshot m len k = m k := by
  have fits : 1552000 + count len ≤ 1940000 := by unfold count; omega
  rw [snapshot, erased, if_neg (by omega), relocated, if_neg (by omega),
    erased, if_neg (by omega)]
  exact outside m 1 len (count len) k (by omega)

/-- Every original byte, including an import spelling, survives.
Only its location changes. All later virtual bytes through the second
executable sentinel at capacity are zero. -/
theorem readback (m : Memory) (len p : Nat) (limit : len ≤ 1939996)
    (position : 1 ≤ p ∧ p ≤ 1939998) :
    Packed.sourceByte (snapshot m len) (p + 1023) =
    some (if p ≤ len then (Tokens.bytes m p).toNat else 0) := by
  let i := p - 1
  have shift : p + 1023 = 1024 + i := by unfold i; omega
  have inside : i ≤ 1939997 := by unfold i; omega
  have orig := (program m 1 len i (by decide) (by omega) limit inside).1
  have same : snapshot m len (sourceCell (1024 + i)) =
      setup (buffer m 1 len) len (sourceCell (1024 + i)) := by
    obtain ⟨first, last, _⟩ := Packed.access_bounds (1024 + i) (by omega)
    rw [below _ _ _ limit (by omega), setup]
    simp only [written, if_neg (show sourceCell (1024 + i) ≠ 25 by omega),
      if_neg (show sourceCell (1024 + i) ≠ 19 by omega),
      if_neg (show sourceCell (1024 + i) ≠ 2 by omega),
      if_neg (show sourceCell (1024 + i) ≠ 3 by omega)]
  rw [shift, show p = 1 + i by unfold i; omega]
  simp only [show 1 + i ≤ len ↔ i < len by omega]
  rw [← orig]
  simp only [Packed.sourceByte, if_neg (show ¬1024 + i < 1024 by omega), same]

/-- A spelling of length n still selects exactly the same sequence
at its shifted offset. This also covers UTF-8 byte sequences. -/
theorem spelling (m : Memory) (len first n : Nat) (limit : len ≤ 1939996)
    (range : 1 ≤ first ∧ first + n ≤ len + 1) :
    List.ofFn (fun i : Fin n => Packed.sourceByte (snapshot m len) (first + 1023 + i.val)) =
    List.ofFn (fun i : Fin n => some (Tokens.bytes m (first + i.val)).toNat) := by
  apply congrArg List.ofFn
  funext i
  rw [show first + 1023 + i.val = first + i.val + 1023 by omega,
    readback _ _ _ limit (by omega), if_pos (by omega)]

/-- Structural lookahead has three cells. At the maximum source length
only the first two virtual sentinels fit the executable reader. -/
theorem sentinels (m : Memory) (len : Nat) (limit : len ≤ 1939996) :
    len + 3 < 1940000 ∧
    Packed.sourceByte (snapshot m len) (len + 1024) = some 0 ∧
    Packed.sourceByte (snapshot m len) (len + 1025) = some 0 ∧
    (len = 1939996 → Packed.sourceByte (snapshot m len) (len + 1026) = none) := by
  refine ⟨by omega, ?_, ?_, ?_⟩
  · rw [show len + 1024 = len + 1 + 1023 by omega, readback _ _ _ limit (by omega),
      if_neg (by omega)]
  · rw [show len + 1025 = len + 2 + 1023 by omega, readback _ _ _ limit (by omega),
      if_neg (by omega)]
  · intro full
    rw [Packed.sourceByte, if_neg (by omega), if_pos (by omega)]

/-- One instruction is exactly three cells. In every mode a cursor at
1552000 can mark the end but cannot start another instruction. -/
theorem instruction_guard (n : Nat) (field : Fin 3) :
    let pc := 400000 + 3 * n
    (pc ≤ 1551997 ↔ n < 384000) ∧
    (pc ≤ 1551997 → 400000 ≤ pc + field.val ∧ pc + field.val < 1552000 ∧
      pc + 3 ≤ 1552000 ∧ pc + 3 < 2^63) := by omega

abbrev Instruction := Fin 3 → Word

def write (m : Memory) (pc : Nat) (v : Instruction) : Memory :=
  if pc < 400000 ∨ 1551997 < pc then m
  else written (written (written m pc (v 0)) (pc + 1) (v 1)) (pc + 2) (v 2)

theorem instruction_fields (m : Memory) (pc : Nat) (v : Instruction) (ok : 400000 ≤ pc ∧ pc ≤ 1551997)
    (field : Fin 3) : write m pc v (pc + field.val) = v field := by
  have all : field = 0 ∨ field = 1 ∨ field = 2 := by omega
  rcases all with rfl | rfl | rfl <;> simp [write, Nat.not_lt.mpr ok.1, Nat.not_lt.mpr ok.2, written]

/-- On overflow the model stops with the accepted prefix still in
memory. Diagnostic effects and bookkeeping are outside this code region. -/
def emit (m : Memory) (pc : Nat) : List Instruction → Memory
  | [] => m
  | v :: rest => if pc < 400000 ∨ 1551997 < pc then m else emit (write m pc v) (pc + 3) rest

theorem separate (m : Memory) (pc k : Nat) (instructions : List Instruction)
    (away : k < pc ∨ 1552000 ≤ k) :
    emit m pc instructions k = m k := by
  induction instructions generalizing m pc with
  | nil => rfl
  | cons v rest ih =>
    rw [emit]
    split
    · rfl
    · rw [ih _ _ (by omega), write, if_neg (by omega)]
      simp only [written, if_neg (show k ≠ pc + 2 by omega),
        if_neg (show k ≠ pc + 1 by omega), if_neg (show k ≠ pc by omega)]

/-- Finish packProgram's metadata writes, then install the entry
owner at cell 90 as projectCommand does before invoking the parser. -/
def beginProject (m : Memory) (len : Nat) :=
  written (setup (snapshot m len) len) 90 1985200#64

theorem ready (m : Memory) (len i : Nat) (limit : len ≤ 1939996)
    (position : 1024 ≤ i ∧ i ≤ 1941021) :
    let ready := beginProject m len
    ready 90 = 1985200#64 ∧ (ready 25).toNat = 1024 + len ∧
    Packed.sourceByte ready i = Packed.sourceByte (snapshot m len) i := by
  obtain ⟨first, _, _⟩ := Packed.access_bounds i position
  simp only [beginProject, setup, written, ↓reduceIte, Packed.sourceByte,
    if_neg (show ¬i < 1024 by omega), if_neg (show ¬1941021 < i by omega),
    if_neg (show sourceCell i ≠ 90 by omega), if_neg (show sourceCell i ≠ 25 by omega),
    if_neg (show sourceCell i ≠ 19 by omega), if_neg (show sourceCell i ≠ 2 by omega),
    if_neg (show sourceCell i ≠ 3 by omega)]
  simp
  omega

theorem retained (m : Memory) (len k : Nat) (instructions : List Instruction)
    (limit : len ≤ 1939996) (table : 1940000 ≤ k) :
    emit (beginProject m len) 400000 instructions k = m k := by
  rw [separate _ _ _ _ (Or.inr (by omega : 1552000 ≤ k))]
  simp only [beginProject, setup, written, if_neg (show k ≠ 90 by omega),
    if_neg (show k ≠ 25 by omega), if_neg (show k ≠ 19 by omega),
    if_neg (show k ≠ 2 by omega), if_neg (show k ≠ 3 by omega), above m len k limit table]

/-- The entire instruction prefix, including an overflow rejection,
leaves both the packed input and its two sentinel bytes untouched. -/
theorem packed_during_emit (m : Memory) (pc p : Nat) (ops : List Instruction)
    (lo : 400000 ≤ pc) (hi : p ≤ 1941021) :
    Packed.sourceByte (emit m pc ops) p = Packed.sourceByte m p := by
  unfold Packed.sourceByte
  by_cases vocab : p < 1024
  · rw [if_pos vocab, if_pos vocab, separate _ _ _ _ (Or.inl (by omega))]
  have outside := (Packed.access_bounds p ⟨by omega, hi⟩).1
  rw [if_neg vocab, if_neg vocab, separate _ _ _ _ (Or.inr outside)]

end Axiom.Native.ProjectBuffer
