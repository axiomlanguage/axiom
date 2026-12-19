import Axiom.NativeGuards

/- Run after lake build, using lake env lean --run CheckGuards.lean TARGET FILE.s.
The input is read as text. The checker does not assemble or execute it. -/

open Axiom.Native.Guards

private def usage : IO UInt32 := do
  IO.eprintln "Usage: lake env lean --run CheckGuards.lean TARGET FILE.s"
  return 2

def main (args : List String) : IO UInt32 := do
  let [name, file] := args | usage
  let some p := platform name | usage
  let lines := (← IO.FS.readFile file).splitOn "\n"
  match check p lines with
  | some 0 =>
    IO.eprintln s!"{file}: missing or invalid compiler assembly header"
    return 1
  | some number =>
    IO.eprintln s!"{file}:{number}: indexed access or length read without its expected guard"
    return 1
  | none =>
    IO.println s!"{name}: {lines.countP candidate} guard windows checked, {textCount lines} text offsets"
    return 0
