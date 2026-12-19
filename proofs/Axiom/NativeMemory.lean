/-!
# Which memory a native Axiom program can reach

`compiler/arm.ax` and `compiler/x86.ax` use an unsigned bound before a
scaled load or store. The index may be any signed integer that fits in
64 bits. A cell has no operations that turn its contents into a pointer.

We model effective addresses in bits, and memory as words at their starting
addresses. The loader must supply an aligned, contiguous, disjoint allocation
of 8 MiB by default or 16 MiB with extended storage. The proofs do not
cover the assembler, linker, OS, runtime calls, unaligned accesses by
other code or concurrency.
-/

namespace Axiom.Native

abbrev Word := BitVec 64

inductive Target where
  | arm64 | x86_64

abbrev Memory := Nat → Word

def written {α : Type} [DecidableEq α] (m : α → Word) (a : α) (v : Word) : α → Word :=
  fun p => if p = a then v else m p

namespace Storage

inductive Layout where
  | standard | extended
  deriving DecidableEq

def words : Layout → Nat
  | .standard => 1048576
  | .extended => 2097152

def bytes (s : Layout) := words s * 8

def armImmediate : Layout → Nat
  | .standard => 256
  | .extended => 512

theorem capacity (s : Layout) :
    1048576 ≤ words s ∧ words s ≤ 2097152 ∧
    armImmediate s * 4096 = words s ∧ bytes s = words s * 8 := by
  cases s <;> decide

abbrev Cell (s : Layout) := Fin (words s)
abbrev Cells (s : Layout) := Cell s → Word

/-- A source-level signed subscript. Only this map can construct a cell
from an arbitrary word. -/
def subscript (s : Layout) (i : Word) : Option (Cell s) :=
  if h : 0 ≤ i.toInt ∧ i.toInt < words s then
    some ⟨i.toInt.toNat, by omega⟩
  else none

/-- Unsigned comparison catches both ends, including negative inputs. -/
theorem unsigned_guard (s : Layout) (i : Word) :
    i.toNat < words s ↔ 0 ≤ i.toInt ∧ i.toInt < words s := by
  have := i.isLt
  have := capacity s
  rw [BitVec.toInt_eq_toNat_cond]
  split <;> omega

