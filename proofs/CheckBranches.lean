import Axiom.NativeBranches
import Axiom.NativeFlow
import Axiom.NativeSignatures

open Axiom.Native Axiom.Native.Linux

private def requireSome {α : Type} (x : Option α) (msg : String) : IO α :=
  match x with
  | some v => pure v
  | none => throw (IO.userError msg)

private def bit (b : Bool) := if b then 1 else 0

private def plan (p : Flow.Program) (arm : Bool) (path : String) : IO Unit := do
  let m ← requireSome (Signatures.parse (← IO.FS.readFile path)) "bad signatures"
  let f := m.flags
  let mut rows := m.rows
  let mut returns := 0
  let mut result := s!"{if arm then 2 else 1} {bit f.lists} {bit f.grids} {bit f.texts} {p.code.size}\n"
  for r in p.code do
    result := result ++ s!"{r.op} {r.a} {r.b}"
    if r.op == 11 then
      let row :: rest := rows | throw (IO.userError "short signatures")
      unless row.id == r.a && row.arity == r.b && returns == 0 do
        throw (IO.userError s!"mismatched entry {r.a}")
      rows := rest
      returns := row.returns
      result := result ++ s!" {bit (Lifetime.reclaim row.result)}"
    if r.op == 13 then
      if returns == 0 then throw (IO.userError "unexpected return")
      returns := returns - 1
    result := result.push '\n'
  unless rows.isEmpty && returns == 0 do throw (IO.userError "unused signatures")
  IO.print result

private def symbols (image : String) : IO (Array Nat) := do
  let out ← IO.Process.output {cmd := "nm", args := #["-n", image]}
  unless out.exitCode == 0 do throw (IO.userError "nm failed")
  let mut entries := Array.replicate 8192 0
  for line in out.stdout.splitOn "\n" do
    let [hex, "t", name] := line.splitOn " " | continue
    unless name.startsWith "AxFn" do continue
    let id ← requireSome (name.drop 4).toString.toNat? "bad symbol"
    unless id < entries.size && entries[id]! == 0 do throw (IO.userError "bad function ID")
    let mut address := 0
    for c in hex.toList do
      let n ← requireSome ("0123456789abcdef".toList.idxOf? c.toLower) "bad symbol address"
      address := 16 * address + n
    entries := entries.set! id address
  return entries

private def inspect (p : Flow.Program) (arm : Bool) (image layout : String) : IO Unit := do
  let data ← IO.FS.readBinFile image
  let field := fun pos width => requireSome (little data pos width) "short ELF"
  unless (← field 0 7) == 0x010102464c457f && (← field 18 2) == (if arm then 183 else 62)
      && (← field 32 8) == 64 && (← field 54 2) == 56 && (← field 56 2) == 8 do
    throw (IO.userError "unexpected ELF target or header")
  let rx := 64 + 3 * 56
  let start ← field (rx + 8) 8
  let stop := start + (← field (rx + 32) 8)
  unless (← field rx 4) == 1 && (← field (rx + 4) 4) == 5 &&
      (← field (rx + 16) 8) == start && stop ≤ data.size do throw (IO.userError "bad executable segment")
  let entries ← symbols image
  let first ← requireSome p.code[0]? "empty program"
  let base := entries[first.owner]!
  unless first.op == 11 && start ≤ base && base < stop do throw (IO.userError "bad first function")
  let lines ← IO.FS.lines layout
  unless lines.size == p.code.size + 1 do throw (IO.userError "wrong offset count")
  let mut sites := #[]
  let mut prev := base
  for line in lines do
    let offset ← requireSome line.toNat? "invalid offset"
    let here := base + offset
    unless prev ≤ here && here ≤ stop && (!arm || here % 4 == 0) do
      throw (IO.userError s!"invalid site {sites.size} at {here}")
    sites := sites.push here
    prev := here
  unless prev == stop do throw (IO.userError s!"layout ends at {prev}, expected {stop}")
  let mut functions := 0
  let mut edges := 0
  for pc in [:p.code.size] do
    let some r := p.code[pc]? | throw (IO.userError "missing row")
    let here := sites[pc]!
    if r.op == 11 then
      unless entries[r.a]! == here do throw (IO.userError s!"wrong entry AxFn{r.a} at {here}")
      functions := functions + 1
    unless r.op == 3 || r.op == 5 || r.op == 14 do continue
    let kind := if r.op == 14 then Transfer.call else if r.op == 3 then .zero else .jump
    let target := if kind == .call then Flow.entry p r.a else Flow.label p r.a
    let some dest := p.code[target]? | throw (IO.userError "missing target")
    unless dest.a == r.a && (if kind == .call then dest.op == 11 else dest.op == 4 && dest.owner == r.owner) do
      throw (IO.userError "incorrect target identity")
    let got ← requireSome (decodeTransfer data arm kind here) s!"wrong opcode at {here} (row {pc})"
    let expected := sites[target]!
    unless expected < stop && got == (expected : Int) do
      throw (IO.userError s!"wrong destination at {here} (row {pc}), decoded {got}, expected {expected}")
    edges := edges + 1
  unless functions > 0 && edges > 0 do throw (IO.userError "empty audit")
  IO.println s!"{image} checked {edges} direct transfers in {functions} functions"

def main (args : List String) : IO Unit := do
  let mode :: cpu :: flow :: rest := args | throw (IO.userError "expected mode CPU FLOW and files")
  unless cpu == "x86_64" || cpu == "aarch64" do throw (IO.userError "unknown target")
  let p ← requireSome (Flow.check (← IO.FS.readFile flow)) "invalid flow"
  match mode, rest with
  | "plan", [sig] => plan p (cpu == "aarch64") sig
  | "check", [image, offsets] => inspect p (cpu == "aarch64") image offsets
  | _, _ => throw (IO.userError "expected plan CPU FLOW SIG or check CPU FLOW ELF OFFSETS")
