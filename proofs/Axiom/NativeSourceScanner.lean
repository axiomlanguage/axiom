import Std

/-!
# Shared source scanner and bracket recovery

The input is a validated UTF-8 interval starting at a scalar boundary.
Scan one logical character per list element. The prefix lengths below
recover the byte positions used by the native scanner. Name and space
classes are parameters, so the bounds hold for any classification.
This does not establish the Unicode tables, decoding, editor transport,
or equivalence of the two implementations to this model.
-/

namespace Axiom.Native.SourceScanner

abbrev Source := List Char
def bytes (xs : Source) := (xs.flatMap String.utf8EncodeChar).length
def offset (xs : Source) (i : Nat) := bytes (xs.take i)

theorem bytes_append (xs ys : Source) : bytes (xs ++ ys) = bytes xs + bytes ys := by
  simp [bytes]

theorem scalar_bound (xs : Source) : xs.length ≤ bytes xs ∧ bytes xs ≤ 4 * xs.length := by
  induction xs with
  | nil => decide
  | cons x xs ih =>
    have size : 1 ≤ x.utf8Size ∧ x.utf8Size ≤ 4 := by
      simp only [Char.utf8Size]
      split <;> first | omega | (split <;> first | omega | (split <;> omega))
    simp only [bytes, List.flatMap_cons, List.length_append, String.length_utf8EncodeChar,
      List.length_cons] at *
    omega

theorem byte_boundary (xs : Source) (i j : Nat) (le : i ≤ j) (hi : j ≤ xs.length) :
    offset xs i + (j - i) ≤ offset xs j ∧ offset xs j ≤ bytes xs := by
  have split : offset xs j = offset xs i + bytes ((xs.drop i).take (j - i)) := by
    unfold offset
    rw [← bytes_append (xs.take i), ← List.take_add, Nat.add_sub_of_le le]
  have tail : bytes xs = offset xs j + bytes (xs.drop j) := by
    unfold offset
    rw [← bytes_append (xs.take j), List.take_append_drop]
  have := scalar_bound ((xs.drop i).take (j - i))
  rw [List.length_take, List.length_drop] at this
  omega

/-- A step past a backslash consumes the next character, including LF
or a delimiter, if present. The test sees the remaining suffix. -/
def walk (stop : Source → Bool) (esc : Bool) : Source → Nat
  | [] => 0
  | x :: xs =>
    if stop (x :: xs) then 0
    else if esc && x == '\\' then
      match xs with
      | [] => 1
      | _ :: ys => 2 + walk stop esc ys
    else 1 + walk stop esc xs

theorem walk_end (stop : Source → Bool) (esc : Bool) (xs : Source) :
    walk stop esc xs ≤ xs.length ∧
    (xs.drop (walk stop esc xs) = [] ∨ stop (xs.drop (walk stop esc xs)) = true) := by
  fun_induction walk stop esc xs <;>
    simp_all [Nat.add_comm 1, Nat.add_comm 2] <;> omega

theorem escaped_scalar (stop : Source → Bool) (c : Char) (xs : Source)
    (notStop : stop ('\\' :: c :: xs) = false) :
    walk stop true ('\\' :: c :: xs) = 2 + walk stop true xs := by
  rw [walk]
  simp [notStop]

def begins (mark xs : Source) := decide (xs.take mark.length = mark)

theorem begins_bound {mark xs : Source} (yes : begins mark xs = true) :
    mark.length ≤ xs.length := by
  have eq := congrArg List.length (of_decide_eq_true yes)
  rw [List.length_take] at eq
  omega

theorem first_delimiter (mark xs : Source) (n : Nat)
    (hit : begins mark (xs.drop n) = true) :
    walk (begins mark) false xs ≤ n := by
  induction xs generalizing n with
  | nil => simp [walk]
  | cons c xs ih =>
    simp only [walk.eq_def (begins mark) false (c :: xs), Bool.false_and, Bool.false_eq_true,
      ↓reduceIte]
    split
    · omega
    · cases n with
      | zero => simp_all
      | succ n => have := ih n hit; omega

structure Token where
  kind : Nat
  after : Nat
  body : Nat := 0
  limit : Nat := 0
  problem : Nat := 0
  deriving Repr, DecidableEq

def plain (k n : Nat) : Token := { kind := k, after := n }

