/-!
# From nondeterministic paths to deterministic text checks

A state carries raw destinations before epsilon closure, plus a flag
for the first boundary of the entire input. Transitions consume one
Unicode scalar. A closure implementation must retain its input, include
every enabled epsilon successor and introduce only reachable states.
These obligations allow epsilon cycles.

This model starts with the compiled graph. It assumes correct character
tests and successful construction of the reachable table. It does not
prove pattern parsing, compilation to that graph, UTF-8 decoding, machine
code emission or that all graphs fit the table.
-/

namespace Axiom.Native.Dfa

/-- Input is assumed to consist of Unicode scalars. An interval
representative may also be the cut just after U+D7FF. -/
abbrev CodePoint := Fin 1114112
abbrev State := Fin 256
abbrev States := State → Bool

structure Nfa where
  entry : State
  final : States
  epsilon : Bool → Bool → State → State → Bool
  consumes : State → CodePoint → State → Bool

/-- Zero or more epsilon edges at a single boundary. The flags are
fixed for the entire chain, including when both hold on empty input. -/
inductive Reach (n : Nfa) (first last : Bool) (p : State) : State → Prop where
  | stay : Reach n first last p p
  | step {q r : State} (prior : Reach n first last p q)
      (edge : n.epsilon first last q r = true) : Reach n first last p r

structure Closure (n : Nfa) where
  close : Bool → Bool → States → States
  keeps : ∀ first last (raw : States) p, raw p = true → close first last raw p = true
  closed : ∀ first last raw p q, close first last raw p = true →
    n.epsilon first last p q = true → close first last raw q = true
  sound : ∀ first last raw q, close first last raw q = true →
    ∃ p, raw p = true ∧ Reach n first last p q

variable {n : Nfa} (k : Closure n)

theorem closure_exact (first last : Bool) (raw : States) (q : State) :
    k.close first last raw q = true ↔ ∃ p, raw p = true ∧ Reach n first last p q := by
  refine ⟨k.sound _ _ _ _, ?_⟩
  rintro ⟨p, member, path⟩
  induction path with
  | stay => exact k.keeps _ _ _ _ member
  | step _ edge ih => exact k.closed _ _ _ _ _ ih edge

structure Row where
  raw : States
  atStart : Bool

def initial (n : Nfa) : Row := ⟨fun p => p == n.entry, true⟩

/-- Search inserts the start state before closing at each boundary.
It never resets the start-of-input flag. -/
def seeds (n : Nfa) (search : Bool) (row : Row) : States :=
  fun p => row.raw p || (search && p == n.entry)

def active (k : Closure n) (search : Bool) (row : Row) (last : Bool) :=
  k.close row.atStart last (seeds n search row)

def hit (k : Closure n) (search : Bool) (row : Row) (last : Bool) :=
  (List.finRange 256).any fun q => active k search row last q && n.final q

def advance (k : Closure n) (search : Bool) (row : Row) (c : CodePoint) : Row :=
  ⟨fun r => (List.finRange 256).any fun q =>
    active k search row false q && n.consumes q c r, false⟩

theorem hit_exact (search : Bool) (row : Row) (last : Bool) :
    hit k search row last = true ↔
      ∃ p q, seeds n search row p = true ∧
        Reach n row.atStart last p q ∧ n.final q = true := by
  simp only [hit, List.any_eq_true, Bool.and_eq_true, active, closure_exact]
  constructor
  · rintro ⟨q, _, ⟨p, seed, path⟩, final⟩
    exact ⟨p, q, seed, path, final⟩
  · rintro ⟨p, q, seed, path, final⟩
    exact ⟨q, by simp, ⟨p, seed, path⟩, final⟩

theorem advance_exact (search : Bool) (row : Row) (c : CodePoint) (r : State) :
    (advance k search row c).raw r = true ↔
      ∃ p q, seeds n search row p = true ∧
        Reach n row.atStart false p q ∧ n.consumes q c r = true := by
  simp only [advance, List.any_eq_true, Bool.and_eq_true, active, closure_exact]
  constructor
  · rintro ⟨q, _, ⟨p, seed, path⟩, edge⟩
    exact ⟨p, q, seed, path, edge⟩
  · rintro ⟨p, q, seed, path, edge⟩
    exact ⟨q, by simp, ⟨p, seed, path⟩, edge⟩

