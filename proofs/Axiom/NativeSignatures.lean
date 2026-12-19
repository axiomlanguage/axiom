import Axiom.NativeRegionCalls

/-!
# Checking frames against a separate signature projection

The projection lists verified definitions in op 11 order and counts op 13
instructions, including early returns. It supplies resolved result metadata,
never the emitter's decision about reclamation. This checker recomputes that
decision, fixes the argument count, and checks every emitted AxFn routine.

The manifest must faithfully describe the same verified program. Assembly
recognition uses the compiler's dialect and assumes no jumps around required
instructions. The semantic results require the stack activity, heap trace,
typing and enabled pools of NativeRegionCalls and NativeLifetime. Instruction
decoding and correctness of the source type checker remain separate.
-/

namespace Axiom.Native.Signatures

open Guards Guards.Frames Lifetime

structure Row where
  id : Nat
  arity : Nat
  result : Lifetime.Result
  returns : Nat

structure Manifest where
  flags : Pools
  rows : List Row

def label (row : Row) := "AxFn" ++ toString row.id ++ ":"

def rowText (row : Row) : String :=
  let r := row.result
  s!"{row.id} {row.arity} {r.tag} {r.kind} {r.aliasTag} {r.aliasKind} {row.returns}"

def encode (m : Manifest) : String :=
  let b := fun v : Bool => if v then "1" else "0"
  let p := m.flags
  let header := s!"AxiomFrames 1 {b p.lists} {b p.grids} {b p.texts}"
  String.intercalate "\n" (header :: m.rows.map rowText) ++ "\n"

private def flag : String → Option Bool
  | "0" => some false
  | "1" => some true
  | _ => none

private def header (s : String) : Option Pools := do
  let ["AxiomFrames", "1", l, g, t] := s.splitOn " " | none
  return ⟨← flag l, ← flag g, ← flag t⟩

private def number (s : String) : Option Int := do
  guard (s.utf8ByteSize ≤ 20)
  let n ← s.toInt?
  guard (-(2^63) ≤ n ∧ n < 2^63)
  return n

private def rowOf (s : String) : Option Row := do
  let [id, arity, tag, kind, target, aliasKind, returns] := s.splitOn " " | none
  return ⟨(← number id).toNat, (← number arity).toNat,
    ⟨← number tag, ← number kind, ← number target, ← number aliasKind⟩, (← number returns).toNat⟩

def descriptor (tag kind : Int) : Bool :=
  if 344 < tag ∧ tag < 8192 then decide (kind ≤ 0) else kind == 0

def validRow (row : Row) : Bool :=
  let r := row.result
  decide ((row.id = 302 ∨ 345 ≤ row.id ∧ row.id < 8192) ∧
    1 ≤ row.arity ∧ row.arity ≤ 6 ∧ 301 ≤ r.tag) &&
  descriptor r.tag r.kind && descriptor r.aliasTag r.aliasKind &&
  if r.kind = -5 then decide (0 < r.aliasTag) else r.aliasTag == 0

def validManifest (m : Manifest) : Bool :=
  let ids := m.rows.map Row.id
  ids.contains 302 && decide ids.Nodup && m.rows.all validRow

private def readRows (text : String) : Option Manifest := do
  let h :: rest := text.splitOn "\n" | none
  let p ← header h
  let rows ← rest.dropLast.mapM rowOf
  return ⟨p, rows⟩

/-- Re-encoding enforces ASCII, single spaces, canonical signed decimal
and exactly one final LF, even if a numeric parser accepts other forms. -/
def parse (text : String) : Option Manifest := do
  let m ← readRows text
  if encode m == text && validManifest m then some m else none

theorem canonical {text : String} {m : Manifest} (ok : parse text = some m) :
    encode m = text ∧ 302 ∈ m.rows.map Row.id ∧ (m.rows.map Row.id).Nodup ∧
      ∀ row ∈ m.rows, validRow row = true := by
  simp [parse, Option.bind_eq_some_iff, validManifest, and_assoc] at ok
  obtain ⟨m', _, eq, main, unique, rows, rfl⟩ := ok
  exact ⟨eq, List.mem_map.mpr main, unique, rows⟩

