import Axiom.NativeMemory

/-!
# Native workspace file and directory templates

The complete block includes validation of the cell interval, every path
component, the root argument, flags, descriptor transitions, closing a
directory and replacing a file stream. This checks the emitted instructions. The OS
implements the target ABI, openat and the no-follow and type guarantees.
-/

namespace Axiom.Native.Guards

/-- Ordinary accesses and both ends of a workspace interval use the same
unsigned limit, derived from the declared AxCells allocation. -/
def compareCells (s : Storage.Layout) (arm : Bool) (reg : String) : String :=
  if arm then "    cmp " ++ reg ++ ", #" ++ toString (Storage.armImmediate s) ++ ", lsl #12"
  else "    cmpq $" ++ toString (Storage.words s) ++ ", " ++ reg

namespace WorkspaceWindows

private abbrev Lines := List String

private def armPath (s : Storage.Layout) (base : String → String → Lines) : Lines :=
  ["    stp x29, x30, [sp, #-16]!", "    mov x29, sp", "    stp x20, x21, [sp, #-16]!",
   "    stp x22, x23, [sp, #-16]!", "    stp x24, xzr, [sp, #-16]!",
   "    mov w24, w3", "    sub sp, sp, #1, lsl #12",
   compareCells s true "x1", "    b.hs AxWorkspaceMiss", "    cbz x2, AxWorkspaceMiss",
   "    cmp x2, #4095", "    b.hi AxWorkspaceMiss", "    add x3, x1, x2",
   compareCells s true "x3", "    b.hi AxWorkspaceMiss"] ++ base "x4" "AxCells" ++
  ["    mov x21, sp", "    mov x22, sp", "    add x23, sp, x2", "AxWorkspaceCopy:",
   "    cmp x22, x23", "    b.eq AxWorkspaceSeparator", "    ldr x5, [x4, x1, lsl #3]",
   "    add x1, x1, #1", "    cbz x5, AxWorkspaceMiss", "    cmp x5, #255",
   "    b.hi AxWorkspaceMiss", "    cmp x5, #92", "    b.eq AxWorkspaceMiss",
   "    cmp x5, #47", "    b.eq AxWorkspaceSeparator", "    strb w5, [x22], #1",
   "    b AxWorkspaceCopy", "AxWorkspaceSeparator:", "    subs x6, x22, x21",
   "    b.eq AxWorkspaceMiss", "    ldrb w5, [x21]", "    cmp w5, #46", "    b.ne 1f",
   "    cmp x6, #1", "    b.eq AxWorkspaceMiss", "    cmp x6, #2", "    b.ne 1f",
   "    ldrb w5, [x21, #1]", "    cmp w5, #46", "    b.eq AxWorkspaceMiss", "1:",
   "    strb wzr, [x22]", "    cmp x22, x23", "    b.eq AxWorkspaceRoot",
   "    add x22, x22, #1", "    mov x21, x22", "    b AxWorkspaceCopy", "AxWorkspaceRoot:"] ++
  base "x2" "AxArguments" ++ ["    ldp x1, x2, [x2]", "    cbz x0, AxWorkspaceMiss",
   "    cmp x0, x1", "    b.hs AxWorkspaceMiss", "    ldr x0, [x2, x0, lsl #3]"]

