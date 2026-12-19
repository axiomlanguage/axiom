import Axiom.NativePattern

/-!
# Bounded structural text pattern queries

The text path in `compiler/pattern-values.ax` uses the matcher in
`filename-match.ax` after indexing. Input is a list of decoded scalar
values. Assume exclusive use of the buffers and valid parser output,
including the flag for digit or word categories. This model checks the
results and fuel of one branch without repetition, alternatives or
groups. The separate stack and loop invariants also apply to larger
patterns given the stack traces modeled in NativePattern. No parser or
general regular expression equivalence is claimed.
-/

namespace Axiom.Native.Pattern.Text

/-- A paired JSON surrogate produces a scalar beyond the BMP. -/
theorem surrogate (a b : Nat) (high : 55296 ≤ a ∧ a ≤ 56319)
    (low : 56320 ≤ b ∧ b ≤ 57343) :
    let c := 65536 + (a - 55296) * 1024 + b - 56320
    65536 ≤ c ∧ c ≤ 1114111 ∧
    (c - 65536) / 1024 + 55296 = a ∧ (c - 65536) % 1024 + 56320 = b := by
  dsimp
  omega

theorem decode_pair (code p q stop : Nat) (scalar : code ≤ 1114111)
    (next : p < q ∧ q ≤ stop ∧ stop ≤ 1939997) :
    let pair := code * 2000000 + q
    pair < 2^63 ∧ pair / 2000000 = code ∧ pair % 2000000 = q ∧
    stop - q < stop - p := by
  dsimp
  omega

/-- Every active stack record, parser node, pattern scalar and candidate
scalar lies in its own region. A failed push cannot alias either input. -/
theorem buffers {ns len ptr : Nat} {s : Stack} (trace : Trace ns len s ptr)
    (nodes : ns ≤ 700) (size : len ≤ 512) (p i j : Nat)
    (source : p < 2048) (live : i < ns) (input : j < len)
    (m : Memory) (values : Fin 5 → Word) :
    let after := write m (address s.length) 1985010 values
    1975010 ≤ node i ∧ node i + 5 < 1979210 ∧ 1979210 < address 0 ∧
    address s.length ≤ 1985010 ∧
    1993500 + p < 1995548 ∧ 1995600 + j < 1996112 ∧
    after (1993500 + p) = m (1993500 + p) ∧ after (1995600 + j) = m (1995600 + j) := by
  have cells := decode_bounds p j source (by omega)
  have stable := (push_storage trace m values).1
  exact ⟨by unfold node; omega, by unfold node; omega, by decide,
    (stack_invariant trace).2, by omega, by omega, stable _ (by omega), stable _ (by omega)⟩

/-- A text group that consumed nothing either leaves the repetition
immediately or strictly decreases the number of required rounds left. -/
theorem empty_round (done least most : Nat) (limit : least ≤ most ∧ most ≤ 1001)
    (pending : done < most) :
    done + 1 ≤ 1001 ∧
    (done + 1 ≥ least ∨ (done + 1 < most ∧ least - (done + 1) < least - done)) := by omega

def white (c : Nat) : Bool :=
  decide ((9 ≤ c ∧ c ≤ 13) ∨ c = 32 ∨ c = 133 ∨ c = 160 ∨ c = 5760 ∨
    (8192 ≤ c ∧ c ≤ 8202) ∨ c = 8232 ∨ c = 8233 ∨ c = 8239 ∨ c = 8287 ∨ c = 12288)

theorem space_table (c : Nat) :
    white c = true ↔ c ∈ [9, 10, 11, 12, 13, 32, 133, 160, 5760, 8192, 8193, 8194, 8195,
      8196, 8197, 8198, 8199, 8200, 8201, 8202, 8232, 8233, 8239, 8287, 12288] := by
  simp [white]
  omega

def digit (c : Nat) := decide (48 ≤ c ∧ c ≤ 57)

def word (c : Nat) := digit c || decide (c = 95 ∨ (65 ≤ c ∧ c ≤ 90) ∨ (97 ≤ c ∧ c ≤ 122))

def category (kind c : Nat) : Bool :=
  let hit := if kind = 100 ∨ kind = 68 then digit c
    else if kind = 119 ∨ kind = 87 then word c else white c
  if kind < 97 then !hit else hit

theorem categories (c : Nat) :
    category 100 c = digit c ∧ category 68 c = !digit c ∧
    category 119 c = word c ∧ category 87 c = !word c ∧
    category 115 c = white c ∧ category 83 c = !white c := by
  simp [category]

