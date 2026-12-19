import Axiom.NativeImports
import Axiom.NativeProjectBuffer

/-!
# From structural declarations to checked identities

The structural pass copies six fields into the extension of AxCells, clearing
both identity slots. The executable pass checks file, start and name, using
the retained kind and exclusive end. We model the same record numbering across
both passes. The input to publication is the result of resolving a member
in its owner. The relation `Resolved` below records this external premise.
The proofs do not establish parsing, name resolution or the order in which
the compiler performs these operations. The history excludes unrelated
writes into the projection. No concurrency or atomic stores are required.
-/
namespace Axiom.Native.DeclarationMap

open ProjectBuffer

abbrev Record (r : Nat) : Prop :=
  2000010 ≤ r ∧ (r - 2000010) % 8 = 0 ∧ r + 8 ≤ 2048500

def base (r : Nat) := 2048576 + (r - 2000010)

theorem records (r : Nat) :
    Record r ↔ ∃ i : Nat, i < 6061 ∧ r = 2000010 + i * 8 := by
  constructor
  · intro ok
    refine ⟨(r - 2000010) / 8, ?_, ?_⟩ <;> unfold Record at ok <;> omega
  · rintro ⟨i, within, rfl⟩
    exact ⟨by omega, by omega, (Imports.index_capacity i 0).1.mpr within⟩

/-- The last legal eight-word record ends two cells below the index limit.
The corresponding projection ends exactly at the exclusive bound 2097064. -/
theorem bounds {r : Nat} (valid : Record r) (f : Fin 8) :
    r + f.val < 2048500 ∧ 2048576 ≤ base r + f.val ∧ base r + f.val < 2097064 ∧
    base r + 8 ≤ 2097064 ∧ (base r + 8 = 2097064 ↔ r = 2048490) := by
  obtain ⟨i, hi, rfl⟩ := (records r).mp valid
  exact ⟨((Imports.index_capacity i f).2 ((Imports.index_capacity i f).1.mpr hi)).2,
    by unfold base; omega⟩

theorem address {r : Nat} (valid : Record r) (f : Fin 8)
    (t : Target) (a : Word) (fits : Storage.Fits .extended a) :
    let k := base r + f.val
    (Storage.address .extended t a (BitVec.ofNat 64 k)).map BitVec.toNat =
      some (a.toNat + k * 8) ∧ a.toNat + k * 8 + 7 < a.toNat + Storage.bytes .extended := by
  have := bounds valid f
  exact Storage.indexed .extended t a fits _ (by simp only [Storage.words]; omega)

theorem no_alias {r s : Nat} (hr : Record r) (hs : Record s) (f g : Fin 8) :
    base r + f.val = base s + g.val ↔ r = s ∧ f = g := by
  unfold Record at hr hs
  unfold base
  omega

structure Header where
  kind : Nat
  file : Nat
  first : Nat
  name : Nat
  nameEnd : Nat
  stop : Nat
  deriving DecidableEq

abbrev Valid (len : Nat) (h : Header) : Prop :=
  (h.kind = 1 ∨ h.kind = 2) ∧ 1985200 ≤ h.file ∧ h.file < 1993392 ∧
  (h.file - 1985200) % 8 = 0 ∧ 1 ≤ h.first ∧ h.first < h.name ∧
  h.name < h.nameEnd ∧ h.nameEnd ≤ h.stop ∧ h.stop ≤ len + 1 ∧ len ≤ 1939996

def shift (h : Header) : Header :=
  ⟨h.kind, h.file, h.first + 1023, h.name + 1023, h.nameEnd + 1023, h.stop + 1023⟩

theorem shifted_bounds {len : Nat} {h : Header} (ok : Valid len h) :
    let p := shift h
    1024 ≤ p.first ∧ p.first < p.name ∧ p.name < p.nameEnd ∧ p.nameEnd ≤ p.stop ∧
    p.stop ≤ 1941020 ∧ p.stop - p.first = h.stop - h.first ∧
    p.nameEnd - p.name = h.nameEnd - h.name := by
  unfold Valid at ok
  simp only [shift]
  omega

