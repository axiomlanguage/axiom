import Axiom.NativeFrameAccess

/- Run after lake build against the nested fixture from compiler/test-lifetime.sh.
   The additional instructions are string test data and are never assembled. -/

open Axiom.Native Axiom.Native.Guards Axiom.Native.Guards.Frames
open Axiom.Native.Signatures Axiom.Native.FrameAccess

private def ensure (ok : Bool) (reason : String) : IO Unit := do
  unless ok do throw (IO.userError reason)

/-- Inject just after a verified prologue, leaving its argument copies,
counter snapshots and all returns intact. -/
private def insertBody (p : Platform) (lines : Lines) (m : Manifest) (extra : Lines) : Lines :=
  let header := lines.takeWhile fun l => !l.startsWith "AxFn"
  match m.rows, routines lines with
  | row :: _, f :: fs =>
    let n := (Signatures.start p m.flags row).length + 1
    header ++ f.take n ++ extra ++ f.drop n ++ fs.flatten
  | _, _ => []

private def offenders (p : Platform) : Lines :=
  if p.arm then
    ["    stur x0, [x29, #-0]", "    ldur x0, [x29, #-1]", "    stur x0, [x29, #-255]",
     "    ldur x0, [x29, #-257]", "    stur x0, [x29, #-264]", "    stur x0, [x29, #-304]",
     "    stur x0, [x29, #8]", "    ldur x0, [x29, #16]", "    stur x0, [x29, #-320]",
     "    stur w0, [x29, #-8]", "    str x1, [fp]", "    mov x1, x29", "    mov w29, w0",
     "    mov x19, x0", "    mov w19, w0", "    mov x30, x0", "    mov lr, x0"]
  else
    ["    movq %rax, -0(%rbp)", "    movq -1(%rbp), %rax", "    movq %rax, -255(%rbp)",
     "    movq -257(%rbp), %rax", "    movq %rax, -264(%rbp)", "    movq %rax, -304(%rbp)",
     "    movq %rax, 8(%rbp)", "    movq 16(%rbp), %rcx", "    movq %rax, -320(%rbp)",
     "    movl %eax, -8(%rbp)", "    movq %rbp, %rax", "    movl %eax, %ebp",
     "    movb %al, %bpl", "    movq %rax, %r15", "    movl %eax, %r15d",
     "    movw %ax, %r15w", "    movb %al, %r15b"]

private def traceCases (p : Platform) : IO Unit := do
  let events : List Event := FrameAccess.locals.map fun a =>
    ⟨spelling p.arm a, BitVec.ofNat 64 (a.slot.val + 1)⟩
  let fp := 4096#64
  let some out := execute p fp (fun _ => 99#64) (events ++ events.reverse)
    | throw (IO.userError "undecodable access")
  for op in FrameAccess.locals do
    let line := spelling p.arm op
    ensure (sensitive p line && FrameAccess.decode p line == some op) line
    ensure ((out (4096 + localByte op.slot 0)).toNat == op.slot.val + 1) line
  for i in List.finRange 5 do
    ensure (out (4096 + counterByte i 0) == 99#64) "changed allocation snapshot"
  for off in [0, 8, 16, 96, -296, -320] do
    ensure (out (4096 + off) == 99#64) "changed non-local word"

def main (args : List String) : IO UInt32 := do
  let [name, file, manifest] := args | return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  let text ← IO.FS.readFile manifest
  let some m := FrameAccess.check p lines text | do
    IO.eprintln "Original listing failed"
    return 1
  ensure (insertBody p lines m [] == lines) "listing split changed the original"
  let all := FrameAccess.locals.map (spelling p.arm)
  ensure (all.length == 64) "wrong catalog size"
  ensure (FrameAccess.check p (insertBody p lines m all) text).isSome "legal local rejected"
  for line in offenders p do
    let changed := insertBody p lines m [line]
    ensure (checkListing p changed text).isSome s!"fixture already rejected by signatures {line}"
    ensure (FrameAccess.check p changed text).isNone s!"unexpected access accepted {line}"
  -- A prologue and all returns are still intact in these fixtures.
  -- Reject partial, crossed and unpaired transfers inside the body.
  let push := if p.arm then "    sub sp, sp, #48" else "    subq $48, %rsp"
  let pop := if p.arm then "    add sp, sp, #48" else "    addq $48, %rsp"
  let save := transfer p m.flags false true
  let reset := transfer p m.flags true true
  let enter := [push] ++ save ++ ["AxL61000:"] ++ reset
  let exit := ["AxL61001:"] ++ reset ++ [pop]
  ensure (checkListing p (insertBody p lines m (enter ++ exit)) text).isSome
    "paired loop counters rejected"
  for bad in [enter, enter ++ exit.dropLast, enter ++ ["AxL61002:"] ++ reset ++ [pop],
      enter ++ [push] ++ save ++ ["AxL61002:"] ++ reset ++ exit ++ ["AxL61003:"] ++ reset ++ [pop]] do
    ensure (checkListing p (insertBody p lines m bad) text).isNone "invalid loop pairing accepted"
  for line in save ++ reset do
    ensure (checkListing p (insertBody p lines m [line]) text).isNone
      s!"stray counter transfer accepted {line}"
  traceCases p
  IO.println s!"{name}: 64 local forms accepted, {(offenders p).length} changes rejected, 128 visits checked"
  return 0
