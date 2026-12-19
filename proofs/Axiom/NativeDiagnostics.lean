import Axiom.NativeDeclarationShapes

/-!
# Declaration diagnostics

The caller supplies the local group and equality of decoded literals.
One representative suffices. Each later value compares to the first
as equal, different, or not comparable. Nothing here assumes that a
syntax error denotes a value. This model does not prove literal decoding
or URI canonicalization. See NativeIssueIndex for scope ownership.
-/

namespace Axiom.Native.Diagnostics

inductive Evidence where
  | same | different | unknown
  deriving DecidableEq, Repr

open Evidence

/-- definitionStep in compiler/diagnostic-policy.ax. -/
def step (state : Nat) (known equal : Bool) : Nat :=
  if state = 2 ∨ !known then 2
  else if state = 1 ∨ !equal then 1 else 0

def advance (state : Nat) : Evidence → Nat
  | .same => step state true true
  | .different => step state true false
  | .unknown => step state false false

theorem step_bound (state : Nat) (known equal : Bool) :
    step state known equal < 3 := by
  unfold step
  split <;> first | decide | (split <;> decide)

theorem cannot_revive (state : Nat) (equal : Bool) :
    step state false equal = 2 ∧
    ∀ known equal, step 2 known equal = 2 := by
  simp [step]

/-- Precisely what is known after a prefix, for any initial state. -/
theorem fold_spec (xs : List Evidence) (s : Nat) (ok : s < 3) :
    xs.foldl advance s =
      if s = 2 ∨ unknown ∈ xs then 2
      else if s = 1 ∨ different ∈ xs then 1 else 0 := by
  induction xs generalizing s with
  | nil =>
    simp only [List.foldl_nil, List.not_mem_nil, or_false]
    split <;> first | omega | (split <;> omega)
  | cons x xs ih =>
    have bound : advance s x < 3 := by cases x <;> exact step_bound _ _ _
    rw [List.foldl_cons, ih _ bound]
    cases x <;> simp [advance, step] <;> grind

theorem conflict_iff (xs : List Evidence) :
    xs.foldl advance 0 = 1 ↔ unknown ∉ xs ∧ different ∈ xs := by
  rw [fold_spec xs 0 (by decide)]
  split <;> first | grind | (split <;> grind)

theorem unknown_iff (xs : List Evidence) :
    xs.foldl advance 0 = 2 ↔ unknown ∈ xs := by
  rw [fold_spec xs 0 (by decide)]
  split <;> grind

theorem order_independent {a b : List Evidence} (perm : a.Perm b) :
    a.foldl advance 0 = b.foldl advance 0 := by
  simp only [fold_spec a 0 (by decide), fold_spec b 0 (by decide),
    perm.mem_iff (a := unknown), perm.mem_iff (a := different)]

def observe (first next : Option Nat) : Evidence :=
  if first = none ∨ next = none then unknown
  else if first = next then same else different

def classify (first : Option Nat) (rest : List (Option Nat)) :=
  (rest.map (observe first)).foldl advance 0

/-- Comparing to the first declaration yields a conflict exactly for
known values with a differing pair, regardless of which one was first. -/
theorem unequal_values (first : Option Nat) (rest : List (Option Nat)) :
    classify first rest = 1 ↔
      none ∉ first :: rest ∧ ∃ x ∈ first :: rest, ∃ y ∈ first :: rest, x ≠ y := by
  rw [classify, conflict_iff]
  simp only [List.mem_map, List.mem_cons]
  constructor
  · rintro ⟨complete, y, mem, diff⟩
    have neq : first ≠ y ∧ first ≠ none ∧ y ≠ none := by unfold observe at diff; grind
    refine ⟨?_, first, Or.inl rfl, y, Or.inr mem, neq.1⟩
    rintro (h | h)
    · exact neq.2.1 h.symm
    · exact complete ⟨none, h, by simp [observe]⟩
  · rintro ⟨known, x, hx, y, hy, ne⟩
    have ok : first ≠ none := fun h => known (Or.inl h.symm)
    have value : ∀ u ∈ rest, u ≠ none := by
      intro u hu eq
      exact known (Or.inr (eq ▸ hu))
    constructor
    · rintro ⟨u, hu, bad⟩
      simp [observe, ok, value u hu] at bad
      split at bad <;> contradiction
    · have dif : ∃ u ∈ rest, first ≠ u := by grind
      obtain ⟨u, hu, unequal⟩ := dif
      exact ⟨u, hu, by simp [observe, ok, value u hu, unequal]⟩

def pack (state : Nat) (draft : Bool) := 2 * state + draft.toNat

