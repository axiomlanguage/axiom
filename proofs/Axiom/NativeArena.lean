import Axiom.NativeArguments

/-!
# Immutable lists within a live allocation region

`compiler/arena.ax` and `compiler/join.ax` use small handles to pass lists across call frames.
An allocation here is a completed construction of a list. This model
covers growth between scalar returns. Reclamation and reuse across
returns are separate operations in NativeLifetime.
The end of the live payload is the boundary at the live handle count.

The model assumes single-threaded execution, valid metadata, a disjoint
arena allocation and a completed initializer before publication. It does
not prove source typing, the instruction sequence constructing the list,
the loader or the implementation's conformance to these assumptions.
-/

namespace Axiom.Native.Arena

-- Directory entries 0..32768 are word offsets relative to byte
-- 131080. Four padding bytes keep the payload eight-byte aligned.
abbrev payloadWords : Nat := 1032191
abbrev payloadBase : Nat := 131080

theorem layout :
    32769 * 4 + 4 = payloadBase ∧ payloadBase % 8 = 0 ∧
    payloadBase + payloadWords * 8 = 8388608 ∧
    payloadWords + 1 = 252 * 4096 ∧ payloadWords < 2^32 := by decide

structure Heap where
  lists : List (List Word)
  capacity : lists.length ≤ 32768
  space : lists.flatten.length ≤ payloadWords

def empty : Heap := ⟨[], by decide, by simp⟩

def Heap.boundary (h : Heap) (i : Nat) := (h.lists.take i).flatten.length

theorem Heap.widths (h : Heap) (xs : List Word) (inside : xs ∈ h.lists) :
    xs.length ≤ payloadWords := by
  obtain ⟨left, right, eq⟩ := List.mem_iff_append.mp inside
  have bound := h.space
  rw [eq, List.flatten_append, List.flatten_cons, List.length_append, List.length_append] at bound
  omega

theorem boundaries (h : Heap) {i j : Nat} (before : i ≤ j) :
    h.boundary i ≤ h.boundary j := by
  have bounds : (h.lists.take i) <+: h.lists.take j := by
    simpa [List.take_take, Nat.min_eq_left before] using List.take_prefix i (h.lists.take j)
  obtain ⟨tail, eq⟩ := bounds
  unfold Heap.boundary
  rw [← eq, List.flatten_append, List.length_append]
  omega

theorem span (h : Heap) (i : Nat) (live : i < h.lists.length) :
    h.boundary (i + 1) = h.boundary i + h.lists[i].length ∧
    h.boundary (i + 1) ≤ payloadWords := by
  constructor
  · unfold Heap.boundary
    rw [List.take_succ_eq_append_getElem live, List.flatten_append, List.length_append]
    simp
  · have le := boundaries h (show i + 1 ≤ h.lists.length by omega)
    have last : h.boundary h.lists.length = h.lists.flatten.length := by simp [Heap.boundary]
    rw [last] at le
    exact Nat.le_trans le h.space

/-- None denotes a trap before creating a handle. -/
def allocate (h : Heap) (xs : List Word) : Option (Word × Heap) :=
  if ok : h.lists.length < 32768 ∧ h.lists.flatten.length + xs.length ≤ payloadWords then
    let next : Heap := {
      lists := h.lists ++ [xs]
      capacity := by simp; omega
      space := by simpa using ok.2
    }
    some (BitVec.ofNat 64 h.lists.length, next)
  else none

def lookup (h : Heap) (id : Word) := h.lists[id.toNat]?

def read (h : Heap) (id index : Word) : Option Word :=
  (lookup h id).bind fun xs => xs[index.toNat]?

theorem allocation_limit (h : Heap) (xs : List Word) :
    allocate h xs = none ↔ h.lists.length = 32768 ∨ payloadWords < h.lists.flatten.length + xs.length := by
  have := h.capacity
  unfold allocate
  split
  · constructor
    · intro bad; contradiction
    · intro bad; omega
  · constructor
    · intro; omega
    · intro; rfl

/-- A fresh handle was not valid before, and reads back all elements in
their original order. Previously issued handles keep their positions. -/
theorem fresh_allocation {h next : Heap} {id : Word} {xs : List Word}
    (ok : allocate h xs = some (id, next)) :
    id.toNat = h.lists.length ∧ lookup h id = none ∧ lookup next id = some xs ∧
    h.lists <+: next.lists := by
  have := h.capacity
  unfold allocate at ok
  split at ok
  · simp only [Option.some.injEq, Prod.mk.injEq] at ok
    obtain ⟨rfl, rfl⟩ := ok
    simp [lookup, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (show h.lists.length < 2^64 by omega)]
  · contradiction

