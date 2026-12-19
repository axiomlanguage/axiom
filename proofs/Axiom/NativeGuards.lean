import Axiom.NativeArena
import Axiom.NativeTextWindows
import Axiom.NativeWorkspaceWindows

/-!
# A translation check on actual native compiler assembly

This checks the exact output dialect of `compiler/arm.ax`, `x86.ax`,
`emit.ax`, `text.ax`, `runtime-text.ax`, `arena.ax`, `join.ax` and `grid.ax`. The compiler exercises cell reads and
writes, the text table and process arguments. A candidate access must match
one of the permitted instruction windows, including its unsigned branch.
When referenced, the sole AxCells declaration selects the unsigned check in
both ordinary operations and the workspace input helper. Other arenas
retain their own fixed bounds. The guard on a text index uses the number of emitted offset directives.
Programs using dynamic text must also supply the checked allocation,
resolver and join helpers, with each call in a complete operation window.
Workspace file and directory checks include the complete workspace-io.ax
helpers, selector, flags, read-only mode and argument, cell and byte guards.
List operations check the count and payload cursor before using either.
A constructor can use only literal groups from 0 through 31. A join
includes both source spans, the destination limit, copies and publication.
Grid operations include the descriptor guards and row and column checks,
or the complete initialization loop for a fresh or copied grid.

This is a syntactic property of the given lines. It does not decode machine
code, recognize arbitrary assembly spellings, resolve labels, verify the
loader or rule out control flow into the middle of a window. The semantic
models live separately in NativeMemory, NativeText, NativeArguments,
NativeArena and NativeGrid. CheckGuards.lean runs the checker on a .s file.
-/

namespace Axiom.Native.Guards

structure Platform where
  arm : Bool
  mac : Bool

def platform : String → Option Platform
  | "x86_64-linux" => some ⟨false, false⟩
  | "aarch64-linux" => some ⟨true, false⟩
  | "x86_64-macos" => some ⟨false, true⟩
  | "arm64-macos" => some ⟨true, true⟩
  | _ => none

abbrev Lines := List String

structure Window where
  before : Lines
  access : String
  after : Lines := []

private def symbol (mac : Bool) (name : String) := if mac then "_" ++ name else name

private def armBase (mac : Bool) (reg label : String) : Lines :=
  if mac then
    ["    adrp " ++ reg ++ ", " ++ label ++ "@PAGE",
     "    add " ++ reg ++ ", " ++ reg ++ ", " ++ label ++ "@PAGEOFF"]
  else
    ["    adrp " ++ reg ++ ", " ++ label,
     "    add " ++ reg ++ ", " ++ reg ++ ", :lo12:" ++ label]

private def armWindows (s : Storage.Layout) (mac : Bool) (texts : Nat) : List Window :=
  let pass := ["    b.lo 1f", "    b AxTrap", "1:"]
  let cells := [compareCells s true "x0"] ++ pass ++ armBase mac "x2" "AxCells"
  let args := armBase mac "x2" "AxArguments" ++ ["    ldp x1, x2, [x2]"]
  let argCheck := ["    cmp x0, x1", "    b.hs 1f"]
  let fetch := "    ldr x0, [x2, x0, lsl #3]"
  let table := ["    mov x2, #" ++ toString texts, "    cmp x0, x2"] ++
    pass ++ armBase mac "x1" "AxTexts"
  let index := "    ldr x0, [x1, x0, lsl #3]"
  let ptr := table ++ [index, "    add x1, x1, x0"]
  let bytes := "    ldr x2, [x1], #8"
  [⟨cells, fetch, []⟩,
   ⟨cells, "    str x1, [x2, x0, lsl #3]", []⟩,
   ⟨args ++ argCheck, fetch, []⟩,
   ⟨args ++ ["    cbz x0, 1f"] ++ argCheck, fetch, []⟩,
   ⟨args ++ argCheck ++ [fetch, "    stp x0, x3, [sp, #-16]!",
     "    bl " ++ symbol mac "strlen", "    ldp x1, x3, [sp], #16",
     "    cmp x3, x0", "    b.hs 2f"],
     "    ldrb w0, [x1, x3]",
     ["    b 3f", "1:  mov x0, #-2", "    b 3f", "2:  mov x0, #-1", "3:"]⟩,
   ⟨table, index, ["    add x1, x1, x0"]⟩,
   ⟨ptr, "    ldr x2, [x1]", []⟩,
   ⟨ptr, "    ldr x0, [x1]", []⟩,
   ⟨ptr, bytes, []⟩,
   ⟨ptr ++ [bytes, "    cmp x3, x2"] ++ pass, "    ldrb w0, [x1, x3]", []⟩]

