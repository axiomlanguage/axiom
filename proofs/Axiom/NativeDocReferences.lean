import Axiom.NativeTokens
import Axiom.NativeReport

/-!
# Reading references inside a documentation string

The input to the driver is a function of the cursor, with `first` and
`end` fixed for the current string. The proof separates the contract of
`docNext` from the loop using it. It does not derive the scanner's skip
rules, Unicode identifier classes or name resolution from the source.

All bounds are absolute, with an exclusive end. The driver consumes
candidate paths before any filtering of built-ins or diagnostic severity.
Memory here is the structural source. The resolver and report may change
separate scratch cells but must leave these source words alone. The
restoration claim is for a lookup that returns to the cleanup loop.
-/

namespace Axiom.Native.DocReferences

structure Span where
  start : Nat
  after : Nat
  deriving DecidableEq, Repr

def done (stop : Nat) : Span := ⟨stop, stop⟩

def Hit (m : Memory) (p stop : Nat) (s : Span) :=
  p < s.start ∧ s.start < s.after ∧ s.after ≤ stop ∧ Tokens.bytes m (s.start - 1) = 36#64

def Contract (m : Memory) (first stop : Nat) (next : Nat → Span) :=
  ∀ p, first ≤ p → p < stop → next p = done stop ∨ Hit m p stop (next p)

/-- docStep in compiler/workspace-docs.ax rejects malformed spans
before docExpose. The marker read follows all three range checks. -/
def resume (m : Memory) (p stop : Nat) (s : Span) : Option Nat :=
  if s.start = stop ∧ s.after = stop then some stop
  else if s.start ≤ p ∨ s.after ≤ s.start ∨ stop < s.after then none
  else if Tokens.bytes m (s.start - 1) ≠ 36#64 then none else some s.after

theorem resume_exact (m : Memory) (p stop : Nat) (s : Span) (q : Nat) :
    resume m p stop s = some q ↔
      (s = done stop ∧ q = stop) ∨ (Hit m p stop s ∧ q = s.after) := by
  cases s
  simp only [resume, done, Hit, Span.mk.injEq]
  grind

theorem advances {m : Memory} {p stop : Nat} {s : Span} (hit : Hit m p stop s) :
    p ≤ s.start - 1 ∧ s.start - 1 < s.start ∧ p + 2 ≤ s.after ∧
    stop - s.after + 2 ≤ stop - p := by
  unfold Hit at hit
  omega

/- One iteration of docNext in compiler/doc-scanner.ax. Skip choices
include a new unmatched-backtick width. A reference is offered only
when the dollar branch obtains a nonempty path outside math. This
assumes each helper returns a bounded successor, not a bound on the
number of attempts needed by the outer scanning loop. -/
inductive Choice where
  | skip (after run : Nat)
  | name (after : Nat)

abbrev Step := Nat → Nat → Choice

def Bounded (m : Memory) (first stop : Nat) (step : Step) :=
  ∀ p run, first ≤ p → p < stop →
    match step p run with
    | .skip q _ => p < q ∧ q ≤ stop
    | .name q => Tokens.bytes m p = 36#64 ∧ p + 1 < q ∧ q ≤ stop

def search (stop : Nat) (step : Step) : Nat → Nat → Nat → Option Span
  | 0, _, _ => none
  | n + 1, p, run =>
    if p = stop then some (done stop)
    else match step p run with
      | .skip q width => search stop step n q width
      | .name q => some ⟨p + 1, q⟩

theorem search_result {m : Memory} {first stop p : Nat} {step : Step}
    (safe : Bounded m first stop step) (lo : first ≤ p) (hi : p ≤ stop)
    (run fuel : Nat) (room : stop - p < fuel) :
    ∃ s, search stop step fuel p run = some s ∧ (s = done stop ∨ Hit m p stop s) := by
  induction fuel generalizing p run with
  | zero => omega
  | succ n ih =>
    rw [search]
    split
    · exact ⟨_, rfl, .inl rfl⟩
    · have ok := safe p run lo (by omega)
      cases decision : step p run with
      | name q =>
        rw [decision] at ok
        exact ⟨_, rfl, .inr ⟨Nat.lt_succ_self p, ok.2.1, ok.2.2, ok.1⟩⟩
      | skip q width =>
        rw [decision] at ok
        obtain ⟨next, within⟩ := ok
        obtain ⟨s, result, doneOrHit⟩ := ih (p := q) (by omega) within width (by omega)
        exact ⟨s, result, doneOrHit.imp_right fun hit => ⟨Nat.lt_trans next hit.1, hit.2⟩⟩

