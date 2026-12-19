/-!
# Bounded shape graphs for the SVG exporter

The input is a stream of resolved shape operations. A primitive carries
its coverage at one point. Shape fields, coordinates, path tokenization
and the SVG renderer are external. References must name previous nodes.
We distinguish parser nesting (24) from expanded render depth (32).
-/

namespace Axiom.Native.Svg

theorem layout (i k f b : Nat) (source : 2000010 + 8*i + 8 ≤ 2048500)
    (node : k < 256) (field : f < 8) (byte : b < 8192) :
    let row := 2000010 + 8*i
    let cache := 1940000 + (row - 2000010) / 8
    let slot := 1946061 + 8*k + f
    cache = 1940000 + i ∧ 1940000 ≤ cache ∧ cache < 1946061 ∧
    1946061 ≤ slot ∧ slot < 1948109 ∧ slot < 1948110 ∧
    1975010 ≤ 1975010 + b ∧ 1975010 + b < 1983202 ∧
    1983202 ≤ row ∧ row + 7 < 2048500 ∧ 2048500 < 2048576 := by
  dsimp
  omega

theorem separate (i j f h : Nat) (a : f < 8) (b : h < 8) :
    1946061 + 8*i + f = 1946061 + 8*j + h ↔ i = j ∧ f = h := by omega

inductive Status where
  | unseen
  | active
  | complete (id : Nat)

def cached (tag : Int) : Status :=
  if tag < 0 then .active else if tag = 0 then .unseen else .complete (tag - 1).toNat

theorem tags (id : Nat) (valid : id < 256) :
    cached 0 = .unseen ∧ cached (-1) = .active ∧
    0 < (id : Int) + 1 ∧ (id : Int) + 1 ≤ 256 ∧
    cached ((id : Int) + 1) = .complete id := by
  refine ⟨rfl, rfl, by omega, by omega, ?_⟩
  rw [cached, if_neg (by omega), if_neg (by omega)]
  congr 1
  omega

inductive Op where
  | union | inter | minus
  deriving DecidableEq

/-- A subtractive mask starts white and paints the right shape black.
An intersection starts clear and paints the right shape white. -/
def masked (op : Op) (a b : Bool) : Bool :=
  if op = .union then a || b
  else
    let subtract := decide (op = .minus)
    let white := if b then !subtract else subtract
    a && white

def region (op : Op) (a b : Bool) : Bool :=
  match op with
  | .union => a || b
  | .inter => a && b
  | .minus => a && !b

theorem mask_exact (op : Op) (a b : Bool) : masked op a b = region op a b := by
  cases op <;> cases a <;> cases b <;> decide

inductive Body where
  | atom (hit : Bool)
  | link (op : Op) (left right : Nat)

def earlier (endId : Nat) : Body → Prop
  | .atom _ => True
  | .link _ a b => a < endId ∧ b < endId

structure Row where
  body : Body
  cost : Nat
  depth : Nat

structure Table where
  size : Nat
  read : Nat → Row

def measure (t : Table) : Body → Row
  | .atom hit => ⟨.atom hit, 1, 0⟩
  | .link op a b => ⟨.link op a b, 1 + (t.read a).cost + (t.read b).cost,
      1 + max (t.read a).depth (t.read b).depth⟩

def Good (t : Table) : Prop :=
  t.size ≤ 256 ∧ ∀ i, i < t.size →
    earlier i (t.read i).body ∧ t.read i = measure t (t.read i).body ∧
    (t.read i).cost ≤ 2048 ∧ (t.read i).depth ≤ 32

theorem empty (rows : Nat → Row) : Good ⟨0, rows⟩ :=
  ⟨Nat.zero_le _, fun _ h => False.elim (Nat.not_lt_zero _ h)⟩

def add (t : Table) (r : Row) : Table :=
  ⟨t.size + 1, fun j => if j = t.size then r else t.read j⟩

def make (t : Table) (s : Body) : Option (Table × Nat) :=
  if t.size < 256 ∧ (measure t s).cost ≤ 2048 ∧ (measure t s).depth ≤ 32
  then some (add t (measure t s), t.size) else none

