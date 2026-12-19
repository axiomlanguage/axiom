import Axiom.NativeArguments

/-!
# Opaque constants in compiler/tagged.ax

Assume correctly scanned literals with validated bodies, immutable source
bytes and a shared ID counter that never goes backwards. The list follows
cell 96 and descriptor links newest first. Literal bytes in this model
stand for the two source slices. Only the ID is passed as a 64-bit word.
Parsing, validation, machine code and the rest of the type system are
outside the model.
-/

namespace Axiom.Native.Tagged

abbrev Key := Bytes × Bytes
def json : Bytes := [106, 115, 111, 110]

structure Literal where
  tag : Bytes
  body : Bytes
  start : Nat
  mark : BitVec 8
  width : Nat
  delimiter : width = 1 ∨ width = 3
  valid : 1024 ≤ start ∧ (tag.length = 0 → width = 1) ∧ start + tag.length + 2*width + body.length ≤ 1941020

def Literal.quote (l : Literal) := l.start + l.tag.length
def Literal.first (l : Literal) := l.quote + l.width
def Literal.stop (l : Literal) := l.first + l.body.length
def Literal.key (l : Literal) : Key := (l.tag, l.body)
def Literal.kind (l : Literal) : Nat := if l.tag = json then 362 else 363

theorem positions (l : Literal) :
    1024 ≤ l.start ∧ l.start ≤ l.quote ∧ l.quote < l.first ∧ l.first ≤ l.stop ∧
    l.stop + l.width ≤ 1941020 ∧ l.quote + 2 ≤ 1941021 ∧
    l.quote - l.start = l.tag.length ∧ l.stop - l.first = l.body.length := by
  have := l.delimiter
  have := l.valid
  unfold Literal.stop Literal.first Literal.quote
  omega

/-- Both quote runs are discarded, without interpreting escapes. -/
theorem raw_key (l : Literal) :
    let marks := List.replicate l.width l.mark
    let token := (l.tag ++ marks) ++ (l.body ++ marks)
    (token.take (l.quote - l.start),
      (token.drop (l.first - l.start)).take (l.stop - l.first)) = l.key := by
  intro marks token
  have take (xs ys : Bytes) : (xs ++ ys).take xs.length = xs := by
    induction xs <;> simp [*]
  have drop (xs ys : Bytes) : (xs ++ ys).drop xs.length = ys := by
    induction xs <;> simp [*]
  have cut : l.first - l.start = (l.tag ++ marks).length := by
    simp [Literal.first, Literal.quote, marks]
    omega
  unfold token
  rw [cut, drop, (positions l).2.2.2.2.2.2.1, (positions l).2.2.2.2.2.2.2,
    take, List.append_assoc, take]
  rfl

structure Entry where
  id : Nat
  literal : Literal
  link : Nat

def Entry.word (e : Entry) : Word := BitVec.ofNat 64 e.id

def Entry.descriptor (e : Entry) : List Int :=
  [-12, e.literal.start, e.literal.quote, e.literal.first, e.literal.stop, e.link, e.literal.kind]

def head : List Entry → Nat
  | [] => 0
  | e :: _ => e.id

def lookup (key : Key) : List Entry → Option Entry
  | [] => none
  | e :: rest => if key = e.literal.key then some e else lookup key rest

inductive Chain : Nat → List Entry → Prop where
  | nil : Chain high []
  | cons {e : Entry} (allocated : 364 ≤ e.id ∧ e.id ≤ high)
      (older : Chain (e.id - 1) rest) (linked : e.link = head rest)
      (fresh : lookup e.literal.key rest = none) : Chain high (e :: rest)

variable {high : Nat} {entries : List Entry} {e f : Entry}

private theorem head_bound (valid : Chain high entries) :
    head entries ≤ high ∧ (head entries = 0 ∨ 364 ≤ head entries) := by
  cases valid with
  | nil => exact ⟨Nat.zero_le _, Or.inl rfl⟩
  | cons bound _ _ _ => exact ⟨bound.2, Or.inr bound.1⟩

theorem entry_bounds (valid : Chain high entries) (member : e ∈ entries) :
    364 ≤ e.id ∧ e.id ≤ high ∧ e.link < e.id ∧
    (e.link = 0 ∨ 364 ≤ e.link) := by
  induction valid with
  | nil => cases member
  | cons allocated older linked _ ih =>
    rcases List.mem_cons.mp member with rfl | old
    · rw [linked]
      have := head_bound older
      omega
    · have := ih old
      omega

theorem registered (valid : Chain high entries) (member : e ∈ entries) :
    lookup e.literal.key entries = some e := by
  induction valid with
  | nil => cases member
  | cons allocated older linked fresh ih =>
    rcases List.mem_cons.mp member with rfl | old
    · rw [lookup, if_pos rfl]
    · have found := ih old
      rw [lookup]
      split
      · next eq => rw [eq, fresh] at found; contradiction
      · exact found

private theorem distinct (valid : Chain high entries) (a : e ∈ entries) (b : f ∈ entries)
    (same : e.id = f.id) : e = f := by
  induction valid with
  | nil => cases a
  | cons bound older _ _ ih =>
    rcases List.mem_cons.mp a with rfl | left <;> rcases List.mem_cons.mp b with rfl | right
    · rfl
    · have := entry_bounds older right; omega
    · have := entry_bounds older left; omega
    · exact ih left right

