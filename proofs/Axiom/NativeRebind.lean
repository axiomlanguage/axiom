import Axiom.NativeArena
import Axiom.NativeControl
import Axiom.NativeNamedRecords
import Axiom.NativeStack

/-!
# Replacing a complete record in a mutable local

A record expression leaves a single arena handle. A mutable binding
stores the positive nominal type in the compiler's local table. Negative
markers describe other storage, including inline immutable records.
An assignment changes one slot and never writes through a handle.

Assume resolved bindings, correct nominal types and layouts, initialized
leaves, and distinct live slots for distinct names. The input tag comes
from a validated record declaration. It is compile-time information.
The model starts after evaluating individual field expressions. It
separates a rebind from producing a fresh literal, which can fail for
lack of temporary space or arena capacity. Failure gives no new state.
-/

namespace Axiom.Native.Record.Rebind

structure Tag where
  code : Int
  bounds : 344 ≤ code ∧ code < 8192

structure Binding where
  slot : Int
  used : Nat
  writable : Bool
  storage : Int

def target (b : Binding) (given : Tag) : Option (Fin 32) :=
  if ok : 0 ≤ b.slot ∧ b.slot < b.used ∧ b.used ≤ 32 ∧
      b.writable = true ∧ b.storage = given.code then
    some ⟨b.slot.toNat, by omega⟩
  else none

theorem target_exact (b : Binding) (given : Tag) (i : Fin 32) :
    target b given = some i ↔ b.slot = i.val ∧ i.val < b.used ∧ b.used ≤ 32 ∧
      b.writable = true ∧ b.storage = given.code := by
  unfold target
  split
  · next ok =>
    rw [Option.some.injEq]
    constructor
    · intro eq
      have := congrArg Fin.val eq
      simp only at this
      exact ⟨by omega, by omega, ok.2.2⟩
    · intro h; apply Fin.ext; simp [h.1]
  · next bad =>
    constructor
    · intro h; contradiction
    · rintro ⟨slot, live, rest⟩
      exact False.elim (bad ⟨by omega, by omega, rest⟩)

theorem rejected (b : Binding) (given : Tag) :
    target b given = none ↔ b.slot < 0 ∨ (b.used : Int) ≤ b.slot ∨ 32 < b.used ∨
      b.writable = false ∨ b.storage < 0 ∨ b.storage ≠ given.code := by
  have := given.bounds
  unfold target
  split
  · next ok =>
    constructor
    · intro impossible; contradiction
    · intro failure
      simp [ok.2.2.2.1] at failure
      omega
  · next bad =>
    cases h : b.writable <;> simp [h] at bad ⊢ <;> omega

theorem separation (i j : Fin 32) (different : i ≠ j) (s : Fin 64) (a b : Fin 8) :
    localByte i a ≠ localByte j b ∧ operandByte s b < localByte i a ∧
      -256 ≤ localByte i a ∧ localByte i a < 0 := by
  refine ⟨fun same => different (local_bytes_disjoint i j a b same).1, ?_⟩
  unfold localByte operandByte
  omega

structure State where
  locals : Locals
  stack : Stack
  heap : Arena.Heap

/-- `setLocal` consumes the top word. Its provenance is supplied by the
previously checked expression, and a copy needs no arena allocation. -/
def assign (b : Binding) (given : Tag) (s : State) : Option State :=
  match s.stack with
  | [] => none
  | id :: rest =>
    if rest.length < 64 then
      (target b given).map fun i =>
        ⟨(Control.effect (.save i) s.locals (some id)).2, rest, s.heap⟩
    else none

theorem assigned (b : Binding) (given : Tag) (s out : State) :
    assign b given s = some out ↔
      ∃ i id rest, target b given = some i ∧ s.stack = id :: rest ∧ rest.length < 64 ∧
        out = ⟨written s.locals i id, rest, s.heap⟩ := by
  cases stack : s.stack with
  | nil => simp [assign, stack]
  | cons id rest =>
    simp only [assign, stack]
    constructor
    · intro ok
      split at ok
      · next size =>
        obtain ⟨i, hit, eq⟩ := Option.map_eq_some_iff.mp ok
        exact ⟨i, id, rest, hit, rfl, size, eq.symm⟩
      · contradiction
    · rintro ⟨i, other, tail, hit, eq, size, rfl⟩
      cases eq
      rw [if_pos size, hit]
      rfl