/-- A finite sequence of successful allocations, including construction
in nested calls and return to their callers. -/
inductive Grows : Heap → Heap → Prop where
  | refl : Grows h h
  | add {id : Word} (prior : Grows h first) (ok : allocate first xs = some (id, last)) : Grows h last

theorem permanent {h later : Heap} (steps : Grows h later) :
    h.lists <+: later.lists := by
  induction steps with
  | refl => exact List.prefix_refl _
  | add prior ok ih => exact ih.trans (fresh_allocation ok).2.2.2

/-- Reading any old handle after any number of allocations gives exactly
the same list. This includes failed element lookups on an existing list. -/
theorem stable {h later : Heap} {id : Word} {xs : List Word}
    (steps : Grows h later) (existing : lookup h id = some xs) :
    lookup later id = some xs ∧ ∀ i, read later id i = read h id i := by
  obtain ⟨inside, val⟩ := List.getElem?_eq_some_iff.mp existing
  have same := List.prefix_iff_getElem?.mp (permanent steps) id.toNat inside
  rw [val] at same
  exact ⟨same, fun i => by rw [read, read, existing, show lookup later id = some xs from same]⟩

theorem no_reuse {h later next : Heap} {old new : Word} {xs ys : List Word}
    (steps : Grows h later) (existing : lookup h old = some xs)
    (fresh : allocate later ys = some (new, next)) : old ≠ new := by
  intro same
  have prior := (stable steps existing).1
  rw [same, (fresh_allocation fresh).2.1] at prior
  contradiction

/-- Both comparisons on unsigned words implement signed, zero-based
indexing. Negative handles, negative indices and missing elements fail. -/
theorem read_exact (h : Heap) (id index : Word) :
    read h id index = (signedAt h.lists id).bind fun xs => signedAt xs index := by
  have := h.capacity
  rw [read, lookup, unsigned_index h.lists (by omega)]
  split
  · next ok =>
    have size := h.widths h.lists[id.toNat] (List.getElem_mem ok)
    unfold payloadWords at size
    rw [List.getElem?_eq_getElem ok, Option.bind_some, Option.bind_some, unsigned_index _ (by omega)]
    split
    · next bound => exact List.getElem?_eq_getElem bound
    · next miss => exact List.getElem?_eq_none (by omega)
  · next miss => rw [List.getElem?_eq_none (by omega)]; rfl

/-- Rollback needs no saved payload position. Even after nested
allocations the entry at the saved count is the earlier end. -/
theorem rewind_payload {h later : Heap} (steps : Grows h later) :
    later.boundary h.lists.length = h.lists.flatten.length ∧
      ∀ i ≤ h.lists.length, later.boundary i = h.boundary i := by
  obtain ⟨tail, eq⟩ := permanent steps
  simp only [Heap.boundary, ← eq]
  constructor
  · rw [List.take_append_of_le_length (Nat.le_refl _), List.take_length]
  · intro i valid
    rw [List.take_append_of_le_length valid]

def block (base id : Word) : Word := base + (id <<< 2)

theorem block_address (base id : Word) (room : base.toNat + 8388608 ≤ 2^64)
    (valid : id.toNat < 32768) :
    (block base id).toNat = base.toNat + id.toNat * 4 ∧
      (block base id).toNat + 7 < base.toNat + payloadBase := by
  rw [block, BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
    show 2^2 = 4 by decide, Nat.mod_eq_of_lt (show id.toNat * 4 < 2^64 by omega),
    Nat.mod_eq_of_lt (by omega)]
  exact ⟨rfl, by unfold payloadBase; omega⟩

def dataAddress (target : Target) (base : Word) (start : Nat) (index : Word) : Word :=
  let first := base + 131080#64 + (BitVec.ofNat 64 start <<< 3)
  match target with
  | .arm64 => first + (index <<< 3)
  | .x86_64 => first + index * 8#64

