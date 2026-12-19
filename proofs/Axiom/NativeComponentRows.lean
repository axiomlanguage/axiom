import Axiom.NativeDeclarationMap
import Axiom.NativeRenderWords

/-!
# Component storage in the typed renderer

The projection holds a file and a position for a child hint. Only a
checked picture can publish an image identity. A separate arena holds
dictionary entries, templates, mapping nodes and instruction pairs. After
verification, the renderer reuses instruction storage for output, then
nodes growing up from 940000 and decoded bytes descending from 1551999.

Assume an extended store, a checked program, valid cursor initialization,
correct previous sibling pointers and no other writes into live spans.
This models the allocator operations, not parsing or selection of a
component or a destination.
-/

namespace Axiom.Native.ComponentRows

section Hints
open DeclarationMap

/-- A child instance hint is keyed solely by its file and statement
start. Keep the five untouched slots arbitrary, including stale IDs. -/
def hintField (file first j : Nat) :=
  if j = 0 then 3 else if j = 1 then file else first + 1023

def markChildren (m : Memory) (r file first : Nat) : Memory := fun k =>
  if base r ≤ k ∧ k < base r + 3 then BitVec.ofNat 64 (hintField file first (k - base r))
  else m k

def ownsChildren (m : Memory) (r file packedStart : Nat) : Prop :=
  let row := (read m r).info
  row.kind = 3 ∧ row.file = file ∧ row.first = packedStart

theorem child_hint (m : Memory) (r file first : Nat) (owner : file < 1993392)
    (position : first < 1939997) :
    let out := markChildren m r file first
    ownsChildren out r file (first + 1023) ∧
    ∀ k, k < base r ∨ base r + 3 ≤ k → out k = m k := by
  intro out
  constructor
  · have atSlot (j : Nat) (lt : j < 3) :
        (out (base r + j)).toNat = hintField file first j := by
      dsimp only [out]
      rw [markChildren, if_pos (by omega), Nat.add_sub_cancel_left,
        BitVec.toNat_ofNat, Nat.mod_eq_of_lt]
      unfold hintField
      split
      · decide
      · split <;> omega
    simp only [ownsChildren, DeclarationMap.read, atSlot 0 (by decide),
      atSlot 1 (by decide), atSlot 2 (by decide)]
    exact ⟨rfl, rfl, rfl⟩
  · intro k away
    dsimp only [out]
    rw [markChildren, if_neg (by omega)]

/-- A hint cannot satisfy pictureRow's kind guard. It cannot publish
or yield a typed image, even if both old identity cells are in range. -/
theorem hint_not_picture {m : Memory} {r file start : Nat} (len : Nat) (h : Header) (i : Ids)
    (hint : ownsChildren m r file start) :
    ((read m r).info.kind ≠ 1 ∧ (read m r).info.kind ≠ 2) ∧
    publish m len r h i = none ∧ lookup m len r h = none := by
  have kind : (read m r).info.kind = 3 := hint.1
  have ne (ok : Valid len h) : (read m r).info ≠ shift h := by
    intro same
    rw [same] at kind
    unfold Valid at ok
    simp only [shift] at kind
    omega
  refine ⟨by omega, ?_, ?_⟩
  · unfold publish
    split
    · rename_i yes
      exact False.elim (ne yes.2.1 (congrArg Row.info yes.2.2.2))
    · rfl
  · simp only [lookup]
    split
    · rename_i yes
      exact False.elim (ne yes.2.1 yes.2.2.1)
    · rfl

end Hints

open RenderWords

def low (m : Memory) := (m 77).toNat
def used (m : Memory) := (m 208).toNat
def cell (p : Nat) := 1551999 - p
def data (m : Memory) (p : Nat) := (m (cell p)).toNat

