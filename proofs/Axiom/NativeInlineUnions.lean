import Axiom.NativeValues

/-!
# Sharing named cases between inline unions

Model the ordered signature and label checks of `compiler/inline-unions.ax`,
`unions.ax` and `cases.ax`. A resolved named case carries its declaring
union's ID and ordinal. Only a literal can be translated. An existing
aggregate keeps its original type and tag. Names stand for interned IDs.

Assume valid union descriptors, immutable groups with unique labels,
correct name and type resolution and the compiler's allocation order.
This file excludes parsing, conversion of arbitrary payload expressions,
the full match compiler and correspondence with the emitted assembly.
-/

namespace Axiom.Native.InlineUnion

/-- Linear comparison after a length check. Equal sets in different
orders need different layouts because ordinals are positional. -/
def ordered : List Nat → List Nat → Bool
  | [], [] => true
  | x :: xs, y :: ys => x == y && ordered xs ys
  | _, _ => false

theorem ordered_exact (xs ys : List Nat) : ordered xs ys = true ↔ xs = ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> simp [ordered]
  | cons x xs ih => cases ys <;> simp [ordered, ih]

/-- The compiler disallows a second occurrence of a typed variant. -/
def addVariant (types : List Nat) (ty : Nat) : Option (List Nat) :=
  if types.length = 8 ∨ ty ∈ types then none else some (types ++ [ty])

theorem append_exact (types : List Nat) (ty : Nat) (bound : types.length ≤ 8) :
    (addVariant types ty).isSome ↔ types.length < 8 ∧ ty ∉ types := by
  by_cases dup : ty ∈ types
  · simp [addVariant, dup]
  · simp [addVariant, dup]; omega

theorem append_safe {types next : List Nat} {ty : Nat} (bound : types.length ≤ 8)
    (unique : types.Nodup) (ok : addVariant types ty = some next) :
    next.length ≤ 8 ∧ next.Nodup ∧ next[types.length]? = some ty ∧
    ∀ i, i < types.length → next[i]? = types[i]? := by
  unfold addVariant at ok
  split at ok
  · contradiction
  · next fresh =>
    obtain rfl := Option.some.inj ok
    refine ⟨by simp; omega, ?_, by simp, fun _ h => List.getElem?_append_left h⟩
    simp only [List.nodup_append, List.mem_singleton]
    refine ⟨unique, by simp, ?_⟩
    rintro a live b rfl rfl
    exact fresh (.inr live)

inductive Built : List Nat → Prop where
  | empty : Built []
  | step (prefixOK : Built xs) (ok : addVariant xs ty = some ys) : Built ys

theorem typed_limit {xs : List Nat} (built : Built xs) :
    xs.length ≤ 8 ∧ xs.Nodup := by
  induction built with
  | empty => simp
  | step _ ok ih =>
    have step := append_safe ih.1 ih.2 ok
    exact ⟨step.1, step.2.1⟩

def base (id : Nat) := 250000 + 12*id
def marker (family : Nat) := 10000000 + family
def familyOf (extra : Nat) := if extra < 10000000 then 0 else extra - 10000000

theorem layout (id slot : Nat) (index : 364 ≤ id ∧ id < 8192) (alternative : slot < 8) :
    250000 ≤ base id ∧ base id + 2 < base id + 3 + slot ∧
    base id + 3 + slot ≤ base id + 10 ∧ base id + 10 < base id + 11 ∧
    base id + 11 < 348304 ∧
    (∀ other, id < other → base id + 11 < base other) := by
  unfold base
  refine ⟨by omega, by omega, by omega, by omega, by omega, ?_⟩
  intro other later; omega

/-- Named unions store the declaring owner in +11. An inline union
without labels has family zero but still has a distinct marker. -/
theorem marker_exact (owner family : Nat) (location : owner < 2048576) (id : family < 8192) :
    owner < marker family ∧ marker family < 2^63 ∧
    familyOf owner = 0 ∧ familyOf (marker family) = family ∧
    (∀ other, marker family = marker other ↔ family = other) := by
  unfold familyOf marker
  rw [if_pos (by omega), if_neg (by omega)]
  refine ⟨by omega, by omega, rfl, by omega, ?_⟩
  intro other; omega

structure Candidate where
  id : Nat
  kind : Int
  extra : Nat
  types : List Nat

def equivalent (prior : Candidate) (family : Nat) (types : List Nat) : Prop :=
  prior.kind = -8 ∧ prior.extra = marker family ∧ prior.types = types

def same (prior : Candidate) (family : Nat) (types : List Nat) : Bool :=
  prior.kind == -8 && prior.extra == marker family &&
    prior.types.length == types.length && ordered prior.types types