theorem word_address (target : Target) (base : Word) (start : Nat) (index : Word)
    (room : base.toNat + 8388608 ≤ 2^64) (inside : start + index.toNat < payloadWords) :
    (dataAddress target base start index).toNat = base.toNat + payloadBase + (start + index.toNat) * 8 := by
  unfold payloadWords at inside
  have start64 : (BitVec.ofNat 64 start).toNat = start := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  have first : (base + 131080#64 + (BitVec.ofNat 64 start <<< 3)).toNat =
      base.toNat + 131080 + start * 8 := by
    rw [BitVec.toNat_add, BitVec.toNat_add, show (131080#64).toNat = 131080 by decide,
      BitVec.toNat_shiftLeft, start64, Nat.shiftLeft_eq, show 2^3 = 8 by decide,
      Nat.mod_eq_of_lt (show base.toNat + 131080 < 2^64 by omega),
      Nat.mod_eq_of_lt (show start * 8 < 2^64 by omega), Nat.mod_eq_of_lt (by omega)]
  have scale : index.toNat * 8 < 2^64 := by omega
  cases target
  · rw [dataAddress, BitVec.toNat_add, first, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
      show 2^3 = 8 by decide, Nat.mod_eq_of_lt scale, Nat.mod_eq_of_lt (by omega)]
    unfold payloadBase
    omega
  · rw [dataAddress, BitVec.toNat_add, first, BitVec.toNat_mul,
      show (8#64).toNat = 8 by decide, Nat.mod_eq_of_lt scale, Nat.mod_eq_of_lt (by omega)]
    unfold payloadBase
    omega

/-- A checked load is entirely inside its own interval and the allocation. -/
theorem read_address (target : Target) (base id index : Word) (h : Heap) (value : Word)
    (room : base.toNat + 8388608 ≤ 2^64) (ok : read h id index = some value) :
    let start := h.boundary id.toNat
    let p := (dataAddress target base start index).toNat
    p = base.toNat + payloadBase + (start + index.toNat) * 8 ∧
    p + 7 < base.toNat + payloadBase + h.boundary (id.toNat + 1) * 8 ∧
    p + 7 < base.toNat + 8388608 := by
  obtain ⟨xs, found, access⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨live, eq⟩ := List.getElem?_eq_some_iff.mp found
  obtain ⟨inside, _⟩ := List.getElem?_eq_some_iff.mp access
  obtain ⟨step, bound⟩ := span h _ live
  rw [eq] at step
  unfold payloadWords at bound
  have fits : h.boundary id.toNat + index.toNat < payloadWords := by
    unfold payloadWords
    omega
  dsimp only
  rw [word_address target _ _ _ room fits]
  unfold payloadBase
  constructor
  · rfl
  constructor <;> omega

/-- Old payloads cannot overlap a later one. Empty lists may share a boundary. -/
theorem different_blocks (h : Heap) {old later : Nat} (prior : old < later)
    (i : Nat) (inside : h.boundary old + i < h.boundary (old + 1)) :
    payloadBase + (h.boundary old + i) * 8 + 7 < payloadBase + h.boundary later * 8 := by
  have := boundaries h (show old + 1 ≤ later by omega)
  omega

/-- A single opcode pops a group of up to 31 operands in reverse. -/
theorem pop_order (xs : List Word) (i : Fin xs.length) (size : xs.length ≤ 31) :
    let slot := xs.length - i.val - 1
    slot < 31 ∧ xs.reverse[i.val]'(by simp) = xs[slot]'(by omega) := by
  simp only [List.getElem_reverse]
  refine ⟨by omega, ?_⟩
  congr 1
  omega

/-- The unsigned addition cannot wrap after the three bounds checks. -/
theorem combined_length (used a b : Word) :
    (used < 1032192#64 ∧ a < 1032192#64 ∧ b < 1032192#64 ∧ used + a + b < 1032192#64)
      ↔ used.toNat + a.toNat + b.toNat ≤ payloadWords := by
  simp only [BitVec.lt_def, BitVec.toNat_add, show (1032192#64).toNat = 1032192 by decide,
    payloadWords]
  omega

/-- The two halves of the WebAssembly helper result are independent.
The caller bounds its index before adding the byte displacement. -/
theorem portable_span (ptr size : Nat) (small : ptr < 2^32) (fits : size ≤ payloadWords) :
    let descriptor := BitVec.ofNat 64 (size * 2^32 + ptr)
    descriptor.toNat % 2^32 = ptr ∧ descriptor.toNat / 2^32 = size := by
  unfold payloadWords at fits
  simp only [BitVec.toNat_ofNat]
  omega

/-- A forward copy appends each word to the newly initialized prefix. -/
def copyWords : List Word → List Word → List Word
  | dest, [] => dest
  | dest, x :: rest => copyWords (dest ++ [x]) rest

theorem copy_order (dest src : List Word) : copyWords dest src = dest ++ src := by
  induction src generalizing dest with
  | nil => simp [copyWords]
  | cons x rest ih => simp [copyWords, ih]

/-- Copying stays in the old region on reads, and in the fresh suffix
on writes, including the final byte of the final word. -/
theorem copy_bounds (used source already size index : Nat)
    (live : source + size ≤ used) (fits : used + already + size ≤ payloadWords)
    (active : index < size) :
    let fromByte := payloadBase + (source + index) * 8
    let toByte := payloadBase + (used + already + index) * 8
    fromByte + 7 < payloadBase + used * 8 ∧
    payloadBase + used * 8 ≤ toByte ∧ toByte + 7 < 8388608 := by
  unfold payloadWords at fits
  simp only [payloadBase]
  omega

/-- No published list changes until all guards and both copies complete. -/
def join (h : Heap) (a b : Word) : Option (Word × Heap) :=
  if h.lists.length ≥ 32768 then none else
    match lookup h a, lookup h b with
    | some xs, some ys =>
      allocate h (copyWords (copyWords [] xs) ys)
    | _, _ => none

theorem join_rejects (h : Heap) (a b : Word) :
    join h a b = none ↔
      h.lists.length = 32768 ∨ lookup h a = none ∨ lookup h b = none ∨
        ∃ xs ys, lookup h a = some xs ∧ lookup h b = some ys ∧
          payloadWords < h.lists.flatten.length + xs.length + ys.length := by
  have := h.capacity
  rw [join]
  cases lookup h a <;> cases lookup h b <;> simp [copy_order, allocation_limit, Nat.add_assoc]
  omega

theorem join_result {h next : Heap} {a b id : Word} {xs ys : List Word}
    (left : lookup h a = some xs) (right : lookup h b = some ys)
    (ok : join h a b = some (id, next)) :
    id ≠ a ∧ id ≠ b ∧ lookup next id = some (xs ++ ys) ∧
    lookup next a = some xs ∧ lookup next b = some ys ∧ Grows h next := by
  rw [join, left, right] at ok
  split at ok
  · contradiction
  · simp only [copy_order, List.nil_append] at ok
    have grows := Grows.add .refl ok
    exact ⟨(no_reuse .refl left ok).symm, (no_reuse .refl right ok).symm,
        (fresh_allocation ok).2.2.1, (stable grows left).1, (stable grows right).1, grows⟩

/-- A read after a successful join selects exactly one input or fails.
The comparison uses the whole unsigned word, including negative signed
indices. The input handles may coincide. -/
theorem join_read {h next : Heap} {a b id : Word} {xs ys : List Word}
    (left : lookup h a = some xs) (right : lookup h b = some ys)
    (ok : join h a b = some (id, next)) (i : Word) :
    read next id i =
      if i.toNat < xs.length then xs[i.toNat]?
      else if i.toNat < xs.length + ys.length then ys[i.toNat - xs.length]?
      else none := by
  rw [read, (join_result left right ok).2.2.1, Option.bind_some]
  split
  · exact List.getElem?_append_left (by omega)
  · rw [List.getElem?_append_right (by omega)]
    split
    · rfl
    · exact List.getElem?_eq_none (by omega)

/-- An empty operand changes neither successful nor failing reads.
A full directory can still prevent the result from being allocated. -/
theorem join_empty {h next : Heap} {a b id : Word} {xs : List Word}
    (value : lookup h a = some xs) (emptyList : lookup h b = some [])
    (ok : join h a b = some (id, next) ∨ join h b a = some (id, next)) :
    id ≠ a ∧ id ≠ b ∧ ∀ i, read next id i = read h a i := by
  have facts : id ≠ a ∧ id ≠ b ∧ lookup next id = some xs := by
    rcases ok with ab | ba
    · obtain ⟨ha, hb, out, _⟩ := join_result value emptyList ab
      exact ⟨ha, hb, by simpa using out⟩
    · obtain ⟨hb, ha, out, _⟩ := join_result emptyList value ba
      exact ⟨ha, hb, out⟩
  exact ⟨facts.1, facts.2.1, fun i => by rw [read, read, facts.2.2, value]⟩

end Axiom.Native.Arena
