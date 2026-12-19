import Axiom.NativeGridSum
import Axiom.NativeDomainReader
import Axiom.NativeOrigin
import Axiom.NativeIndexing
import Axiom.NativeDriver
import Axiom.NativeBodyReader
import Axiom.NativeExpressionOrder
import Axiom.Rests
import Lean

/-!
# Check rsSlot, bodyOpener, skipRight, domainRank, deltaWeight, countCall, assemblyWord, targetMode and gridPlus in two linked Axiom compilers

AXIOM_SLOTS points to a directory with compiler.flow, arm64/axiomc and
x86_64/axiomc. Use project builds from the same sources. The loader trusts
nm for local symbols, parses the executable mapping and brings the bytes
into Lean as literals. The kernel compares them with both encodings.
-/
namespace Axiom.Native.RustSlots

-- Read the exact function independently of the native parser. Only the
-- five integer literals vary. Keep every operator and branch in place.
structure SlotSource where
  lower : Int
  upper : Int
  error : Int
  base : Int
  stride : Int

def SlotSource.evaluate (s : SlotSource) (x : Int) : Outcome :=
  if x < s.lower ∨ x ≥ s.upper then .diagnostic s.error
  else .returned (s.base + s.stride * x)

def readSlot (text : String) : Option SlotSource := do
  let [_, body] := text.splitOn "\nrsSlot: Integer -> Integer ! {Terminal, Storage} = {\n"
    | none
  let bind :: check :: result :: close :: stop :: _ := body.splitOn "\n" | none
  guard (bind.trimAscii.toString == "id in Integer => {" && close.trimAscii.toString == "}" && stop == "}")
  let ["if", "id", "<", lo, "or", "id", ">=", hi, "{", "return", diag, "}"] :=
    check.trimAscii.toString.splitOn " " | none
  let ["return", base, "+", width, "*", "id"] := result.trimAscii.toString.splitOn " " | none
  let ["fail", arg] := diag.splitOn "(" | none
  let [code, ""] := arg.splitOn ")" | none
  return ⟨← lo.toInt?, ← hi.toInt?, ← code.toInt?, ← base.toInt?, ← width.toInt?⟩

open Lean Elab Term in
elab "slotSource" : term => do
  let text ← IO.FS.readFile "../compiler/rust-plan.ax"
  let some src := readSlot text | throwError "unsupported rsSlot source"
  return mkApp5 (mkConst ``SlotSource.mk) (toExpr src.lower) (toExpr src.upper)
    (toExpr src.error) (toExpr src.base) (toExpr src.stride)

def definitionInAxiom : SlotSource := slotSource

theorem source_equation (id : Int) : definitionInAxiom.evaluate id = source id := by
  simp [definitionInAxiom, SlotSource.evaluate, source]

-- Check the complete definition, including the order of the three tests.
-- This reader accepts only this shape and reads the constants from Axiom.
structure OpeningSource where
  a : Int
  b : Int
  c : Int

def OpeningSource.evaluate (s : OpeningSource) (k : Int) : Outcome :=
  .returned (if k = s.a ∨ k = s.b ∨ k = s.c then 1 else 0)

def readOpening (text : String) : Option OpeningSource := do
  let [_, body] := text.splitOn "\nbodyOpener: Integer -> Bool ! {} = {\n" | none
  let line :: "}" :: _ := body.splitOn "\n" | none
  let ["k","in","Integer","=>","{","return","k","==",a,"or","k","==",b,"or","k","==",c,"}"] :=
    line.trimAscii.toString.splitOn " " | none
  return ⟨← a.toInt?, ← b.toInt?, ← c.toInt?⟩

open Lean Elab Term in
elab "openingSource" : term => do
  let text ← IO.FS.readFile "../compiler/body-reader.ax"
  let some src := readOpening text | throwError "unsupported bodyOpener source"
  return mkApp3 (mkConst ``OpeningSource.mk) (toExpr src.a) (toExpr src.b) (toExpr src.c)

def openingInAxiom : OpeningSource := openingSource

theorem opening_equation (k : Int) : openingInAxiom.evaluate k = BodyReader.answer k := by
  simp [openingInAxiom, OpeningSource.evaluate, BodyReader.answer]

