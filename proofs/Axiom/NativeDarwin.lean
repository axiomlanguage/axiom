import Axiom.NativeMemory

/-!
# Machine bytes of the public Swift index predicates

The small instruction semantics below covers the complete bodies produced
by compiler/targets/instructions.ax. Unknown encodings, truncated bodies,
additional instructions and invalid return stacks are rejected. The ABI
projection observes the Boolean result, saved frame, return address and
caller stack. Other volatile registers and flags are unobservable.

Assume the Darwin ABI places the raw integer in X0 or RDI, a return
address in LR or on the stack, and reserves a private writable stack slot
for saving RBP. Code and return addresses are supplied by the loader.
CheckDarwin.lean supplies actual bytes by exported symbol.
-/

namespace Axiom.Native.Darwin
open Storage

abbrev CodeBytes := List Nat

inductive Op where
  | pushFrame | setFrame | popFrame
  | armCmp (n : Nat) | x86Cmp (n : Nat)
  | csetLO | setB
  | retLink | retStack
  deriving DecidableEq

def le (a b c d : Nat) := a + 256 * (b + 256 * (c + 256 * d))

/-- The entire 32-bit ARM comparison must be SUBS XZR,X0,#imm12,LSL #12.
The x86-64 REX.W compare against RDI sign extends its 32-bit operand. -/
def decode : Target → CodeBytes → Option (List Op)
  | .arm64, [a,b,c,d, 0xe0,0x27,0x9f,0x1a, 0xc0,0x03,0x5f,0xd6] =>
    let raw := le a b c d
    if raw / 4194304 = 0xf140001f / 4194304 ∧ raw % 1024 = 31 then
      some [.armCmp (raw / 1024 % 4096 * 4096), .csetLO, .retLink]
    else none
  | .x86_64, [0x55,0x48,0x89,0xe5, 0x48,0x81,0xff,a,b,c,d, 0x0f,0x92,0xc0,0x5d,0xc3] =>
    let imm := le a b c d
    let bound := if imm < 2^31 then imm else imm + 2^64 - 2^32
    some [.pushFrame, .setFrame, .x86Cmp bound, .setB, .popFrame, .retStack]
  | _, _ => none

structure Context where
  frame : Word
  privateSP : Word
  returnPC : Word
  stack : List Word

structure State where
  frame : Word
  stack : List Word
  carry : Bool := false
  result : Bool := false

structure Returned where
  value : Bool
  pc : Word
  frame : Word
  stack : List Word

def publish (s : State) (pc : Word) : Returned :=
  ⟨s.result, pc, s.frame, s.stack⟩

def run (ctx : Context) (arg : Word) : List Op → State → Option Returned
  | .pushFrame :: tail, s => run ctx arg tail { s with stack := s.frame :: s.stack }
  | .setFrame :: tail, s => run ctx arg tail { s with frame := ctx.privateSP }
  | .armCmp n :: tail, s => run ctx arg tail { s with carry := decide (n ≤ arg.toNat) }
  | .x86Cmp n :: tail, s => run ctx arg tail { s with carry := decide (arg.toNat < n) }
  | .csetLO :: tail, s => run ctx arg tail { s with result := !s.carry }
  | .setB :: tail, s => run ctx arg tail { s with result := s.carry }
  | .popFrame :: tail, s => match s.stack with
    | x :: xs => run ctx arg tail { s with stack := xs, frame := x }
    | [] => none
  | [.retLink], s => some (publish s ctx.returnPC)
  | [.retStack], s => match s.stack with
    | pc :: xs => some (publish {s with stack := xs} pc)
    | [] => none
  | _, _ => none

def execute (cpu : Target) (code : CodeBytes) (ctx : Context) (arg : Word) :=
  let stack := match cpu with
    | .arm64 => ctx.stack
    | .x86_64 => ctx.returnPC :: ctx.stack
  (decode cpu code).bind fun ops => run ctx arg ops { frame := ctx.frame, stack := stack }

def intended (cpu : Target) (n : Nat) : List Op :=
  match cpu with
  | .arm64 => [.armCmp n, .csetLO, .retLink]
  | .x86_64 => [.pushFrame, .setFrame, .x86Cmp n, .setB, .popFrame, .retStack]

def returned (ctx : Context) (ok : Bool) : Returned :=
  ⟨ok, ctx.returnPC, ctx.frame, ctx.stack⟩

/-- For every argument and caller, the carry flags of the two machines
produce the same unsigned result and the private slot is released. -/
theorem machine (cpu : Target) (code : CodeBytes) (n : Nat)
    (h : decode cpu code = some (intended cpu n)) (ctx : Context) (i : Word) :
    execute cpu code ctx i = some (returned ctx (decide (i.toNat < n))) := by
  unfold execute
  rw [h]
  cases cpu <;> simp [intended, run, publish, returned]
  by_cases lt : i.toNat < n
  · simp [lt, Nat.not_le.mpr lt]
  · simp [lt, Nat.le_of_not_gt lt]

/-- Source predicate of compiler/targets/domains.ax. -/
def containsIndex (s : Layout) (i : Word) : Bool :=
  decide (0 ≤ i.toInt ∧ i.toInt < words s)

