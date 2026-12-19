import Axiom.NativeTextIdentity
import Axiom.NativeTextPool

/-!
# Quoted text choices in the native compiler

This models textChoices, patternAccepts and patternTest in pattern-sets.ax.
Start at the list of validated single-line literals. Closing delimiters,
commas, syntax recovery, allocation and labels are the parser's job.
A registered literal has its decoded bytes. All live handles resolve to
readable text, even when the input is a join. For regular expressions use
an explicit partial oracle. Failure is distinct from a rejected candidate.
-/

namespace Axiom.Native.TextChoices

inductive Tree (α : Type) where
  | leaf (value : α)
  | union (left right : Tree α)

variable {α : Type}

def items : Tree α → List α
  | .leaf x => [x]
  | .union l r => items l ++ items r

def depth : Tree α → Nat
  | .leaf _ => 1
  | .union l r => 1 + max (depth l) (depth r)

/-- Return the parsed subtree and the as yet unconsumed suffix.
A close immediately after a left subtree suppresses the right call. -/
def fold : Nat → α → List α → Tree α × List α
  | 0, x, xs => (.leaf x, xs)
  | n + 1, x, xs =>
    let (l, rest) := fold n x xs
    match rest with
    | [] => (l, [])
    | y :: ys =>
      let (r, tail) := fold n y ys
      (.union l r, tail)

theorem consumed (n : Nat) (x : α) (xs : List α) :
    let (t, rest) := fold n x xs
    items t ++ rest = x :: xs ∧ depth t ≤ n + 1 ∧
      (items t).length = min (2^n) (xs.length + 1) := by
  induction n generalizing x xs with
  | zero => simp [fold, items, depth]
  | succ n ih =>
    have left := ih x xs
    rw [fold]
    generalize fold n x xs = a at left ⊢
    obtain ⟨l, rest⟩ := a
    obtain ⟨hl, dl, wl⟩ := left
    have ll := congrArg List.length hl
    cases rest with
    | nil =>
      simp only [List.append_nil] at hl
      simp only [List.length_append, List.length_nil, List.length_cons] at ll
      simp only [hl, List.append_nil, List.length_cons, Nat.pow_succ]
      refine ⟨trivial, by omega, ?_⟩
      rw [Nat.min_def] at wl ⊢
      split at wl <;> split <;> omega
    | cons y ys =>
      dsimp only
      have right := ih y ys
      generalize fold n y ys = b at right ⊢
      obtain ⟨r, tail⟩ := b
      obtain ⟨hr, dr, wr⟩ := right
      simp only [List.length_append, List.length_cons] at ll
      simp only [items, depth, List.append_assoc, hr, hl, List.length_append,
        Nat.pow_succ]
      refine ⟨trivial, by omega, ?_⟩
      rw [Nat.min_def] at wl wr ⊢
      split at wl <;> split at wr <;> split <;> omega

/-- A literal leaf has weight one. A union adds both weights.
The 255 leaf limit applies before the surrounding set operators. -/
def parse : List α → Option (Tree α)
  | [] => none
  | x :: xs =>
    let (t, rest) := fold 8 x xs
    if rest.isEmpty ∧ (items t).length ≤ 255 then some t else none

theorem parse_exact (xs : List α) :
    (∃ t, parse xs = some t) ↔ 0 < xs.length ∧ xs.length ≤ 255 := by
  cases xs with
  | nil => simp [parse]
  | cons x xs =>
    have h := consumed 8 x xs
    rw [parse]
    generalize fold 8 x xs = a at h ⊢
    obtain ⟨t, rest⟩ := a
    obtain ⟨eq, _, w⟩ := h
    have len := congrArg List.length eq
    simp only [List.length_append, List.length_cons] at len
    rw [Nat.min_def] at w
    cases rest <;> simp only [List.length_nil, List.length_cons] at len
    all_goals simp <;> split at w <;> omega

theorem parsed {xs : List α} {t : Tree α} (ok : parse xs = some t) :
    items t = xs ∧ depth t ≤ 9 := by
  cases xs with
  | nil => simp [parse] at ok
  | cons x xs =>
    have h := consumed 8 x xs
    rw [parse] at ok
    generalize fold 8 x xs = a at h ok
    obtain ⟨u, rest⟩ := a
    obtain ⟨eq, d, _⟩ := h
    dsimp only at ok
    split at ok
    · rename_i accepted
      obtain ⟨empty, _⟩ := accepted
      have : rest = [] := by simpa using empty
      subst rest
      cases ok
      exact ⟨by simpa using eq, d⟩
    · contradiction