theorem accepted (t : Table) (s : Body) :
    (make t s).isSome ↔
      t.size < 256 ∧ (measure t s).cost ≤ 2048 ∧ (measure t s).depth ≤ 32 := by
  unfold make
  split <;> simp_all

/-- Bound the intermediate sums before the rendering budget check. -/
theorem intermediate {t : Table} (ok : Good t) (s : Body) (known : earlier t.size s) :
    (measure t s).cost ≤ 4097 ∧ (measure t s).depth ≤ 33 ∧
    4097 < 2^63 := by
  cases s with
  | atom => simp [measure]
  | link op a b =>
    obtain ⟨_, _, ca, da⟩ := ok.2 a known.1
    obtain ⟨_, _, cb, db⟩ := ok.2 b known.2
    simp only [measure]
    omega

private theorem stable (t : Table) (r : Row) (s : Body) (known : earlier t.size s) :
    measure (add t r) s = measure t s := by
  cases s with
  | atom => rfl
  | link op a b =>
    simp only [earlier] at known
    simp [measure, add, show a ≠ t.size by omega, show b ≠ t.size by omega]

theorem extend {t : Table} (ok : Good t) {s : Body} (known : earlier t.size s)
    {u : Table} {id : Nat} (success : make t s = some (u, id)) :
    Good u ∧ id = t.size ∧ u.size = t.size + 1 ∧ u.read id = measure t s ∧
    ∀ j, j < t.size → u.read j = t.read j := by
  unfold make at success
  split at success
  · next bound =>
    cases success
    refine ⟨⟨by change t.size + 1 ≤ 256; omega, ?_⟩, rfl, rfl, by simp [add], ?_⟩
    · intro i inside
      change i < t.size + 1 at inside
      by_cases same : i = t.size
      · subst i
        have body : (measure t s).body = s := by cases s <;> rfl
        rw [show (add t (measure t s)).read t.size = measure t s by simp [add], body,
          stable t _ _ known]
        exact ⟨known, rfl, bound.2⟩
      · have lt : i < t.size := by omega
        obtain ⟨refs, row, budgets⟩ := ok.2 i lt
        have valid : earlier t.size (t.read i).body := by
          cases h : (t.read i).body <;> simp [h, earlier] at refs ⊢ <;> omega
        rw [show (add t (measure t s)).read i = t.read i by simp [add, same],
          stable t _ _ valid]
        exact ⟨refs, row, budgets⟩
    · intro j before
      simp [add, Nat.ne_of_lt before]
  · contradiction

def combine (t : Table) (op : Op) (a b : Nat) : Option (Table × Nat) :=
  if a = b ∧ op ≠ .minus then some (t, a) else make t (.link op a b)

theorem combine_good {t u : Table} {op : Op} {a b id : Nat}
    (ok : Good t) (left : a < t.size) (right : b < t.size)
    (success : combine t op a b = some (u, id)) :
    Good u ∧ id < u.size ∧ (∀ i, i < t.size → u.read i = t.read i) ∧
    (id < t.size ↔ a = b ∧ op ≠ .minus) := by
  unfold combine at success
  split at success
  · next same =>
    cases success
    exact ⟨ok, left, fun _ _ => rfl, iff_of_true left same⟩
  · next distinct =>
    obtain ⟨good, fresh, size, _, stableRows⟩ :=
      extend ok (s := .link op a b) ⟨left, right⟩ success
    exact ⟨good, by omega, stableRows, iff_of_false (by omega) distinct⟩

theorem shortcut (t : Table) (a : Nat) (hit : Bool) :
    combine t .union a a = some (t, a) ∧ combine t .inter a a = some (t, a) ∧
    combine t .minus a a = make t (.link .minus a a) ∧
    masked .union hit hit = hit ∧ masked .inter hit hit = hit ∧
    masked .minus hit hit = false := by
  cases hit <;> simp [combine, mask_exact, region]

inductive Path (t : Table) : Nat → Nat → Prop where
  | step {i op a b j} (live : i < t.size) (row : (t.read i).body = .link op a b)
      (child : j = a ∨ j = b) : Path t i j
  | trans {i j k} (first : Path t i j) (second : Path t j k) : Path t i k

