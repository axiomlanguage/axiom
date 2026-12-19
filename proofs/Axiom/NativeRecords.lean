import Axiom.NativeMemory

/-!
# Immutable local records

`compiler/records.ax` assigns offsets in declaration order. At a constructor,
`compiler/record-values.ax` fills omitted fields from checked scalar defaults.
A mask of explicitly supplied fields may therefore be partial. A field list
is represented by its first field and the remaining fields, with one slot
per scalar. A resolved path chooses one half at each fork. The model begins
after field names have been resolved, scalar values evaluated, and the
layout checked to fit in a contiguous reservation. It does not prove the
parser, type checks or the implementation of lexical scope.
-/

namespace Axiom.Native.Record

inductive Tree where
  | leaf (value : Word)
  | pair (first rest : Tree)

def width : Tree → Nat
  | .leaf _ => 1
  | .pair a b => width a + width b

def flatten : Tree → List Word
  | .leaf v => [v]
  | .pair a b => flatten a ++ flatten b

theorem width_exact (tree : Tree) : (flatten tree).length = width tree := by
  induction tree <;> simp [width, flatten, *]

/-- The offset of a later field is increased by the width, in scalar
slots, of the field it follows. A path may stop at a whole subrecord. -/
inductive Path : Tree → List Bool → Nat → Tree → Prop where
  | here : Path tree [] 0 tree
  | first (p : Path a tail i target) : Path (.pair a b) (false :: tail) i target
  | rest (p : Path b tail i target) : Path (.pair a b) (true :: tail) (width a + i) target

variable {tree part : Tree} {path : List Bool} {i : Nat}

theorem within_record (p : Path tree path i part) : i + width part ≤ width tree := by
  induction p with
  | here => simp
  | first | rest => rw [width]; omega

/-- A copy or read of any scalar of a selected subtree reaches exactly
the corresponding word in the flattened record. -/
theorem flatten_exact (p : Path tree path i part) (j : Nat) (inside : j < width part) :
    (flatten tree)[i + j]? = (flatten part)[j]? := by
  induction p with
  | here => simp
  | first previous ih =>
    have := within_record previous
    rw [flatten, List.getElem?_append_left (by rw [width_exact]; omega), ih inside]
  | rest previous ih =>
    rw [flatten, List.getElem?_append_right (by rw [width_exact]; omega),
      width_exact, Nat.add_assoc, Nat.add_sub_cancel_left, ih inside]

theorem field_value {v : Word} (p : Path tree path i (.leaf v)) :
    (flatten tree)[i]? = some v := flatten_exact p 0 (Nat.zero_lt_succ 0)

/-- No two scalar paths in one layout can alias. -/
theorem fields_disjoint {p q : List Bool} {x y : Word}
    (a : Path tree p i (.leaf x)) (b : Path tree q i (.leaf y)) : p = q ∧ x = y := by
  induction tree generalizing i p q with
  | leaf => cases a; cases b; exact ⟨rfl, rfl⟩
  | pair first rest ihl ihr =>
    cases a with
    | first left =>
      cases b with
      | first right => obtain ⟨rfl, rfl⟩ := ihl left right; exact ⟨rfl, rfl⟩
      | rest right =>
        have := within_record left
        simp only [width] at this
        omega
    | rest right =>
      generalize offset : width first + _ = k at b
      cases b with
      | first left =>
        have := within_record left
        simp only [width] at this
        omega
      | rest other =>
        have eq := Nat.add_left_cancel offset
        subst eq
        obtain ⟨rfl, rfl⟩ := ihr right other
        exact ⟨rfl, rfl⟩

/-- Physical slots and packed (type,slot) values in recordPath. -/
theorem field_slot (p : Path tree path i part) (first ty j : Nat)
    (valid : first + width tree ≤ 32) (kind : ty < 20345) (inside : j < width part) :
    first + i + j < 32 ∧
    (ty * 32 + (first + i)) / 32 = ty ∧ (ty * 32 + (first + i)) % 32 = first + i ∧
    ty * 32 + (first + i) < 2^63 := by
  have := within_record p
  omega

/-- Model a forward copy into freshly reserved slots. The source and
destination are disjoint. The word map has arbitrary contents elsewhere. -/
def copy (src dst : Nat) (before : Nat → Word) : Nat → Nat → Word
  | 0 => before
  | n + 1 =>
    let m := copy src dst before n
    written m (dst + n) (m (src + n))

theorem copy_exact (src dst : Nat) (before : Nat → Word) (n : Nat)
    (fresh : src + n ≤ dst) (fits : dst + n ≤ 32) (k : Nat) :
    copy src dst before n k =
      if dst ≤ k ∧ k < dst + n then before (src + (k - dst)) else before k := by
  induction n generalizing k with
  | zero => rw [copy, if_neg (by omega)]
  | succ n ih =>
    rw [copy]
    simp only [written]
    split
    · next eq =>
      rw [ih (by omega) (by omega), if_neg (by omega), if_pos (by omega),
        eq, Nat.add_sub_cancel_left]
    · rw [ih (by omega) (by omega)]
      split <;> split <;> first | rfl | omega

/-- A full mask guarantees explicit coverage. This is sufficient, while
a partial mask may instead require a checked default. -/
theorem all_fields (n mask index : Nat) (complete : mask = 2^n - 1) (field : index < n) :
    mask / 2^index % 2 = 1 := by
  have bit : mask.testBit index = true := by
    rw [complete, Nat.testBit_two_pow_sub_one]
    simp [field]
  simpa [Nat.testBit_eq_decide_div_mod_eq] using bit

/-- At each field an explicit value wins. Otherwise a missing default
prevents a completed record, so no uninitialized slot can be returned. -/
def initialized (supplied defaultValue : Option Word) : Option Word :=
  match supplied with
  | some v => some v
  | none => defaultValue

theorem field_initialized (supplied defaultValue : Option Word) (v : Word) :
    initialized supplied defaultValue = some v ↔
      supplied = some v ∨ (supplied = none ∧ defaultValue = some v) := by
  cases supplied <;> simp [initialized]

end Axiom.Native.Record