inductive Item where
  | interval (low high : Nat)
  | special (kind : Nat)

def test (c : Nat) : Item → Bool
  | .interval low high => decide (low ≤ c ∧ c ≤ high)
  | .special kind => category kind c

def comparisons (c : Nat) : List Item → Nat
  | [] => 0
  | x :: xs => if test c x then 1 else comparisons c xs + 1

def classLoop (c : Nat) (excluded : Bool) : List Item → Nat → Bool × Nat
  | [], fuel => (excluded, fuel)
  | _ :: _, 0 => (false, 0)
  | x :: xs, fuel + 1 =>
    if test c x then (!excluded, fuel) else classLoop c excluded xs fuel

theorem class_bound (c : Nat) (xs : List Item) : comparisons c xs ≤ xs.length := by
  induction xs with
  | nil => exact Nat.le_refl 0
  | cons x xs ih => rw [comparisons, List.length_cons]; split <;> omega

/-- The local zero on exhaustion is provisional. The outer loop lacks
the next tick to accept or to report a definite miss. -/
theorem class_result (c : Nat) (excluded : Bool) (xs : List Item) (fuel : Nat) :
    classLoop c excluded xs fuel =
      if comparisons c xs ≤ fuel then
        (xs.any (test c) != excluded, fuel - comparisons c xs)
      else (false, 0) := by
  induction xs generalizing fuel with
  | nil => cases excluded <;> simp [classLoop, comparisons]
  | cons x xs ih =>
    cases fuel <;> cases hit : test c x <;> cases excluded <;>
      simp [classLoop, comparisons, hit, ih]

inductive Atom where
  | literal (c : Nat)
  | dot
  | category (kind : Nat)
  | members (excluded : Bool) (items : List Item)
  | beginText
  | endText

def rune (c : Nat) : Atom → Bool
  | .literal d => c == d
  | .dot => c != 10
  | .category kind => category kind c
  | .members excluded xs => xs.any (test c) != excluded
  | _ => false

theorem membership (c : Nat) (xs : List Item) :
    (rune c (.members false xs) = true ↔ ∃ x ∈ xs, test c x = true) ∧
    (rune c (.members true xs) = true ↔ ¬∃ x ∈ xs, test c x = true) := by
  rw [← List.any_eq_true]
  cases h : xs.any (test c) <;> simp [rune, h]

def advance (input : List Nat) (p : Nat) : Atom → Option Nat
  | .beginText => if p = 0 then some p else none
  | .endText => if p = input.length then some p else none
  | atom => input[p]?.bind fun c => if rune c atom then some (p + 1) else none

theorem anchors (input : List Nat) (p q : Nat) :
    (advance input p .beginText = some q ↔ p = 0 ∧ q = p) ∧
    (advance input p .endText = some q ↔ p = input.length ∧ q = p) := by
  simp only [advance]
  split <;> split <;> simp_all [eq_comm]

theorem dot (input : List Nat) (p q : Nat) :
    advance input p .dot = some q ↔ q = p + 1 ∧ ∃ c, input[p]? = some c ∧ c ≠ 10 := by
  cases h : input[p]? with
  | none => simp [advance, h]
  | some c => by_cases eq : c = 10 <;> simp [advance, h, rune, eq] <;> omega

theorem advance_bound (input : List Nat) (p q : Nat) (a : Atom) (live : p ≤ input.length)
    (step : advance input p a = some q) : p ≤ q ∧ q ≤ input.length := by
  have stepAt (atom : Atom)
      (read : (input[p]?.bind fun c => if rune c atom then some (p + 1) else none) = some q) :
      p ≤ q ∧ q ≤ input.length := by
    obtain ⟨c, atP, result⟩ := Option.bind_eq_some_iff.mp read
    have size := (List.getElem?_eq_some_iff.mp atP).choose
    split at result
    · have := Option.some.inj result; omega
    · contradiction
  cases a with
  | beginText | endText =>
    simp only [advance] at step
    split at step
    · have := Option.some.inj step; omega
    · contradiction
  | _ => exact stepAt _ step

def finish (input : List Nat) : List Atom → Nat → Option Nat
  | [], p => some p
  | a :: rest, p => (advance input p a).bind (finish input rest)