private def armOpen (mac : Bool) (base : String → String → Lines) : Lines :=
  let call := fun name => (if mac then "    bl _" else "    bl ") ++ name
  let root := if mac then ["    mov w1, #0x104", "    movk w1, #0x112, lsl #16"]
    else ["    mov w1, #0xc900", "    movk w1, #8, lsl #16"]
  let flags := if mac then ["    mov w2, #0x104", "    movk w2, #0x102, lsl #16",
      "    orr w3, w2, #0x100000"]
    else ["    mov w2, #0x8900", "    movk w2, #8, lsl #16", "    orr w3, w2, #0x4000"]
  let stdin := if mac then ["    adrp x1, AxWorkspaceStream@PAGE",
      "    ldr x20, [x1, AxWorkspaceStream@PAGEOFF]", "    cbnz x20, 1f",
      "    adrp x1, ___stdinp@GOTPAGE", "    ldr x1, [x1, ___stdinp@GOTPAGEOFF]"]
    else ["    adrp x1, AxWorkspaceStream", "    ldr x20, [x1, :lo12:AxWorkspaceStream]",
      "    cbnz x20, 1f", "    adrp x1, :got:stdin", "    ldr x1, [x1, :got_lo12:stdin]"]
  root ++ [call "open", "    tbnz w0, #31, AxWorkspaceMiss", "    mov w20, w0",
   "    mov x21, sp", "AxWorkspaceWalk:", "    mov x22, x21", "1:",
   "    ldrb w5, [x22], #1", "    cbnz w5, 1b", "    sub x22, x22, #1",
   "    mov w0, w20", "    mov x1, x21"] ++ flags ++
  ["    cmp x22, x23", "    csel w2, w2, w3, eq", "    cmp w24, #0",
   "    csel w2, w2, w3, eq", call "openat", "    mov w21, w0",
   "    mov w0, w20", call "close", "    tbnz w21, #31, AxWorkspaceMiss", "    mov w20, w21",
   "    add x21, x22, #1", "    cmp x22, x23", "    b.ne AxWorkspaceWalk", "    mov w0, w20",
   "    cbnz w24, AxWorkspaceDirectory", "    mov x1, sp", call "fstat",
   "    cbnz w0, AxWorkspaceClose",
   if mac then "    ldrh w1, [sp, #4]" else "    ldr w1, [sp, #16]",
   "    and w1, w1, #0xf000", "    cmp w1, #8, lsl #12", "    b.ne AxWorkspaceClose",
   "    mov w0, w20"] ++ base "x1" "AxReadOnly" ++
  [call "fdopen", "    cbz x0, AxWorkspaceClose", "    bl AxSetWorkspace",
   "AxWorkspaceSuccess:", "    mov x0, #1", "    b AxWorkspaceReturn",
   "AxWorkspaceDirectory:", call "close", "    cbz w0, AxWorkspaceSuccess",
   "    b AxWorkspaceMiss", "AxWorkspaceClose:", "    mov w0, w20", call "close",
   "AxWorkspaceMiss:", "    mov x0, #0", "AxWorkspaceReturn:", "    add sp, sp, #1, lsl #12",
   "    ldp x24, xzr, [sp], #16", "    ldp x22, x23, [sp], #16", "    ldp x20, x21, [sp], #16",
   "    ldp x29, x30, [sp], #16",
   "    ret", "AxSetWorkspace:"] ++ base "x1" "AxWorkspaceStream" ++
  ["    ldr x2, [x1]", "    str x0, [x1]", "    cbz x2, 1f", "    mov x0, x2",
   if mac then "    b _fclose" else "    b fclose", "1:  ret", "AxWorkspaceGet:",
   "    stp x20, x30, [sp, #-16]!"] ++ stdin ++
  ["    ldr x20, [x1]", "1:  mov x0, x20", call "fgetc", "    sxtw x0, w0",
   "    tbz x0, #63, 2f", "    mov x0, x20", call "ferror", "    cbnz w0, AxInputFailure",
   "    mov x0, #-1", "2:  ldp x20, x30, [sp], #16", "    ret"]

private def intelPath (s : Storage.Layout) : Lines :=
  ["    pushq %rbp", "    movq %rsp, %rbp", "    pushq %rbx", "    pushq %r12",
   "    pushq %r13", "    pushq %r14", "    subq $4112, %rsp",
   "    movl %edi, 4096(%rsp)", compareCells s false "%rsi",
   "    jae AxWorkspaceMiss", "    testq %rdx, %rdx", "    je AxWorkspaceMiss",
   "    cmpq $4095, %rdx", "    ja AxWorkspaceMiss", "    movq %rsi, %r8",
   "    addq %rdx, %r8", compareCells s false "%r8", "    ja AxWorkspaceMiss",
   "    leaq AxCells(%rip), %r8", "    movq %rsp, %r12", "    movq %rsp, %r13",
   "    movq %rsp, %r14", "    addq %rdx, %r14", "AxWorkspaceCopy:", "    cmpq %r14, %r13",
   "    je AxWorkspaceSeparator", "    movq (%r8,%rsi,8), %rcx", "    incq %rsi",
   "    testq %rcx, %rcx", "    je AxWorkspaceMiss", "    cmpq $255, %rcx", "    ja AxWorkspaceMiss",
   "    cmpq $92, %rcx", "    je AxWorkspaceMiss", "    cmpq $47, %rcx", "    je AxWorkspaceSeparator",
   "    movb %cl, (%r13)", "    incq %r13", "    jmp AxWorkspaceCopy", "AxWorkspaceSeparator:",
   "    movq %r13, %r9", "    subq %r12, %r9", "    je AxWorkspaceMiss", "    cmpb $46, (%r12)",
   "    jne 1f", "    cmpq $1, %r9", "    je AxWorkspaceMiss", "    cmpq $2, %r9", "    jne 1f",
   "    cmpb $46, 1(%r12)", "    je AxWorkspaceMiss", "1:", "    movb $0, (%r13)",
   "    cmpq %r14, %r13", "    je AxWorkspaceRoot", "    incq %r13", "    movq %r13, %r12",
   "    jmp AxWorkspaceCopy", "AxWorkspaceRoot:", "    testq %rax, %rax", "    je AxWorkspaceMiss",
   "    cmpq AxArguments(%rip), %rax", "    jae AxWorkspaceMiss", "    movq AxArguments+8(%rip), %rdx",
   "    movq (%rdx,%rax,8), %rdi"]

