import Axiom.NativeFlow

/- Run on the compiler/test-flow.sh fixture. The mutations are never run
   as programs. Each changes an actual row or the certificate envelope. -/
open Axiom.Native.Flow

private def ensure (ok : Bool) (message : String) : IO Unit := do
  unless ok do throw (IO.userError message)

private def alter (p : Program) (name : String) (test : Row → Bool)
    (change : Row → Row) : IO Unit := do
  let some i := p.code.findIdx? test | throw (IO.userError s!"missing fixture site for {name}")
  let some r := p.code[i]? | throw (IO.userError "missing row")
  let changed := p.code.setIfInBounds i (change r)
  ensure (!accepts (index changed)) s!"accepted {name}"

def main (args : List String) : IO UInt32 := do
  let [path] := args | do
    IO.eprintln "usage: lake env lean --run TestFlow.lean FIXTURE.flow"
    return 2
  let text ← IO.FS.readFile path
  let some p := check text | throw (IO.userError "valid flow certificate rejected")
  let some other := p.code.find? (fun r => r.op == 4 && r.a > 2) |
    throw (IO.userError "missing second routine")
  let slot := fun r : Row => r.op == 6 && r.a == 2
  let back := fun r : Row => r.op == 5 && r.live
  let ret := fun r : Row => r.op == 13
  let call := fun r : Row => r.op == 14 && r.b == 2
  let jump := fun r : Row => r.op == 3
  alter p "parameter mask" (·.op == 11) fun r => { r with mask := 0 }
  alter p "uninitialized local" slot fun r => { r with a := 3 }
  alter p "local outside frame" slot fun r => { r with a := 32 }
  alter p "missing assignment" (·.op == 7) fun r => { r with op := 9 }
  alter p "reachable row marked dead" slot fun r => { r with live := false }
  alter p "loop height" back fun r => { r with depth := 1 }
  alter p "loop loses assignment" back fun r => { r with mask := 3 }
  alter p "unknown label" jump fun r => { r with a := 62324 }
  alter p "branch to another function" jump fun r => { r with a := other.a }
  alter p "duplicate label" (·.op == 4) fun r => { r with a := other.a }
  alter p "underflow" slot fun r => { r with op := 9 }
  alter p "operand limit" ret fun r => { r with depth := 65 }
  alter p "return size" ret fun r => { r with depth := 2 }
  alter p "wrong arity" call fun r => { r with b := 1 }
  alter p "missing function" call fun r => { r with a := 8191 }
  alter p "cross-function fallthrough" ret fun r => { r with op := 9 }
  alter p "opcode without native code" slot fun r => { r with op := 39 }
  for bad in [text.dropEnd 1 |>.toString, text ++ "\n", text.replace "Flow 1 " "Flow 2 ",
      text.replace "Flow 1 " "Flow 1 0", text.replace " " "  ", text.replace "\n" "\r\n",
      text.replace " 302 " " 0302 ", text.replace " 302 " " 9223372036854775808 ",
      text.replace " 302 " " ３０２ ", text.replace " 302 " " -0 ", text ++ "0\n"] do
    ensure (check bad).isNone "accepted malformed text"
  IO.println "Rejected 17 instruction mutations and 11 malformed certificates."
  return 0
