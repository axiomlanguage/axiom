import Axiom.NativeArithmetic
import Axiom.NativeArguments

/-!
# An expression on the operand stack

A model of the expression fragment in `compiler/instructions.ax`, `emit.ax`,
`arm.ax` and `x86.ax`. It starts after binding names to initialized locals.
The source uses checked arithmetic and a finite map of cells. The lower
machine uses words and effective addresses. The simulation keeps effects
in left-to-right order, including every write before a trap. The operand
stack and locals represent the compiler's private part of the frame.

The model does not parse the text, prove that the compiler implementation
emits these instructions, or model calls, jumps, loops or external I/O.
It assumes a stack with space for the checked number of entries.
-/

namespace Axiom.Native

abbrev Locals := Fin 32 → Word
abbrev Stack := List Word

inductive Atom where
  | literal (v : Word)
  | readLocal (slot : Fin 32)

def value (a : Atom) (locals : Locals) : Word :=
  match a with
  | .literal v => v
  | .readLocal slot => locals slot

inductive Read where
  | load
  | byteAt (bytes : Bytes) (fits : bytes.length ≤ 2^63)

inductive Action where
  | binary (op : Op)
  | argumentByte (args : Arguments)
  | store

inductive Expr where
  | atom (a : Atom)
  | read (r : Read) (index : Expr)
  | pair (f : Action) (left right : Expr)

/-- Source-level indexing of literal bytes counts from zero. -/
def byteValue (bytes : Bytes) (i : Word) : Option Word :=
  if 0 ≤ i.toInt then bytes[i.toInt.toNat]?.map (BitVec.zeroExtend 64)
  else none

def read (r : Read) (i : Word) (cells : Cells) : Option Word :=
  match r with
  | .load => (subscript i).map cells
  | .byteAt bytes _ => byteValue bytes i

def applyAction (f : Action) (x y : Word) (cells : Cells) : Option Word × Cells :=
  match f with
  | .binary op => ((math op x.toInt y.toInt).map (BitVec.ofInt 64), cells)
  | .argumentByte args => (some (argumentValue args x y), cells)
  | .store =>
    match subscript x with
    | some i => (some 0, written cells i y)
    | none => (none, cells)

def evaluate (locals : Locals) : Expr → Cells → Option Word × Cells
  | .atom a, cells => (some (value a locals), cells)
  | .read r index, cells =>
    match evaluate locals index cells with
    | (none, after) => (none, after)
    | (some i, after) => (read r i after, after)
  | .pair f left right, cells =>
    match evaluate locals left cells with
    | (none, first) => (none, first)
    | (some x, first) =>
      match evaluate locals right first with
      | (none, second) => (none, second)
      | (some y, second) => applyAction f x y second

inductive Instruction where
  | push (a : Atom)
  | fetch (r : Read)
  | combine (f : Action)

abbrev Code := List Instruction

/-- Prefix the code for an expression to the instructions that follow it. -/
def compile : Expr → Code → Code
  | .atom a, tail => .push a :: tail
  | .read r index, tail => compile index (.fetch r :: tail)
  | .pair f left right, tail => compile left (compile right (.combine f :: tail))

/-- The guard takes the literal length as an unsigned byte count. -/
def byteLoad (bytes : Bytes) (i : Word) : Option Word :=
  if ok : i.toNat < bytes.length then some (bytes[i.toNat].zeroExtend 64)
  else none

theorem literal_access (bytes : Bytes) (fits : bytes.length ≤ 2^63) (i : Word) :
    byteLoad bytes i = byteValue bytes i := by
  have := i.isLt
  rw [byteLoad, byteValue, BitVec.toInt_eq_toNat_cond]
  split
  · next ok =>
    rw [if_pos (by omega), if_pos (by omega), Int.toNat_natCast, List.getElem?_eq_getElem ok]
    rfl
  · next bad =>
    split
    · rw [if_pos (by omega), Int.toNat_natCast, List.getElem?_eq_none (by omega)]
      rfl
    · rw [if_neg (by omega)]

/-- The machine uses raw byte offsets. Its only writes use a checked address. -/
def fetch (target : Target) (base : Word) (r : Read) (i : Word) (m : Memory) : Option Word :=
  match r with
  | .load => ((address target base i).map BitVec.toNat).map m
  | .byteAt bytes _ => byteLoad bytes i

def combine (target : Target) (base : Word) (f : Action) (x y : Word)
    (m : Memory) : Option Word × Memory :=
  match f with
  | .binary op => (operate target op x y, m)
  | .argumentByte args => (argumentLoad args x y, m)
  | .store =>
    match (address target base x).map BitVec.toNat with
    | some p => (some 0, written m p y)
    | none => (none, m)

inductive Result where
  | finished (stack : Stack)
  | trap
  | underflow

/-- An invalid access or arithmetic fault is a trap. An operand stack
underflow would instead be a compiler error. -/
def run (target : Target) (base : Word) (locals : Locals) :
    Code → Stack → Memory → Result × Memory
  | [], stack, m => (.finished stack, m)
  | .push a :: tail, stack, m => run target base locals tail (value a locals :: stack) m
  | .fetch r :: tail, i :: stack, m =>
    match fetch target base r i m with
    | none => (.trap, m)
    | some v => run target base locals tail (v :: stack) m
  | .combine f :: tail, y :: x :: stack, m =>
    match combine target base f x y m with
    | (none, after) => (.trap, after)
    | (some v, after) => run target base locals tail (v :: stack) after
  | _, _, m => (.underflow, m)

