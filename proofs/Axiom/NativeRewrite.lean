import Axiom.NativeNotation
import Axiom.NativeTokens

/-!
# Bounded notation output

`compiler/notation.ax` writes to a disjoint scratch interval. The writer
uses a positive cursor and exclusive limits. Zero is the failure result.
The model takes a plan of validated slices, sign or word spellings,
optional ASCII spaces and conditional one-byte rewinds for ranges.
Copies extract the low byte and discard any token descriptor.
Which actions the scanner chooses and the construction of the dictionary
are outside this proof. Source lookahead requires readable sentinels.
-/

namespace Axiom.Native.Rewrite

structure Area where
  first : Nat
  stop : Nat
  dest : Nat
  limit : Nat
  input : 0 < first ∧ first ≤ stop ∧ stop ≤ 2048576
  output : 0 < dest ∧ dest ≤ limit ∧ limit ≤ 2048576
  separate : stop ≤ dest ∨ limit ≤ first

/-- One guarded noteCopy or noteSpell. An inserted space is a
single-byte spelling. The immutable table has already been read. -/
inductive Piece where
  | copy (first stop : Nat)
  | spell (bytes : Bytes)

def Piece.Valid (r : Area) : Piece → Prop
  | .copy a b => r.first ≤ a ∧ a ≤ b ∧ b ≤ r.stop
  | .spell bytes => 0 < bytes.length ∧ bytes.length < 2000000

def Piece.size : Piece → Nat
  | .copy a b => b - a
  | .spell bytes => bytes.length