-- All operands are variables. Accept exactly the two branches that
-- implement reduced addition without first computing an unchecked sum.
open Lean Elab Term in
elab "gridSumSource" : term => do
  let text ← IO.FS.readFile "../compiler/number-grid.ax"
  let [_, body] := text.splitOn "\ngridPlus: (Integer, Integer, Integer) -> Integer ! {} = {\n"
    | throwError "missing or duplicate gridPlus signature"
  let rows := (body.splitOn "\n").take 5 |>.map (fun s => s.trimAscii.toString)
  unless rows == ["(a, b, m) in (Integer, Integer, Integer) => {",
      "if a >= m - b { return a - (m - b) }", "return a + b", "}", "}"] do
    throwError "unsupported gridPlus source"
  elabTerm (← `((fun (a b m : Int) => if a ≥ m-b then a - (m-b) else a+b))) none

def sumInAxiom : Int → Int → Int → Int := gridSumSource

theorem sum_equation (a b m : Int) : sumInAxiom a b m = Gallery.add a b m := by rfl

-- Two decisions have this shape. Parse the exact comparisons as well as
-- the three input constants and their three possible return values.
def readDecision (text name arg op1 op2 op3 : String) : Option (Int × Int × Int × Nat × Nat × Nat) := do
  let [_, body] := text.splitOn ("\n" ++ name ++ ": Integer -> Integer ! {} = {\n") | none
  let bind :: first :: second :: last :: close :: "}" :: _ :=
    (body.splitOn "\n").map (fun line => line.trimAscii.toString) | none
  guard (bind == arg ++ " in Integer => {" && close == "}")
  let ["if",lhs,test,a,"{","return",x,"}"] := first.splitOn " " | none
  let ["if",left,lo,b,"or",right,hi,c,"{","return",y,"}"] := second.splitOn " " | none
  guard (lhs == arg && left == arg && right == arg && test == op1 && lo == op2 && hi == op3)
  let ["return",z] := last.splitOn " " | none
  return (← a.toInt?, ← b.toInt?, ← c.toInt?, ← x.toNat?, ← y.toNat?, ← z.toNat?)

open Lean Elab Term in
elab "rankSource" : term => do
  let text ← IO.FS.readFile "../compiler/domain-reader.ax"
  let some src := readDecision text "domainRank" "op" "==" "==" "==" | throwError "unsupported domainRank source"
  return toExpr src

def rankInAxiom (op : Int) : Nat :=
  let (a,b,c,x,y,z) : Int × Int × Int × Nat × Nat × Nat := rankSource
  if op = a then x else if op = b ∨ op = c then y else z

theorem rank_equation (op : Int) : rankInAxiom op = DomainReader.rank op := by rfl

-- Check the word positions independently of commandWord, then read the actual
-- bounds and operators of assemblyWord. The runtime argument scan is separate.
def readAssembly (text : String) : Option (Int × Int) := do
  let [_, tail] := text.splitOn "let names = \"" | none
  let names :: _ := tail.splitOn "\"\n" | none
  let words := names.splitOn " "
  guard (words.length == 58 && words.eraseDups.length == words.length)
  guard ((words.drop 5).take 4 == ["x86_64-linux", "aarch64-linux", "x86_64-macos", "arm64-macos"])
  guard (words[37]? == some "wasm32" && (words.drop 52).take 2 == ["x86_64-linux-elf","aarch64-linux-elf"])
  guard (words.drop 56 == ["driver","."])
  let [_, body] := text.splitOn "\nassemblyWord: Integer -> Bool ! {} = {\n" | none
  let row :: "}" :: _ := body.splitOn "\n" | none
  let ["word","in","Integer","=>","word",">=",lo,"and","word","<",hi] :=
    row.trimAscii.toString.splitOn " " | none
  return (← lo.toInt?, ← hi.toInt?)

open Lean Elab Term in
elab "assemblySource" : term => do
  let text ← IO.FS.readFile "../compiler/command.ax"
  let some src := readAssembly text | throwError "unsupported assemblyWord or command table"
  return toExpr src

def assemblyInAxiom (word : Int) : Int :=
  let (lo, hi) : Int × Int := assemblySource
  if lo ≤ word ∧ word < hi then 1 else 0

theorem assembly_equation (word : Int) : assemblyInAxiom word = Driver.accepts word := by rfl

-- Keep the call in the source model. The command table and the body
-- of the predicate are already checked by assemblySource above.
open Lean Elab Term in
elab "modeSource" : term => do
  let text ← IO.FS.readFile "../compiler/command.ax"
  let [_, body] := text.splitOn "\ntargetMode: Integer -> Integer ! {} = {\n"
    | throwError "missing or duplicate targetMode signature"
  let rows := (body.splitOn "\n").take 7 |>.map (fun s => s.trimAscii.toString)
  unless rows == ["word in Integer => {", "if word == 38 { return 18 }",
      "if word == 53 or word == 54 { return word - 40 }",
      "if not assemblyWord(word) { return 0 }", "return word - 5", "}", "}"] do
    throwError "unsupported targetMode source"
  elabTerm (← `(fun word : Int =>
    if word = 38 then 18 else if word = 53 ∨ word = 54 then word - 40
    else if assemblyInAxiom word = 0 then 0 else word - 5)) none

def modeInAxiom : Int → Int := modeSource

theorem mode_equation (word : Int) : modeInAxiom word = Driver.TargetMode.select word := by rfl

-- Both parameter names and all comparisons are part of the check.
def readCount (sourceText : String) : Option (Int × Int × Int) := do
  let [_, body] := sourceText.splitOn "\ncountCall: (Integer, Integer) -> Bool ! {} = {\n" | none
  let line :: "}" :: _ := body.splitOn "\n" | none
  let ["(id,", "local)", "in", "(Integer,", "Integer)", "=>", "id", "==", word,
       "and", "local", ">=", lo, "and", "local", "<", hi] :=
    line.trimAscii.toString.splitOn " " | none
  return (← word.toInt?, ← lo.toInt?, ← hi.toInt?)

open Lean Elab Term in
elab "countSource" : term => do
  let text ← IO.FS.readFile "../compiler/expression-order.ax"
  let some src := readCount text | throwError "unsupported countCall source"
  return toExpr src

def countInAxiom (id ty : Int) : Int :=
  let (word, lo, hi) : Int × Int × Int := countSource
  if id = word ∧ lo ≤ ty ∧ ty < hi then 1 else 0

