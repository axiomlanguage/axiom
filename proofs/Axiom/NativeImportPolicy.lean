import Axiom.NativeRustSlots

/-!
# Shared workspace import decisions

The import decisions and their codes model compiler/import-policy.ax.
Facts are supplied by the caller. They include the status of a target,
the shape of its import, direct exports, competing bindings and resolution
of a use in its own lexical scope. This does not prove parsing, lookup,
diagnostic placement or program execution. In particular, importOk from
one check can mean only that this check has no further finding.
ModuleClass separately checks the dispatch on the file tag. Its source
and both linked encodings are validated in CheckRustSlots.
-/

namespace Axiom.Native.ImportPolicy

structure ImportFacts where
  fileLevel : Bool
  complete : Bool
  supported : Bool
  available : Bool
  draft : Bool
  document : Bool
  oneWhole : Bool
  anyWhole : Bool

inductive ImportIssue where
  | importOk | inspectExports | wrongScope | unfinishedImport | unsupportedPath
  | unavailableFile | draftFile | wholeDocumentRequired | sourceAsDocument
  | absentExport | localCollision | draftReference | draftValue | absentReference
  | multipleReferences
  deriving DecidableEq

open ImportIssue

def importDecision (f : ImportFacts) : ImportIssue :=
  if !f.fileLevel then wrongScope
  else if !f.complete then unfinishedImport
  else if !f.supported then unsupportedPath
  else if !f.available then unavailableFile
  else if f.draft then draftFile
  else if f.document then
    if f.oneWhole then importOk else wholeDocumentRequired
  else if f.anyWhole then sourceAsDocument
  else inspectExports

structure ExportFacts where
  decision : ImportIssue
  named : Bool
  supplied : Bool

def exportDecision (f : ExportFacts) : ImportIssue :=
  if f.decision = inspectExports ∧ f.named ∧ !f.supplied then absentExport else importOk

structure LocalFacts where
  fileLevel : Bool
  otherImport : Bool
  ownDeclaration : Bool

def localDecision (f : LocalFacts) : ImportIssue :=
  if f.fileLevel && (f.otherImport || f.ownDeclaration) then localCollision else importOk

structure ReferenceFacts where
  present : Bool
  many : Bool
  fromDraft : Bool
  constraintDraft : Bool

def referenceDecision (f : ReferenceFacts) : ImportIssue :=
  if f.many then multipleReferences
  else if f.present then importOk
  else if f.fromDraft then draftReference
  else if f.constraintDraft then draftValue
  else absentReference

def importCode : ImportIssue → String
  | importOk | inspectExports => ""
  | wrongScope => "import-scope"
  | unfinishedImport => "open-import"
  | unsupportedPath => "unsupported-import"
  | unavailableFile => "missing-import"
  | draftFile => "unvalidated-import"
  | wholeDocumentRequired | sourceAsDocument => "document-import-form"
  | absentExport => "missing-import-name"
  | localCollision => "ambiguous-import"
  | draftReference => "unvalidated-reference"
  | draftValue => "unvalidated-value"
  | absentReference => "missing-reference"
  | multipleReferences => "ambiguous-reference"

def Ready (f : ImportFacts) : Prop :=
  f.fileLevel ∧ f.complete ∧ f.supported ∧ f.available ∧ f.draft = false

/-- Each earlier failure takes priority over all later facts. -/
theorem precedence (f : ImportFacts) :
    (importDecision f = wrongScope ↔ f.fileLevel = false) ∧
    (importDecision f = unfinishedImport ↔ f.fileLevel ∧ f.complete = false) ∧
    (importDecision f = unsupportedPath ↔ f.fileLevel ∧ f.complete ∧ f.supported = false) ∧
    (importDecision f = unavailableFile ↔ f.fileLevel ∧ f.complete ∧ f.supported ∧
      f.available = false) ∧
    (importDecision f = draftFile ↔ f.fileLevel ∧ f.complete ∧ f.supported ∧
      f.available ∧ f.draft) := by
  unfold importDecision
  grind

/-- The caller supplies oneWhole and anyWhole. Even contradictory flags
have a deterministic answer. A whole document never exposes export names. -/
theorem forms (f : ImportFacts) :
    (importDecision f = importOk ↔ Ready f ∧ f.document ∧ f.oneWhole) ∧
    (importDecision f = wholeDocumentRequired ↔ Ready f ∧ f.document ∧ f.oneWhole = false) ∧
    (importDecision f = sourceAsDocument ↔ Ready f ∧ f.document = false ∧ f.anyWhole) ∧
    (importDecision f = inspectExports ↔ Ready f ∧ f.document = false ∧ f.anyWhole = false) := by
  unfold Ready importDecision
  grind

