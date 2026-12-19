import Axiom.NativeMemory

/-!
# Direct Linux image layout

The ELF writer gives file bytes and virtual addresses the same offset.
The loader may slide the whole mapping. It must preserve permissions and
supply the requested allocation. Library calls, the OS and the instruction
selectors that produced the fragments are outside these layout proofs.
-/
namespace Axiom.Native.Linux

-- One block takes three octets to four sextets. The encoder carries
-- 2 and 4 bits after the first and second bytes. The decoder carries
-- 6, 4 and 2 after successive digits. A short final block pads only
-- the last digit with zero bits.
theorem fragment_block (a b c : Nat) (ha : a < 256) (hb : b < 256) (hc : c < 256) :
    let x := a / 4
    let y := (a % 4 * 256 + b) / 16
    let z := (b % 16 * 256 + c) / 64
    let w := c % 64
    let p := x * 64 + y
    let q := p % 16 * 64 + z
    x < 64 ∧ y < 64 ∧ z < 64 ∧ w < 64 ∧
    p / 16 = a ∧ q / 4 = b ∧ q % 4 * 64 + w = c := by
  dsimp
  omega

theorem fragment_tail (a b : Nat) (ha : a < 256) (hb : b < 256) :
    let x := a / 4
    let p := x * 64 + a % 4 * 16
    let q := x * 64 + (a % 4 * 256 + b) / 16
    let r := q % 16 * 64 + b % 16 * 4
    x < 64 ∧ a % 4 * 16 < 64 ∧ b % 16 * 4 < 64 ∧
    p / 16 = a ∧ p % 16 = 0 ∧ q / 16 = a ∧ r / 4 = b ∧ r % 4 = 0 := by
  dsimp
  omega

-- At most one octet is produced by the next digit. Even the final
-- write is strictly below the first directory entry.
theorem fragment_window {n i : Nat} (limit : n ≤ 48000) (read : i < n) :
    74000 + (i * 6) / 8 < 110000 ∧ 74000 + (n * 6) / 8 ≤ 110000 := by
  omega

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
-- before the implicit zero fill. A compiler uses cells, lists, grids
-- and joined text. These offsets follow linuxStorage in linux-image.ax.
def segment (kind flags start size memory alignment : Nat) : List Nat :=
  [kind, flags, start, start, start, size, memory, alignment]

def Image.gridCount (i : Image) := i.lists .extended + 8 + 8388608
def Image.gridMeta (i : Image) := i.gridCount + 16
def Image.gridData (i : Image) := i.gridMeta + 32768 * 32
def Image.textState (i : Image) := i.gridData + 1048576 * 8
def Image.textPool (i : Image) := i.textState + 16 + 32768 * 8
def Image.storageEnd (i : Image) := i.textPool + 8388608

theorem pool_bounds (i : Image) (slot cell lane byte : Nat)
    (hs : slot < 32768) (hc : cell < 1048576) (hl : lane < 8) (hb : byte < 8388608) :
    i.lists .extended + 8 + byte < i.gridCount ∧
    i.gridMeta + slot * 32 + 31 < i.gridData ∧
    i.gridData + cell * 8 + lane < i.textState ∧
    i.textState + 16 + slot * 8 + 7 < i.textPool ∧
    i.textPool + byte < i.storageEnd := by
  unfold Image.storageEnd Image.textPool Image.textState Image.gridData Image.gridMeta Image.gridCount
  omega

def Image.compilerSegments (i : Image) : List Nat :=
  let block := page i.cpu
  let interp := match i.cpu with | .arm64 => 27 | .x86_64 => 28
  let dataFile := block + 72
  let dataMem := i.storageEnd - i.data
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