/-- The caller area is read only by the argument-copy sequence. Local
loads use negative offsets on x86 and ldur on ARM. -/
def incoming (p : Platform) (line : String) : Bool :=
  if p.arm then line.startsWith "    ldr x0, [x29, #"
  else line.startsWith "    movq " && !line.startsWith "    movq -" &&
    line.endsWith "(%rbp), %rax"

def start (p : Platform) (flags : Pools) (row : Row) :=
  prologue p flags row.arity (reclaim row.result)

def checkRow (p : Platform) (flags : Pools) (row : Row) (f : Lines) : Bool :=
  f.head? == some (label row) &&
  f.tail.countP (incoming p) == row.arity &&
  f.tail.count "    ret" == row.returns &&
  accepts p flags f.tail row.arity (reclaim row.result) &&
  (f.tail.drop (start p flags row).length).all (fun line => !incoming p line)

/-- Match the actual allocation labels as well as the pool references.
CheckGuards independently checks the complete header and access templates. -/
private def declared (p : Platform) (lines : Lines) (name : String) (bytes : Nat) : Bool :=
  let mac := ".zerofill __DATA,__bss," ++ name ++ ","
  let linux := name ++ ":"
  let site := fun l : String => l == linux || l.startsWith mac
  let header := if p.mac then [mac ++ toString bytes ++ ",3"]
    else [linux, "    .zero " ++ toString bytes]
  lines.countP site == 1 && header.isPrefixOf (lines.dropWhile fun l => !site l)

def allocations (p : Platform) (lines : Lines) : Pools :=
  let has := declared p lines
  ⟨has "AxListCount" 8 && has "AxLists" 8388608,
   has "AxGridCount" 16 && has "AxGridMeta" 1048576 && has "AxGridData" 8388608,
   has "AxTextState" 262160 && has "AxTextPool" 8388608⟩

/-- An isolated counter, descriptor or helper reference is a pool use
even if the allocation is missing. Static AxTexts literals are separate. -/
def mentions (lines : Lines) : Pools :=
  ⟨lines.any (fun l => l.contains "AxLists" || l.contains "AxListCount"),
   lines.any (fun l => l.contains "AxGridMeta" || l.contains "AxGridData" || l.contains "AxGridCount"),
   lines.any (fun l => l.contains "AxTextPool" || l.contains "AxTextState" ||
     l.contains "AxResolveText" || l.contains "AxJoinText" || l.contains "AxTextFailure")⟩

def samePools (l r : Pools) := l.lists == r.lists && l.grids == r.grids && l.texts == r.texts

def agrees (p : Platform) (lines : Lines) (m : Manifest) : Bool :=
  let bodies := routines lines
  samePools (pools lines) m.flags && samePools (allocations p lines) m.flags &&
  samePools (mentions lines) m.flags &&
  m.rows.length == bodies.length &&
  (m.rows.zip bodies).all fun pair => checkRow p m.flags pair.1 pair.2

def checkListing (p : Platform) (lines : Lines) (text : String) : Option Manifest := do
  let m ← parse text
  if agrees p lines m then some m else none

theorem check_exact (p : Platform) (lines : Lines) (text : String) (m : Manifest) :
    checkListing p lines text = some m ↔ parse text = some m ∧ agrees p lines m = true := by
  simp [checkListing, Option.bind_eq_some_iff]

private theorem same {l r : Pools} (ok : samePools l r) : l = r := by
  cases l
  cases r
  simp [samePools, and_assoc] at *
  exact ok

variable {p : Platform} {lines : Lines} {text : String} {m : Manifest}