def member (test : α → Bool) : Tree α → Bool
  | .leaf x => test x
  | .union l r => member test l || member test r

theorem membership (test : α → Bool) (t : Tree α) :
    member test t = true ↔ ∃ x ∈ items t, test x = true := by
  induction t with
  | leaf => simp [member, items]
  | union l r a b =>
    simp only [member, items, Bool.or_eq_true, a, b, List.mem_append]
    grind

theorem exact_choice {xs : List α} {t : Tree α} (ok : parse xs = some t)
    (test : α → Bool) : member test t = true ↔ ∃ x ∈ xs, test x = true := by
  rw [membership, (parsed ok).1]

theorem extensional {xs ys : List α} {s t : Tree α}
    (a : parse xs = some s) (b : parse ys = some t)
    (same : ∀ x, x ∈ xs ↔ x ∈ ys) (test : α → Bool) :
    member test s = member test t := by
  apply Bool.eq_iff_iff.mpr
  rw [exact_choice a, exact_choice b]
  simp only [same]

open TextPool

/-- Decoding the static literal descriptor agrees with the bytes
resolved for a runtime handle. These maps are assumptions about loading. -/
def decodedBytes (s : List TextIdentity.Atom) : Bytes :=
  (TextIdentity.decoded s).map BitVec.ofFin

theorem decoded_injective (a b : List TextIdentity.Atom) :
    decodedBytes a = decodedBytes b ↔ TextIdentity.decoded a = TextIdentity.decoded b := by
  constructor
  · intro h
    have back := congrArg (List.map (fun x : BitVec 8 => x.toFin)) h
    simpa [decodedBytes, List.map_map, Function.comp_def] using back
  · intro h
    simp only [decodedBytes, h]

/-- The static branch compares ordinals. The runtime branch compares
bytes. The span of the right operand may belong to a fresh join. -/
theorem same_verdict {t u v w : TextIdentity.Table}
    {a b : List TextIdentity.Atom} {x y : TextIdentity.Entry}
    (ok : TextIdentity.Valid t)
    (first : TextIdentity.intern t (TextIdentity.literal a) = some (u, x))
    (steps : TextIdentity.Later u v)
    (second : TextIdentity.intern v (TextIdentity.literal b) = some (w, y))
    (m : TextPool.Data) (l r : Span)
    (left : payload m l = decodedBytes a) (right : payload m r = decodedBytes b) :
    result m l r false = if x.ordinal = y.ordinal then 1 else 0 := by
  simp only [equality_word, left, right, decoded_injective, (TextIdentity.identity ok first steps second).2]

/-- The operand stack for the literal branch, with its top first.
The four operations model copyTop, constantWord, instruction 37/256,
and branchFalse with the following jump. -/
inductive Op where
  | copy
  | push (v : Word)
  | equal

abbrev Resolve := Word → Span

def step (m : TextPool.Data) (resolve : Resolve) : Op → Stack → Option Stack
  | .copy, a :: s => some (a :: a :: s)
  | .push b, s => some (b :: s)
  | .equal, b :: a :: s => some (result m (resolve a) (resolve b) false :: s)
  | _, _ => none

abbrev Edge := Stack → Option (Bool × Stack)

def branch (m : TextPool.Data) (resolve : Resolve) (v : Word) (yes no : Edge) : Edge :=
  fun s => do
    let copy ← step m resolve .copy s
    let pair ← step m resolve (.push v) copy
    let value :: keep ← step m resolve .equal pair | none
    if value = 0 then no keep else yes keep

theorem literal_branch (m : TextPool.Data) (resolve : Resolve) (v a : Word)
    (s : Stack) (yes no : Edge) :
    branch m resolve v yes no (a :: s) =
      if payload m (resolve a) = payload m (resolve v) then yes (a :: s) else no (a :: s) := by
  by_cases eq : payload m (resolve a) = payload m (resolve v) <;>
    simp [branch, step, equality_word, eq]

theorem peak (a v : Word) (s : Stack) (room : (a :: s).length + 2 ≤ 64) :
    (v :: a :: a :: s).length ≤ 64 := by
  simpa using room

