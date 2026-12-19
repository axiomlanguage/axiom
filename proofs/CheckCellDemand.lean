import Axiom.NativeCellDemand
import Axiom.NativeLoopRegions
import Axiom.NativeFrameWindows

/- Use matching flow and assembly outputs from the same command and
target. The token reader and ISA windows are independent of the emitter.
No instruction from an input is executed. -/

open Axiom.Native Axiom.Native.Guards

def main (args : List String) : IO UInt32 := do
  let [name, trace, listing] := args | do
    IO.eprintln "Usage: CheckCellDemand TARGET PROGRAM.flow PROGRAM.s"
    return 2
  let some p := platform name | return 2
  let some program := Flow.check (← IO.FS.readFile trace) | do
    IO.eprintln "Invalid flow certificate"
    return 1
  unless LoopRegions.accepts program do
    IO.eprintln "Inconsistent loop allocation scopes"
    return 1
  let lines := (← IO.FS.readFile listing).splitOn "\n"
  let rows := program.code.toList
  -- Compare every label and both boundaries with the flow certificate.
  -- The signature check separately excludes stray transfers between
  -- the function prologue and each epilogue.
  let labels := (rows.filter (·.op == 4)).map fun r => (s!"AxL{r.a}:", min 2 r.b)
  unless Frames.loopEvents p (Frames.pools lines) (Frames.routines lines) [] == some labels do
    IO.eprintln "Loop counter windows do not match the flow certificate"
    return 1
  let matchesStore := CellDemand.agree p rows
  unless lines.contains (if p.mac then ".globl _main" else ".globl main") &&
      lines.contains "AxTrap:" && matchesStore lines do
    IO.eprintln "Storage use and declaration disagree"
    return 1
  if lines.any candidate then
    if let some line := Guards.check p lines then
      IO.eprintln s!"Invalid guards at line {line}"
      return 1
  let altered := if needsCells lines then lines.filter (fun s => !cellSite s)
    else cellDeclaration p.mac .standard ++ lines
  if matchesStore altered then
    IO.eprintln "Accepted an incorrect cell allocation"
    return 1
  IO.println s!"{name} verified {program.code.size} instructions, cells {needsCells lines}, workspace {WorkspaceWindows.needed lines}, changed allocation rejected"
  return 0