theorem fields (s : Nat) (draft : Bool) (bound : s < 3) :
    pack s draft ≤ 5 ∧ pack s draft / 2 = s ∧ pack s draft % 2 = draft.toNat := by
  cases draft <;> simp [pack] <;> omega

theorem preserve_draft (s : Nat) (draft known equal : Bool) :
    let old := pack s draft
    let next := 2 * step (old / 2) known equal + old % 2
    next % 2 = old % 2 ∧ next ≤ 5 := by
  have := step_bound (pack s draft / 2) known equal
  dsimp only
  omega

theorem preserve_evidence (s : Nat) (draft : Bool) :
    let old := pack s draft
    let next := old - old % 2 + 1
    next % 2 = 1 ∧ next / 2 = s := by
  cases draft <;> simp [pack] <;> omega


/- A signature with an invalid split is handed back to the full reader.
The end sentinel indicates omission only after a successful split.
The interval hypothesis includes ordered cursors and faithful pairing. -/
open Axiom.Native.DeclarationShapes

def effectReport (stop : Nat) (ts : List Step) : Option Bool :=
  let parts := contractSlice stop ts
  if parts.1 ≥ stop then none else some (decide (parts.2 = stop))

theorem effect_report {stop start : Nat} {xs : List Step}
    (ok : Interval stop start xs) {q : Parts}
    (hit : contractScan 0 none xs = some q) :
    effectReport stop xs = some (decide (q.bang = none)) := by
  obtain ⟨_, ha, hb, hc, hd, he⟩ := contract_ranges ok hit
  have lt : ¬q.arrow.pos ≥ stop := by omega
  simp [effectReport, contractSlice, hit, lt, he]

theorem omitted_effects {stop start : Nat} {xs : List Step}
    (ok : Interval stop start xs) :
    effectReport stop xs = some true ↔
    ∃ arrow : Step, arrow.sign = .arrow ∧ outer 0 xs = [arrow] := by
  constructor
  · intro flag
    cases hit : contractScan 0 none xs with
    | none => simp [effectReport, contractSlice, hit] at flag
    | some q =>
      rw [effect_report ok hit] at flag
      have empty : q.bang = none := by simpa using flag
      obtain ⟨a, _, eq⟩ := (contract_exact xs q).mp hit
      exact ⟨q.arrow, a, by simpa [empty] using eq⟩
  · rintro ⟨arrow, ha, eq⟩
    have hit : contractScan 0 none xs = some ⟨arrow, none⟩ :=
      (contract_exact _ _).mpr (by simp [ha, eq])
    exact effect_report ok hit

theorem malformed_contract {stop : Nat} {xs : List Step}
    (bad : contractScan 0 none xs = none) :
    effectReport stop xs = none := by
  simp [effectReport, contractSlice, bad]

/- Each item is delimited by the next outer comma or the end cursor.
An empty interval, including one after a final comma, is none.
The caller supplies the interval recognition and membership evidence. -/
variable {α β : Type}

def items (accept : α → Bool) : List (Option α) → Bool
  | [] | none :: _ => false
  | some a :: rest => accept a && (rest.isEmpty || items accept rest)

def arity : List (Option α) → Nat
  | [] | none :: _ => 0
  | some _ :: rest =>
    let n := arity rest
    if rest.isEmpty || n > 0 then n + 1 else 0

theorem items_iff (accept : α → Bool) (xs : List (Option α)) :
    items accept xs = true ↔
      xs ≠ [] ∧ none ∉ xs ∧ ∀ a, some a ∈ xs → accept a = true := by
  induction xs with
  | nil => simp [items]
  | cons x xs ih =>
    cases x with
    | none => simp [items]
    | some a =>
      simp only [items, Bool.and_eq_true, Bool.or_eq_true, List.isEmpty_iff, ih,
        List.mem_cons, ne_eq, not_or]
      grind

theorem arity_spec (xs : List (Option α)) :
    (none ∈ xs → arity xs = 0) ∧ (none ∉ xs → arity xs = xs.length) := by
  induction xs with
  | nil => simp [arity]
  | cons x xs ih =>
    cases x with
    | none => simp [arity]
    | some a =>
      constructor
      · intro mem
        have h : none ∈ xs := by simpa using mem
        have ne : xs ≠ [] := by intro eq; simp [eq] at h
        simp [arity, ih.1 h, ne]
      · intro clean
        have h : none ∉ xs := by simpa using clean
        simp only [arity, ih.2 h, List.length_cons]
        cases xs <;> simp

