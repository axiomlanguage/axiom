/-!
# Target differences and the order of work

Model the indexed sum in `crates/axiom-core/src/deltas.rs` and the
status rules in `compiler/target-plan.ax` after type and scope resolution.
A step carries a canonical comparison key, the text shown in findings
and its comparison with the first matching field of the chosen now.
Each root can have its own now. Its parts inherit that same comparison.
The reader starts with 16 remaining levels of parts. At zero it still
reads this node's steps. No token parsing or finding locations are modeled.
-/

namespace Axiom.Native.Deltas

structure Step where
  field : String
  key : String
  text : String
  reached : Bool
  deriving DecidableEq

/-- A list of field names and canonical values in source order. -/
def reached (field key : String) : List (String × String) → Bool
  | [] => false
  | (name, value) :: rest => if name = field then value == key else reached field key rest

theorem first_value (field key value : String) (before after : List (String × String))
    (noneEarlier : ∀ v ∈ before, v.1 ≠ field) :
    reached field key (before ++ (field, value) :: after) = true ↔ key = value := by
  induction before with
  | nil =>
    rw [List.nil_append, reached, if_pos rfl, beq_iff_eq]
    exact eq_comm
  | cons head rest ih =>
    obtain ⟨k, v⟩ := head
    have ne : k ≠ field := noneEarlier (k, v) (by simp)
    simpa [reached, ne] using ih (fun x h => noneEarlier x (by simp [h]))

inductive Tree where
  | node (name : String) (steps : List Step) (uses : List String) (parts : List Tree)

def Tree.name : Tree → String | .node name _ _ _ => name
def Tree.steps : Tree → List Step | .node _ steps _ _ => steps
def Tree.uses : Tree → List String | .node _ _ uses _ => uses
def Tree.parts : Tree → List Tree | .node _ _ _ parts => parts

abbrev depth : Nat := 16

def gives : Nat → Tree → List Step
  | 0, t => t.steps
  | n + 1, t => t.steps ++ t.parts.flatMap (gives n)

theorem descendant (n : Nat) (t : Tree) (step : Step) :
    step ∈ gives (n + 1) t ↔
    step ∈ t.steps ∨ ∃ child ∈ t.parts, step ∈ gives n child := by
  simp [gives]

/-- Each branch groups every descendant under one immediate part. -/
structure Branch where
  name : String
  steps : List Step

def branches : Nat → Tree → List Branch
  | 0, _ => []
  | n + 1, t => t.parts.map fun child => ⟨child.name, gives n child⟩

def supplies (parts : List Branch) (s : Step) : Bool :=
  parts.any fun part => part.steps.any fun x => x.field == s.field && x.key == s.key

theorem supplied (parts : List Branch) (s : Step) :
    supplies parts s = true ↔
    ∃ p ∈ parts, ∃ x ∈ p.steps, x.field = s.field ∧ x.key = s.key := by
  simp [supplies, List.any_eq_true]

/-- One-based last contributor for a canonical (field, key) pair.
Zero is the absence of an entry. Display text does not enter this index. -/
def lastOwner (s : Step) : List Branch → Nat
  | [] => 0
  | b :: bs =>
    match lastOwner s bs with
    | 0 => if supplies [b] s then 1 else 0
    | n + 1 => n + 2

/-- At zero the index tests coverage. After branch i the same lookup
detects a match in a strictly later branch, including nested steps. -/
theorem lastOwner_exact (s : Step) (bs : List Branch) (skip : Nat) :
    skip < lastOwner s bs ↔ supplies (bs.drop skip) s = true := by
  induction bs generalizing skip with
  | nil => simp [lastOwner, supplies]
  | cons b bs ih =>
    cases skip with
    | zero =>
      have tail := ih 0
      simp only [List.drop_zero] at tail ⊢
      have join : supplies (b :: bs) s = (supplies [b] s || supplies bs s) := by
        simp [supplies]
      rw [join, lastOwner]
      cases e : lastOwner s bs <;> simp [e] at tail ⊢ <;> simp [tail]
      cases supplies [b] s <;> decide
    | succ i =>
      rw [List.drop_succ_cons, ← ih, lastOwner]
      cases lastOwner s bs with
      | zero => cases supplies [b] s <;> simp
      | succ => simp