def Valid (size : Nat) (t : Token) :=
  0 < t.after ∧ t.after ≤ size ∧ t.kind ≤ 7 ∧
  ((t.kind = 5 ∨ t.kind = 6) → 0 < t.body ∧ t.body ≤ t.limit ∧ t.limit ≤ t.after) ∧
  ((t.kind ≠ 5 ∧ t.kind ≠ 6) → t.body = 0 ∧ t.limit = 0) ∧
  (t.problem = 0 ∨ (t.problem = 4 ∧ t.kind = 1 ∧ t.after = size) ∨
    (t.problem = 5 ∧ (t.kind = 5 ∨ t.kind = 6) ∧ t.limit = t.after))

def block (xs : Source) : Token :=
  let k := walk (begins ['*', '/']) false xs
  if begins ['*', '/'] (xs.drop k) then plain 1 (2 + k + 2)
  else { kind := 1, after := 2 + k, problem := 4 }

theorem block_result (xs : Source) :
    Valid (2 + xs.length) (block xs) ∧
    ((block xs).problem = 4 ↔ ∀ n, begins ['*', '/'] (xs.drop n) = false) := by
  let test := begins ['*', '/']
  let k := walk test false xs
  have h : k ≤ xs.length ∧ (xs.drop k = [] ∨ test (xs.drop k) = true) := walk_end _ _ _
  simp only [block, show walk (begins ['*', '/']) false xs = k from rfl]
  split
  · rename_i yes
    have := begins_bound yes
    change 2 ≤ (xs.drop k).length at this
    rw [List.length_drop] at this
    refine ⟨by simp [Valid, plain]; omega, ?_⟩
    simp only [plain]
    exact iff_of_false (by decide) (fun all => by rw [all] at yes; contradiction)
  · rename_i no
    have endAt : xs.drop k = [] := h.2.resolve_right no
    have len := congrArg List.length endAt
    simp only [List.length_drop, List.length_nil] at len
    refine ⟨by simp [Valid]; omega, ?_⟩
    refine iff_of_true rfl (fun n => ?_)
    apply Bool.eq_false_iff.mpr
    intro hit
    have hn : k ≤ n := first_delimiter _ _ n hit
    have := begins_bound hit
    change 2 ≤ (xs.drop n).length at this
    rw [List.length_drop] at this
    omega

def endsString (mark : Source) (xs : Source) :=
  begins mark xs || (mark.length == 1 && xs.head? == some '\n')

/-- `atQuote` excludes an optional leading tag. `rest` starts just past
the opening delimiter. The body excludes both delimiters. -/
def quoted (atQuote : Nat) (mark rest : Source) : Token :=
  let start := atQuote + mark.length
  let size := walk (endsString mark) true rest
  let last := start + size
  let complete := begins mark (rest.drop size)
  { kind := if atQuote = 0 then 5 else 6
    after := if complete then last + mark.length else last
    body := start, limit := last, problem := if complete then 0 else 5 }

theorem quote_result (tag : Nat) (mark xs : Source) (nonempty : 0 < mark.length) :
    let t := quoted tag mark xs
    Valid (tag + mark.length + xs.length) t ∧
    (t.problem = 0 → t.after = t.limit + mark.length) ∧
    (t.problem = 5 → t.after = tag + mark.length + xs.length ∨
      (mark.length = 1 ∧ xs[walk (endsString mark) true xs]? = some '\n')) := by
  let k := walk (endsString mark) true xs
  have h : k ≤ xs.length ∧ (xs.drop k = [] ∨ endsString mark (xs.drop k) = true) :=
    walk_end _ _ _
  by_cases closed : begins mark (xs.drop k) = true
  · have := begins_bound closed
    rw [List.length_drop] at this
    simp only [quoted, Valid, show walk (endsString mark) true xs = k from rfl, closed,
      ↓reduceIte]
    split <;> grind
  · have fin : k = xs.length ∨ (mark.length = 1 ∧ xs[k]? = some '\n') := by
      rcases h.2 with empty | last
      · have := congrArg List.length empty
        rw [List.length_drop, List.length_nil] at this
        omega
      · right
        simpa [endsString, closed, List.head?_drop] using last
    simp only [quoted, Valid, show walk (endsString mark) true xs = k from rfl, closed]
    split <;> grind

