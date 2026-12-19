import Axiom.NativeIdentifiers
import Axiom.NativeFolderWords
import Axiom.NativePatternKeys
import Axiom.NativeEscapes
import Axiom.NativeRanges
import Axiom.NativeGridSum
import Axiom.NativeDomainReader
import Axiom.NativeOptions
import Axiom.NativeImportPolicy
import Axiom.NativeOrigin
import Axiom.NativeIndexing
import Axiom.NativeDriver
import Axiom.NativeBodyReader
import Axiom.NativeExpressionOrder
import Axiom.Rests
import Lean

/-!
# Check rsSlot, bodyOpener, skipRight, setSymbol, domainPlan, optionStart, domainRank, moduleClass, deltaWeight, countCall, assemblyWord, targetMode, scalarWidth, wordWidth, wordHint, patternKey, pairScalar, crossesEnd, productIndex and gridPlus in two linked Axiom compilers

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

-- Check the ordered enumeration as well as the function. Resolve the
-- three case names against that enumeration, independently of the compiler.
open Lean Elab Term in
elab "moduleClassSource" : term => do
  let text ← IO.FS.readFile "../compiler/import-policy.ax"
  let [_, decl] := text.splitOn "\nModuleForm = {"
    | throwError "missing or duplicate ModuleForm"
  let names := (decl.takeWhile (· != '}')).toString.splitOn ", "
  unless names == ["unrelatedFile", "scopedSource", "sharedSource", "markdownText",
      "mdxText", "rendererText"] do throwError "unexpected ModuleForm order"
  let [_, body] := decl.splitOn "\nmoduleClass: ModuleForm -> Integer ! {} = {\n"
    | throwError "missing or duplicate moduleClass signature"
  let rows := (body.splitOn "\n").take 6 |>.map (fun s => s.trimAscii.toString)
  unless rows == ["form in ModuleForm => {", "if form == unrelatedFile { return 0 }",
      "if form == scopedSource or form == sharedSource { return 1 }", "return 2", "}", "}"] do
    throwError "unsupported moduleClass source"
  return toExpr (Int.ofNat (names.idxOf "unrelatedFile"),
    Int.ofNat (names.idxOf "scopedSource"), Int.ofNat (names.idxOf "sharedSource"))

def moduleClassInAxiom (tag : Int) : Nat :=
  let (a, b, c) : Int × Int × Int := moduleClassSource
  if tag = a then 0 else if tag = b ∨ tag = c then 1 else 2

theorem module_class_equation (tag : Int) :
    moduleClassInAxiom tag = ImportPolicy.ModuleClass.classify tag := by rfl

-- Reject reordered guards even if they agree on every valid allocation.
-- The safety argument also depends on when the subtractions execute.
open Lean Elab Term in
elab "reserveSource" : term => do
  let text ← IO.FS.readFile "../compiler/navigation-options.ax"
  let [_, body] := text.splitOn "\noptionStart: (Integer, Integer, Integer) -> Integer ! {} = {\n"
    | throwError "missing or duplicate optionStart"
  let bind :: low :: high :: tail := (body.splitOn "\n").map (fun row => row.trimAscii.toString)
    | throwError "missing optionStart bounds"
  let ["if","bottom","<",a,"{","return","0","}"] := low.splitOn " "
    | throwError "unexpected lower guard"
  let ["if","top",">",b,"{","return","0","}"] := high.splitOn " "
    | throwError "unexpected upper guard"
  unless bind == "(bottom, top, width) in (Integer, Integer, Integer) => {" &&
      tail.take 6 == ["if top < bottom { return 0 }", "if width < 1 { return 0 }",
        "if width > top - bottom { return 0 }", "return top - width", "}", "}"] do
    throwError "unexpected optionStart guards"
  let some lo := a.toNat? | throwError "invalid lower bound"
  let some hi := b.toNat? | throwError "invalid upper bound"
  return toExpr (Int.ofNat lo, Int.ofNat hi)

def reserveInAxiom (lo hi width : Int) : Int :=
  let (a,b) : Int × Int := reserveSource
  if lo < a then 0 else if hi > b then 0 else if hi < lo then 0
  else if width < 1 then 0 else if width > hi - lo then 0 else hi - width

theorem reserve_equation (lo hi width : Int) :
    reserveInAxiom lo hi width = Options.Reserve.start lo hi width := by
  simp only [reserveInAxiom, Options.Reserve.start, Options.Reserve.accepts]
  grind

-- Read the exact decision tree and resolve its returns against the
-- declaration order. The specification in Plans.choose groups by operator.
open Lean Elab Term in
elab "pairPlanSource" : term => do
  let text ← IO.FS.readFile "../compiler/domain-reader.ax"
  let [_, decl] := text.splitOn "\nPairPlan = {" | throwError "missing or duplicate PairPlan"
  let names := (decl.takeWhile (· != '}')).toString.splitOn ", "
  unless names == ["mergeLists","retainMatches","removeMatches","selectLeft","selectRight",
      "excludeRight","symbolicPair"] do throwError "unexpected PairPlan order"
  let [_, body] := text.splitOn "\ndomainPlan: (Integer, Bool, Bool) -> PairPlan ! {} = {\n"
    | throwError "missing or duplicate domainPlan"
  let rows := (body.splitOn "\n").take 14 |>.map (fun line => line.trimAscii.toString)
  unless rows == ["(op, left, right) in (Integer, Bool, Bool) => {", "if left and right {",
      "if op == 124 { return mergeLists }", "if op == 38 { return retainMatches }",
      "if op == 92 { return removeMatches }", "}", "if op == 38 {",
      "if left { return selectLeft }", "if right { return selectRight }", "}",
      "if op == 92 and left { return excludeRight }", "return symbolicPair", "}", "}"] do
    throwError "unsupported domainPlan source"
  return toExpr names