theorem checked_arity {accept : α → Bool} {xs : List (Option α)}
    (ok : items accept xs = true) :
    arity xs = xs.length ∧ 0 < arity xs := by
  obtain ⟨ne, complete, _⟩ := (items_iff _ _).mp ok
  rw [(arity_spec xs).2 complete]
  exact ⟨rfl, List.length_pos_iff.mpr ne⟩

def member (direct unique listed : Bool) (expected supplied : Nat) : Bool :=
  direct && unique && expected > 0 && expected == supplied && listed

theorem argument_rule {xs : List (Option α)} {ys : List (Option β)}
    {p : α → Bool} {q : β → Bool}
    (valid : items p xs = true) (given : items q ys = true)
    (direct single bound listed : Bool) :
    member direct (single && bound) listed (arity xs) (arity ys) = true ↔
      direct ∧ single ∧ bound ∧ xs.length = ys.length ∧ listed := by
  obtain ⟨nx, pos⟩ := checked_arity valid
  have ny := (checked_arity given).1
  simp [member, nx, ny, show 0 < xs.length by omega, and_assoc]

theorem no_partial_match (xs : List (Option α)) (ys : List (Option β))
    (bad : none ∈ xs ∨ none ∈ ys) (single bound : Bool) :
    member true (single && bound) true (arity xs) (arity ys) = false := by
  rcases bad with h | h
  · simp [member, (arity_spec xs).1 h]
  · simp [member, (arity_spec ys).1 h]
    omega


/- Field evidence in values-index.ax, instances.ax and diagnostic-policy.ax.
We assume exact token keys, correctly classified declarations, and that
a slot lists precisely the children of the requested owner and spelling.
No raw record address is used as a key in this model. -/
namespace Fields

structure Child where
  key : Nat
  value : Bool
  plain : Bool

def observe (isPart : Bool) (state : Int) (c : Child) : Int :=
  if !isPart && state < 0 && c.value then
    if !c.plain then -3 else if state = -1 then -2 else state
  else state

theorem ordinal_unchanged (xs : List Child) (ordinal : Int) :
    xs.foldl (observe true) ordinal = ordinal := by
  induction xs with
  | nil => rfl
  | cons x xs ih => simpa [observe] using ih

theorem annotation_unchanged (xs : List Child) (a : Int) (pos : 0 ≤ a) :
    xs.foldl (observe false) a = a := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    rw [List.foldl_cons, show observe false a x = a by simp [observe, show ¬a < 0 by omega]]
    exact ih

theorem summary (xs : List Child) (s : Int) (valid : -3 ≤ s ∧ s ≤ -1) :
    xs.foldl (observe false) s =
      if s = -3 ∨ xs.any (fun c => c.value && !c.plain) then -3
      else if s = -2 ∨ xs.any Child.value then -2 else -1 := by
  induction xs generalizing s with
  | nil => simp; split <;> first | omega | (split <;> omega)
  | cons x xs ih =>
    have bound : -3 ≤ observe false s x ∧ observe false s x ≤ -1 := by
      unfold observe
      split <;> grind
    rw [List.foldl_cons, ih _ bound]
    cases a : x.value <;> cases b : x.plain <;> simp [observe, a, b, show s < 0 by omega] <;> grind

inductive Selection where
  | free | missing | single | ambiguous
  deriving DecidableEq, Repr

def choice (declared : Bool) (hits : Nat) : Selection :=
  if !declared then .free
  else if hits = 0 then .missing
  else if hits = 1 then .single else .ambiguous

/-- The list walk can stop at two hits, even if later children match. -/
def scan (hits : Nat) : List Child → Nat
  | [] => hits
  | c :: rest => if hits ≥ 2 then hits else scan (hits + c.value.toNat) rest

theorem scan_exact (xs : List Child) (hits : Nat) (bound : hits ≤ 2) :
    scan hits xs = min 2 (hits + (xs.filter Child.value).length) := by
  induction xs generalizing hits with
  | nil => simp [scan, Nat.min_eq_right bound]
  | cons x xs ih =>
    rw [scan]
    split
    · omega
    · rw [ih _ (by cases v : x.value <;> simp <;> omega)]
      cases v : x.value <;> simp [v] <;> omega

/-- The workspace uses an indexed fast path only for a zero or
one-element bucket. The list includes non-fields of that name. -/
def indexed : List Child → Nat
  | [] => 0
  | [x] => x.value.toNat
  | x :: y :: rest => scan 0 (x :: y :: rest)

theorem indexed_exact (xs : List Child) :
    indexed xs = min 2 (xs.filter Child.value).length := by
  match xs with
  | [] => rfl
  | [x] => cases v : x.value <;> simp [indexed, v]
  | x :: y :: rest => simp only [indexed, scan_exact _ 0 (by decide), Nat.zero_add]