def readQuote (tag : Nat) (q : Char) (xs : Source) : Token :=
  if begins [q,q] xs then quoted tag [q,q,q] (xs.drop 2) else quoted tag [q] xs

theorem readQuote_valid (tag : Nat) (q : Char) (xs : Source) :
    Valid (tag + 1 + xs.length) (readQuote tag q xs) := by
  unfold readQuote
  split
  · rename_i yes
    have h : 2 ≤ xs.length := begins_bound yes
    have eq : tag + 1 + xs.length = tag + [q,q,q].length + (xs.drop 2).length := by
      simp only [List.length_cons, List.length_nil, List.length_drop]
      omega
    rw [eq]
    exact (quote_result tag [q,q,q] _ (by simp)).1
  · exact (quote_result tag [q] _ (by simp)).1

def runWhile (f : Char → Bool) := walk (fun xs => !xs.head?.any f) false

/-- In either suffix (dot or exponent), do not commit its punctuation
unless at least one digit follows the complete introducer. -/
def extend (xs : Source) (p width : Nat) :=
  let digits := runWhile Char.isDigit (xs.drop (p + width))
  if digits = 0 then p else p + width + digits

theorem suffix_checked (xs : Source) (p width : Nat) (bound : p ≤ xs.length) :
    p ≤ extend xs p width ∧ extend xs p width ≤ xs.length ∧
    (extend xs p width = p ↔ runWhile Char.isDigit (xs.drop (p + width)) = 0) := by
  have h : runWhile Char.isDigit (xs.drop (p + width)) ≤ (xs.drop (p + width)).length :=
    (walk_end _ _ _).1
  rw [List.length_drop] at h
  simp only [extend]
  split <;> omega

def decimal (xs : Source) :=
  let first := runWhile Char.isDigit xs
  let p := if xs[first]? == some '.' then extend xs first 1 else first
  if xs[p]? == some 'E' || xs[p]? == some 'e' then
    extend xs p (if xs[p + 1]? == some '+' || xs[p + 1]? == some '-' then 2 else 1)
  else p

theorem decimal_bound (xs : Source) : decimal xs ≤ xs.length := by
  have h : runWhile Char.isDigit xs ≤ xs.length := (walk_end _ _ _).1
  simp only [decimal]
  split <;> split <;> repeat' first | exact h | apply (suffix_checked _ _ _ _).2.1

structure Classes where
  space : Char → Bool
  start : Char → Bool
  more : Char → Bool

def canTag (xs : Source) := !(["doc", "todo", "from", "import"].contains (String.ofList xs))

def named (more : Char → Bool) (splitMode : Bool) (c : Char) (xs : Source) : Token :=
  let n := runWhile more xs
  match xs.drop n with
  | q :: rest =>
    if !splitMode && (q == '"' || q == '\'') && canTag (c :: xs.take n)
    then readQuote (1 + n) q rest else plain 2 (1 + n)
  | [] => plain 2 (1 + n)

private theorem ordinary {k n size : Nat} (ok : k ≤ 7) (a : k ≠ 5) (b : k ≠ 6)
    (lo : 0 < n) (hi : n ≤ size) : Valid size (plain k n) := by
  simp [Valid, plain, ok, a, b, lo, hi]

theorem named_valid (more : Char → Bool) (splitMode : Bool) (c : Char) (xs : Source) :
    Valid (1 + xs.length) (named more splitMode c xs) := by
  have n : runWhile more xs ≤ xs.length := (walk_end _ _ _).1
  simp only [named]
  split
  · rename_i q rest eq
    split
    · have := congrArg List.length eq
      simp only [List.length_drop, List.length_cons] at this
      rw [show 1 + xs.length = (1 + runWhile more xs) + 1 + rest.length by omega]
      exact readQuote_valid _ _ _
    · apply ordinary <;> omega
  · apply ordinary <;> omega

def sourcePair (c d : Char) :=
  (d == '>' && (c == '-' || c == '=')) ||
  (d == '=' && (c == '!' || c == '<' || c == '=' || c == '>'))

