import Std

/-!
# Significant-token intervals for declarations

Positions can be token indices or native byte cursors. The input starts
after a declaration's colon or equals sign. Assume an immutable token
adapter with strictly advancing successors and correct pair information.
For the declaration pass a Step is one outer visit, a token or a whole
paired group. Its hidden signs are skipped for separators and retained
for arrow detection. The contract pass instead takes individual tokens.
Quoted and foreign bodies are opaque to both passes.

These are syntax properties of the model. We do not establish the
adapter, recognition of complete set expressions, membership, effects,
or agreement of generated code with this model.
-/

namespace Axiom.Native.DeclarationShapes

inductive Sign where
  | equal | bang | arrow | left | right | number | ofWord | other
  deriving DecidableEq, Repr

structure Step where
  pos : Nat
  next : Nat
  sign : Sign
  hidden : List Sign := []
  deriving DecidableEq, Repr

def Interval (stop : Nat) : Nat → List Step → Prop
  | p, [] => p = stop
  | p, t :: ts => t.pos = p ∧ p < t.next ∧ Interval stop t.next ts

variable {start stop : Nat} {xs : List Step}

theorem progress (ok : Interval stop start xs) : start + xs.length ≤ stop := by
  induction xs generalizing start with
  | nil => exact Nat.le_of_eq ok
  | cons t ts ih =>
    simp only [Interval, List.length_cons] at *
    have := ih ok.2.2
    omega

theorem within (ok : Interval stop start xs) {t : Step} (mem : t ∈ xs) :
    start ≤ t.pos ∧ t.pos < t.next ∧ t.next ≤ stop := by
  induction xs generalizing start with
  | nil => contradiction
  | cons x ts ih =>
    obtain ⟨pos, lt, tail⟩ := ok
    rcases List.mem_cons.mp mem with rfl | h
    · have := progress tail
      omega
    · have := ih tail h
      omega

theorem ordered (ok : Interval stop start xs) :
    xs.Pairwise (fun x y => x.next ≤ y.pos) := by
  induction xs generalizing start with
  | nil => simp
  | cons x ts ih =>
    obtain ⟨_, _, tail⟩ := ok
    exact List.pairwise_cons.mpr ⟨fun _ h => (within tail h).1, ih tail⟩

/-- The pass overwrites each marker independently. A group consumes
one step even if it contains one or both kinds of marker. -/
def latest (k : Sign) : Option Step → List Step → Option Step
  | old, [] => old
  | old, t :: ts => latest k (if t.sign = k then some t else old) ts

theorem latest_none (k : Sign) (old : Option Step) (ts : List Step) :
    latest k old ts = none ↔ old = none ∧ ∀ t ∈ ts, t.sign ≠ k := by
  induction ts generalizing old with
  | nil => simp [latest]
  | cons t ts ih =>
    rw [latest, ih, List.forall_mem_cons]
    split <;> grind

theorem latest_hit (k : Sign) (old : Option Step) (ts : List Step) (t : Step) :
    latest k old ts = some t ↔
      (old = some t ∧ ∀ y ∈ ts, y.sign ≠ k) ∨
      (∃ left right, ts = left ++ t :: right ∧ t.sign = k ∧ ∀ y ∈ right, y.sign ≠ k) := by
  induction ts generalizing old with
  | nil => simp [latest]
  | cons x ts ih =>
    rw [latest, ih, List.forall_mem_cons]
    constructor
    · rintro (⟨prior, rest⟩ | ⟨l, r, rfl, h, tail⟩)
      · split at prior
        · cases Option.some.inj prior
          exact Or.inr ⟨[], ts, rfl, by assumption, rest⟩
        · exact Or.inl ⟨prior, by assumption, rest⟩
      · exact Or.inr ⟨x :: l, r, rfl, h, tail⟩
    · rintro (⟨prior, ne, tail⟩ | ⟨l, r, eq, h, tail⟩)
      · exact Or.inl ⟨by rw [if_neg ne, prior], tail⟩
      · cases l with
        | nil =>
          simp only [List.nil_append, List.cons.injEq] at eq
          exact Or.inl ⟨by rw [eq.1, if_pos h], eq.2.symm ▸ tail⟩
        | cons y ys =>
          exact Or.inr ⟨ys, r, (List.cons.inj eq).2, h, tail⟩