def docNext (stop : Nat) (step : Step) (p : Nat) :=
  (search stop step (stop - p + 1) p 0).getD (done stop)

theorem scanner_contract {m : Memory} {first stop : Nat} {step : Step}
    (safe : Bounded m first stop step) : Contract m first stop (docNext stop step) := by
  intro p lo hi
  obtain ⟨s, found, ok⟩ := search_result safe lo (Nat.le_of_lt hi) 0 _ (Nat.lt_succ_self _)
  simpa [docNext, found] using ok

/-- The extra counter is only a recursion bound for Lean. It never
runs out under Contract, including one last scan with no reference. -/
def drive (stop : Nat) (next : Nat → Span) : Nat → Nat → Option (List Span)
  | 0, _ => none
  | fuel + 1, p =>
    if p = stop ∨ next p = done stop then some []
    else (drive stop next fuel (next p).after).map (next p :: ·)

inductive Trace (m : Memory) (stop : Nat) (next : Nat → Span) : Nat → List Span → Prop
  | finish {p} : p ≤ stop → (p = stop ∨ next p = done stop) → Trace m stop next p []
  | found {p rest} : Hit m p stop (next p) → Trace m stop next (next p).after rest →
      Trace m stop next p (next p :: rest)

variable {m : Memory} {first stop p : Nat} {next : Nat → Span}

/-- No premature truncation. A scan which skips the remaining text
and one whose last result ends at the boundary are both covered. -/
theorem complete (valid : Contract m first stop next) (lo : first ≤ p) (hi : p ≤ stop)
    (fuel : Nat) (room : (stop - p) / 2 < fuel) :
    ∃ out, drive stop next fuel p = some out ∧ Trace m stop next p out := by
  induction fuel generalizing p with
  | zero => omega
  | succ n ih =>
    rw [drive]
    split
    · exact ⟨[], rfl, .finish hi ‹_›⟩
    · rename_i more
      have hit := (valid p lo (by omega)).resolve_left (fun h => more (.inr h))
      have progress := advances hit
      obtain ⟨tail, result, trace⟩ := ih (p := (next p).after) (by omega) hit.2.2.1 (by omega)
      exact ⟨next p :: tail, by rw [result]; rfl, .found hit trace⟩

theorem all_hits {xs : List Span} (trace : Trace m stop next p xs) :
    ∀ s ∈ xs, Hit m p stop s := by
  induction trace with
  | finish => simp
  | found hit _ ih =>
    intro s member
    rcases List.mem_cons.mp member with rfl | rest
    · exact hit
    · obtain ⟨strict, valid⟩ := ih s rest
      exact ⟨Nat.lt_trans (Nat.lt_trans hit.1 hit.2.1) strict, valid⟩

/-- Neither the marker nor the last member overlaps the delimiters
of a validated single or triple quote. The closing delimiter is not
an eligible token start, even if the name ends immediately before it. -/
theorem inside_quote {body last width : Nat} {xs : List Span} {s : Span}
    (opening : 1 ≤ body) (closing : last ≤ 1939997) (delim : width = 1 ∨ width = 3)
    (trace : Trace m (last - width) next (body + width) xs) (found : s ∈ xs) :
    body < s.start - 1 ∧ body + width ≤ s.start - 1 ∧ s.after + width ≤ last ∧
    ∀ i, s.start - 1 ≤ i → i < s.after → 1 ≤ i ∧ i ≤ 1939996 := by
  obtain ⟨lo, nonempty, hi, _⟩ := all_hits trace s found
  refine ⟨by omega, by omega, by omega, ?_⟩
  intro i inRange beforeEnd
  omega

/-- Even the dollar preceding the next reference is outside this one. -/
theorem ordered {xs : List Span} (trace : Trace m stop next p xs) :
    xs.Pairwise (fun a b => a.after ≤ b.start - 1) ∧ 2 * xs.length ≤ stop - p := by
  induction trace with
  | finish => exact ⟨.nil, Nat.zero_le _⟩
  | found hit tail ih =>
    refine ⟨List.pairwise_cons.mpr ⟨fun b hb => (advances (all_hits tail b hb)).1, ih.1⟩, ?_⟩
    have := advances hit
    rw [List.length_cons]
    omega