/-- Before a scalar the end flag is false. Only search may return
success here. Finalization always uses the end flag, even on []. -/
def run (k : Closure n) (search : Bool) : Row → List CodePoint → Bool
  | row, [] => hit k search row true
  | row, c :: rest =>
    (search && hit k search row false) || run k search (advance k search row c) rest

/-- A path in the original graph. The final epsilon chain uses the
actual end flag at the end of the selected substring. -/
def accepts (n : Nfa) (last : Bool) : Bool → State → List CodePoint → Prop
  | first, p, [] => ∃ q, Reach n first last p q ∧ n.final q = true
  | first, p, c :: rest =>
    ∃ q r, Reach n first false p q ∧ n.consumes q c r = true ∧ accepts n last false r rest

/-- A match may continue from a raw state already present. Only search
can skip input before starting again or leave a trailing suffix. -/
def witness (n : Nfa) (search : Bool) (row : Row) (text : List CodePoint) : Prop :=
  ∃ (before part after : List CodePoint) (p : State), text = before ++ (part ++ after) ∧
    ((before = [] ∧ row.raw p = true) ∨ (search = true ∧ p = n.entry)) ∧
    (search = true ∨ after = []) ∧
    accepts n after.isEmpty (before.isEmpty && row.atStart) p part

private theorem now (search : Bool) (row : Row) (p : State) :
    seeds n search row p = true ↔ row.raw p = true ∨ (search = true ∧ p = n.entry) := by
  simp [seeds]

private theorem terminal (search : Bool) (row : Row) :
    hit k search row true = true ↔ witness n search row [] := by
  rw [hit_exact]
  constructor
  · rintro ⟨p, q, seed, path, final⟩
    refine ⟨[], [], [], p, rfl, ?_, Or.inr rfl, ?_⟩
    · simpa using (now _ _ _).mp seed
    · exact ⟨q, path, final⟩
  · rintro ⟨before, part, after, p, eq, seed, _, path⟩
    have size := congrArg List.length eq
    simp only [List.length_nil, List.length_append] at size
    have a : before = [] := List.length_eq_zero_iff.mp (by omega)
    have b : part = [] := List.length_eq_zero_iff.mp (by omega)
    have c : after = [] := List.length_eq_zero_iff.mp (by omega)
    subst before part after
    rw [accepts] at path
    obtain ⟨q, route, final⟩ := path
    exact ⟨p, q, (now _ _ _).mpr (by simpa using seed), route, final⟩

private theorem one_step (search : Bool) (row : Row) (c : CodePoint) (rest : List CodePoint) :
    ((search = true ∧ hit k search row false = true) ∨
      witness n search (advance k search row c) rest) ↔
    witness n search row (c :: rest) := by
  rw [hit_exact]
  constructor
  · rintro (⟨enabled, p, q, seed, path, final⟩ |
      ⟨before, part, after, r, eq, origin, last, path⟩)
    · refine ⟨[], [], c :: rest, p, rfl, ?_, Or.inl enabled, ?_⟩
      · simpa using (now _ _ _).mp seed
      · exact ⟨q, path, final⟩
    · rcases origin with ⟨rfl, moved⟩ | fresh
      · obtain ⟨p, q, seed, route, edge⟩ := (advance_exact k _ _ _ _).mp moved
        refine ⟨[], c :: part, after, p, ?_, ?_, last, ?_⟩
        · simp [eq]
        · simpa using (now _ _ _).mp seed
        · exact ⟨q, r, route, edge, path⟩
      · refine ⟨c :: before, part, after, r, ?_, Or.inr fresh, last, ?_⟩
        · simp [eq]
        · simpa [advance] using path
  · rintro ⟨before, part, after, p, eq, origin, last, path⟩
    cases before with
    | cons x xs =>
      have fresh : search = true ∧ p = n.entry := by simpa using origin
      refine Or.inr ⟨xs, part, after, p, (List.cons.inj eq).2, Or.inr fresh, last, ?_⟩
      simpa [advance] using path
    | nil =>
      have seed := (now (n := n) search row p).mpr (by simpa using origin)
      cases part with
      | nil =>
        change c :: rest = after at eq
        subst after
        rw [accepts] at path
        obtain ⟨q, route, final⟩ := path
        exact Or.inl ⟨by simpa using last, p, q, seed, route, final⟩
      | cons x xs =>
        change c :: rest = x :: (xs ++ after) at eq
        obtain ⟨rfl, tail⟩ := List.cons.inj eq
        rw [accepts] at path
        obtain ⟨q, r, route, edge, later⟩ := path
        have moved := (advance_exact k search row _ r).mpr ⟨p, q, seed, route, edge⟩
        exact Or.inr ⟨[], xs, after, r, tail, Or.inl ⟨rfl, moved⟩, last, later⟩