def here (endPos : Nat) (x : Option Step) := (x.map Step.pos).getD endPos
def past (endPos : Nat) (x : Option Step) := (x.map Step.next).getD endPos

theorem marker_bounds (ok : Interval stop start xs) (k : Sign) :
    let m := latest k none xs
    start ≤ here stop m ∧ here stop m ≤ past stop m ∧ past stop m ≤ stop ∧
    (here stop m = stop ↔ m = none) := by
  have before := progress ok
  cases eq : latest k none xs with
  | none => simp [here, past]; omega
  | some t =>
    obtain ⟨l, r, shape, _, _⟩ := ((latest_hit _ _ _ _).mp eq).resolve_left (by simp)
    have := within ok (t := t) (by simp [shape])
    simp [here, past]
    omega

structure Shape where
  equal : Nat
  bang : Nat
  assigned : Bool
  value : Nat
  function : Bool
  deriving DecidableEq, Repr

def arrowBefore (limit : Nat) (ts : List Step) :=
  ts.any fun t => t.pos < limit && (t.sign == .arrow || t.hidden.contains .arrow)

def declaration (colon : Bool) (first endPos : Nat) (ts : List Step) : Shape :=
  let eq := latest .equal none ts
  let limit := here endPos eq
  { equal := limit
    bang := here endPos (latest .bang none ts)
    assigned := !colon || eq.isSome
    value := if colon then past endPos eq else first
    function := colon && arrowBefore limit ts }

theorem declaration_bounds (ok : Interval stop start xs) (colon : Bool) :
    let r := declaration colon start stop xs
    start ≤ r.equal ∧ r.equal ≤ stop ∧ start ≤ r.bang ∧ r.bang ≤ stop ∧
    start ≤ r.value ∧ r.value ≤ stop ∧
    (colon → r.equal ≤ r.value) ∧ (¬colon → r.value = start) := by
  have := marker_bounds ok .equal
  have := marker_bounds ok .bang
  simp only [declaration]
  split <;> grind

theorem assigned_iff (colon : Bool) :
    (declaration colon start stop xs).assigned = true ↔
      colon = false ∨ ∃ t ∈ xs, t.sign = .equal := by
  have h := latest_none .equal none xs
  cases eq : latest .equal none xs <;> simp [declaration, eq] at h ⊢ <;> grind

theorem trailing_assignment (colon : Bool) :
    let r := declaration colon start stop xs
    (r.assigned = true ∧ r.value = stop) ↔
      (colon = false ∧ start = stop) ∨
      (colon = true ∧ ∃ t, latest .equal none xs = some t ∧ t.next = stop) := by
  cases colon <;> cases eq : latest .equal none xs <;> simp [declaration, eq, past]

theorem function_iff (colon : Bool) :
    let r := declaration colon start stop xs
    r.function = true ↔ colon = true ∧
      .arrow ∈ ((xs.filter fun t => t.pos < r.equal).flatMap fun t => t.sign :: t.hidden) := by
  simp only [declaration, arrowBefore, Bool.and_eq_true, List.any_eq_true,
    List.mem_flatMap, List.mem_filter, decide_eq_true_eq, Bool.or_eq_true,
    beq_iff_eq, List.contains_iff_mem, List.mem_cons]
  grind

theorem assignment_test (ok : Interval stop start xs) (colon : Bool) :
    let r := declaration colon start stop xs
    r.assigned = true ↔ colon = false ∨ r.equal < stop := by
  have h := marker_bounds ok .equal
  cases eq : latest .equal none xs <;> simp [declaration, eq, here] at h ⊢ <;> omega

/- contractSlice checks both separators against the current nesting
level, independently of the earlier group jumps. An unmatched closer
leaves level zero. Once a separator is invalid, later signs cannot
repair the split. -/
def depth (d : Nat) (k : Sign) :=
  if k = .left then d + 1 else if k = .right then d - 1 else d

theorem level_step (d : Nat) (k : Sign) :
    depth d k ≤ d + 1 ∧ depth d k + 1 ≥ d ∧ depth 0 .right = 0 := by
  simp only [depth]
  grind