theorem same_declaration (h k : Header) : shift h = shift k ↔ h = k := by
  cases h; cases k; simp [shift]

/-- Either complete span can be represented in a signed source pair. -/
theorem span_pair {len : Nat} {h : Header} (ok : Valid len h) (first stop : Int)
    (span : (first = (shift h).first ∧ stop = (shift h).stop) ∨
      (first = (shift h).name ∧ stop = (shift h).nameEnd)) :
    let v := first * 2000000 + stop
    0 < v ∧ v < 2^63 ∧ v.tdiv 2000000 = first ∧ v % 2000000 = stop := by
  have := shifted_bounds ok
  have pair := decimal_pair first stop false (by omega)
  simp only [Bool.false_eq_true, ↓reduceIte] at pair
  rw [if_neg (by omega : ¬first * 2000000 + stop < 0)] at pair
  exact ⟨pair.2.2.1, pair.2.2.2.1, pair.2.2.2.2.2.2.2.2⟩

structure Ids where
  member : Nat
  owner : Nat
  deriving DecidableEq

abbrev Legal (i : Ids) : Prop :=
  345 ≤ i.member ∧ i.member < 8192 ∧ 345 ≤ i.owner ∧ i.owner < 8192

def pending : Ids := ⟨0, 0⟩

structure Row where
  info : Header
  ids : Ids
  deriving DecidableEq

def read (m : Memory) (r : Nat) : Row :=
  let get := fun j => (m (base r + j)).toNat
  ⟨⟨get 0, get 1, get 2, get 3, get 4, get 5⟩, ⟨get 6, get 7⟩⟩

def field (h : Header) : Nat → Nat
  | 0 => h.kind
  | 1 => h.file
  | 2 => h.first + 1023
  | 3 => h.name + 1023
  | 4 => h.nameEnd + 1023
  | 5 => h.stop + 1023
  | _ => 0

def stage (m : Memory) (r : Nat) (h : Header) : Memory := fun k =>
  if base r ≤ k ∧ k < base r + 8 then BitVec.ofNat 64 (field h (k - base r)) else m k

private theorem field_exact (m : Memory) (r : Nat) {h : Header} {len : Nat}
    (ok : Valid len h) (j : Nat) (inside : j < 8) :
    (stage m r h (base r + j)).toNat = field h j := by
  rw [stage, if_pos (by omega), Nat.add_sub_cancel_left, BitVec.toNat_ofNat, Nat.mod_eq_of_lt]
  unfold Valid at ok
  unfold field
  split <;> omega

theorem staged (m : Memory) (r : Nat) {h : Header} {len : Nat} (ok : Valid len h) :
    read (stage m r h) r = ⟨shift h, pending⟩ := by
  simp only [read, field_exact m r ok 0 (by decide), field_exact m r ok 1 (by decide),
    field_exact m r ok 2 (by decide), field_exact m r ok 3 (by decide),
    field_exact m r ok 4 (by decide), field_exact m r ok 5 (by decide),
    field_exact m r ok 6 (by decide), field_exact m r ok 7 (by decide)]
  rfl

private theorem same_row {m n : Memory} (r : Nat)
    (agree : ∀ j : Nat, j < 8 → m (base r + j) = n (base r + j)) :
    read m r = read n r := by
  simp only [read, agree 0 (by decide), agree 1 (by decide), agree 2 (by decide),
    agree 3 (by decide), agree 4 (by decide), agree 5 (by decide),
    agree 6 (by decide), agree 7 (by decide)]

theorem outside_stage (m : Memory) (r k : Nat) (h : Header)
    (away : k < base r ∨ base r + 8 ≤ k) : stage m r h k = m k := by
  rw [stage, if_neg (by omega)]

