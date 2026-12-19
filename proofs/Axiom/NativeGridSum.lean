import Axiom.NativeGallery
import Axiom.NativeRustSlots

/-!
# Modular addition in the linked compiler

The two summands are reduced before entering gridPlus. The third
argument holds a positive signed modulus. This reuses the addition
law for the gallery and the stack semantics of NativeRustSlots.
-/
namespace Axiom.Native.GridSum
open RustSlots RustSlots.Op

def code : List Op :=
  [enterTriple, arg, argThree, argTwo, Op.sub, Op.ge, ifZero 7,
   arg, argThree, argTwo, Op.sub, Op.sub, ret, jumpNext,
   arg, argTwo, Op.add, ret, endFn]

set_option maxRecDepth 4096 in
theorem decision (a b m : Int) (x : Gallery.reduced a m) (y : Gallery.reduced b m)
    (bound : m < 2^63) : runWith a b m 19 code [] = .returned (Gallery.add a b m) := by
  unfold Gallery.reduced at *
  have distance : signed (m-b) := by unfold signed; omega
  by_cases high : a ≥ m-b
  · have safe : signed (a - (m-b)) := by unfold signed; omega
    simp [runWith, code, distance, safe, high, Gallery.add]
  · have safe : signed (a+b) := by unfold signed; omega
    simp [runWith, code, distance, safe, high, Gallery.add]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : Bytes) (a b m : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then
    some (runWith a.toInt b.toInt m.toInt 19 code [])
  else none

theorem machine (cpu : Target) (l : Link) (image : Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (a b m : Word)
    (x : Gallery.reduced a.toInt m.toInt) (y : Gallery.reduced b.toInt m.toInt) :
    evaluate cpu l image a b m = some (.returned (Gallery.add a.toInt b.toInt m.toInt)) := by
  have bound : m.toInt < 2^63 := m.toInt_lt
  simp [evaluate, valid, same, decision _ _ _ x y bound]

theorem changed (cpu : Target) (l : Link) (image : Bytes)
    (bad : image ≠ bytes cpu l) (a b m : Word) : evaluate cpu l image a b m = none := by
  simp [evaluate, bad]

end Axiom.Native.GridSum