def separator (d : Nat) (t : Step) :=
  d == 0 && (t.sign == .arrow || t.sign == .bang)

def outer : Nat → List Step → List Step
  | _, [] => []
  | d, t :: ts =>
    let rest := outer (depth d t.sign) ts
    if separator d t then t :: rest else rest

theorem outer_sublist (d : Nat) (ts : List Step) : (outer d ts).Sublist ts := by
  induction ts generalizing d with
  | nil => exact List.Sublist.refl []
  | cons t ts ih =>
    simp only [outer]
    split
    · exact (ih _).cons₂ t
    · exact (ih _).cons t

structure Parts where
  arrow : Step
  bang : Option Step
  deriving DecidableEq, Repr

def record (seen : Option Parts) (t : Step) : Option Parts :=
  match seen with
  | none => if t.sign = .arrow then some ⟨t, none⟩ else none
  | some q => if t.sign = .bang ∧ q.bang = none then some ⟨q.arrow, some t⟩ else none

def contractScan : Nat → Option Parts → List Step → Option Parts
  | _, seen, [] => seen
  | d, seen, t :: ts =>
    let next := depth d t.sign
    if separator d t then
      match record seen t with
      | none => none
      | some q => contractScan next (some q) ts
    else contractScan next seen ts

def consume : Option Parts → List Step → Option Parts
  | seen, [] => seen
  | seen, t :: ts =>
    match record seen t with
    | none => none
    | some q => consume (some q) ts

theorem outer_only (d : Nat) (seen : Option Parts) (ts : List Step) :
    contractScan d seen ts = consume seen (outer d ts) := by
  induction ts generalizing d seen with
  | nil => rfl
  | cons t ts ih =>
    simp only [contractScan, outer]
    split
    · simp only [consume]
      split <;> simp [ih]
    · exact ih _ _

/-- No other sequence is accepted. This includes no arrow, an early
bang, a repeated separator, and an arrow after the effects marker. -/
theorem contract_exact (ts : List Step) (q : Parts) :
    contractScan 0 none ts = some q ↔
    q.arrow.sign = .arrow ∧ (∀ b ∈ q.bang, b.sign = .bang) ∧
    outer 0 ts = q.arrow :: q.bang.toList := by
  rw [outer_only]
  obtain ⟨a, b⟩ := q
  cases outer 0 ts with
  | nil => simp [consume]
  | cons x xs =>
    cases xs with
    | nil => cases b <;> simp [consume, record] <;> grind
    | cons y ys =>
      cases ys with
      | nil => cases b <;> simp [consume, record] <;> grind
      | cons z zs => cases b <;> simp [consume, record] <;> grind

def contractSlice (endPos : Nat) (ts : List Step) : Nat × Nat :=
  match contractScan 0 none ts with
  | none => (endPos, endPos)
  | some q => (q.arrow.pos, here endPos q.bang)

theorem contract_ranges (ok : Interval stop start xs) {q : Parts}
    (hit : contractScan 0 none xs = some q) :
    start ≤ q.arrow.pos ∧ q.arrow.pos < q.arrow.next ∧
    q.arrow.next ≤ here stop q.bang ∧ here stop q.bang ≤ past stop q.bang ∧
    past stop q.bang ≤ stop ∧ (here stop q.bang = stop ↔ q.bang = none) := by
  have sub := outer_sublist 0 xs
  rw [((contract_exact _ _).mp hit).2.2] at sub
  have a := within ok (t := q.arrow) (sub.subset (by simp))
  have ord := (ordered ok).sublist sub
  cases eq : q.bang with
  | none => simp [here, past]; omega
  | some b =>
    rw [eq] at sub ord
    have := within ok (t := b) (sub.subset (by simp))
    simp [here, past] at ord ⊢
    omega

theorem invalid_sentinel (ok : Interval stop start xs) :
    contractSlice stop xs = (stop, stop) ↔
      ¬∃ q : Parts, q.arrow.sign = .arrow ∧ (∀ b ∈ q.bang, b.sign = .bang) ∧
         outer 0 xs = q.arrow :: q.bang.toList := by
  simp only [← contract_exact]
  unfold contractSlice
  split
  · grind
  · rename_i q hit
    have := contract_ranges ok hit
    simp [hit]
    omega

