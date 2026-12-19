import Axiom.NativeGuards

/- After lake build, use the joined.s fixture produced by compiler/test-text.sh:
   lake env lean --run CheckTextGuards.lean TARGET PATH/TO/joined.s
   Each negative case removes one line from the original compiler output.
   None of the changed listings is assembled or executed. -/

open Axiom.Native.Guards

private def required (p : Platform) : Lines :=
  [if p.mac then ".zerofill __DATA,__bss,AxTextState,262160,3" else "    .zero 262160",
   if p.mac then ".zerofill __DATA,__bss,AxTextPool,8388608,3" else "AxTextPool:",
   "AxResolveText:", "AxJoinText:"] ++
  (if p.arm then
    ["    cmp x0, x5", "    subs x6, x6, #8", "    cmp x2, x6", "    cmp x9, #2048, lsl #12",
     "    cbz x3, 4f", "    str x2, [x4]", "    bl AxResolveText", "    mov x8, x1",
     "    cmp w4, w5", "    cmp x3, x2"]
   else
    ["    cmpq (%r10), %rax", "    subq $8, %rsi", "    cmpq %rsi, (%rdi)",
     "    cmpq $8388608, %r9", "    rep movsb", "    incq (%r10)", "    call AxResolveText",
     "    movq %rdi, %r8", "    cmpq (%r8), %rcx", "    cmpq (%rdi), %rcx"])

def main (args : List String) : IO UInt32 := do
  let [name, file] := args | return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  if let some n := check p lines then
    IO.eprintln s!"{file}:{n}: unmodified listing rejected"
    return 1
  let branches := lines.zipIdx.filter (fun pair => pair.1.endsWith " AxTextFailure")
  if branches.length != 11 then
    IO.eprintln s!"expected 11 text guard branches, found {branches.length}"
    return 1
  let mut removals := branches
  for line in required p do
    let i := lines.idxOf line
    if i == lines.length then
      IO.eprintln s!"missing fixture line {line}"
      return 1
    removals := (line, i) :: removals
  for (line, i) in removals do
    if (check p (lines.eraseIdx i)).isNone then
      IO.eprintln s!"{file}:{i+1}: accepted after removing {line}"
      return 1
  IO.println s!"{name}: original accepted, {removals.length} single-line removals rejected"
  return 0