private def intelOpen (mac : Bool) : Lines :=
  let call := fun name => (if mac then "    call _" else "    call ") ++ name
  let directory := if mac then "    movl $0x1120104, " else "    movl $0xb0900, "
  [directory ++ "%esi", "    xorl %eax, %eax", call "open", "    testl %eax, %eax",
   "    js AxWorkspaceMiss", "    movl %eax, %ebx", "    movq %rsp, %r12", "AxWorkspaceWalk:",
   "    movq %r12, %r13", "1:", "    cmpb $0, (%r13)", "    je 2f", "    incq %r13",
   "    jmp 1b", "2:", "    movl %ebx, %edi", "    movq %r12, %rsi",
   if mac then "    movl $0x1020104, %edx" else "    movl $0xa0900, %edx",
   directory ++ "%ecx", "    cmpq %r14, %r13", "    cmovnel %ecx, %edx",
   "    cmpl $0, 4096(%rsp)", "    cmovnel %ecx, %edx", "    xorl %eax, %eax",
   call "openat", "    movl %eax, %r12d", "    movl %ebx, %edi", call "close",
   "    testl %r12d, %r12d", "    js AxWorkspaceMiss", "    movl %r12d, %ebx",
   "    leaq 1(%r13), %r12", "    cmpq %r14, %r13", "    jne AxWorkspaceWalk",
   "    movl %ebx, %edi", "    cmpl $0, 4096(%rsp)", "    jne AxWorkspaceDirectory",
   "    movq %rsp, %rsi", call (if mac then "fstat$INODE64" else "fstat"),
   "    testl %eax, %eax", "    jne AxWorkspaceClose",
   if mac then "    movzwl 4(%rsp), %eax" else "    movl 24(%rsp), %eax",
   "    andl $0xf000, %eax", "    cmpl $0x8000, %eax", "    jne AxWorkspaceClose",
   "    movl %ebx, %edi", "    leaq AxReadOnly(%rip), %rsi", call "fdopen",
   "    testq %rax, %rax", "    je AxWorkspaceClose", "    movq %rax, %rdi",
   "    call AxSetWorkspace", "AxWorkspaceSuccess:", "    movl $1, %eax", "    jmp AxWorkspaceReturn",
   "AxWorkspaceDirectory:", call "close", "    testl %eax, %eax", "    je AxWorkspaceSuccess",
   "    jmp AxWorkspaceMiss",
   "AxWorkspaceClose:", "    movl %ebx, %edi", call "close", "AxWorkspaceMiss:",
   "    xorl %eax, %eax", "AxWorkspaceReturn:", "    addq $4112, %rsp", "    popq %r14",
   "    popq %r13", "    popq %r12", "    popq %rbx", "    popq %rbp", "    ret",
   "AxSetWorkspace:", "    movq AxWorkspaceStream(%rip), %rax", "    movq %rdi, AxWorkspaceStream(%rip)",
   "    testq %rax, %rax", "    je 1f", "    movq %rax, %rdi",
   if mac then "    jmp _fclose" else "    jmp fclose", "1:  ret", "AxWorkspaceGet:",
   "    pushq %rbx", "    movq AxWorkspaceStream(%rip), %rbx", "    testq %rbx, %rbx", "    jne 1f",
   if mac then "    movq ___stdinp@GOTPCREL(%rip), %rbx" else "    movq stdin@GOTPCREL(%rip), %rbx",
   "    movq (%rbx), %rbx", "1:  movq %rbx, %rdi", call "fgetc", "    cltq",
   "    testl %eax, %eax", "    jns 2f", "    movq %rbx, %rdi", call "ferror",
   "    testl %eax, %eax", "    jne AxInputFailure", "    movq $-1, %rax", "2:  popq %rbx", "    ret"]