theorem count_equation (id ty : Int) : countInAxiom id ty = Indexing.countCall id ty := by rfl

open Lean Elab Term in
elab "weightSource" : term => do
  let text ← IO.FS.readFile "../compiler/delta-index.ax"
  let some src := readDecision text "deltaWeight" "c" ">=" "<" ">=" |
    throwError "unsupported deltaWeight source"
  return toExpr src

def weightInAxiom (c : Int) : Nat :=
  let (a,b,d,x,y,z) : Int × Int × Int × Nat × Nat × Nat := weightSource
  if c ≥ a then x else if c < b ∨ c ≥ d then y else z

theorem weight_equation (c : Int) : weightInAxiom c = Origin.charge c := by rfl

-- This syntax reader does not use the Axiom compiler under test.
-- Only the two scanner numbers may vary.
def readShort (text : String) : Option (Int × Int) := do
  let [_, body] := text.splitOn "\nskipRight: (Integer, Bool) -> Bool ! {} = {\n" | none
  let bind :: line :: close :: "}" :: _ := body.splitOn "\n" | none
  guard (bind.trimAscii.toString == "(op, left) in (Integer, Bool) => {" && close.trimAscii.toString == "}")
  let ["return","(op","==",a,"and","left)","or","(op","==",b,"and","not","left)"] :=
    line.trimAscii.toString.splitOn " " | none
  return (← a.toInt?, ← b.toInt?)

open Lean Elab Term in
elab "shortSource" : term => do
  let text ← IO.FS.readFile "../compiler/expression-order.ax"
  let some (a,b) := readShort text | throwError "unsupported skipRight source"
  return toExpr (a,b)

def shortInAxiom (op : Int) (left : Bool) :=
  let (a,b) : Int × Int := shortSource
  (op == a && left) || (op == b && !left)

theorem short_equation (op : Int) (left : Bool) :
    shortInAxiom op left = ExpressionOrder.short op left := by rfl

private def ensure (p : Bool) (message : String) : IO Unit := do
  unless p do throw (IO.userError message)

private def little (data : ByteArray) (atByte width : Nat) : IO Nat := do
  ensure (atByte + width ≤ data.size) "short image"
  let mut v := 0
  for i in [:width] do v := 256 * v + data[atByte + width - i - 1]!.toNat
  return v

-- Locate the complete function in a single executable segment.
private def mapping (data : ByteArray) (arm : Bool) (pc limit : Nat) : IO (Nat × Bool) := do
  let word := fun p => little data p 4
  let wide := fun p => little data p 8
  let darwin := (← word 0) == 0xfeedfacf
  let mut cursor := 32
  let mut count := 0
  let mut stride := 0
  if darwin then
    ensure ((← word 4) == (if arm then 0x0100000c else 0x01000007) &&
      (← word 12) == 2) "wrong Mach-O CPU or file type"
    count ← word 16
  else
    ensure ((← word 0) == 0x464c457f && (← little data 4 2) == 258 &&
      (← little data 18 2) == (if arm then 183 else 62) &&
      [2, 3].contains (← little data 16 2)) "wrong ELF CPU or file type"
    cursor ← wide 32
    count ← little data 56 2
    stride ← little data 54 2
    ensure (stride ≥ 56) "short ELF program header"
  ensure (count ≤ 4096 && pc < limit && limit - pc ≤ 1024) "bad function extent"
  let mut found := none
  for _ in [:count] do
    let kind ← word cursor
    if darwin then
      stride ← word (cursor + 4)
      ensure (stride ≥ 8) "non-advancing load command"
    if kind == (if darwin then 25 else 1) then
      let executable ← if darwin then do pure (((← word (cursor+60)) / 4) % 2 == 1)
        else do pure ((← word (cursor+4)) % 2 == 1)
      let base ← wide (cursor + (if darwin then 24 else 16))
      let start ← wide (cursor + (if darwin then 40 else 8))
      let size ← wide (cursor + (if darwin then 48 else 32))
      if executable && base ≤ pc && limit ≤ base + size then
        ensure (found.isNone && start + size ≤ data.size) "bad executable segment"
        found := some (start + (pc - base))
    cursor := cursor + stride
  let some offset := found | throw (IO.userError "function outside executable segments")
  return (offset, !darwin && !arm)

private def symbol (lines : List String) (name : String) : IO Nat := do
  let [line] := lines.filter (·.endsWith (" " ++ name))
    | throw (IO.userError s!"missing or repeated {name}")
  let addr := (line.takeWhile (· != ' ')).toString
  ensure (addr.length == 16) "expected 64-bit nm output"
  let mut result := 0
  for c in addr.toList do
    let some digit := "0123456789abcdef".toList.idxOf? c.toLower
      | throw (IO.userError "unexpected address")
    result := result * 16 + digit
  return result

private def operations (rows : Array String) (start stop : Nat) : IO (Array (List Nat)) := do
  let mut code := #[]
  for row in rows.extract start stop do
    let [op,a,b,owner,_,_] := row.splitOn " " | throw (IO.userError "malformed row")
    let some fields := [op,a,b,owner].mapM String.toNat? | throw (IO.userError "bad operand")
    code := code.push fields
  return code

