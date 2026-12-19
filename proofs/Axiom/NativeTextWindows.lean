/-!
# Native text templates

The literal-only compiler uses neither of these helpers. For programs with
a join, match the complete allocation, resolution and append routines in
the header. Match each use separately, including both resolutions for a
binary operation. A valid helper body alone does not cover its callers.
-/

namespace Axiom.Native.Guards.TextWindows

private abbrev Lines := List String

private def armHelpers (base : String → String → Lines) (n : String) : Lines :=
  let regions := base "x4" "AxTextState" ++ base "x10" "AxTextPool" ++
    ["    ldp x5, x6, [x4]", "    cmp x5, #8, lsl #12"]
  let copy := fun (src size start done : String) =>
    ["    cbz " ++ size ++ ", " ++ done ++ "f", start ++ ":",
     "    ldrb w11, [" ++ src ++ "], #1", "    strb w11, [x10], #1",
     "    subs " ++ size ++ ", " ++ size ++ ", #1", "    b.ne " ++ start ++ "b", done ++ ":"]
  ["    b AxTrap", "AxResolveText:", "    mov x2, #" ++ n, "    cmp x0, x2",
   "    b.lo 1f", "    sub x0, x0, x2"] ++ regions ++
  ["    b.hi AxTextFailure", "    cmp x0, x5", "    b.hs AxTextFailure",
   "    add x5, x4, x0, lsl #3", "    ldr x5, [x5, #16]", "    tst x5, #7",
   "    b.ne AxTextFailure", "    cmp x6, #2048, lsl #12", "    b.hi AxTextFailure",
   "    subs x6, x6, x5", "    b.lo AxTextFailure", "    subs x6, x6, #8",
   "    b.lo AxTextFailure", "    add x1, x10, x5", "    ldr x2, [x1]",
   "    cmp x2, x6", "    b.hi AxTextFailure", "    ret", "1:"] ++
  base "x1" "AxTexts" ++
  ["    ldr x0, [x1, x0, lsl #3]", "    add x1, x1, x0", "    ret", "AxJoinText:"] ++
  regions ++ ["    b.hs AxTextFailure", "    cmp x6, #2048, lsl #12",
   "    b.hs AxTextFailure", "    tst x6, #7", "    b.ne AxTextFailure",
   "    ldr x2, [x1], #8", "    ldr x3, [x8], #8", "    add x7, x2, x3",
   "    add x9, x6, x7", "    add x9, x9, #15", "    and x9, x9, #-8",
   "    cmp x9, #2048, lsl #12", "    b.hi AxTextFailure", "    add x10, x10, x6",
   "    str x7, [x10], #8"] ++ copy "x1" "x2" "1" "2" ++ copy "x8" "x3" "3" "4" ++
  ["    add x2, x4, x5, lsl #3", "    str x6, [x2, #16]", "    str x9, [x4, #8]",
   "    add x2, x5, #1", "    str x2, [x4]", "    mov x0, #" ++ n,
   "    add x0, x0, x5", "    ret"]

private def intelHelpers (n : String) : Lines :=
  ["    addq $8, %rsp", "    jmp AxTrap", "AxResolveText:",
   "    cmpq $" ++ n ++ ", %rax", "    jb 1f", "    subq $" ++ n ++ ", %rax",
   "    leaq AxTextState(%rip), %r10", "    cmpq $32768, (%r10)", "    ja AxTextFailure",
   "    cmpq (%r10), %rax", "    jae AxTextFailure", "    movq 16(%r10,%rax,8), %rdx",
   "    testq $7, %rdx", "    jne AxTextFailure", "    movq 8(%r10), %rsi",
   "    cmpq $8388608, %rsi", "    ja AxTextFailure", "    subq %rdx, %rsi",
   "    jb AxTextFailure", "    subq $8, %rsi", "    jb AxTextFailure",
   "    leaq AxTextPool(%rip), %rdi", "    addq %rdx, %rdi", "    cmpq %rsi, (%rdi)",
   "    ja AxTextFailure", "    ret", "1:", "    leaq AxTexts(%rip), %rdi",
   "    addq (%rdi,%rax,8), %rdi", "    ret", "AxJoinText:",
   "    leaq AxTextState(%rip), %r10", "    movq (%r10), %rax", "    cmpq $32768, %rax",
   "    jae AxTextFailure", "    movq 8(%r10), %rdx", "    cmpq $8388608, %rdx",
   "    jae AxTextFailure", "    testq $7, %rdx", "    jne AxTextFailure",
   "    movq (%rdi), %rcx", "    movq (%r8), %r11", "    addq %rcx, %r11",
   "    leaq 15(%rdx,%r11), %r9", "    andq $-8, %r9", "    cmpq $8388608, %r9",
   "    ja AxTextFailure", "    leaq 8(%rdi), %rsi", "    leaq AxTextPool(%rip), %rdi",
   "    addq %rdx, %rdi", "    movq %r11, (%rdi)", "    addq $8, %rdi", "    cld",
   "    rep movsb", "    movq (%r8), %rcx", "    leaq 8(%r8), %rsi", "    rep movsb",
   "    movq %rdx, 16(%r10,%rax,8)", "    movq %r9, 8(%r10)", "    incq (%r10)",
   "    addq $" ++ n ++ ", %rax", "    ret"]

