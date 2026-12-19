import Axiom.NativeMemory

/-!
# A declaration slot in the running compiler

Translation validation for the small rsSlot function in rust-plan.ax.
The observed instruction triples and the bytes must both agree with
the same program. The Intel and ARM instruction templates below give
a partial machine semantics at the boundaries of stack operations.

Assume the Axiom calling convention, one available frame, aligned
private stack space for the frame and three temporaries, accessible
list, grid and text counters and valid return addresses. A return releases the private
frame. Rejection stops at the call to fail. The template semantics and
the loader's symbol table are trusted. NativeBodyReader reuses the
same machine for the opening predicate and NativeExpressionOrder uses
a two-argument frame for the short-circuit decision. NativeGridSum
uses the third argument for the modulus. A returning call consumes one
argument and uses a separately checked callee and an additional frame.
-/
namespace Axiom.Native.RustSlots

inductive Op where
  | enter | enterPair | enterTriple | arg | argTwo | argThree | lit (n : Nat) | dup | popTop
  | lt | eq | ge | gt | ifZero (skip : Nat)
  | callFailure | callOne | ret | jumpNext | mul | add | sub | endFn
  deriving DecidableEq, Repr

open Op

-- The first skip bypasses the second comparison. The second skips
-- over the entire diagnostic block, including its dead final jump.
def program : List Op :=
  [enter, arg, lit 301, lt, dup, lit 0, eq, ifZero 4,
   popTop, arg, lit 8192, ge, ifZero 4, lit 49, callFailure, ret, jumpNext,
   lit 1110000, lit 8, arg, mul, add, ret, endFn]

inductive Outcome where
  | returned (first : Int)
  | diagnostic (reason : Int)
  | trap
  deriving Repr, DecidableEq

open Outcome

def signed (x : Int) : Prop := -(2^63) ≤ x ∧ x < 2^63
instance (x : Int) : Decidable (signed x) := by unfold signed; infer_instance

-- The stack head is the last value pushed. All comparisons use signed
-- operands. Overflow tests for multiply, add and subtract are explicit.
def runWith (id second third : Int) (fuel : Nat) (ops : List Op) (s : List Int)
    (invoke : Int → Outcome := fun _ => trap) : Outcome :=
  match fuel, ops with
  | _, [] | 0, _ => trap
  | fuel + 1, op :: rest =>
    if s.length > 3 then trap else
    let next := fun stack => runWith id second third fuel rest stack invoke
    match op, s with
    | enterTriple, [] | enterPair, [] | enter, [] => next []
    -- A branch to the following instruction preserves the stack.
    | jumpNext, _ => next s
    | argThree, _ => next (third :: s)
    | argTwo, _ => next (second :: s)
    | arg, _ => next (id :: s)
    | lit n, _ => next (n :: s)
    | dup, x :: _ => next (x :: s)
    | popTop, _ :: xs => next xs
    | Op.lt, y :: x :: xs => next ((if x < y then 1 else 0) :: xs)
    | Op.eq, y :: x :: xs => next ((if x = y then 1 else 0) :: xs)
    | Op.ge, y :: x :: xs => next ((if x ≥ y then 1 else 0) :: xs)
    | Op.gt, y :: x :: xs => next ((if x > y then 1 else 0) :: xs)
    | ifZero n, x :: xs => runWith id second third fuel (if x = 0 then rest.drop n else rest) xs invoke
    | callFailure, [reason] => diagnostic reason
    | callOne, [x] =>
      match invoke x with
      | returned result => next [result]
      | stopped => stopped
    | ret, [result] => returned result
    | Op.mul, y :: x :: xs =>
      if signed (x*y) then next (x*y :: xs) else trap
    | Op.sub, y :: x :: xs =>
      if signed (x-y) then next ((x-y) :: xs) else trap
    | Op.add, y :: x :: xs =>
      if signed (x+y) then next ((x+y) :: xs) else trap
    | _, _ => trap

abbrev run (id : Int) (fuel : Nat) (ops : List Op) (stack : List Int) :=
  runWith id 0 0 fuel ops stack

