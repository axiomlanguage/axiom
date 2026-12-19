import Axiom.NativeSignatures

/- Run on the nested fixture from compiler/test-lifetime.sh.
   The altered listings stay in memory and are never assembled. -/

open Axiom.Native.Guards Axiom.Native.Guards.Frames
open Axiom.Native.Signatures Axiom.Native.Lifetime

private def ensure (ok : Bool) (what : String) : IO Unit := do
  unless ok do throw (IO.userError what)

/-- Replace the whole policy, including every early return. The original
frame-only check should still accept the result. -/
private def swap (p : Platform) (flags : Pools) (row : Row) (f : Lines) : Lines :=
  let old := reclaim row.result
  let ending := epilogue p flags old
  let rest := f.tail.drop (start p flags row).length
  let body := (pieces rest).flatMap fun piece =>
    if piece.getLastD "" == "    ret" then
      piece.take (piece.length - ending.length) ++ epilogue p flags (!old)
    else piece
  label row :: (prologue p flags row.arity (!old) ++ body)

private def malformed : List String :=
  let header := "AxiomFrames 1 0 0 0\n"
  let entry := "302 1 301 0 0 0 1\n"
  let good := header ++ entry
  ["", header, good ++ entry, good ++ "\n", " " ++ good,
   "AxiomFrames 2 0 0 0\n" ++ entry, "AxiomFrames 1 0 2 0\n" ++ entry,
   good.replace "\n" "\r\n", good.replace "301" "0301", good.replace "302" "+302",
   good.replace "302 " "302  ", good.replace "302 " "302\t",
   good.replace "302" "345", header ++ "302 1 301 0 0 0 1",
   header ++ "302 1 301 0 0 0 1 # ok\n", header ++ "302 1 301 0 0 0 -1\n",
   header ++ "302 1 301 -0 0 0 1\n", header ++ "302 1 301 0 0 0 １\n",
   header ++ "302 1 301 0 0 0 1 2\n", header ++ "302 1 301 0 0 1\n"] ++
   ["344 1 336 0 0 0 1", "8192 1 336 0 0 0 1", "365 0 336 0 0 0 1",
    "365 7 336 0 0 0 1", "365 1 300 0 0 0 1", "365 1 336 -1 0 0 1",
    "365 1 722 1 0 0 1", "365 1 722 -5 0 0 1", "365 1 722 -5 301 -2 1",
    "365 1 722 -5 445 1 1", "365 1 722 -6 441 0 1",
    "365 1 722 -6 0 -2 1", "365 1 9223372036854775808 0 0 0 1",
    "365 1 722 -9223372036854775809 0 0 1"].map (fun line => good ++ line ++ "\n")

/-- No pools and no normal return. The verified op 13 count is zero. -/
private def boundaryCases (p : Platform) : IO Unit := do
  let flags : Pools := ⟨false, false, false⟩
  let stop := if p.arm then "    b AxTrap" else "    jmp AxTrap"
  let code := "AxFn302:" :: (prologue p flags 1 true ++ [stop])
  let base := "AxiomFrames 1 0 0 0\n302 1 301 0 0 0 "
  ensure (checkListing p code (base ++ "0\n")).isSome "trap-only routine rejected"
  ensure (checkListing p code (base ++ "1\n")).isNone "absent normal return accepted"
  ensure (checkListing p ("AxTexts:" :: code) (base ++ "0\n")).isSome "literal table rejected"
  for name in ["AxListCount", "AxLists", "AxGridCount", "AxGridMeta", "AxGridData",
      "AxTextState", "AxTextPool", "AxResolveText", "AxJoinText", "AxTextFailure"] do
    let orphan := code ++ ["    .quad " ++ name]
    ensure (checkListing p orphan (base ++ "0\n")).isNone s!"orphan {name} accepted"
  let cases : List (String × Bool) := [
    ("345 -6 0 0", false), ("8191 -5 301 0", true), ("8191 -5 351 -2", true),
    ("8191 -5 351 -6", false), ("8191 -5 336 0", false), ("8191 -99 0 0", false),
    ("8191 -14 0 0", true), ("8192 0 0 0", true), ("8193 0 0 0", true)]
  for (result, expected) in cases do
    let text := "AxiomFrames 1 0 0 0\n302 1 " ++ result ++ " 0\n"
    let some m := parse text | throw (IO.userError s!"rejected result {result}")
    let [r] := m.rows | throw (IO.userError "wrong row count")
    ensure (reclaim r.result == expected) s!"wrong lifetime policy for {result}"