theorem span (input : List Nat) (body : List Atom) (p q : Nat)
    (live : p ≤ input.length) (ok : finish input body p = some q) :
    p ≤ q ∧ q ≤ input.length := by
  induction body generalizing p with
  | nil => rw [finish] at ok; have := Option.some.inj ok; omega
  | cons a rest ih =>
    rw [finish] at ok
    obtain ⟨k, step, later⟩ := Option.bind_eq_some_iff.mp ok
    have bounds := advance_bound input p k a live step
    have := ih k bounds.2 later
    omega

def extra (input : List Nat) (p : Nat) (a : Atom) : Nat :=
  match a, input[p]? with
  | .members _ xs, some c => comparisons c xs
  | _, _ => 0

def nodes : List Atom → Nat
  | [] => 0
  | .members _ xs :: rest => 1 + xs.length + nodes rest
  | _ :: rest => 1 + nodes rest

/-- One outer step per atom, an extra step per tested class item and
one final step on reaching the end of the branch. -/
def ticks (input : List Nat) : List Atom → Nat → Nat
  | [], _ => 1
  | a :: rest, p =>
    1 + extra input p a +
      match advance input p a with
      | none => 0
      | some q => ticks input rest q

theorem branch_bound (input : List Nat) (body : List Atom) (p : Nat) :
    ticks input body p ≤ nodes body + 1 := by
  induction body generalizing p with
  | nil => exact Nat.le_refl 1
  | cons a rest ih =>
    have used : 1 + extra input p a + nodes rest ≤ nodes (a :: rest) := by
      cases a with
      | members excluded items =>
        cases h : input[p]? with
        | none => simp [nodes, extra, h] <;> omega
        | some c => have := class_bound c items; simp [nodes, extra, h] <;> omega
      | _ => simp [nodes, extra]
    rw [ticks]
    split
    · omega
    · next q _ => have := ih q; omega

structure Trial where
  hit : Bool
  cost : Nat

/-- Root branch node, then its sequence. The full mode also requires
that the final position equal the input length. -/
def attempt (search : Bool) (input : List Nat) (body : List Atom) (p : Nat) : Trial :=
  let result := finish input body p
  ⟨if search then result.isSome else decide (result = some input.length), 1 + ticks input body p⟩

/-- The last tick may accept. A miss on that tick is still open. -/
def need (t : Trial) := t.cost + (if t.hit then 0 else 1)

def report (fuel : Nat) (t : Trial) : Option Bool :=
  if need t ≤ fuel then some t.hit else none

/-- Search keeps a single fuel counter, advancing the start only
on a definite miss. A full match uses the singleton list [0]. -/
def scan (probe : Nat → Trial) : List Nat → Nat → Option Bool
  | [], _ => some false
  | p :: rest, fuel =>
    if need (probe p) ≤ fuel then
      if (probe p).hit then some true else scan probe rest (fuel - (probe p).cost)
    else none

def plan (probe : Nat → Trial) : List Nat → Trial
  | [] => ⟨false, 0⟩
  | p :: rest =>
    if (probe p).hit then probe p else
      let later := plan probe rest
      ⟨later.hit, (probe p).cost + later.cost⟩

theorem first_hit (probe : Nat → Trial) (positions : List Nat) :
    (plan probe positions).hit = true ↔ ∃ p ∈ positions, (probe p).hit = true := by
  induction positions with
  | nil => simp [plan]
  | cons p ps ih => cases h : (probe p).hit <;> simp [plan, h, ih]

private theorem reserve (probe : Nat → Trial) (cost : ∀ p, 0 < (probe p).cost)
    (positions : List Nat) : 0 < need (plan probe positions) := by
  cases positions with
  | nil => exact Nat.zero_lt_succ 0
  | cons p ps =>
    have := cost p
    rw [plan]
    split <;> simp only [need] <;> omega

/-- The sequential counter and an independent sum through the first
successful trial give the same observation, including exhaustion. -/
theorem shared_budget (probe : Nat → Trial) (cost : ∀ p, 0 < (probe p).cost)
    (positions : List Nat) (fuel : Nat) (positive : 0 < fuel) :
    scan probe positions fuel = report fuel (plan probe positions) := by
  induction positions generalizing fuel with
  | nil => simp [scan, plan, report, need, Nat.ne_of_gt positive]
  | cons p ps ih =>
    rw [scan, plan]
    by_cases hit : (probe p).hit = true
    · simp [hit, report]
    · have miss : (probe p).hit = false := by cases h : (probe p).hit <;> simp_all
      have step : need (probe p) = (probe p).cost + 1 := by simp [need, miss]
      have charge : need ⟨(plan probe ps).hit, (probe p).cost + (plan probe ps).cost⟩ =
          (probe p).cost + need (plan probe ps) := by simp [need, Nat.add_assoc]
      simp only [if_neg hit, step, report, charge]
      split
      · next room =>
        rw [ih _ (by omega), report]
        split <;> split <;> first | rfl | omega
      · have := reserve probe cost ps
        rw [if_neg (by omega)]