/-- The split itself deliberately permits empty operands. For strict
checking assume the two subordinate recognizers reject empty input. -/
def strict (set effects : Nat → Nat → Bool) (first endPos : Nat) (ts : List Step) : Bool :=
  match contractScan 0 none ts with
  | none => false
  | some q => set first q.arrow.pos && set q.arrow.next (here endPos q.bang) &&
      q.bang.all (fun b => effects b.next endPos)

theorem strict_ranges (ok : Interval stop start xs) (set effects : Nat → Nat → Bool)
    (setNonempty : ∀ n, set n n = false) (effectNonempty : ∀ n, effects n n = false)
    (pass : strict set effects start stop xs = true) :
    ∃ q, contractScan 0 none xs = some q ∧ start < q.arrow.pos ∧
      q.arrow.next < here stop q.bang ∧ (∀ b ∈ q.bang, b.next < stop) := by
  unfold strict at pass
  split at pass
  · contradiction
  · rename_i q hit
    have ranges := contract_ranges ok hit
    refine ⟨q, hit, ?_⟩
    cases eq : q.bang <;> rw [eq] at pass ranges <;>
      simp [here, past] at pass ranges ⊢ <;> grind

/-- shapeVerified retains partial declarations while refusing a body
on a function and refusing an empty RHS. Recognizers for the component
expressions are parameters. -/
def verified (stop : Nat) (r : Shape) (contract domain value : Bool) :=
  if r.function then !r.assigned && contract
  else (r.assigned == decide (r.value < stop)) && domain && (!r.assigned || value)

theorem reject_body_or_missing (stop : Nat) (r : Shape) (contract domain value : Bool)
    (assigned : r.assigned = true) (bad : r.function = true ∨ r.value = stop) :
    verified stop r contract domain value = false := by
  rcases bad with h | h <;> simp [verified, h, assigned]

/- Abstract shapeSet after the subordinate readers. Each atom covers
a nonempty path, finite set, empty set, regex or language. A range is
recognized before considering a count prefix. Suffixes are included
with the atom, range or closing parenthesis that owns them. Only the
parentheses seen by the set loop generate open and close events here.
The two intermediate phases expand its inner number-of loop. -/
inductive Part where
  | count | ofWord | atom | range | lpar | rpar | binary
  deriving DecidableEq, Repr

inductive Need where
  | primary | ofWord | plain | operator
  deriving DecidableEq, Repr

abbrev Cursor := Nat × Need

def step (s : Cursor) (t : Part) : Option Cursor :=
  match s.2, t with
  | .primary, .range => some (s.1, .operator)
  | .primary, .count | .plain, .count => some (s.1, .ofWord)
  | .ofWord, .ofWord => some (s.1, .plain)
  | .primary, .atom | .plain, .atom => some (s.1, .operator)
  | .primary, .lpar | .plain, .lpar =>
    if s.1 < 64 then some (s.1 + 1, .primary) else none
  | .operator, .rpar => if s.1 > 0 then some (s.1 - 1, .operator) else none
  | .operator, .binary => some (s.1, .primary)
  | _, _ => none

def run : Cursor → List Part → Option Cursor
  | s, [] => some s
  | s, a :: rest => (step s a).bind fun next => run next rest

def accepted (ts : List Part) := run (0, .primary) ts = some (0, .operator)

theorem run_append (s : Cursor) (a b : List Part) :
    run s (a ++ b) = (run s a).bind (fun mid => run mid b) := by
  induction a generalizing s with
  | nil => rfl
  | cons t ts ih => simp [run, ih, Option.bind_assoc]

theorem step_limit (s out : Cursor) (t : Part) (h : step s t = some out)
    (bound : s.1 ≤ 64) : out.1 ≤ 64 ∧
    out.1 + (if t = .rpar then 1 else 0) = s.1 + (if t = .lpar then 1 else 0) := by
  unfold step at h
  split at h <;> grind