abbrev Byte (n : Nat) : Prop := 1 ≤ n ∧ n ≤ 255
abbrev Gap (m : Memory) : Prop := 940000 ≤ low m ∧ low m + used m ≤ 1552000
abbrev Safe (m : Memory) : Prop := Gap m ∧ ∀ p, p < used m → Byte (data m p)

def beginRows (m : Memory) := written (written m 77 940000#64) 208 0#64

theorem initial (m : Memory) : Safe (beginRows m) := by
  have count : used (beginRows m) = 0 := by simp [beginRows, used, written]
  have free : low (beginRows m) = 940000 := by simp [beginRows, low, written]
  simp [Safe, Gap, count, free]

def dataByte (m : Memory) (c : Nat) : Option Memory :=
  let pos := cell (used m)
  if low m ≤ pos ∧ 940000 ≤ pos ∧ Byte c then
    some (written (written m pos (BitVec.ofNat 64 c)) 208 (BitVec.ofNat 64 (used m + 1)))
  else none

theorem node_room (m : Memory) (prev : Nat) (ok : Gap m) :
    (partNode m prev).isSome = true ↔ low m + used m + 5 ≤ 1552000 := by
  unfold Gap low used at *
  unfold partNode
  dsimp only
  split <;> simp <;> omega

theorem byte_room (m : Memory) (c : Nat) (ok : Gap m) :
    (dataByte m c).isSome = true ↔ low m + used m < 1552000 ∧ Byte c := by
  unfold Gap at ok
  unfold dataByte
  dsimp only [cell]
  split <;> simp <;> omega

/-- One exact-size allocation is still permitted. With byte data present
the maximum node count decreases by the ceiling of its size / 5. -/
theorem capacity (nodes bytes : Nat) :
    940000 + 5 * nodes + bytes ≤ 1552000 ↔ nodes + (bytes + 4) / 5 ≤ 122400 := by omega

structure Preserves (m n : Memory) : Prop where
  safe : Safe n
  rows : low m ≤ low n
  more : used m ≤ used n
  same : ∀ p, p < used m → data n p = data m p

theorem location {m : Memory} {p : Nat} (ok : Gap m) (inside : p < used m) :
    low m ≤ cell p ∧ 940000 ≤ cell p ∧ cell p < 1552000 ∧ cell p + p = 1551999 := by
  unfold Gap at ok
  unfold cell
  omega

theorem appended {m n : Memory} {c : Nat} (ok : Gap m) (wrote : dataByte m c = some n) :
    Byte c ∧ low n = low m ∧ used n = used m + 1 ∧ data n (used m) = c ∧
    low m ≤ cell (used m) ∧ 940000 ≤ cell (used m) ∧ cell (used m) < 1552000 ∧
    ∀ k, k ≠ 208 → k ≠ cell (used m) → n k = m k := by
  unfold Gap at ok
  unfold dataByte at wrote
  dsimp only at wrote
  split at wrote
  · rename_i fits
    obtain ⟨gap, lo, byte⟩ := fits
    unfold Byte at byte
    have hi : cell (used m) < 1552000 := by unfold cell; omega
    cases Option.some.inj wrote
    refine ⟨byte, ?_, ?_, ?_, gap, lo, hi, ?_⟩
    · unfold low
      rw [written, if_neg (by decide), written, if_neg (by omega)]
    · rw [used, written, if_pos rfl, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    · rw [data, written, if_neg (by omega), written, if_pos rfl, BitVec.toNat_ofNat,
        Nat.mod_eq_of_lt (by omega)]
    · intro k cursor fresh
      rw [written, if_neg cursor, written, if_neg fresh]
  · contradiction

theorem data_safe {m n : Memory} {c : Nat} (ok : Safe m) (wrote : dataByte m c = some n) :
    Preserves m n := by
  obtain ⟨byte, lo, count, saved, room, _, _, old⟩ := appended ok.1 wrote
  have gap := ok.1
  unfold Gap at gap
  unfold cell at room
  have same (p : Nat) (prior : p < used m) : data n p = data m p := by
    have := location ok.1 prior
    rw [data, old _ (by omega) (by unfold cell; omega)]
    rfl
  refine ⟨⟨by unfold Gap; omega, ?_⟩, by omega, by omega, same⟩
  intro p inside
  by_cases fresh : p = used m
  · rw [fresh, saved]
    exact byte
  · rw [same _ (by omega)]
    exact ok.2 p (by omega)

theorem node_safe {m n : Memory} {row prev : Nat} (ok : Safe m)
    (made : partNode m prev = some (row, n))
    (previous : prev = 0 ∨ (940000 ≤ prev ∧ prev + 5 ≤ row)) :
    Preserves m n ∧ used n = used m ∧ low n = low m + 5 := by
  obtain ⟨eq, start, _, _⟩ := node_bounds made
  have gap := node_gap made
  obtain ⟨advance, _, _, _, frame⟩ := node_init made previous
  have count : used n = used m := by
    unfold used
    rw [frame _ (by decide) (by omega) (by omega) (by omega)]
  have lo : low n = low m + 5 := by unfold low; omega
  have fits : Gap n := by rw [Gap, count]; unfold low used; omega
  have same (p : Nat) (prior : p < used m) : data n p = data m p := by
    have whereAt := location fits (show p < used n by omega)
    unfold low at whereAt
    rw [data, frame _ (by omega) (by omega) (by omega) (by omega)]
    rfl
  refine ⟨⟨⟨fits, ?_⟩, by omega, by omega, same⟩, count, lo⟩
  intro p bound
  rw [same _ (by omega)]
  exact ok.2 _ (by omega)

theorem last_byte {m : Memory} {c : Nat} (ok : Safe m) (valid : Byte c)
    (one : low m + used m + 1 = 1552000) (prev : Nat) :
    partNode m prev = none ∧ ∃ n, dataByte m c = some n ∧
      low n + used n = 1552000 ∧ data n (used m) = c ∧
      partNode n prev = none ∧ ∀ x, dataByte n x = none := by
  have fits := (byte_room m c ok.1).mpr ⟨by omega, valid⟩
  obtain ⟨n, wrote⟩ := Option.isSome_iff_exists.mp fits
  obtain ⟨_, lo, more, exactByte, _⟩ := appended ok.1 wrote
  have full : low n + used n = 1552000 := by omega
  have gap := (data_safe ok wrote).safe.1
  refine ⟨?_, n, wrote, full, exactByte, ?_, ?_⟩
  · exact Option.not_isSome_iff_eq_none.mp (fun h => by have := (node_room m prev ok.1).mp h; omega)
  · exact Option.not_isSome_iff_eq_none.mp (fun h => by have := (node_room n prev gap).mp h; omega)
  · intro x
    exact Option.not_isSome_iff_eq_none.mp (fun h => by have := (byte_room n x gap).mp h; omega)

theorem Preserves.trans {a b c : Memory} (x : Preserves a b) (y : Preserves b c) :
    Preserves a c :=
  ⟨y.safe, Nat.le_trans x.rows y.rows, Nat.le_trans x.more y.more,
    fun i h => (y.same i (Nat.lt_of_lt_of_le h x.more)).trans (x.same i h)⟩

/-- Changes below the growing cursor are harmless to the byte suffix as
long as they preserve both counters. This includes filling an allocated
node, selector evaluation on its private stack and final output. -/
theorem lower_writes {m n : Memory} (ok : Safe m)
    (lo : low n = low m) (hi : used n = used m)
    (frame : ∀ k, low m ≤ k → k < 1552000 → n k = m k) : Preserves m n := by
  have same (p : Nat) (prior : p < used m) : data n p = data m p := by
    obtain ⟨left, _, right, _⟩ := location ok.1 prior
    rw [data, frame _ left right]
    rfl
  refine ⟨⟨by rw [Gap, lo, hi]; exact ok.1, ?_⟩, by omega, by omega, same⟩
  intro p lt
  rw [same p (by omega)]
  exact ok.2 p (by omega)

theorem output_safe (b : Render.Buffer) (cs : List Int) (buffer : Render.Sound b)
    (ok : Safe b.mem) : Preserves b.mem (Render.feed b cs).1.mem := by
  have frame := (Render.feed_frame b cs buffer).2.2
  have gap := ok.1
  unfold Gap at gap
  unfold Render.Sound at buffer
  apply lower_writes ok
  · rw [low, frame _ (by decide) (by omega), low]
  · rw [used, frame _ (by decide) (by omega), used]
  · exact fun k ge _ => frame k (by omega) (by omega)

inductive Run (start : Memory) : Memory → Prop where
  | empty : Run start start
  | append {m n : Memory} {c : Nat} : Run start m → dataByte m c = some n → Run start n
  | node {m n : Memory} {prev row : Nat} : Run start m →
      partNode m prev = some (row, n) →
      (prev = 0 ∨ 940000 ≤ prev ∧ prev + 5 ≤ row) → Run start n
  | fill {m : Memory} {k : Nat} {v : Word} : Run start m →
      940000 ≤ k → k < low m → Run start (written m k v)
  | emit {b : Render.Buffer} {cs : List Int} : Run start b.mem → Render.Sound b →
      Run start (Render.feed b cs).1.mem

theorem run_safe {m n : Memory} (ok : Safe m) (steps : Run m n) : Preserves m n := by
  induction steps with
  | empty => exact ⟨ok, Nat.le_refl _, Nat.le_refl _, fun _ _ => rfl⟩
  | append _ wrote ih => exact ih.trans (data_safe ih.safe wrote)
  | node _ made prev ih => exact ih.trans (node_safe ih.safe made prev).1
  | fill _ ge lt ih =>
    apply ih.trans
    apply lower_writes ih.safe
    · rw [low, written, if_neg (by omega), low]
    · rw [used, written, if_neg (by omega), used]
    · intro k bound _
      rw [written, if_neg (by omega)]
  | emit _ buffer ih => exact ih.trans (output_safe _ _ buffer ih.safe)

/-- Neither cursor, the node fills nor partial output writes can change
the packed source, retained mappings, picture table or signature data. -/
theorem run_frame {m n : Memory} (ok : Safe m) (steps : Run m n)
    (k : Nat) (away : (1024 ≤ k ∧ k < 400000) ∨ 1552000 ≤ k) : n k = m k := by
  induction steps with
  | empty => rfl
  | append path wrote ih =>
    obtain ⟨_, _, _, _, _, lo, hi, frame⟩ := appended (run_safe ok path).safe.1 wrote
    exact (frame k (by omega) (by omega)).trans ih
  | node _ made prev ih =>
    exact (node_frame made prev k (by omega)).trans ih
  | fill path ge lt ih =>
    have gap := (run_safe ok path).safe.1
    unfold Gap at gap
    rw [written, if_neg (by omega), ih]
  | @emit b cs _ buffer ih =>
    have frame := (Render.feed_frame b cs buffer).2.2
    unfold Render.Sound at buffer
    exact (frame k (by omega) (by omega)).trans ih

/-- The first possible span (an empty string before any bytes have been
written) is -1. The extra one keeps all data spans distinct from the
zero sentinel and every positive source pair. -/
def dataSpan (start stop : Nat) : Int :=
  -((start : Int) * 2000000 + stop + 1)

theorem decode_span {m : Memory} {start : Nat} (ok : Gap m) (inside : start ≤ used m) :
    let span := dataSpan start (used m)
    span < 0 ∧ -(2^63) < span ∧ -span < 2^63 ∧
    (-span - 1).tdiv 2000000 = start ∧ (-span - 1) % 2000000 = used m := by
  intro span
  unfold Gap at ok
  unfold span dataSpan
  rw [Int.tdiv_eq_ediv_of_nonneg (by omega)]
  omega

def atomStep (m : Memory) (p : Nat) : Option Nat :=
  if p < used m ∧ low m ≤ cell p then some ((p + 1) * 256 + data m p) else none

theorem span_read {m n : Memory} {start p : Nat} (ok : Safe m) (steps : Run m n)
    (inside : start ≤ p ∧ p < used m) :
    let v := (p + 1) * 256 + data m p
    low n ≤ cell p ∧ cell p < 1552000 ∧ atomStep n p = some v ∧ v < 2^63 ∧
    v / 256 = p + 1 ∧ v % 256 = data m p ∧ p + 1 ≤ used m := by
  intro v
  have keep := run_safe ok steps
  have later := Nat.lt_of_lt_of_le inside.2 keep.more
  obtain ⟨lo, _, hi, sum⟩ := location keep.safe.1 later
  have byte := ok.2 p inside.2
  unfold Byte at byte
  rw [atomStep, if_pos ⟨later, lo⟩, keep.same p inside.2]
  exact ⟨lo, hi, rfl, by unfold v; omega⟩

/-- Every nested property is a row reference above the largest
packed source span. Negative decoded spans are disjoint as well.
Only aligned, fully allocated rows fit the reader's guard. -/
def nested (i : Nat) : Nat := 4000000000000 + (940000 + 5 * i)

theorem nested_tag (i first last : Nat) (lo : first < 2000000) (hi : last < 2000000)
    (bounded : 940000 + 5 * (i + 1) ≤ 1552000) :
    first * 2000000 + last < nested i ∧
    (BitVec.ofNat 64 (nested i)).toNat = nested i ∧ nested i < 2^63 ∧
    (∀ j, nested i = nested j ↔ i = j) := by
  rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by unfold nested; omega)]
  unfold nested
  refine ⟨by omega, rfl, by omega, ?_⟩
  intro j
  omega