/-- Anonymous slots start after the live bindings. They can change
during construction but never hold a live name at the same time. -/
def stage (l : Locals) (base : Nat) (xs : List Word) : Locals :=
  fun i => if h : base ≤ i.val ∧ i.val < base + xs.length
    then xs[i.val - base]'(by omega) else l i

def fetch (l : Locals) (base n : Nat) (fits : base + n ≤ 32) : List Word :=
  List.ofFn fun i : Fin n => l ⟨base + i.val, by omega⟩

theorem staged (l : Locals) (base : Nat) (xs : List Word) (fits : base + xs.length ≤ 32) :
    fetch (stage l base xs) base xs.length fits = xs ∧
    ∀ j : Fin 32, j.val < base → stage l base xs j = l j := by
  constructor
  · apply List.ext_getElem
    · simp [fetch]
    · intro i _ _
      simp [fetch, stage]
  · intro j live
    rw [stage, dif_neg (by omega)]

/-- Fetch leaves from first to last. Pop them from the top into
descending positions in a fresh block, preserving the stack below. -/
def pop (xs : List Word) (tail : Stack) : List Word × Stack :=
  let input := xs.reverse ++ tail
  ((input.take xs.length).reverse, input.drop xs.length)

theorem pop_exact (xs : List Word) (tail : Stack) : pop xs tail = (xs, tail) := by
  have split (ys : List Word) :
      (ys ++ tail).take ys.length = ys ∧ (ys ++ tail).drop ys.length = tail := by
    induction ys <;> simp [*]
  have h := split xs.reverse
  rw [List.length_reverse] at h
  simp [pop, h.1, h.2]

def fresh (b : Binding) (given : Tag) (tree : Tree) (s : State) : Option State :=
  let xs := flatten tree
  if room : b.used + xs.length ≤ 32 ∧ s.stack.length + xs.length ≤ 64 ∧ xs.length ≤ 31 then
    let frame := stage s.locals b.used xs
    let args := pop (fetch frame b.used xs.length room.1) s.stack
    (Arena.allocate s.heap args.1).bind fun result =>
      assign b given ⟨frame, result.1 :: args.2, result.2⟩
  else none

private theorem normalized (b : Binding) (given : Tag) (tree : Tree) (s : State)
    (room : b.used + (flatten tree).length ≤ 32 ∧
      s.stack.length + (flatten tree).length ≤ 64 ∧ (flatten tree).length ≤ 31) :
    fresh b given tree s =
      (Arena.allocate s.heap (flatten tree)).bind fun p =>
        (target b given).map fun i =>
          ⟨written (stage s.locals b.used (flatten tree)) i p.1, s.stack, p.2⟩ := by
  have pos := Named.width_positive tree
  have height : s.stack.length < 64 := by rw [width_exact] at room; omega
  simp only [fresh, dif_pos room, (staged s.locals _ _ room.1).1, pop_exact,
    assign, if_pos height, Control.effect]

theorem exhausted (b : Binding) (given : Tag) (tree : Tree) (s : State) :
    fresh b given tree s = none ↔
      target b given = none ∨ 32 < b.used + width tree ∨
      64 < s.stack.length + width tree ∨ 31 < width tree ∨ s.heap.lists.length = 32768 ∨
      Arena.payloadWords < s.heap.lists.flatten.length + width tree := by
  by_cases room : b.used + (flatten tree).length ≤ 32 ∧
      s.stack.length + (flatten tree).length ≤ 64 ∧ (flatten tree).length ≤ 31
  · rw [normalized b given tree s room]
    have limit := Arena.allocation_limit s.heap (flatten tree)
    rw [width_exact] at limit room
    cases h : Arena.allocate s.heap (flatten tree) <;> cases g : target b given <;>
      simp [h] at limit ⊢ <;> omega
  · simp only [fresh, dif_neg room]
    rw [width_exact] at room
    constructor
    · intro _; right; omega
    · intro _; exact True.intro

