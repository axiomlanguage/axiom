import Axiom.NativeRewrite

/-!
# Structural source, sentinels and temporary conversion rows

The model follows the bounded input loop in `structure-lex.ax` and
the cell ranges in `inputs.ax`, `lines.ax`, `lines-write.ax` and `view.ax`.
It assumes a finite input stream and uses zero to represent failure in
place of diagnostic output. Row links must refer to prior allocations.
We model the storage used by the row fields and the copy and single-byte
output actions, without proving which links or actions the parser chooses.
-/

namespace Axiom.Native.Room

open Rewrite

/-- The initial cursor and maximum guards are folded into each
iteration. A rejected byte leaves the already loaded prefix in place. -/
def load (m : Memory) (first maximum : Nat) : Bytes → State
  | [] =>
    if first = 0 ∨ 1939996 < maximum ∨ maximum + 1 < first then ⟨m, 0⟩
    else ⟨terminate m first, first⟩
  | b :: rest =>
    if first = 0 ∨ 1939996 < maximum ∨ maximum < first ∨ b = 0#8 then ⟨m, 0⟩
    else load (written m first (b.zeroExtend 64)) (first + 1) maximum rest

theorem read_limit (m : Memory) (first maximum : Nat) (xs : Bytes) :
    (load m first maximum xs).cursor ≠ 0 ↔
    1 ≤ first ∧ maximum ≤ 1939996 ∧ first + xs.length ≤ maximum + 1 ∧ 0#8 ∉ xs := by
  induction xs generalizing m first with
  | nil =>
    rw [load, List.length_nil]
    split <;> simp <;> omega
  | cons b rest ih =>
    rw [load, List.length_cons, List.mem_cons, eq_comm (a := 0#8) (b := b), not_or]
    by_cases zero : b = 0#8
    · simp [zero]
    · simp only [zero, or_false, not_false_eq_true, true_and]
      split
      · simp only [ne_eq, not_true_eq_false, false_iff]
        rintro ⟨_, _, _, _⟩; omega
      · rw [ih]
        constructor <;> rintro ⟨_, _, _, _⟩ <;> exact ⟨by omega, by omega, by omega, by assumption⟩

/-- Even a partially loaded file cannot change an earlier file, a
following scratch region or any cell at or above 1940000. -/
theorem outside_load (m : Memory) (first maximum : Nat) (xs : Bytes) (i : Nat)
    (away : i < first ∨ first + xs.length + 3 ≤ i ∨ maximum + 4 ≤ i ∨ 1940000 ≤ i) :
    (load m first maximum xs).memory i = m i := by
  induction xs generalizing m first with
  | nil =>
    rw [List.length_nil] at away
    rw [load]
    split
    · rfl
    · simp only [terminate, written, if_neg (show i ≠ first + 2 by omega),
        if_neg (show i ≠ first + 1 by omega), if_neg (show i ≠ first by omega)]
  | cons b rest ih =>
    rw [List.length_cons] at away
    rw [load]
    split
    · rfl
    · rw [ih _ _ (by omega), written, if_neg (by omega)]

theorem loaded (m : Memory) (first maximum : Nat) (xs : Bytes)
    (ok : (load m first maximum xs).cursor ≠ 0) :
    let out := load m first maximum xs
    out.cursor = first + xs.length ∧ out.cursor + 2 < 1940000 ∧
    (∀ i b, xs[i]? = some b → out.memory (first + i) = b.zeroExtend 64) ∧
    ∀ k : Fin 3, out.memory (out.cursor + k.val) = 0#64 := by
  induction xs generalizing m first with
  | nil =>
    rw [load] at ok ⊢
    split
    · next guard => simp [guard] at ok
    · simp only [List.length_nil, Nat.add_zero, List.getElem?_nil, reduceCtorEq, false_implies,
        implies_true, true_and]
      exact ⟨by omega, fun k => by
        simp only [terminate, written]
        split <;> first | rfl | split <;> first | rfl | split <;> first | rfl | omega⟩
  | cons b rest ih =>
    rw [load] at ok ⊢
    split
    · next guard => simp [guard] at ok
    · next guard =>
      rw [if_neg guard] at ok
      obtain ⟨length, bound, stored, zeros⟩ := ih _ _ ok
      refine ⟨by rw [List.length_cons]; omega, bound, ?_, zeros⟩
      intro i c present
      cases i with
      | zero =>
        simp only [List.getElem?_cons_zero, Option.some.injEq] at present
        subst c
        rw [outside_load _ _ _ _ _ (by omega)]
        simp [written]
      | succ i =>
        rw [List.getElem?_cons_succ] at present
        rw [show first + (i + 1) = first + 1 + i by omega]
        exact stored _ _ present

/-- An in-source position allows three bytes of lookahead. At EOF only
the three sentinels themselves are readable. -/
theorem bounds (first stop p : Nat) (start : 1 ≤ first) (last : stop ≤ 1939997)
    (active : first ≤ p ∧ p < stop) :
    1 ≤ p ∧ p ≤ 1939996 ∧ p + 3 ≤ stop + 2 ∧ stop + 2 ≤ 1939999 ∧
    stop + 3 ≤ 1940000 ∧ 1940000 < 2048576 := by omega

/-- The per-byte check for an explicit module name accounts for the two
quotes, three separators and a possibly empty next file. -/
theorem module_key (first len : Nat) (start : 1 ≤ first) (size : 1 ≤ len ∧ len ≤ 1024) :
    (first ≤ 1939991 ∧ ∀ i < len, first + i ≤ 1939991) ↔
    first + len + 2 + 3 ≤ 1939997 ∧
    first + len + 2 + 3 + 2 ≤ 1939999 ∧
    ∀ i < len, 1 < first + i + 1 ∧ first + i + 1 < first + len + 1 := by
  constructor
  · rintro ⟨_, all⟩
    have := all (len - 1) (by omega)
    exact ⟨by omega, by omega, fun i hi => by omega⟩
  · rintro ⟨_, _, _⟩
    exact ⟨by omega, fun i hi => by omega⟩

/-- Cursor after allocating n complete rows, before output begins. -/
def floorAt (n : Nat) := 1939997 - 11 * n

theorem row_guard (n stop : Nat) (source : 1 ≤ stop ∧ stop ≤ 1939997)
    (prior : 11 * n ≤ 1939997) :
    (↑(floorAt n) - 11 ≥ (↑stop : Int) + 3 ↔ stop + 3 + 11 * (n + 1) ≤ 1939997) ∧
    (stop + 3 + 11 * (n + 1) ≤ 1939997 →
      stop + 3 ≤ floorAt (n + 1) ∧ floorAt (n + 1) + 11 = floorAt n) := by
  unfold floorAt
  omega

/-- Every live field, including the root's final field, is in bounds. -/
theorem row_cell (n j stop : Nat) (capacity : stop + 3 + 11 * n ≤ 1939997)
    (live : j < n) (field : Fin 11) :
    stop + 3 ≤ floorAt n ∧ floorAt n ≤ floorAt (j + 1) + field.val ∧
    floorAt (j + 1) + field.val < 1939997 ∧ 1939997 < 1940000 := by
  unfold floorAt
  omega

/-- Live parent and tail fields may be updated, but never alias the new
row, the source, its lookahead or any output below the floor. -/
theorem row_fields (n j k stop : Nat) (capacity : stop + 3 + 11 * n ≤ 1939997)
    (live : j < n) (earlier : k < j) (field other : Fin 11) :
    stop + 3 ≤ floorAt n ∧ floorAt n ≤ floorAt (j + 1) + field.val ∧
    floorAt (j + 1) + field.val < floorAt (k + 1) + other.val ∧
    floorAt (k + 1) + other.val < 1939997 := by unfold floorAt; omega

/-- A successful setup provides the exact disjoint interval required
by the notation writer. A room check can fail even for a legal input. -/
def gap (first stop n : Nat) (input : 1 ≤ first ∧ first ≤ stop)
    (capacity : stop + 3 + 11 * n ≤ 1939997) : Area :=
  ⟨first, stop, stop + 3, floorAt n, by omega, by unfold floorAt; omega, by omega⟩

def streamPut (limit : Nat) (s : State) (c : BitVec 8) : State :=
  if s.cursor = 0 ∨ limit ≤ s.cursor then ⟨s.memory, 0⟩
  else ⟨written s.memory s.cursor (c.zeroExtend 64), s.cursor + 1⟩

/-- A stream byte has the same memory effect as a one-byte notation
spelling. Calls after a failure cannot write through a zero cursor. -/
theorem stream_put (m : Memory) (p limit : Nat) (c : BitVec 8) :
    streamPut limit ⟨m, p⟩ c = if p = 0 then ⟨m, 0⟩
      else emit limit ⟨m, p⟩ (.spell [c]) := by
  by_cases zero : p = 0
  · simp [zero, streamPut]
  · by_cases enough : p < limit
    · simp [zero, streamPut, emit, Piece.size, Nat.not_le.mpr enough,
        show p + 1 ≤ limit by omega, loop, Piece.get]
    · simp [zero, streamPut, emit, Piece.size, Nat.le_of_not_gt enough,
        show ¬p + 1 ≤ limit by omega]

theorem output_separate (m : Memory) (first stop n : Nat) (input : 1 ≤ first ∧ first ≤ stop)
    (capacity : stop + 3 + 11 * n ≤ 1939997) (actions : List Action)
    (valid : ∀ a ∈ actions, a.Valid (gap first stop n input capacity)) (i : Nat)
    (protectedCell : i < stop + 3 ∨ floorAt n ≤ i) :
    let area := gap first stop n input capacity
    let out := run area ⟨m, stop + 3⟩ actions
    out.memory i = m i ∧ (out.cursor ≠ 0 → stop + 3 ≤ out.cursor ∧ out.cursor ≤ floorAt n) := by
  let r := gap first stop n input capacity
  have state := simulation (empty r m) actions valid
  cases status : plan r m [] actions with
  | none =>
    rw [status, Result] at state
    exact ⟨state.2 i protectedCell, fun ok => absurd state.1 ok⟩
  | some words =>
    rw [status, Result] at state
    have lo : r.dest ≤ (run r ⟨m, r.dest⟩ actions).cursor := by rw [state.cursor]; omega
    exact ⟨state.safe i protectedCell, fun _ => ⟨lo, state.fits⟩⟩

example : floorAt 1 = 1939986 := by decide
example : (load (fun _ => 27#64) 1939997 1939996 []).memory 1939999 = 0#64 := by decide
example : (load (fun _ => 0#64) 1939997 1939996 [42#8]).cursor = 0 := by decide
example : Tokens.get (load (fun _ => 123456#64) 1939996 1939996 [255#8]).memory 1939996 = 0 := by decide

end Axiom.Native.Room
