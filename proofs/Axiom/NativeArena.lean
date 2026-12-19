import Axiom.NativeArguments

/-!
# Immutable lists within a live allocation region

`compiler/arena.ax` and `compiler/join.ax` use small handles to pass lists across call frames.
An allocation here is a completed construction of a list. This model
covers growth between scalar returns. Reclamation and reuse across
returns are separate operations in NativeLifetime.
Each allocated block has a length word and at most 31 elements.

The model assumes single-threaded execution, valid metadata, a disjoint
arena allocation and a completed initializer before publication. It does
not prove source typing, the instruction sequence constructing the list,
the loader or the implementation's conformance to these assumptions.
-/

namespace Axiom.Native.Arena

structure Heap where
  lists : List (List Word)
  capacity : lists.length ≤ 32768
  widths : ∀ xs ∈ lists, xs.length ≤ 31

def empty : Heap := ⟨[], by decide, by simp⟩

/-- None denotes a trap before creating a handle. -/
def allocate (h : Heap) (xs : List Word) : Option (Word × Heap) :=
  if ok : h.lists.length < 32768 ∧ xs.length ≤ 31 then
    let next : Heap := {
      lists := h.lists ++ [xs]
      capacity := by simp; omega
      widths := by
        intro ys member
        simp only [List.mem_append, List.mem_singleton] at member
        rcases member with old | rfl
        · exact h.widths ys old
        · exact ok.2
    }
    some (BitVec.ofNat 64 h.lists.length, next)
  else none

def lookup (h : Heap) (id : Word) := h.lists[id.toNat]?

def read (h : Heap) (id index : Word) : Option Word :=
  (lookup h id).bind fun xs => xs[index.toNat]?

theorem allocation_limit (h : Heap) (xs : List Word) :
    allocate h xs = none ↔ h.lists.length = 32768 ∨ 31 < xs.length := by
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
    rw [List.getElem?_eq_getElem ok, Option.bind_some, Option.bind_some, unsigned_index _ (by omega)]
    split
    · next bound => exact List.getElem?_eq_getElem bound
    · next miss => exact List.getElem?_eq_none (by omega)
  · next miss => rw [List.getElem?_eq_none (by omega)]; rfl

/-- A block starts with the length at slot zero. The other slots hold
the elements in order. Both targets scale the handle by 256. -/
def block (base id : Word) : Word := base + (id <<< 8)

def dataAddress (target : Target) (base id index : Word) : Word :=
  match target with
  | .arm64 => block base id + 8#64 + (index <<< 3)
  | .x86_64 => block base id + index * 8#64 + 8#64

theorem block_address (base id : Word) (room : base.toNat + 8388608 ≤ 2^64)
    (valid : id.toNat < 32768) :
    (block base id).toNat = base.toNat + id.toNat * 256 ∧
      (block base id).toNat + 255 < base.toNat + 8388608 := by
  rw [block, BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
    show 2^8 = 256 by decide, Nat.mod_eq_of_lt (show id.toNat * 256 < 2^64 by omega),
    Nat.mod_eq_of_lt (by omega)]
  exact ⟨rfl, by omega⟩