def Preserves (base : Word) (m after : Memory) : Prop :=
  ∀ p, p < base.toNat ∨ base.toNat + 8388608 ≤ p → after p = m p

private theorem Preserves.refl (base : Word) (m : Memory) : Preserves base m m :=
  fun _ _ => rfl

private theorem Preserves.trans {base : Word} {m first second : Memory}
    (a : Preserves base m first) (b : Preserves base first second) :
    Preserves base m second := fun p outside => (b p outside).trans (a p outside)

theorem fetch_exact (target : Target) (base : Word) (fits : Fits base)
    (r : Read) (i : Word) (m : Memory) :
    fetch target base r i m = read r i (view base m) := by
  cases r with
  | byteAt bytes bound => exact literal_access bytes bound i
  | load =>
    rw [fetch, read, address_exact target base i fits]
    cases subscript i <;> rfl

theorem combine_exact (target : Target) (base : Word) (fits : Fits base)
    (f : Action) (x y : Word) (m : Memory) :
    let actual := combine target base f x y m
    (actual.1, view base actual.2) = applyAction f x y (view base m) ∧
      Preserves base m actual.2 := by
  cases f with
  | binary op =>
    have ok := congrArg (Option.map (BitVec.ofInt 64)) (operation_exact target op x y)
    rw [Option.map_map, show (BitVec.ofInt 64 ∘ BitVec.toInt) = id from
      funext fun _ => BitVec.ofInt_toInt, Option.map_id] at ok
    exact ⟨congrArg (fun v => (v, view base m)) ok, .refl _ _⟩
  | argumentByte args =>
    exact ⟨congrArg (fun v => (v, view base m)) (argument_exact args x y), .refl _ _⟩
  | store =>
    simp only [combine, applyAction, address_exact target base x fits]
    cases h : subscript x with
    | none => exact ⟨rfl, .refl _ _⟩
    | some i =>
      simp only [Option.map_some, store_exact, true_and]
      intro p outside
      unfold written start
      exact if_neg (by omega)

private theorem as_pair {A B : Type} (p : A × B) : ∃ a b, p = (a,b) := ⟨p.1, p.2, rfl⟩

/-- For every continuation and starting stack the expression either adds
one word and proceeds, or raises the same trap as the source. Either way
the resulting memory up to that point has precisely the source effects. -/
theorem compilation (target : Target) (base : Word) (fits : Fits base)
    (locals : Locals) (e : Expr) (m : Memory) :
    ∃ after, Preserves base m after ∧
      view base after = (evaluate locals e (view base m)).2 ∧
      ∀ tail stack, run target base locals (compile e tail) stack m =
        match (evaluate locals e (view base m)).1 with
        | none => (.trap, after)
        | some v => run target base locals tail (v :: stack) after := by
  induction e generalizing m with
  | atom a => exact ⟨m, .refl _ _, rfl, fun _ _ => rfl⟩
  | read r index ih =>
    obtain ⟨after, kept, cells, first⟩ := ih m
    refine ⟨after, kept, ?_⟩
    cases h : evaluate locals index (view base m) with
    | mk v state =>
      simp only [h] at cells first
      cases v <;> simp only [evaluate, h, compile, first, cells, true_and]
      · exact fun _ _ => trivial
      · intro tail stack
        rw [run, fetch_exact target base fits, cells]
  | pair f left right ihl ihr =>
    obtain ⟨first, keepLeft, leftCells, runLeft⟩ := ihl m
    obtain ⟨v, c, hl⟩ := as_pair (evaluate locals left (view base m))
    simp only [hl] at leftCells runLeft
    cases v with
    | none =>
      refine ⟨first, keepLeft, ?_⟩
      simp [evaluate, hl, compile, runLeft, leftCells]
    | some x =>
      obtain ⟨second, keepRight, rightCells, runRight⟩ := ihr first
      obtain ⟨w, d, hr⟩ := as_pair (evaluate locals right c)
      simp only [leftCells, hr] at rightCells runRight
      cases w with
      | none =>
        refine ⟨second, keepLeft.trans keepRight, ?_⟩
        simp [evaluate, hl, hr, compile, runLeft, runRight, rightCells]
      | some y =>
        have comb := combine_exact target base fits f x y second
        obtain ⟨answer, after, done⟩ := as_pair (combine target base f x y second)
        simp only [done, rightCells] at comb
        refine ⟨after, (keepLeft.trans keepRight).trans comb.2, ?_⟩
        simp only [evaluate, hl, hr, compile, runLeft, runRight, ← comb.1, true_and]
        intro tail stack
        rw [run, done]
        cases answer <;> rfl

/-- A complete compiled expression cannot consume its caller's operands
or underflow the stack. On a trap the state still matches the source. -/
theorem compilation_result (target : Target) (base : Word) (fits : Fits base)
    (locals : Locals) (e : Expr) (stack : Stack) (m : Memory) :
    let actual := run target base locals (compile e []) stack m
    let expected := evaluate locals e (view base m)
    actual.1 = (match expected.1 with
      | none => Result.trap
      | some v => Result.finished (v :: stack)) ∧
    view base actual.2 = expected.2 ∧ Preserves base m actual.2 := by
  obtain ⟨after, frame, same, code⟩ := compilation target base fits locals e m
  simp only [code]
  cases (evaluate locals e (view base m)).1 <;> exact ⟨rfl, same, frame⟩

end Axiom.Native
