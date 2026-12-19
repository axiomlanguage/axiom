import Axiom.NativeDarwin
import Axiom.Rests
import Lean

/-!
Run in proofs/ with AXIOM_DARWIN pointing to the comparison directory.
The byte loader is part of the trusted input boundary. It reads Mach-O
symbols without invoking a disassembler. Code bytes enter the kernel as
literal lists. The proofs below check them by reduction, without a
compiler-backed decision procedure.
-/
namespace Axiom.Native.Darwin
open Storage

private def requireBytes (ok : Bool) (reason : String) : IO Unit := do
  unless ok do throw (IO.userError reason)

private def readLE (data : ByteArray) (p w : Nat) : IO Nat := do
  requireBytes (p + w ≤ data.size) "truncated Mach-O field"
  let mut n := 0
  for i in [:w] do
    n := 256 * n + data[p+w-i-1]!.toNat
  return n

private def big32 (data : ByteArray) (p : Nat) : IO Nat := do
  requireBytes (p+4 ≤ data.size) "short universal header"
  let mut n := 0
  for i in [:4] do
    n := n * 256 + data[p+i]!.toNat
  return n

private def unpack (file : ByteArray) (cpu subtype : Nat) : IO ByteArray := do
  requireBytes ((← big32 file 0) == 0xcafebabe && (← big32 file 4) == 2) "expected two slices"
  let mut answer := none
  let mut cursor := 48
  for p in [8, 28] do
    let pos ← big32 file (p+8)
    let size ← big32 file (p+12)
    requireBytes (pos == cursor && size > 0 && pos % 8 == 0 && pos+size ≤ file.size &&
      (← big32 file (p+16)) == 3) "invalid universal slice"
    if (← big32 file p) == cpu then
      requireBytes (answer.isNone && (← big32 file (p+4)) == subtype) "invalid CPU selection"
      answer := some (file.extract pos (pos+size))
    cursor := pos + size
  requireBytes (cursor == file.size) "trailing object data"
  let some data := answer | throw (IO.userError "missing architecture")
  return data

private def functionBytes (path : System.FilePath) (arm large : Bool)
    (filetype : Nat) : IO CodeBytes := do
  let raw ← IO.FS.readBinFile path
  let data ← if filetype == 0 then
    unpack raw (if arm then 0x0100000c else 0x01000007) (if arm then 0 else 3)
  else pure raw
  let kind := if filetype == 0 then 1 else filetype
  let u32 := fun p => readLE data p 4
  let u64 := fun p => readLE data p 8
  let stride := if arm then 12 else 16
  let cpu := if arm then 0x0100000c else 0x01000007
  requireBytes ((← u32 0) == 0xfeedfacf && (← u32 4) == cpu && (← u32 12) == kind)
    s!"unexpected object header in {path}"
  let commands ← u32 16
  let limit := 32 + (← u32 20)
  requireBytes (limit ≤ data.size && commands ≤ (limit - 32) / 8) "invalid Mach-O command table"
  let mut p := 32
  let mut ordinal := 0
  let mut text := none
  let mut symbols := none
  for _ in [:commands] do
    let cmd ← u32 p
    let size ← u32 (p+4)
    requireBytes (8 ≤ size && p + size ≤ limit) "command crosses header"
    if cmd == 25 then
      let count ← u32 (p+64)
      requireBytes (size == 72 + 80 * count) "invalid LC_SEGMENT_64"
      for i in [:count] do
        let q := p + 72 + i*80
        ordinal := ordinal + 1
        if data.extract q (q+7) == "__text\x00".toUTF8 &&
            data.extract (q+16) (q+23) == "__TEXT\x00".toUTF8 then
          requireBytes text.isNone "two text sections"
          text := some (ordinal, ← u64 (q+32), ← u64 (q+40), ← u32 (q+48))
    if cmd == 2 then
      requireBytes (symbols.isNone && size == 24) "invalid LC_SYMTAB"
      symbols := some (← u32 (p+8), ← u32 (p+12), ← u32 (p+16), ← u32 (p+20))
    p := p + size
  requireBytes (p == limit) "command count mismatch"
  let some (idx, base, size, start) := text | throw (IO.userError "no code")
  let some (entries, count, strings, length) := symbols | throw (IO.userError "no symbol table")
  requireBytes (start ≥ limit && start+size ≤ data.size && entries+16*count ≤ data.size &&
    strings+length ≤ data.size) "table outside file"
  let name := if large then "extended" else "standard"
  let symbol := ("_$s7AxRange8" ++ name ++ "ySbs5Int64VF\x00").toUTF8
  let mut found := none
  for i in [:count] do
    let entry := entries + 16*i
    let pos ← u32 entry
    if pos+symbol.size ≤ length &&
        data.extract (strings+pos) (strings+pos+symbol.size) == symbol then
      requireBytes (found.isNone && data[entry+4]! == 15 && data[entry+5]!.toNat == idx)
        "expected one external definition in __text"
      let address ← u64 (entry+8)
      requireBytes (base ≤ address && address+stride ≤ base+size) "body outside text"
      if kind == 1 then
        requireBytes (size == stride*2 && address == base + (if large then stride else 0))
          "unexpected object layout"
      let offset := start + (address - base)
      found := some ((data.extract offset (offset+stride)).data.toList.map UInt8.toNat)
  let some code := found | throw (IO.userError s!"missing {name} in {path}")
  return code