private def nextFunction (rows : Array String) (start : Nat) : IO Nat := do
  let mut next := start
  while next < rows.size && !rows[next]!.startsWith "11 " do next := next + 1
  ensure (next < rows.size) "missing next function"
  let some limit := ((rows[next]!.splitOn " ")[1]!).toNat? | throw (IO.userError "bad function ID")
  return limit

-- Both predicates have a unique instruction trace. Branch labels may
-- vary between builds. Check their distinctness, definitions and uses.
-- The diagnostic link field is unused for both routines.
private def predicateIds (decision : Bool) (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  let size := if decision then 27 else 24
  for p in [:rows.size + 1 - size] do
    if !rows[p]!.startsWith "11 " || !rows[p+size-1]!.startsWith "12 " then continue
    if decision then
      if !rows[p+2]!.startsWith "1 317 " || !rows[p+15]!.startsWith "1 316 " then continue
    else
      if !rows[p+2]!.startsWith "1 40 " || !rows[p+10]!.startsWith "1 91 " ||
          !rows[p+19]!.startsWith "1 123 " then continue
    let code ← operations rows p (p + size)
    let field := fun (n : Nat) => (code[n]!)[1]!
    let id := field 0
    let ops : List (Nat × Nat × Nat) ← if decision then do
      let a := field 5
      let b := field 12
      let c := field 18
      ensure (a != b && a != c && b != c) "aliased decision labels"
      pure [(11,id,2), (6,0,0), (1,317,0), (2,256,0), (8,0,0), (3,a,0), (9,0,0),
        (6,1,0), (4,a,0), (8,0,0), (1,0,0), (2,256,0), (3,b,0), (9,0,0),
        (6,0,0), (1,316,0), (2,256,0), (8,0,0), (3,c,0), (9,0,0), (6,1,0),
        (1,0,0), (2,256,0), (4,c,0), (4,b,0), (13,0,0), (12,0,0)]
    else do
      let left := field 7
      let right := field 16
      ensure (left != right) "aliased opening labels"
      pure [(11,id,1), (6,0,0), (1,40,0), (2,256,0), (8,0,0), (1,0,0),
        (2,256,0), (3,left,0), (9,0,0), (6,0,0), (1,91,0), (2,256,0), (4,left,0),
        (8,0,0), (1,0,0), (2,256,0), (3,right,0), (9,0,0), (6,0,0), (1,123,0),
        (2,256,0), (4,right,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,a,b) => [op,a,b,id]) "unexpected predicate instructions"
    ensure answer.isNone "ambiguous predicate routine"
    answer := some (id, id, ← nextFunction rows (p + size))
  let some result := answer | throw (IO.userError "missing predicate trace")
  return result

-- Determine the two function IDs from the compiler's instruction
-- trace. Names and absolute branch labels can change between builds.
private def ids (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [20:rows.size-6] do
    if !rows[p]!.startsWith "1 1110000 " || !rows[p+1]!.startsWith "1 8 " then continue
    let code ← operations rows (p - 20) (p + 7)
    let field := fun (n : Nat) => (code[n]!)[1]!
    let id := field 0
    let low := field 13
    let done := field 17
    let mid := field 7
    let bad := field 15
    ensure (low != done && done != mid && mid != low && id != bad) "aliased flow labels"
    let ops := [(11,id,1), (6,0,0), (1,301,0), (2,60,0), (8,0,0), (1,0,0),
      (2,256,0), (3,mid,0), (9,0,0), (6,0,0), (1,8192,0), (2,259,0), (4,mid,0),
      (3,low,0), (1,49,0), (14,bad,1), (13,0,0), (5,done,0), (4,low,0), (4,done,0),
      (1,1110000,0), (1,8,0), (6,0,0), (2,42,0), (2,43,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,a,b) => [op,a,b,id]) "unexpected slot instructions"
    ensure answer.isNone "ambiguous slot routine"
    answer := some (id, bad, ← nextFunction rows (p + 7))
  let some result := answer | throw (IO.userError "missing slot trace")
  return result

private def decisionIds (weight : Bool) (flow : String) : IO (Nat × Nat × Nat) := do
  let name := if weight then "deltaWeight" else "domainRank"
  let (x,y,z,op1,op2,op3,first,second) := if weight then
    (240,128,192,259,60,259,2,1) else (124,38,92,256,256,256,1,2)
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 30] do
    if !rows[p]!.startsWith "11 " || !rows[p+30]!.startsWith "12 " ||
        !rows[p+2]!.startsWith s!"1 {x} " || !rows[p+11]!.startsWith s!"1 {y} " ||
        !rows[p+19]!.startsWith s!"1 {z} " then continue
    let code ← operations rows p (p + 31)
    let field := fun (n : Nat) => (code[n]!)[1]!
    let id := field 0
    let a := field 4
    let b := field 7
    let c := field 16
    let d := field 22
    let e := field 25
    ensure ([a,b,c,d,e].eraseDups.length == 5) s!"aliased {name} labels"
    let ops := [(11,id,1), (6,0,0), (1,x,0), (2,op1,0), (3,a,0), (1,first,0), (13,0,0),
      (5,b,0), (4,a,0), (4,b,0), (6,0,0), (1,y,0), (2,op2,0), (8,0,0), (1,0,0),
      (2,256,0), (3,c,0), (9,0,0), (6,0,0), (1,z,0), (2,op3,0), (4,c,0), (3,d,0),
      (1,second,0), (13,0,0), (5,e,0), (4,d,0), (4,e,0), (1,0,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,a,b) => [op,a,b,id]) s!"unexpected {name} instructions"
    ensure answer.isNone s!"ambiguous {name} routine"
    answer := some (id, id, ← nextFunction rows (p + 31))
  let some result := answer | throw (IO.userError s!"missing {name} trace")
  return result

private def assemblyIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 12] do
    if !rows[p]!.startsWith "11 " || !rows[p+12]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "1 6 " || !rows[p+8]!.startsWith "1 10 " then continue
    let code ← operations rows p (p + 13)
    let id := (code[0]!)[1]!
    let stop := (code[5]!)[1]!
    let ops := [(11,id,1), (6,0,0), (1,6,0), (2,259,0), (8,0,0), (3,stop,0),
      (9,0,0), (6,0,0), (1,10,0), (2,60,0), (4,stop,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,x,y) => [op,x,y,id]) "unexpected assemblyWord instructions"
    ensure answer.isNone "ambiguous assemblyWord routine"
    answer := some (id, id, ← nextFunction rows (p + 13))
  let some result := answer | throw (IO.userError "missing assemblyWord trace")
  return result

