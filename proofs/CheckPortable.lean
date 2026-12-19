import Axiom.NativeWebAssembly
import Axiom.Rests
import Lean

/-!
# Check the actual memory and literal declarations

AXIOM_WASM contains axiomc.wasm, fibonacci.wasm and temperature.wasm.
The reader extracts the entire memory section and the prefix of the
only data segment. The kernel checks their bytes against the layout.
Trust the section reader and file selection. The result does not identify
the program by its code or verify general WebAssembly execution.
-/

namespace Axiom.Native.WebAssembly

structure Observed where
  memory : List Nat
  header : List Nat
  payloadSize : Nat

private def readNat (data : ByteArray) (pos : Nat) : IO (Nat × Nat) := do
  let mut value := 0
  for i in [:5] do
    let some byte := data[pos+i]? | throw (IO.userError "short section field")
    value := value + byte.toNat % 128 * 128^i
    if byte.toNat < 128 then return (value, pos+i+1)
  throw (IO.userError "invalid section field")

private def extract (data : ByteArray) (start stop : Nat) :=
  ((data.extract start stop).data.toList.map UInt8.toNat)

private def observe (data : ByteArray) : IO Observed := do
  if extract data 0 8 != [0,97,115,109,1,0,0,0] then throw (IO.userError "module header")
  let mut pos := 8
  let mut memory := []
  let mut header := []
  let mut payload := 0
  while pos < data.size do
    let id := data[pos]!.toNat
    let (size, first) ← readNat data (pos+1)
    let stop := first + size
    if stop > data.size then throw (IO.userError "short section")
    if id == 5 then
      if !memory.isEmpty || size > 16 then throw (IO.userError "memory section")
      memory := extract data pos stop
    if id == 11 then
      if !header.isEmpty || first+3 > stop then throw (IO.userError "data section")
      let (_, afterAddress) ← readNat data (first+3)
      let (_, start) ← readNat data (afterAddress+1)
      if start > stop then throw (IO.userError "short data declaration")
      header := extract data pos start
      payload := stop - start
    pos := stop
  return ⟨memory, header, payload⟩

open Lean Elab Term in
elab "wasmFields " name:str : term => do
  let some folder ← IO.getEnv "AXIOM_WASM" | throwError "set AXIOM_WASM"
  let data ← IO.FS.readBinFile (System.FilePath.mk folder / name.getString)
  let fields ← observe data
  return mkApp3 (mkConst ``Observed.mk) (toExpr fields.memory) (toExpr fields.header)
    (mkNatLit fields.payloadSize)

inductive Example where
  | compiler | scalar | temperature

def observed : Example → Observed
  | .compiler => wasmFields "axiomc.wasm"
  | .scalar => wasmFields "fibonacci.wasm"
  | .temperature => wasmFields "temperature.wasm"

def plan (e : Example) : Layout :=
  let n := (observed e).payloadSize
  match e with
  | .compiler => ⟨2097152, true, n, false, false, false⟩
  | .scalar => ⟨0, false, n, false, false, false⟩
  | .temperature => ⟨0, true, n, true, true, true⟩

def memoryBytes (s : Layout) : List Nat :=
  let body := [1,1] ++ leb false s.pages ++ leb false s.pages
  [5] ++ leb false body.length ++ body

def dataBytes (s : Layout) : List Nat :=
  let body := [1,0,65] ++ leb true s.texts ++ [11] ++ leb false s.literals
  [11] ++ leb false (body.length + s.literals) ++ body

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem declarations (e : Example) :
    (plan e).valid ∧ (observed e).memory = memoryBytes (plan e) ∧
    (observed e).header = dataBytes (plan e) ∧
    (plan e).pages = (match e with | .scalar => 0 | .temperature => 404 | .compiler => 390) := by
  unfold Layout.valid
  cases e <;> decide +kernel

theorem literal_range (e : Example) :
    (observed e).header = dataBytes (plan e) ∧
    (plan e).texts + (observed e).payloadSize ≤ (plan e).maps ∧
    (plan e).maps ≤ (plan e).pages * 65536 ∧ (plan e).pages * 65536 < 2^32 := by
  obtain ⟨valid, _, header, _⟩ := declarations e
  have regions := partition _ valid
  have same : (observed e).payloadSize = (plan e).literals := by cases e <;> rfl
  exact ⟨header, by omega, by omega, by omega⟩

theorem compiler_capacity (pages : Nat) :
    390 ≤ pages ↔ 25165824 + (observed .compiler).payloadSize ≤ pages * 65536 := by
  obtain ⟨valid, _, _, count⟩ := declarations .compiler
  have h := capacity_iff _ valid pages
  rw [count] at h
  exact h

#rests_on_nothing_assumed declarations literal_range compiler_capacity

end Axiom.Native.WebAssembly