private def intelWindows (s : Storage.Layout) (mac : Bool) (texts : Nat) : List Window :=
  let cells := [compareCells s false "%rax", "    jae AxTrap", "    leaq AxCells(%rip), %rdx"]
  let args := ["    cmpq AxArguments(%rip), %rax", "    jae 1f",
    "    movq AxArguments+8(%rip), %rdx"]
  let fetch := "    movq (%rdx,%rax,8), %rdi"
  let table := ["    cmpq $" ++ toString texts ++ ", %rax", "    jae AxTrap",
    "    leaq AxTexts(%rip), %rdi"]
  let index := "    addq (%rdi,%rax,8), %rdi"
  let ptr := table ++ [index]
  let bytes := "    cmpq (%rdi), %rcx"
  [⟨cells, "    movq (%rdx,%rax,8), %rax", []⟩,
   ⟨cells, "    movq %rcx, (%rdx,%rax,8)", []⟩,
   ⟨args, fetch, []⟩,
   ⟨args ++ [fetch, "    subq $16, %rsp", "    movq %rdi, (%rsp)",
     "    movq %rcx, 8(%rsp)", "    call " ++ symbol mac "strlen",
     "    movq (%rsp), %rdi", "    movq 8(%rsp), %rcx", "    addq $16, %rsp",
     "    cmpq %rax, %rcx", "    jae 2f"],
     "    movzbq (%rdi,%rcx), %rax",
     ["    jmp 3f", "1:  movq $-2, %rax", "    jmp 3f", "2:  movq $-1, %rax", "3:"]⟩,
   ⟨table, index, []⟩,
   ⟨ptr, "    movq (%rdi), %rax", []⟩,
   ⟨ptr, "    movq (%rdi), %rdx", []⟩,
   ⟨ptr, bytes, []⟩,
   ⟨ptr ++ [bytes, "    jae AxTrap"], "    movzbq 8(%rdi,%rcx), %rax", []⟩]

/-- Each window spans an entire list operation, including the result push.
Use the payload constants from the proved arena layout. A read permits a
full handle table, while a write must have a free slot. -/
private def armLists (mac : Bool) : List Lines :=
  let below := ["    b.lo 1f", "    b AxTrap", "1:"]
  let within := ["    b.ls 1f", "    b AxTrap", "1:"]
  let limit := toString ((Arena.payloadWords + 1) / 4096) ++ ", lsl #12"
  let directory := fun (allow : Lines) =>
    armBase mac "x1" "AxListCount" ++ armBase mac "x4" "AxLists" ++
    ["    ldr x2, [x1]", "    cmp x2, #8, lsl #12"] ++ allow ++
    ["    ldr w9, [x4, x2, lsl #2]", "    cmp x9, #" ++ limit] ++ below ++
    ["    add x10, x4, #" ++ toString (Arena.payloadBase / 4096) ++ ", lsl #12",
     "    add x10, x10, #" ++ toString (Arena.payloadBase % 4096)]
  let source := ["    ldr x3, [sp], #16", "    cmp x3, x2"] ++ below ++
    ["    add x3, x4, x3, lsl #2", "    ldp w5, w6, [x3]", "    cmp x6, x9"] ++ within ++
    ["    subs x6, x6, x5", "    b.hs 1f", "    b AxTrap", "1:", "    add x5, x10, x5, lsl #3"]
  let destination := ["    cmp x7, #" ++ limit] ++ below ++ ["    add x10, x10, x9, lsl #3"]
  let push := ["    str x0, [sp, #-16]!"]
  let publish := ["    add x3, x2, #1", "    str w7, [x4, x3, lsl #2]",
    "    str x3, [x1]", "    mov x0, x2"] ++ push
  let copy := ["    cbz x6, 2f", "1:", "    ldr x13, [x5], #8", "    str x13, [x10], #8",
    "    subs x6, x6, #1", "    b.ne 1b", "2:"]
  let join := directory below ++ source ++ ["    mov x11, x5", "    mov x12, x6"] ++ source ++
    ["    add x7, x9, x6", "    add x7, x7, x12"] ++ destination ++ copy ++
    ["    mov x5, x11", "    mov x6, x12"] ++ copy ++ publish
  let init := ["1:", "    ldr x0, [sp], #16", "    subs x3, x3, #1",
    "    str x0, [x10, x3, lsl #3]", "    b.ne 1b"]
  [directory within ++ source ++ ["    mov x0, x6"] ++ push,
   directory within ++ ["    ldr x8, [sp], #16"] ++ source ++ ["    cmp x8, x6"] ++
     below ++ ["    ldr x0, [x5, x8, lsl #3]"] ++ push, join] ++
    (List.range 32).map fun n => directory below ++
      ["    mov x3, #" ++ toString n, "    add x7, x9, x3"] ++ destination ++
      (if n == 0 then [] else init) ++ publish