theorem same_selection (declared : Bool) (xs : List Child) :
    choice declared (indexed xs) = choice declared (xs.filter Child.value).length := by
  rw [indexed_exact]
  unfold choice
  split <;> grind

theorem unknown_field {xs : List Child} (plain : ∀ c ∈ xs, c.value → c.plain)
    (key : Nat) :
    let bucket := xs.filter fun c => c.key == key
    let code := xs.foldl (observe false) (-1)
    (choice (decide (code < -1)) (indexed bucket) = .missing ∧ code = -2) ↔
      (∃ c ∈ xs, c.value) ∧ ¬∃ c ∈ xs, c.key = key ∧ c.value := by
  have clean : xs.any (fun c => c.value && !c.plain) = false := by
    simp
    grind
  dsimp only
  rw [same_selection, summary _ _ (by decide)]
  have absent (n : Nat) : choice true n = .missing ↔ n = 0 := by
    unfold choice
    split <;> grind
  cases present : xs.any Child.value with
  | false =>
    have neg : ¬∃ c ∈ xs, c.value := by rw [← List.any_eq_true]; simp [present]
    simp [clean, neg]
  | true =>
    have yes : ∃ c ∈ xs, c.value := List.any_eq_true.mp present
    simp [clean, yes, absent, List.filter_eq_nil_iff]
    grind

/-- A canonical path representative is no later than the physical
parent in logical order. Changing storage regions preserves ascent. -/
theorem earlier_parent (first parent child : Nat) (old : parent < child)
    (localFirst : first ≤ parent) : first < child := Nat.lt_of_le_of_lt localFirst old

end Fields

/- A parent path links the assignment to the enclosing file. The
adapter supplies each local lookup and the logical rank of each
record. An anonymous component has no competing local binding. -/
namespace Handler

structure Link where
  rank : Nat
  anonymous : Bool
  selected : Option Nat

def complete : Nat → List Link → Bool
  | _, [] => true
  | parent, x :: rest =>
    parent < x.rank && (x.anonymous || x.selected == some x.rank) && complete x.rank rest

theorem progress {path : List Link} {root : Nat} (ok : complete root path = true) :
    ∀ x ∈ path, root < x.rank ∧ (x.anonymous = false → x.selected = some x.rank) := by
  induction path generalizing root with
  | nil => simp
  | cons head rest ih =>
    simp only [complete, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq] at ok
    have tail := ih ok.2
    simp only [List.mem_cons]
    grind

theorem reject_ambiguous {path : List Link} {x : Link} (mem : x ∈ path)
    (named : x.anonymous = false) (ambiguous : x.selected = none) (root : Nat) :
    complete root path = false := by
  cases eq : complete root path with
  | false => rfl
  | true => have := (progress eq x mem).2 named; simp [ambiguous] at this

def permitted (root : Nat) (chain : List Link)
    (eventField oneWrite fileValue direct listed : Bool) :=
  member direct (complete root chain && eventField && oneWrite && fileValue) listed 1 1

theorem requires_owner {root : Nat} {chain : List Link} {eventField oneWrite fileValue direct listed : Bool}
    (ok : permitted root chain eventField oneWrite fileValue direct listed = true) :
    eventField ∧ oneWrite ∧ fileValue ∧ direct ∧ listed ∧
      ∀ x ∈ chain, x.anonymous = false → x.selected = some x.rank := by
  simp [permitted, member] at ok
  obtain ⟨⟨hd, ⟨⟨⟨hc, he⟩, hw⟩, hf⟩⟩, hl⟩ := ok
  exact ⟨he, hw, hf, hd, hl, fun x hx => (progress hc x hx).2⟩

end Handler

/- A directory query has no file contents. The caller supplies the
canonical root-relative prefixes that traversal actually cancelled. -/
def evidenced (known : List Nat) (cancelled : List Nat) :=
  cancelled.all (fun k => known.contains k)

theorem evidence_iff (known cancelled : List Nat) :
    evidenced known cancelled = true ↔ ∀ k ∈ cancelled, k ∈ known := by
  simp [evidenced]

theorem missing_directory {known cancelled : List Nat} {k : Nat}
    (needed : k ∈ cancelled) (absent : k ∉ known) :
    evidenced known cancelled = false := by
  cases e : evidenced known cancelled with
  | false => rfl
  | true => exact (absent ((evidence_iff _ _).mp e _ needed)).elim

end Axiom.Native.Diagnostics