def helpers (s : Storage.Layout) (arm mac : Bool) (base : String → String → Lines) : Lines :=
  [".data", ".p2align 3", "AxWorkspaceStream:", "    .quad 0", ".text", ".p2align 2",
   "AxWorkspaceInput:"] ++
  (if arm then armPath s base ++ armOpen mac base else intelPath s ++ intelOpen mac)

def selector (arm : Bool) (mode : Nat) : String :=
  if arm then s!"    mov w3, #{mode}" else s!"    movl ${mode}, %edi"

def call (arm : Bool) :=
  if arm then "    bl AxWorkspaceInput" else "    call AxWorkspaceInput"

def arguments (arm : Bool) (mode : Nat) : Lines :=
  if arm then
    ["    ldr x2, [sp], #16", "    ldr x1, [sp], #16", "    ldr x0, [sp], #16",
     selector arm mode]
  else
    ["    movq (%rsp), %rdx", "    movq 16(%rsp), %rsi", "    movq 32(%rsp), %rax",
     "    addq $48, %rsp", selector arm mode]

def result (arm : Bool) : Lines :=
  if arm then ["    str x0, [sp, #-16]!"] else ["    subq $16, %rsp", "    movq %rax, (%rsp)"]

def uses (arm mac : Bool) : List Lines :=
  if arm then
    [["    ldr x0, [sp], #16", "    bl AxWorkspaceGet", "    str x0, [sp, #-16]!"],
     ["    str x0, [sp, #-16]!", "    mov x0, #0", "    bl AxSetWorkspace",
      "    mov x0, #0", if mac then "    bl _fflush" else "    bl fflush"],
     [if mac then "    bl _freopen" else "    bl freopen", "    cbz x0, 1f",
      "    mov x0, #0", "    bl AxSetWorkspace", "    mov x0, #0", "    b 2f", "1:  b AxInputFailure", "2:"]]
  else
    [["    movq (%rsp), %rax", "    addq $16, %rsp", "    call AxWorkspaceGet",
      "    subq $16, %rsp", "    movq %rax, (%rsp)"],
     ["    movq %rax, (%rsp)", "    xorl %edi, %edi", "    call AxSetWorkspace",
      "    xorl %edi, %edi", if mac then "    call _fflush" else "    call fflush"],
     [if mac then "    call _freopen" else "    call freopen", "    testq %rax, %rax", "    je 1f",
      "    xorl %edi, %edi", "    call AxSetWorkspace", "    xorl %eax, %eax",
      "    jmp 2f", "1:  jmp AxInputFailure", "2:"]]

def needed (lines : Lines) : Bool :=
  lines.any fun line => line.contains "AxWorkspace" || line.contains "AxSetWorkspace"

def site (line : String) : Bool :=
  line == call true || line == call false ||
  ["    bl AxWorkspaceGet", "    call AxWorkspaceGet", "    bl AxSetWorkspace", "    call AxSetWorkspace",
   "    bl AxWorkspaceDirectory", "    call AxWorkspaceDirectory",
   "    ldrb w5, [x21]", "    ldrb w5, [x21, #1]", "    strb w5, [x22], #1",
   "    strb wzr, [x22]", "    ldrb w5, [x22], #1", "    cmpb $46, (%r12)",
   "    cmpb $46, 1(%r12)", "    movb %cl, (%r13)", "    movb $0, (%r13)",
   "    cmpb $0, (%r13)", "    bl _open", "    bl open", "    call _open", "    call open",
   "    bl _openat", "    bl openat", "    call _openat", "    call openat",
   "    bl _fdopen", "    bl fdopen", "    call _fdopen", "    call fdopen"].contains line

end WorkspaceWindows
end Axiom.Native.Guards