theorem decreasing {t : Table} (ok : Good t) {i j : Nat} (path : Path t i j) : j < i := by
  induction path with
  | step live row child =>
    have before := (ok.2 _ live).1
    rw [row, earlier] at before
    omega
  | trans _ _ ih₁ ih₂ => exact Nat.lt_trans ih₂ ih₁

theorem acyclic {t : Table} (ok : Good t) (i : Nat) : ¬Path t i i :=
  fun path => Nat.lt_irrefl i (decreasing ok path)

/-- The native operator guard tests the largest operand depth before
incrementing it. This equivalence applies when a node is needed. -/
theorem operator_guard (t : Table) (op : Op) (a b : Nat)
    (needed : ¬(a = b ∧ op ≠ .minus)) :
    (combine t op a b).isSome ↔
    t.size < 256 ∧ 1 + (t.read a).cost + (t.read b).cost ≤ 2048 ∧
      max (t.read a).depth (t.read b).depth < 32 := by
  rw [combine, if_neg needed, accepted]
  simp only [measure]
  omega

/-- Expand shared children once for each occurrence, including equal
operands of subtraction. Neither the cost nor depth field is consulted. -/
inductive Tree where
  | atom (hit : Bool)
  | link (op : Op) (left right : Tree)

def Tree.cost : Tree → Nat
  | .atom _ => 1
  | .link _ a b => 1 + a.cost + b.cost

def Tree.depth : Tree → Nat
  | .atom _ => 0
  | .link _ a b => 1 + max a.depth b.depth

def Tree.paint : Tree → Bool
  | .atom hit => hit
  | .link op a b => masked op a.paint b.paint

def Tree.contains : Tree → Bool
  | .atom hit => hit
  | .link op a b => region op a.contains b.contains

theorem paint_exact (tree : Tree) : tree.paint = tree.contains := by
  induction tree with
  | atom => rfl
  | link op a b ha hb => rw [Tree.paint, Tree.contains, ha, hb, mask_exact]

def expand (t : Table) : Nat → Nat → Option Tree
  | 0, _ => none
  | fuel + 1, i =>
    if i < t.size then
      match (t.read i).body with
      | .atom hit => some (.atom hit)
      | .link op a b =>
        match expand t fuel a, expand t fuel b with
        | some l, some r => some (.link op l r)
        | _, _ => none
    else none

theorem expand_exact {t : Table} (ok : Good t) (fuel i : Nat)
    (live : i < t.size) (enough : (t.read i).depth < fuel) :
    ∃ tree, expand t fuel i = some tree ∧
      tree.cost = (t.read i).cost ∧ tree.depth = (t.read i).depth := by
  induction fuel generalizing i with
  | zero => omega
  | succ n ih =>
    obtain ⟨refs, row, _⟩ := ok.2 i live
    cases body : (t.read i).body with
    | atom hit =>
      rw [body] at row
      refine ⟨.atom hit, ?_, ?_, ?_⟩
      · simp [expand, live, body]
      · rw [row]; rfl
      · rw [row]; rfl
    | link op a b =>
      rw [body, earlier] at refs
      rw [body] at row
      have depth := congrArg Row.depth row
      simp only [measure] at depth
      obtain ⟨l, left, lc, ld⟩ := ih a (Nat.lt_trans refs.1 live) (by omega)
      obtain ⟨r, right, rc, rd⟩ := ih b (Nat.lt_trans refs.2 live) (by omega)
      refine ⟨.link op l r, ?_, ?_, ?_⟩
      · simp [expand, live, body, left, right]
      · rw [Tree.cost, lc, rc, row]; rfl
      · rw [Tree.depth, ld, rd]
        exact depth.symm

theorem rendering {t : Table} (ok : Good t) (i : Nat) (live : i < t.size) :
    ∃ tree, expand t 33 i = some tree ∧ tree.cost ≤ 2048 ∧
      tree.depth ≤ 32 ∧ tree.paint = tree.contains := by
  obtain ⟨_, _, c, d⟩ := ok.2 i live
  obtain ⟨tree, out, cost, depth⟩ := expand_exact ok 33 i live (by omega)
  exact ⟨tree, out, by omega, by omega, paint_exact tree⟩