theorem traversal (search : Bool) (row : Row) (text : List CodePoint) :
    run k search row text = true ↔ witness n search row text := by
  induction text generalizing row with
  | nil => exact terminal k search row
  | cons c rest ih =>
    rw [run, Bool.or_eq_true, Bool.and_eq_true, ih, one_step]

theorem full (text : List CodePoint) :
    run k false (initial n) text = true ↔ accepts n true true n.entry text := by
  rw [traversal]
  simp [witness, initial]
  constructor
  · rintro ⟨_, part, _, eq, _, ⟨rfl, rfl⟩, rfl, path⟩
    simpa [eq] using path
  · intro path
    exact ⟨[], text, [], by simp, n.entry, ⟨rfl, rfl⟩, rfl, path⟩

theorem find (text : List CodePoint) :
    run k true (initial n) text = true ↔
      ∃ before part after : List CodePoint, text = before ++ (part ++ after) ∧
        accepts n after.isEmpty before.isEmpty n.entry part := by
  rw [traversal]
  constructor
  · rintro ⟨before, part, after, p, eq, origin, _, path⟩
    have entry : p = n.entry := by
      rcases origin with ⟨_, h⟩ | ⟨_, h⟩
      · exact beq_iff_eq.mp h
      · exact h
    subst p
    exact ⟨before, part, after, eq, by simpa [initial] using path⟩
  · rintro ⟨before, part, after, eq, path⟩
    exact ⟨before, part, after, n.entry, eq, Or.inr ⟨rfl, rfl⟩, Or.inl rfl,
      by simpa [initial] using path⟩

theorem empty_input (search : Bool) :
    run k search (initial n) [] = true ↔
      ∃ q, Reach n true true n.entry q ∧ n.final q = true := by
  cases search
  · exact full k []
  · rw [find]
    simp
    constructor
    · rintro ⟨_, _, _, ⟨rfl, rfl, rfl⟩, path⟩
      exact path
    · intro path
      exact ⟨[], [], [], ⟨rfl, rfl, rfl⟩, path⟩

/-- A transition fragment can be represented by any scalar with the
same character-test results. No start or end test depends on that choice. -/
def equivalent (n : Nfa) (c d : CodePoint) : Prop :=
  ∀ q r, n.consumes q c r = n.consumes q d r

theorem same_row {c d : CodePoint} (agree : equivalent n c d) (search : Bool) (row : Row) :
    advance k search row c = advance k search row d := by
  unfold equivalent at agree
  simp only [advance, agree]

theorem same_fragment {c d : CodePoint} (agree : equivalent n c d) (search : Bool)
    (row : Row) (before after : List CodePoint) :
    run k search row (before ++ c :: after) = run k search row (before ++ d :: after) := by
  induction before generalizing row with
  | nil => rw [List.nil_append, List.nil_append, run, run, same_row k agree]
  | cons x xs ih => rw [List.cons_append, List.cons_append, run, run, ih]

/-- `stateKey` inserts the entry before interning each search row.
The initial row already contains it. `stateClose` then needs only the
stored bits and flags. -/
def keyed (n : Nfa) (search : Bool) (row : Row) : Row :=
  ⟨seeds n search row, row.atStart⟩

def generated (k : Closure n) (search : Bool) : Row → List CodePoint → Bool
  | row, [] => hit k false row true
  | row, c :: rest =>
    (search && hit k false row false) ||
      generated k search (keyed n search (advance k false row c)) rest

private theorem carry (search : Bool) (row : Row) (last : Bool) :
    active k false (keyed n search row) last = active k search row last := by
  have same : seeds n false (keyed n search row) = seeds n search row := by
    funext p
    simp [seeds, keyed]
  exact congrArg (k.close row.atStart last) same

theorem interned (search : Bool) (row : Row) (text : List CodePoint) :
    generated k search (keyed n search row) text = run k search row text := by
  induction text generalizing row with
  | nil => simp only [generated, run, hit, carry]
  | cons c rest ih =>
    have next : advance k false (keyed n search row) c = advance k search row c := by
      simp only [advance, carry]
    rw [generated, run, next, ih]
    simp only [hit, carry]