/-- What the two instruction sequences compute, including word wrapping.
ARM compares with the selected immediate shifted left by 12.
x86 compares with the immediate bound and uses a scale of eight. -/
def address (s : Layout) (target : Target) (base i : Word) : Option Word :=
  match target with
  | .arm64 =>
    if i ≥ (BitVec.ofNat 64 (armImmediate s) <<< 12) then none else some (base + (i <<< 3))
  | .x86_64 =>
    if i ≥ BitVec.ofNat 64 (words s) then none else some (base + i * 8#64)

/-- Represent each cell by the start of its eight bytes. -/
def start (s : Layout) (base : Word) (c : Cell s) : Nat := base.toNat + c.val * 8

/-- The allocation ends at or below the end of the address space. -/
def Fits (s : Layout) (base : Word) : Prop := base.toNat + bytes s ≤ 2 ^ 64

/-- The actual addresses, read back as unbounded numbers, are precisely
the permitted ones. A failing guard produces no address. -/
theorem address_exact (s : Layout) (target : Target) (base i : Word) (fits : Fits s base) :
    (address s target base i).map BitVec.toNat = (subscript s i).map (start s base) := by
  have guard := unsigned_guard s i
  have := capacity s
  have armBound : BitVec.ofNat 64 (armImmediate s) <<< 12 = BitVec.ofNat 64 (words s) := by cases s <;> decide
  have xBound : (BitVec.ofNat 64 (words s)).toNat = words s := by cases s <;> decide
  have scale : (8#64).toNat = 8 := by decide
  unfold Fits bytes at fits
  by_cases h : i.toNat < words s
  · have signed := BitVec.toInt_eq_toNat_of_lt (x := i) (by omega)
    have ok : ¬ i ≥ BitVec.ofNat 64 (words s) := by rw [ge_iff_le, BitVec.le_def, xBound]; omega
    have mult : i.toNat * 8 < 2^64 := by omega
    have plus : base.toNat + i.toNat * 8 < 2^64 := by omega
    rw [subscript, dif_pos (guard.mp h)]
    cases target <;>
      simp only [address, armBound, if_neg ok, Option.map_some, start, signed, Int.toNat_natCast, BitVec.toNat_add,
        BitVec.toNat_shiftLeft, Nat.shiftLeft_eq, BitVec.toNat_mul, scale,
        show 2^3 = 8 by decide, Nat.mod_eq_of_lt mult, Nat.mod_eq_of_lt plus]
  · have bad : i ≥ BitVec.ofNat 64 (words s) := by rw [ge_iff_le, BitVec.le_def, xBound]; omega
    cases target <;>
      simp only [address, armBound, if_pos bad, subscript, dif_neg (mt guard.mpr h),
        Option.map_none]

/-- A proved source offset can be used directly without redoing the
signed-word conversion for each table. -/
theorem indexed (s : Layout) (t : Target) (base : Word) (fits : Fits s base)
    (k : Nat) (bound : k < words s) :
    (address s t base (BitVec.ofNat 64 k)).map BitVec.toNat = some (base.toNat + k * 8) ∧
    base.toNat + k * 8 + 7 < base.toNat + bytes s := by
  have := capacity s
  have size : (BitVec.ofNat 64 k).toNat = k := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  have signed := BitVec.toInt_eq_toNat_of_lt (x := BitVec.ofNat 64 k) (by omega)
  rw [address_exact s t _ _ fits, subscript, dif_pos (by omega)]
  simp only [Option.map_some, start, signed, size, Int.toNat_natCast, bytes]
  exact ⟨trivial, by omega⟩

/-- Every byte touched, including the last byte of the last cell, lies in
the allocation. Code, control data and other allocations outside it are
unreachable through cell operations. -/
theorem in_allocation (s : Layout) (target : Target) (base i a : Word) (fits : Fits s base)
    (ok : address s target base i = some a) (byte : Fin 8) :
    base.toNat ≤ a.toNat + byte.val ∧
    a.toNat + byte.val < base.toNat + bytes s ∧
    a.toNat + byte.val < 2 ^ 64 := by
  have exactAddress := address_exact s target base i fits
  rw [ok] at exactAddress
  cases h : subscript s i with
  | none => simp [h] at exactAddress
  | some c =>
    simp only [h, Option.map_some, Option.some.injEq, start] at exactAddress
    unfold Fits bytes at fits
    unfold bytes
    omega

/-- Distinct cells cannot share even one byte. -/
theorem separate_bytes (s : Layout) (base : Word) (i j : Cell s) (b c : Fin 8)
    (same : start s base i + b.val = start s base j + c.val) : i = j ∧ b = c := by
  unfold start at same
  constructor <;> apply Fin.ext <;> omega

/-- The region is aligned if its base is. -/
theorem aligned (s : Layout) (base : Word) (i : Cell s) (ok : base.toNat % 8 = 0) :
    start s base i % 8 = 0 := by
  unfold start
  omega

/-- A word-addressed view of machine memory indexed by byte offset. -/
def view (s : Layout) (base : Word) (m : Memory) : Cells s := fun i => m (start s base i)

theorem read_after_write (s : Layout) (m : Cells s) (i : Cell s) (v : Word) :
    written m i v i = v := by simp [written]

theorem write_is_local (s : Layout) (m : Cells s) (i j : Cell s) (v : Word) (different : j ≠ i) :
    written m i v j = m j := by simp [written, different]

/-- Looking at all cells after a machine store gives exactly one update
to the original map, with no aliasing. -/
theorem store_exact (s : Layout) (base : Word) (m : Memory) (i : Cell s) (v : Word) :
    view s base (written m (start s base i) v) = written (view s base m) i v := by
  funext j
  have same : start s base j = start s base i ↔ j = i := by
    constructor
    · intro eq
      apply Fin.ext
      unfold start at eq
      omega
    · rintro rfl
      rfl
  simp only [view, written, same]

/-- A successful store leaves every word outside the allocation unchanged. -/
theorem outside_unchanged (s : Layout) (target : Target) (base i a v : Word) (fits : Fits s base)
    (ok : address s target base i = some a) (m : Memory) (p : Nat)
    (outside : p < base.toNat ∨ base.toNat + bytes s ≤ p) :
    written m a.toNat v p = m p := by
  have inside := in_allocation s target base i a fits ok 0
  simp at inside
  exact if_neg (by omega)

theorem last_cell (s : Layout) (t : Target) (base : Word) (fits : Fits s base) :
    (address s t base (BitVec.ofNat 64 (words s - 1))).map BitVec.toNat =
      some (base.toNat + bytes s - 8) ∧
    address s t base (BitVec.ofNat 64 (words s)) = none ∧
    address s t base (-1#64) = none := by
  constructor
  · have := capacity s
    rw [(indexed s t base fits _ (by omega)).1, bytes]
    congr 1
    omega
  · cases t <;> cases s <;> simp [address, words, armImmediate] <;> decide

end Storage

/- The existing machine and compiler proofs specialize to the default layout. -/
abbrev Cell := Fin 1048576
abbrev Cells := Cell → Word

def subscript (i : Word) : Option Cell :=
  if h : 0 ≤ i.toInt ∧ i.toInt < 1048576 then
    some ⟨i.toInt.toNat, by omega⟩
  else none

def start (base : Word) (i : Cell) := base.toNat + i.val * 8
def Fits (base : Word) := base.toNat + 8388608 ≤ 2^64
def address := Storage.address .standard
def view (base : Word) (m : Memory) : Cells := fun i => m (start base i)

theorem unsigned_guard (i : Word) :
    i.toNat < 1048576 ↔ 0 ≤ i.toInt ∧ i.toInt < 1048576 :=
  Storage.unsigned_guard .standard i

theorem address_exact (target : Target) (base i : Word) (fits : Fits base) :
    (address target base i).map BitVec.toNat = (subscript i).map (start base) :=
  Storage.address_exact .standard target base i fits

theorem in_allocation (target : Target) (base i a : Word) (fits : Fits base)
    (ok : address target base i = some a) (byte : Fin 8) :
    base.toNat ≤ a.toNat + byte.val ∧
    a.toNat + byte.val < base.toNat + 8388608 ∧
    a.toNat + byte.val < 2 ^ 64 :=
  Storage.in_allocation .standard target base i a fits ok byte

theorem separate_bytes (base : Word) (i j : Cell) (b c : Fin 8)
    (same : start base i + b.val = start base j + c.val) : i = j ∧ b = c :=
  Storage.separate_bytes .standard base i j b c same

theorem aligned (base : Word) (i : Cell) (ok : base.toNat % 8 = 0) :
    start base i % 8 = 0 :=
  Storage.aligned .standard base i ok

theorem read_after_write (m : Cells) (i : Cell) (v : Word) :
    written m i v i = v :=
  Storage.read_after_write .standard m i v

theorem write_is_local (m : Cells) (i j : Cell) (v : Word) (different : j ≠ i) :
    written m i v j = m j :=
  Storage.write_is_local .standard m i j v different

theorem store_exact (base : Word) (m : Memory) (i : Cell) (v : Word) :
    view base (written m (start base i) v) = written (view base m) i v :=
  Storage.store_exact .standard base m i v

theorem outside_unchanged (target : Target) (base i a v : Word) (fits : Fits base)
    (ok : address target base i = some a) (m : Memory) (p : Nat)
    (outside : p < base.toNat ∨ base.toNat + 8388608 ≤ p) :
    written m a.toNat v p = m p :=
  Storage.outside_unchanged .standard target base i a v fits ok m p outside

end Axiom.Native