theorem level_accounting (ts : List Part) (s out : Cursor) (bound : s.1 ≤ 64)
    (ok : run s ts = some out) :
    out.1 ≤ 64 ∧ out.1 + ts.count .rpar = s.1 + ts.count .lpar := by
  induction ts generalizing s with
  | nil => simp [run] at ok; subst out; simp [bound]
  | cons t ts ih =>
    rw [run, Option.bind_eq_some_iff] at ok
    obtain ⟨mid, pass, rest⟩ := ok
    have one := step_limit s mid t pass bound
    have many := ih mid one.1 rest
    simp only [List.count_cons, beq_iff_eq]
    omega

theorem parenthesis_cap (before after : List Part) (ok : accepted (before ++ after)) :
    before.count .rpar ≤ before.count .lpar ∧
    before.count .lpar ≤ before.count .rpar + 64 ∧
    (before ++ after).count .lpar = (before ++ after).count .rpar := by
  have final := level_accounting _ (0, .primary) (0, .operator) (by decide) ok
  unfold accepted at ok
  rw [run_append, Option.bind_eq_some_iff] at ok
  obtain ⟨mid, reach, _⟩ := ok
  have localBound := level_accounting _ (0, .primary) mid (by decide) reach
  simp only [Nat.zero_add] at final localBound
  omega

def prefixes : Nat → List Part → List Part
  | 0, tail => tail
  | n + 1, tail => .count :: .ofWord :: prefixes n tail

theorem prefix_progress (n : Nat) (tail : List Part) :
    (prefixes n tail).length = 2 * n + tail.length ∧
    (prefixes n tail).count .lpar = tail.count .lpar ∧
    (prefixes n tail).count .rpar = tail.count .rpar := by
  induction n with
  | zero => simp [prefixes]
  | succ n ih => simp [prefixes, ih]; omega

/-- Any positive number of count-of prefixes consumes exactly those
pairs and resumes with a plain primary at the original level. -/
theorem prefix_iteration (d n : Nat) (tail : List Part) :
    run (d, .primary) (prefixes (n + 1) tail) = run (d, .plain) tail := by
  induction n with
  | zero => rfl
  | succ n ih => exact ih

theorem missing_primary (d n : Nat) :
    run (d, .primary) (prefixes (n + 1) []) ≠ some (0, .operator) ∧
    run (d, .primary) (prefixes n [.count]) ≠ some (0, .operator) := by
  rw [prefix_iteration]
  cases n with
  | zero => simp [prefixes, run, step]
  | succ n => rw [prefix_iteration]; simp [run, step]

theorem strict_set_nonempty (ts : List Part) (ok : accepted ts) : ts ≠ [] := by
  rintro rfl
  simp [accepted, run] at ok

private def marked (p : Nat) (k : Sign) : Step := ⟨p, p + 1, k, []⟩

-- A hidden '=' is skipped. Its neighboring arrow is still visible
-- to function lookup, and a trailing outer '=' still counts as assigned.
#guard declaration true 2 8 [⟨2, 7, .left, [.equal,.arrow,.bang,.right]⟩, marked 7 .equal]
  == ⟨7, 8, true, 8, true⟩
#guard declaration true 1 4 [marked 1 .other, marked 2 .equal, marked 3 .arrow]
  == ⟨2, 4, true, 3, false⟩
#guard declaration false 2 4 [marked 2 .equal, marked 3 .other]
  == ⟨2, 4, true, 2, false⟩
#guard declaration true 2 2 [] == ⟨2, 2, false, 2, false⟩
#guard contractSlice 6 [marked 1 .right, marked 2 .arrow, marked 3 .left,
  marked 4 .bang, marked 5 .right] == (2, 6)
#guard contractSlice 4 [marked 1 .arrow, marked 2 .arrow, marked 3 .other] == (4, 4)
#guard contractSlice 4 [marked 1 .bang, marked 2 .arrow, marked 3 .other] == (4, 4)
#guard contractSlice 4 [marked 1 .arrow, marked 2 .bang, marked 3 .bang] == (4, 4)
#guard run (0, .primary) (prefixes 100 [.atom]) == some (0, .operator)
#guard run (0, .primary) (List.replicate 64 .lpar ++ [.atom] ++ List.replicate 64 .rpar)
  == some (0, .operator)
#guard run (0, .primary) (List.replicate 65 .lpar) == none

end Axiom.Native.DeclarationShapes