theorem same_exact (prior : Candidate) (family : Nat) (types : List Nat) :
    same prior family types = true ↔ equivalent prior family types := by
  simp only [same, equivalent, Bool.and_eq_true, beq_iff_eq, ordered_exact]
  exact ⟨fun h => ⟨h.1.1.1, h.1.1.2, h.2⟩,
    fun h => ⟨⟨⟨h.1, h.2.1⟩, congrArg List.length h.2.2⟩, h.2.2⟩⟩

/-- Scan the earlier descriptors in allocation order. A miss retains
the freshly allocated ID. -/
def lookup (family : Nat) (types : List Nat) : List Candidate → Option Candidate
  | [] => none
  | c :: rest => if same c family types then some c else lookup family types rest

theorem reuse_exact (family : Nat) (types : List Nat) (prior : List Candidate) :
    (lookup family types prior).isSome ↔ ∃ c ∈ prior, equivalent c family types := by
  induction prior with
  | nil => simp [lookup]
  | cons c cs ih => cases h : same c family types <;> simp [lookup, h, ih, ← same_exact]

theorem first_match (family : Nat) (types : List Nat) (before after : List Candidate)
    (c : Candidate) (matchKey : equivalent c family types)
    (earlier : ∀ x ∈ before, ¬equivalent x family types) :
    lookup family types (before ++ c :: after) = some c := by
  induction before with
  | nil => simp [lookup, same_exact, matchKey]
  | cons x xs ih =>
    have miss : ¬same x family types = true :=
      fun hit => earlier x (by simp) ((same_exact _ _ _).mp hit)
    rw [List.cons_append, lookup, if_neg miss]
    exact ih (fun y h => earlier y (by simp [h]))

structure Group where
  owner : Nat
  typed : Nat
  names : List Nat

def Group.total (g : Group) := g.typed + g.names.length

def indices (g : Group) : List Nat :=
  List.ofFn fun i : Fin g.names.length => g.typed + i.val

/-- At this point memberIndex has already checked the owner of every
label. Its return values must be the entire group in order. -/
def borrow (g : Group) (types seen : List Nat) : Bool :=
  decide (0 < g.names.length ∧ types.length + g.names.length ≤ 62 ∧ g.owner ∉ types) &&
    ordered seen (indices g)

theorem borrow_exact (g : Group) (types seen : List Nat) :
    borrow g types seen = true ↔
      0 < g.names.length ∧ types.length + g.names.length ≤ 62 ∧
      g.owner ∉ types ∧ seen = indices g := by
  simp [borrow, ordered_exact, and_assoc]

theorem limits {g : Group} {types seen : List Nat} (built : Built types)
    (ok : borrow g types seen = true) :
    types.length ≤ 8 ∧ types.Nodup ∧
    types.length < types.length + g.names.length ∧ types.length + g.names.length ≤ 62 := by
  have typed := typed_limit built
  have size := (borrow_exact _ _ _).mp ok
  exact ⟨typed.1, typed.2, by omega, size.2.1⟩

theorem complete {g : Group} {types seen : List Nat} (ok : borrow g types seen = true) :
    seen.length = g.names.length ∧
    seen.map (fun n => g.names[n - g.typed]?) = g.names.map some := by
  obtain rfl := (borrow_exact _ _ _).mp ok |>.2.2.2
  refine ⟨by simp [indices], ?_⟩
  apply List.ext_getElem
  · simp [indices]
  · intro i _ inside
    simp only [List.length_map] at inside
    simp [indices, List.getElem?_eq_getElem inside]

/-- The own-group branch relies on a resolved label. For a borrowed
label the compiler subtracts the old prefix before adding the new one.
The owner kind is checked separately by unionType. -/
def labelIndex (target family width : Nat) (g : Group) (isUnion : Bool) (n : Int) : Option Int :=
  if g.owner = target then some n
  else if g.owner = 0 ∨ g.owner ≠ family ∨ isUnion = false then none
  else
    let offset := n - g.typed
    let index := width + offset
    if offset < 0 ∨ (width + g.names.length : Nat) ≤ index then none else some index

theorem translate_exact (target family width : Nat) (g : Group) (isUnion : Bool) (n out : Int)
    (different : g.owner ≠ target) :
    labelIndex target family width g isUnion n = some out ↔
      g.owner ≠ 0 ∧ g.owner = family ∧ isUnion = true ∧
      g.typed ≤ n ∧ n < g.total ∧ out = width + (n - g.typed) := by
  unfold labelIndex Group.total
  rw [if_neg different]
  dsimp only
  cases isUnion
  · simp
  · simp only [Bool.true_eq_false, or_false]
    split
    · simp; omega
    · split <;> simp <;> omega