theorem generated_exact (search : Bool) (text : List CodePoint) :
    generated k search (initial n) text = true ↔ witness n search (initial n) text := by
  have seed : seeds n search (initial n) = (initial n).raw := by
    funext p
    cases search <;> simp [seeds, initial]
  have eq := interned k search (initial n) text
  rw [keyed, seed] at eq
  rw [← traversal k search (initial n) text]
  exact iff_of_eq (congrArg (fun b => b = true) eq)

/-- `patternInterval` adds cuts at both endpoints of the half-open
range [a, b + 1). Neither cut can lie strictly between neighboring
fragment boundaries. The fragment start then represents every member. -/
theorem interval_constant (lo hi a b c : Nat)
    (inside : lo ≤ c ∧ c < hi) (left : a ≤ lo ∨ hi ≤ a)
    (right : b + 1 ≤ lo ∨ hi ≤ b + 1) :
    (a ≤ lo ∧ lo ≤ b) ↔ (a ≤ c ∧ c ≤ b) := by omega

theorem generated_fragment {c d : CodePoint} (agree : equivalent n c d) (search : Bool)
    (before after : List CodePoint) :
    generated k search (initial n) (before ++ c :: after) =
      generated k search (initial n) (before ++ d :: after) := by
  apply Bool.eq_iff_iff.mpr
  rw [generated_exact, generated_exact, ← traversal k, ← traversal k,
    same_fragment k agree]

/-! ## Packed state keys in pattern-states.ax -/

def pack (bits : Nat → Bool) : Nat → Nat
  | 0 => 0
  | i + 1 => pack bits i + (if bits i then 2^i else 0)

theorem pack_bound (bits : Nat → Bool) (len : Nat) : pack bits len < 2^len := by
  induction len with
  | zero => exact Nat.zero_lt_succ _
  | succ i ih => rw [pack, Nat.pow_succ]; split <;> omega

theorem test_bit (bits : Nat → Bool) (len i : Nat) (inside : i < len) :
    pack bits len / 2^i % 2 = if bits i then 1 else 0 := by
  induction len with
  | zero => omega
  | succ k ih =>
    rw [pack]
    by_cases last : i = k
    · subst i
      have small := pack_bound bits k
      cases h : bits k
      · simp [Nat.div_eq_of_lt small]
      · simp only [↓reduceIte]
        rw [Nat.add_div_right _ (Nat.pow_pos (by decide)), Nat.div_eq_of_lt small]
    · have old := ih (by omega)
      split
      · have factor : (2:Nat)^k = (2^(k-i-1) * 2) * 2^i := by
          rw [← Nat.pow_succ, ← Nat.pow_add, show k - i - 1 + 1 + i = k by omega]
        rw [factor, Nat.add_mul_div_right _ _ (Nat.pow_pos (by decide)),
          Nat.add_mul_mod_self_right, old]
      · rw [Nat.add_zero, old]

private theorem pack_agree {bits other : Nat → Bool} {len : Nat}
    (agree : ∀ j, j < len → bits j = other j) : pack bits len = pack other len := by
  induction len with
  | zero => rfl
  | succ len ih =>
    rw [pack, pack, agree len (by omega), ih (fun j h => agree j (by omega))]

private theorem raised {bits other : Nat → Bool} {len i : Nat}
    (inside : i < len) (old : bits i = false) (set : other i = true)
    (same : ∀ j, j < len → j ≠ i → other j = bits j) :
    pack other len = pack bits len + 2^i := by
  induction len with
  | zero => omega
  | succ k ih =>
    rw [pack, pack]
    by_cases top : i = k
    · subst i
      rw [pack_agree (bits := other) (other := bits) (len := k)
        (fun j h => same j (by omega) (by omega)), old, set]
      simp
    · rw [ih (by omega) (fun j h => same j (by omega)), same k (by omega) (by omega)]
      omega

def lanes (raw : States) (word i : Nat) : Bool :=
  if valid : word * 60 + i < 256 then raw ⟨word * 60 + i, valid⟩ else false

def chunk (raw : States) (word : Nat) := pack (lanes raw word) 60

private theorem lane (raw : States) (s : State) :
    lanes raw (s.val / 60) (s.val % 60) = raw s := by
  rw [lanes, dif_pos (by omega)]
  exact congrArg raw (Fin.ext (by simp only; omega))

