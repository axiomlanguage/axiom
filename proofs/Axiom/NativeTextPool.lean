import Axiom.NativeText

/-!
# Runtime text on both native targets

`compiler/runtime-text.ax` appends records after previously published
bytes. NativeLifetime covers reuse after a scalar return. The resolver
and allocator have different guards. The offset
table and word headers are separate views of aligned storage. The byte
map models payload loads and stores, not the encoding of the length word.
We assume a single thread, disjoint state, pool and literal allocations,
valid host addresses, and conventional forward byte-copy and comparison
semantics. Static literal checks are in NativeText. This model covers the
dynamic branch, joins of either kind of operand and content comparison.
It does not prove parsing, UTF-8, code emission or helper calling conventions.
-/

namespace Axiom.Native.TextPool

abbrev Data := Nat → BitVec 8

structure Span where
  first : Nat
  size : Nat

structure Pool where
  base : Nat
  count : Nat
  used : Nat
  offset : Nat → Nat
  length : Nat → Nat
  data : Data

def Room (s : Pool) := s.base % 8 = 0 ∧ s.base + 8388608 ≤ 2^64

/-- A readable, bounded payload cannot intersect any future
allocation. A literal may lie on either side of the pool. -/
def Source (s : Pool) (a : Span) : Prop :=
  a.first + a.size ≤ 2^64 ∧ a.size ≤ 8388608 ∧
    (a.first + a.size ≤ s.base + s.used ∨ s.base + 8388608 ≤ a.first)

theorem literal_source (s : Pool) (a : Span) (small : a.size ≤ 1939996)
    (room : a.first + a.size ≤ 2^64)
    (separate : a.first + a.size ≤ s.base ∨ s.base + 8388608 ≤ a.first) :
    Source s a := ⟨room, by omega, by omega⟩