theorem stage_other (m : Memory) {r s : Nat} (h : Header)
    (hr : Record r) (hs : Record s) (ne : r ≠ s) :
    read (stage m r h) s = read m s := by
  apply same_row
  intro j hj
  apply outside_stage
  unfold Record at hr hs
  unfold base
  omega

def executable (m : Memory) (len : Nat) (ops : List Instruction) :=
  emit (beginProject m len) 400000 ops

theorem retained_row (m : Memory) (r len : Nat) (ops : List Instruction)
    (limit : len ≤ 1939996) : read (executable m len ops) r = read m r := by
  apply same_row
  intro j _
  exact retained m len _ ops limit (by unfold base; omega)

/-- Specification of a typed observation associated with a particular
structural declaration. The implementation uses a directory and a signature
check rather than reconstructing this header from the executable parser. -/
def lookup (m : Memory) (len r : Nat) (h : Header) : Option Ids :=
  let row := read m r
  if Record r ∧ Valid len h ∧ row.info = shift h ∧ Legal row.ids
  then some row.ids else none

theorem lookup_exact (m : Memory) (len r : Nat) (h : Header) (i : Ids) :
    lookup m len r h = some i ↔
    Record r ∧ Valid len h ∧ Legal i ∧ read m r = ⟨shift h, i⟩ := by
  constructor
  · intro hit
    simp only [lookup] at hit
    split at hit
    · rename_i ok
      obtain ⟨record, valid, eq, legal⟩ := ok
      rw [← Option.some.inj hit]
      exact ⟨record, valid, legal, by rw [← eq]⟩
    · contradiction
  · rintro ⟨record, valid, legal, eq⟩
    simp [lookup, eq, record, valid, legal]

theorem incomplete {m : Memory} {r : Nat} (len : Nat) (h : Header)
    (gap : (read m r).ids.member = 0 ∨ (read m r).ids.owner = 0) :
    lookup m len r h = none := by
  have deny : ¬Legal (read m r).ids := by unfold Legal; omega
  simp [lookup, deny]

/-- Replacing the member and the owner leaves the six structural fields
intact. The comparison with a pending row is the write-once check. -/
def put (m : Memory) (r : Nat) (i : Ids) :=
  written (written m (base r + 6) (BitVec.ofNat 64 i.member))
    (base r + 7) (BitVec.ofNat 64 i.owner)

def publish (m : Memory) (len r : Nat) (h : Header) (i : Ids) : Option Memory :=
  if Record r ∧ Valid len h ∧ Legal i ∧ read m r = ⟨shift h, pending⟩
  then some (put m r i) else none

theorem published {m n : Memory} {len r : Nat} {h : Header} {i : Ids} :
    publish m len r h i = some n ↔
    (Record r ∧ Valid len h ∧ Legal i ∧ read m r = ⟨shift h, pending⟩) ∧ n = put m r i := by
  unfold publish
  split
  · rename_i ok
    exact ⟨fun e => ⟨ok, (Option.some.inj e).symm⟩, fun e => congrArg some e.2.symm⟩
  · rename_i bad
    simp [bad]