def Piece.get (p : Piece) (m : Memory) (i : Nat) : Word :=
  match p with
  | .copy a _ => Tokens.bytes m (a + i)
  | .spell b => (b[i]?.getD 0#8).zeroExtend 64

def read (m : Memory) (start n : Nat) : List Word :=
  List.ofFn (fun i : Fin n => m (start + i.val))

def Piece.words (p : Piece) (m : Memory) :=
  List.ofFn fun i : Fin p.size => p.get m i.val

theorem copy_words (m : Memory) (a b : Nat) :
    (Piece.copy a b).words m = read (Tokens.bytes m) a (b - a) := rfl

theorem spell_words (m : Memory) (b : Bytes) :
    (Piece.spell b).words m = b.map (BitVec.zeroExtend 64) := by
  apply List.ext_getElem
  · simp [Piece.words, Piece.size]
  · intro i _ hi
    rw [List.length_map] at hi
    simp [Piece.words, Piece.get, List.getElem?_eq_getElem hi]

theorem read_append (m : Memory) (d n k : Nat) :
    read m d (n + k) = read m d n ++ read m (d + n) k := by
  apply List.ext_getElem
  · simp [read]
  · intro i _ _
    by_cases before : i < n
    · rw [List.getElem_append_left (by simp [read, before])]
      simp [read]
    · rw [List.getElem_append_right (by simp [read]; omega)]
      simp only [read, List.getElem_ofFn, List.length_ofFn]
      congr 1
      omega

/-- Each step reads from the current memory. Preservation of the source
therefore follows from disjointness rather than snapshot semantics. -/
def loop (p : Piece) (m : Memory) (d : Nat) : Nat → Memory
  | 0 => m
  | n + 1 =>
    let prior := loop p m d n
    written prior (d + n) (p.get prior n)

theorem outside (p : Piece) (m : Memory) (d n k : Nat)
    (away : k < d ∨ d + n ≤ k) :
    loop p m d n k = m k := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [loop, written, if_neg (show k ≠ d + n by omega)]
    exact ih (by omega)

variable {r : Area} {p : Piece} {m : Memory} {d n : Nat}

theorem bounds (start : r.dest ≤ d) (room : d + p.size ≤ r.limit)
    (i : Nat) (inside : i < p.size) :
    r.dest ≤ d + i ∧ d + i < r.limit ∧ d + i < 2048576 ∧
    d + i + 1 ≤ d + p.size ∧ d + p.size < 2^63 := by
  have := r.output
  omega

theorem copy_arithmetic {first stop : Nat} (valid : (Piece.copy first stop).Valid r)
    (start : r.dest ≤ d) (space : d ≤ r.limit) :
    (stop - first ≤ r.limit - d ↔ d + (stop - first) ≤ r.limit) ∧
    d + stop < 2^63 ∧ d + stop - first = d + (stop - first) ∧
    ∀ i < stop - first, 0 < first + i ∧ first + i < 2048576 ∧
      d + (first + i) < 2^63 ∧ d + (first + i) - first = d + i := by
  have := r.input
  have := r.output
  simp only [Piece.Valid] at valid
  refine ⟨by omega, by omega, by omega, ?_⟩
  intro i inside; omega

/-- At every successful step the source read still has its original
value, including if the destination lies below the source. -/
theorem loop_exact (valid : p.Valid r) (start : r.dest ≤ d) (room : d + n ≤ r.limit)
    (size : n ≤ p.size) (m : Memory) (i : Nat) (inside : i < n) :
    loop p m d n (d + i) = p.get m i := by
  induction n with
  | zero => omega
  | succ n ih =>
    simp only [loop, written]
    split
    · next last =>
      have eq : i = n := by omega
      subst i
      cases p with
      | spell b => rfl
      | copy a b =>
        have := r.separate
        simp only [Piece.Valid, Piece.size] at valid size
        exact congrArg Tokens.low (outside _ _ _ _ _ (by omega))
    · exact ih (by omega) (by omega) (by omega)

theorem loop_result (valid : p.Valid r) (start : r.dest ≤ d)
    (room : d + p.size ≤ r.limit) (m : Memory) :
    read (loop p m d p.size) d p.size = p.words m := by
  apply List.ext_getElem
  · simp [read, Piece.words]
  · intro i hi _
    simp only [read, List.length_ofFn, List.getElem_ofFn, Piece.words] at hi ⊢
    exact loop_exact valid start room (Nat.le_refl _) m i hi

structure State where
  memory : Memory
  cursor : Nat

def emit (limit : Nat) (s : State) (p : Piece) : State :=
  if s.cursor + p.size ≤ limit then
    ⟨loop p s.memory s.cursor p.size, s.cursor + p.size⟩
  else ⟨s.memory, 0⟩

theorem overflow {limit : Nat} {s : State} (full : limit < s.cursor + p.size) :
    emit limit s p = ⟨s.memory, 0⟩ := by rw [emit, if_neg (by omega)]

theorem emitted {s : State} (valid : p.Valid r) (start : r.dest ≤ s.cursor)
    (room : s.cursor + p.size ≤ r.limit) :
    let out := emit r.limit s p
    out.cursor = s.cursor + p.size ∧ 0 < out.cursor ∧ out.cursor ≤ r.limit ∧
    read out.memory s.cursor p.size = p.words s.memory ∧
    ∀ k, k < s.cursor ∨ out.cursor ≤ k → out.memory k = s.memory k := by
  have := r.output
  rw [emit, if_pos room]
  simp only
  exact ⟨trivial, by omega, room, loop_result valid start room _, outside _ _ _ _⟩

/-- The only mutable cells are private scratch. This also holds on
failure, when earlier actions may have modified part of the buffer. -/
def Safe (r : Area) (initial : Memory) (s : State) :=
  ∀ k, k < r.dest ∨ r.limit ≤ k → s.memory k = initial k

structure Buffer (r : Area) (initial : Memory) (s : State) (xs : List Word) : Prop where
  safe : Safe r initial s
  cursor : s.cursor = r.dest + xs.length
  fits : s.cursor ≤ r.limit
  exact : read s.memory r.dest xs.length = xs

variable {s : State} {xs : List Word}

theorem empty (r : Area) (m : Memory) : Buffer r m ⟨m, r.dest⟩ [] :=
  ⟨fun _ _ => rfl, rfl, r.output.2.1, by simp [read]⟩

theorem unchanged_source (ok : Safe r m s) (valid : p.Valid r) :
    p.words s.memory = p.words m := by
  cases p with
  | spell b => rw [spell_words, spell_words]
  | copy a b =>
    have := r.separate
    simp only [Piece.Valid] at valid
    rw [copy_words, copy_words]
    apply List.ext_getElem
    · simp [read]
    · intro i hi _
      simp only [read, List.length_ofFn, List.getElem_ofFn] at hi ⊢
      exact congrArg Tokens.low (ok _ (by omega))

theorem append (ok : Buffer r m s xs) (valid : p.Valid r)
    (room : s.cursor + p.size ≤ r.limit) :
    Buffer r m (emit r.limit s p) (xs ++ p.words m) := by
  have cursor := ok.cursor
  obtain ⟨next, _, fits, values, untouched⟩ := emitted valid (by omega) room
  have length : (p.words m).length = p.size := by simp [Piece.words]
  have prior : read (emit r.limit s p).memory r.dest xs.length = xs := by
    have same : read (emit r.limit s p).memory r.dest xs.length =
        read s.memory r.dest xs.length := by
      apply List.ext_getElem
      · simp [read]
      · intro i hi _
        simp only [read, List.length_ofFn, List.getElem_ofFn] at hi ⊢
        exact untouched _ (by omega)
    exact same.trans ok.exact
  constructor
  · intro k away
    rw [untouched k (by omega), ok.safe k away]
  · rw [next, List.length_append, length]; omega
  · exact fits
  · rw [List.length_append, length, read_append, prior, ← cursor, values,
      unchanged_source ok.safe valid]

/-- A range rendered as dots may remove a preceding ASCII space. No
memory is accessed before the start of the destination. -/
def rewind (r : Area) (s : State) : State :=
  if r.dest < s.cursor ∧ s.memory (s.cursor - 1) = 32#64
  then ⟨s.memory, s.cursor - 1⟩ else s

def trim (xs : List Word) :=
  if xs.getLast? = some 32#64 then xs.dropLast else xs

theorem rewind_exact (ok : Buffer r m s xs) :
    Buffer r m (rewind r s) (trim xs) := by
  have cursor := ok.cursor
  have original := ok.exact
  have fits := ok.fits
  cases len : xs.length with
  | zero =>
    have empty := List.length_eq_zero_iff.mp len
    subst xs
    simpa [rewind, trim, cursor] using ok
  | succ n =>
    rw [len] at cursor original
    have positive : r.dest < s.cursor := by omega
    have previous : s.cursor - 1 = r.dest + n := by omega
    rw [read_append] at original
    have one : read s.memory (r.dest + n) 1 = [s.memory (r.dest + n)] := by
      simp [read, List.ofFn_succ]
    rw [one] at original
    by_cases space : s.memory (r.dest + n) = 32#64
    · have removed : trim xs = read s.memory r.dest n := by
        rw [← original]
        simp [trim, space]
      rw [removed, rewind, if_pos ⟨positive, by rw [previous, space]⟩]
      have count : (read s.memory r.dest n).length = n := by simp [read]
      exact ⟨ok.safe, by simp [previous, count], by simp; omega, by simp [count]⟩
    · have kept : trim xs = xs := by rw [← original]; simp [trim, space]
      rw [kept, rewind, if_neg (by simp [previous, space])]
      exact ok

inductive Action where
  | output (p : Piece)
  | removeSpace

def Action.Valid (r : Area) : Action → Prop
  | .output p => p.Valid r
  | .removeSpace => True

/-- Commands from noteConvert include the final copy. A space
insertion uses output (.spell [32]). The one-space skip following
a range is reflected in the next source slice. -/
def run (r : Area) (s : State) : List Action → State
  | [] => s
  | .removeSpace :: rest => run r (rewind r s) rest
  | .output p :: rest =>
    let after := emit r.limit s p
    if after.cursor = 0 then after else run r after rest

/-- A pure specification checks the actual peak, not just the final
length. A later rewind cannot rescue an oversized earlier copy. -/
def plan (r : Area) (m : Memory) (xs : List Word) : List Action → Option (List Word)
  | [] => some xs
  | .removeSpace :: rest => plan r m (trim xs) rest
  | .output p :: rest =>
    let next := xs ++ p.words m
    if r.dest + next.length ≤ r.limit then plan r m next rest else none

def Result (r : Area) (m : Memory) (s : State) : Option (List Word) → Prop
  | some out => Buffer r m s out
  | none => s.cursor = 0 ∧ Safe r m s

theorem simulation (ok : Buffer r m s xs) (actions : List Action)
    (valid : ∀ a ∈ actions, Action.Valid r a) :
    Result r m (run r s actions) (plan r m xs actions) := by
  induction actions generalizing xs s with
  | nil => exact ok
  | cons action rest ih =>
    have tail := fun a (h : a ∈ rest) => valid a (by simp [h])
    cases action with
    | removeSpace => exact ih (rewind_exact ok) tail
    | output p =>
      have piece : p.Valid r := valid (.output p) (by simp)
      have len : (p.words m).length = p.size := by simp [Piece.words]
      have cursor := ok.cursor
      by_cases room : s.cursor + p.size ≤ r.limit
      · have positive := (emitted piece (by omega) room).2.1
        simp only [run, if_neg (Nat.ne_of_gt positive), plan, List.length_append, len,
          if_pos (show r.dest + (xs.length + p.size) ≤ r.limit by omega)]
        exact ih (append ok piece room) tail
      · simp only [run, overflow (show r.limit < s.cursor + p.size by omega), ↓reduceIte,
          plan, List.length_append, len,
          if_neg (show ¬r.dest + (xs.length + p.size) ≤ r.limit by omega)]
        exact ⟨rfl, ok.safe⟩

def publish (r : Area) (s : State) : Option (List Word) :=
  if s.cursor = 0 then none else some (read s.memory r.dest (s.cursor - r.dest))

/-- On success the cursor is exactly the first free cell. On overflow
the model returns zero and publishes nothing, even if earlier writes
succeeded. In both cases all cells outside scratch are unchanged. -/
theorem convert_exact (r : Area) (m : Memory) (actions : List Action)
    (valid : ∀ a ∈ actions, Action.Valid r a) :
    let out := run r ⟨m, r.dest⟩ actions
    Safe r m out ∧ publish r out = plan r m [] actions ∧
    (out.cursor = 0 ↔ plan r m [] actions = none) ∧
    ∀ words, plan r m [] actions = some words →
      out.cursor = r.dest + words.length ∧ out.cursor ≤ r.limit := by
  have result := simulation (empty r m) actions valid
  cases status : plan r m [] actions with
  | none =>
    rw [status, Result] at result
    exact ⟨result.2, by simp [publish, result.1], by simp [result.1], by simp⟩
  | some words =>
    rw [status, Result] at result
    have cursor := result.cursor
    have positive := r.output.1
    have nonzero : (run r ⟨m, r.dest⟩ actions).cursor ≠ 0 := by omega
    exact ⟨result.safe, by rw [publish, if_neg nonzero, cursor, Nat.add_sub_cancel_left, result.exact],
      by simp [nonzero], by simpa using And.intro result.cursor result.fits⟩

/-- The destination may begin past the exclusive limit when there is
no room for scratch. Even a zero-length initial copy fails immediately. -/
theorem no_scratch (m : Memory) (dest limit a b : Nat) (full : limit < dest) :
    emit limit ⟨m, dest⟩ (.copy a b) = ⟨m, 0⟩ :=
  overflow (by simp only [Piece.size]; omega)

/-- The signs and English branches of noteSpell reserve a whole
spelling before writing anything. -/
theorem spell_guards (dest limit start stop : Nat)
    (room : dest ≤ limit) (storage : limit ≤ 2048576)
    (word : 0 < start ∧ start < stop ∧ stop ≤ 2000000) :
    (stop - start ≤ limit - dest ↔ dest + (stop - start) ≤ limit) ∧
    (dest < limit ↔ dest + 1 ≤ limit) ∧ dest + 2 < 2^63 ∧
    dest + stop < 2^63 ∧ dest + stop - start = dest + (stop - start) := by omega

/-- A span classified for copying, such as a string or a comment,
reads back byte-for-byte after earlier disjoint scratch actions. -/
theorem kept_copy {a b : Nat} (ok : Buffer r m s xs)
    (slice : (Piece.copy a b).Valid r) (room : s.cursor + (b - a) ≤ r.limit) :
    read (emit r.limit s (.copy a b)).memory s.cursor (b - a) = read (Tokens.bytes m) a (b - a) := by
  have cursor := ok.cursor
  have written := (emitted (s := s) slice (by omega) room).2.2.2.1
  rw [unchanged_source ok.safe slice] at written
  exact written

/-- viewReplace copies back to a lower address. Unlike scratch creation
the two intervals can overlap. Every read is still ahead of all prior
writes, even if the replacement is longer than the entire input. -/
theorem forward_copy (m : Memory) (dest first stop : Nat) (lower : dest ≤ first)
    (n : Nat) :
    read (loop (.copy first stop) m dest n) dest n = read (Tokens.bytes m) first n := by
  have atIndex : ∀ i < n, loop (.copy first stop) m dest n (dest + i) = Tokens.bytes m (first + i) := by
    induction n with
    | zero => simp
    | succ n ih =>
      intro i before
      simp only [loop, written]
      split
      · next last =>
        have eq : i = n := by omega
        subst i
        exact congrArg Tokens.low (outside _ _ _ _ _ (by omega))
      · exact ih i (by omega)
  apply List.ext_getElem
  · simp [read]
  · intro i hi _
    simp only [read, List.length_ofFn, List.getElem_ofFn] at hi ⊢
    exact atIndex i hi

def terminate (m : Memory) (last : Nat) :=
  written (written (written m last 0#64) (last + 1) 0#64) (last + 2) 0#64

private theorem outside_terminators {m : Memory} {last i : Nat}
    (away : i < last ∨ last + 3 ≤ i) : terminate m last i = m i := by
  simp only [terminate, written, if_neg (show i ≠ last + 2 by omega),
    if_neg (show i ≠ last + 1 by omega), if_neg (show i ≠ last by omega)]

theorem view_replace (m : Memory) (first stop after : Nat)
    (input : 1 ≤ first ∧ first ≤ stop) (accepted : stop + 3 ≤ after ∧ after ≤ 1939997) :
    let state := emit 1939997 ⟨m, first⟩ (.copy (stop + 3) after)
    let last := state.cursor
    let result := terminate state.memory last
    0 < last ∧ last = first + (after - (stop + 3)) ∧ last + 2 ≤ 1939999 ∧
    read result first (last - first) = read (Tokens.bytes m) (stop + 3) (after - (stop + 3)) ∧
    result last = 0#64 ∧ result (last + 1) = 0#64 ∧ result (last + 2) = 0#64 ∧
    ∀ k, k < first ∨ last + 3 ≤ k → result k = m k := by
  have fits : first + (after - (stop + 3)) ≤ 1939997 := by omega
  simp only [emit, Piece.size, if_pos fits]
  let n := after - (stop + 3)
  let copied := loop (.copy (stop + 3) after) m first n
  have same : read (terminate copied (first + n)) first n = read copied first n := by
    apply List.ext_getElem
    · simp [read]
    · intro i hi _
      simp only [read, List.length_ofFn, List.getElem_ofFn] at hi ⊢
      exact outside_terminators (by omega)
  refine ⟨by omega, ?_, by omega, ?_, ?_, ?_, ?_, ?_⟩
  · trivial
  · rw [Nat.add_sub_cancel_left]
    exact same.trans (forward_copy _ _ _ _ (by omega) _)
  · simp [terminate, written]
  · simp [terminate, written]
  · simp [terminate, written]
  · intro k away
    rw [outside_terminators (by omega)]
    exact outside _ _ _ _ _ (by omega)

/-- One selected operator span. The two padding flags record the
touch tests. For dots the optional preceding space is tested by the
writer itself. The next slice may skip one following space. -/
structure Pick where
  first : Nat
  stop : Nat
  next : Nat
  spelling : Bytes
  trimLeft : Bool
  padLeft : Bool
  padRight : Bool

def pad (b : Bool) : List Action := if b then [.output (.spell [32#8])] else []

def commands (start stop : Nat) : List Pick → List Action
  | [] => [.output (.copy start stop)]
  | pick :: rest =>
    [.output (.copy start pick.first)] ++ pad pick.padLeft ++
    (if pick.trimLeft then [.removeSpace] else []) ++
    [.output (.spell pick.spelling)] ++ pad pick.padRight ++ commands pick.next stop rest

inductive Ordered (area : Area) : Nat → List Pick → Prop where
  | last (startOk : area.first ≤ first ∧ first ≤ area.stop) : Ordered area first []
  | step (position : area.first ≤ first ∧ first ≤ pick.first ∧ pick.first < pick.stop)
      (advance : pick.next = pick.stop ∨ pick.next = pick.stop + 1)
      (valid : 0 < pick.spelling.length ∧ pick.spelling.length < 2000000)
      (later : Ordered area pick.next rest) : Ordered area first (pick :: rest)

private theorem pad_ok (r : Area) (b : Bool) : ∀ a ∈ pad b, Action.Valid r a := by
  cases b <;> simp [pad, Action.Valid, Piece.Valid]

/-- A monotone sequence of selected spans produces only guarded actions.
In particular the unchanged gaps and trailing slice are valid copies. -/
theorem commands_valid {start : Nat} {picks : List Pick} (ordered : Ordered r start picks) :
    start ≤ r.stop ∧ ∀ a ∈ commands start r.stop picks, Action.Valid r a := by
  induction ordered with
  | last valid => simpa [commands, Action.Valid, Piece.Valid] using And.intro valid.2 valid
  | @step first rest pick position advance valid later ih =>
    have trimOk : ∀ a ∈ (if pick.trimLeft then [Action.removeSpace] else []),
        Action.Valid r a := by split <;> simp [Action.Valid]
    have piece : (Piece.copy first pick.first).Valid r := by
      unfold Piece.Valid; omega
    have out : (Piece.spell pick.spelling).Valid r := valid
    refine ⟨by omega, ?_⟩
    simp only [commands, List.forall_mem_append, List.forall_mem_singleton]
    exact ⟨⟨⟨⟨⟨piece, pad_ok _ _⟩, trimOk⟩, out⟩, pad_ok _ _⟩, ih.2⟩

/- The first two source bytes are '1' and a space. Rewinding over that
space leaves enough room for two dots. A later overflow leaves the
earlier scratch byte in place without publishing the partial result. -/
private def tiny : Area := ⟨1, 3, 8, 11, by decide, by decide, by decide⟩
private def input : Memory := fun i => if i = 1 then 49#64 else 32#64
private def dots : List Action :=
  [.output (.copy 1 3), .removeSpace, .output (.spell [46#8, 46#8])]
private def failPlan : List Action :=
  [.output (.copy 1 3), .output (.spell [46#8, 46#8])]

example : publish tiny (run tiny ⟨input, 8⟩ dots) = some [49#64, 46#64, 46#64] := by decide
example : publish tiny (run tiny ⟨input, 8⟩ failPlan) = none := by decide
example : (run tiny ⟨input, 8⟩ failPlan).memory 8 = 49#64 := by decide
example : (run tiny ⟨input, 8⟩ failPlan).memory 10 = input 10 := by decide

end Axiom.Native.Rewrite