private def intelLists : List Lines :=
  let limit := "    cmpq $" ++ toString (Arena.payloadWords + 1)
  let address := "    leaq " ++ toString Arena.payloadBase
  let directory := fun (branch : String) =>
    ["    leaq AxLists(%rip), %rdx", "    movq AxListCount(%rip), %rax",
     "    cmpq $32768, %rax", branch ++ " AxTrap", "    movl (%rdx,%rax,4), %r8d",
     limit ++ ", %r8", "    jae AxTrap"]
  let access := directory "    ja"
  let allocate := directory "    jae"
  let source := ["    movq (%rsp), %rsi", "    addq $16, %rsp", "    cmpq %rax, %rsi",
    "    jae AxTrap", "    movl 4(%rdx,%rsi,4), %ecx", "    movl (%rdx,%rsi,4), %esi",
    "    cmpq %r8, %rcx", "    ja AxTrap", "    subq %rsi, %rcx", "    jb AxTrap",
    address ++ "(%rdx,%rsi,8), %rsi"]
  let destination := [limit ++ ", %r9", "    jae AxTrap", address ++ "(%rdx,%r8,8), %rdi"]
  let push := ["    subq $16, %rsp", "    movq %rax, (%rsp)"]
  let publish := ["    movl %r9d, 4(%rdx,%rax,4)", "    incq AxListCount(%rip)"] ++ push
  let endWord := "    leaq (%r8,%rcx), %r9"
  let join := allocate ++ source ++ ["    movq %rsi, %r10", "    movq %rcx, %r11"] ++ source ++
    [endWord, "    addq %r11, %r9"] ++ destination ++
    ["    rep movsq", "    movq %r10, %rsi", "    movq %r11, %rcx", "    rep movsq"] ++ publish
  let init := ["1:", "    movq (%rsp), %r10", "    addq $16, %rsp",
    "    decq %rcx", "    movq %r10, (%rdi,%rcx,8)", "    jne 1b"]
  [access ++ source ++ ["    movq %rcx, %rax"] ++ push,
   access ++ ["    movq (%rsp), %rdi", "    addq $16, %rsp"] ++ source ++
     ["    cmpq %rcx, %rdi", "    jae AxTrap", "    movq (%rsi,%rdi,8), %rax"] ++ push, join] ++
    (List.range 32).map fun n => allocate ++ ["    movq $" ++ toString n ++ ", %rcx", endWord] ++
      destination ++ (if n == 0 then [] else init) ++ publish

/-- Also recognize the register-indirect and implicit accesses which
have no scaled index in their spelling. -/
private def listSite (line : String) : Bool :=
  ["    ldr x2, [x1]", "    ldp w5, w6, [x3]", "    ldr x13, [x5], #8",
   "    str x13, [x10], #8", "    str x3, [x1]", "    movq AxListCount(%rip), %rax",
   "    incq AxListCount(%rip)", "    rep movsq"].contains line