def planInAxiom (op : Int) (left right : Bool) : Nat :=
  let names : List String := pairPlanSource
  if left && right && op == 124 then names.idxOf "mergeLists"
  else if left && right && op == 38 then names.idxOf "retainMatches"
  else if left && right && op == 92 then names.idxOf "removeMatches"
  else if op == 38 && left then names.idxOf "selectLeft"
  else if op == 38 && right then names.idxOf "selectRight"
  else if op == 92 && left then names.idxOf "excludeRight"
  else names.idxOf "symbolicPair"

theorem plan_equation (op : Int) (left right : Bool) :
    planInAxiom op left right = DomainReader.Plans.choose op left right := by
  by_cases u : op = 124
  · subst op; cases left <;> cases right <;> decide
  by_cases i : op = 38
  · subst op; cases left <;> cases right <;> decide
  by_cases d : op = 92
  · subst op; cases left <;> cases right <;> decide
  cases left <;> cases right <;> simp [planInAxiom, DomainReader.Plans.choose, u, i, d] <;> decide

open Lean Elab Term in
elab "symbolSource" : term => do
  let text ← IO.FS.readFile "../compiler/declaration-shapes.ax"
  let [_, body] := text.splitOn "\nsetSymbol: Integer -> Integer ! {} = {\n"
    | throwError "missing or duplicate setSymbol signature"
  let rows := (body.splitOn "\n").take 8 |>.map (fun s => s.trimAscii.toString)
  let some pairs := (rows.drop 1 |>.take 4).mapM fun row => do
      let ["if","scalar","==",key,"{","return",value,"}"] := row.splitOn " " | none
      some (← key.toNat?, ← value.toNat?)
    | throwError "invalid setSymbol branch"
  unless rows.take 1 == ["scalar in Integer => {"] && rows.drop 5 == ["return 0","}","}"] do
    throwError "unsupported setSymbol body"
  return toExpr pairs

def symbolsInAxiom : List (Nat × Nat) := symbolSource

theorem symbols_equation : symbolsInAxiom = DomainReader.Symbols.table := by rfl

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
  guard ((words.take 57).all fun s => !s.isEmpty && !s.contains '.')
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

-- Read all thresholds and return values. The check covers the
-- complete definition and is separate from the instruction trace.
def readWidth (text name arg : String) : Option (Int × Int × Int × Nat × Nat × Nat × Nat) := do
  let [_, body] := text.splitOn ("\n" ++ name ++ ": Integer -> Integer ! {} = {\n") | none
  let [bind, a, b, c, d, "}", "}"] :=
    (body.splitOn "\n").take 7 |>.map (fun s => s.trimAscii.toString) | none
  guard (bind == arg ++ " in Integer => {")
  let branch := fun line : String => do
    let ["if",value,"<",bound,"{","return",width,"}"] := line.splitOn " " | none
    guard (value == arg)
    return (← bound.toInt?, ← width.toNat?)
  let (lo, one) ← branch a
  let (mid, two) ← branch b
  let (hi, three) ← branch c
  let ["return", four] := d.splitOn " " | none
  return (lo, mid, hi, one, two, three, ← four.toNat?)

open Lean Elab Term in
elab "widthSource " file:str name:str arg:str : term => do
  let text ← IO.FS.readFile ("../compiler/" ++ file.getString)
  let some src := readWidth text name.getString arg.getString | throwError "unsupported width source"
  return toExpr src

def widthInAxiom (decoded : Bool) (b : Int) : Nat :=
  let (a,c,d,w,x,y,z) : Int × Int × Int × Nat × Nat × Nat × Nat :=
    if decoded then widthSource "word-reader.ax" "wordWidth" "c"
    else widthSource "unicode.ax" "scalarWidth" "lead"
  if b < a then w else if b < c then x else if b < d then y else z

def middleCut (decoded : Bool) : Nat := if decoded then 2048 else 224
def highCut (decoded : Bool) : Nat := if decoded then 65536 else 240

theorem width_equation (decoded : Bool) (b : Int) :
    widthInAxiom decoded b = Identifiers.widthFor (middleCut decoded) (highCut decoded) b := by
  cases decoded <;> rfl

def readHint (text : String) : Option (Int × Int × Int × Int × Int × Int × Int) := do
  let [_, body] := text.splitOn "\nwordHint: (Integer, Integer, Integer) -> Integer ! {} = {\n" | none
  let ["(total, english, german) in (Integer, Integer, Integer) => {", a, b, c, d, "}", "}"] :=
    (body.splitOn "\n").take 7 |>.map (fun s => s.trimAscii.toString) | none
  let ["if","total","<",minWords,"{","return",short,"}"] := a.splitOn " " | none
  let vote := fun (line x y : String) => do
    let ["if",v,">=",n,"and",w,">",other,"{","return",out,"}"] := line.splitOn " " | none
    guard (v == x && w == x && other == y)
    return (← n.toInt?, ← out.toInt?)
  let (e, en) ← vote b "english" "german"
  let (g, de) ← vote c "german" "english"
  let ["return", undecided] := d.splitOn " " | none
  return (← minWords.toInt?, ← short.toInt?, e, en, g, de, ← undecided.toInt?)

open Lean Elab Term in
elab "hintSource" : term => do
  let text ← IO.FS.readFile "../compiler/word-reader.ax"
  let some src := readHint text | throwError "unsupported wordHint source"
  return toExpr src

def hintInAxiom (total en de : Int) : Int :=
  let (n,s,e,a,g,b,u) : Int × Int × Int × Int × Int × Int × Int := hintSource
  if total < n then s else if en ≥ e ∧ en > de then a else if de ≥ g ∧ de > en then b else u

theorem hint_equation (total en de : Int) :
    hintInAxiom total en de = FolderWords.hint total en de := by rfl