def source (id : Int) : Outcome :=
  if id < 301 ∨ id ≥ 8192 then diagnostic 49 else returned (1110000 + 8 * id)

set_option maxRecDepth 4096 in
theorem arithmetic (id : Int) : run id 24 program [] = source id := by
  by_cases lo : id < 301
  · simp [source, program, run, runWith, lo]
  by_cases hi : id ≥ 8192
  · simp [source, program, run, runWith, lo, hi]
  have product : signed (8 * id) := by unfold signed; omega
  have sum : signed (1110000 + 8 * id) := by unfold signed; omega
  simp [source, program, run, runWith, lo, hi, product, sum]

theorem in_table (id first part : Int) (ok : source id = returned first)
    (bounds : 0 ≤ part ∧ part < 8) :
    1110000 ≤ first + part ∧ first + part < 1175536 ∧
    8 * (first + part) + 7 < 16777216 := by
  unfold source at ok
  split at ok
  · contradiction
  · cases ok; omega

theorem unique_cell (a b x y i j : Int) (ha : source a = returned x)
    (hb : source b = returned y) (hi : 0 ≤ i ∧ i < 8) (hj : 0 ≤ j ∧ j < 8)
    (same : x + i = y + j) : a = b ∧ i = j := by
  unfold source at ha hb
  split at ha
  · contradiction
  split at hb
  · contradiction
  cases ha
  cases hb
  omega

abbrev Bytes := List Nat

structure Link where
  entry : Nat
  callee : Nat
  depthTrap : Nat
  listCount : Nat
  gridCount : Nat
  textState : Nat
  shortJumps : Bool

private def le32 (n : Nat) : Bytes :=
  [n % 256, n / 256 % 256, n / 65536 % 256, n / 16777216 % 256]

private def words (xs : List Nat) := xs.flatMap le32

-- Signed PC-relative offsets, represented modulo the operand width.
private def xrel (toPC after : Nat) := le32 (2^64 + toPC - after)
private def branch (toPC pc : Nat) := ((2^64 + toPC - pc) / 4) % 2^26

-- ARM64. ADRP uses the page of the instruction, not that of the
-- function entry. CBNZ skips one unconditional branch.
private def page (count pc : Nat) : List Nat :=
  let d := (2^64 + count / 4096 - pc / 4096) % 2^21
  [0x90000009 + d % 4 * 2^29 + d / 4 * 32, 0x91000129 + count % 4096 * 1024]

