import Axiom.NativeGuards

/- Run on the assembly of compiler/elf/lists.ax. Change one instruction
at a time, always starting with the unmodified compiler output. A mutation
is only input to the checker. None is assembled or executed. -/

open Axiom.Native.Guards

private def changes (arm : Bool) : List (String × String) :=
  if arm then
    [("    cmp x2, #8, lsl #12", "    cmp x2, #9, lsl #12"),
     ("    cmp x9, #252, lsl #12", "    cmp x9, #253, lsl #12"),
     ("    add x10, x10, #8", "    add x10, x10, #4"),
     ("    mov x3, #31", "    mov x3, #32"),
     ("    subs x3, x3, #1", "    subs x3, x3, #2"),
     ("    cmp x3, x2", "    cmp x3, x3"),
     ("    cmp x6, x9", "    cmp x6, x6"),
     ("    subs x6, x6, x5", "    sub x6, x6, x5"),
     ("    cmp x8, x6", "    cmp x8, x9"),
     ("    add x7, x7, x12", "    add x7, x7, x6"),
     ("    cmp x7, #252, lsl #12", "    cmp x7, #253, lsl #12"),
     ("    mov x5, x11", "    mov x5, x10"),
     ("    str w7, [x4, x3, lsl #2]", "    str w7, [x4, x2, lsl #2]"),
     ("    str x3, [x1]", "    str x2, [x1]")]
  else
    [("    cmpq $32768, %rax", "    cmpq $32769, %rax"),
     ("    cmpq $1032192, %r8", "    cmpq $1032193, %r8"),
     ("    leaq 131080(%rdx,%r8,8), %rdi", "    leaq 131076(%rdx,%r8,8), %rdi"),
     ("    movq $31, %rcx", "    movq $32, %rcx"),
     ("    decq %rcx", "    incq %rcx"),
     ("    cmpq %rax, %rsi", "    cmpq %rsi, %rsi"),
     ("    cmpq %r8, %rcx", "    cmpq %rcx, %rcx"),
     ("    jb AxTrap", "    ja AxTrap"),
     ("    cmpq %rcx, %rdi", "    cmpq %r8, %rdi"),
     ("    addq %r11, %r9", "    addq %rcx, %r9"),
     ("    cmpq $1032192, %r9", "    cmpq $1032193, %r9"),
     ("    movq %r10, %rsi", "    movq %rdi, %rsi"),
     ("    movl %r9d, 4(%rdx,%rax,4)", "    movl %r9d, (%rdx,%rax,4)"),
     ("    incq AxListCount(%rip)", "    decq AxListCount(%rip)")]

def main (args : List String) : IO UInt32 := do
  let [name, file] := args | return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  if let some n := check p lines then
    IO.eprintln s!"{file}:{n}: rejected original listing"
    return 1
  let cases := changes p.arm
  for (old, replacement) in cases do
    let i := lines.idxOf old
    if i == lines.length then
      IO.eprintln s!"{file}: fixture lacks {old}"
      return 1
    if (check p (lines.set i replacement)).isNone || (check p (lines.eraseIdx i)).isNone then
      IO.eprintln s!"{file}:{i+1}: accepted a change or omission of {old}"
      return 1
  IO.println s!"{name}: original accepted, {cases.length} replacements and {cases.length} removals rejected"
  return 0
