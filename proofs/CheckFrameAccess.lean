import Axiom.NativeFrameAccess

/- Run after lake build with a trusted signature projection for the same
   program. The listing is inspected as text and never executed. -/

open Axiom.Native.Guards Axiom.Native.Guards.Frames Axiom.Native.Signatures
open Axiom.Native.FrameAccess

private def report (p : Platform) (m : Manifest) (lines : Lines) : IO UInt32 := do
  let mut reads := 0
  let mut stores := 0
  for (row, body) in m.rows.zip (routines lines) do
    for part in pieces (middle p m.flags row body) do
      for line in interior p m.flags row part do
        if sensitive p line then
          let some action := decode p line | do
            IO.eprintln s!"{label row} unexpected frame access {line}"
            return 1
          if action.store then stores := stores + 1 else reads := reads + 1
  IO.println s!"{m.rows.length} signatures, {reads} local reads, {stores} local writes"
  return 0

def main (args : List String) : IO UInt32 := do
  let [name, file, manifest] := args | do
    IO.eprintln "Usage: lake env lean --run CheckFrameAccess.lean TARGET FILE.s FILE.sig"
    return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  let text ← IO.FS.readFile manifest
  match Axiom.Native.FrameAccess.check p lines text with
  | some m => report p m lines
  | none =>
    match checkListing p lines text with
    | none => IO.eprintln s!"{file}: rejected by signature checker"
    | some m =>
      for (row, body) in m.rows.zip (routines lines) do
        for part in pieces (middle p m.flags row body) do
          if let some line := (interior p m.flags row part).find? (fun l => !allowed p l) then
            IO.eprintln s!"{file}: {label row} unexpected frame access {line}"
            return 1
      IO.eprintln s!"{file}: invalid frame partition"
    return 1