/-- Regular set leaves may trap. Only evaluate a reached leaf. -/
inductive Expr where
  | lit (value : Word)
  | regex (index : Nat)
  | either (l r : Expr)
  | both (l r : Expr)
  | diff (l r : Expr)

abbrev Match := Nat → Bytes → Option Bool

def accepts (bytes : Word → Bytes) (query : Match) (candidate : Bytes) : Expr → Option Bool
  | .lit v => some (decide (candidate = bytes v))
  | .regex i => query i candidate
  | .either l r => do
    if ← accepts bytes query candidate l then return true
    accepts bytes query candidate r
  | .both l r => do
    if ← accepts bytes query candidate l then accepts bytes query candidate r else return false
  | .diff l r => do
    if ← accepts bytes query candidate l then return !(← accepts bytes query candidate r)
    return false

/-- Branch destinations for the three operators in patternTest. A
difference exchanges the right subtree's success and failure edges. -/
def lower (m : TextPool.Data) (resolve : Resolve) (query : Match) : Expr → Edge → Edge → Edge
  | .lit v, yes, no => branch m resolve v yes no
  | .regex i, yes, no => fun stack => do
    let a :: _ := stack | none
    if ← query i (payload m (resolve a)) then yes stack else no stack
  | .either l r, yes, no => lower m resolve query l yes (lower m resolve query r yes no)
  | .both l r, yes, no => lower m resolve query l (lower m resolve query r yes no) no
  | .diff l r, yes, no => lower m resolve query l (lower m resolve query r no yes) no

def choose (value : Option Bool) (yes no : Edge) (stack : Stack) :=
  match value with
  | .some true => yes stack
  | .some false => no stack
  | none => none

theorem preserves (m : TextPool.Data) (resolve : Resolve) (query : Match)
    (a : Word) (s : Stack) (e : Expr) (yes no : Edge) :
    lower m resolve query e yes no (a :: s) =
      choose (accepts (fun v => payload m (resolve v)) query (payload m (resolve a)) e)
        yes no (a :: s) := by
  induction e generalizing yes no with
  | lit v =>
    simp only [lower, literal_branch, accepts]
    split <;> simp_all [choose]
  | regex i =>
    cases h : query i (payload m (resolve a)) with
    | none => simp [lower, accepts, choose, h]
    | some b => cases b <;> simp [lower, accepts, choose, h]
  | either l r il ir | both l r il ir | diff l r il ir =>
    simp only [lower, il, accepts]
    cases h : accepts (fun v => payload m (resolve v)) query (payload m (resolve a)) l with
    | none => rfl
    | some b =>
      cases b <;> simp only [choose, ir] <;>
        cases hr : accepts (fun v => payload m (resolve v)) query (payload m (resolve a)) r with
          | none => rfl
          | some c => cases c <;> rfl

def expr : Tree Word → Expr
  | .leaf v => .lit v
  | .union l r => .either (expr l) (expr r)

theorem tree_result (bytes : Word → Bytes) (query : Match) (candidate : Bytes)
    (t : Tree Word) :
    accepts bytes query candidate (expr t) =
      some (member (fun v => decide (candidate = bytes v)) t) := by
  induction t with
  | leaf => rfl
  | union l r il ir =>
    simp only [expr, accepts, il, ir, member]
    cases member (fun v => decide (candidate = bytes v)) l <;> rfl

/-- The complete finite literal case. For each accepted fold the emitted
branch model selects membership by contents and returns the exact input
handle and all prior stack words, even with repeated or joined strings. -/
theorem folded_branch (m : TextPool.Data) (resolve : Resolve) (query : Match)
    (a : Word) (s : Stack) {xs : List Word} {t : Tree Word} (ok : parse xs = some t) :
    lower m resolve query (expr t) (fun k => some (true, k)) (fun k => some (false, k)) (a :: s) =
      some (xs.any (fun v => decide (payload m (resolve a) = payload m (resolve v))), a :: s) := by
  rw [preserves, tree_result]
  have agree : ∀ f : Word → Bool, member f t = xs.any f := by
    intro f
    apply Bool.eq_iff_iff.mpr
    rw [exact_choice ok, List.any_eq_true]
  rw [agree]
  generalize xs.any _ = b
  cases b <;> rfl

end Axiom.Native.TextChoices
