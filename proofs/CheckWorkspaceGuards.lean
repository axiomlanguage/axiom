import Axiom.NativeGuards

/- After lake build, use switch.s from compiler/test-workspace-io.sh:
   lake env lean --run CheckWorkspaceGuards.lean TARGET PATH/TO/switch.s
   Test each helper instruction and directive in isolation, then remove
   caller-side checks and the read-only literal. Exercise both modes,
   both allocations and every mixture of their three bounds. Never execute a mutation. -/

open Axiom.Native.Guards
open Axiom.Native.Storage

/-- The switch fixture has direct cell stores and both workspace checks.
Only change the allocation directive following AxCells, since unrelated
arenas can also have an eight MiB reservation. -/
private def storageCases (p : Platform) (lines : Lines) : IO Bool := do
  let original := layout p lines
  let header := lines.length - (atCells lines).length + (if p.mac then 0 else 1)
  let compare := fun s reg => compareCells s p.arm reg
  let regs := if p.arm then ("x0", "x1", "x3") else ("%rax", "%rsi", "%r8")
  let (direct, first, stop) := regs
  for reg in [direct, first, stop] do
    if !lines.contains (compare original reg) then
      IO.eprintln s!"missing storage comparison for {reg}"
      return false
  let modes : List Layout := [.standard, .extended]
  for allocation in modes do
    let directive := (cellDeclaration p.mac allocation).getLast?.getD ""
    let base := lines.set header directive
    for cell in modes do
      for lo in modes do
        for hi in modes do
          let changed := base.map fun line =>
            if line == compare original direct then compare cell direct
            else if line == compare original first then compare lo first
            else if line == compare original stop then compare hi stop
            else line
          let same := allocation == cell && allocation == lo && allocation == hi
          if (check p changed).isNone != same then
            IO.eprintln s!"wrong guard result for {words allocation}/{words cell}/{words lo}/{words hi}"
            return false
          if same && (check p (changed ++ cellDeclaration p.mac allocation)).isNone then
            IO.eprintln "duplicate AxCells definition accepted"
            return false
  return true

def main (args : List String) : IO UInt32 := do
  let [name, file] := args | return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  if let some n := check p lines then
    IO.eprintln s!"{file}:{n}: unmodified listing rejected"
    return 1
  let helper := workspaceHelpers p (layout p lines)
  if !(← storageCases p lines) then return 1
  let start := lines.idxOf "AxWorkspaceStream:" - 2
  if !(helper.isPrefixOf (lines.drop start)) then
    IO.eprintln "expected workspace helpers"
    return 1
  let mut tested := 0
  for i in [start : start + helper.length] do
    if (check p (lines.eraseIdx i)).isNone then
      IO.eprintln s!"{file}:{i+1}: missing helper line accepted"
      return 1
    tested := tested + 1
  let op := WorkspaceWindows.call p.arm
  for mode in [0, 1] do
    let before := WorkspaceWindows.arguments p.arm mode
    let after := WorkspaceWindows.result p.arm
    let some (_, atCall) := lines.zipIdx.find? (fun (line, index) =>
      line == op && (before ++ op :: after).isPrefixOf (lines.drop (index - before.length))) | do
      IO.eprintln s!"{file}: missing workspace mode {mode}"
      return 1
    let i := atCall - before.length
    for j in [i : atCall + 1 + after.length] do
      if j != atCall then
        if (check p (lines.eraseIdx j)).isNone then
          IO.eprintln s!"{file}:{j+1}: accepted incomplete mode {mode} caller"
          return 1
        tested := tested + 1
    let bad := WorkspaceWindows.selector p.arm 2
    let jump := if p.arm then "    bl AxWorkspaceDirectory" else "    call AxWorkspaceDirectory"
    if (check p (lines.set (atCall - 1) bad)).isNone ||
        (check p (lines.set atCall jump)).isNone then
      IO.eprintln s!"{file}:{atCall+1}: accepted unknown mode or direct call into helper"
      return 1
  let read := if p.arm then "    bl AxWorkspaceGet" else "    call AxWorkspaceGet"
  for line in [read, "    .byte 114,0"] do
    let index := lines.idxOf line
    if index == lines.length then
      IO.eprintln s!"listing missing {line}"
      return 1
    let i := if line == read then index - 1 else index
    if (check p (lines.eraseIdx i)).isNone then
      IO.eprintln s!"{file}:{i+1}: missing caller line accepted"
      return 1
    tested := tested + 1
  IO.println s!"{name}: both modes and layouts accepted, 14 mismatches, 2 duplicates, 4 invalid calls and {tested} removals rejected"
  return 0