theorem driver (valid : Contract m first stop next) (well : first ≤ stop) :
    ∃ xs, drive stop next ((stop - first) / 2 + 1) first = some xs ∧
      Trace m stop next first xs ∧ xs.length ≤ (stop - first) / 2 ∧
      ∀ s ∈ xs, first ≤ s.start - 1 ∧ Tokens.bytes m (s.start - 1) = 36#64 ∧
        s.start < s.after ∧ s.after ≤ stop := by
  obtain ⟨xs, result, trace⟩ := complete valid (Nat.le_refl _) well _ (Nat.lt_succ_self _)
  have := (ordered trace).2
  refine ⟨xs, result, trace, by omega, ?_⟩
  intro s found
  have hit := all_hits trace s found
  exact ⟨(advances hit).1, hit.2.2.2, hit.2.1, hit.2.2.1⟩

/- Temporary structural descriptors inside a matched path.
   A name is a nonempty interval supplied by the identifier scanner.
   The final interval is always a name, never an isolated dot. -/

structure Tag where
  pos : Nat
  after : Nat
  kind : Nat

def Tag.code (t : Tag) := Tokens.token t.after t.kind

inductive Dotted (m : Memory) : Nat → Nat → List Tag → Prop
  | last {a b} : a < b → Dotted m a b [⟨a, b, 256⟩]
  | more {a d b tail} : a < d → Tokens.bytes m d = 46#64 → Dotted m (d + 1) b tail →
      Dotted m a b (⟨a, d, 256⟩ :: ⟨d, d + 1, 46⟩ :: tail)

inductive Chain : Nat → Nat → List Tag → Prop
  | nil {a} : Chain a a []
  | cons {a b k z tail} : a < b → (k = 256 ∨ k = 46) → Chain b z tail →
      Chain a z (⟨a, b, k⟩ :: tail)

variable {a b : Nat} {tags : List Tag}

theorem linked (shape : Dotted m a b tags) : Chain a b tags := by
  induction shape with
  | last lt => exact .cons lt (.inl rfl) .nil
  | more lt _ _ ih => exact .cons lt (.inl rfl) (.cons (Nat.lt_succ_self _) (.inr rfl) ih)

theorem link_bounds (chain : Chain a b tags) :
    a + tags.length ≤ b ∧ ∀ t ∈ tags, a ≤ t.pos ∧ t.pos < t.after ∧ t.after ≤ b ∧
      (t.kind = 256 ∨ t.kind = 46) := by
  induction chain with
  | nil => simp
  | cons lt kind _ ih =>
    rw [List.length_cons]
    refine ⟨by omega, ?_⟩
    intro t mem
    rcases List.mem_cons.mp mem with rfl | tail
    · exact ⟨Nat.le_refl _, lt, by dsimp; omega, kind⟩
    · obtain ⟨lo, rest⟩ := ih.2 t tail
      exact ⟨Nat.le_trans (Nat.le_of_lt lt) lo, rest⟩

theorem descriptor (chain : Chain a b tags) (lo : 1 ≤ a) (hi : b ≤ 1939997)
    (t : Tag) (mem : t ∈ tags) :
    1 ≤ t.pos ∧ t.pos ≤ 1939996 ∧ t.code < Tokens.radix ∧
    t.code / 1000 = t.after ∧ t.code % 1000 = t.kind := by
  obtain ⟨lower, lt, upper, kind⟩ := (link_bounds chain).2 t mem
  exact ⟨by omega, by omega, Tokens.token_exact _ _ (by omega) (by omega)⟩

/-- A quoted string has a descriptor on the opener, but none at
the borrowed token starts inside the string. -/
def Blank (m : Memory) (tags : List Tag) := ∀ t ∈ tags, Tokens.get m t.pos = 0

/-- Write in source order. A failed range or ownership check does not produce
a successful token overlay. -/
def install : List Tag → Memory → Option Memory
  | [], mem => some mem
  | t :: rest, mem =>
    if Tokens.get mem t.pos ≠ 0 then none else do
      let changed ← Tokens.checkedPut mem t.pos t.code
      install rest changed

structure Overlay (original marked : Memory) (tags : List Tag) : Prop where
  bytes : Tokens.bytes marked = Tokens.bytes original
  links : ∀ t ∈ tags, Tokens.get marked t.pos = t.code
  frame : ∀ q, (∀ t ∈ tags, q ≠ t.pos) → marked q = original q