theorem nested_guard (m : Memory) (safe : Gap m) (tag : Nat)
    (high : 4000000000000 ≤ tag) :
    let row := tag - 4000000000000
    (940000 ≤ row ∧ row + 5 ≤ low m ∧ (row - 940000) % 5 = 0) ↔
      ∃ i, tag = nested i ∧ 940000 + 5 * (i + 1) ≤ low m ∧
        ∀ f : Fin 5, 940000 ≤ row + f.val ∧ row + f.val + used m < 1552000 := by
  intro row
  unfold Gap at safe
  constructor
  · intro ok
    refine ⟨(row - 940000) / 5, ?_, ?_, ?_⟩
    · unfold nested row at *
      omega
    · omega
    · intro f
      omega
  · rintro ⟨i, eq, bound, _⟩
    unfold nested at eq
    unfold row
    omega

/- Templates and dictionaries in project mode take three cells per
entry. The mapping nodes follow, then retained instruction pairs.
The non-project path uses the separate record allocator. -/
def cursor (triples nodes pairs : Nat) := 2032760 + 3 * triples + 8 * nodes + 2 * pairs

theorem map_capacity (t n p : Nat) :
    (cursor t n p ≤ 2048500 ↔ 3 * t + 8 * n + 2 * p ≤ 15740) ∧
    (cursor t 0 0 ≤ 2048497 ↔ cursor (t + 1) 0 0 ≤ 2048500) ∧
    (cursor t n 0 ≤ 2048492 ↔ cursor t (n + 1) 0 ≤ 2048500) ∧
    (cursor t n p ≤ 2048498 ↔ cursor t n (p + 1) ≤ 2048500) ∧
    (cursor 0 n p ≤ 2048500 ↔ 4 * n + p ≤ 7870) ∧
    cursor 0 1967 2 = 2048500 ∧ cursor 2 1966 3 = 2048500 := by unfold cursor; omega