private def arm (l : Link) (pc skip : Nat) (op : Op) : Bytes := words (
  let push := 0xf81f0fe0   -- str x0, [sp, #-16]!
  let x0 := 0xf84107e0     -- ldr x0, [sp], #16
  let both := [0xf84107e1, x0]
  let compare := both ++ [0xeb01001f]
  let entry := [0xa9bf7bfd, 0x910003fd, 0xf1000673, 0x54000045,
    0x14000000 + branch l.depthTrap (pc+16), 0xd104c3ff]
  -- lifetime.ax stores the list count with a padding word, then the
  -- two grid counters and the two text counters at frame offsets 16 and 32.
  let saved := fun offset =>
    page l.listCount (pc+offset) ++ [0xf940012b, 0xa92d7fab] ++
    page l.gridCount (pc+offset+16) ++ [0xa940312b, 0xa92e33ab] ++
    page l.textState (pc+offset+32) ++ [0xa940312b, 0xa92f33ab]
  match op with
  | enter => entry ++ [0xf9400ba0, 0xf81f83a0] ++ saved 32
  | enterPair => entry ++ [0xf94013a0, 0xf81f83a0, 0xf9400ba0, 0xf81f03a0] ++ saved 40
  | enterTriple => entry ++ [0xf9401ba0, 0xf81f83a0, 0xf94013a0, 0xf81f03a0,
      0xf9400ba0, 0xf81e83a0] ++ saved 48
  | argThree => [0xf85e83a0, push]
  | argTwo => [0xf85f03a0, push]
  | arg => [0xf85f83a0, push]
  | lit n =>
    [0xd2800000 + n % 65536 * 32] ++
      (if n < 65536 then [] else [0xf2a00000 + n / 65536 * 32]) ++ [push]
  | dup => [0xf94003e0, push]
  | popTop => [0x910043ff]
  | Op.lt => compare ++ [0x9a9fa7e0, push]
  | Op.eq => compare ++ [0x9a9f17e0, push]
  | Op.ge => compare ++ [0x9a9fb7e0, push]
  | Op.gt => compare ++ [0x9a9fd7e0, push]
  | ifZero _ => [x0, 0xb5000040, 0x14000001 + skip / 4]
  | callFailure | callOne => [0x94000000 + branch l.callee pc, 0x910043ff, push]
  | ret => [x0] ++ page l.listCount (pc+4) ++
    [0xa96d7fab, 0xf900012b] ++ page l.gridCount (pc+20) ++
    [0xa96e33ab, 0xa900312b] ++ page l.textState (pc+36) ++
    [0xa96f33ab, 0xa900312b, 0x91000673, 0x910003bf, 0xa8c17bfd, 0xd65f03c0]
  | jumpNext => [0x14000001]
  | Op.mul => both ++ [0x9b417c02, 0x9b017c00, 0xeb80fc5f, 0x54000040,
      0x14000000 + branch l.depthTrap (pc+24), push]
  | Op.sub => both ++ [0xeb010000, 0x54000047,
      0x14000000 + branch l.depthTrap (pc+16), push]
  | Op.add => both ++ [0xab010000, 0x54000047,
      0x14000000 + branch l.depthTrap (pc+16), push]
  | endFn => [0xd4200000])

-- Intel uses the next instruction as the displacement base. The
-- sixteen-byte stack slots are the same size on both targets.
private def intel (l : Link) (pc skip : Nat) (op : Op) : Bytes :=
  let push := [0x48,0x83,0xec,16,0x48,0x89,4,0x24]
  let dropOne := [0x48,0x83,0xc4,16]
  let read := [0x48,0x8b,4,0x24]
  let pop := read ++ dropOne
  let both := [0x48,0x8b,12,0x24] ++ dropOne ++ pop
  let compare := both ++ [0x48,0x39,0xc8,0x0f]
  let extend := [0xc0,0x48,0x0f,0xb6,0xc0] ++ push
  let entry := [0x55,0x48,0x89,0xe5,0x49,0xff,0xcf,0x0f,0x88] ++
    xrel l.depthTrap (pc+13) ++ [0x48,0x81,0xec] ++ le32 304
  let slot := fun source dest => [0x48,0x8b,0x45,source,0x48,0x89,0x45,dest]
  -- Each RIP-relative displacement is measured from the next instruction.
  let pair := fun (op addr after : Nat) =>
    [0x4c,op,0x1d] ++ xrel addr after ++ [0x4c,op,0x15] ++ xrel (addr+8) (after+7)
  let framePair := fun (op offset : Nat) =>
    [0x4c,op,0x9d,offset,0xfe,0xff,0xff,0x4c,op,0x95,offset+8,0xfe,0xff,0xff]
  let saved := fun offset => [0x4c,0x8b,0x1d] ++ xrel l.listCount (pc+offset) ++
    [0x4c,0x89,0x9d,0xd0,0xfe,0xff,0xff] ++
    pair 0x8b l.gridCount (pc+offset+14) ++ framePair 0x89 0xe0 ++
    pair 0x8b l.textState (pc+offset+42) ++ framePair 0x89 0xf0
  match op with
  | enter => entry ++ slot 16 0xf8 ++ saved 35
  | enterPair => entry ++ slot 32 0xf8 ++ slot 16 0xf0 ++ saved 43
  | enterTriple => entry ++ slot 48 0xf8 ++ slot 32 0xf0 ++ slot 16 0xe8 ++ saved 51
  | argThree => [0x48,0x8b,0x45,0xe8] ++ push
  | argTwo => [0x48,0x8b,0x45,0xf0] ++ push
  | arg => [0x48,0x8b,0x45,0xf8] ++ push
  | lit n => [0x48,0xb8] ++ le32 n ++ le32 (n / 2^32) ++ push
  | dup => read ++ push
  | popTop => dropOne
  | Op.lt => compare ++ [0x9c] ++ extend
  | Op.eq => compare ++ [0x94] ++ extend
  | Op.ge => compare ++ [0x9d] ++ extend
  | Op.gt => compare ++ [0x9f] ++ extend
  | ifZero _ => pop ++ [0x48,0x85,0xc0] ++
    (if l.shortJumps && skip < 128 then [0x74, skip] else [0x0f,0x84] ++ le32 skip)
  | callFailure | callOne => [0xe8] ++ xrel l.callee (pc+5) ++ dropOne ++ push
  | ret => pop ++ [0x4c,0x8b,0x9d,0xd0,0xfe,0xff,0xff,0x4c,0x89,0x1d] ++
    xrel l.listCount (pc+22) ++
    framePair 0x8b 0xe0 ++ pair 0x89 l.gridCount (pc+43) ++
    framePair 0x8b 0xf0 ++ pair 0x89 l.textState (pc+71) ++ [0x49,0xff,0xc7,0xc9,0xc3]
  | jumpNext => if l.shortJumps then [0xeb,0] else [0xe9,0,0,0,0]
  | Op.mul => both ++ [0x48,0x0f,0xaf,0xc1,0x0f,0x80] ++
    xrel l.depthTrap (pc+26) ++ push
  | Op.sub => both ++ [0x48,0x29,0xc8,0x0f,0x80] ++
    xrel l.depthTrap (pc+25) ++ push
  | Op.add => both ++ [0x48,0x01,0xc8,0x0f,0x80] ++
    xrel l.depthTrap (pc+25) ++ push
  | endFn => [0x0f,0x0b]

def encode (cpu : Target) (l : Link) : Nat → List Op → Bytes
  | _, [] => []
  | pc, o :: rest =>
    let emit := match cpu with | .arm64 => arm l | .x86_64 => intel l
    let jump := match o with
      | .ifZero n => ((rest.take n).flatMap (emit 0 0)).length
      | _ => 0
    let block := emit pc jump o
    block ++ encode cpu l (pc + block.length) rest

def expected (cpu : Target) (l : Link) : Bytes := encode cpu l l.entry program

-- Reject layouts for which a relocation could silently wrap anywhere
-- in the given span, including the final instruction.
def fitsSpan (extent : Nat) (cpu : Target) (l : Link) : Bool :=
  let near := fun a d => decide (a + extent < l.entry + d ∧ l.entry + extent < a + d)
  let aligned := fun a => a % 4 == 0
  let pools := fun d => near l.listCount d && near l.gridCount d &&
    near (l.gridCount + 8) d && near l.textState d && near (l.textState + 8) d
  match cpu with
  | .arm64 => aligned l.entry && aligned l.callee && aligned l.depthTrap &&
      near l.depthTrap (2^27) && near l.callee (2^27) && pools (2^32)
  | .x86_64 => near l.depthTrap (2^31) && near l.callee (2^31) && pools (2^31)

-- Existing small routines separately certify their 1024-byte bound.
def fits := fitsSpan 1024

-- Partial decoding by exact re-encoding. A certificate fixes the entire
-- function, including untaken branches, frame operations and final trap.
def execute (cpu : Target) (l : Link) (bytes : Bytes) (input : Word) : Option Outcome :=
  if fits cpu l ∧ bytes = expected cpu l then some (run input.toInt 24 program []) else none

theorem machine (cpu : Target) (l : Link) (bytes : Bytes)
    (layout : fits cpu l = true) (checked : bytes = expected cpu l) (input : Word) :
    execute cpu l bytes input = some (source input.toInt) := by
  simp [execute, layout, checked, arithmetic]

theorem changed (cpu : Target) (l : Link) (original other : Bytes)
    (checked : original = expected cpu l) (different : other ≠ original) (input : Word) :
    execute cpu l other input = none := by
  subst original
  simp [execute, different]

end Axiom.Native.RustSlots