theorem equality (valid : Chain high entries) (limit : high < 8192)
    (a : e ∈ entries) (b : f ∈ entries) :
    e.word = f.word ↔ e.literal.tag = f.literal.tag ∧ e.literal.body = f.literal.body := by
  have := entry_bounds valid a
  have := entry_bounds valid b
  rw [Entry.word, Entry.word, ← BitVec.toNat_inj, BitVec.toNat_ofNat, BitVec.toNat_ofNat,
    Nat.mod_eq_of_lt (show e.id < 2^64 by omega), Nat.mod_eq_of_lt (show f.id < 2^64 by omega)]
  constructor
  · intro same; rw [distinct valid a b same]; exact ⟨rfl, rfl⟩
  · rintro ⟨tag, body⟩
    have key : e.literal.key = f.literal.key := Prod.ext tag body
    have found := registered valid a
    rw [key, registered valid b] at found
    exact congrArg Entry.id (Option.some.inj found).symm

def base (id : Nat) := 250000 + 12 * id

theorem layout (valid : Chain high entries) (limit : high < 8192)
    (member : e ∈ entries) (i : Fin 7) :
    e.descriptor.length = 7 ∧ 96 < base e.id ∧
    base e.id + i.val < 348304 ∧ base e.id + 11 < 348304 ∧
    (∀ other, other < e.id → base other + 11 < base e.id) := by
  have := entry_bounds valid member
  refine ⟨rfl, ?_, ?_, ?_, ?_⟩
  all_goals unfold base; intros; omega

structure Table where
  high : Nat
  entries : List Entry

def Valid (t : Table) :=
  363 ≤ t.high ∧ t.high < 8192 ∧ Chain t.high t.entries

def intern (t : Table) (l : Literal) : Option (Entry × Table) :=
  match lookup l.key t.entries with
  | some old => some (old, t)
  | none =>
    let id := t.high + 1
    if id ≥ 8192 then none else
      let item := Entry.mk id l (head t.entries)
      some (item, ⟨id, item :: t.entries⟩)

theorem initial : Valid ⟨363, []⟩ := ⟨by decide, by decide, .nil⟩

private theorem raised (chain : Chain high entries) (later : Nat)
    (order : high ≤ later) : Chain later entries := by
  cases chain with
  | nil => exact .nil
  | cons bound older link fresh => exact .cons (by omega) older link fresh

/-- Other identifiers may use intermediate numbers. -/
theorem advance (t : Table) (valid : Valid t) (later : Nat)
    (order : t.high ≤ later) (room : later < 8192) : Valid ⟨later, t.entries⟩ := by
  exact ⟨Nat.le_trans valid.1 order, room, raised valid.2.2 later order⟩

theorem reuse {t : Table} (valid : Valid t) (member : e ∈ t.entries)
    (l : Literal) (same : l.key = e.literal.key) :
    intern t l = some (e, t) := by rw [intern, same, registered valid.2.2 member]

theorem exhausted (t : Table) (valid : Valid t) (l : Literal) :
    intern t l = none ↔ lookup l.key t.entries = none ∧ t.high = 8191 := by
  have := valid.2.1
  cases h : lookup l.key t.entries <;> simp [intern, h] <;> omega

theorem allocation (t : Table) (valid : Valid t) (l : Literal)
    (missing : lookup l.key t.entries = none) (room : t.high < 8191) :
    ∃ item next, intern t l = some (item, next) ∧ Valid next ∧
      item.id = t.high + 1 ∧ item.link = head t.entries ∧ item.literal = l ∧
      head next.entries = item.id ∧ ∀ prior ∈ t.entries,
        prior ∈ next.entries ∧ prior.id < item.id ∧
        lookup prior.literal.key next.entries = some prior := by
  let item : Entry := ⟨t.high + 1, l, head t.entries⟩
  let next : Table := ⟨item.id, item :: t.entries⟩
  have low := valid.1
  have chain : Chain next.high next.entries :=
    .cons ⟨by simp [item]; omega, Nat.le_refl _⟩ valid.2.2 rfl missing
  refine ⟨item, next, ?_, ⟨?_, ?_, chain⟩, rfl, rfl, rfl, rfl, ?_⟩
  · simp [intern, missing, show ¬t.high + 1 ≥ 8192 by omega, item, next]
  · simp only [next, item]; omega
  · simp only [next, item]; omega
  · intro prior member
    have older := entry_bounds valid.2.2 member
    have kept : prior ∈ next.entries := List.mem_cons_of_mem _ member
    exact ⟨kept, by simp only [item]; omega, registered chain kept⟩

def pass (required : Nat) (e : Entry) : Option Word :=
  if required = 0 ∨ required = 363 ∨ required = e.literal.kind then some e.word else none

theorem widening (e : Entry) :
    pass 0 e = some e.word ∧ pass 363 e = some e.word ∧
    (pass 362 e = some e.word ↔ e.literal.tag = json) := by
  by_cases yes : e.literal.tag = json <;> simp [pass, Literal.kind, yes]

end Axiom.Native.Tagged