-- The only literal in the function is the number of scalar positions.
def readPatternKey (text : String) : Option Int := do
  let [_, body] := text.splitOn "\npatternKey: (Integer, Integer) -> Integer ! {} = {\n" | none
  let ["(band, scalar) in (Integer, Integer) => {", line, "}", "}"] :=
    (body.splitOn "\n").take 4 |>.map (fun s => s.trimAscii.toString) | none
  let ["return", "band", "*", width, "+", "scalar"] := line.splitOn " " | none
  width.toInt?

open Lean Elab Term in
elab "keyWidthSource" : term => do
  let text ← IO.FS.readFile "../compiler/pattern-fragments.ax"
  let some width := readPatternKey text | throwError "unsupported patternKey source"
  return toExpr width

def patternInAxiom (group scalar : Int) : Outcome :=
  let product := group * keyWidthSource
  if signed product ∧ signed (product + scalar) then .returned (product + scalar) else .trap

theorem pattern_equation (a b : Int) : patternInAxiom a b = PatternKeys.result a b := by rfl

-- Read the constants only after matching the complete two-argument body.
open Lean Elab Term in
elab "pairScalarSource" : term => do
  let text ← IO.FS.readFile "../compiler/source-scanner.ax"
  let [_, body] := text.splitOn "\npairScalar: (Integer, Integer) -> Integer ! {} = {\n"
    | throwError "missing or duplicate pairScalar"
  let ["(high, low) in (Integer, Integer) => {", line, "}", "}"] :=
    (body.splitOn "\n").take 4 |>.map (fun s => s.trimAscii.toString)
    | throwError "unsupported pairScalar parameters"
  let ["return", base, "+", "(high", "-", high, "*", radix, "+", "low", "-", low] :=
    line.splitOn " " | throwError "unsupported pairScalar expression"
  unless high.endsWith ")" do throwError "missing pairScalar parenthesis"
  let [some a, some b, some k, some d] :=
    [base, (high.dropEnd 1).toString, radix, low].map String.toNat?
    | throwError "invalid pairScalar constant"
  return toExpr (a,b,k,d)

def pairInAxiom (h l : Int) : Int :=
  let (base, first, radix, second) : Nat × Nat × Nat × Nat := pairScalarSource
  base + (h - first) * radix + l - second

theorem pair_equation (h l : Int) : pairInAxiom h l = Escapes.pair h l := by rfl

open Lean Elab Term in
elab "productIndexSource" : term => do
  let text ← IO.FS.readFile "../compiler/body-reader.ax"
  let [_, body] := text.splitOn "\nproductIndex: (Integer, Integer, Integer) -> Integer ! {} = {\n"
    | throwError "missing or duplicate productIndex signature"
  let rows := (body.splitOn "\n").take 4 |>.map (fun s => s.trimAscii.toString)
  unless rows == ["(prior, radix, digit) in (Integer, Integer, Integer) => {",
      "return prior * radix + digit", "}", "}"] do
    throwError "unsupported productIndex source"
  elabTerm (← `((fun (prior radix digit : Int) => prior * radix + digit))) none

def indexInAxiom : Int → Int → Int → Int := productIndexSource

theorem index_equation (p r d : Int) : indexInAxiom p r d = ProductIndex.append p r d := by rfl

open Lean Elab Term in
elab "endTestSource" : term => do
  let text ← IO.FS.readFile "../compiler/body-reader.ax"
  let [_, body] := text.splitOn "\ncrossesEnd: (Integer, Integer, Integer) -> Bool ! {} = {\n"
    | throwError "missing or duplicate crossesEnd signature"
  let rows := (body.splitOn "\n").take 4 |>.map (fun s => s.trimAscii.toString)
  unless rows == ["(value, last, step) in (Integer, Integer, Integer) => {",
      "return value > last - step", "}", "}"] do
    throwError "unsupported crossesEnd source"
  elabTerm (← `((fun (value last step : Int) => if value > last - step then (1 : Int) else 0))) none

def endTestInAxiom : Int → Int → Int → Int := endTestSource

theorem end_test_equation (v last step : Int) :
    endTestInAxiom v last step = Ranges.crosses v last step := by rfl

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
  ensure (count ≤ 4096 && pc < limit && limit - pc ≤ data.size) "bad function extent"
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

-- Bind each branch to an instruction position, not a particular label
-- number. Adjacent labels can occupy the same position.
private def branchingIds (name : String) (size : Nat) (signature : List (Nat × Nat))
    (expected : List Op) (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size + 1 - size] do
    if !rows[p]!.startsWith "11 " || !rows[p+size-1]!.startsWith "12 " ||
        !signature.all (fun (i,v) => rows[p+i]!.startsWith s!"1 {v} ") then continue
    let code ← operations rows p (p + size)
    let id := (code[0]!)[1]!
    let mut labels : List (Nat × Nat) := []
    let mut pc := 0
    for row in code do
      ensure (row[3]! == id) s!"mixed {name} owners"
      if row[0]! == 4 then
        ensure (row[2]! == 0 && (labels.lookup row[1]!).isNone) s!"aliased {name} label"
        labels := (row[1]!,pc) :: labels
      else pc := pc + 1
    let mut actual : Array Op := #[]
    for row in code do
      let [op,a,b,_] := row | throw (IO.userError s!"invalid {name} row")
      if op == 4 then continue
      let inst ← match op,a,b with
        | 11,fn,3 => do
          ensure (fn == id) s!"wrong {name} entry"
          pure Op.enterTriple
        | 6,0,0 => pure Op.arg
        | 6,1,0 => pure Op.argTwo
        | 6,2,0 => pure Op.argThree
        | 1,n,0 => pure (Op.lit n)
        | 2,256,0 => pure Op.eq
        | 2,60,0 => pure Op.lt
        | 2,62,0 => pure Op.gt
        | 2,45,0 => pure Op.sub
        | 8,0,0 => pure Op.dup
        | 9,0,0 => pure Op.popTop
        | 13,0,0 => pure Op.ret
        | 12,0,0 => pure Op.endFn
        | 3,label,0 | 5,label,0 => do
          let some dest := labels.lookup label | throw (IO.userError s!"missing {name} label")
          ensure (dest > actual.size) s!"backward {name} branch"
          if op == 3 then pure (Op.ifZero (dest - actual.size - 1))
          else
            ensure (dest == actual.size + 1) s!"unexpected {name} jump"
            pure Op.jumpNext
        | _,_,_ => throw (IO.userError s!"unsupported {name} operation")
      actual := actual.push inst
    ensure (decide (actual.toList = expected)) s!"unexpected {name} instructions"
    ensure answer.isNone s!"ambiguous {name} trace"
    answer := some (id, id, ← nextFunction rows (p + size))
  let some result := answer | throw (IO.userError s!"missing {name} trace")
  return result

