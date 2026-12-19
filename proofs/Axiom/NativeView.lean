import Axiom.NativeTokens
import Axiom.NativePacked

/-!
# In-place transition from structural source to executable source

`compiler/view.ax` packs groups of at most five low bytes into a
consumed prefix, clears higher cells, relocates those packed words
backwards and clears private scratch. The data source and destination
may overlap in the first pass. The model reads the buffer as it stands
at each iteration. It uses the packed source reader of `scan.ax` once
the caller selects executable mode. It excludes dispatch, validation of
the source language and the generation of the assembly itself.
-/

namespace Axiom.Native.View

def count (len : Nat) := (len + 4) / 5
def width (len k : Nat) := min 5 (len - k * 5)

theorem capacity (first stop : Nat) (input : 1 ≤ first ∧ first ≤ stop ∧ stop ≤ 1939997) :
    (stop - first ≤ 1939996 ↔ 1024 + (stop - first) + 1 ≤ 1941021) ∧
    (stop - first ≤ 1939996 → 1552000 + count (stop - first) ≤ 1940000 ∧
      1024 + stop - first = 1024 + (stop - first) ∧ 1024 + stop < 2^63) := by
  unfold count
  omega

/-- Address of each actual byte read, compressed word and relocated word.
The former two positions can coincide only in the first group, whose
bytes have already been read when the store occurs. -/
theorem positions (first len k i : Nat) (start : 1 ≤ first)
    (input : first + len ≤ 1939997) (limit : len ≤ 1939996)
    (group : k < count len) (lane : i < width len k) :
    let p := first + 5 * k + i
    k + 1 ≤ p ∧ p < first + len ∧ p ≤ 1939996 ∧ k + 1 ≤ count len ∧
    k + 1 < 1552000 + k ∧ 1552000 + k < 1940000 ∧ 1552000 + k - 1551999 = k + 1 := by
  unfold width at lane
  unfold count at *
  omega

def digits (m : Memory) (first k i : Nat) : Fin 256 :=
  ⟨(Tokens.bytes m (first + 5 * k + i)).toNat, (Tokens.byte_exact _).2.1⟩

def word (m : Memory) (first len k : Nat) : Word :=
  BitVec.ofNat 64 (pack (digits m first k) (width len k))