def scan (cl : Classes) (splitMode : Bool) : Source → Token
  | [] => plain 0 0
  | c :: xs =>
    if c = '\n' then plain 4 1
    else if (c.toNat ≤ 32 ∨ 128 ≤ c.toNat) ∧ cl.space c then plain 0 1
    else if c = '/' ∧ xs.head? = some '/' then
      plain 1 (2 + walk (fun s => s.head? == some '\n') false xs.tail)
    else if c = '/' ∧ xs.head? = some '*' then block xs.tail
    else if c = '"' ∨ c = '\'' then readQuote 0 c xs
    else if c.isDigit then plain 3 (if splitMode then 1 else 1 + decimal xs)
    else if cl.start c then named cl.more splitMode c xs
    else if (!splitMode || c == '-') && xs.head?.any (sourcePair c) then plain 7 2
    else plain 7 1

theorem scan_valid (cl : Classes) (splitMode : Bool) (c : Char) (xs : Source) :
    Valid (c :: xs).length (scan cl splitMode (c :: xs)) := by
  rw [scan, List.length_cons, Nat.add_comm]
  split
  · apply ordinary <;> omega
  split
  · apply ordinary <;> omega
  split
  · have h := (walk_end (fun s => s.head? == some '\n') false xs.tail).1
    have : 0 < xs.length := List.length_pos_iff.mpr (by grind)
    rw [List.length_tail] at h
    apply ordinary <;> omega
  split
  · have : 0 < xs.length := List.length_pos_iff.mpr (by grind)
    rw [show 1 + xs.length = 2 + xs.tail.length by rw [List.length_tail]; omega]
    exact (block_result _).1
  split
  · exact readQuote_valid 0 c xs
  split
  · have := decimal_bound xs
    split <;> apply ordinary <;> omega
  split
  · exact named_valid _ _ _ _
  split
  · have : 0 < xs.length := List.length_pos_iff.mpr (by grind)
    apply ordinary <;> omega
  · apply ordinary <;> omega

def project (start : Nat) (xs : Source) (t : Token) : Token :=
  { t with after := start + offset xs t.after
           body := if t.body = 0 then 0 else start + offset xs t.body
           limit := if t.limit = 0 then 0 else start + offset xs t.limit }

def sourceNext (cl : Classes) (splitMode : Bool) (start : Nat) (xs : Source) :=
  project start xs (scan cl splitMode xs)

theorem at_end (cl : Classes) (splitMode : Bool) (start : Nat) :
    sourceNext cl splitMode start [] = plain 0 start := by
  simp [sourceNext, project, scan, plain, offset, bytes]

theorem source_interval (cl : Classes) (splitMode : Bool) (start : Nat) (c : Char) (xs : Source) :
    let t := sourceNext cl splitMode start (c :: xs)
    start < t.after ∧ t.after ≤ start + bytes (c :: xs) ∧
    ((t.kind = 5 ∨ t.kind = 6) → start < t.body ∧ t.body ≤ t.limit ∧ t.limit ≤ t.after) ∧
    (t.problem = 5 → t.limit = t.after) := by
  let s := c :: xs
  let t := scan cl splitMode s
  have ok : Valid s.length t := scan_valid cl splitMode c xs
  have length := byte_boundary s 0 t.after (by omega) ok.2.1
  have spans (quoted : t.kind = 5 ∨ t.kind = 6) := ok.2.2.2.1 quoted
  change start < (project start s t).after ∧ _
  have q := fun (h : t.kind = 5 ∨ t.kind = 6) =>
    byte_boundary s t.body t.limit (spans h).2.1 (by have := spans h; unfold Valid at ok; omega)
  have a := fun (h : t.kind = 5 ∨ t.kind = 6) =>
    byte_boundary s 0 t.body (by omega) (by have := spans h; unfold Valid at ok; omega)
  have b := fun (h : t.kind = 5 ∨ t.kind = 6) =>
    byte_boundary s t.limit t.after (spans h).2.2 ok.2.1
  simp only [sourceNext, show scan cl splitMode (c :: xs) = t from rfl, project]
  unfold Valid at ok
  unfold s at *
  grind

theorem suffix_progress (cl : Classes) (mode : Bool) (start : Nat) (c : Char) (xs : Source) :
    let src := c :: xs
    let tail := src.drop (scan cl mode src).after
    tail.length < src.length ∧
    (sourceNext cl mode start src).after + bytes tail = start + bytes src := by
  have h := (scan_valid cl mode c xs).1
  simp only [sourceNext, project, offset, List.length_drop, List.length_cons]
  rw [Nat.add_assoc, ← bytes_append, List.take_append_drop]
  omega

