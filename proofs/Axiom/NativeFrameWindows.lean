import Axiom.NativeGuards

/-!
# A check of the emitted frame and allocation counters

For each emitted AxFn label the checker reads the exact function entry,
including its stack size and argument copies. It requires all returns of
that function to follow the same retention policy. The selected pools
come from the allocation declarations. A complete loop save and reset
window may also move the counters. Isolated transfers are rejected.
This is a check of the emitter's spelling.
It cannot establish the type of a function, the meaning of unrecognized
instructions or whether a jump bypasses a required instruction.
-/

namespace Axiom.Native.Guards.Frames

structure Pools where
  lists : Bool
  grids : Bool
  texts : Bool

def pools (lines : Lines) : Pools :=
  ⟨lines.any (·.contains "AxLists"), lines.any (·.contains "AxGridMeta"),
    lines.any (·.contains "AxTextPool")⟩

def regions : List (String × Nat) :=
  [("AxListCount", 304), ("AxGridCount", 288), ("AxTextState", 272)]

def enabled (r : Pools) (offset : Nat) : Bool :=
  if offset == 304 then r.lists else if offset == 288 then r.grids else r.texts

private def arm (mac back loop : Bool) (name : String) (offset : Nat) : Lines :=
  let base := if mac then ["    adrp x9, " ++ name ++ "@PAGE",
    "    add x9, x9, " ++ name ++ "@PAGEOFF"]
    else ["    adrp x9, " ++ name, "    add x9, x9, :lo12:" ++ name]
  let single := offset == 304
  let registers := if single then "x11, xzr" else "x11, x12"
  let stack := registers ++ (if loop then s!", [sp, #{304 - offset}]"
    else s!", [x29, #-{offset}]")
  base ++ if back then ["    ldp " ++ stack,
    if single then "    str x11, [x9]" else "    stp x11, x12, [x9]"]
  else [if single then "    ldr x11, [x9]" else "    ldp x11, x12, [x9]",
    "    stp " ++ stack]

private def intel (back loop : Bool) (name : String) (offset : Nat) : Lines :=
  let memory := [name ++ "(%rip)", name ++ "+8(%rip)"]
  let stack := if loop then [s!"{304 - offset}(%rsp)", s!"{312 - offset}(%rsp)"]
    else [s!"-{offset}(%rbp)", s!"-{offset - 8}(%rbp)"]
  let regs := if offset == 304 then ["%r11"] else ["%r11", "%r10"]
  let moves := fun (fromList toList : Lines) =>
    List.zipWith (fun a b => "    movq " ++ a ++ ", " ++ b) fromList toList
  moves (if back then stack else memory) regs ++ moves regs (if back then memory else stack)

def transfer (p : Platform) (r : Pools) (back : Bool) (loop : Bool := false) : Lines :=
  regions.flatMap fun (name, offset) =>
    if !enabled r offset then []
    else if p.arm then arm p.mac back loop name offset else intel back loop name offset

def frame (p : Platform) : Lines :=
  if p.arm then
    ["    stp x29, x30, [sp, #-16]!", "    mov x29, sp", "    subs x19, x19, #1",
     "    b.pl 1f", "    b AxTrap", "1:", "    sub sp, sp, #304"]
  else ["    pushq %rbp", "    movq %rsp, %rbp", "    decq %r15", "    js AxTrap",
    "    subq $304, %rsp"]

def arguments (p : Platform) (arity : Nat) : Lines :=
  (List.range arity).flatMap fun i =>
    let src := 16 * (arity - i)
    let dst := 8 * (i + 1)
    if p.arm then [s!"    ldr x0, [x29, #{src}]", s!"    stur x0, [x29, #-{dst}]"]
    else [s!"    movq {src}(%rbp), %rax", s!"    movq %rax, -{dst}(%rbp)"]

def prologue (p : Platform) (r : Pools) (arity : Nat) (reuse : Bool) : Lines :=
  frame p ++ arguments p arity ++ if reuse then transfer p r false else []

def finish (p : Platform) : Lines :=
  if p.arm then ["    add x19, x19, #1", "    mov sp, x29",
    "    ldp x29, x30, [sp], #16", "    ret"]
  else ["    incq %r15", "    leave", "    ret"]

def epilogue (p : Platform) (r : Pools) (reuse : Bool) : Lines :=
  (if p.arm then ["    ldr x0, [sp], #16"] else ["    movq (%rsp), %rax", "    addq $16, %rsp"]) ++
  (if reuse then transfer p r true else []) ++ finish p

def reserved (p : Platform) : Lines :=
  let all : Pools := ⟨true, true, true⟩
  transfer p all false ++ transfer p all true ++ finish p ++ [(frame p).getLastD ""]

def pieces (body : Lines) : List Lines :=
  body.splitBy fun prev _ => prev != "    ret"