/-- Each grid rule starts with the two allocation counters and ends
after the operation, including its result push, if any. -/
private def armGrid (mac : Bool) (op : Nat) : Lines :=
  let below := ["    b.lo 1f", "    b AxTrap", "1:"]
  let within := ["    b.ls 1f", "    b AxTrap", "1:"]
  let beginGrid := armBase mac "x1" "AxGridCount" ++ armBase mac "x4" "AxGridMeta" ++
    armBase mac "x10" "AxGridData" ++ ["    ldp x2, x3, [x1]",
      "    cmp x2, #8, lsl #12"] ++ within ++ ["    cmp x3, #256, lsl #12"] ++ within
  let shape := ["    cbnz x5, 1f", "    b AxTrap", "1:",
    "    cmp x5, #256, lsl #12"] ++ within ++ ["    cbnz x6, 1f", "    b AxTrap", "1:",
      "    cmp x6, #256, lsl #12"] ++ within ++ ["    mul x12, x5, x6"]
  let allocation := ["    cmp x2, #8, lsl #12"] ++ below ++
    ["    add x14, x3, x12", "    cmp x14, #256, lsl #12"] ++ within ++
    ["    add x13, x4, x2, lsl #5", "    stp x5, x6, [x13]", "    str x3, [x13, #16]",
     "    add x15, x10, x3, lsl #3"] ++
    (if op = 34 then ["    add x11, x10, x11, lsl #3", "1:", "    ldr x9, [x11], #8"]
      else ["1:"]) ++ ["    str x9, [x15], #8", "    subs x12, x12, #1", "    b.ne 1b",
       "    mov x0, x2", "    add x2, x2, #1", "    stp x2, x14, [x1]"]
  let access := (if op = 33 then ["    ldr x9, [sp], #16"] else []) ++
    (if op = 32 ∨ op = 33 then ["    ldr x8, [sp], #16", "    ldr x7, [sp], #16"] else []) ++
    ["    ldr x0, [sp], #16", "    cmp x0, x2"] ++ below ++
    ["    add x13, x4, x0, lsl #5", "    ldp x5, x6, [x13]", "    ldr x11, [x13, #16]"] ++
    shape ++ ["    cmp x11, x3"] ++ below ++
    ["    sub x13, x3, x11", "    cmp x12, x13"] ++ within
  let atCell := ["    cmp x7, x5"] ++ below ++ ["    cmp x8, x6"] ++ below ++
    ["    madd x12, x8, x5, x7", "    add x12, x11, x12"]
  let body := match op with
    | 29 => ["    ldr x9, [sp], #16", "    ldr x6, [sp], #16", "    ldr x5, [sp], #16"] ++
        shape ++ allocation
    | 30 => access ++ ["    mov x0, x5"]
    | 31 => access ++ ["    mov x0, x6"]
    | 32 => access ++ atCell ++ ["    ldr x0, [x10, x12, lsl #3]"]
    | 33 => access ++ atCell ++ ["    str x9, [x10, x12, lsl #3]"]
    | _ => access ++ allocation
  beginGrid ++ body ++ (if op = 33 then [] else ["    str x0, [sp, #-16]!"])