/-- The index preserves the filtered list, hence source order,
multiplicity and the spelling selected by the later deduplication. -/
theorem indexed_repeats (before rest : List Branch) (b : Branch) :
    b.steps.filter (fun s => decide (before.length + 1 < lastOwner s (before ++ b :: rest))) =
      b.steps.filter (supplies rest) := by
  apply List.filter_congr
  intro s _
  apply Bool.eq_iff_iff.mpr
  rw [decide_eq_true_eq, lastOwner_exact]
  simp

def gaps (own : List Step) (parts : List Branch) :=
  if own.isEmpty || parts.isEmpty then []
  else own.filter (fun s => !s.reached && !supplies parts s)

def surplus (own : List Step) (parts : List Branch) : List (String × Step) :=
  if own.isEmpty || parts.isEmpty then []
  else parts.flatMap fun p =>
    (p.steps.filter fun s => !(own.any fun x => x.field == s.field)).map fun s => (p.name, s)

theorem gap_exact (own : List Step) (parts : List Branch) (s : Step) :
    s ∈ gaps own parts ↔ own ≠ [] ∧ parts ≠ [] ∧ s ∈ own ∧ s.reached = false ∧
      ¬∃ p ∈ parts, ∃ x ∈ p.steps, x.field = s.field ∧ x.key = s.key := by
  rw [← supplied]
  cases own <;> cases parts <;> simp [gaps]

/-- Surplus is decided by the parent's field names alone. A different
key for an existing field can leave a gap without creating a surplus. -/
theorem surplus_exact (own : List Step) (parts : List Branch) (part : String) (s : Step) :
    (part, s) ∈ surplus own parts ↔ own ≠ [] ∧ parts ≠ [] ∧
      (∃ p ∈ parts, p.name = part ∧ s ∈ p.steps) ∧ ∀ x ∈ own, x.field ≠ s.field := by
  cases own <;> cases parts <;> simp [surplus, List.mem_flatMap] <;> grind

def Step.said (s : Step) := s.field ++ " = " ++ s.text

/-- Compare a branch only with strictly later branches. Repeating a
step inside one branch alone does not count. -/
def repeats : List Branch → List String
  | [] => []
  | p :: later =>
    (p.steps.filter (supplies later)).map Step.said ++ repeats later

def keepFirst : List String → List String
  | [] => []
  | s :: rest => s :: (keepFirst rest).filter (fun x => x != s)

def twice (parts : List Branch) := keepFirst (repeats parts)

theorem keep_mem (xs : List String) (x : String) :
    x ∈ keepFirst xs ↔ x ∈ xs := by
  induction xs with
  | nil => simp [keepFirst]
  | cons head rest ih =>
    by_cases same : x = head <;> simp [keepFirst, same, ih]

private theorem unique (xs : List String) : (keepFirst xs).Nodup := by
  induction xs with
  | nil => simp [keepFirst]
  | cons x rest ih =>
    rw [keepFirst, List.nodup_cons]
    exact ⟨by simp, List.Sublist.nodup List.filter_sublist ih⟩

theorem twice_unique (parts : List Branch) : (twice parts).Nodup := unique _