private def checkChanges (p : Platform) (lines : Lines) (text : String) (m : Manifest) :
    IO (Nat × Nat) := do
  let fs := routines lines
  let before := lines.takeWhile fun l => !l.startsWith "AxFn"
  let rebuild := fun bodies : List Lines => before ++ bodies.flatten
  let rejects := fun changed => (checkListing p changed text).isNone
  let rejectsRows := fun m => (checkListing p lines (encode m)).isNone
  ensure (rebuild fs == lines) "routine splitting lost lines"
  ensure (m.flags.lists && m.flags.grids && m.flags.texts) "expected all three pools"
  ensure ((m.rows.any fun r => reclaim r.result) &&
    (m.rows.any fun r => !reclaim r.result)) "expected scalar and reference returns"
  let mut paired := 0
  let mut retained := 0
  for ((row, f), i) in (m.rows.zip fs).zipIdx do
    let replace := fun changed => rebuild (fs.set i changed)
    let changed := replace (swap p m.flags row f)
    ensure (checkFrames p changed && rejects changed) s!"complete policy swap at {label row}"
    paired := paired + 1
    let arity := if row.arity == 6 then 5 else row.arity + 1
    ensure (rejectsRows {m with rows := m.rows.set i {row with arity}})
      s!"wrong arity accepted at {label row}"
    ensure (rejectsRows {m with rows := m.rows.set i {row with returns := row.returns + 1}})
      s!"wrong return count accepted at {label row}"
    ensure (rejects (replace ("AxFn0302:" :: f.tail))) "noncanonical label accepted"
    let pro := start p m.flags row
    let body := f.tail.drop pro.length
    if !reclaim row.result then
      let extra := replace (label row :: (pro ++ arguments p 1 ++ body))
      ensure (checkFrames p extra && rejects extra) "extra argument copy in a retaining frame"
      retained := retained + 1
    if row.returns > 0 then
      let first :: rest := pieces body | throw (IO.userError "missing return")
      let n := (epilogue p m.flags (reclaim row.result)).length
      let fewer := replace (label row :: (pro ++ first.take (first.length - n) ++ rest.flatten))
      ensure (checkFrames p fewer && rejects fewer) "missing whole epilogue"
  ensure (retained > 0) "no non-reclaiming arity test"
  ensure (rejects (rebuild fs.reverse)) "reordered functions accepted"
  ensure (rejects (rebuild fs.tail)) "missing function accepted"
  ensure (rejects (rebuild (fs ++ fs))) "extra functions accepted"
  ensure (rejectsRows {m with rows := m.rows.reverse}) "reordered manifest accepted"
  for flags in [Pools.mk false true true, ⟨true, false, true⟩, ⟨true, true, false⟩] do
    ensure (rejectsRows {m with flags}) "wrong pool flags accepted"
  for name in ["AxLists", "AxListCount", "AxTextPool", "AxTextState", "AxGridMeta",
      "AxGridCount", "AxGridData"] do
    let decl := if p.mac then ".zerofill __DATA,__bss," ++ name ++ "," else name ++ ":"
    let i := lines.findIdx fun l => l.startsWith decl
    ensure (i < lines.length) s!"missing {name}"
    ensure (rejects (lines.eraseIdx i)) s!"missing {name} declaration accepted"
    ensure (rejects (lines ++ [lines[i]!])) s!"duplicate {name} declaration accepted"
    let bad := if p.mac then decl ++ "1,3" else "    .zero 1"
    ensure (rejects (lines.set (if p.mac then i else i+1) bad)) s!"wrong size for {name} accepted"
  return (paired, retained)

def main (args : List String) : IO UInt32 := do
  let [name, file, manifest] := args | return 2
  let some p := platform name | return 2
  let lines := (← IO.FS.readFile file).splitOn "\n"
  let text ← IO.FS.readFile manifest
  let some m := checkListing p lines text | do
    IO.eprintln "expected an accepted listing from the nested fixture"
    return 1
  for (bad, i) in malformed.zipIdx do
    ensure (parse bad).isNone s!"malformed manifest {i} accepted"
  boundaryCases p
  let (paired, retained) ← checkChanges p lines text m
  IO.println s!"{name}: rejected {paired} policy swaps, {retained} extra argument copies and {malformed.length} malformed manifests. Labels, counts, aliases and pools checked."
  return 0