theorem exports (f : ExportFacts) :
    (exportDecision f = absentExport ↔
      f.decision = inspectExports ∧ f.named ∧ f.supplied = false) ∧
    (exportDecision f = importOk ↔
      f.decision ≠ inspectExports ∨ f.named = false ∨ f.supplied) := by
  unfold exportDecision
  grind

theorem collision (f : LocalFacts) :
    (localDecision f = localCollision ↔ f.fileLevel ∧ (f.otherImport ∨ f.ownDeclaration)) ∧
    (localDecision f = importOk ↔
      f.fileLevel = false ∨ f.otherImport = false ∧ f.ownDeclaration = false) := by
  unfold localDecision
  grind

theorem references (f : ReferenceFacts) :
    (referenceDecision f = multipleReferences ↔ f.many) ∧
    (referenceDecision f = importOk ↔ f.many = false ∧ f.present) ∧
    (referenceDecision f = draftReference ↔
      f.many = false ∧ f.present = false ∧ f.fromDraft) ∧
    (referenceDecision f = draftValue ↔
      f.many = false ∧ f.present = false ∧ f.fromDraft = false ∧ f.constraintDraft) ∧
    (referenceDecision f = absentReference ↔ f.many = false ∧ f.present = false ∧
      f.fromDraft = false ∧ f.constraintDraft = false) := by
  unfold referenceDecision
  grind

/-- This is a derived judgment, not a fifth decision in the executable
policy. A checked named import needs positive evidence at every gate. -/
def CheckedName (f : ImportFacts) (named supplied other own : Bool) : Prop :=
  importDecision f = inspectExports ∧ named ∧
  exportDecision ⟨importDecision f, named, supplied⟩ = importOk ∧
  localDecision ⟨f.fileLevel, other, own⟩ = importOk

theorem checked_name (f : ImportFacts) (named supplied other own : Bool) :
    CheckedName f named supplied other own ↔
      Ready f ∧ f.document = false ∧ f.anyWhole = false ∧ named ∧ supplied ∧
      other = false ∧ own = false := by
  unfold CheckedName
  rw [(exports _).2, (collision _).2]
  have inspect := (forms f).2.2.2
  unfold Ready at *
  grind

/-- A failed target can still collide with another local name. Neither
a diagnostic from exportDecision nor its silence changes the result. -/
theorem independent_collision (f : ImportFacts) (named supplied other own : Bool)
    (here : f.fileLevel) (conflict : other ∨ own) :
    localDecision ⟨f.fileLevel, other, own⟩ = localCollision ∧
    ¬CheckedName f named supplied other own := by
  rw [(collision _).1, checked_name]
  exact ⟨⟨here, conflict⟩, by grind⟩

/-- A present unambiguous definition can shadow a draft. That success
does not validate the imported name. A missing definition never succeeds. -/
theorem failed_import (f : ImportFacts) (ref : ReferenceFacts) (named supplied other own : Bool)
    (blocked : ¬Ready f ∨ f.document ∨ f.anyWhole) :
    exportDecision ⟨importDecision f, named, supplied⟩ = importOk ∧
    ¬CheckedName f named supplied other own ∧
    (referenceDecision ref = importOk → ref.present ∧ ref.many = false) := by
  have deny : importDecision f ≠ inspectExports := by
    intro inspect
    have := (forms f).2.2.2.mp inspect
    grind
  exact ⟨(exports _).2.mpr (Or.inl deny), fun yes => deny yes.1,
    fun yes => ((references ref).2.1.mp yes).symm⟩

theorem code_silent (issue : ImportIssue) :
    importCode issue = "" ↔ issue = importOk ∨ issue = inspectExports := by
  cases issue <;> decide

/- The executable fixture emits one line per fact record. It includes
the issue number, since a diagnostic code alone cannot distinguish the
two document failures or the two silent import decisions. -/