private def modeIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  let (assembly, _, _) ← assemblyIds flow
  for p in [:rows.size - 44] do
    if !rows[p]!.startsWith "11 " || !rows[p+44]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "1 38 " || !rows[p+11]!.startsWith "1 53 " then continue
    let code ← operations rows p (p + 45)
    let field := fun (n : Nat) => (code[n]!)[1]!
    let id := field 0
    let a := field 4
    let b := field 7
    let c := field 16
    let d := field 22
    let e := field 27
    let f := field 34
    let g := field 37
    ensure ([a,b,c,d,e,f,g].eraseDups.length == 7) "aliased targetMode labels"
    let ops := [(11,id,1), (6,0,0), (1,38,0), (2,256,0), (3,a,0), (1,18,0), (13,0,0),
      (5,b,0), (4,a,0), (4,b,0), (6,0,0), (1,53,0), (2,256,0), (8,0,0), (1,0,0),
      (2,256,0), (3,c,0), (9,0,0), (6,0,0), (1,54,0), (2,256,0), (4,c,0),
      (3,d,0), (6,0,0), (1,40,0), (2,45,0), (13,0,0), (5,e,0), (4,d,0), (4,e,0),
      (6,0,0), (14,assembly,1), (1,0,0), (2,256,0), (3,f,0), (1,0,0), (13,0,0),
      (5,g,0), (4,f,0), (4,g,0), (6,0,0), (1,5,0), (2,45,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,x,y) => [op,x,y,id]) "unexpected targetMode instructions"
    ensure answer.isNone "ambiguous targetMode routine"
    answer := some (id, assembly, ← nextFunction rows (p + 45))
  let some result := answer | throw (IO.userError "missing targetMode trace")
  return result

private def countIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 19] do
    if !rows[p]!.startsWith "11 " || !rows[p+19]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "1 337 " || !rows[p+15]!.startsWith "1 10000 " then continue
    let code ← operations rows p (p + 20)
    let id := (code[0]!)[1]!
    let a := (code[5]!)[1]!
    let b := (code[12]!)[1]!
    ensure (a != b) "aliased countCall labels"
    let ops := [(11,id,2), (6,0,0), (1,337,0), (2,256,0), (8,0,0), (3,a,0),
      (9,0,0), (6,1,0), (1,0,0), (2,259,0), (4,a,0), (8,0,0), (3,b,0),
      (9,0,0), (6,1,0), (1,10000,0), (2,60,0), (4,b,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,x,y) => [op,x,y,id]) "unexpected countCall instructions"
    ensure answer.isNone "ambiguous countCall routine"
    answer := some (id, id, ← nextFunction rows (p + 20))
  let some result := answer | throw (IO.userError "missing countCall trace")
  return result

private def sumIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 20] do
    if !rows[p]!.startsWith "11 " || !rows[p+20]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "6 2 " || !rows[p+4]!.startsWith "2 45 " ||
        !rows[p+5]!.startsWith "2 259 " then continue
    let code ← operations rows p (p + 21)
    let field := fun (n : Nat) => (code[n]!)[1]!
    let id := field 0
    let low := field 6
    let done := field 13
    ensure (low != done) "aliased gridPlus labels"
    let ops := [(11,id,3), (6,0,0), (6,2,0), (6,1,0), (2,45,0), (2,259,0), (3,low,0),
      (6,0,0), (6,2,0), (6,1,0), (2,45,0), (2,45,0), (13,0,0), (5,done,0),
      (4,low,0), (4,done,0), (6,0,0), (6,1,0), (2,43,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,a,b) => [op,a,b,id]) "unexpected gridPlus instructions"
    ensure answer.isNone "ambiguous gridPlus routine"
    answer := some (id, id, ← nextFunction rows (p + 21))
  let some result := answer | throw (IO.userError "missing gridPlus trace")
  return result

structure Image where
  link : Link
  bytes : Bytes

