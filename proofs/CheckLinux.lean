import Axiom.NativeLinux
import Axiom.Rests
import Lean

/-!
# Check both directly emitted Linux compilers

AXIOM_SLOTS contains arm64/axiomc and x86_64/axiomc. The reader imports
the ELF identity, entry address, all eight program headers and the
symbol offsets for cells, lists, grids and text as literals. Trust file IO, this
reader and nm for the observations. Check the layout in the kernel.
-/
namespace Axiom.Native.Linux

structure Observation where
  identity : List Nat
  pc : Nat
  headers : List Nat
  cells : Nat
  counter : Nat
  lists : Nat
  pools : List Nat

private def little (bytes : ByteArray) (offset width : Nat) : IO Nat := do
  if offset + width > bytes.size then throw (IO.userError "short ELF header")
  let mut value := 0
  for j in [:width] do value := value * 256 + bytes[offset + width - 1 - j]!.toNat
  return value

private def address (lines : List String) (name : String) : IO Nat := do
  let [row] := lines.filter (·.endsWith (" " ++ name))
    | throw (IO.userError s!"missing or repeated {name}")
  let number := row.takeWhile (· != ' ')
  let mut n := 0
  for c in number.toString.toList do
    let some v := "0123456789abcdef".toList.idxOf? c.toLower
      | throw (IO.userError "invalid symbol offset")
    n := n * 16 + v
  return n

open Lean Elab Term in
elab "linuxObservation " arch:str : term => do
  let some folder ← IO.getEnv "AXIOM_SLOTS" | throwError "set AXIOM_SLOTS"
  let path := System.FilePath.mk folder / arch.getString / "axiomc"
  let data ← IO.FS.readBinFile path
  let word := fun p => little data p 4
  let wide := fun p => little data p 8
  let identity := [← word 0, ← word 4, ← little data 16 2, ← little data 18 2,
    ← word 20, ← wide 32, ← little data 52 2, ← little data 54 2, ← little data 56 2]
  let mut headers := []
  for n in [:8] do
    let p := 64 + n * 56
    headers := headers ++ [← word p, ← word (p + 4), ← wide (p + 8), ← wide (p + 16),
      ← wide (p + 24), ← wide (p + 32), ← wide (p + 40), ← wide (p + 48)]
  let out ← IO.Process.output {cmd := "nm", args := #[path.toString]}
  if out.exitCode != 0 then throwError "nm failed"
  let symbol := address (out.stdout.splitOn "\n")
  let pools := [← symbol "AxGridCount", ← symbol "AxGridMeta", ← symbol "AxGridData",
    ← symbol "AxTextState", ← symbol "AxTextPool"]
  return mkApp7 (mkConst ``Observation.mk) (toExpr identity) (mkNatLit (← wide 24))
    (toExpr headers) (mkNatLit (← symbol "AxCells")) (mkNatLit (← symbol "AxListCount"))
    (mkNatLit (← symbol "AxLists")) (toExpr pools)

def sample : Target → Observation
  | .x86_64 => linuxObservation "x86_64"
  | .arm64 => linuxObservation "arm64"

-- The two lengths are extracted from the read-only and executable
-- PT_LOAD entries. Every other layout field is determined by them.
def plan (cpu : Target) : Image :=
  ⟨cpu, (sample cpu).headers[21]!, (sample cpu).headers[29]!⟩

def machine : Target → Nat
  | .arm64 => 183
  | .x86_64 => 62

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem loaded (cpu : Target) :
    (sample cpu).identity = [0x464c457f, 0x10102, 3, machine cpu, 1, 64, 64, 56, 8] ∧
    (sample cpu).pc = (plan cpu).entry ∧
    (sample cpu).headers = (plan cpu).compilerSegments ∧
    (sample cpu).cells = (plan cpu).cells ∧
    (sample cpu).counter = (plan cpu).lists .extended ∧
    (sample cpu).lists = (plan cpu).lists .extended + 8 ∧
    (sample cpu).pools = [(plan cpu).gridCount, (plan cpu).gridMeta, (plan cpu).gridData,
      (plan cpu).textState, (plan cpu).textPool] ∧
    (sample cpu).headers[35]! + (sample cpu).headers[38]! = (plan cpu).storageEnd ∧
    (sample cpu).headers[35]! + (sample cpu).headers[37]! = (sample cpu).cells ∧
    2624 ≤ (plan cpu).constants ∧ (sample cpu).pc < (plan cpu).codeEnd := by
  cases cpu <;> decide +kernel

theorem actual_storage (cpu : Target) (slide : Nat) (base index atWord : Word)
    (lane : Fin 8) (placed : base.toNat = slide + (sample cpu).cells)
    (fits : Storage.Fits .extended base)
    (ok : Storage.address .extended cpu base index = some atWord) :
    slide + (plan cpu).codeEnd ≤ atWord.toNat + lane.val ∧
    slide + (sample cpu).cells ≤ atWord.toNat + lane.val ∧
    atWord.toNat + lane.val < slide + (sample cpu).counter := by
  obtain ⟨_, _, _, cells, counter, _⟩ := loaded cpu
  rw [cells] at placed
  rw [cells, counter]
  exact cell_separation (plan cpu) .extended slide base index atWord lane placed fits ok

#rests_on_nothing_assumed loaded actual_storage

end Axiom.Native.Linux