theorem group_word (m : Memory) (first len k : Nat) :
    (word m first len k).toNat = pack (digits m first k) (width len k) ∧
    (word m first len k).toNat < 2^40 ∧ 256^(width len k) ≤ 2^40 := by
  have size : width len k ≤ 5 := Nat.min_le_left _ _
  have fits := (packed_source (digits m first k) (width len k) 1024 size).1
  have scale := Nat.pow_le_pow_right (by decide : 0 < 256) size
  rw [word, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  exact ⟨rfl, fits, scale⟩

def compress (m : Memory) (first len : Nat) : Nat → Memory
  | 0 => m
  | n + 1 =>
    let old := compress m first len n
    written old (n + 1) (word old first len n)

theorem outside (m : Memory) (first len n i : Nat) (away : i = 0 ∨ n < i) :
    compress m first len n i = m i := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [compress, written, if_neg (show i ≠ n + 1 by omega)]
    exact ih (by omega)

/-- The write at n+1 sees the same bytes as in the original source. -/
theorem compressed (m : Memory) (first len n k : Nat) (start : 1 ≤ first) (live : k < n) :
    compress m first len n (k + 1) = word m first len k := by
  induction n with
  | zero => omega
  | succ n ih =>
    by_cases same : k = n
    · subst k
      have stable : digits (compress m first len n) first n = digits m first n := by
        funext i
        apply Fin.ext
        simp only [digits, Tokens.bytes, outside m first len n (first + 5 * n + i) (by omega)]
      simp only [compress, written, ↓reduceIte, word, stable]
    · simp only [compress, written, if_neg (show k + 1 ≠ n + 1 by omega)]
      exact ih (by omega)

/-- Descending clears over a half-open cell interval. -/
def erase (m : Memory) (first : Nat) : Nat → Memory
  | 0 => m
  | n + 1 => erase (written m (first + n) 0#64) first n

theorem erased (m : Memory) (first n i : Nat) :
    erase m first n i = if first ≤ i ∧ i < first + n then 0#64 else m i := by
  induction n generalizing m with
  | zero => rw [erase, if_neg (by omega)]
  | succ n ih =>
    rw [erase, ih, written]
    split <;> split <;> first | rfl | omega | split <;> first | rfl | omega

/-- Destinations are [1552000,1552000+n), sources are [1,n+1). -/
def move (m : Memory) : Nat → Memory
  | 0 => m
  | n + 1 => move (written m (1552000 + n) (m (n + 1))) n

theorem relocated (m : Memory) (n i : Nat) :
    move m n i = if 1552000 ≤ i ∧ i < 1552000 + n then m (i - 1551999) else m i := by
  induction n generalizing m with
  | zero => rw [move, if_neg (by omega)]
  | succ n ih =>
    rw [move, ih]
    by_cases last : i = 1552000 + n
    · rw [if_neg (by omega), if_pos (by omega), written, if_pos last,
        show i - 1551999 = n + 1 by omega]
    · by_cases live : 1552000 ≤ i ∧ i < 1552000 + n
      · rw [if_pos live, if_pos (by omega), written, if_neg (by omega)]
      · rw [if_neg live, if_neg (by omega), written, if_neg last]

def buffer (m : Memory) (first len : Nat) : Memory :=
  let n := count len
  let packed := compress m first len n
  let high := erase packed (1552000 + n) (2048576 - (1552000 + n))
  erase (move high n) 1 1551999

theorem layout (m : Memory) (first len k : Nat) (start : 1 ≤ first)
    (limit : len ≤ 1939996) (bound : k < 2048576) :
    buffer m first len k =
    if k = 0 then m 0 else
    if 1552000 ≤ k ∧ k < 1552000 + count len then word m first len (k - 1552000) else 0#64 := by
  have fits : 1552000 + count len ≤ 1940000 := by unfold count; omega
  rw [buffer, erased, relocated]
  by_cases zero : k = 0
  · subst k
    rw [if_neg (by omega), if_neg (by omega), erased, if_neg (by omega),
      outside _ _ _ _ _ (by omega), if_pos rfl]
  rw [if_neg zero]
  by_cases live : 1552000 ≤ k ∧ k < 1552000 + count len
  · rw [if_neg (by omega), if_pos live, if_pos live, erased, if_neg (by omega)]
    rw [show k - 1551999 = k - 1552000 + 1 by omega]
    exact compressed _ _ _ _ _ start (by omega)
  · rw [if_neg live, if_neg live]
    split
    · rfl
    · rw [erased, if_pos (by omega)]

def setup (m : Memory) (len : Nat) : Memory :=
  written (written (written (written m 19 1#64) 2 1024#64) 3 1024#64)
    25 (BitVec.ofNat 64 (1024 + len))

theorem metadata (m : Memory) (first len k : Nat) (start : 1 ≤ first)
    (limit : len ≤ 1939996) (field : 1 ≤ k ∧ k < 1024) :
    let out := setup (buffer m first len) len
    (out k).toNat = if k = 19 then 1 else if k = 2 ∨ k = 3 then 1024
      else if k = 25 then 1024 + len else 0 := by
  simp only [setup, written, layout m first len k start limit (by omega),
    if_neg (show k ≠ 0 by omega), if_neg (show ¬(1552000 ≤ k ∧ k < 1552000 + count len) by omega)]
  by_cases header : k = 19 ∨ k = 2 ∨ k = 3 ∨ k = 25
  · rcases header with rfl | rfl | rfl | rfl <;> simp <;> omega
  · simp [show k ≠ 19 by omega, show k ≠ 2 by omega, show k ≠ 3 by omega,
      show k ≠ 25 by omega]

/-- Every scanner read in the packed region recovers the original
low byte, or zero beyond the source. This includes both final sentinels
at maximum input size, and unused lanes of the last partial group. -/
theorem program (m : Memory) (first len i : Nat) (start : 1 ≤ first)
    (input : first + len ≤ 1939997) (limit : len ≤ 1939996) (inside : i ≤ 1939997) :
    let out := setup (buffer m first len) len
    Packed.sourceByte out (1024 + i) =
      some (if i < len then (Tokens.bytes m (first + i)).toNat else 0) ∧
    (i < len → first + i ≤ 1939996) := by
  refine ⟨?_, by omega⟩
  have pos : sourceCell (1024 + i) = 1552000 + i / 5 := by unfold sourceCell; omega
  simp only [Packed.sourceByte, if_neg (show ¬1024 + i < 1024 by omega),
    if_neg (show ¬1941021 < 1024 + i by omega), pos, setup, written,
    if_neg (show 1552000 + i / 5 ≠ 25 by omega), if_neg (show 1552000 + i / 5 ≠ 19 by omega),
    if_neg (show 1552000 + i / 5 ≠ 2 by omega), if_neg (show 1552000 + i / 5 ≠ 3 by omega),
    layout m first len (1552000 + i / 5) start limit (by omega), if_neg (show 1552000 + i / 5 ≠ 0 by omega)]
  by_cases group : i / 5 < count len
  · rw [if_pos (by omega), show 1552000 + i / 5 - 1552000 = i / 5 by omega,
      (group_word m first len (i / 5)).1,
      (packed_source _ (width len (i / 5)) _ (Nat.min_le_left _ _)).2]
    simp only [digits, width]
    have same : first + 5 * (i / 5) + (1024 + i - 1024) % 5 = first + i := by omega
    rw [same]
    split <;> split <;> first | rfl | omega
  · unfold count at group
    rw [if_neg (by unfold count; omega), if_neg (by omega)]
    simp

end Axiom.Native.View