/-- Every successful read addresses exactly the desired word, including
all eight bytes, after the header and within that handle's block. -/
theorem read_address (target : Target) (base id index : Word) (h : Heap) (value : Word)
    (room : base.toNat + 8388608 ≤ 2^64) (ok : read h id index = some value) :
    let p := (dataAddress target base id index).toNat
    p = base.toNat + id.toNat * 256 + 8 + index.toNat * 8 ∧
    (block base id).toNat + 8 ≤ p ∧ p + 7 < (block base id).toNat + 256 ∧
    p + 7 < base.toNat + 8388608 := by
  obtain ⟨xs, found, access⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨live, eq⟩ := List.getElem?_eq_some_iff.mp found
  obtain ⟨inside, _⟩ := List.getElem?_eq_some_iff.mp access
  have small := h.widths xs (eq ▸ List.getElem_mem live)
  have := h.capacity
  obtain ⟨start, finish⟩ := block_address base id room (by omega)
  have scale : index.toNat * 8 < 2^64 := by omega
  cases target <;>
    simp only [dataAddress, BitVec.toNat_add, BitVec.toNat_shiftLeft, Nat.shiftLeft_eq,
      BitVec.toNat_mul, show 2^3 = 8 by decide, show (8#64).toNat = 8 by decide,
      Nat.mod_eq_of_lt scale] <;> omega

/-- Even the last word of a freshly allocated block cannot alias the
header or any byte of a previous list. -/
theorem different_blocks (base old new : Word) (room : base.toNat + 8388608 ≤ 2^64)
    (prior : old.toNat < new.toNat) (fresh : new.toNat < 32768) :
    (block base old).toNat + 255 < (block base new).toNat := by
  rw [(block_address base old room (by omega)).1, (block_address base new room fresh).1]
  omega

/-- Construction pops the last element first, writing slots n down to 1.
The original element order is restored before publishing the count. -/
theorem pop_order (xs : List Word) (i : Fin xs.length) (size : xs.length ≤ 31) :
    let slot := xs.length - i.val
    1 ≤ slot ∧ slot ≤ 31 ∧ xs.reverse[i.val]'(by simp) =
      xs[slot - 1]'(by omega) := by
  simp only [List.getElem_reverse]
  refine ⟨by omega, by omega, ?_⟩
  congr 1
  omega

/-- The machine checks both lengths before adding. Even arbitrary 64-bit
words cannot cause a wrapped sum to pass these three unsigned comparisons. -/
theorem combined_length (a b : Word) :
    (a < 32#64 ∧ b < 32#64 ∧ a + b < 32#64) ↔ a.toNat + b.toNat ≤ 31 := by
  simp only [BitVec.lt_def, BitVec.toNat_add, show (32#64).toNat = 32 by decide]
  omega

/-- A forward copy appends each word to the newly initialized prefix. -/
def copyWords : List Word → List Word → List Word
  | dest, [] => dest
  | dest, x :: rest => copyWords (dest ++ [x]) rest

theorem copy_order (dest src : List Word) : copyWords dest src = dest ++ src := by
  induction src generalizing dest with
  | nil => simp [copyWords]
  | cons x rest ih => simp [copyWords, ih]

/-- The first copy starts at slot one. The second starts immediately
after the first. Every word read and written lies after the header
and before the end of its own block, even when both inputs coincide. -/
theorem copy_bounds (already size index : Nat)
    (fits : already + size ≤ 31) (active : index < size) :
    let source := 8 + index * 8
    let target := 8 + (already + index) * 8
    8 ≤ source ∧ source + 7 < 256 ∧
    8 + already * 8 ≤ target ∧ target + 7 < 256 := by
  simp only
  omega

/-- No published list changes until all guards and both copies complete. -/
def join (h : Heap) (a b : Word) : Option (Word × Heap) :=
  if h.lists.length ≥ 32768 then none else
    match lookup h a, lookup h b with
    | some xs, some ys =>
      if xs.length ≥ 32 ∨ ys.length ≥ 32 ∨ xs.length + ys.length ≥ 32 then none
      else allocate h (copyWords (copyWords [] xs) ys)
    | _, _ => none

theorem join_rejects (h : Heap) (a b : Word) :
    join h a b = none ↔
      h.lists.length = 32768 ∨ lookup h a = none ∨ lookup h b = none ∨
        ∃ xs ys, lookup h a = some xs ∧ lookup h b = some ys ∧ 31 < xs.length + ys.length := by
  have := h.capacity
  rw [join]
  cases lookup h a <;> cases lookup h b <;> simp [copy_order, allocation_limit]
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
    split at ok
    · contradiction
    · have grows := Grows.add .refl ok
      exact ⟨(no_reuse .refl left ok).symm, (no_reuse .refl right ok).symm,
        (fresh_allocation ok).2.2.1, (stable grows left).1, (stable grows right).1, grows⟩

end Axiom.Native.Arena