open Lean Elab Term in
elab "darwinBytes " a:str s:str : term => do
  let some root ← IO.getEnv "AXIOM_DARWIN" | throwError "set AXIOM_DARWIN"
  let folder := System.FilePath.mk root / a.getString
  let files := [("direct.o", 1), ("reference.o", 1), ("libAxRange.dylib", 6), ("test-direct", 2),
    ("../current.o", 0), ("test-universal", 2)]
  let rows ← files.mapM fun (file, kind) => do
    let bytes ← functionBytes (folder / file) (a.getString == "arm64") (s.getString == "extended") kind
    Meta.mkListLit (mkConst ``Nat) (bytes.map mkNatLit)
  Meta.mkListLit (mkApp (mkConst ``List [levelZero]) (mkConst ``Nat)) rows

def observed : Target → Layout → List CodeBytes
  | .arm64, .standard => darwinBytes "arm64" "standard"
  | .arm64, .extended => darwinBytes "arm64" "extended"
  | .x86_64, .standard => darwinBytes "x86_64" "standard"
  | .x86_64, .extended => darwinBytes "x86_64" "extended"

theorem agreement (cpu : Target) (s : Layout) :
    let rows := observed cpu s
    rows.length = 6 ∧ rows.all (fun code => code == rows.headD []) = true ∧
      rows.all (fun code => decide (decode cpu code = some (intended cpu (words s)))) = true := by
  cases cpu <;> cases s <;> decide

theorem certified (cpu : Target) (s : Layout) (code : CodeBytes) (mem : code ∈ observed cpu s) :
    decode cpu code = some (intended cpu (words s)) := by
  exact of_decide_eq_true (List.all_eq_true.mp (agreement cpu s).2.2 code mem)

theorem binary_result (cpu : Target) (s : Layout) (code : CodeBytes) (mem : code ∈ observed cpu s)
    (ctx : Context) (i : Word) :
    execute cpu code ctx i = some (returned ctx (containsIndex s i)) :=
  source_to_bytes cpu s code (certified cpu s code mem) ctx i

/- The independent source reader accepts just the declaration shapes in
domains.ax. Read the lower and upper endpoints from the file. Reject an
extra declaration or a change in a comparison, field or return path.
The proof makes no assumptions about the production source parser. -/
structure DomainSource where
  lower : Nat
  standard : Nat
  extended : Nat
  deriving DecidableEq

def sourceLines (text : String) : List String :=
  ((text.splitOn "\n").map (fun line => line.trimAscii.toString)).filter
    (fun line => !line.isEmpty && !line.startsWith "//")

def readDomain (lines : List String) : Option DomainSource := do
  let ["IndexDomain { name: Text, words: Integer }",
       "containsIndex: (IndexDomain, Integer) -> Bool ! {} = {",
       "(domain, index) in (IndexDomain, Integer) => {", predicate, "}", "}",
       "domains: Bool -> List(IndexDomain) ! {} = {", "extended in Bool => {", small, large,
       "if extended { return [small, large] }", "return [small]", "}", "}"] := lines | none
  let ["return", "index", ">=", lower, "and", "index", "<", "domain.words"] :=
    predicate.splitOn " " | none
  let ["let", "small", "=", "IndexDomain(name:", "\"standard\",", "words:", a] :=
    small.splitOn " " | none
  let ["let", "large", "=", "IndexDomain(name:", "\"extended\",", "words:", b] :=
    large.splitOn " " | none
  guard (a.endsWith ")" && b.endsWith ")")
  return ⟨← lower.toNat?, ← (a.dropEnd 1).toString.toNat?, ← (b.dropEnd 1).toString.toNat?⟩

def domainResult (domain : DomainSource) (s : Layout) (i : Word) : Bool :=
  let bound := match s with
    | .standard => domain.standard
    | .extended => domain.extended
  decide (domain.lower ≤ i.toInt ∧ i.toInt < bound)

-- As with the Mach-O reader, elaborate the input to literal data.
-- Only a complete parse yields a domain. The kernel independently
-- checks the numeric bounds and their effect on all input words.
open Lean Elab Term in
elab "sourceDomains" : term => do
  let text ← IO.FS.readFile "../compiler/targets/domains.ax"
  let some d := readDomain (sourceLines text) | throwError "unsupported Axiom domain program"
  return mkApp3 (mkConst ``DomainSource.mk) (mkNatLit d.lower)
    (mkNatLit d.standard) (mkNatLit d.extended)

def program : DomainSource := sourceDomains

theorem program_check : program = ⟨0, 1048576, 2097152⟩ := by rfl

theorem actual_program (cpu : Target) (s : Layout) (code : CodeBytes) (mem : code ∈ observed cpu s)
    (ctx : Context) (i : Word) :
    execute cpu code ctx i =
      some (returned ctx (domainResult program s i)) := by
  rw [program_check, binary_result cpu s code mem]
  cases s <;> rfl

theorem byte_values (cpu : Target) (s : Layout) :
    (observed cpu s).all (fun code => code.all (fun byte => decide (byte < 256))) = true := by
  cases cpu <;> cases s <;> decide

/-- Changing any number of bytes cannot preserve this particular
certificate, even if all versions are changed together. -/
theorem altered (cpu : Target) (s : Layout) (original changed : CodeBytes)
    (mem : original ∈ observed cpu s) (bytes : ∀ x ∈ changed, x < 256)
    (different : original ≠ changed) :
    decode cpu changed ≠ some (intended cpu (words s)) := by
  intro accepted
  have good : ∀ x ∈ original, x < 256 := by
    intro x hx
    have ok := List.all_eq_true.mp (byte_values cpu s) original mem
    exact of_decide_eq_true (List.all_eq_true.mp ok x hx)
  exact different (unique_bytes cpu original changed _ good bytes (certified cpu s original mem) accepted)

#rests_on_nothing_assumed agreement certified binary_result program_check actual_program byte_values altered

end Axiom.Native.Darwin