private theorem allowed_write (m : Memory) (pos value : Nat) (lo : 1 ≤ pos)
    (hi : pos ≤ 1939996) (bound : value < Tokens.radix) :
    Tokens.checkedPut m pos value = some (Tokens.put m pos value) := by
  unfold Tokens.radix at bound
  rw [Tokens.checkedPut, if_neg (by omega)]
  simp only [Int.toNat_natCast]

private theorem earlier (chain : Chain a b tags) {q : Nat} (before : q < a) :
    ∀ t ∈ tags, q ≠ t.pos := by
  intro t mem
  exact Nat.ne_of_lt (Nat.lt_of_lt_of_le before ((link_bounds chain).2 t mem).1)

/-- Every low byte, including the continuation bytes of multibyte
characters, is preserved. Only token starts can change as full words. -/
theorem install_exact (chain : Chain a b tags) (lo : 1 ≤ a) (hi : b ≤ 1939997)
    (blank : Blank m tags) :
    ∃ marked, install tags m = some marked ∧ Overlay m marked tags := by
  induction chain generalizing m with
  | nil => exact ⟨m, rfl, rfl, by simp, by simp⟩
  | @cons p q k z tail lt kind rest ih =>
    let head : Tag := ⟨p, q, k⟩
    have all : Chain p z (head :: tail) := .cons lt kind rest
    obtain ⟨valid, last, fit, _⟩ := descriptor all lo hi head (by simp)
    let changed := Tokens.put m p head.code
    have free : Blank changed tail := by
      intro t member
      rw [show Tokens.get changed t.pos = _ from (Tokens.put_get m p head.code t.pos fit).2.1,
        if_neg (Ne.symm (earlier rest lt t member))]
      exact blank t (.tail _ member)
    obtain ⟨marked, success, result⟩ := ih (by omega) hi free
    refine ⟨marked, ?_, ?_, ?_, ?_⟩
    · rw [install, if_neg (fun ne => ne (blank head (.head _))),
        allowed_write m head.pos head.code valid last fit]
      exact success
    · rw [result.bytes]
      exact funext fun i => (Tokens.put_get m p head.code i fit).1
    · intro t mem
      rcases List.mem_cons.mp mem with rfl | inTail
      · change Tokens.get marked p = head.code
        unfold Tokens.get
        rw [result.frame p (earlier rest lt)]
        exact (Tokens.put_get m p head.code p fit).2.1.trans (if_pos rfl)
      · exact result.links t inTail
    · intro i outside
      rw [result.frame i (fun t h => outside t (.tail _ h))]
      exact (Tokens.put_get m p head.code i fit).2.2 (outside head (by simp [head]))

/-- Read the jump before clearing the descriptor. The cleanup walk
uses no copy of the tag list or of the original cells. -/
def restore (stop : Nat) : Nat → Nat → Memory → Option Memory
  | 0, _, _ => none
  | fuel + 1, p, mem =>
    if p = stop then some mem else do
      let code ← Tokens.checkedGet mem p
      let next := (code.tdiv 1000).toNat
      guard (p < next ∧ next ≤ stop)
      let cleared ← Tokens.checkedPut mem p 0
      restore stop fuel next cleared

variable {marked : Memory}

theorem next_exact (chain : Chain a b tags) (lo : 1 ≤ a) (hi : b ≤ 1939997)
    (overlay : Overlay m marked tags) (t : Tag) (mem : t ∈ tags) :
    Tokens.checkedGet marked t.pos = some (↑t.code) ∧
    ((t.code : Int).tdiv 1000).toNat = t.after ∧ t.code % 1000 = t.kind := by
  obtain ⟨lower, upper, fit, quotient, kind⟩ := descriptor chain lo hi t mem
  have read := overlay.links t mem
  unfold Tokens.radix at fit
  unfold Tokens.get at read
  refine ⟨?_, ?_, kind⟩
  · rw [Tokens.checkedGet, if_neg (by omega), Int.toNat_natCast,
      BitVec.toInt_eq_toNat_of_lt (x := marked t.pos) (by omega),
      Int.tdiv_eq_ediv_of_nonneg (by omega)]
    apply congrArg some
    omega
  · rw [Int.tdiv_eq_ediv_of_nonneg (by omega)]
    omega