theorem source_to_bytes (cpu : Target) (s : Layout) (code : CodeBytes)
    (h : decode cpu code = some (intended cpu (words s))) (ctx : Context) (i : Word) :
    execute cpu code ctx i = some (returned ctx (containsIndex s i)) := by
  rw [machine cpu code _ h]
  simp [containsIndex, Storage.unsigned_guard]

/-- Connect the Boolean returned by the machine to the pre-existing
address theorem. Every byte of an accepted cell lies in the region. -/
theorem safe_index (cpu : Target) (s : Layout) (code : CodeBytes)
    (h : decode cpu code = some (intended cpu (words s))) (ctx : Context) (i base : Word)
    (fits : Storage.Fits s base)
    (accepted : execute cpu code ctx i = some (returned ctx true)) :
    ∃ a, Storage.address s cpu base i = some a ∧
      ∀ b : Fin 8, base.toNat ≤ a.toNat + b.val ∧
        a.toNat + b.val < base.toNat + bytes s ∧ a.toNat + b.val < 2 ^ 64 := by
  rw [source_to_bytes cpu s code h] at accepted
  have ok : 0 ≤ i.toInt ∧ i.toInt < words s := by
    simpa [returned, containsIndex] using accepted
  have eq := Storage.address_exact s cpu base i fits
  rw [Storage.subscript, dif_pos ok] at eq
  cases index : Storage.address s cpu base i with
  | none => simp [index] at eq
  | some a => exact ⟨a, rfl, Storage.in_allocation s cpu base i a fits index⟩

theorem rejected_index (cpu : Target) (s : Layout) (code : CodeBytes)
    (h : decode cpu code = some (intended cpu (words s))) (ctx : Context) (i base : Word)
    (fits : Storage.Fits s base)
    (rejected : execute cpu code ctx i = some (returned ctx false)) :
    Storage.address s cpu base i = none := by
  rw [source_to_bytes cpu s code h] at rejected
  have bad : ¬ (0 ≤ i.toInt ∧ i.toInt < words s) := by
    simpa [returned, containsIndex] using rejected
  have eq := Storage.address_exact s cpu base i fits
  simpa [Storage.subscript, bad] using eq

private theorem unpackWord {a b c d : Nat} (ha : a < 256) (hb : b < 256)
    (hc : c < 256) (hd : d < 256) :
    let n := le a b c d
    n % 256 = a ∧ n / 256 % 256 = b ∧ n / 65536 % 256 = c ∧ n / 16777216 % 256 = d := by
  unfold le
  dsimp
  omega

private def reconstruct (cpu : Target) (n : Nat) : CodeBytes :=
  let raw := match cpu with
    | .arm64 => 0xf140001f + (n / 4096) * 1024
    | .x86_64 => n % 2^32
  let a := raw % 256
  let b := raw / 256 % 256
  let c := raw / 65536 % 256
  let d := raw / 16777216 % 256
  match cpu with
  | .arm64 => [a,b,c,d, 0xe0,0x27,0x9f,0x1a, 0xc0,0x03,0x5f,0xd6]
  | .x86_64 => [0x55,0x48,0x89,0xe5, 0x48,0x81,0xff,a,b,c,d, 0x0f,0x92,0xc0,0x5d,0xc3]

private theorem recover {cpu : Target} {code : CodeBytes} {n : Nat}
    (bytes : ∀ x ∈ code, x < 256) (ok : decode cpu code = some (intended cpu n)) :
    code = reconstruct cpu n := by
  cases cpu
  · unfold decode at ok
    split at ok <;> try contradiction
    · rename_i a b c d same
      dsimp only at ok
      split at ok <;> simp [intended] at ok
      rename_i fields
      have eq : 0xf140001f + n / 4096 * 1024 = le a b c d := by omega
      have parts := unpackWord (a:=a) (b:=b) (c:=c) (d:=d)
        (bytes a (by simp)) (bytes b (by simp)) (bytes c (by simp)) (bytes d (by simp))
      simp [reconstruct, eq, parts.1, parts.2.1, parts.2.2.1, parts.2.2.2]
  · unfold decode at ok
    split at ok <;> try contradiction
    · rename_i a b c d same
      simp [intended] at ok
      have ha := bytes a (by simp)
      have hb := bytes b (by simp)
      have hc := bytes c (by simp)
      have hd := bytes d (by simp)
      have le32 : le a b c d < 2^32 := by unfold le; omega
      have eq : n % 2^32 = le a b c d := by split at ok <;> omega
      have parts := unpackWord ha hb hc hd
      simp [reconstruct, eq, parts.1, parts.2.1, parts.2.2.1, parts.2.2.2]

/-- For the supported instruction forms, no distinct byte sequence
can be accepted for the same CPU and extent, even if every comparison
artifact was altered in exactly the same way. -/
theorem unique_bytes (cpu : Target) (x y : CodeBytes) (n : Nat)
    (bx : ∀ v ∈ x, v < 256) (by' : ∀ v ∈ y, v < 256)
    (hx : decode cpu x = some (intended cpu n))
    (hy : decode cpu y = some (intended cpu n)) : x = y :=
  (recover bx hx).trans (recover by' hy).symm

end Axiom.Native.Darwin