def allocate (m : Memory) (width : Nat) (payload : Nat → Word) : Option Memory :=
  let atCell := (m 203).toNat
  if 2032760 ≤ atCell ∧ atCell + width ≤ 2048500 then
    some fun k =>
      if k = 203 then BitVec.ofNat 64 (atCell + width)
      else if atCell ≤ k ∧ k < atCell + width then payload (k - atCell) else m k
  else none

def mappingNode (m : Memory) (tag : Word) :=
  if m 90 = 0 then none else allocate m 8 (fun j => if j = 0 then tag else 0)

def keepPair (m : Memory) (op a : Word) (active : Bool) :=
  if active ∧ op ≠ 11 ∧ op ≠ 12 then allocate m 2 (fun j => if j = 0 then op else a)
  else some m

theorem allocation {m n : Memory} {width : Nat} {payload : Nat → Word}
    (ok : allocate m width payload = some n) :
    let old := (m 203).toNat
    2032760 ≤ old ∧ old + width ≤ 2048500 ∧ (n 203).toNat = old + width ∧
    (∀ j, j < width → n (old + j) = payload j) ∧
    ∀ k, k ≠ 203 → k < old ∨ old + width ≤ k → n k = m k := by
  intro old
  unfold allocate at ok
  dsimp only at ok
  split at ok
  · rename_i room
    cases Option.some.inj ok
    dsimp only [old]
    refine ⟨room.1, room.2, ?_, ?_, ?_⟩
    · rw [if_pos rfl, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    · intro j lt
      rw [if_neg (by omega), if_pos (by omega), Nat.add_sub_cancel_left]
    · intro k other away
      rw [if_neg other, if_neg (by omega)]
  · contradiction

def destinationTriple (m : Memory) (key value prev : Word) :=
  if m 90 = 0 then none else
    allocate m 3 (fun j => if j = 0 then key else if j = 1 then value else prev)

theorem triple_saved {m n : Memory} {key value prev : Word} {t : Nat}
    (start : (m 203).toNat = cursor t 0 0)
    (ok : destinationTriple m key value prev = some n) :
    let first := cursor t 0 0
    m 90 ≠ 0 ∧ (n 203).toNat = cursor (t + 1) 0 0 ∧ first + 2 < 2048500 ∧
    n first = key ∧ n (first + 1) = value ∧ n (first + 2) = prev ∧
    ∀ k, k ≠ 203 → k < first ∨ 2048500 ≤ k → n k = m k := by
  intro first
  unfold destinationTriple at ok
  split at ok
  · contradiction
  · rename_i file
    have facts := allocation ok
    dsimp only at facts
    rw [start] at facts
    obtain ⟨_, hi, next, init, kept⟩ := facts
    unfold first
    exact ⟨file, by unfold cursor at *; omega, by omega,
      init 0 (by decide), init 1 (by decide), init 2 (by decide),
      fun k ne far => kept k ne (by omega)⟩

theorem triple_disjoint {t n p i : Nat} (fits : cursor t n p ≤ 2048500)
    (valid : i < t) (f : Fin 3) :
    let addr := cursor i 0 0 + f.val
    2032759 < addr ∧ addr < cursor t 0 0 ∧ cursor t 0 0 ≤ cursor t n 0 ∧
    cursor t n 0 ≤ cursor t n p ∧ addr < 2048500 := by
  unfold cursor at *
  omega

theorem mapping_init {m n : Memory} {tag : Word} {t nodes : Nat}
    (start : (m 203).toNat = cursor t nodes 0) (ok : mappingNode m tag = some n) :
    m 90 ≠ 0 ∧ nodes < 1967 ∧ (n 203).toNat = cursor t (nodes + 1) 0 ∧
    n (cursor t nodes 0) = tag ∧
    (∀ j, 1 ≤ j → j < 8 → n (cursor t nodes 0 + j) = 0) ∧
    ∀ k, k ≠ 203 → k < cursor t nodes 0 ∨ 2048500 ≤ k → n k = m k := by
  unfold mappingNode at ok
  split at ok
  · contradiction
  · rename_i file
    have facts := allocation ok
    dsimp only at facts
    rw [start] at facts
    obtain ⟨_, hi, next, init, kept⟩ := facts
    refine ⟨file, by unfold cursor at hi; omega, by unfold cursor at *; omega,
      init 0 (by decide), ?_, fun k ne far => kept k ne (by omega)⟩
    intro j lo lt
    rw [init j lt, if_neg (by omega)]

theorem pair_saved {m n : Memory} {op a : Word} {t nodes pairs : Nat}
    (start : (m 203).toNat = cursor t nodes pairs) (body : op ≠ 11 ∧ op ≠ 12)
    (ok : keepPair m op a true = some n) :
    let first := cursor t nodes pairs
    (n 203).toNat = cursor t nodes (pairs + 1) ∧ first + 1 < 2048500 ∧
    n first = op ∧ n (first + 1) = a ∧
    ∀ k, k ≠ 203 → k < first ∨ 2048500 ≤ k → n k = m k := by
  intro first
  rw [keepPair, if_pos ⟨rfl, body⟩] at ok
  have facts := allocation ok
  dsimp only at facts
  rw [start] at facts
  obtain ⟨_, hi, next, init, kept⟩ := facts
  unfold first
  exact ⟨by unfold cursor at *; omega, by omega, init 0 (by decide), init 1 (by decide),
    fun k ne far => kept k ne (by omega)⟩

theorem map_disjoint {t nodes pairs i j : Nat} (fits : cursor t nodes pairs ≤ 2048500)
    (node : i < nodes) (pair : j < pairs) (f : Fin 8) (g : Fin 2) :
    let a := cursor t i 0 + f.val
    let b := cursor t nodes j + g.val
    2032759 < a ∧ a < cursor t nodes 0 ∧ cursor t nodes 0 ≤ b ∧
    b < cursor t nodes pairs ∧ b < 2048500 ∧ b < 2048576 := by
  unfold cursor at *
  omega

theorem skip_marker (m : Memory) (op a : Word) (active : Bool)
    (skip : active = false ∨ op = 11 ∨ op = 12) : keepPair m op a active = some m := by
  rcases skip with rfl | rfl | rfl <;> simp [keepPair]

/-- Each selector starts and ends on a pair boundary. A linear step can
reach the exclusive end. A taken jump has to name a complete pair in
this helper. The separate label cell and operand stack never overlap. -/
theorem selector_pc (first last pc dst label : Nat)
    (scope : 2032760 ≤ first ∧ first ≤ pc ∧ pc < last ∧ last ≤ 2048500)
    (even : (last - first) % 2 = 0 ∧ (pc - first) % 2 = 0)
    (jump : 1 ≤ label ∧ label ≤ 62324 ∧ first ≤ dst ∧ dst + 2 ≤ last ∧
      (dst - first) % 2 = 0) :
    pc + 1 < last ∧ pc + 2 ≤ last ∧ (pc + 2 - first) % 2 = 0 ∧
    2032760 ≤ dst ∧ dst + 1 < last ∧
    274 ≤ 2048 + 3 * label ∧ 2048 + 3 * label < 189024 := by omega

/-- Exactly the guarded stack effects for successful steps of renderSelector.
A binary operation writes its result to the lower of the two read slots. -/
inductive Effect : Nat → List Nat → Nat → Prop where
  | push {top} : top < 274 → Effect top [top] (top + 1)
  | binary {top} : 212 ≤ top → Effect top [top - 2, top - 1, top - 2] (top - 1)
  | test {top} : 210 < top → Effect top [top - 1] (top - 1)
  | skip {top} : Effect top [] top
  | result : Effect 211 [210] 211

theorem selector_stack {top next : Nat} {access : List Nat}
    (prior : 210 ≤ top ∧ top ≤ 274) (step : Effect top access next) :
    210 ≤ next ∧ next ≤ 274 ∧ next - 210 ≤ 64 ∧
    ∀ k ∈ access, 209 < k ∧ k < 274 ∧ k < 2048 := by
  cases step <;> simp <;> omega

/-- One helper enters with an empty stack and whatever part of the
shared million-step budget earlier helpers have left. Include loops by
allowing arbitrary sequences of the guarded effects. -/
inductive Steps (budget : Nat) : Nat → Nat → Nat → List Nat → Prop where
  | start : Steps budget 210 budget 0 []
  | step {top fuel count log accesses next} : Steps budget top fuel count log →
      0 < fuel → Effect top accesses next →
      Steps budget next (fuel - 1) (count + 1) (accesses ++ log)

theorem selector_trace {budget top fuel count : Nat} {log : List Nat}
    (initialFuel : budget ≤ 1000000) (steps : Steps budget top fuel count log) :
    210 ≤ top ∧ top ≤ 274 ∧ fuel + count = budget ∧ count ≤ 1000000 ∧
    ∀ k ∈ log, 209 < k ∧ k < 274 ∧ k < 2048 := by
  induction steps with
  | start => simp
  | step _ positive effect ih =>
    obtain ⟨lo, hi, _, now⟩ := selector_stack ⟨ih.1, ih.2.1⟩ effect
    refine ⟨lo, hi, by omega, by omega, ?_⟩
    intro k member
    exact (List.mem_append.mp member).elim (now k) (ih.2.2.2.2 k)

/-- Model one Requires edge after name resolution. Only positive
template identities enter the trace, and a hit negates the edge once.
This is the signed marker used by useTemplate in frame-support.ax. -/
def markUse (edge : Int) (ty : Nat) := if edge = ty then -edge else edge

theorem marked_once (ty : Nat) (valid : 0 < ty) (trace : List Nat) :
    trace.foldl markUse (- (ty : Int)) = - (ty : Int) := by
  induction trace with
  | nil => rfl
  | cons head tail ih =>
    rw [List.foldl_cons, markUse, if_neg (by omega)]
    exact ih

theorem mark_exact (ty : Nat) (valid : 0 < ty) (trace : List Nat) :
    trace.foldl markUse (ty : Int) = if ty ∈ trace then - (ty : Int) else ty := by
  induction trace with
  | nil => simp
  | cons head tail ih =>
    by_cases eq : ty = head
    · subst head
      rw [List.foldl_cons, markUse, if_pos rfl, marked_once ty valid]
      simp
    · rw [List.foldl_cons, markUse, if_neg (by omega), ih]
      simp [eq]

/-- For one frame site, any number of matching edges contributes
exactly one block. Data bytes have no place in the template trace. -/
def usedBlock (edges trace : List Nat) :=
  edges.any fun ty => decide (trace.foldl markUse (ty : Int) < 0)

theorem block_exact (edges trace : List Nat) (ok : ∀ ty ∈ edges, 0 < ty) :
    usedBlock edges trace = true ↔ ∃ ty ∈ edges, ty ∈ trace := by
  simp only [usedBlock, List.any_eq_true, decide_eq_true_eq]
  constructor
  · rintro ⟨ty, member, hit⟩
    rw [mark_exact ty (ok ty member)] at hit
    refine ⟨ty, member, ?_⟩
    split at hit
    · assumption
    · omega
  · rintro ⟨ty, member, hit⟩
    have positive := ok ty member
    refine ⟨ty, member, ?_⟩
    rw [mark_exact ty positive, if_pos hit]
    omega

theorem block_repeat (edges trace : List Nat) (ok : ∀ ty ∈ edges, 0 < ty) :
    usedBlock edges (trace ++ trace) = usedBlock edges trace := by
  apply Bool.eq_iff_iff.mpr
  simp [block_exact edges _ ok]

end Axiom.Native.ComponentRows