/- A position is the ordinal of a token in the editor or the first
byte in the structural table. A rejected closer leaves all matches
and pending openers intact. The native client can stop immediately. -/
def sourceBracket (top current : Int) : Nat :=
  if current = 40 ∨ current = 91 ∨ current = 123 then 1
  else if current ≠ 41 ∧ current ≠ 93 ∧ current ≠ 125 then 0
  else if current = 41 ∧ top = 40 then 2
  else if current = 93 ∧ top = 91 then 2
  else if current = 125 ∧ top = 123 then 2 else 3

def Opening (a : Int) := a = 40 ∨ a = 91 ∨ a = 123
def Closing (b : Int) := b = 41 ∨ b = 93 ∨ b = 125
def Mate (a b : Int) := (a = 40 ∧ b = 41) ∨ (a = 91 ∧ b = 93) ∨ (a = 123 ∧ b = 125)

theorem bracket_exact (a b : Int) :
    (sourceBracket a b = 0 ↔ ¬Opening b ∧ ¬Closing b) ∧
    (sourceBracket a b = 1 ↔ Opening b) ∧
    (sourceBracket a b = 2 ↔ Mate a b) ∧
    (sourceBracket a b = 3 ↔ Closing b ∧ ¬Mate a b) := by
  unfold sourceBracket Opening Closing Mate
  repeat' first | split | omega

structure Mark where
  pos : Nat
  code : Int
  deriving DecidableEq, Repr

abbrev Pair := Mark × Mark

structure Stack where
  pending : List Mark := []
  paired : List Pair := []
  deriving DecidableEq, Repr

def top (s : Stack) := (s.pending.head?.map Mark.code).getD (-1)

def move (s : Stack) (x : Mark) : Stack :=
  if sourceBracket (top s) x.code = 1 then { s with pending := x :: s.pending }
  else if sourceBracket (top s) x.code = 2 then
    match s.pending with
    | [] => s
    | y :: rest => ⟨rest, (y, x) :: s.paired⟩
  else s

theorem wrong_closer (s : Stack) (x : Mark) (close : Closing x.code)
    (wrong : ¬Mate (top s) x.code) :
    sourceBracket (top s) x.code = 3 ∧ move s x = s := by
  have h := (bracket_exact (top s) x.code).2.2.2.mpr ⟨close, wrong⟩
  exact ⟨h, by simp [move, h]⟩

theorem matched_pop {s : Stack} {x : Mark} (ok : sourceBracket (top s) x.code = 2) :
    ∃ y rest, s.pending = y :: rest ∧ Mate y.code x.code ∧
    move s x = ⟨rest, (y,x) :: s.paired⟩ := by
  have pair := (bracket_exact _ _).2.2.1.mp ok
  cases h : s.pending with
  | nil => simp [top, h, Mate] at pair
  | cons y rest =>
    exact ⟨y, rest, rfl, by simpa [top, h] using pair, by simp [move, ok, h]⟩

/-- Pairs are in reverse closing order. Each earlier pair is
either wholly to the left of the later one or strictly inside it.
In particular no two pairs share a position or cross. -/
def InsideOrLeft (later earlier : Pair) :=
  earlier.2.pos < later.1.pos ∨
  (later.1.pos < earlier.1.pos ∧ earlier.2.pos < later.2.pos)

def Sound (p : Nat) (s : Stack) :=
  (∀ y ∈ s.pending, y.pos < p ∧ Opening y.code ∧
    ∀ pair ∈ s.paired, y.pos < pair.1.pos ∨ pair.2.pos < y.pos) ∧
  s.pending.Pairwise (fun y z => z.pos < y.pos) ∧
  (∀ pair ∈ s.paired, pair.1.pos < pair.2.pos ∧ pair.2.pos < p ∧
    Mate pair.1.code pair.2.code) ∧ s.paired.Pairwise InsideOrLeft

