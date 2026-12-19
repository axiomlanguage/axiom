import Axiom.NativeFrameWindows

/- Run with lake env lean --run CheckFrames.lean TARGET FILE.s.
Append --remove on a small test program which uses all three pools.
No changed assembly is executed. -/

open Axiom.Native.Guards Axiom.Native.Guards.Frames

def main (args : List String) : IO UInt32 := do
  let name :: file :: extra := args | return 2
  let some p := platform name | return 2
  if extra != [] && extra != ["--remove"] then return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  let r := pools lines
  let fs := routines lines
  if !checkFrames p lines then
    let failed := fs.find? (fun f => !valid p r f.tail)
    IO.eprintln s!"{file}: invalid frame at {(failed.getD []).headD "missing function"}"
    return 1
  IO.println s!"{name}: {fs.length} function frames checked"
  if extra == [] then return 0
  unless r.lists && r.grids && r.texts do
    IO.eprintln "Expected a test program using all three pools"
    return 2
  let first := lines.length - (lines.dropWhile fun s => !s.startsWith "AxFn").length
  let selected := (lines.zipIdx.drop first).filter fun (line, _) => (reserved p).contains line
  let mut saves := 0
  let mut restores := 0
  for (line, i) in selected do
    if (transfer p r false).contains line then saves := saves + 1
    if (transfer p r true).contains line then restores := restores + 1
    if checkFrames p (lines.eraseIdx i) then
      IO.eprintln s!"{file}:{i+1}: accepted after removing {line}"
      return 1
  if saves == 0 || restores == 0 then
    IO.eprintln "Expected save and restore instructions"
    return 2
  IO.println s!"{name}: {selected.length} frame instruction removals rejected"
  return 0