def issueNumber : ImportIssue → Nat
  | importOk => 0
  | inspectExports => 1
  | wrongScope => 2
  | unfinishedImport => 3
  | unsupportedPath => 4
  | unavailableFile => 5
  | draftFile => 6
  | wholeDocumentRequired => 7
  | sourceAsDocument => 8
  | absentExport => 9
  | localCollision => 10
  | draftReference => 11
  | draftValue => 12
  | absentReference => 13
  | multipleReferences => 14

def issues : List ImportIssue :=
  [importOk, inspectExports, wrongScope, unfinishedImport, unsupportedPath,
   unavailableFile, draftFile, wholeDocumentRequired, sourceAsDocument, absentExport,
   localCollision, draftReference, draftValue, absentReference, multipleReferences]

theorem numbering (d : ImportIssue) :
    issueNumber d < 15 ∧ issues[issueNumber d]? = some d := by
  cases d <;> decide

theorem distinct_numbers (d e : ImportIssue) : issueNumber d = issueNumber e ↔ d = e := by
  constructor
  · intro eq
    have left := (numbering d).2
    rw [eq, (numbering e).2] at left
    exact (Option.some.inj left).symm
  · exact congrArg issueNumber

inductive Query where
  | source (f : ImportFacts)
  | exported (f : ExportFacts)
  | binding (f : LocalFacts)
  | use (f : ReferenceFacts)

def Query.answer : Query → ImportIssue
  | .source f => importDecision f
  | .exported f => exportDecision f
  | .binding f => localDecision f
  | .use f => referenceDecision f

def Query.name : Query → String
  | .source _ => "importDecision"
  | .exported _ => "exportDecision"
  | .binding _ => "localDecision"
  | .use _ => "referenceDecision"

private def push (b : Bool) (n : Nat) := b.toNat + 2 * n
private def bit (n : Nat) := decide (n % 2 = 1)

private theorem bit_push (b : Bool) (n : Nat) : bit (push b n) = b := by
  cases b <;> simp [push, bit] <;> omega

private theorem rest_push (b : Bool) (n : Nat) : push b n / 2 = n := by
  have := b.toNat_lt
  unfold push
  omega

def Query.mask : Query → Nat
  | .source f =>
    push f.fileLevel <| push f.complete <| push f.supported <| push f.available <|
    push f.draft <| push f.document <| push f.oneWhole <| push f.anyWhole 0
  | .exported f => push f.named <| push f.supplied (issueNumber f.decision)
  | .binding f => push f.fileLevel <| push f.otherImport <| push f.ownDeclaration 0
  | .use f => push f.present <| push f.many <| push f.fromDraft <| push f.constraintDraft 0

def Query.index (q : Query) := q.mask + match q with
  | .source _ => 0
  | .exported _ => 256
  | .binding _ => 316
  | .use _ => 324

private def sourceAt (i : Nat) : Query :=
  let j := i / 2
  let k := j / 2
  let l := k / 2
  let m := l / 2
  let n := m / 2
  let o := n / 2
  .source ⟨bit i, bit j, bit k, bit l, bit m, bit n, bit o, bit (o / 2)⟩

private def exportAt (i : Nat) : Query :=
  .exported ⟨issues[i / 2 / 2]?.getD importOk, bit i, bit (i / 2)⟩

private def localAt (i : Nat) : Query :=
  .binding ⟨bit i, bit (i / 2), bit (i / 2 / 2)⟩

private def referenceAt (i : Nat) : Query :=
  .use ⟨bit i, bit (i / 2), bit (i / 2 / 2), bit (i / 2 / 2 / 2)⟩

def queryAt (i : Nat) :=
  if i < 256 then sourceAt i
  else if i < 316 then exportAt (i - 256)
  else if i < 324 then localAt (i - 316)
  else referenceAt (i - 324)

private theorem push_bound {b : Bool} {n limit : Nat} (small : n < limit / 2) :
    push b n < limit := by
  have := b.toNat_lt
  unfold push
  omega

private theorem segments (i : Nat) :
    (i < 256 → i + 0 < 340 ∧ queryAt (i + 0) = sourceAt i) ∧
    (i < 60 → i + 256 < 340 ∧ queryAt (i + 256) = exportAt i) ∧
    (i < 8 → i + 316 < 340 ∧ queryAt (i + 316) = localAt i) ∧
    (i < 16 → i + 324 < 340 ∧ queryAt (i + 324) = referenceAt i) := by
  simp only [queryAt, Nat.add_sub_cancel, Nat.add_zero]
  grind

