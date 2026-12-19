import Axiom.NativeMemory

/-!
# Direct Linux image layout

The ELF writer gives file bytes and virtual addresses the same offset.
The loader may slide the whole mapping. It must preserve permissions and
supply the requested allocation. Library calls, the OS and the instruction
selectors that produced the fragments are outside these layout proofs.
-/
namespace Axiom.Native.Linux

def page : Target → Nat
  | .arm64 => 65536
  | .x86_64 => 4096

def align (n block : Nat) := n + (block - n % block) % block

theorem aligned (cpu : Target) (n : Nat) :
    n ≤ align n (page cpu) ∧ align n (page cpu) < n + page cpu ∧
    align n (page cpu) % page cpu = 0 := by
  cases cpu <;> simp only [align, page] <;> omega

-- The first read-write page contains the dynamic vector and import
-- slots. The loader can seal all of it without touching the cell store.
structure Image where
  cpu : Target
  constants : Nat
  code : Nat

def Image.entry (i : Image) := align i.constants (page i.cpu)
def Image.codeEnd (i : Image) := i.entry + i.code
def Image.data (i : Image) := align i.codeEnd (page i.cpu)
def Image.variables (i : Image) := i.data + page i.cpu
def Image.cells (i : Image) := i.variables + 72
def Image.lists (i : Image) (s : Storage.Layout) := i.cells + Storage.bytes s

theorem regions (i : Image) :
    i.constants ≤ i.entry ∧ i.entry ≤ i.codeEnd ∧ i.codeEnd ≤ i.data ∧
    i.data + 192 ≤ i.data + 256 ∧ i.data + 256 + 21 * 8 ≤ i.variables ∧
    i.variables < i.cells ∧ i.cells % 8 = 0 := by
  have p := aligned i.cpu i.constants
  have q := aligned i.cpu i.codeEnd
  have big : page i.cpu ≥ 4096 := by cases i.cpu <;> decide
  have multiple : i.data % 8 = 0 := by
    unfold Image.data
    have h := q.2.2
    cases hc : i.cpu <;> rw [hc] at h <;> simp only [page] at * <;> omega
  have even : page i.cpu % 8 = 0 := by cases i.cpu <;> decide
  refine ⟨p.1, Nat.le_add_right _ _, q.1, by omega, ?_, ?_, ?_⟩
  · unfold Image.variables
    omega
  · unfold Image.cells
    omega
  · unfold Image.cells Image.variables
    rw [Nat.add_mod, Nat.add_mod i.data, multiple, even]

-- The full last cell ends before the first counter, for either
-- storage profile, at every slide where the allocation fits.
theorem cell_separation (i : Image) (s : Storage.Layout)
    (slide : Nat) (base index atWord : Word) (lane : Fin 8)
    (placed : base.toNat = slide + i.cells)
    (fits : Storage.Fits s base)
    (ok : Storage.address s i.cpu base index = some atWord) :
    slide + i.codeEnd ≤ atWord.toNat + lane.val ∧
    slide + i.variables + 72 ≤ atWord.toNat + lane.val ∧
    atWord.toNat + lane.val < slide + i.lists s := by
  have h := Storage.in_allocation s i.cpu base index atWord fits ok lane
  have r := regions i
  unfold Image.lists
  unfold Image.cells at *
  omega

theorem import_slot (i : Image) (id : Nat) (h : 1 ≤ id ∧ id ≤ 21) :
    let slot := i.data + 256 + 8 * (id - 1)
    i.data + 192 ≤ slot ∧ slot + 7 < i.variables := by
  have r := regions i
  dsimp only
  omega

-- The two 32-bit and six 64-bit fields in each entry are read in order
-- from an actual executable by CheckLinux.lean. File length stops
-- before the implicit zero fill. A compiler uses cells and lists.
def segment (kind flags start size memory alignment : Nat) : List Nat :=
  [kind, flags, start, start, start, size, memory, alignment]

def Image.compilerSegments (i : Image) : List Nat :=
  let block := page i.cpu
  let interp := match i.cpu with | .arm64 => 27 | .x86_64 => 28
  let dataFile := block + 72
  let dataMem := dataFile + Storage.bytes .extended + 8 + 8388608
  segment 6 4 64 448 448 8 ++
  segment 3 4 512 interp interp 1 ++
  segment 1 4 0 i.constants i.constants block ++
  segment 1 5 i.entry i.code i.code block ++
  segment 1 6 i.data dataFile dataMem block ++
  segment 2 6 i.data 192 192 8 ++
  segment 1685382481 6 0 0 0 16 ++
  segment 1685382482 4 i.data block block 1

-- The accepted inputs of linuxSigned have an exact signed inverse.
def encode (half displacement : Int) := (displacement + 2 * half) % (2 * half)
def signed (half field : Int) := if field ≥ half then field - 2 * half else field

theorem intel (site destination : Int)
    (lo : -(2^31) ≤ destination - site - 4) (hi : destination - site - 4 < 2^31) :
    let field := encode (2^31) (destination - site - 4)
    0 ≤ field ∧ field < 2^32 ∧ site + 4 + signed (2^31) field = destination := by
  simp only [encode, signed]
  split <;> omega

theorem arm (site destination : Int)
    (lo : -(2^27) ≤ destination - site) (hi : destination - site < 2^27)
    (multiple : (destination - site) % 4 = 0) :
    let field := encode (2^27) (destination - site) / 4
    0 ≤ field ∧ field < 2^26 ∧ site + 4 * signed (2^25) field = destination := by
  simp only [encode, signed]
  split <;> omega

theorem arm_conditional (site destination : Int)
    (lo : -(2^20) ≤ destination - site) (hi : destination - site < 2^20)
    (multiple : (destination - site) % 4 = 0) :
    let field := encode (2^20) (destination - site) / 4
    0 ≤ field ∧ field < 2^19 ∧ site + 4 * signed (2^18) field = destination := by
  simp only [encode, signed]
  split <;> omega

end Axiom.Native.Linux