theorem move_sound {s : Stack} {x : Mark} {next : Nat} (h : Sound x.pos s) (lt : x.pos < next) :
    Sound next (move s x) := by
  obtain ⟨pending, order, pairs, nested⟩ := h
  have later (a : Pair) (mem : a ∈ s.paired) :=
    And.intro (pairs a mem).1 (And.intro (Nat.lt_trans (pairs a mem).2.1 lt) (pairs a mem).2.2)
  by_cases push : sourceBracket (top s) x.code = 1
  · simp only [move, if_pos push, Sound, List.forall_mem_cons, List.pairwise_cons]
    refine ⟨⟨⟨lt, (bracket_exact _ _).2.1.mp push, fun a ha => Or.inr (pairs a ha).2.1⟩,
      fun y hy => ⟨Nat.lt_trans (pending y hy).1 lt, (pending y hy).2⟩⟩,
      ⟨fun y hy => (pending y hy).1, order⟩, later, nested⟩
  by_cases pop : sourceBracket (top s) x.code = 2
  · obtain ⟨y, rest, shape, tie, result⟩ := matched_pop pop
    rw [result]
    rw [shape, List.pairwise_cons] at order
    rw [shape, List.forall_mem_cons] at pending
    simp only [Sound, List.forall_mem_cons, List.pairwise_cons]
    refine ⟨?_, order.2, ⟨⟨pending.1.1, lt, tie⟩, later⟩, ⟨?_, nested⟩⟩
    · intro z hz
      have old := pending.2 z hz
      exact ⟨Nat.lt_trans old.1 lt, old.2.1, Or.inl (order.1 z hz), old.2.2⟩
    · intro a ha
      exact (pending.1.2.2 a ha).elim (fun inside => Or.inr ⟨inside, (pairs a ha).2.1⟩) Or.inl
  · simp only [move, if_neg push, if_neg pop]
    exact ⟨fun y hy => ⟨Nat.lt_trans (pending y hy).1 lt, (pending y hy).2⟩, order, later, nested⟩

def trace (p : Nat) (s : Stack) : List Int → Stack
  | [] => s
  | b :: bs => trace (p + 1) (move s ⟨p,b⟩) bs

theorem noncrossing (xs : List Int) : Sound xs.length (trace 0 {} xs) := by
  suffices ∀ s p, Sound p s → Sound (p + xs.length) (trace p s xs) by
    simpa using this {} 0 (by simp [Sound])
  induction xs with
  | nil => simp [trace]
  | cons b xs ih =>
    intro s p h
    rw [trace, List.length_cons, show p + (xs.length + 1) = p + 1 + xs.length by omega]
    exact ih _ _ (move_sound (x := ⟨p,b⟩) h (by simp))

/-- treeScanStack checks the capacity before a push. A match implies
a valid top read even without a separate underflow test. -/
theorem stack_window (s : Stack) (x : Mark) (base : Nat)
    (region : base = 1975010 ∨ base = 2000010) (cap : s.pending.length ≤ 10000)
    (room : sourceBracket (top s) x.code = 1 → s.pending.length ≠ 10000) :
    let cell := base + s.pending.length
    (move s x).pending.length ≤ 10000 ∧
    (sourceBracket (top s) x.code = 1 → 1940000 ≤ cell ∧ cell < base + 10000 ∧ cell < 2097152) ∧
    (sourceBracket (top s) x.code = 2 → base ≤ cell - 1 ∧ cell - 1 < base + 10000) := by
  by_cases push : sourceBracket (top s) x.code = 1
  · simp [move, push]; omega
  by_cases pop : sourceBracket (top s) x.code = 2
  · obtain ⟨y, rest, shape, _, result⟩ := matched_pop pop
    rw [shape, List.length_cons] at cap
    simp [result, pop, shape]; omega
  · simp [move, push, pop, cap]

private def ascii : Classes := ⟨(· == ' '), Char.isAlpha, Char.isAlphanum⟩

#guard sourceNext ascii false 0 "x\"💡\"".toList == ⟨6, 7, 2, 6, 0⟩
#guard sourceNext ascii true 0 "x\"💡\"".toList == plain 2 1
#guard sourceNext ascii false 0 "doc\"x\"".toList == plain 2 3
#guard sourceNext ascii false 0 "\"a\\\nb\n".toList == ⟨5, 5, 1, 5, 5⟩
#guard sourceNext ascii false 0 "/*a*/b*/".toList == plain 1 5
#guard sourceNext ascii false 0 "//💡\n".toList == plain 1 6
#guard sourceNext ascii false 0 "'''a\nb'''".toList == ⟨5, 9, 3, 6, 0⟩
#guard sourceNext ascii true 0 "->".toList == plain 7 2
#guard sourceNext ascii true 0 "=>".toList == plain 7 1
#guard sourceNext ascii false 0 "12.34e+".toList == plain 3 5
#guard sourceNext ascii true 0 "12.34e+".toList == plain 3 1
#guard (trace 0 {} [40,91,41,93,41]).paired.map (fun a => (a.1.pos, a.2.pos)) == [(0,4),(1,3)]