/-! ## Literal path commands
The input here is one ASCII command and its number and comma tokens.
Whitespace and signed decimal spelling have already been consumed. -/

def arity (byte : Nat) : Int :=
  let c := if 97 ≤ byte ∧ byte ≤ 122 then byte - 32 else byte
  if c = 72 ∨ c = 86 then 1
  else if c = 77 ∨ c = 76 ∨ c = 84 then 2
  else if c = 83 ∨ c = 81 then 4
  else if c = 67 then 6
  else if c = 90 then 0
  else -1

/-- Direct ASCII lists for H/V, M/L/T, S/Q, C and Z in either case. -/
def commands (c : Nat) : Int :=
  if c ∈ [72, 104, 86, 118] then 1
  else if c ∈ [77, 109, 76, 108, 84, 116] then 2
  else if c ∈ [83, 115, 81, 113] then 4
  else if c ∈ [67, 99] then 6
  else if c ∈ [90, 122] then 0
  else -1

theorem path_commands : ∀ c : Fin 128, arity c.val = commands c.val := by decide

inductive Arg where
  | number
  | comma

def operands (width count : Nat) (comma : Bool) : List Arg → Bool
  | [] => decide (comma = false ∧ (width = 0 ∨ (0 < count ∧ count % width = 0)))
  | .comma :: xs =>
    if comma = false ∧ 0 < count ∧ 0 < width then operands width count true xs else false
  | .number :: xs => if width = 0 then false else operands width (count + 1) false xs

def separated (count : Nat) (comma : Bool) : List Arg → Prop
  | [] => comma = false
  | .comma :: xs => comma = false ∧ 0 < count ∧ separated count true xs
  | .number :: xs => separated (count + 1) false xs

def numbers : List Arg → Nat
  | [] => 0
  | .comma :: xs => numbers xs
  | .number :: xs => 1 + numbers xs

theorem closed_path (xs : List Arg) : operands 0 0 false xs = true ↔ xs = [] := by
  cases xs with
  | nil => simp [operands]
  | cons x xs => cases x <;> simp [operands]

private theorem counted {w : Nat} (positive : 0 < w) (n : Nat) (comma : Bool) (xs : List Arg) :
    operands w n comma xs = true ↔
      separated n comma xs ∧ 0 < n + numbers xs ∧ (n + numbers xs) % w = 0 := by
  induction xs generalizing n comma with
  | nil => simp [operands, numbers, separated, Nat.ne_of_gt positive]
  | cons x xs ih =>
    cases x with
    | number =>
      rw [operands, if_neg (Nat.ne_of_gt positive), separated, numbers, ← Nat.add_assoc]
      exact ih (n + 1) false
    | comma =>
      rw [operands, separated, numbers]
      split
      · next ok => simp [ih, ok.1, ok.2.1]
      · next bad =>
        constructor
        · intro h; contradiction
        · intro h; exact False.elim (bad ⟨h.1.1, h.1.2.1, positive⟩)

/-- After a non-closing command, every comma lies between numbers and
the numbers form at least one complete operand group. -/
theorem operand_groups (w : Nat) (positive : 0 < w) (xs : List Arg) :
    operands w 0 false xs = true ↔
      separated 0 false xs ∧ ∃ k, 0 < k ∧ numbers xs = w * k := by
  rw [counted positive, Nat.zero_add]
  constructor
  · rintro ⟨ok, enough, exactCount⟩
    obtain ⟨k, size⟩ := Nat.dvd_of_mod_eq_zero exactCount
    refine ⟨ok, k, ?_, size⟩
    apply Nat.pos_of_ne_zero
    intro zero
    rw [zero, Nat.mul_zero] at size
    omega
  · rintro ⟨ok, k, nonempty, size⟩
    exact ⟨ok, by rw [size]; exact Nat.mul_pos positive nonempty,
      Nat.mod_eq_zero_of_dvd ⟨k, size⟩⟩

end Axiom.Native.Svg