private def loadImage (folder : System.FilePath) (arch routine : String) : IO Image := do
  let (referenceFor, locate) ← match routine with
    | "gridPlus" => pure (GridSum.bytes, sumIds)
    | "targetMode" => pure (Driver.TargetMode.bytes, modeIds)
    | "assemblyWord" => pure (Driver.bytes, assemblyIds)
    | "countCall" => pure (Indexing.bytes, countIds)
    | "domainRank" => pure (DomainReader.bytes, decisionIds false)
    | "deltaWeight" => pure (Origin.bytes, decisionIds true)
    | "rsSlot" => pure (expected, ids)
    | "bodyOpener" => pure (BodyReader.bytes, predicateIds false)
    | "skipRight" => pure (ExpressionOrder.bytes, predicateIds true)
    | _ => throw (IO.userError "unknown checked routine")
  let path := folder / arch / "axiomc"
  let flow ← IO.FS.readFile (folder / "compiler.flow")
  let (entryId, calleeId, nextId) ← locate flow
  let output ← IO.Process.output { cmd := "nm", args := #["-n", path.toString] }
  ensure (output.exitCode == 0) "nm failed"
  let lines := output.stdout.splitOn "\n"
  let fn := fun n => symbol lines ("AxFn" ++ toString (n : Nat))
  let entry ← fn entryId
  let limit ← fn nextId
  let data ← IO.FS.readBinFile path
  let (offset, mayRelax) ← mapping data (arch == "arm64") entry limit
  -- GNU as can shorten both local jumps. The direct ELF writer and
  -- Mach-O use the long encodings. Check the complete body either way.
  let full := Link.mk entry (← fn calleeId) (← symbol lines "AxTrap") (← symbol lines "AxListCount") false
  let link := {full with shortJumps := mayRelax && limit - entry != (referenceFor .x86_64 full).length}
  let bytes := (data.extract offset (offset + (limit-entry))).data.toList.map UInt8.toNat
  let cpu := if arch == "arm64" then Target.arm64 else Target.x86_64
  let reference := referenceFor cpu link
  for i in [:max bytes.length reference.length] do
    ensure (bytes[i]? == reference[i]?) s!"{arch}: differing byte {i} of {bytes.length}"
  return ⟨link, bytes⟩

open Lean Elab Term in
elab "checkedImage " arch:str routine:str : term => do
  let some dir ← IO.getEnv "AXIOM_SLOTS" | throwError "set AXIOM_SLOTS"
  let image ← loadImage (.mk dir) arch.getString routine.getString
  let l := image.link
  let link := mkApp5 (mkConst ``Link.mk) (mkNatLit l.entry) (mkNatLit l.callee)
    (mkNatLit l.depthTrap) (mkNatLit l.listCount) (toExpr l.shortJumps)
  let bytes ← Meta.mkListLit (mkConst ``Nat) (image.bytes.map mkNatLit)
  return mkApp2 (mkConst ``Image.mk) link bytes

def observed : Target → Image
  | .arm64 => checkedImage "arm64" "rsSlot"
  | .x86_64 => checkedImage "x86_64" "rsSlot"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem certificate (cpu : Target) :
    fits cpu (observed cpu).link = true ∧
    (observed cpu).bytes = expected cpu (observed cpu).link := by
  cases cpu <;> decide +kernel

theorem actual (cpu : Target) (input : Word) :
    execute cpu (observed cpu).link (observed cpu).bytes input = some (source input.toInt) :=
  machine cpu _ _ (certificate cpu).1 (certificate cpu).2 input

theorem source_to_machine (cpu : Target) (input : Word) :
    execute cpu (observed cpu).link (observed cpu).bytes input =
      some (definitionInAxiom.evaluate input.toInt) := by
  rw [source_equation, actual]

theorem actual_access (cpu : Target) (input : Word) (first part : Int)
    (ok : execute cpu (observed cpu).link (observed cpu).bytes input = some (.returned first))
    (bounds : 0 ≤ part ∧ part < 8) :
    1110000 ≤ first + part ∧ first + part < 1175536 ∧ 8 * (first + part) + 7 < 16777216 := by
  rw [actual] at ok
  exact in_table input.toInt first part (Option.some.inj ok) bounds

#rests_on_nothing_assumed source_equation certificate actual source_to_machine actual_access

def observedOpening : Target → Image
  | .arm64 => checkedImage "arm64" "bodyOpener"
  | .x86_64 => checkedImage "x86_64" "bodyOpener"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem opening_certificate (cpu : Target) :
    fits cpu (observedOpening cpu).link = true ∧
    (observedOpening cpu).bytes = BodyReader.bytes cpu (observedOpening cpu).link := by
  cases cpu <;> decide +kernel

theorem opening_to_machine (cpu : Target) (k : Word) :
    BodyReader.evaluate cpu (observedOpening cpu).link (observedOpening cpu).bytes k =
      some (openingInAxiom.evaluate k.toInt) := by
  simp [BodyReader.evaluate, (opening_certificate cpu).1, (opening_certificate cpu).2,
    BodyReader.classify, opening_equation]

theorem opening_iff (cpu : Target) (k : Word) :
    BodyReader.evaluate cpu (observedOpening cpu).link (observedOpening cpu).bytes k =
      some (.returned 1) ↔ SourceScanner.Opening k.toInt :=
  BodyReader.predicate cpu _ _ k (opening_certificate cpu).1 (opening_certificate cpu).2

#rests_on_nothing_assumed opening_equation opening_certificate opening_to_machine opening_iff

def observedShort : Target → Image
  | .arm64 => checkedImage "arm64" "skipRight"
  | .x86_64 => checkedImage "x86_64" "skipRight"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem short_certificate (cpu : Target) :
    fits cpu (observedShort cpu).link = true ∧
    (observedShort cpu).bytes = ExpressionOrder.bytes cpu (observedShort cpu).link ∧
    (observedShort cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem short_to_machine (cpu : Target) (op : Word) (left : Bool) :
    ExpressionOrder.evaluate cpu (observedShort cpu).link (observedShort cpu).bytes op left =
      some (.returned (ExpressionOrder.bit (shortInAxiom op.toInt left))) := by
  rw [short_equation]
  exact ExpressionOrder.machine cpu _ _ (short_certificate cpu).1 (short_certificate cpu).2.1 op left

theorem short_independent (cpu : Target) (op : Word) (left : Bool)
    (logical : op.toInt = 316 ∨ op.toInt = 317) :
    ExpressionOrder.evaluate cpu (observedShort cpu).link (observedShort cpu).bytes op left =
      some (.returned 1) ↔
    ∀ right : Bool, (if op.toInt = 316 then left && right else left || right) = left := by
  rw [short_to_machine, short_equation, ← ExpressionOrder.demand _ _ logical]
  cases ExpressionOrder.short op.toInt left <;> decide

#rests_on_nothing_assumed short_equation short_certificate short_to_machine short_independent

def observedRank : Target → Image
  | .arm64 => checkedImage "arm64" "domainRank"
  | .x86_64 => checkedImage "x86_64" "domainRank"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem rank_certificate (cpu : Target) :
    fits cpu (observedRank cpu).link = true ∧
    (observedRank cpu).bytes = DomainReader.bytes cpu (observedRank cpu).link ∧
    (observedRank cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem rank_to_machine (cpu : Target) (op : Word) :
    DomainReader.evaluate cpu (observedRank cpu).link (observedRank cpu).bytes op =
      some (.returned (rankInAxiom op.toInt)) := by
  rw [rank_equation]
  exact DomainReader.machine cpu _ _ (rank_certificate cpu).1 (rank_certificate cpu).2.1 op

theorem rank_space (cpu : Target) (op : Word) (r : Nat) (pos : 0 < r)
    (result : DomainReader.evaluate cpu (observedRank cpu).link (observedRank cpu).bytes op =
      some (.returned r)) {pending : List Nat} (ok : ExpressionOrder.Ordered 2 pending) :
    (ExpressionOrder.shift r pending).length ≤ 2 := by
  rw [rank_to_machine, rank_equation] at result
  have eq : DomainReader.rank op.toInt = r := by
    simp at result
    omega
  subst r
  exact (DomainReader.push _ pos ok).2

#rests_on_nothing_assumed rank_equation rank_certificate rank_to_machine rank_space

def observedAssembly : Target → Image
  | .arm64 => checkedImage "arm64" "assemblyWord"
  | .x86_64 => checkedImage "x86_64" "assemblyWord"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem assembly_certificate (cpu : Target) :
    fits cpu (observedAssembly cpu).link = true ∧
    (observedAssembly cpu).bytes = Driver.bytes cpu (observedAssembly cpu).link ∧
    (observedAssembly cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem assembly_to_machine (cpu : Target) (word : Word) :
    Driver.evaluate cpu (observedAssembly cpu).link (observedAssembly cpu).bytes word =
      some (.returned (assemblyInAxiom word.toInt)) := by
  rw [assembly_equation]
  exact Driver.machine cpu _ _ (assembly_certificate cpu).1 (assembly_certificate cpu).2.1 word

theorem exact_targets (cpu : Target) (word : Word) :
    Driver.evaluate cpu (observedAssembly cpu).link (observedAssembly cpu).bytes word =
      some (.returned 1) ↔
      word.toInt = 6 ∨ word.toInt = 7 ∨ word.toInt = 8 ∨ word.toInt = 9 := by
  rw [assembly_to_machine, assembly_equation, ← Driver.targets]
  simp

#rests_on_nothing_assumed assembly_equation assembly_certificate assembly_to_machine exact_targets

def observedMode : Target → Image
  | .arm64 => checkedImage "arm64" "targetMode"
  | .x86_64 => checkedImage "x86_64" "targetMode"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 4000000 in
theorem mode_certificate (cpu : Target) :
    Driver.TargetMode.linked cpu (observedMode cpu).link (observedAssembly cpu).link
      (observedMode cpu).bytes (observedAssembly cpu).bytes ∧
    (observedMode cpu).bytes.length ≤ 1024 := by
  cases cpu <;> decide +kernel

theorem mode_to_machine (cpu : Target) (word : Word) :
    Driver.TargetMode.evaluate cpu (observedMode cpu).link (observedAssembly cpu).link
      (observedMode cpu).bytes (observedAssembly cpu).bytes word =
        some (.returned (modeInAxiom word.toInt)) := by
  rw [mode_equation]
  exact Driver.TargetMode.machine cpu _ _ _ _ (mode_certificate cpu).1 word

#rests_on_nothing_assumed mode_equation mode_certificate mode_to_machine

def observedCount : Target → Image
  | .arm64 => checkedImage "arm64" "countCall"
  | .x86_64 => checkedImage "x86_64" "countCall"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem count_certificate (cpu : Target) :
    fits cpu (observedCount cpu).link = true ∧
    (observedCount cpu).bytes = Indexing.bytes cpu (observedCount cpu).link ∧
    (observedCount cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem count_to_machine (cpu : Target) (id ty : Word) :
    Indexing.evaluate cpu (observedCount cpu).link (observedCount cpu).bytes id ty =
      some (.returned (countInAxiom id.toInt ty.toInt)) := by
  rw [count_equation]
  exact Indexing.machine cpu _ _ (count_certificate cpu).1 (count_certificate cpu).2.1 id ty

theorem list_shadows_count (cpu : Target) (ty : Word)
    (list : ty.toInt < 0 ∨ 10000 ≤ ty.toInt) :
    Indexing.evaluate cpu (observedCount cpu).link (observedCount cpu).bytes 337#64 ty =
      some (.returned 0) := by
  rw [count_to_machine, count_equation]
  unfold Indexing.countCall
  rw [if_neg (by omega)]

#rests_on_nothing_assumed count_equation count_certificate count_to_machine list_shadows_count

def observedWeight : Target → Image
  | .arm64 => checkedImage "arm64" "deltaWeight"
  | .x86_64 => checkedImage "x86_64" "deltaWeight"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem weight_certificate (cpu : Target) :
    fits cpu (observedWeight cpu).link = true ∧
    (observedWeight cpu).bytes = Origin.bytes cpu (observedWeight cpu).link ∧
    (observedWeight cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem weight_to_machine (cpu : Target) (c : Word) :
    Origin.evaluate cpu (observedWeight cpu).link (observedWeight cpu).bytes c =
      some (.returned (weightInAxiom c.toInt)) := by
  rw [weight_equation]
  exact Origin.machine cpu _ _ (weight_certificate cpu).1 (weight_certificate cpu).2.1 c

theorem weight_byte (cpu : Target) (b : UInt8) :
    Origin.evaluate cpu (observedWeight cpu).link (observedWeight cpu).bytes
      (BitVec.ofNat 64 b.toNat) = some (.returned (Report.weight b)) := by
  have small : b.toNat < 256 := b.toNat_lt
  have value : (BitVec.ofNat 64 b.toNat).toNat = b.toNat := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  rw [weight_to_machine, weight_equation, BitVec.toInt_eq_toNat_of_lt (by omega),
      value, Origin.byte_weight]

/-- Call the verified byte function on each input byte. Accumulation
is a mathematical fold here. The calling loop is outside this proof. -/
def countBytes (cpu : Target) : Report.Bytes → Option Int
  | [] => some 0
  | b :: rest => do
    let .returned n ← Origin.evaluate cpu (observedWeight cpu).link (observedWeight cpu).bytes
      (BitVec.ofNat 64 b.toNat) | none
    return n + (← countBytes cpu rest)

theorem weight_sum (cpu : Target) (input : Report.Bytes) :
    countBytes cpu input = some (Report.deltaUnits input : Int) := by
  induction input with
  | nil => rfl
  | cons b rest ih =>
    rw [countBytes, weight_byte, ih]
    simp [Report.deltaUnits]

theorem weight_utf16 (cpu : Target) (xs : List Char) :
    countBytes cpu (Report.encode xs) = some (Report.utf16 xs : Int) := by
  rw [weight_sum, (Report.encoding xs).1]

#rests_on_nothing_assumed weight_equation weight_certificate weight_to_machine weight_byte
  weight_sum weight_utf16

def observedSum : Target → Image
  | .arm64 => checkedImage "arm64" "gridPlus"
  | .x86_64 => checkedImage "x86_64" "gridPlus"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem sum_certificate (cpu : Target) :
    fits cpu (observedSum cpu).link = true ∧
    (observedSum cpu).bytes = GridSum.bytes cpu (observedSum cpu).link ∧
    (observedSum cpu).bytes.length ≤ 512 := by
  cases cpu <;> decide +kernel

theorem sum_to_machine (cpu : Target) (a b m : Word)
    (x : Gallery.reduced a.toInt m.toInt) (y : Gallery.reduced b.toInt m.toInt) :
    GridSum.evaluate cpu (observedSum cpu).link (observedSum cpu).bytes a b m =
      some (.returned (sumInAxiom a.toInt b.toInt m.toInt)) := by
  rw [sum_equation]
  exact GridSum.machine cpu _ _ (sum_certificate cpu).1 (sum_certificate cpu).2.1 a b m x y

theorem sum_modulo (cpu : Target) (a b m : Word)
    (x : Gallery.reduced a.toInt m.toInt) (y : Gallery.reduced b.toInt m.toInt) :
    GridSum.evaluate cpu (observedSum cpu).link (observedSum cpu).bytes a b m =
      some (.returned ((a.toInt + b.toInt) % m.toInt)) := by
  rw [sum_to_machine cpu _ _ _ x y, sum_equation, (Gallery.addition x y).2.1]

#rests_on_nothing_assumed sum_equation sum_certificate sum_to_machine sum_modulo

end Axiom.Native.RustSlots