/-- A save precedes the entry label. Back edges revisit only the reset.
The exit resets and pops. An early return may split a pair across
pieces, but no transfer may straddle a return. -/
def loopEvents (p : Platform) (r : Pools) (parts : List Lines) (forbidden : Lines) :
    Option (List (String × Nat)) := do
  let push := if p.arm then "    sub sp, sp, #48" else "    subq $48, %rsp"
  let pop := if p.arm then "    add sp, sp, #48" else "    addq $48, %rsp"
  let save := transfer p r false true
  let reset := transfer p r true true
  let mut exits : Lines := []
  let mut events := []
  for part in parts do
    let mut rest := part
    for _ in part do
      let line :: tail := rest | break
      if line == push then
        guard (save.isPrefixOf tail && exits.length < 48)
        let label :: more := tail.drop save.length | none
        let id ← ((label.drop 3).dropEnd 1).toString.toNat?
        guard (0 < id && id < 62324 && label == s!"AxL{id}:" && reset.isPrefixOf more)
        exits := s!"AxL{id+1}:" :: exits
        events := (label, 2) :: events
        rest := more.drop reset.length
      else if exits.head? == some line then
        guard (reset.isPrefixOf tail && tail[reset.length]? == some pop)
        exits := exits.drop 1
        events := (line, 1) :: events
        rest := tail.drop (reset.length + 1)
      else
        guard (!forbidden.contains line)
        if line.startsWith "AxL" && line.endsWith ":" then
          events := (line, 0) :: events
        rest := tail
    guard rest.isEmpty
  guard exits.isEmpty
  return events.reverse

def suffixFor (p : Platform) (r : Pools) (reuse : Bool) (part : Lines) :=
  if part.getLastD "" == "    ret" then epilogue p r reuse else []

def bodyWindows (p : Platform) (r : Pools) (reuse : Bool) (parts : List Lines) :=
  let all : Pools := ⟨true, true, true⟩
  let forbidden := reserved p ++ transfer p all false true ++ transfer p all true true
  let cores := parts.map fun part => part.take (part.length - (suffixFor p r reuse part).length)
  loopEvents p r cores forbidden

def accepts (p : Platform) (r : Pools) (code : Lines) (arity : Nat) (reuse : Bool) : Bool :=
  let start := prologue p r arity reuse
  let parts := pieces (code.drop start.length)
  start.isPrefixOf code &&
    (parts.all (fun part => (suffixFor p r reuse part).isSuffixOf part) &&
     (bodyWindows p r reuse parts).isSome)

def arities := [1, 2, 3, 4, 5, 6]

def valid (p : Platform) (r : Pools) (code : Lines) : Bool :=
  arities.any fun n => [true, false].any fun reuse => accepts p r code n reuse

def routines (lines : Lines) : List Lines :=
  (lines.dropWhile (fun s => !s.startsWith "AxFn")).splitBy fun _ next => !next.startsWith "AxFn"

def checkFrames (p : Platform) (lines : Lines) : Bool :=
  let r := pools lines
  let fs := routines lines
  !fs.isEmpty && fs.all fun f => valid p r f.tail

theorem approved_entry (p : Platform) (lines f : Lines)
    (ok : checkFrames p lines) (member : f ∈ routines lines) :
    ∃ n ∈ arities, ∃ reuse, accepts p (pools lines) f.tail n reuse := by
  simp only [checkFrames, Bool.and_eq_true, List.all_eq_true] at ok
  have h := ok.2 f member
  simp only [valid, List.any_eq_true] at h
  obtain ⟨n, range, reuse, _, good⟩ := h
  exact ⟨n, range, reuse, good⟩

theorem paired_return (p : Platform) (r : Pools) (code part : Lines)
    (arity : Nat) (reuse : Bool) (ok : accepts p r code arity reuse)
    (piece : part ∈ pieces (code.drop (prologue p r arity reuse).length))
    (endLine : part.getLastD "" = "    ret") :
    prologue p r arity reuse <+: code ∧ epilogue p r reuse <:+ part ∧
    (bodyWindows p r reuse (pieces (code.drop (prologue p r arity reuse).length))).isSome = true := by
  simp only [accepts, Bool.and_eq_true, List.isPrefixOf_iff_prefix, List.all_eq_true] at ok
  refine ⟨ok.1, ?_, ok.2.2⟩
  simpa only [suffixFor, endLine, beq_self_eq_true, if_true, List.isSuffixOf_iff_suffix]
    using ok.2.1 part piece

theorem frame_size (p : Platform) (r : Pools) (code : Lines)
    (arity : Nat) (reuse : Bool) (ok : accepts p r code arity reuse) :
    frame p <+: code := by
  simp only [accepts, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at ok
  obtain ⟨tail, eq⟩ := ok.1
  rw [← eq, prologue]
  simp only [List.append_assoc]
  exact ⟨_, rfl⟩

end Axiom.Native.Guards.Frames