/-- An ordinal addresses the offset array after the two counters.
The same bound applies to a new ordinal during publication. -/
theorem offset_address (state i : Word) (room : state.toNat + 262160 ≤ 2^64)
    (valid : i.toNat < 32768) :
    (state + (i <<< 3) + 16#64).toNat = state.toNat + 16 + i.toNat * 8 ∧
    (state + i * 8#64 + 16#64).toNat = state.toNat + 16 + i.toNat * 8 ∧
    state.toNat + 16 + i.toNat * 8 + 7 < state.toNat + 262160 := by
  simp only [BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq, BitVec.toNat_mul,
    show (16#64).toNat = 16 by decide, show (8#64).toNat = 8 by decide]
  omega

/-- Handles below the literal count take the static path instead. -/
def ordinal (literals : Nat) (id : Word) : Option Nat :=
  if id.toNat < literals then none
  else some ((id - BitVec.ofNat 64 literals).toNat)

theorem ordinal_exact (literals : Nat) (bound : literals ≤ 8192) (id : Word) :
    ordinal literals id = if id.toNat < literals then none else some (id.toNat - literals) := by
  unfold ordinal
  split
  · rfl
  · have := id.isLt
    rw [BitVec.toNat_sub, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (show literals < 2^64 by omega)]
    congr 1
    omega

/-- The length word is loaded only after checking the count, ordinal,
alignment, capacity, and both possible subtraction underflows. -/
def header (s : Pool) (i : Nat) : Option Nat :=
  if 32768 < s.count ∨ s.count ≤ i then none else
    let off := s.offset i
    if off % 8 ≠ 0 ∨ 8388608 < s.used ∨ s.used < off ∨ s.used - off < 8
    then none else some off

def resolve (s : Pool) (i : Nat) : Option Span := do
  let off ← header s i
  let n := s.length off
  if s.used - off - 8 < n then none else some ⟨s.base + off + 8, n⟩

theorem header_guard (s : Pool) (i off : Nat) :
    header s i = some off ↔
    i < s.count ∧ s.count ≤ 32768 ∧ off = s.offset i ∧ off % 8 = 0 ∧
    off + 8 ≤ s.used ∧ s.used ≤ 8388608 := by
  simp only [header]
  split
  · simp; omega
  · split <;> simp <;> omega

theorem header_bounds {s : Pool} (room : Room s) {i off : Nat}
    (ok : header s i = some off) :
    i < 32768 ∧ (s.base + off) % 8 = 0 ∧
    s.base + off + 7 < s.base + s.used ∧ s.base + off + 7 < 2^64 := by
  have := (header_guard s i off).mp ok
  unfold Room at room
  omega

theorem resolve_exact (s : Pool) (i : Nat) (a : Span) :
    resolve s i = some a ↔
      header s i = some (s.offset i) ∧
      s.offset i + 8 + s.length (s.offset i) ≤ s.used ∧
      a = ⟨s.base + s.offset i + 8, s.length (s.offset i)⟩ := by
  cases eq : header s i with
  | none => simp [resolve, eq]
  | some off =>
    obtain ⟨_, _, rfl, _, fits, _⟩ := (header_guard _ _ _).mp eq
    by_cases len : s.used - s.offset i - 8 < s.length (s.offset i)
    · simp [resolve, eq, len, show ¬s.offset i + 8 + s.length (s.offset i) ≤ s.used by omega]
    · simp [resolve, eq, len, show s.offset i + 8 + s.length (s.offset i) ≤ s.used by omega,
        eq_comm]

theorem resolved_source {s : Pool} (room : Room s) {i : Nat} {a : Span}
    (ok : resolve s i = some a) :
    Source s a ∧ s.base + 8 ≤ a.first ∧ a.first + a.size ≤ s.base + s.used := by
  obtain ⟨hdr, size, rfl⟩ := (resolve_exact _ _ _).mp ok
  have := (header_guard _ _ _).mp hdr
  unfold Room at room
  simp only [Source]
  omega

/-- A successful dynamic resolution comes from the checked part of the
handle space. Underflow cannot turn a literal into a pool ordinal and
negative signed words cannot select a descriptor. -/
theorem handle_range {s : Pool} {literals : Nat} (bound : literals ≤ 8192)
    (id : Word) {a : Span}
    (ok : (ordinal literals id).bind (resolve s) = some a) :
    0 ≤ id.toInt ∧ literals ≤ id.toNat ∧ id.toNat < literals + s.count ∧
    id.toNat < 40960 ∧ s.count ≤ 32768 := by
  rw [ordinal_exact _ bound] at ok
  split at ok
  · contradiction
  · have hdr := ((resolve_exact s (id.toNat - literals) a).mp ok).1
    have := (header_guard _ _ _).mp hdr
    rw [BitVec.toInt_eq_toNat_of_lt (by omega)]
    omega

/-- Content is exactly the declared byte count. No terminator is read. -/
def payload (m : Data) (a : Span) : Bytes :=
  List.ofFn fun i : Fin a.size => m (a.first + i.val)

theorem length_exact (m : Data) (a : Span) : (payload m a).length = a.size := by
  simp [payload]

def readByte (m : Data) (a : Span) (index : Word) : Option Word :=
  if index.toNat < a.size then
    some ((m (BitVec.ofNat 64 a.first + index).toNat).zeroExtend 64)
  else none

theorem byte_exact {s : Pool} {a : Span} (src : Source s a) (index : Word) :
    readByte s.data a index = byteValue (payload s.data a) index := by
  have short : (payload s.data a).length ≤ 2^63 := by rw [length_exact]; have := src.2.1; omega
  rw [← literal_access _ short, byteLoad, readByte]
  have room := src.1
  split
  · next inside =>
    rw [dif_pos (by rw [length_exact]; omega), BitVec.toNat_add, BitVec.toNat_ofNat,
      Nat.mod_eq_of_lt (show a.first < 2^64 by omega), Nat.mod_eq_of_lt (by omega)]
    simp [payload]
  · rw [dif_neg (by rw [length_exact]; omega)]

theorem read_bounds {s : Pool} (room : Room s) {i : Nat} {a : Span}
    (ok : resolve s i = some a) {index value : Word}
    (found : readByte s.data a index = some value) :
    0 ≤ index.toInt ∧ index.toInt < a.size ∧
    s.base + 8 ≤ a.first + index.toNat ∧
    a.first + index.toNat < s.base + s.used ∧ a.first + index.toNat < 2^64 := by
  obtain ⟨src, lo, hi⟩ := resolved_source room ok
  have := src.1
  have := src.2.1
  unfold readByte at found
  split at found
  · rw [BitVec.toInt_eq_toNat_of_lt (by omega)]
    omega
  · contradiction

/-- At every possible comparison step both loads stay inside the two
payloads. Distinct lengths take the branch before the first byte. -/
theorem comparison_bounds {s : Pool} {a b : Span}
    (left : Source s a) (right : Source s b) (same : a.size = b.size)
    (i : Nat) (step : i < a.size) :
    a.first + i < a.first + a.size ∧ b.first + i < b.first + b.size ∧
    a.first + i < 2^64 ∧ b.first + i < 2^64 := by
  have := left.1
  have := right.1
  omega

/-- Both helpers compare the lengths first. For equal lengths the
byte loop starts with equality set. Zero iterations leave it set. -/
def compareBytes (m : Data) (x y : Nat) : Nat → Bool
  | 0 => true
  | n + 1 => m x == m y && compareBytes m (x + 1) (y + 1) n

def equal (m : Data) (a b : Span) :=
  a.size == b.size && compareBytes m a.first b.first a.size

private theorem comparison (m : Data) (x y n : Nat) :
    compareBytes m x y n = true ↔ payload m ⟨x, n⟩ = payload m ⟨y, n⟩ := by
  induction n generalizing x y with
  | zero => simp [compareBytes, payload]
  | succ n ih =>
    simp only [compareBytes, Bool.and_eq_true, beq_iff_eq, ih, payload, List.ofFn_succ,
      Fin.val_zero, Nat.add_zero, List.cons.injEq, Fin.val_succ]
    simp [Nat.add_assoc, Nat.add_comm 1]

theorem equality_exact (m : Data) (a b : Span) :
    equal m a b = true ↔ payload m a = payload m b := by
  simp only [equal, Bool.and_eq_true, beq_iff_eq]
  obtain ⟨x, n⟩ := a
  obtain ⟨y, k⟩ := b
  constructor
  · rintro ⟨same, ok⟩
    change n = k at same
    subst k
    exact (comparison _ _ _ _).mp ok
  · intro eq
    have same := congrArg List.length eq
    simp only [length_exact] at same
    subst k
    exact ⟨rfl, (comparison _ _ _ _).mpr eq⟩

def result (m : Data) (a b : Span) (negated : Bool) : Word :=
  if equal m a b != negated then 1 else 0

theorem equality_word (m : Data) (a b : Span) :
    result m a b false = if payload m a = payload m b then 1 else 0 := by
  simp [result, equality_exact]

theorem inequality_exact (m : Data) (a b : Span) :
    result m a b true = if payload m a ≠ payload m b then 1 else 0 := by
  have := equality_exact m a b
  cases h : equal m a b <;> simp [h] at this <;> simp [result, h, this]

/-- The assembly adds 15 (eight header bytes, then seven for rounding)
and clears the low three bits. The entire sum fits before the mask. -/
def rounded (used n : Nat) := (used + n + 15) / 8 * 8

private theorem mask (x : Word) :
    (x &&& (-8#64)).toNat = x.toNat / 8 * 8 := by
  rw [BitVec.toNat_and]
  have lo : (x.toNat &&& (-8#64).toNat) % 2^3 = 0 := by
    rw [Nat.and_mod_two_pow, show (-8#64).toNat % 2^3 = 0 by decide, Nat.and_zero]
  have hi : (x.toNat &&& (-8#64).toNat) / 2^3 = x.toNat / 2^3 := by
    rw [Nat.and_div_two_pow, show (-8#64).toNat / 2^3 = 2^61 - 1 by decide,
      Nat.and_two_pow_sub_one_of_lt_two_pow (by have := x.isLt; omega)]
  omega

theorem allocation_math {s : Pool} {a b : Span} (limit : s.used < 8388608)
    (left : Source s a) (right : Source s b) :
    let used := BitVec.ofNat 64 s.used
    let n := BitVec.ofNat 64 a.size + BitVec.ofNat 64 b.size
    n.toNat = a.size + b.size ∧
    (used + n + 15#64).toNat = s.used + (a.size + b.size) + 15 ∧
    ((used + n + 15#64) &&& (-8#64)).toNat = rounded s.used (a.size + b.size) := by
  have := left.2.1
  have := right.2.1
  simp only [mask, rounded, BitVec.toNat_add, BitVec.toNat_ofNat, show (15#64).toNat = 15 by decide]
  omega

theorem round_bounds (used n : Nat) :
    used + 8 + n ≤ rounded used n ∧ rounded used n < used + 8 + n + 8 ∧
    rounded used n % 8 = 0 ∧ (rounded used n ≤ 8388608 ↔ used + 8 + n ≤ 8388608) := by
  unfold rounded
  omega

/-- Both the forward ARM loop and CLD followed by REP MOVSB copy one
byte per step, reading from the current state. -/
def forward (m : Data) (src dst : Nat) : Nat → Data
  | 0 => m
  | n + 1 =>
    let prior := forward m src dst n
    fun k => if k = dst + n then prior (src + n) else prior k

theorem forward_exact (m : Data) (src dst n : Nat)
    (disjoint : src + n ≤ dst ∨ dst + n ≤ src) (k : Nat) :
    forward m src dst n k =
      if dst ≤ k ∧ k < dst + n then m (src + (k - dst)) else m k := by
  induction n generalizing k with
  | zero => rw [forward, if_neg (by omega)]
  | succ n ih =>
    rw [forward]
    simp only
    split
    · next here =>
      rw [ih (by omega), if_neg (by omega), if_pos (by omega), here, Nat.add_sub_cancel_left]
    · rw [ih (by omega)]
      split <;> split <;> first | rfl | omega

def destination (s : Pool) (a b : Span) : Span :=
  ⟨s.base + s.used + 8, a.size + b.size⟩

def copied (s : Pool) (a b : Span) : Data :=
  let dst := s.base + s.used + 8
  let first := forward s.data a.first dst a.size
  forward first b.first (dst + a.size) b.size

abbrev CanJoin (s : Pool) (a b : Span) : Prop :=
  s.count < 32768 ∧ s.used < 8388608 ∧ s.used % 8 = 0 ∧
  rounded s.used (a.size + b.size) ≤ 8388608

variable {s : Pool} {a b : Span}

/-- The length word and both writes are within the newly reserved
region. Padding is at most seven bytes. -/
theorem copy_bounds (room : Room s) (allowed : CanJoin s a b) :
    let dst := destination s a b
    let endAt := s.base + rounded s.used dst.size
    (s.base + s.used) % 8 = 0 ∧ dst.first + dst.size ≤ endAt ∧
    endAt < dst.first + dst.size + 8 ∧ endAt ≤ s.base + 8388608 ∧ endAt ≤ 2^64 := by
  have := round_bounds s.used (a.size + b.size)
  unfold Room at room
  simp only [destination]
  omega

/-- The first copy cannot overwrite the second source, even when the
two inputs are the same value or one is empty. -/
theorem copy_exact (left : Source s a) (right : Source s b) (allowed : CanJoin s a b)
    (k : Nat) :
    let dst := s.base + s.used + 8
    copied s a b k =
      if dst ≤ k ∧ k < dst + a.size then s.data (a.first + (k - dst))
      else if dst + a.size ≤ k ∧ k < dst + a.size + b.size
      then s.data (b.first + (k - (dst + a.size))) else s.data k := by
  have capacity := (round_bounds s.used (a.size + b.size)).2.2.2.mp allowed.2.2.2
  have := left.2.2
  have := right.2.2
  simp only [copied]
  rw [forward_exact _ _ _ _ (by omega)]
  split
  · rw [forward_exact _ _ _ _ (by omega), if_neg (by omega), if_neg (by omega)]
  · rw [forward_exact _ _ _ _ (by omega)]

theorem copy_payload (left : Source s a) (right : Source s b) (allowed : CanJoin s a b) :
    payload (copied s a b) (destination s a b) = payload s.data a ++ payload s.data b := by
  apply List.ext_getElem
  · simp [length_exact, destination]
  · intro i hi _
    rw [length_exact] at hi
    simp only [destination] at hi
    by_cases first : i < a.size
    · rw [List.getElem_append_left (by rw [length_exact]; omega)]
      simp only [payload, List.getElem_ofFn, destination, copy_exact left right allowed,
        if_pos (show s.base + s.used + 8 ≤ s.base + s.used + 8 + i ∧
          s.base + s.used + 8 + i < s.base + s.used + 8 + a.size by omega),
        Nat.add_sub_cancel_left]
    · rw [List.getElem_append_right (by rw [length_exact]; omega)]
      simp only [payload, List.getElem_ofFn, destination, List.length_ofFn]
      rw [copy_exact left right allowed]
      rw [if_neg (by omega), if_pos (by omega), Nat.add_sub_add_left]

/-- The header is modeled separately from the payload map. Previously
published bytes and input literals are outside both write intervals. -/
theorem old_payload (left : Source s a) (right : Source s b) (allowed : CanJoin s a b)
    {old : Span} (live : Source s old) :
    payload (copied s a b) old = payload s.data old := by
  have capacity := (round_bounds s.used (a.size + b.size)).2.2.2.mp allowed.2.2.2
  have := live.2.2
  apply List.ext_getElem
  · simp [length_exact]
  · intro i hi _
    rw [length_exact] at hi
    simp only [payload, List.getElem_ofFn]
    rw [copy_exact left right allowed]
    rw [if_neg (by omega), if_neg (by omega)]

/-- The publication state after both loops. Indices and header lengths
are modeled in native words, payloads in individual bytes. -/
def publish (s : Pool) (a b : Span) : Pool where
  base := s.base
  count := s.count + 1
  used := rounded s.used (a.size + b.size)
  offset := fun i => if i = s.count then s.used else s.offset i
  length := fun off => if off = s.used then a.size + b.size else s.length off
  data := copied s a b

def join (s : Pool) (literals : Nat) (a b : Span) : Option (Word × Pool) :=
  if CanJoin s a b then some (BitVec.ofNat 64 (literals + s.count), publish s a b)
  else none

theorem join_rejects (s : Pool) (literals : Nat) (a b : Span) :
    join s literals a b = none ↔
    32768 ≤ s.count ∨ 8388608 ≤ s.used ∨ s.used % 8 ≠ 0 ∨
    8388608 < s.used + 8 + a.size + b.size := by
  have := round_bounds s.used (a.size + b.size)
  unfold join
  split <;> simp <;> omega

theorem published (allowed : CanJoin s a b) :
    resolve (publish s a b) s.count = some (destination s a b) := by
  have := round_bounds s.used (a.size + b.size)
  rw [resolve_exact, header_guard]
  simp [publish, destination]
  omega

/-- The state update cannot overwrite any previously readable header
or descriptor. Results include the zero-length case. -/
theorem preserved (allowed : CanJoin s a b) {i : Nat} {old : Span}
    (live : resolve s i = some old) : resolve (publish s a b) i = some old := by
  obtain ⟨hdr, len, rfl⟩ := (resolve_exact _ _ _).mp live
  have := (header_guard s i _).mp hdr
  have := round_bounds s.used (a.size + b.size)
  rw [resolve_exact, header_guard]
  simp only [publish, if_neg (show i ≠ s.count by omega),
    if_neg (show s.offset i ≠ s.used by omega), and_true, true_and]
  omega

/-- The returned handle is fresh, its ordinal leads to the concatenated
bytes in the new state, and every previously resolved text still reads
back unchanged. The left and right inputs may be aliases. -/
theorem join_result (room : Room s) (left : Source s a) (right : Source s b)
    {literals : Nat} (bound : literals ≤ 8192) {id : Word} {next : Pool}
    (ok : join s literals a b = some (id, next)) :
    let resultSpan := destination s a b
    Room next ∧ next.count = s.count + 1 ∧ next.used ≤ 8388608 ∧
    next.used % 8 = 0 ∧ id.toNat = literals + s.count ∧
    ordinal literals id = some s.count ∧ resolve s s.count = none ∧
    resolve next s.count = some resultSpan ∧ Source next resultSpan ∧
    payload next.data resultSpan = payload s.data a ++ payload s.data b ∧
    ∀ i old, resolve s i = some old →
      resolve next i = some old ∧ payload next.data old = payload s.data old := by
  unfold join at ok
  split at ok
  · next allowed =>
    simp only [Option.some.injEq, Prod.mk.injEq] at ok
    obtain ⟨rfl, rfl⟩ := ok
    have live := published allowed
    have idSize : (BitVec.ofNat 64 (literals + s.count)).toNat = literals + s.count := by
      rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    refine ⟨room, rfl, allowed.2.2.2, (round_bounds _ _).2.2.1, idSize, ?_, ?_,
      live, (resolved_source (s := publish s a b) room live).1, copy_payload left right allowed, ?_⟩
    · rw [ordinal_exact _ bound, idSize, if_neg (by omega), Nat.add_sub_cancel_left]
    · simp [resolve, header]
    · intro i old prior
      exact ⟨preserved allowed prior, old_payload left right allowed (resolved_source room prior).1⟩
  · contradiction

/-- A program can keep a handle through an arbitrary finite number
of joins. The two inputs to each join must be readable at that step. -/
inductive Grows : Pool → Pool → Prop where
  | refl : Grows p p
  | add {lits : Nat} {handle : Word} (prior : Grows p middle)
      (bound : lits ≤ 8192) (left : Source middle x) (right : Source middle y)
      (ok : join middle lits x y = some (handle, finalPool)) : Grows p finalPool

theorem permanent {later : Pool} (room : Room s) (steps : Grows s later) :
    Room later ∧ ∀ i old, resolve s i = some old →
      resolve later i = some old ∧ payload later.data old = payload s.data old := by
  induction steps with
  | refl => exact ⟨room, fun _ _ live => ⟨live, rfl⟩⟩
  | add prior bound left right ok ih =>
    obtain ⟨valid, _, _, _, _, _, _, _, _, _, stable⟩ := join_result ih.1 left right bound ok
    refine ⟨valid, ?_⟩
    intro i old live
    obtain ⟨still, unchanged⟩ := ih.2 i old live
    obtain ⟨found, same⟩ := stable i old still
    exact ⟨found, same.trans unchanged⟩

end Axiom.Native.TextPool