theorem twice_exact (parts : List Branch) (text : String) :
    text ∈ twice parts ↔ ∃ before part later, parts = before ++ part :: later ∧
      ∃ s ∈ part.steps, s.said = text ∧
      ∃ p ∈ later, ∃ x ∈ p.steps, x.field = s.field ∧ x.key = s.key := by
  rw [twice, keep_mem]
  induction parts with
  | nil =>
    constructor
    · intro bad; cases bad
    · rintro ⟨before, part, later, impossible, _⟩
      cases before <;> contradiction
  | cons head rest ih =>
    rw [repeats, List.mem_append, ih]
    constructor
    · rintro (first | after)
      · obtain ⟨s, chosen, displayed⟩ := List.mem_map.mp first
        obtain ⟨member, duplicate⟩ := List.mem_filter.mp chosen
        exact ⟨[], head, rest, rfl, s, member, displayed, (supplied _ _).mp duplicate⟩
      · obtain ⟨before, part, later, rfl, found⟩ := after
        exact ⟨head :: before, part, later, rfl, found⟩
    · rintro ⟨before, part, later, eq, found⟩
      cases before with
      | nil =>
        obtain ⟨rfl, rfl⟩ := List.cons.inj eq
        obtain ⟨s, member, displayed, duplicate⟩ := found
        exact Or.inl (List.mem_map.mpr
          ⟨s, List.mem_filter.mpr ⟨member, (supplied _ _).mpr duplicate⟩, displayed⟩)
      | cons a before =>
        exact Or.inr ⟨before, part, later, (List.cons.inj eq).2, found⟩

/-- A cut-off node acts as a leaf. An empty node is never complete. -/
def done : Nat → Tree → Bool
  | 0, t => !t.steps.isEmpty && t.steps.all Step.reached
  | n + 1, t => (!t.steps.isEmpty || !t.parts.isEmpty) &&
      t.steps.all Step.reached && t.parts.all (done n)

/-- Every retained leaf must state something. Otherwise no collection
of reached steps can establish completion of the whole tree. -/
def supported : Nat → Tree → Prop
  | 0, t => t.steps ≠ []
  | n + 1, t =>
    (t.steps ≠ [] ∨ t.parts ≠ []) ∧ ∀ child ∈ t.parts, supported n child

theorem done_exact (n : Nat) (t : Tree) :
    done n t = true ↔ supported n t ∧ ∀ step ∈ gives n t, step.reached = true := by
  induction n generalizing t with
  | zero => simp [done, supported, gives, List.all_eq_true]
  | succ n ih =>
    simp only [done, supported, Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
      List.all_eq_true, ih, descendant]
    constructor
    · rintro ⟨⟨someStep, own⟩, children⟩
      refine ⟨⟨by simpa using someStep, fun c member => (children c member).1⟩, ?_⟩
      rintro step (here | ⟨child, member, below⟩)
      · exact own step here
      · exact (children child member).2 step below
    · rintro ⟨⟨someStep, supportedParts⟩, all⟩
      refine ⟨⟨by simpa using someStep, fun step h => all step (.inl h)⟩, ?_⟩
      intro child member
      exact ⟨supportedParts child member, fun step h => all step (.inr ⟨child, member, h⟩)⟩

/-- Rust collects sibling completion flags in a map keyed by name.
A later entry with the same name replaces an earlier one. -/
def finished (n : Nat) (name : String) : List Tree → Option Bool
  | [] => none
  | t :: rest =>
    match finished n name rest with
    | some result => some result
    | none => if t.name = name then some (done n t) else none

theorem missing_name (n : Nat) (name : String) (siblings : List Tree)
    (missing : ∀ t ∈ siblings, t.name ≠ name) : finished n name siblings = none := by
  induction siblings with
  | nil => rfl
  | cons t rest ih =>
    have other := missing t (by simp)
    have later := ih (fun x h => missing x (by simp [h]))
    simp [finished, later, other]

theorem last_name (n : Nat) (t : Tree) (before after : List Tree)
    (last : ∀ u ∈ after, u.name ≠ t.name) :
    finished n t.name (before ++ t :: after) = some (done n t) := by
  induction before with
  | nil => simp [finished, missing_name _ _ _ last]
  | cons head rest ih => simp [finished, ih]

def leaf (path : String) :=
  String.ofList (path.toList.reverse.takeWhile (fun c => c != '.')).reverse

def complete (n : Nat) (siblings : List Tree) (t : Tree) :=
  (finished n t.name siblings).getD false