/-- Every Boolean record has an exact location in the report. This
also covers the export decision for each of the fifteen input issues. -/
theorem exhaustive (q : Query) : q.index < 340 ∧ queryAt q.index = q := by
  cases q with
  | source f =>
    have bound : (Query.source f).mask < 256 := by
      rw [Query.mask]
      repeat apply push_bound
      decide
    obtain ⟨lt, eq⟩ := (segments _).1 bound
    exact ⟨lt, eq.trans (by simp only [sourceAt, Query.mask, bit_push, rest_push])⟩
  | exported f =>
    have bound : (Query.exported f).mask < 60 := by
      rw [Query.mask]
      exact push_bound (push_bound (numbering f.decision).1)
    obtain ⟨lt, eq⟩ := (segments _).2.1 bound
    exact ⟨lt, eq.trans (by simp [exportAt, Query.mask, bit_push, rest_push, (numbering f.decision).2])⟩
  | binding f =>
    have bound : (Query.binding f).mask < 8 := by
      rw [Query.mask]
      repeat apply push_bound
      decide
    obtain ⟨lt, eq⟩ := (segments _).2.2.1 bound
    exact ⟨lt, eq.trans (by simp only [localAt, Query.mask, bit_push, rest_push])⟩
  | use f =>
    have bound : (Query.use f).mask < 16 := by
      rw [Query.mask]
      repeat apply push_bound
      decide
    obtain ⟨lt, eq⟩ := (segments _).2.2.2 bound
    exact ⟨lt, eq.trans (by simp only [referenceAt, Query.mask, bit_push, rest_push])⟩

def row (q : Query) :=
  let code := importCode q.answer
  let shown := if code = "" then "-" else code
  s!"{q.name} {q.mask} {issueNumber q.answer} {shown}"

def expected := (List.range 340).map (fun i => row (queryAt i))

def accepts (report : String) := decide (report.splitOn "\n" = expected ++ [""])

/-- The checker requires all records, in order, with a single terminating
LF per line. It checks both the decision and the diagnostic code. -/
theorem accepted_line {report : String} (ok : accepts report = true) (q : Query) :
    (report.splitOn "\n")[q.index]? = some (row q) := by
  obtain ⟨bound, exactQuery⟩ := exhaustive q
  have inside : q.index < expected.length := by simpa [expected] using bound
  rw [show report.splitOn "\n" = expected ++ [""] from of_decide_eq_true ok,
    List.getElem?_append_left inside, List.getElem?_eq_getElem inside]
  simp [expected, exactQuery]

theorem unique_line {a b : Query} (same : a.index = b.index) : a = b := by
  have left := (exhaustive a).2
  rw [same, (exhaustive b).2] at left
  exact left.symm

namespace ModuleClass

-- Ordinals in the source declaration. Only tags 0..5 are valid inputs.
-- Keep the total decision as well, to check every possible register value.
def classify (tag : Int) : Nat :=
  if tag = 0 then 0 else if tag = 1 ∨ tag = 2 then 1 else 2

theorem categories (tag : Int) (low : 0 ≤ tag) (high : tag < 6) :
    (classify tag = 0 ↔ tag = 0) ∧
    (classify tag = 1 ↔ tag = 1 ∨ tag = 2) ∧
    (classify tag = 2 ↔ 3 ≤ tag) := by
  unfold classify
  split
  · omega
  · split <;> omega

open RustSlots RustSlots.Op

def code : List RustSlots.Op :=
  [enter, arg, lit 0, RustSlots.Op.eq, ifZero 3, lit 0, ret, jumpNext,
   arg, lit 1, RustSlots.Op.eq, dup, lit 0, RustSlots.Op.eq, ifZero 4, popTop,
   arg, lit 2, RustSlots.Op.eq, ifZero 3, lit 1, ret, jumpNext, lit 2, ret, endFn]

set_option maxRecDepth 8192 in
theorem decision (tag : Int) : run tag 26 code [] = .returned (classify tag) := by
  by_cases zero : tag = 0
  · subst tag; decide
  by_cases one : tag = 1
  · subst tag; decide
  by_cases two : tag = 2
  · subst tag; decide
  simp [run, runWith, code, classify, zero, one, two]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (tag : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (run tag.toInt 26 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (tag : Word) :
    evaluate cpu l image tag = some (.returned (classify tag.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (tag : Word) : evaluate cpu l image tag = none := by
  simp [evaluate, bad]

end ModuleClass

end Axiom.Native.ImportPolicy
