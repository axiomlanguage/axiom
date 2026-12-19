import Axiom.NativeReport
import Axiom.NativeRustSlots

/-!
# Original source positions across operator rewrites

A column represents one output byte. Its contribution is the original
slice consumed there. For a two-byte operator the second slice can be
empty. The scanner must supply this partition in source order.
-/

namespace Axiom.Native.Origin
open RustSlots RustSlots.Op

def charge (c : Int) : Nat :=
  if c ≥ 240 then 2 else if c < 128 ∨ c ≥ 192 then 1 else 0

theorem byte_weight (b : UInt8) : charge (↑b.toNat) = Report.weight b := by
  unfold charge Report.weight
  split <;> split <;> split <;> first | omega | split <;> omega

def code : List Op :=
  [enter, arg, lit 240, Op.ge, ifZero 3, lit 2, ret, jumpNext,
   arg, lit 128, Op.lt, dup, lit 0, Op.eq, ifZero 4, popTop, arg, lit 192, Op.ge,
   ifZero 3, lit 1, ret, jumpNext, lit 0, ret, endFn]

set_option maxRecDepth 8192 in
theorem decision (c : Int) : run c 26 code [] = .returned (charge c) := by
  by_cases top : c ≥ 240
  · simp [run, runWith, code, charge, top]
  by_cases ascii : c < 128
  · simp [run, runWith, code, charge, top, ascii]
  by_cases lead : c ≥ 192 <;> simp [run, runWith, code, charge, top, ascii, lead]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (c : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (run c.toInt 26 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (c : Word) :
    evaluate cpu l image c = some (.returned (charge c.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (c : Word) : evaluate cpu l image c = none := by
  simp [evaluate, bad]

/-- A width tag sits above the byte and the guarded descriptor. Even a
pointer to the final spill cell leaves headroom in a signed machine word. -/
def cell (byte token tag : Nat) : Word :=
  BitVec.ofNat 64 (byte + 256 * token + 512000000000 * tag)

theorem fields (b t k : Nat) (byte : b < 256) (token : t < 2000000000)
    (tag : k ≤ 4194305 + 1939996) :
    (cell b t k).toNat < 2^63 ∧ (cell b t k).toNat % 256 = b ∧
    ((cell b t k).toNat / 256) % 2000000000 = t ∧
    (cell b t k).toNat / 512000000000 = k := by
  simp only [cell, BitVec.toNat_ofNat, Nat.mod_eq_of_lt
    (show b + 256 * t + 512000000000 * k < 2^64 by omega)]
  omega

def pair (b u : Nat) := b * 2000000 + u

def widthTag (b u ptr : Nat) :=
  if b < 2048 then 1 + b * 2048 + u else 4194305 + ptr

def unpack (tag : Nat) (memory : Nat → Nat) :=
  if tag ≤ 4194304 then pair ((tag - 1) / 2048) ((tag - 1) % 2048)
  else memory (tag - 4194305)

theorem read_width (b u ptr : Nat) (memory : Nat → Nat)
    (units : u ≤ b) (address : ptr ≤ 1939996)
    (spill : 2048 ≤ b → memory ptr = pair b u) :
    0 < widthTag b u ptr ∧ widthTag b u ptr ≤ 4194305 + 1939996 ∧
    unpack (widthTag b u ptr) memory = pair b u := by
  unfold widthTag unpack
  split
  · rw [if_pos (by omega)]
    unfold pair
    omega
  · rw [if_neg (by omega), show 4194305 + ptr - 4194305 = ptr by omega, spill (by omega)]
    omega

def spills (xs : List Report.Bytes) := (xs.filter (fun x => x.length ≥ 2048)).length

theorem spill_count (xs : List Report.Bytes) : 2048 * spills xs ≤ xs.flatten.length := by
  induction xs with
  | nil => decide
  | cons x xs ih =>
    simp only [spills, List.filter_cons, List.flatten_cons, List.length_append] at *
    split
    · rename_i h
      have large : x.length ≥ 2048 := of_decide_eq_true h
      rw [List.length_cons]
      omega
    · omega

/-- Copy the completed scratch before filling the extra cells. Their
exclusive end cannot pass the already validated end of scratch. -/
theorem spill_space (first : Nat) (xs : List Report.Bytes)
    (limit : first + xs.flatten.length + 3 + xs.length ≤ 1939997) :
    first + xs.length + 3 + spills xs ≤ 1939997 := by
  have := spill_count xs
  omega

def total (xs : List Report.Bytes) :=
  (xs.map (fun chunk => pair chunk.length (Report.deltaUnits chunk))).sum

theorem partition (xs : List Report.Bytes) :
    total xs = pair xs.flatten.length (Report.deltaUnits xs.flatten) := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    simp only [total, List.map_cons, List.sum_cons, List.flatten_cons, List.length_append,
      Report.append] at *
    rw [ih]
    unfold pair
    omega

/-- The checkpoint can be inside a scalar. Only the requested boundary
must be complete. Both original offsets are recovered by one scan. -/
theorem checkpoint (before tail : List Report.Bytes) (original : List Char)
    (ordered : (before ++ tail).flatten = Report.encode original)
    (limit : (Report.encode original).length ≤ 1939996) :
    let n := total before + total tail
    n < 2^63 ∧ n / 2000000 = (Report.encode original).length ∧
    n % 2000000 = Report.utf16 original := by
  have h : total before + total tail = total (before ++ tail) := by
    simp [total, List.sum_append]
  rw [h, partition, ordered, (Report.encoding original).1]
  have := (Report.encoding original).2
  unfold pair
  omega

end Axiom.Native.Origin