def waits (n : Nat) (siblings : List Tree) (held : Bool) (t : Tree) :=
  held || t.uses.any (fun ref => finished n (leaf ref) siblings == some false)

theorem waiting (n : Nat) (siblings : List Tree) (held : Bool) (t : Tree) :
    waits n siblings held t = true ↔
    held = true ∨ ∃ ref ∈ t.uses, finished n (leaf ref) siblings = some false := by
  simp [waits, List.any_eq_true]

inductive Status where
  | done | later | next
  deriving DecidableEq

def stuck (children : List Status) :=
  children.any (fun s => decide (s ≠ .done)) && !decide (Status.next ∈ children)

theorem stuck_exact (children : List Status) :
    stuck children = true ↔
    (∃ s ∈ children, s ≠ .done) ∧ Status.next ∉ children := by
  simp [stuck, List.any_eq_true]

def choose (reached waits : Bool) (children : List Status) : Status :=
  if reached then .done else if waits || stuck children then .later else .next

/-- Compute child states using the sibling completion snapshot.
The recursion decreases even for cyclic uses. -/
def order : Nat → List Tree → Bool → Tree → Status
  | 0, siblings, held, t => choose (complete 0 siblings t) (waits 0 siblings held t) []
  | n + 1, siblings, held, t =>
    let reached := complete (n + 1) siblings t
    let blocked := waits (n + 1) siblings held t
    let children := t.parts.map (order n t.parts (blocked && !reached))
    choose reached blocked children

def children : Nat → List Tree → Bool → Tree → List Status
  | 0, _, _, _ => []
  | n + 1, siblings, held, t =>
    let blocked := waits (n + 1) siblings held t
    t.parts.map (order n t.parts (blocked && !complete (n + 1) siblings t))

theorem status_exact (n : Nat) (siblings : List Tree) (held : Bool) (t : Tree) :
    let r := complete n siblings t
    let blocked := waits n siblings held t
    let noReady := stuck (children n siblings held t)
    let status := order n siblings held t
    (status = .done ↔ r = true) ∧
    (status = .later ↔ r = false ∧ (blocked = true ∨ noReady = true)) ∧
    (status = .next ↔ r = false ∧ blocked = false ∧ noReady = false) := by
  have rule : order n siblings held t =
      choose (complete n siblings t) (waits n siblings held t) (children n siblings held t) := by
    cases n <;> rfl
  simp only [rule, choose]
  cases complete n siblings t <;> cases waits n siblings held t <;>
    cases stuck (children n siblings held t) <;> decide

theorem done_status (n : Nat) (t : Tree) (before after : List Tree) (held : Bool)
    (last : ∀ u ∈ after, u.name ≠ t.name) :
    order n (before ++ t :: after) held t = .done ↔
    supported n t ∧ ∀ step ∈ gives n t, step.reached = true := by
  rw [(status_exact _ _ _ _).1, complete, last_name n t before after last]
  exact done_exact n t

theorem held_child (n : Nat) (siblings : List Tree) (t : Tree) :
    order n siblings true t ≠ .next := by
  intro ready
  have no := ((status_exact _ _ _ _).2.2.mp ready).2.1
  simp [waits] at no

/-- A waiting, unfinished target passes its hold to every direct part.
A completed child keeps its done state, so the entire list need not wait. -/
theorem inherited (n : Nat) (siblings : List Tree) (held : Bool) (t : Tree)
    (blocked : waits n siblings held t = true) (openTarget : complete n siblings t = false) :
    Status.next ∉ children n siblings held t := by
  cases n with
  | zero => simp [children]
  | succ n =>
    simp only [children, blocked, openTarget, Bool.not_false, Bool.and_self]
    intro assigned
    obtain ⟨part, _, ready⟩ := List.mem_map.mp assigned
    exact held_child n t.parts part ready