private def intelGrid (op : Nat) : Lines :=
  let beginGrid := ["    movq AxGridCount(%rip), %rax", "    movq AxGridCount+8(%rip), %rcx",
    "    cmpq $32768, %rax", "    ja AxTrap", "    cmpq $1048576, %rcx", "    ja AxTrap"]
  let shape := ["    testq %rsi, %rsi", "    je AxTrap", "    cmpq $1048576, %rsi",
    "    ja AxTrap", "    testq %rdi, %rdi", "    je AxTrap", "    cmpq $1048576, %rdi",
    "    ja AxTrap", "    movq %rsi, %r11", "    imulq %rdi, %r11"]
  let descriptor := ["    shlq $5, %r8", "    leaq AxGridMeta(%rip), %rdx", "    addq %rdx, %r8"]
  let allocation := ["    cmpq $32768, %rax", "    jae AxTrap", "    movq %rcx, %r9",
    "    addq %r11, %r9", "    cmpq $1048576, %r9", "    ja AxTrap", "    movq %rax, %r8"] ++
    descriptor ++ ["    movq %rsi, (%r8)", "    movq %rdi, 8(%r8)", "    movq %rcx, 16(%r8)",
     "    leaq AxGridData(%rip), %rdx", "    shlq $3, %rcx", "    addq %rdx, %rcx"] ++
    (if op = 34 then ["    shlq $3, %r10", "    addq %rdx, %r10", "1:",
      "    movq (%r10), %rsi", "    addq $8, %r10"]
     else ["    movq (%rsp), %rsi", "    addq $48, %rsp", "1:"]) ++
    ["    movq %rsi, (%rcx)", "    addq $8, %rcx", "    decq %r11", "    jne 1b",
     "    movq %r9, AxGridCount+8(%rip)", "    incq AxGridCount(%rip)"]
  let access := (if op = 33 then ["    movq (%rsp), %r9", "    addq $16, %rsp"] else []) ++
    (if op = 32 ∨ op = 33 then
      ["    movq (%rsp), %rdi", "    movq 16(%rsp), %rsi", "    addq $32, %rsp"] else []) ++
    ["    movq (%rsp), %r8", "    addq $16, %rsp", "    cmpq %rax, %r8", "    jae AxTrap"] ++
    descriptor ++ ["    movq 16(%r8), %r10"] ++ (if op = 32 ∨ op = 33 then
      ["    movq %rsi, %rdx", "    movq %rdi, %rax"] else []) ++
    ["    movq (%r8), %rsi", "    movq 8(%r8), %rdi"] ++ shape ++
    ["    cmpq %rcx, %r10", "    jae AxTrap", "    subq %r10, %rcx",
     "    cmpq %rcx, %r11", "    ja AxTrap"]
  let atCell := ["    cmpq %rsi, %rdx", "    jae AxTrap", "    cmpq %rdi, %rax",
    "    jae AxTrap", "    imulq %rsi, %rax", "    addq %rdx, %rax", "    addq %r10, %rax",
    "    leaq AxGridData(%rip), %rdx"]
  let body := match op with
    | 29 => ["    movq 32(%rsp), %rsi", "    movq 16(%rsp), %rdi"] ++ shape ++ allocation
    | 30 => access ++ ["    movq %rsi, %rax"]
    | 31 => access ++ ["    movq %rdi, %rax"]
    | 32 => access ++ atCell ++ ["    movq (%rdx,%rax,8), %rax"]
    | 33 => access ++ atCell ++ ["    movq %r9, (%rdx,%rax,8)"]
    | _ => access ++ ["    addq %r10, %rcx"] ++ allocation
  beginGrid ++ body ++ (if op = 33 then [] else ["    subq $16, %rsp", "    movq %rax, (%rsp)"])

private def gridSite (line : String) : Bool :=
  ["    ldp x2, x3, [x1]", "    ldp x5, x6, [x13]", "    ldr x11, [x13, #16]",
   "    stp x5, x6, [x13]", "    str x3, [x13, #16]", "    ldr x9, [x11], #8",
   "    str x9, [x15], #8", "    stp x2, x14, [x1]", "    ldr x0, [x10, x12, lsl #3]",
   "    str x9, [x10, x12, lsl #3]", "    movq AxGridCount(%rip), %rax",
   "    movq AxGridCount+8(%rip), %rcx", "    movq 16(%r8), %r10", "    movq (%r8), %rsi",
   "    movq 8(%r8), %rdi", "    movq %rsi, (%r8)", "    movq %rdi, 8(%r8)",
   "    movq %rcx, 16(%r8)", "    movq (%r10), %rsi", "    movq %rsi, (%rcx)",
   "    movq %r9, AxGridCount+8(%rip)", "    incq AxGridCount(%rip)",
   "    movq (%rdx,%rax,8), %rax", "    movq %r9, (%rdx,%rax,8)"].contains line

private def focus (site : String → Bool) : Lines → Lines → List Window
  | _, [] => []
  | prior, line :: tail =>
    let rest := focus site (line :: prior) tail
    if site line then ⟨prior.reverse, line, tail⟩ :: rest else rest

/-- Include every indexed operand in this dialect plus each direct
length read. An unrecognized candidate fails the check. -/
def candidate (line : String) : Bool :=
  (line.contains ",%" && line.contains "(%") ||
  (line.contains "[" && (line.splitOn "[").tail.any (·.contains ", x")) ||
  listSite line || gridSite line || TextWindows.site line || WorkspaceWindows.site line ||
  ["    ldr x0, [x1]", "    ldr x2, [x1], #8",
   "    movq (%rdi), %rax", "    movq (%rdi), %rdx", "    cmpq (%rdi), %rcx",
   "    str x3, [x4]", "    ldr x0, [x4], #8", "    movq %rcx, (%rdx)", "    movq (%rdx), %rax",
   "    movq AxListCount(%rip), %r8"].contains line

def textHelpers (p : Platform) (n : Nat) : Lines :=
  ".text" :: TextWindows.helpers p.arm p.mac (armBase p.mac) n