/- The report in compiler/token-report.ax reuses the source cells
separately from structural descriptors. Cells here are nonnegative
words. Addresses and the arithmetic below fit signed native words. -/
abbrev Cells := Nat → Nat

structure Payload where
  after : Nat
  kind : Nat
  issue : Nat
  extra : Nat
  deriving DecidableEq, Repr

def safe (p : Nat) (v : Payload) :=
  decide (1 ≤ p ∧ p < v.after ∧ v.after ≤ 1939997 ∧ v.extra < 8000000 ∧
    v.issue < 8 ∧ v.kind < 8)

def pack (old : Nat) (v : Payload) :=
  let span := v.after + 2000000 * v.extra
  old % 256 + 256 * (v.kind + 8 * (v.issue + 8 * span))

def unpack (cell : Nat) : Payload :=
  let packed := cell / 256
  let span := packed / 64
  ⟨span % 2000000, packed % 8, packed / 8 % 8, span / 2000000⟩

def tokenSave (m : Cells) (p : Nat) (v : Payload) : Option Cells :=
  if safe p v then some (fun i => if i = p then pack (m i) v else m i) else none

theorem save_guard (m : Cells) (p : Nat) (v : Payload) :
    (tokenSave m p v).isSome ↔
    1 ≤ p ∧ p < v.after ∧ v.after ≤ 1939997 ∧ v.extra < 8000000 ∧
      v.issue < 8 ∧ v.kind < 8 := by
  simp [tokenSave, safe]

theorem exact_projection (old p : Nat) (v : Payload) (ok : safe p v) :
    unpack (pack old v) = v ∧ pack old v % 256 = old % 256 := by
  cases v
  simp only [safe, decide_eq_true_eq] at ok
  simp only [unpack, pack, Payload.mk.injEq]
  omega

theorem signed_intermediates (old p : Nat) (v : Payload) (ok : safe p v) :
    let span := v.after + 2000000 * v.extra
    let issue := v.issue + 8 * span
    let high := v.kind + 8 * issue
    2000000 * v.extra < 2^63 ∧ span < 2^63 ∧ 8 * span < 2^63 ∧ issue < 2^63 ∧
    8 * issue < 2^63 ∧ high < 2^63 ∧ 256 * high < 2^63 ∧ pack old v < 2^58 := by
  simp only [safe, decide_eq_true_eq] at ok
  simp only [pack]
  omega

theorem saved_cell {m out : Cells} {p : Nat} {v : Payload}
    (ok : tokenSave m p v = some out) :
    unpack (out p) = v ∧ out p < 2^58 ∧
    (∀ i, out i % 256 = m i % 256) ∧ (∀ i, i ≠ p → out i = m i) := by
  unfold tokenSave at ok
  split at ok
  · rename_i good
    obtain rfl := Option.some.inj ok
    have exactCell := exact_projection (m p) p v good
    have bound := signed_intermediates (m p) p v good
    simp only [↓reduceIte]
    refine ⟨exactCell.1, bound.2.2.2.2.2.2.2, ?_, fun i diff => if_neg diff⟩
    intro i
    by_cases eq : i = p
    · subst i; simpa using exactCell.2
    · simp [eq]
  · contradiction

theorem source_separation (p : Nat) (v : Payload) (ok : safe p v) (i : Nat) (slot : i < 10000) :
    1 ≤ p ∧ p ≤ 1939996 ∧ p < 2000008 ∧ p < 2000009 ∧
    p < 2000010 + i ∧ 2000010 + i < 2010010 ∧ 2010010 < 2097152 := by
  simp only [safe, decide_eq_true_eq] at ok
  omega

theorem content_projection (p : Nat) (t : Token) (lo : p < t.body) (ordered : t.body ≤ t.limit)
    (hi : t.limit ≤ t.after) (short : t.after - t.limit ≤ 3) (cap : t.after ≤ 1939997) :
    let extra := t.body * 4 + t.after - t.limit
    t.body * 4 + t.after < 2^63 ∧ extra < 8000000 ∧ p < extra / 4 ∧
    extra / 4 = t.body ∧ t.after - extra % 4 = t.limit := by
  omega