private def planIds := branchingIds "domainPlan" 76 [(9,124),(73,6)] DomainReader.Plans.code
private def reserveIds := branchingIds "optionStart" 53 [(2,900000),(11,1870000)] Options.Reserve.code

private def symbolIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let size := 4 + 9 * symbolsInAxiom.length
  let mut answer := none
  for p in [:rows.size + 1 - size] do
    if !rows[p]!.startsWith "11 " || !rows[p+size-1]!.startsWith "12 " ||
        !rows[p+2]!.startsWith s!"1 {symbolsInAxiom.head!.1} " then continue
    let code ← operations rows p (p + size)
    let id := (code[0]!)[1]!
    let mut labels := []
    let mut ops := [(11,id,1)]
    for (key,value) in symbolsInAxiom do
      let miss := (code[ops.length+3]!)[1]!
      let done := (code[ops.length+6]!)[1]!
      labels := miss :: done :: labels
      ops := ops ++ [(6,0,0),(1,key,0),(2,256,0),(3,miss,0),(1,value,0),
                     (13,0,0),(5,done,0),(4,miss,0),(4,done,0)]
    ensure (labels.eraseDups == labels) "aliased setSymbol labels"
    let expected := ops ++ [(1,0,0),(13,0,0),(12,0,0)]
    ensure (code.toList == expected.map fun (op,a,b) => [op,a,b,id]) "unexpected setSymbol instructions"
    ensure answer.isNone "ambiguous setSymbol trace"
    answer := some (id, id, ← nextFunction rows (p + size))
  let some result := answer | throw (IO.userError "missing setSymbol trace")
  return result

private def decisionIds (name : String) (flow : String) : IO (Nat × Nat × Nat) := do
  let (x,y,z,op1,op2,op3,first,second,last) ← match name with
    | "domainRank" => pure (124,38,92,256,256,256,1,2,0)
    | "deltaWeight" => pure (240,128,192,259,60,259,2,1,0)
    | "moduleClass" => pure (0,1,2,256,256,256,0,1,2)
    | _ => throw (IO.userError s!"unknown decision {name}")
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
      (1,second,0), (13,0,0), (5,e,0), (4,d,0), (4,e,0), (1,last,0), (13,0,0), (12,0,0)]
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