structure Query where
  bytes : Nat
  scalars : Nat
  parsed : Bool
  asciiOnly : Bool
  body : List Atom

/-- Input has already been decoded, so its elements are Unicode
scalars. The parser supplies the ASCII guard for d/D and w/W. -/
def admitted (q : Query) (input : List Nat) : Bool :=
  q.parsed && decide (q.bytes ≤ 4096 ∧ q.scalars ≤ 2048 ∧
    1 + nodes q.body ≤ 700 ∧ input.length ≤ 512) &&
    (!q.asciiOnly || input.all (fun c => c ≤ 127))

def check (q : Query) (input : List Nat) (search : Bool) : Option Bool :=
  if admitted q input then
    scan (attempt search input q.body)
      (if search then List.range (input.length + 1) else [0]) 200000
  else none

theorem non_ascii (q : Query) (input : List Nat) (search : Bool)
    (restricted : q.asciiOnly = true) (wide : ∃ c ∈ input, 127 < c) :
    check q input search = none := by
  obtain ⟨c, member, high⟩ := wide
  have bad : input.all (fun n => n ≤ 127) = false := by
    by_cases all : input.all (fun n => n ≤ 127) = true
    · have := List.all_eq_true.mp all c member
      simp at this
      omega
    · exact Bool.eq_false_iff.mpr all
  simp [check, admitted, restricted, bad]

/-- A single straight-line branch with the node guard always fits
the full-match budget. Its start is zero and it must reach the end. -/
theorem full (q : Query) (input : List Nat) :
    check q input false =
      if admitted q input then some (decide (finish input q.body 0 = some input.length))
      else none := by
  by_cases ok : admitted q input = true
  · have size : 1 + nodes q.body ≤ 700 := by
      simp only [admitted, Bool.and_eq_true, decide_eq_true_eq] at ok
      exact ok.1.2.2.2.1
    have ticksBound := branch_bound input q.body 0
    have room : need (attempt false input q.body 0) ≤ 200000 := by
      simp only [need, attempt, Bool.false_eq_true, ↓reduceIte]
      split <;> omega
    simp only [check, if_pos ok, Bool.false_eq_true, ↓reduceIte, scan, if_pos room]
    cases h : (attempt false input q.body 0).hit <;> simp [attempt] at h ⊢ <;> simp [h]
  · simp [check, ok]

def searchPlan (q : Query) (input : List Nat) :=
  plan (attempt true input q.body) (List.range (input.length + 1))

theorem search (q : Query) (input : List Nat) :
    check q input true = if admitted q input then report 200000 (searchPlan q input) else none := by
  have cost : ∀ p, 0 < (attempt true input q.body p).cost := by
    intro p; simp only [attempt]; omega
  simp only [check, ↓reduceIte, searchPlan, shared_budget _ cost _ _ (by decide : 0 < 200000)]

theorem search_found (q : Query) (input : List Nat) :
    (searchPlan q input).hit = true ↔
      ∃ p ≤ input.length, ∃ stop, finish input q.body p = some stop := by
  rw [searchPlan, first_hit]
  simp [attempt, Nat.lt_succ_iff, Option.isSome_iff_exists]

theorem search_open (q : Query) (input : List Nat) :
    check q input true = none ↔
      admitted q input = false ∨ 200000 < need (searchPlan q input) := by
  rw [search]
  cases admitted q input <;> simp [report]

/-- Wire codes from `textPattern` and the Boolean words used by
`valueCandidate`. An unknown result publishes neither word. -/
def code : Option Bool → Int
  | none => 0
  | some true => 1
  | some false => -1

def booleanWord (result : Int) : Option Nat :=
  if result = 0 then none else if result = 1 then some 7 else some 8

theorem observed (result : Option Bool) :
    (code result = 0 ↔ result = none) ∧
    booleanWord (code result) = result.map (fun b => if b then 7 else 8) := by
  cases result with
  | none => decide
  | some b => cases b <;> decide

end Axiom.Native.Pattern.Text