def workspaceHelpers (p : Platform) (s : Storage.Layout) : Lines :=
  WorkspaceWindows.helpers s p.arm p.mac (armBase p.mac)

private def otherWindows (p : Platform) (s : Storage.Layout) (texts : Nat) : List Window :=
  (if p.arm then armWindows s p.mac texts else intelWindows s p.mac texts) ++
    (if p.arm then armLists p.mac else intelLists).flatMap (focus candidate []) ++
    ([29, 30, 31, 32, 33, 34].flatMap fun op =>
      focus gridSite [] (if p.arm then armGrid p.mac op else intelGrid op)) ++
    focus candidate [] (textHelpers p texts) ++
    (TextWindows.uses p.arm p.mac).flatMap (focus candidate []) ++
    focus candidate [] (workspaceHelpers p s) ++
    (WorkspaceWindows.uses p.arm p.mac).flatMap (focus candidate [])

open WorkspaceWindows in
/-- Only these two caller templates may reach the shared helper. Reserve
its call site even if another window later contains the same line. -/
def windows (p : Platform) (s : Storage.Layout) (texts : Nat) : List Window :=
  (otherWindows p s texts).filter (fun w => w.access != call p.arm) ++
    [0, 1].map (fun mode => ⟨arguments p.arm mode, call p.arm, result p.arm⟩)

/-- History is stored in reverse order, sharing the list as we advance. -/
def fits (prior : Lines) (line : String) (later : Lines) (w : Window) : Bool :=
  w.access == line && w.before.reverse.isPrefixOf prior && w.after.isPrefixOf later

def scan (rules : List Window) : Lines → Lines → Nat → Option Nat
  | _, [], _ => none
  | prior, line :: later, number =>
    if candidate line && !(rules.any (fits prior line later)) then some number
    else scan rules (line :: prior) later (number + 1)

def textCount (lines : Lines) : Nat :=
  lines.countP (·.startsWith "    .quad AxString")

def tableHeader (p : Platform) (n : Nat) : Lines :=
  [if p.mac then ".section __TEXT,__const" else ".section .rodata",
   ".p2align 3", "AxTexts:"] ++
  (if n = 0 then ["    .quad 0", ".text"] else
    (List.range n).map (fun i => "    .quad AxString" ++ toString i ++ " - AxTexts") ++
    [".p2align 3", "AxString0:"])

def cellDeclaration (mac : Bool) (s : Storage.Layout) : Lines :=
  if mac then [".zerofill __DATA,__bss,AxCells," ++ toString (Storage.bytes s) ++ ",3"]
  else ["AxCells:", "    .zero " ++ toString (Storage.bytes s)]

def cellSite (l : String) : Bool :=
  l == "AxCells:" || l.startsWith ".zerofill __DATA,__bss,AxCells,"

def atCells (lines : Lines) := lines.dropWhile (fun l => !cellSite l)

/-- A declaration on its own is not an access. An allocation is required
by any emitted address reference or the complete workspace service. -/
def needsCells (lines : Lines) : Bool :=
  WorkspaceWindows.needed lines || lines.any fun l => !cellSite l && l.contains "AxCells"

/-- Select templates for a listing that may refer to the cell array. -/
def layout (p : Platform) (lines : Lines) : Storage.Layout :=
  if (cellDeclaration p.mac .extended).isPrefixOf (atCells lines)
  then .extended else .standard

private def cellHeader (s : Storage.Layout) (mac arena grid used : Bool) : Lines :=
  let cells := if used then (if mac then [] else [".bss", ".p2align 3"]) ++ cellDeclaration mac s else []
  let lists := if mac then [".zerofill __DATA,__bss,AxListCount,8,3", ".zerofill __DATA,__bss,AxLists,8388608,3"]
    else [".bss", ".p2align 3", "AxListCount:", "    .zero 8", "AxLists:", "    .zero 8388608"]
  let grids := if mac then [".zerofill __DATA,__bss,AxGridCount,16,3",
    ".zerofill __DATA,__bss,AxGridMeta,1048576,3", ".zerofill __DATA,__bss,AxGridData,8388608,3"]
    else [".bss", ".p2align 3", "AxGridCount:", "    .zero 16",
      "AxGridMeta:", "    .zero 1048576", "AxGridData:", "    .zero 8388608"]
  (if arena then lists else []) ++ (if grid then grids else []) ++ cells

