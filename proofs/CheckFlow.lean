import Axiom.NativeFlow
import Axiom.NativeLoopRegions

open Axiom.Native.Flow

def main (args : List String) : IO UInt32 := do
  let [path] := args | do
    IO.eprintln "usage: lake env lean --run CheckFlow.lean FILE.flow"
    return 2
  let text ← IO.FS.readFile path
  let some p := check text | do
    IO.eprintln "Malformed or unsafe Axiom flow certificate"
    return 1
  unless Axiom.Native.LoopRegions.accepts p do
    IO.eprintln "Inconsistent loop allocation scopes"
    return 1
  IO.println s!"Checked {p.code.size} instructions."
  return 0