-- Both straight-line arithmetic functions have a unique literal, a
-- fixed prologue and a return. Check every opcode, argument and owner.
private def arithmeticIds (routine : String) (offset : Nat) (marker : String)
    (body : List (Nat × Nat)) (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let size := body.length + 3
  let mut answer := none
  for p in [:rows.size + 1 - size] do
    if !rows[p]!.startsWith "11 " || !rows[p+size-1]!.startsWith "12 " ||
        !rows[p+offset]!.startsWith marker then continue
    let code ← operations rows p (p + size)
    let id := code[0]![1]!
    let expected := [11,id,2,id] :: (body ++ [(13,0),(12,0)]).map fun (op,x) => [op,x,0,id]
    ensure (code.toList == expected) s!"unexpected {routine} instructions"
    ensure answer.isNone s!"ambiguous {routine} routine"
    answer := some (id, id, ← nextFunction rows (p + size))
  let some result := answer | throw (IO.userError s!"missing {routine} trace")
  return result

private def patternIds := arithmeticIds "patternKey" 2 "1 1114112 "
  [(6,0),(1,1114112),(2,42),(6,1),(2,43)]

private def pairIds := arithmeticIds "pairScalar" 3 "1 55296 "
  [(1,65536),(6,0),(1,55296),(2,45),(1,1024),(2,42),(2,43),(6,1),(2,43),(1,56320),(2,45)]

private def hintIds (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 44] do
    if !rows[p]!.startsWith "11 " || !rows[p+44]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "1 4 " || !rows[p+12]!.startsWith "2 259 " then continue
    let code ← operations rows p (p + 45)
    let id := code[0]![1]!
    let labels := [4,7,14,20,23,30,36,39].map fun i : Nat => code[i]![1]!
    ensure (labels.eraseDups.length == 8) "aliased wordHint labels"
    let vote := fun (i x y : Nat) =>
      let skip := code[i+4]![1]!
      let no := code[i+10]![1]!
      let done := code[i+13]![1]!
      [(6,x,0), (1,2,0), (2,259,0), (8,0,0), (3,skip,0), (9,0,0), (6,x,0), (6,y,0),
       (2,62,0), (4,skip,0), (3,no,0), (1,x,0), (13,0,0), (5,done,0), (4,no,0), (4,done,0)]
    let ops := [(11,id,3), (6,0,0), (1,4,0), (2,60,0), (3,labels[0]!,0), (1,0,0),
      (13,0,0), (5,labels[1]!,0), (4,labels[0]!,0), (4,labels[1]!,0)] ++
      vote 10 1 2 ++ vote 26 2 1 ++ [(1,0,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,x,y) => [op,x,y,id]) "unexpected wordHint instructions"
    ensure answer.isNone "ambiguous wordHint routine"
    answer := some (id, id, ← nextFunction rows (p + 45))
  let some result := answer | throw (IO.userError "missing wordHint trace")
  return result

private def widthIds (name : String) (mid high : Nat) (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 30] do
    if !rows[p]!.startsWith "11 " || !rows[p+30]!.startsWith "12 " ||
        !rows[p+2]!.startsWith "1 128 " || !rows[p+11]!.startsWith s!"1 {mid} " then continue
    let code ← operations rows p (p + 31)
    let id := code[0]![1]!
    let branch := fun (i bound result : Nat) =>
      let low := code[i+3]![1]!
      let next := code[i+6]![1]!
      [(6,0,0), (1,bound,0), (2,60,0), (3,low,0), (1,result,0), (13,0,0),
        (5,next,0), (4,low,0), (4,next,0)]
    let labels := [4,7,13,16,22,25].map fun i : Nat => code[i]![1]!
    ensure (labels.eraseDups.length == 6) s!"aliased {name} labels"
    let ops := [(11,id,1)] ++ branch 1 128 1 ++ branch 10 mid 2 ++ branch 19 high 3 ++
      [(1,4,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,x,y) => [op,x,y,id]) s!"unexpected {name} instructions"
    ensure answer.isNone s!"ambiguous {name} routine"
    answer := some (id, id, ← nextFunction rows (p + 31))
  let some result := answer | throw (IO.userError s!"missing {name} trace")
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

private def tripleIds (routine : String) (third fourth fifth : Nat × Nat)
    (flow : String) : IO (Nat × Nat × Nat) := do
  let rows := flow.splitOn "\n" |>.toArray
  let mut answer := none
  for p in [:rows.size - 7] do
    if !rows[p]!.startsWith "11 " || !rows[p+7]!.startsWith "12 " ||
        !rows[p+1]!.startsWith "6 0 " || !rows[p+2]!.startsWith "6 1 " ||
        !rows[p+3]!.startsWith s!"{third.1} {third.2} " ||
        !rows[p+4]!.startsWith s!"{fourth.1} {fourth.2} " then continue
    let code ← operations rows p (p + 8)
    let id := code[0]![1]!
    let ops := [(11,id,3), (6,0,0), (6,1,0), (third.1,third.2,0),
      (fourth.1,fourth.2,0), (fifth.1,fifth.2,0), (13,0,0), (12,0,0)]
    ensure (code.toList == ops.map fun (op,a,b) => [op,a,b,id]) s!"unexpected {routine} instructions"
    ensure answer.isNone s!"ambiguous {routine} routine"
    answer := some (id, id, ← nextFunction rows (p + 8))
  let some result := answer | throw (IO.userError s!"missing {routine} trace")
  return result

structure Image where
  link : Link
  bytes : Bytes

private def loadImage (folder : System.FilePath) (arch routine : String) : IO Image := do
  let (referenceFor, locate) ← match routine with
    | "scalarWidth" => pure (Identifiers.bytes 224 240, widthIds routine 224 240)
    | "wordWidth" => pure (Identifiers.bytes 2048 65536, widthIds routine 2048 65536)
    | "wordHint" => pure (FolderWords.bytes, hintIds)
    | "patternKey" => pure (PatternKeys.bytes, patternIds)
    | "pairScalar" => pure (Escapes.bytes, pairIds)
    | "crossesEnd" => pure (Ranges.bytes, tripleIds routine (6,2) (2,45) (2,62))
    | "productIndex" => pure (ProductIndex.bytes, tripleIds routine (2,42) (6,2) (2,43))
    | "gridPlus" => pure (GridSum.bytes, sumIds)
    | "targetMode" => pure (Driver.TargetMode.bytes, modeIds)
    | "assemblyWord" => pure (Driver.bytes, assemblyIds)
    | "countCall" => pure (Indexing.bytes, countIds)
    | "optionStart" => pure (Options.Reserve.bytes, reserveIds)
    | "domainPlan" => pure (DomainReader.Plans.bytes, planIds)
    | "setSymbol" => pure (DomainReader.Symbols.bytes, symbolIds)
    | "domainRank" => pure (DomainReader.bytes, decisionIds routine)
    | "moduleClass" => pure (ImportPolicy.ModuleClass.bytes, decisionIds routine)
    | "deltaWeight" => pure (Origin.bytes, decisionIds routine)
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
  let full := Link.mk entry (← fn calleeId) (← symbol lines "AxTrap") (← symbol lines "AxListCount")
    (← symbol lines "AxGridCount") (← symbol lines "AxTextState") false
  let link := {full with shortJumps := mayRelax && limit - entry != (referenceFor .x86_64 full).length}
  let cpu := if arch == "arm64" then Target.arm64 else Target.x86_64
  let reference := referenceFor cpu link
  -- Bound extraction by the actual instruction template. Older
  -- certificates use a fixed relocation span, so retain their guard.
  ensure (limit - entry == reference.length) s!"wrong function length in {routine}"
  ensure (routine == "domainPlan" || routine == "optionStart" || reference.length ≤ 1024) "outside certified span"
  let bytes := (data.extract offset (offset + reference.length)).data.toList.map UInt8.toNat
  for i in [:reference.length] do
    ensure (bytes[i]? == reference[i]?) s!"{arch}: differing byte {i} of {bytes.length} in {routine}"
  return ⟨link, bytes⟩

open Lean Elab Term in
elab "checkedImage " arch:str routine:str : term => do
  let some dir ← IO.getEnv "AXIOM_SLOTS" | throwError "set AXIOM_SLOTS"
  let image ← loadImage (.mk dir) arch.getString routine.getString
  let l := image.link
  let link := mkApp7 (mkConst ``Link.mk) (mkNatLit l.entry) (mkNatLit l.callee)
    (mkNatLit l.depthTrap) (mkNatLit l.listCount) (mkNatLit l.gridCount)
    (mkNatLit l.textState) (toExpr l.shortJumps)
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
    (observedShort cpu).bytes.length ≤ 1024 := by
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

def observedModuleClass : Target → Image
  | .arm64 => checkedImage "arm64" "moduleClass"
  | .x86_64 => checkedImage "x86_64" "moduleClass"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem module_class_certificate (cpu : Target) :
    fits cpu (observedModuleClass cpu).link = true ∧
    (observedModuleClass cpu).bytes = ImportPolicy.ModuleClass.bytes cpu (observedModuleClass cpu).link ∧
    (observedModuleClass cpu).bytes.length ≤ 1024 := by
  cases cpu <;> decide +kernel

theorem module_class_to_machine (cpu : Target) (tag : Word) :
    ImportPolicy.ModuleClass.evaluate cpu (observedModuleClass cpu).link (observedModuleClass cpu).bytes tag =
      some (.returned (moduleClassInAxiom tag.toInt)) := by
  rw [module_class_equation]
  exact ImportPolicy.ModuleClass.machine cpu _ _ (module_class_certificate cpu).1 (module_class_certificate cpu).2.1 tag

-- For any declared file role, a document cannot take the source branch.
theorem module_document (cpu : Target) (tag : Word) (lo : 3 ≤ tag.toInt) (hi : tag.toInt < 6) :
    ImportPolicy.ModuleClass.evaluate cpu (observedModuleClass cpu).link
      (observedModuleClass cpu).bytes tag = some (.returned 2) := by
  rw [module_class_to_machine, module_class_equation,
    (ImportPolicy.ModuleClass.categories tag.toInt (by omega) hi).2.2.mpr lo]
  rfl

#rests_on_nothing_assumed module_class_equation module_class_certificate module_class_to_machine
  module_document

def observedReserve : Target → Image
  | .arm64 => checkedImage "arm64" "optionStart"
  | .x86_64 => checkedImage "x86_64" "optionStart"

set_option maxRecDepth 16384 in
set_option maxHeartbeats 5000000 in
theorem reserve_certificate (cpu : Target) :
    fitsSpan (observedReserve cpu).bytes.length cpu (observedReserve cpu).link = true ∧
    (observedReserve cpu).bytes = Options.Reserve.bytes cpu (observedReserve cpu).link := by
  cases cpu <;> decide +kernel

theorem reserve_to_machine (cpu : Target) (lo hi width : Word) :
    Options.Reserve.evaluate cpu (observedReserve cpu).link (observedReserve cpu).bytes lo hi width =
      some (.returned (reserveInAxiom lo.toInt hi.toInt width.toInt)) := by
  rw [reserve_equation]
  exact Options.Reserve.machine cpu _ _ (reserve_certificate cpu).1 (reserve_certificate cpu).2 lo hi width

theorem linked_reservation (cpu : Target) (lo hi width : Word) (addr : Int)
    (result : Options.Reserve.evaluate cpu (observedReserve cpu).link
      (observedReserve cpu).bytes lo hi width = some (.returned addr)) (ok : addr ≠ 0) :
    900000 ≤ lo.toInt ∧ lo.toInt ≤ addr ∧ addr < hi.toInt ∧
    addr + width.toInt = hi.toInt ∧ hi.toInt ≤ 1870000 := by
  rw [reserve_to_machine, reserve_equation] at result
  cases result
  exact (Options.Reserve.exact _ _ _).2 ok

#rests_on_nothing_assumed reserve_equation reserve_certificate reserve_to_machine linked_reservation

def observedPlan : Target → Image
  | .arm64 => checkedImage "arm64" "domainPlan"
  | .x86_64 => checkedImage "x86_64" "domainPlan"

set_option maxRecDepth 16384 in
set_option maxHeartbeats 5000000 in
theorem plan_certificate (cpu : Target) :
    fitsSpan (observedPlan cpu).bytes.length cpu (observedPlan cpu).link = true ∧
    (observedPlan cpu).bytes = DomainReader.Plans.bytes cpu (observedPlan cpu).link := by
  cases cpu <;> decide +kernel

theorem plan_to_machine (cpu : Target) (op : Word) (left right : Bool) :
    DomainReader.Plans.evaluate cpu (observedPlan cpu).link (observedPlan cpu).bytes op left right =
      some (.returned (planInAxiom op.toInt left right)) := by
  rw [plan_equation]
  exact DomainReader.Plans.machine cpu _ _ (plan_certificate cpu).1 (plan_certificate cpu).2 op left right

open DomainReader DomainReader.Plans in
theorem linked_membership (cpu : Target) (word : Word) (op : Operation)
    (decoded : word.toInt = token op) (left right a b : Bool) :
    ∃ plan : Nat, Plans.evaluate cpu (observedPlan cpu).link (observedPlan cpu).bytes word left right =
      some (.returned plan) ∧ holds plan a b =
        if enumerable op left right then some (applySet op a b) else none := by
  refine ⟨planInAxiom word.toInt left right, plan_to_machine cpu word left right, ?_⟩
  rw [plan_equation, decoded, semantics]

#rests_on_nothing_assumed plan_equation plan_certificate plan_to_machine linked_membership

def observedSymbols : Target → Image
  | .arm64 => checkedImage "arm64" "setSymbol"
  | .x86_64 => checkedImage "x86_64" "setSymbol"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem symbols_certificate (cpu : Target) :
    fits cpu (observedSymbols cpu).link = true ∧
    (observedSymbols cpu).bytes = DomainReader.Symbols.bytes cpu (observedSymbols cpu).link ∧
    (observedSymbols cpu).bytes.length ≤ 1024 := by
  cases cpu <;> decide +kernel

theorem symbols_to_machine (cpu : Target) (x : Word) :
    DomainReader.Symbols.evaluate cpu (observedSymbols cpu).link (observedSymbols cpu).bytes x =
      some (.returned (DomainReader.Symbols.lookup x.toInt symbolsInAxiom)) := by
  rw [symbols_equation]
  exact DomainReader.Symbols.machine cpu _ _ (symbols_certificate cpu).1 (symbols_certificate cpu).2.1 x

#rests_on_nothing_assumed symbols_equation symbols_certificate symbols_to_machine

def observedRank : Target → Image
  | .arm64 => checkedImage "arm64" "domainRank"
  | .x86_64 => checkedImage "x86_64" "domainRank"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem rank_certificate (cpu : Target) :
    fits cpu (observedRank cpu).link = true ∧
    (observedRank cpu).bytes = DomainReader.bytes cpu (observedRank cpu).link ∧
    (observedRank cpu).bytes.length ≤ 1024 := by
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

/-- For each observed compiler, the nonzero results of its linked
selection routine are exactly the positions in the compile inventory. -/
theorem unlisted_returns_zero (cpu : Target) (word : Word) :
    Driver.TargetMode.evaluate cpu (observedMode cpu).link (observedAssembly cpu).link
      (observedMode cpu).bytes (observedAssembly cpu).bytes word = some (.returned 0) ↔
      word.toInt ∉ Driver.TargetMode.listed false := by
  rw [mode_to_machine, mode_equation, Driver.TargetMode.listed_iff]
  simp

#rests_on_nothing_assumed mode_equation mode_certificate mode_to_machine unlisted_returns_zero

def observedWidth : Bool → Target → Image
  | false, .arm64 => checkedImage "arm64" "scalarWidth"
  | false, .x86_64 => checkedImage "x86_64" "scalarWidth"
  | true, .arm64 => checkedImage "arm64" "wordWidth"
  | true, .x86_64 => checkedImage "x86_64" "wordWidth"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 5000000 in
theorem width_certificate (decoded : Bool) (cpu : Target) :
    fits cpu (observedWidth decoded cpu).link = true ∧
    (observedWidth decoded cpu).bytes = Identifiers.bytes (middleCut decoded) (highCut decoded)
      cpu (observedWidth decoded cpu).link ∧
    (observedWidth decoded cpu).bytes.length ≤ 1024 := by
  cases decoded <;> cases cpu <;> decide +kernel

theorem width_to_machine (decoded : Bool) (cpu : Target) (b : Word) :
    Identifiers.evaluate (middleCut decoded) (highCut decoded) cpu
      (observedWidth decoded cpu).link (observedWidth decoded cpu).bytes b =
      some (.returned (widthInAxiom decoded b.toInt)) := by
  rw [width_equation]
  exact Identifiers.machine _ _ cpu _ _ (by cases decoded <;> decide) (by cases decoded <;> decide)
    (width_certificate decoded cpu).1 (width_certificate decoded cpu).2.1 b

theorem width_of_character (decoded : Bool) (cpu : Target) (c : Char) :
    Identifiers.evaluate (middleCut decoded) (highCut decoded) cpu
      (observedWidth decoded cpu).link (observedWidth decoded cpu).bytes
      (BitVec.ofNat 64 (if decoded then c.val.toNat else (Identifiers.lead c).toNat)) =
      some (.returned (String.utf8EncodeChar c).length) := by
  have small (n : Nat) (bound : n < 2^32) : (BitVec.ofNat 64 n).toInt = (n : Int) := by
    simp [BitVec.toInt, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (show n < 2^64 by omega)]
    omega
  rw [width_to_machine, width_equation]
  cases decoded
  · have h : (Identifiers.lead c).toNat < 2^8 := (Identifiers.lead c).toNat_lt
    rw [small _ (by simp; omega)]
    exact congrArg (fun n : Nat => some (Outcome.returned n)) (Identifiers.scalar c)
  · rw [small _ (by simp; exact c.val.toNat_lt)]
    exact congrArg (fun n : Nat => some (Outcome.returned n)) (Identifiers.decoded c)

#rests_on_nothing_assumed width_equation width_certificate width_to_machine width_of_character

def observedHint : Target → Image
  | .arm64 => checkedImage "arm64" "wordHint"
  | .x86_64 => checkedImage "x86_64" "wordHint"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 4000000 in
theorem hint_certificate (cpu : Target) :
    fits cpu (observedHint cpu).link = true ∧
    (observedHint cpu).bytes = FolderWords.bytes cpu (observedHint cpu).link ∧
    (observedHint cpu).bytes.length ≤ 1024 := by
  cases cpu <;> decide +kernel

theorem hint_to_machine (cpu : Target) (total en de : Word) :
    FolderWords.evaluate cpu (observedHint cpu).link (observedHint cpu).bytes total en de =
      some (.returned (hintInAxiom total.toInt en.toInt de.toInt)) := by
  rw [hint_equation]
  exact FolderWords.machine cpu _ _ (hint_certificate cpu).1 (hint_certificate cpu).2.1 total en de

#rests_on_nothing_assumed hint_equation hint_certificate hint_to_machine

def observedKey : Target → Image
  | .arm64 => checkedImage "arm64" "patternKey"
  | .x86_64 => checkedImage "x86_64" "patternKey"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem key_certificate (cpu : Target) :
    fits cpu (observedKey cpu).link = true ∧
    (observedKey cpu).bytes = PatternKeys.bytes cpu (observedKey cpu).link := by
  cases cpu <;> decide +kernel

theorem key_to_machine (cpu : Target) (group scalar : Word) :
    PatternKeys.evaluate cpu (observedKey cpu).link (observedKey cpu).bytes group scalar =
      some (patternInAxiom group.toInt scalar.toInt) := by
  rw [pattern_equation]
  exact PatternKeys.machine cpu _ _ (key_certificate cpu).1 (key_certificate cpu).2 group scalar

theorem key_before_end (cpu : Target) (group scalar : Word)
    (g : 0 ≤ group.toInt ∧ group.toInt ≤ 2)
    (s : 0 ≤ scalar.toInt ∧ scalar.toInt < 1114112) :
    ∃ k, PatternKeys.evaluate cpu (observedKey cpu).link (observedKey cpu).bytes group scalar =
      some (.returned k) ∧ 0 ≤ k ∧ k < 3342336 := by
  rw [key_to_machine, pattern_equation, PatternKeys.valid_key _ _ (by omega) s]
  have := PatternKeys.sentinel _ _ g s
  exact ⟨_, rfl, this.1, by omega⟩

#rests_on_nothing_assumed pattern_equation key_certificate key_to_machine key_before_end

def observedPair : Target → Image
  | .arm64 => checkedImage "arm64" "pairScalar"
  | .x86_64 => checkedImage "x86_64" "pairScalar"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem pair_certificate (cpu : Target) :
    fits cpu (observedPair cpu).link = true ∧
    (observedPair cpu).bytes = Escapes.bytes cpu (observedPair cpu).link := by
  cases cpu <;> decide +kernel

theorem pair_to_machine (cpu : Target) (h l : Word)
    (hi : 55296 ≤ h.toInt ∧ h.toInt ≤ 56319) (lo : 56320 ≤ l.toInt ∧ l.toInt ≤ 57343) :
    let c := pairInAxiom h.toInt l.toInt
    Escapes.evaluate cpu (observedPair cpu).link (observedPair cpu).bytes h l =
      some (.returned c) ∧ 65536 ≤ c ∧ c ≤ 1114111 ∧
    (c - 65536) / 1024 + 55296 = h.toInt ∧ (c - 65536) % 1024 + 56320 = l.toInt := by
  rw [pair_equation, Escapes.machine _ _ _ _ _ (pair_certificate cpu).1 (pair_certificate cpu).2]
  obtain ⟨eq, rest⟩ := Escapes.recover _ _ hi lo
  exact ⟨congrArg some eq, rest⟩

/-- Every ordinal of the two modeled loops selects arguments for which
the observed function returns exactly the next Unicode scalar. -/
theorem pair_round_to_machine (cpu : Target) (k : Nat) (valid : k < 1048576) :
    Ranges.roundAt Ranges.outer (2^63 - 1) (k / 1024) = .atValue (Ranges.high k).toInt ∧
    Ranges.roundAt Ranges.inner (2^63 - 1) (k % 1024) = .atValue (Ranges.low k).toInt ∧
    Escapes.evaluate cpu (observedPair cpu).link (observedPair cpu).bytes
      (Ranges.high k) (Ranges.low k) = some (.returned (65536 + (k : Int))) := by
  obtain ⟨a, b⟩ := Ranges.pair_round (2^63 - 1) (by decide) k valid
  obtain ⟨h, h', l, l', eq⟩ := Ranges.pair_position k valid
  refine ⟨a, b, ?_⟩
  have linked := (pair_to_machine cpu (Ranges.high k) (Ranges.low k) ⟨h, h'⟩ ⟨l, l'⟩).1
  rw [pair_equation, eq] at linked
  exact linked

#rests_on_nothing_assumed pair_equation pair_certificate pair_to_machine pair_round_to_machine

def observedProduct : Target → Image
  | .arm64 => checkedImage "arm64" "productIndex"
  | .x86_64 => checkedImage "x86_64" "productIndex"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem index_certificate (cpu : Target) :
    fits cpu (observedProduct cpu).link = true ∧
    (observedProduct cpu).bytes = ProductIndex.bytes cpu (observedProduct cpu).link := by
  cases cpu <;> decide +kernel

theorem index_to_machine (cpu : Target) (p r d : Word) (size : Int)
    (prior : 0 ≤ p.toInt ∧ p.toInt < size) (digit : 0 ≤ d.toInt ∧ d.toInt < r.toInt)
    (limit : size * r.toInt ≤ 62) :
    ProductIndex.evaluate cpu (observedProduct cpu).link (observedProduct cpu).bytes p r d =
      some (.returned (indexInAxiom p.toInt r.toInt d.toInt)) ∧
    0 ≤ indexInAxiom p.toInt r.toInt d.toInt ∧ indexInAxiom p.toInt r.toInt d.toInt < size * r.toInt := by
  rw [index_equation]
  exact ⟨ProductIndex.machine cpu _ _ (index_certificate cpu).1 (index_certificate cpu).2
    p r d size prior digit limit, ProductIndex.extend prior digit⟩

#rests_on_nothing_assumed index_equation index_certificate index_to_machine

def observedEnd : Target → Image
  | .arm64 => checkedImage "arm64" "crossesEnd"
  | .x86_64 => checkedImage "x86_64" "crossesEnd"

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem end_test_certificate (cpu : Target) :
    fits cpu (observedEnd cpu).link = true ∧
    (observedEnd cpu).bytes = Ranges.bytes cpu (observedEnd cpu).link := by
  cases cpu <;> decide +kernel

theorem end_test_to_machine (cpu : Target) (v last step : Word)
    (hi : Ranges.safe last.toInt) (stride : Ranges.safe step.toInt) :
    Ranges.evaluate cpu (observedEnd cpu).link (observedEnd cpu).bytes v last step =
      some (.returned (endTestInAxiom v.toInt last.toInt step.toInt)) := by
  rw [end_test_equation]
  exact Ranges.guard_machine cpu _ _ (end_test_certificate cpu).1
    (end_test_certificate cpu).2 v last step hi stride

theorem end_test_stops (cpu : Target) (v last step : Word)
    (lo : Ranges.safe v.toInt) (hi : Ranges.safe last.toInt)
    (stride : Ranges.safe step.toInt) (positive : 0 < step.toInt) :
    Ranges.evaluate cpu (observedEnd cpu).link (observedEnd cpu).bytes v last step =
      some (.returned 1) ↔ last.toInt < v.toInt + step.toInt := by
  rw [end_test_to_machine cpu v last step hi stride, end_test_equation]
  simpa using (Ranges.guarded_advance ⟨v.toInt, last.toInt, step.toInt⟩ v.toInt lo hi positive).1

#rests_on_nothing_assumed end_test_equation end_test_certificate end_test_to_machine end_test_stops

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
    (observedWeight cpu).bytes.length ≤ 1024 := by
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
    (observedSum cpu).bytes.length ≤ 1024 := by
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
