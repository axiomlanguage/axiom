import Axiom.NativeImportPolicy

/- Check the exact output of compiler/import-report.ax. Read a supplied
   report as data. Neither the compiler nor the fixture runs here. -/
open Axiom.Native.ImportPolicy

def main (args : List String) : IO UInt32 := do
  let [file] := args | do
    IO.eprintln "Usage: lake env lean --run CheckImportPolicy.lean FILE"
    return 2
  let report ← IO.FS.readFile file
  if accepts report then
    IO.println s!"Checked all {expected.length} import policy decisions."
    return 0
  let actual := report.splitOn "\n"
  for (want, got) in (expected ++ [""]).zip actual, i in [:expected.length + 1] do
    if want != got then
      IO.eprintln s!"Mismatch at line {i + 1}. Expected {repr want}, received {repr got}."
      return 1
  IO.eprintln s!"Expected exactly {expected.length} lines, each terminated by LF."
  return 1
