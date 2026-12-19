import Axiom.NativeSignatures

/- Run after lake build. The signature projection must be for the same program.
   Read listings as text. No assembly is assembled, linked or executed. -/

open Axiom.Native.Guards Axiom.Native.Guards.Frames Axiom.Native.Signatures

private def explain (p : Platform) (lines : Lines) (m : Manifest) : String := Id.run do
  unless samePools (pools lines) m.flags && samePools (allocations p lines) m.flags &&
      samePools (mentions lines) m.flags do
    return "pool flags or allocation headers differ from the manifest"
  let bodies := routines lines
  if bodies.length != m.rows.length then
    return s!"expected {m.rows.length} functions, found {bodies.length}"
  for (row, f) in m.rows.zip bodies do
    unless checkRow p m.flags row f do
      return s!"expected {label row} with {row.arity} arguments, {row.returns} returns and a matching lifetime policy"
  return "signature mismatch"

def main (args : List String) : IO UInt32 := do
  let [name, file, manifest] := args | do
    IO.eprintln "Usage: lake env lean --run CheckSignatures.lean TARGET FILE.s FILE.sig"
    return 2
  let some p := platform name | do
    IO.eprintln s!"Unknown platform {name}"
    return 2
  let text ← IO.FS.readFile manifest
  let lines := (← IO.FS.readFile file).splitOn "\n"
  match checkListing p lines text with
  | some m =>
    IO.println s!"{name}: {m.rows.length} function signatures and frame policies checked"
    return 0
  | none =>
    match parse text with
    | none => IO.eprintln s!"{manifest}: invalid AxiomFrames 1 manifest"
    | some m => IO.eprintln s!"{file}: {explain p lines m}"
    return 1