theorem put_exact (m : Memory) (r : Nat) {i : Ids} (ok : Legal i) :
    read (put m r i) r = ⟨(read m r).info, i⟩ := by
  unfold Legal at ok
  have prior (j : Nat) (lt : j < 6) : put m r i (base r + j) = m (base r + j) := by
    rw [put, written, if_neg (by omega), written, if_neg (by omega)]
  have left : (put m r i (base r + 6)).toNat = i.member := by
    rw [put, written, if_neg (by omega), written, if_pos rfl, BitVec.toNat_ofNat,
      Nat.mod_eq_of_lt (by omega)]
  have right : (put m r i (base r + 7)).toNat = i.owner := by
    rw [put, written, if_pos rfl, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  simp only [read, prior 0 (by decide), prior 1 (by decide), prior 2 (by decide),
    prior 3 (by decide), prior 4 (by decide), prior 5 (by decide), left, right]

theorem put_other (m : Memory) {r s : Nat} (i : Ids)
    (hr : Record r) (hs : Record s) (ne : r ≠ s) :
    read (put m r i) s = read m s := by
  apply same_row
  intro j hj
  have diff (g : Fin 8) : base s + j ≠ base r + g.val :=
    fun e => ne (((no_alias hs hr ⟨j, hj⟩ g).mp e).1.symm)
  rw [put, written, if_neg (show base s + j ≠ base r + 7 from diff 7), written,
    if_neg (show base s + j ≠ base r + 6 from diff 6)]

theorem handoff {m n : Memory} {len r : Nat} {h : Header} {i : Ids}
    (success : publish m len r h i = some n) :
    lookup m len r h = none ∧ lookup n len r h = some i ∧
    ∀ (other : Header) (j : Ids), publish n len r other j = none := by
  obtain ⟨⟨hr, valid, ok, before⟩, rfl⟩ := published.mp success
  have after : read (put m r i) r = ⟨shift h, i⟩ := by rw [put_exact _ _ ok, before]
  refine ⟨incomplete len h (Or.inl (by rw [before]; rfl)),
    (lookup_exact ..).mpr ⟨hr, valid, ok, after⟩, ?_⟩
  intro other j
  have used : i ≠ pending := by
    intro eq
    rw [eq] at ok
    exact (by decide : ¬Legal pending) ok
  simp [publish, after, used]

/-- Each successful write consumes the agreement of the resolved member
and owner with this particular physical record, file and source span. -/
abbrev Resolved := Nat → Header → Ids → Prop

inductive History (initial : Memory) (len : Nat) (resolved : Resolved) : Memory → Prop where
  | start : History initial len resolved initial
  | next {m n : Memory} {r : Nat} {h : Header} {i : Ids} :
      History initial len resolved m → resolved r h i →
      publish m len r h i = some n → History initial len resolved n

/-- Soundness for arbitrary publication orders. Only the queried record
has to have been staged in the first pass. Even a second, differently
resolved declaration cannot make this row appear under its own name. -/
theorem justified {initial m : Memory} {len r : Nat} {h : Header}
    {i : Ids} {resolved : Resolved} (history : History initial len resolved m)
    (fresh : (read initial r).ids = pending) (hit : lookup m len r h = some i) :
    resolved r h i := by
  induction history with
  | start =>
    rw [incomplete _ _ (Or.inl (by rw [fresh]; rfl))] at hit
    contradiction
  | @next u v s k j _ belongs commit ih =>
    obtain ⟨⟨hs, _, legal, old⟩, rfl⟩ := published.mp commit
    obtain ⟨hr, _, _, got⟩ := (lookup_exact ..).mp hit
    by_cases eq : s = r
    · subst s
      rw [put_exact u r legal, old] at got
      simp only [Row.mk.injEq, same_declaration] at got
      rw [← got.1, ← got.2]
      exact belongs
    · apply ih
      simpa only [lookup, put_other u j hs hr eq] using hit

theorem history_keeps_work {initial m : Memory} {len : Nat} {resolved : Resolved}
    (history : History initial len resolved m) (k : Nat) (lo : k < 2048576) :
    m k = initial k := by
  induction history with
  | start => rfl
  | @next u v s _ j _ _ commit ih =>
    obtain ⟨_, rfl⟩ := published.mp commit
    rw [put, written, if_neg (by unfold base; omega), written, if_neg (by unfold base; omega), ih]

/-- The six fields are stable even during arbitrary publications elsewhere. -/
theorem history_header {initial m : Memory} {len r : Nat} {resolved : Resolved}
    (history : History initial len resolved m) (valid : Record r) :
    (read m r).info = (read initial r).info := by
  induction history with
  | start => rfl
  | @next u v s _ j _ _ commit ih =>
    obtain ⟨⟨hs, _, legal, _⟩, rfl⟩ := published.mp commit
    by_cases eq : s = r
    · subst s
      rw [put_exact u r legal, ih]
    · rw [put_other u j hs valid eq, ih]

/-- Precise guard on the fields used by mappedSlot and declarePicture,
for a valid, selected directory entry. The end cursor comes from the
first pass. It is not part of the second parser's input to this test. -/
def matchesSite (row : Row) (file start name stop : Nat) : Prop :=
  row.info.file = file ∧ row.info.first = start ∧ row.info.name = name ∧
  row.info.nameEnd = stop ∧ row.ids = pending

theorem site_check {m : Memory} {len r : Nat} {h : Header} {i : Ids}
    (valid : Record r) (ok : Valid len h) (legal : Legal i)
    (row : (read m r).info = shift h) (file start name stop : Nat) :
    matchesSite (read m r) file start name stop ↔
      file = h.file ∧ start = h.first + 1023 ∧ name = h.name + 1023 ∧
      stop = h.nameEnd + 1023 ∧ publish m len r h i = some (put m r i) := by
  rw [published]
  have same : read m r = ⟨shift h, pending⟩ ↔ (read m r).ids = pending := by
    rw [← row]
    cases read m r
    simp
  rw [same, and_iff_right legal, and_iff_right ok, and_iff_right valid,
    and_iff_left (show put m r i = put m r i from rfl)]
  simp only [matchesSite, row, shift]
  simp only [eq_comm (a := file), eq_comm (a := start), eq_comm (a := name), eq_comm (a := stop)]

/-- Name bytes after packing, emitting and publishing.
Here m is the structural snapshot with the projection already installed.
Staging did not change the source by outside_stage. -/
theorem name_preserved {m out : Memory} {len : Nat} {h : Header} {resolved : Resolved}
    (ok : Valid len h) (ops : List Instruction)
    (history : History (executable m len ops) len resolved out) :
    let n := (shift h).nameEnd - (shift h).name
    List.ofFn (fun j : Fin n => Packed.sourceByte out ((shift h).name + j.val)) =
    List.ofFn (fun j : Fin n => some (Tokens.bytes m (h.name + j.val)).toNat) := by
  intro n
  have lim : len ≤ 1939996 := by unfold Valid at ok; omega
  have range : 1 ≤ h.name ∧ h.name + n ≤ len + 1 := by
    unfold Valid at ok
    simp only [n, shift]
    omega
  rw [← spelling m len h.name n lim range]
  apply congrArg List.ofFn
  funext j
  let p := h.name + 1023 + j.val
  have bound : 1024 ≤ p ∧ p ≤ 1941021 := by unfold p; omega
  have same : Packed.sourceByte out p = Packed.sourceByte (executable m len ops) p := by
    obtain ⟨_, hi, _⟩ := Packed.access_bounds p bound
    simp only [Packed.sourceByte, if_neg (show ¬p < 1024 by omega),
      history_keeps_work history (sourceCell p) (by omega)]
  exact same.trans ((packed_during_emit _ _ p ops (by decide : 400000 ≤ 400000)
    bound.2).trans (ready m len p lim bound).2.2)

def key (p : Header) := p.name * 2000000 + p.nameEnd

theorem key_exact {len : Nat} {h k : Header} (a : Valid len h) (b : Valid len k) :
    key (shift h) = key (shift k) ↔ h.name = k.name ∧ h.nameEnd = k.nameEnd := by
  unfold Valid at a b
  simp only [key, shift]
  omega

/-- The signature fields checked by auditMapped for the member stored at
row + 6. The slot backlink is one-based. The argument sig is the actual
member's signature read by the caller. -/
structure Signature where
  kind : Int
  owner : Nat
  slot : Nat
  file : Nat
  namePair : Nat

abbrev Audited (row : Row) (sig : Signature) (owner : Nat) (slot : Fin 62) :=
  345 ≤ row.ids.member ∧ row.ids.member < 8192 ∧ row.ids.owner = owner ∧
  sig.kind = -4 ∧ sig.owner = owner ∧ sig.slot = slot.val + 1 ∧
  sig.file = row.info.file ∧ sig.namePair = key row.info

/-- A signature accepted on a staged entry must identify a verified
publication for that same record. Includes arbitrary intervening writes to
other projected rows and arbitrary executable instruction emission. -/
theorem audited_identity {m out : Memory} {len r owner : Nat} {h : Header}
    {resolved : Resolved} (valid : Record r) (ok : Valid len h)
    (initial : read m r = ⟨shift h, pending⟩) (ops : List Instruction)
    (history : History (executable m len ops) len resolved out)
    (scope : 345 ≤ owner ∧ owner < 8192) {sig : Signature} {slot : Fin 62}
    (audit : Audited (read out r) sig owner slot) :
    resolved r h (read out r).ids ∧ sig.owner = (read out r).ids.owner ∧
    sig.file = h.file ∧ sig.namePair = key (shift h) ∧ sig.slot = slot.val + 1 := by
  have kept := retained_row m r len ops (by unfold Valid at ok; omega)
  rw [initial] at kept
  have info : (read out r).info = shift h := by rw [history_header history valid, kept]
  obtain ⟨lo, hi, ty, _, parent, back, file, pair⟩ := audit
  have legal : Legal (read out r).ids := ⟨lo, hi, ty.symm ▸ scope⟩
  refine ⟨justified history (by rw [kept]) ((lookup_exact ..).mpr
    ⟨valid, ok, legal, by rw [← info]⟩), parent.trans ty.symm, ?_, ?_, back⟩
  · rw [file, info]; rfl
  · rw [pair, info]

/-- The physical free cursor, unlike a record address, may be the
exclusive end of the structural index. -/
abbrev Cursor (free : Nat) : Prop :=
  2000010 ≤ free ∧ free ≤ 2048500 ∧ (free - 2000010) % 8 = 0

theorem table_end {r free : Nat} (record : Record r) (cursor : Cursor free)
    (used : r + 8 ≤ free) :
    base r + 8 ≤ base free ∧ base free ≤ 2097064 ∧
    (2097088 - base free) * 7 ≤ 339584 ∧ 168 ≤ (2097088 - base free) * 7 := by
  unfold Cursor at cursor
  unfold Record at record
  unfold base
  omega

/-- One byte at a time. The exact capacity check separates the complete
projection, the packed ASCII buffer and the following 62-word directory. -/
theorem buffer_cell {free : Nat} (cursor : Cursor free) (p : Nat) (slot : Fin 62) :
    let cell := base free + p / 7
    (cell < 2097088 ↔ p < (2097088 - base free) * 7) ∧
    (cell < 2097088 → base free ≤ cell ∧ cell < 2097088 + slot.val ∧
      2097088 + slot.val < 2097150 ∧ 2097150 ≤ Storage.words .extended) := by
  unfold Cursor at cursor
  simp only [base, Storage.words]
  omega

def entry (r first stop : Nat) :=
  (base r - 2048576) * 1000000000000 + first * 1000000 + stop

/-- savePicture and renderPicture agree, including an empty byte span.
A decoded offset satisfies the alignment and extent checks in pictureRow. -/
theorem directory {r free first stop : Nat} (record : Record r) (cursor : Cursor free)
    (used : r + 8 ≤ free) (span : first ≤ stop ∧ stop ≤ (2097088 - base free) * 7) :
    let v := entry r first stop
    let offset := v / 1000000000000
    v < 2^63 ∧ offset % 8 = 0 ∧ 2048576 + offset = base r ∧
    2048576 + offset + 8 ≤ base free ∧ v / 1000000 % 1000000 = first ∧
    v % 1000000 = stop := by
  have := table_end record cursor used
  have align : (base r - 2048576) % 8 = 0 := by
    unfold Record at record
    unfold base
    omega
  have low : 2048576 ≤ base r := by unfold base; omega
  simp only [entry]
  omega

end Axiom.Native.DeclarationMap