theorem bit_address (s : State) :
    189050 ≤ 189050 + s.val / 60 ∧ 189050 + s.val / 60 < 189055 ∧
    s.val % 60 < 60 ∧ s.val / 60 * 60 + s.val % 60 = s.val ∧
    0 < (2:Nat)^(s.val % 60) ∧ 2^(s.val % 60) < (2:Nat)^60 := by
  have lt : s.val % 60 < 60 := by omega
  have large := Nat.pow_le_pow_right (by decide : 0 < 2) (show s.val % 60 + 1 ≤ 60 by omega)
  rw [Nat.pow_succ] at large
  have pos : 0 < (2:Nat)^(s.val % 60) := Nat.pow_pos (by decide)
  omega

theorem readback (raw : States) (s : State) :
    chunk raw (s.val / 60) / 2^(s.val % 60) % 2 = if raw s then 1 else 0 := by
  rw [chunk, test_bit _ _ _ (by omega), lane]

/-- `stateBit` adds the mask only for a previously clear bit.
Consequently an insertion is idempotent and every key word fits in
a nonnegative signed machine word. -/
def inserted (raw : States) (s : State) : States := fun q => if q = s then true else raw q

theorem state_bit (raw : States) (s : State) (word : Nat) :
    let value := chunk raw word
    let mask := 2^(s.val % 60)
    let result := if word = s.val / 60 ∧ value / mask % 2 = 0 then value + mask else value
    result = chunk (inserted raw s) word ∧ result < 2^60 ∧ result < 2^63 := by
  intro value mask result
  have bound : chunk (inserted raw s) word < 2^60 := pack_bound _ _
  suffices eq : result = chunk (inserted raw s) word from ⟨eq, by omega, by omega⟩
  have stable : ∀ j, j < 60 → word * 60 + j ≠ s.val →
      lanes (inserted raw s) word j = lanes raw word j := by
    intro j _ different
    unfold lanes
    split
    · next h =>
      have ne : (⟨word * 60 + j, h⟩ : State) ≠ s :=
        fun eq => different (congrArg Fin.val eq)
      exact if_neg ne
    · rfl
  unfold result value mask
  by_cases target : word = s.val / 60
  · subst word
    rw [readback]
    cases old : raw s with
    | false =>
      rw [if_pos ⟨rfl, rfl⟩]
      exact (raised (bits := lanes raw (s.val / 60))
        (other := lanes (inserted raw s) (s.val / 60)) (len := 60) (i := s.val % 60)
        (by omega) (by rw [lane, old]) (by rw [lane]; simp [inserted])
        (fun j h ne => stable j h (by omega))).symm
    | true =>
      have eq : inserted raw s = raw := by
        funext q
        by_cases h : q = s <;> simp [inserted, h, old]
      simp [eq]
  · rw [if_neg (fun h => target h.1)]
    exact (pack_agree (fun j h => stable j h (by omega))).symm

def key (row : Row) : (Fin 5 → Nat) × Bool :=
  (fun w => chunk row.raw w.val, row.atStart)

/-- Exact six-field comparison. The code label and scratch field
cannot split equivalent rows or conflate different start flags. -/
theorem key_exact (x y : Row) : key x = key y ↔ x = y := by
  constructor
  · intro eq
    have flag : x.atStart = y.atStart := congrArg Prod.snd eq
    have raw : x.raw = y.raw := by
      funext s
      have same : chunk x.raw (s.val / 60) = chunk y.raw (s.val / 60) :=
        congrArg (fun pair => pair.1 ⟨s.val / 60, by omega⟩) eq
      have bit := readback x.raw s
      rw [same, readback] at bit
      cases a : x.raw s <;> cases b : y.raw s <;> simp_all
    cases x; cases y
    simp_all
  · intro eq; rw [eq]

theorem layout (s : State) (index : Fin 512) (field : Fin 8) :
    let node := 192000 + 4 * s.val
    let row := 195000 + 8 * index.val
    189023 < 189024 ∧ 189055 < 189100 ∧ 189100 + 512 ≤ 189700 ∧
    189700 + 300 * 6 ≤ 191500 ∧ 191500 + 300 ≤ 192000 ∧
    192000 ≤ node ∧ node + 3 < 193024 ∧
    193024 + s.val < 193280 ∧ 193280 + s.val < 193536 ∧
    193536 ≤ 193600 ∧ 193600 + 1200 ≤ row ∧
    195000 ≤ row + field.val ∧ row + field.val < 199096 ∧ 199096 ≤ 200000 ∧
    (row + field.val - 195000) / 8 = index.val ∧
    (row + field.val - 195000) % 8 = field.val := by
  dsimp
  omega

end Axiom.Native.Dfa