/-- The count before a token equals the number of earlier visible
tokens. Even the last possible visible token has room for its one-based
index. Whitespace and comments never advance this count. -/
theorem visible_index (count p : Nat) (v : Payload) (earlier : count < p) (ok : safe p v) :
    (if 2 ≤ v.kind then count + 1 else count) < v.after ∧ count + 1 < 8000000 := by
  simp only [safe, decide_eq_true_eq] at ok
  split <;> omega

def provisional (y : Mark) : Payload := ⟨y.pos + 1, 7, 7, 0⟩
def paired (y : Mark) (index : Nat) : Payload := ⟨y.pos + 1, 7, 0, index + 1⟩

/-- A pending mark refers to its still-open one-byte symbol. The rewrite
replaces issue 7 with a pair, retains the original next position and
leaves the current closer, all other cells and all low bytes intact.
The editor emits exactly the pre-increment visible index of the closer. -/
theorem rewrite_opener {s : Stack} {x : Mark} (m : Cells) (index : Nat)
    (h : Sound x.pos s) (ok : sourceBracket (top s) x.code = 2)
    (prior : ∀ y ∈ s.pending, 1 ≤ y.pos ∧ unpack (m y.pos) = provisional y)
    (earlier : index < x.pos) (cap : x.pos ≤ 1939996) :
    ∃ y rest out, s.pending = y :: rest ∧ move s x = ⟨rest, (y,x) :: s.paired⟩ ∧
      tokenSave m y.pos (paired y index) = some out ∧
      (unpack (m y.pos)).issue = 7 ∧ (unpack (out y.pos)).issue = 0 ∧
      (unpack (out y.pos)).after = (unpack (m y.pos)).after ∧
      (unpack (out y.pos)).kind = 7 ∧ 0 < (unpack (out y.pos)).extra ∧
      (unpack (out y.pos)).extra - 1 = index ∧ out x.pos = m x.pos ∧
      (∀ i, out i % 256 = m i % 256) ∧ (∀ i, i ≠ y.pos → out i = m i) := by
  obtain ⟨y, rest, shape, _, popped⟩ := matched_pop ok
  have mem : y ∈ s.pending := by simp [shape]
  have before := (h.1 y mem).1
  obtain ⟨pos, openCell⟩ := prior y mem
  have existsOut : (tokenSave m y.pos (paired y index)).isSome := by
    rw [save_guard]
    simp only [paired]
    omega
  obtain ⟨out, store⟩ := Option.isSome_iff_exists.mp existsOut
  obtain ⟨exactCell, _, bytesKept, other⟩ := saved_cell store
  refine ⟨y, rest, out, shape, popped, store, ?_⟩
  rw [exactCell, openCell]
  exact ⟨rfl, rfl, rfl, rfl, Nat.succ_pos _, rfl, other _ (by omega), bytesKept, other⟩

/-- The last write of tokenStep, at the closer, cannot undo the match.
The section-2 filter reports one pair, at the opener, and no reverse pair. -/
def closingIndex (cell : Nat) : Option Nat :=
  let v := unpack cell
  if v.kind = 7 ∧ 0 < v.extra then some (v.extra - 1) else none

theorem published_pair {m changed out : Cells} {y : Mark} {index p next : Nat}
    (order : y.pos < p) (rewrite : tokenSave m y.pos (paired y index) = some changed)
    (close : tokenSave changed p ⟨next, 7, 0, 0⟩ = some out) :
    closingIndex (out y.pos) = some index ∧ closingIndex (out p) = none ∧
    (unpack (out y.pos)).after = y.pos + 1 ∧ (unpack (out p)).after = next ∧
    (∀ i, out i % 256 = m i % 256) ∧ (∀ i, i ≠ y.pos → i ≠ p → out i = m i) := by
  obtain ⟨left, _, lowLeft, otherLeft⟩ := saved_cell rewrite
  obtain ⟨right, _, lowRight, otherRight⟩ := saved_cell close
  have final := otherRight y.pos (Nat.ne_of_lt order)
  simp only [closingIndex, final, left, right, paired]
  exact ⟨by simp, by simp, trivial, trivial, fun i => (lowRight i).trans (lowLeft i),
    fun i l r => (otherRight i r).trans (otherLeft i l)⟩

end Axiom.Native.SourceScanner