theorem paired (ok : checkListing p lines text = some m) :
    pools lines = m.flags ∧ allocations p lines = m.flags ∧
    m.rows.length = (routines lines).length ∧
    ∀ pair ∈ m.rows.zip (routines lines), checkRow p m.flags pair.1 pair.2 = true := by
  have h := ((check_exact _ _ _ _).mp ok).2
  simp only [agrees, Bool.and_eq_true, List.all_eq_true, beq_iff_eq] at h
  exact ⟨same h.1.1.1.1, same h.1.1.1.2, h.1.2, h.2⟩

theorem pool_references (ok : checkListing p lines text = some m) :
    mentions lines = m.flags := by
  have h := ((check_exact _ _ _ _).mp ok).2
  simp only [agrees, Bool.and_eq_true] at h
  exact same h.1.1.2

variable {row : Row} {body part : Lines}

theorem matched (ok : checkListing p lines text = some m) (i : Nat)
    (atRow : m.rows[i]? = some row) :
    ∃ f, (routines lines)[i]? = some f ∧ checkRow p m.flags row f = true := by
  have h := paired ok
  have bound : i < (routines lines).length := by
    rw [← h.2.2.1]
    exact (List.getElem?_eq_some_iff.mp atRow).choose
  let f := (routines lines)[i]
  have atBody : (routines lines)[i]? = some f := List.getElem?_eq_getElem bound
  refine ⟨f, atBody, h.2.2.2 (row, f) ?_⟩
  apply List.mem_of_getElem? (i := i)
  exact List.getElem?_zip_eq_some.mpr ⟨atRow, atBody⟩

theorem frame_exact (ok : checkRow p m.flags row body) :
    body.head? = some (label row) ∧ body.tail.countP (incoming p) = row.arity ∧
    body.tail.count "    ret" = row.returns ∧
    accepts p m.flags body.tail row.arity (reclaim row.result) = true ∧
    ∀ l ∈ body.tail.drop (start p m.flags row).length, incoming p l = false := by
  simp only [checkRow, Bool.and_eq_true, List.all_eq_true, beq_iff_eq] at ok
  exact ⟨ok.1.1.1.1, ok.1.1.1.2, ok.1.1.2, ok.1.2, by simpa using ok.2⟩

theorem exact_arity (ok : checkListing p lines text = some m)
    (matchedRow : (row, body) ∈ m.rows.zip (routines lines)) :
    1 ≤ row.arity ∧ row.arity ≤ 6 ∧ body.tail.countP (incoming p) = row.arity ∧
    body.tail.count "    ret" = row.returns := by
  have parsed := canonical ((check_exact _ _ _ _).mp ok).1
  have valid := parsed.2.2.2 row (List.of_mem_zip matchedRow).1
  simp only [validRow, Bool.and_eq_true, decide_eq_true_eq] at valid
  have h := frame_exact ((paired ok).2.2.2 (row, body) matchedRow)
  exact ⟨valid.1.1.1.2.1, valid.1.1.1.2.2.1, h.2.1, h.2.2.1⟩

/-- The signature-directed check also passes the original frame checker,
which only required some legal arity and a consistent cleanup choice. -/
theorem implies_frames (ok : checkListing p lines text = some m) :
    checkFrames p lines = true := by
  have agreed := paired ok
  have required := (canonical ((check_exact _ _ _ _).mp ok).1).2.1
  simp only [checkFrames, Bool.and_eq_true, List.all_eq_true]
  constructor
  · cases h : routines lines with
    | nil =>
      have len := agreed.2.2.1
      rw [h, List.length_nil, List.length_eq_zero_iff] at len
      simp [len] at required
    | cons => rfl
  · intro f member
    obtain ⟨i, atBody⟩ := List.mem_iff_getElem?.mp member
    have bound : i < m.rows.length := by
      rw [agreed.2.2.1]
      exact (List.getElem?_eq_some_iff.mp atBody).choose
    have pair : (m.rows[i], f) ∈ m.rows.zip (routines lines) :=
      List.mem_of_getElem? (i := i)
        (List.getElem?_zip_eq_some.mpr ⟨List.getElem?_eq_getElem bound, atBody⟩)
    obtain ⟨lo, hi, _⟩ := exact_arity ok pair
    have good := (frame_exact (agreed.2.2.2 _ pair)).2.2.2.1
    rw [agreed.1]
    simp only [valid, List.any_eq_true]
    refine ⟨m.rows[i].arity, ?_, reclaim m.rows[i].result, ?_, good⟩
    · simp [arities]
      omega
    · cases reclaim m.rows[i].result <;> simp