def cellsMatch (p : Platform) (lines : Lines) : Bool :=
  if needsCells lines then
    lines.countP cellSite == 1 &&
    (cellDeclaration p.mac (layout p lines)).isPrefixOf (atCells lines)
  else !(lines.any (·.contains "AxCells"))

private def hasMemory (p : Platform) (lines : Lines) (n : Nat) : Bool :=
  let header := cellHeader (layout p lines) p.mac (lines.any (·.contains "AxLists"))
    (lines.any (·.contains "AxGrid")) (needsCells lines) ++
    [if p.mac then ".globl _main" else ".globl main"]
  cellsMatch p lines &&
  if TextWindows.needed lines then
    (textHelpers p n ++ header).isPrefixOf (lines.dropWhile (· != ".text"))
  else header.isPrefixOf (lines.dropWhile (· != header.headD ""))

private def trap (p : Platform) : Lines :=
  if p.arm then ["AxTrap:", "    mov w0, #70", "    bl " ++ symbol p.mac "exit", "    brk #0"]
  else ["AxTrap:", "    movl $70, %edi", "    call " ++ symbol p.mac "exit", "    ud2"]

private def runtimeHeader (p : Platform) (lines : Lines) : Bool :=
  let start := lines.dropWhile (· != "AxTrap:")
  if WorkspaceWindows.needed lines then
    (trap p ++ workspaceHelpers p (layout p lines)).isPrefixOf start &&
    ["AxReadOnly:", "    .byte 114,0"].isPrefixOf (lines.dropWhile (· != "AxReadOnly:"))
  else (trap p).isPrefixOf start

def headers (p : Platform) (lines : Lines) (n : Nat) : Bool :=
  n ≤ 8192 && (tableHeader p n).isPrefixOf lines &&
  hasMemory p lines n &&
  runtimeHeader p lines &&
  lines.any candidate

/-- Failure is line zero for a missing header, or the first offending
one-based line. No result is success. -/
def check (p : Platform) (lines : Lines) : Option Nat :=
  let n := textCount lines
  if headers p lines n then scan (windows p (layout p lines) n) [] lines 1 else some 0

private theorem accepted_headers (p : Platform) (lines : Lines) (ok : check p lines = none) :
    headers p lines (textCount lines) := by
  unfold check at ok
  simp only at ok
  split at ok
  · assumption
  · contradiction

/-- The bound checked at text accesses agrees with a contiguous run
of numbered offset directives in the read-only header. -/
theorem checked_header (p : Platform) (lines : Lines) (ok : check p lines = none) :
    textCount lines ≤ 8192 ∧
    tableHeader p (textCount lines) <+: lines ∧ ∃ line ∈ lines, candidate line := by
  have h := accepted_headers p lines ok
  simp only [headers, Bool.and_eq_true, decide_eq_true_eq, List.isPrefixOf_iff_prefix,
    List.any_eq_true] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.2⟩

theorem checked_cells (p : Platform) (lines : Lines) (ok : check p lines = none) :
    cellsMatch p lines = true := by
  have h := accepted_headers p lines ok
  simp only [headers, hasMemory, Bool.and_eq_true] at h
  exact h.1.1.2.1

/-- Any use requires a single exact allocation of the same layout
as the ordinary access and workspace windows. -/
theorem checked_storage (p : Platform) (lines : Lines) (ok : check p lines = none)
    (used : needsCells lines = true) :
    lines.countP cellSite = 1 ∧
    cellDeclaration p.mac (layout p lines) <+: atCells lines := by
  simpa [cellsMatch, used, List.isPrefixOf_iff_prefix] using checked_cells p lines ok

theorem checked_absent (p : Platform) (lines : Lines) (ok : check p lines = none)
    (unused : needsCells lines = false) : ∀ l ∈ lines, l.contains "AxCells" = false := by
  simpa [cellsMatch, unused] using checked_cells p lines ok

/-- The byte directive uniquely determines which guard templates apply,
independently of list, grid and text allocations elsewhere in the file. -/
theorem declared_layout (p : Platform) (lines : Lines) (s : Storage.Layout)
    (seen : cellDeclaration p.mac s <+: atCells lines) : layout p lines = s := by
  obtain ⟨tail, eq⟩ := seen
  unfold layout
  rw [← eq]
  cases s with
  | extended => rw [if_pos (List.isPrefixOf_iff_prefix.mpr ⟨tail, rfl⟩)]
  | standard =>
    apply if_neg
    cases p.mac <;> simp [cellDeclaration, Storage.bytes, Storage.words, List.isPrefixOf] <;> decide