theorem replacement {b : Binding} {given : Tag} {tree : Tree} {s out : State}
    (ok : fresh b given tree s = some out) :
    ∃ i, target b given = some i ∧ out.stack = s.stack ∧
      Arena.allocate s.heap (flatten tree) = some (out.locals i, out.heap) ∧
      ∀ j : Fin 32, j.val < b.used → j ≠ i → out.locals j = s.locals j := by
  have no : ¬fresh b given tree s = none := by rw [ok]; simp
  rw [exhausted] at no
  have room : b.used + (flatten tree).length ≤ 32 ∧
      s.stack.length + (flatten tree).length ≤ 64 ∧ (flatten tree).length ≤ 31 := by rw [width_exact]; omega
  rw [normalized b given tree s room] at ok
  obtain ⟨⟨id, next⟩, alloc, saved⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨i, found, rfl⟩ := Option.map_eq_some_iff.mp saved
  refine ⟨i, found, rfl, ?_, ?_⟩
  · simpa [written] using alloc
  · intro j live different
    simp [written, different, (staged s.locals _ _ room.1).2 j live]

theorem contents {b : Binding} {given : Tag} {tree : Tree} {s out : State} {i : Fin 32}
    (ok : fresh b given tree s = some out) (slot : target b given = some i) :
    Arena.lookup s.heap (out.locals i) = none ∧
    Arena.lookup out.heap (out.locals i) = some (flatten tree) ∧
    ∀ old xs, Arena.lookup s.heap old = some xs →
      old ≠ out.locals i ∧ Arena.lookup out.heap old = some xs ∧
      ∀ k, Arena.read out.heap old k = Arena.read s.heap old k := by
  obtain ⟨j, hit, _, allocated, _⟩ := replacement ok
  rw [slot] at hit
  cases hit
  have valid := Arena.fresh_allocation allocated
  exact ⟨valid.2.1, valid.2.2.1, fun _ _ prior =>
    ⟨Arena.no_reuse .refl prior allocated, Arena.stable (.add .refl allocated) prior⟩⟩

theorem alias_kept {b : Binding} {given : Tag} {tree : Tree} {s out : State} {i j : Fin 32}
    {xs : List Word} (ok : fresh b given tree s = some out) (slot : target b given = some i)
    (live : j.val < b.used) (different : j ≠ i) (aliasing : s.locals j = s.locals i)
    (prior : Arena.lookup s.heap (s.locals i) = some xs) :
    out.locals j = s.locals i ∧ out.locals j ≠ out.locals i ∧
    Arena.lookup out.heap (out.locals j) = some xs ∧
    ∀ k, Arena.read out.heap (out.locals j) k = Arena.read s.heap (s.locals i) k := by
  obtain ⟨k, hit, _, _, preserved⟩ := replacement ok
  rw [slot] at hit
  cases hit
  rw [preserved j live different, aliasing]
  exact ⟨rfl, (contents ok slot).2.2 _ _ prior⟩

theorem field_read {b : Binding} {given : Tag} {tree : Tree} {s out : State} {i : Fin 32}
    {path : List Bool} {offset : Nat} {v : Word}
    (ok : fresh b given tree s = some out) (slot : target b given = some i)
    (selected : Path tree path offset (.leaf v)) :
    Arena.read out.heap (out.locals i) (BitVec.ofNat 64 offset) = some v := by
  have payload := (contents ok slot).2.1
  have size := out.heap.widths _ (show flatten tree ∈ out.heap.lists from by
    obtain ⟨live, eq⟩ := List.getElem?_eq_some_iff.mp payload
    exact eq ▸ List.getElem_mem live)
  unfold Arena.payloadWords at size
  rw [width_exact] at size
  have inner := within_record selected
  rw [width] at inner
  rw [Arena.read, payload, Option.bind_some, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  exact field_value selected

private theorem miss {α : Type} (xs : List α) (id : Word) :
    signedAt xs id = none ↔ id.toInt < 0 ∨ (xs.length : Int) ≤ id.toInt := by
  unfold signedAt
  split <;> simp <;> omega

theorem invalid_read (h : Arena.Heap) (id index : Word) :
    Arena.read h id index = none ↔
      id.toInt < 0 ∨ (h.lists.length : Int) ≤ id.toInt ∨
      ∃ xs, signedAt h.lists id = some xs ∧
        (index.toInt < 0 ∨ (xs.length : Int) ≤ index.toInt) := by
  rw [Arena.read_exact, ← or_assoc, ← miss]
  cases signedAt h.lists id <;> simp [miss]

end Axiom.Native.Record.Rebind