def ReturnSite (p : Platform) (r : Pools) (row : Row) (body part : Lines) :=
  part ∈ pieces (body.tail.drop (start p r row).length) ∧ part.getLastD "" = "    ret"

/-- The policy and arity come from the signature at this exact position. -/
theorem checked_return (ok : checkListing p lines text = some m)
    (matchedRow : (row, body) ∈ m.rows.zip (routines lines))
    (site : ReturnSite p m.flags row body part) :
    start p m.flags row <+: body.tail ∧
    epilogue p m.flags (reclaim row.result) <:+ part ∧
    (bodyWindows p m.flags (reclaim row.result)
      (pieces (body.tail.drop (start p m.flags row).length))).isSome = true := by
  have approved := (frame_exact ((paired ok).2.2.2 (row, body) matchedRow)).2.2.2.1
  exact paired_return _ _ _ _ _ _ approved site.1 site.2

theorem reference_return (ok : checkListing p lines text = some m)
    (matchedRow : (row, body) ∈ m.rows.zip (routines lines))
    (site : ReturnSite p m.flags row body part) (ref : reference row.result) :
    prologue p m.flags row.arity false <+: body.tail ∧ epilogue p m.flags false <:+ part := by
  obtain ⟨entry, ret, _⟩ := checked_return ok matchedRow site
  unfold start at entry
  rw [retained ref] at entry ret
  exact ⟨entry, ret⟩

open RegionCalls Call

/-- Under the established trace assumptions, the exact sequence required
by each checked return leaves every compatible returned handle live.
If cleanup runs, counter decoding is justified by the saved frame words. -/
theorem return_preserved (ok : checkListing p lines text = some m)
    (matchedRow : (row, body) ∈ m.rows.zip (routines lines))
    (site : ReturnSite p m.flags row body part)
    {s t : Heap} {v : Lifetime.Value} (safe : Lifetime.Safe s) (run : Lifetime.Run s t)
    (typed : compatible row.result v) (live : Live t.mark v)
    {fp : Int} {before other after : Tape} {budget left : Word} {peak : Nat}
    (active : present m.flags s.mark)
    (trace : reclaim row.result = true →
      Activity fp (saveRegion fp before (image m.flags fp s.mark other)) budget after left peak) :
    ∃ cleanup : Bool, cleanup = reclaim row.result ∧
      prologue p m.flags row.arity cleanup <+: body.tail ∧ epilogue p m.flags cleanup <:+ part ∧
      let out := if cleanup then restore (decode m.flags fp after) t else t
      Lifetime.Safe out ∧ Extends s out ∧ Live out.mark v ∧
      inspect out v = inspect t v ∧ out.cells = t.cells ∧
      (cleanup = true → ∃ w, v = .scalar w) ∧ (reference row.result → out = t) := by
  obtain ⟨entry, ret, _⟩ := checked_return ok matchedRow site
  refine ⟨reclaim row.result, rfl, entry, ret, ?_⟩
  obtain ⟨valid, growth⟩ := run_safe safe run
  have result := result_safe safe valid growth typed live
  cases eq : reclaim row.result with
  | false => simpa only [leave, eq, Bool.false_eq_true, if_false] using result
  | true =>
    have counters := exact_counters active safe.limits (trace eq)
    simpa only [leave, eq, counters, if_true] using result

end Axiom.Native.Signatures