private theorem drop_head {t : Tag} (tail : Chain t.after b tags) (lt : t.pos < t.after)
    (blank : Blank m (t :: tags)) (overlay : Overlay m marked (t :: tags)) :
    Overlay m (Tokens.put marked t.pos 0) tags := by
  have change := Tokens.put_get marked t.pos 0
  have zero : 0 < Tokens.radix := by decide
  refine ⟨funext fun i => (change i zero).1.trans (congrFun overlay.bytes i), ?_, ?_⟩
  · intro u mem
    exact (change u.pos zero).2.1.trans
      ((if_neg (Ne.symm (earlier tail lt u mem))).trans (overlay.links u (.tail _ mem)))
  · intro q outside
    by_cases same : q = t.pos
    · subst q
      have byte := congrFun overlay.bytes t.pos
      have plain := blank t (.head _)
      unfold Tokens.get at plain
      have sameWord : Tokens.bytes m t.pos = m t.pos := by
        rw [Tokens.bytes, ← BitVec.toNat_inj, (Tokens.byte_exact _).1]
        omega
      simp [Tokens.put, written, Tokens.replacement]
      exact byte.trans sameWord
    · rw [(change q zero).2.2 same]
      exact overlay.frame q (List.forall_mem_cons.mpr ⟨same, outside⟩)

theorem restore_exact (chain : Chain a b tags) (lo : 1 ≤ a) (hi : b ≤ 1939997)
    (blank : Blank m tags) (overlay : Overlay m marked tags)
    (fuel : Nat) (room : tags.length < fuel) :
    restore b fuel a marked = some m := by
  induction chain generalizing marked fuel with
  | nil =>
    cases fuel with
    | zero => omega
    | succ n =>
      have same : marked = m := funext fun i => overlay.frame i (by simp)
      simp [restore, same]
  | @cons p q k z tail lt kind rest ih =>
    cases fuel with
    | zero => omega
    | succ n =>
      let t : Tag := ⟨p, q, k⟩
      have chain : Chain p z (t :: tail) := .cons lt kind rest
      have ordered := (link_bounds rest).1
      obtain ⟨read, jump, _⟩ := next_exact chain lo hi overlay t (.head _)
      have write := allowed_write marked p 0 lo (by omega) (by decide)
      change Tokens.checkedGet marked p = some (↑t.code) at read
      change Tokens.checkedPut marked p 0 = some (Tokens.put marked p 0) at write
      rw [Int.tdiv_eq_ediv_of_nonneg (by omega)] at jump
      change (↑t.code / (1000 : Int)).toNat = q at jump
      have lower : (p : Int) < ↑t.code / 1000 := by omega
      have upper : (t.code : Int) / 1000 ≤ ↑z := by omega
      simp [restore, show p ≠ z by omega, read, write, jump, guard, lower, upper]
      exact ih (by omega) hi (fun u mem => blank u (.tail _ mem))
        (drop_head (t := t) rest lt blank overlay) n (by rw [List.length_cons] at room; omega)

/-- The complete round trip restores the original words at every
address. Only starts of names and dots need blank descriptors. A
read-only lookup may run between the two passes. -/
theorem roundtrip {s : Span} (hit : Hit m p stop s) (limit : stop ≤ 1939997)
    (path : Dotted m s.start s.after tags) (blank : Blank m tags) :
    ∃ temporary, install tags m = some temporary ∧
      Tokens.bytes temporary = Tokens.bytes m ∧
      (∀ q, q < s.start ∨ s.after ≤ q → temporary q = m q) ∧
      restore s.after (s.after - s.start + 1) s.start temporary = some m := by
  have chain := linked path
  have bounds := link_bounds chain
  have lo : 1 ≤ s.start := Nat.le_trans (Nat.succ_pos _) hit.1
  have hi := Nat.le_trans hit.2.2.1 limit
  obtain ⟨temporary, success, overlay⟩ := install_exact chain lo hi blank
  refine ⟨temporary, success, overlay.bytes, ?_, restore_exact chain lo hi blank overlay _ (by omega)⟩
  intro q outside
  apply overlay.frame
  intro t mem
  obtain ⟨lower, lt, upper, _⟩ := bounds.2 t mem
  omega

/-- Read precisely the low bytes of a physical row. Its key and byte
range come from the immutable workspace snapshot. -/
def row (mem : Memory) (key base size : Nat) : Report.Row :=
  ⟨key, base, (List.range size).map fun i => UInt8.ofNat (Tokens.bytes mem (base + i)).toNat⟩

theorem stable_row (overlay : Overlay m marked tags) (key base size : Nat) :
    row marked key base size = row m key base size := by
  simp only [row, overlay.bytes]

