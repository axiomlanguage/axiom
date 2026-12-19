import Axiom.NativeLinux

/-! Direct transfers in the Linux compiler images. A site is the start
of the operation, not necessarily the address of its displacement. -/
namespace Axiom.Native.Linux

inductive Transfer where
  | zero | jump | call
  deriving BEq, Repr

def rel32 (site field : Nat) : Int :=
  (site : Int) + 4 + signed (2^31) field

def imm26 (site word : Nat) : Int :=
  (site : Int) + 4 * signed (2^25) ((word % 2^26 : Nat) : Int)

theorem rel32_exact (p field : Nat) (bound : field < 2^32) :
    encode (2^31) (rel32 p field - p - 4) = field := by
  unfold rel32 signed encode
  split <;> omega

theorem imm26_exact (p field opcode : Nat) (bound : field < 2^26) :
    encode (2^27) (imm26 p (opcode * 2^26 + field) - p) / 4 = field := by
  have bits : (opcode * 2^26 + field) % 2^26 = field := by
    rw [Nat.mul_comm opcode, Nat.mul_add_mod, Nat.mod_eq_of_lt bound]
  unfold imm26
  rw [bits]
  unfold signed encode
  split <;> omega

theorem rel32_unique (p a b : Nat) (ha : a < 2^32) (hb : b < 2^32)
    (same : rel32 p a = rel32 p b) : a = b := by
  have ea := rel32_exact p a ha
  have eb := rel32_exact p b hb
  rw [same, eb] at ea
  omega

theorem imm26_unique (p op a b : Nat) (ha : a < 2^26) (hb : b < 2^26)
    (same : imm26 p (op * 2^26 + a) = imm26 p (op * 2^26 + b)) : a = b := by
  have ea := imm26_exact p a op ha
  have eb := imm26_exact p b op hb
  rw [same, eb] at ea
  omega

def little (data : ByteArray) (p width : Nat) : Option Nat := do
  guard (p + width ≤ data.size)
  let mut n := 0
  for i in [:width] do n := 256 * n + data[p + width - 1 - i]!.toNat
  return n

-- Check the entire conditional prefix, including the pop. On ARM
-- CBNZ skips the following B when the popped word is nonzero.
def decodeTransfer (data : ByteArray) (arm : Bool) (kind : Transfer) (pc : Nat) :
    Option Int := do
  if arm then
    guard (pc % 4 == 0)
    if kind == .zero then
      guard ((← little data pc 4) == 0xf84107e0)
      guard ((← little data (pc + 4) 4) == 0xb5000040)
    let p := if kind == .zero then pc + 8 else pc
    let word ← little data p 4
    guard (word / 2^26 == (if kind == .call then 37 else 5))
    return imm26 p word
  let op := if kind == .zero then [0x48,0x8b,4,0x24,0x48,0x83,0xc4,16,0x48,0x85,0xc0,15,0x84]
    else if kind == .call then [0xe8] else [0xe9]
  let mut p := pc
  for byte in op do
    guard ((← little data p 1) == byte)
    p := p + 1
  return rel32 p (← little data p 4)

end Axiom.Native.Linux