theorem ordinal {g : Group} {types seen : List Nat} (ok : borrow g types seen = true)
    (own : 344 ≤ g.owner ∧ g.owner < 8192) (target : Nat) (different : g.owner ≠ target)
    (i : Fin g.names.length) :
    let n := g.typed + i.val
    let k := types.length + i.val
    labelIndex target g.owner types.length g true n = some (k : Int) ∧
    n - g.typed = k - types.length ∧ g.names[k - types.length]? = some g.names[i.val] ∧
    types.length ≤ k ∧ k < types.length + g.names.length ∧ k < 62 := by
  have range := (borrow_exact _ _ _).mp ok
  dsimp only
  rw [translate_exact _ _ _ _ _ _ _ different]
  unfold Group.total
  refine ⟨⟨by omega, rfl, rfl, by omega, by omega, by omega⟩, by omega, ?_,
    by omega, by omega, by omega⟩
  rw [Nat.add_sub_cancel_left, List.getElem?_eq_getElem i.isLt]

/-- constantValue checks both ends even for a label declared directly
on the target. A zero payload alone does not identify a named case. -/
def named (typed total : Nat) (index : Int) : Option (List Word) :=
  if index < typed ∨ (total : Int) ≤ index then none
  else some [0, BitVec.ofNat 64 index.toNat]

theorem own_label (g : Group) (n : Int) :
    labelIndex g.owner 0 g.typed g true n = some n ∧
    ((named g.typed g.total n).isSome ↔ g.typed ≤ n ∧ n < g.total) := by
  refine ⟨by simp [labelIndex], ?_⟩
  unfold named
  split <;> simp <;> omega

theorem separated {w total tag : Nat} (inside : w ≤ tag ∧ tag < total)
    (small : total ≤ 62) (payload : Fin w) :
    named w total tag = some [0, BitVec.ofNat 64 tag] ∧
    BitVec.ofNat 64 payload.val ≠ BitVec.ofNat 64 tag ∧
    (2 : Nat)^tag < 2^62 ∧ 2^total - 1 < (2 : Nat)^63 := by
  have bound := Nat.pow_le_pow_right (by decide : 0 < 2) (show tag + 1 ≤ 62 by omega)
  have pos : 0 < (2 : Nat)^tag := Nat.pow_pos (by decide)
  have full := Nat.pow_le_pow_right (by decide : 0 < 2) small
  rw [Nat.pow_succ] at bound
  refine ⟨?_, ?_, by omega, by omega⟩
  · rw [named, if_neg (by omega), Int.toNat_natCast]
  · intro eq
    have sameWord := congrArg BitVec.toNat eq
    rw [BitVec.toNat_ofNat, BitVec.toNat_ofNat] at sameWord
    omega

/-- The immutable pair cannot be opened through a payload alternative,
including after further allocations. -/
theorem dispatch {w total tag : Nat} (inside : w ≤ tag ∧ tag < total)
    (small : total ≤ 62) (payload : Fin w)
    {h first later : Arena.Heap} {id : Word}
    (made : Arena.allocate h [0, BitVec.ofNat 64 tag] = some (id, first))
    (steps : Arena.Grows first later) :
    Value.selectCase later id (BitVec.ofNat 64 tag) = some 0 ∧
    Value.selectCase later id (BitVec.ofNat 64 payload.val) = none := by
  rw [Value.case_result made steps, if_pos rfl]
  exact ⟨rfl, Value.wrong_case_hidden made steps (Ne.symm (separated inside small payload).2.1)⟩

theorem distinct_cases (width : Nat) (i j : Nat)
    (left : width + i < 62) (right : width + j < 62) :
    BitVec.ofNat 64 (width + i) = BitVec.ofNat 64 (width + j) ↔ i = j := by
  rw [← BitVec.toNat_inj, BitVec.toNat_ofNat, BitVec.toNat_ofNat]
  omega

private def original : Group := ⟨400, 1, [501, 502]⟩

/-- Directly copying the old ordinal 1 into a union with three typed
cases would confuse a label with a payload. Translation gives tag 3. -/
theorem shifted_example :
    borrow original [301, 313, 336] [1, 2] = true ∧
    labelIndex 710 400 3 original true 1 = some 3 ∧
    named 3 5 1 = none ∧ named 3 5 3 = some [0, 3] ∧
    labelIndex 710 400 3 original true 0 = none ∧
    labelIndex 710 400 3 original true 3 = none ∧
    labelIndex 710 401 3 original true 1 = none := by decide

theorem rejected_examples :
    borrow original [301] [2, 1] = false ∧
    borrow original [301] [1, 1] = false ∧
    borrow original [301] [1] = false ∧
    borrow original [400] [1, 2] = false ∧
    borrow ⟨400, 1, List.range 61⟩ [301, 313] [] = false ∧
    addVariant [301, 313] 301 = none ∧
    addVariant [1, 2, 3, 4, 5, 6, 7, 8] 9 = none ∧
    same ⟨710, -8, marker 400, [301, 313]⟩ 400 [313, 301] = false ∧
    same ⟨710, -8, marker 400, [301, 313]⟩ 401 [301, 313] = false ∧
    same ⟨710, -8, 1985200, [301, 313]⟩ 0 [301, 313] = false := by decide

end Axiom.Native.InlineUnion