/-- The native sibling loop keeps one flag for waiting and another
for ready. It propagates waiting exactly when all unfinished children have to wait. -/
theorem native_stuck (states : List Status) :
    stuck states = true ↔ Status.later ∈ states ∧ Status.next ∉ states := by
  rw [stuck_exact]
  constructor
  · rintro ⟨⟨s, member, unfinished⟩, noReady⟩
    cases s with
    | done => contradiction
    | next => contradiction
    | later => exact ⟨member, noReady⟩
  · rintro ⟨waiting, noReady⟩
    exact ⟨⟨.later, waiting, by decide⟩, noReady⟩

/-- Eight-word records each own a distinct nine-word delta row.
The final field stays below decimal comparison scratch. -/
theorem row_fields (i j : Nat) (first second : Fin 9) (live : i < 6061)
    (other : j < 6061) :
    let a := 1940000 + 9 * ((2000010 + i * 8 - 2000010) / 8) + first.val
    let b := 1940000 + 9 * ((2000010 + j * 8 - 2000010) / 8) + second.val
    1940000 ≤ a ∧ a ≤ 1994548 ∧ 1940000 ≤ b ∧ b < 1994550 ∧
    (a = b ↔ i = j ∧ first = second) ∧
    1994557 < 1994560 ∧ 1994560 + 3030 ≤ 2000010 ∧ 2000010 + 8 * j + 7 < 2048500 := by
  simp only [Fin.ext_iff]
  omega

/-- Two path names fit in a signed word. All 6060 possible non-root
ancestors fit between the comparison scratch and declaration index. -/
theorem path_pair (i x y : Nat) (depth : i < 6060) (a : x ≤ 1939996) (b : y ≤ 1939996) :
    let packed := x + 2000000 * y
    1994557 < 1994560 + i / 2 ∧ 1994560 + i / 2 < 2000010 ∧
    packed < 2^63 ∧ packed % 2000000 = x ∧ packed / 2000000 = y := by
  dsimp only
  omega

/-- A decoded Unicode scalar and its exclusive byte end can share
one word without ambiguity, including supplementary code points. -/
theorem decoded_pair (code next : Nat) (scalar : code ≤ 0x10ffff)
    (limit : next ≤ 1939997) :
    let packed := code * 2000000 + next
    packed < 2^63 ∧ packed / 2000000 = code ∧ packed % 2000000 = next := by
  dsimp only
  omega

/- The nested Editor example, and boundary cases for the sum and order rules. -/
private def serve : Step := ⟨"serve", "built", "built", true⟩
private def colours : Step := ⟨"colours", "core", "core", false⟩
private def find : Step := ⟨"find", "built", "built", false⟩
private def quoted : Step := ⟨"find", "built", "\"built\"", false⟩
private def parts : List Tree :=
  [.node "Served" [serve] [] [], .node "Colours" [colours] [] [],
   .node "Answers" [find] ["Editor.Colours"] [.node "Find" [find] [] []]]
private def editor := Tree.node "Shipped" [serve, colours, find] [] parts

example : gaps editor.steps (branches depth editor) = [] := by decide
example : children depth [editor] false editor = [.done, .next, .later] := by decide
example : order depth [editor] false editor = .next := by decide
example : gaps [serve, find] [⟨"A", [colours]⟩] = [find] := by decide
example : surplus [serve, find] [⟨"A", [colours]⟩] = [("A", colours)] := by decide
example : twice [⟨"A", [find, find]⟩] = [] := by decide
example : twice [⟨"A", [find, find]⟩, ⟨"B", [quoted]⟩] = ["find = built"] := by decide
example : done depth (.node "Silent" [] [] []) = false := by decide
example : finished depth "A" [.node "A" [serve] [] [], .node "A" [find] [] []] =
    some false := by decide
example : waits depth [] false (.node "A" [find] ["missing"] []) = false := by decide
example : stuck [.later, .done] = true := by decide
example : stuck [.later, .next, .done] = false := by decide
example : done 0 (.node "Cut" [serve] [] [.node "Child" [find] [] []]) = true := by decide

end Axiom.Native.Deltas