def helpers (arm mac : Bool) (base : String → String → Lines) (n : Nat) : Lines :=
  let regions := if mac then [".zerofill __DATA,__bss,AxTextState,262160,3",
      ".zerofill __DATA,__bss,AxTextPool,8388608,3"]
    else [".bss", ".p2align 3", "AxTextState:", "    .zero 262160",
      "AxTextPool:", "    .zero 8388608", ".text"]
  regions ++ [".p2align 2", "AxTextFailure:"] ++
    (if arm then armHelpers base (toString n) else intelHelpers (toString n))

private def armUses (mac : Bool) : List Lines :=
  let one := ["    ldr x0, [sp], #16", "    bl AxResolveText"]
  let both := one ++ ["    mov x8, x1"] ++ one
  let push := ["    str x0, [sp, #-16]!"]
  let eq := both ++ ["    ldr x2, [x1], #8", "    ldr x3, [x8], #8", "    cmp x2, x3",
    "    b.ne 2f", "    cbz x2, 2f", "1:", "    ldrb w4, [x1], #1", "    ldrb w5, [x8], #1",
    "    cmp w4, w5", "    b.ne 2f", "    subs x2, x2, #1", "    b.ne 1b", "2:"]
  let stdout := if mac then ["    adrp x3, ___stdoutp@GOTPAGE", "    ldr x3, [x3, ___stdoutp@GOTPAGEOFF]"]
    else ["    adrp x3, :got:stdout", "    ldr x3, [x3, :got_lo12:stdout]"]
  [both ++ ["    bl AxJoinText"] ++ push,
   eq ++ ["    cset x0, eq"] ++ push, eq ++ ["    cset x0, ne"] ++ push,
   one ++ ["    ldr x0, [x1]"] ++ push,
   ["    ldr x3, [sp], #16"] ++ one ++ ["    ldr x2, [x1], #8", "    cmp x3, x2",
    "    b.lo 1f", "    b AxTrap", "1:", "    ldrb w0, [x1, x3]"] ++ push,
   one ++ ["    ldr x2, [x1]", "    add x0, x1, #8", "    mov x1, #1"] ++ stdout ++
    ["    ldr x3, [x3]", "    str x2, [sp, #-16]!", if mac then "    bl _fwrite" else "    bl fwrite",
     "    ldr x2, [sp], #16", "    cmp x0, x2", "    b.eq 1f", "    b AxTrap", "1:"]]

private def intelUses (mac : Bool) : List Lines :=
  let one := ["    movq (%rsp), %rax", "    addq $16, %rsp", "    call AxResolveText"]
  let both := one ++ ["    movq %rdi, %r8"] ++ one
  let push := ["    subq $16, %rsp", "    movq %rax, (%rsp)"]
  let eq := both ++ ["    movq (%rdi), %rcx", "    cmpq (%r8), %rcx", "    jne 1f",
    "    leaq 8(%rdi), %rdi", "    leaq 8(%r8), %rsi", "    cld", "    repe cmpsb", "1:"]
  [both ++ ["    call AxJoinText"] ++ push,
   eq ++ ["    sete %al", "    movzbq %al, %rax"] ++ push,
   eq ++ ["    setne %al", "    movzbq %al, %rax"] ++ push,
   one ++ ["    movq (%rdi), %rax"] ++ push,
   ["    movq (%rsp), %rcx", "    addq $16, %rsp"] ++ one ++
    ["    cmpq (%rdi), %rcx", "    jae AxTrap", "    movzbq 8(%rdi,%rcx), %rax"] ++ push,
   one ++ ["    movq (%rdi), %rdx", "    addq $8, %rdi", "    movl $1, %esi",
    if mac then "    movq ___stdoutp@GOTPCREL(%rip), %rcx" else "    movq stdout@GOTPCREL(%rip), %rcx",
    "    movq (%rcx), %rcx", "    subq $16, %rsp", "    movq %rdx, (%rsp)",
    if mac then "    call _fwrite" else "    call fwrite",
    "    cmpq (%rsp), %rax", "    jne AxTrap", "    addq $16, %rsp"]]

def uses (arm mac : Bool) : List Lines := if arm then armUses mac else intelUses mac

def needed (lines : Lines) : Bool :=
  lines.any fun s => s.contains "AxResolveText" || s.contains "AxJoinText" ||
    s.contains "AxTextState" || s.contains "AxTextPool" || s.contains "AxTextFailure"

/-- In addition to the general indexed operands and length reads, check
the helper calls, descriptor access, byte copies and comparison loops. -/
def site (line : String) : Bool :=
  ["    bl AxResolveText", "    bl AxJoinText", "    call AxResolveText", "    call AxJoinText",
   "    ldp x5, x6, [x4]", "    ldr x5, [x5, #16]", "    ldr x3, [x8], #8",
   "    str x7, [x10], #8", "    ldrb w11, [x1], #1", "    ldrb w11, [x8], #1",
   "    strb w11, [x10], #1", "    str x6, [x2, #16]", "    str x9, [x4, #8]",
   "    str x2, [x4]", "    ldrb w4, [x1], #1", "    ldrb w5, [x8], #1",
   "    cmpq $32768, (%r10)", "    cmpq (%r10), %rax", "    movq 8(%r10), %rsi",
   "    cmpq %rsi, (%rdi)", "    movq (%r10), %rax", "    movq 8(%r10), %rdx",
   "    movq (%rdi), %rcx", "    movq (%r8), %r11", "    movq %r11, (%rdi)",
   "    rep movsb", "    movq (%r8), %rcx", "    movq %r9, 8(%r10)", "    incq (%r10)",
   "    cmpq (%r8), %rcx", "    repe cmpsb"].contains line

end Axiom.Native.Guards.TextWindows