/-- A reference to a runtime text helper requires the complete storage,
trap, resolver and join routines for the actual literal count. -/
theorem checked_text_helpers (p : Platform) (lines : Lines) (ok : check p lines = none)
    (needed : TextWindows.needed lines) :
    textHelpers p (textCount lines) <+: lines.dropWhile (· != ".text") := by
  have h := accepted_headers p lines ok
  simp only [headers, Bool.and_eq_true] at h
  have memory := h.1.1.2
  simp only [hasMemory, needed, if_true, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at memory
  obtain ⟨rest, eq⟩ := memory.2
  exact ⟨_, by rw [← List.append_assoc]; exact eq⟩

/-- The checked helper body immediately follows the trap, and fdopen
uses the read-only mode string. Calls use their own access windows. -/
theorem checked_workspace_helpers (p : Platform) (lines : Lines) (ok : check p lines = none)
    (needed : WorkspaceWindows.needed lines) :
    (trap p ++ workspaceHelpers p (layout p lines)) <+: lines.dropWhile (· != "AxTrap:") ∧
    ["AxReadOnly:", "    .byte 114,0"] <+: lines.dropWhile (· != "AxReadOnly:") := by
  have h := accepted_headers p lines ok
  simp only [headers, Bool.and_eq_true] at h
  simpa only [runtimeHeader, needed, if_true, Bool.and_eq_true, List.isPrefixOf_iff_prefix]
    using h.1.2

private theorem scanned (rules : List Window) (prior before : Lines)
    (line : String) (after : Lines) (n : Nat)
    (ok : scan rules prior (before ++ line :: after) n = none)
    (site : candidate line) :
    ∃ w ∈ rules, fits (before.reverse ++ prior) line after w := by
  induction before generalizing prior n with
  | nil =>
    simp only [List.nil_append, scan] at ok
    split at ok
    · contradiction
    · next allowed =>
      simpa [site, List.any_eq_true] using allowed
  | cons x xs ih =>
    rw [List.cons_append, scan] at ok
    split at ok
    · contradiction
    · simpa using ih (x :: prior) (n + 1) ok

/-- For every decomposition at a candidate access, acceptance implies
the exact surrounding guard and branch instructions are present. -/
theorem checked_access (p : Platform) (lines before after : Lines) (line : String)
    (ok : check p lines = none) (atLine : lines = before ++ line :: after)
    (site : candidate line) :
    ∃ w ∈ windows p (layout p lines) (textCount lines), w.access = line ∧
      w.before <:+ before ∧ w.after <+: after := by
  unfold check at ok
  simp only at ok
  split at ok
  · subst lines
    obtain ⟨w, allowed, context⟩ := scanned _ [] before line after 1 ok site
    simp only [fits, List.append_nil, Bool.and_eq_true, beq_iff_eq,
      List.isPrefixOf_iff_prefix] at context
    exact ⟨w, allowed, context.1.1, by simpa using context.1.2, context.2⟩
  · contradiction

open WorkspaceWindows in
/-- An accepted direct call loads exactly three operands and a literal
mode, then pushes a single word. Matching a given source operation to
that literal still requires a corresponding instruction trace. -/
theorem checked_workspace_call (p : Platform) (lines before after : Lines)
    (ok : check p lines = none) (atCall : lines = before ++ call p.arm :: after) :
    ∃ mode, (mode = 0 ∨ mode = 1) ∧ arguments p.arm mode <:+ before ∧ result p.arm <+: after := by
  have site : candidate (call p.arm) := by
    cases p.arm <;> simp [candidate, WorkspaceWindows.site]
  obtain ⟨w, allowed, eq, left, right⟩ := checked_access p _ _ _ _ ok atCall site
  rcases List.mem_append.mp allowed with other | input
  · have different := (List.mem_filter.mp other).2
    simp [eq] at different
  · obtain ⟨mode, choice, rfl⟩ := List.mem_map.mp input
    exact ⟨mode, by simpa using choice, left, right⟩

end Axiom.Native.Guards