/-- The report gives the half-open span of the path *without* the
dollar. The prefix and name may contain supplementary-plane scalars.
The input split expresses the caller's scalar-boundary obligation. -/
theorem positions {s : Span} (hit : Hit m p stop s) (limit : stop ≤ 1939997)
    (r : Report.Row) (cache : Report.Cache) (ready : Report.Ready r cache)
    (base : 1 ≤ r.first) (before name rest : List Char)
    (valid : r.bytes = Report.encode ((before ++ ['$']) ++ name ++ rest))
    (marker : s.start - 1 = r.first + (Report.encode before).length)
    (length : s.after - s.start = (Report.encode name).length) :
    let left := Report.reportUnits r cache s.start
    let right := Report.reportUnits r left.2 s.after
    left.1 = Report.utf16 before + 1 ∧ right.1 = left.1 + Report.utf16 name ∧
    left.1 < right.1 ∧ right.1 ≤ 1939996 ∧ Report.Current r right.2 := by
  have one : (Report.encode ['$']).length = 1 := rfl
  have add (x y : List Char) : (Report.encode (x ++ y)).length =
      (Report.encode x).length + (Report.encode y).length := by simp [Report.encode, List.flatMap_append]
  have progress := advances hit
  have nonempty := hit.2.1
  have beginAt : s.start - r.first = (Report.encode (before ++ ['$'])).length := by
    rw [add, one]; omega
  have endAt : s.after - r.first = (Report.encode ((before ++ ['$']) ++ name)).length := by
    rw [add]; omega
  have size : s.after ≤ r.first + r.bytes.length := by rw [valid, add]; omega
  have left : Report.allowed r s.start := by unfold Report.allowed; unfold Hit at hit; omega
  have right : Report.allowed r s.after := by unfold Report.allowed; unfold Hit at hit; omega
  obtain ⟨_, start, total, bounded⟩ :=
    Report.finding r cache _ _ left right ready _ _ _ valid beginAt endAt
  have plus : Report.utf16 (before ++ ['$']) = Report.utf16 before + 1 := by
    simp only [Report.utf16, List.map_append, List.sum_append]
    rfl
  have positive : 0 < Report.utf16 name := by
    cases name with
    | nil => simp [Report.encode] at length; unfold Hit at hit; omega
    | cons c cs =>
      simp only [Report.utf16, List.map_cons, List.sum_cons, Report.width]
      split <;> omega
  have current := (Report.report_exact r cache _ left ready).2.2.1
  exact ⟨start.trans plus, total, by omega, bounded,
    (Report.report_exact r _ _ right (fun _ => current)).2.2.1⟩

-- Two adjacent references, a trailing byte, and an empty string.
private def sample : Step := fun p run =>
  if p = 1 ∨ p = 3 then .name (p + 2) else .skip (p + 1) run

#guard drive 6 (docNext 6 sample) 3 1 == some [⟨2, 3⟩, ⟨4, 5⟩]
#guard drive 1 (docNext 1 sample) 1 1 == some []
#guard search 7 (fun p k => .skip p k) 7 1 0 == none

-- The opener already has a descriptor. Both the preceding text and
-- the first name contain a four-byte scalar. Only the name and its
-- dot and member may borrow descriptors.
private def quoted : Memory :=
  let source := Report.encode "\"💡$𐐀.v\"".toList
  Tokens.put (fun p => BitVec.ofNat 64 (source[p - 1]?.getD 0).toNat) 1 (Tokens.token 14 257)

private def samplePath : List Tag := [⟨7, 11, 256⟩, ⟨11, 12, 46⟩, ⟨12, 13, 256⟩]

private def examplePath : Option Bool := do
  let temp ← install samplePath quoted
  let r := row temp 1985200 1 13
  let (positions, _) := Report.reportMany r ⟨0, 0, fun _ => 0⟩ [7, 13]
  let back ← restore 13 4 7 temp
  return Tokens.get temp 7 == 11256 && Tokens.get temp 11 == 12046 &&
    Tokens.get temp 12 == 13256 && positions == [4, 8] &&
    (List.range 14).all (fun p => Tokens.bytes temp p == Tokens.bytes quoted p &&
      back p == quoted p)

#guard examplePath == some true
#guard (install samplePath (Tokens.put quoted 7 999)).isNone
#guard (restore 13 4 7 (Tokens.put quoted 7 (Tokens.token 7 256))).isNone
#guard resume quoted 2 13 ⟨7, 13⟩ == some 13
#guard resume quoted 2 13 ⟨8, 13⟩ == none

end Axiom.Native.DocReferences
