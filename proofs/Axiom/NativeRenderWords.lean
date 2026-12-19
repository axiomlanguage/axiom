import Axiom.NativeRender

/-!
# One-pass data escaping in a destination

Inputs model decoded bytes of one field and the destination's entries
in render-words.ax, render-fields.ax and parts.ax. Assume faithful decoding,
resolved word tables with valid source spans and a completed check before
building nodes. These proofs do not address syntax, Unicode validity,
destination-specific safety or the assembly implementation.
-/

namespace Axiom.Native.RenderWords

abbrev Bytes := List Int

structure Rule where
  key : Bytes
  value : Bytes

abbrev Table := List Rule

def Applies (input : Bytes) (r : Rule) := 0 < r.key.length ∧ r.key <+: input

def Longest (t : Table) (input : Bytes) (r : Rule) :=
  r ∈ t ∧ Applies input r ∧ ∀ q ∈ t, Applies input q → q.key.length ≤ r.key.length

/-- Empty keys cannot win. Equal-length matches at one position must have
the same key. The model keeps the first in table order on a tie. -/
def best (input : Bytes) : Table → Option Rule
  | [] => none
  | r :: rest =>
    let later := best input rest
    if 0 < r.key.length && r.key.isPrefixOf input then
      if (later.map (·.key.length)).getD 0 ≤ r.key.length then some r else later
    else later

def Correct (t : Table) (input : Bytes) : Option Rule → Prop
  | none => ∀ q ∈ t, ¬ Applies input q
  | some r => Longest t input r

theorem best_correct (t : Table) (input : Bytes) : Correct t input (best input t) := by
  induction t with
  | nil => simp [best, Correct]
  | cons r t ih =>
    rw [best]
    have test : (decide (0 < r.key.length) && r.key.isPrefixOf input) = true ↔
        Applies input r := by
      simp [Applies, List.isPrefixOf_iff_prefix]
    cases found : best input t with
    | none =>
      rw [found] at ih
      simp only [Correct] at ih
      by_cases yes : Applies input r
      · simp only [test, yes, if_true, Option.map_none, Option.getD_none,
          Nat.zero_le, Correct, Longest, List.mem_cons]
        grind
      · simp only [test, yes, if_false, Correct, List.mem_cons]
        grind
    | some q =>
      rw [found] at ih
      simp only [Correct, Longest] at ih
      simp only [Option.map_some, Option.getD_some]
      split
      · split <;> simp only [Correct, Longest, List.mem_cons] <;> grind
      · simp only [Correct, Longest, List.mem_cons]
        grind

theorem no_match (t : Table) (input : Bytes) :
    best input t = none ↔ ∀ r ∈ t, ¬ Applies input r := by
  have h := best_correct t input
  cases eq : best input t with
  | none =>
    rw [eq] at h
    exact iff_of_true rfl h
  | some r =>
    rw [eq] at h
    change Longest t input r at h
    exact iff_of_false (by simp) (fun absent => absent r h.1 h.2.1)

theorem longest {t : Table} {input : Bytes} {r : Rule} (hit : best input t = some r) :
    Longest t input r := by
  have h := best_correct t input
  rw [hit] at h
  exact h

/-- A table with one spelling per key needs no tie policy. -/
theorem unambiguous {t : Table} {input : Bytes} {r : Rule}
    (consistent : ∀ a ∈ t, ∀ b ∈ t, a.key = b.key → a = b)
    (ok : Longest t input r) : best input t = some r := by
  cases eq : best input t with
  | none => exact False.elim (((no_match t _).mp eq) r ok.1 ok.2.1)
  | some q =>
    have other := longest eq
    have len := Nat.le_antisymm (ok.2.2 q other.1 other.2.1) (other.2.2 r ok.1 ok.2.1)
    have heads (a : Rule) (yes : Applies input a) : input.take a.key.length = a.key := by
      obtain ⟨tail, split⟩ := yes.2
      rw [← split, List.take_left]
    have a := heads q other.2.1
    rw [len, heads r ok.2.1] at a
    exact congrArg some (consistent q other.1 r ok.1 a.symm)

/-- Every successful step discards at least one original byte. The suffix
starts immediately after the match, even for an empty replacement. -/
theorem advance {t : Table} {input : Bytes} {r : Rule} (hit : best input t = some r) :
    r.key ++ input.drop r.key.length = input ∧
    (input.drop r.key.length).length < input.length ∧
    0 < r.key.length ∧ r.key.length ≤ input.length := by
  obtain ⟨pos, tail, eq⟩ := (longest hit).2.1
  rw [← eq, List.drop_left, List.length_append]
  exact ⟨rfl, by omega, pos, by omega⟩

def escape (t : Table) (input : Bytes) : Bytes :=
  match input with
  | [] => []
  | b :: bs =>
    match _h : best (b :: bs) t with
    | none => b :: escape t bs
    | some r => r.value ++ escape t ((b :: bs).drop r.key.length)
termination_by input.length
decreasing_by
  · simp
  · exact (advance _h).2.1

theorem fallback {t : Table} {b : Int} {bs : Bytes}
    (miss : ∀ r ∈ t, ¬ Applies (b :: bs) r) :
    escape t (b :: bs) = b :: escape t bs := by
  rw [escape]
  have := (no_match _ _).mpr miss
  split <;> grind

theorem no_table (input : Bytes) : escape [] input = input := by
  induction input with
  | nil => rw [escape]
  | cons b bs ih => rw [fallback (by simp), ih]

/-- Emitting the replacement appends exactly those bytes. No replacement
byte becomes part of the next input, even if it spells a key. -/
theorem replace_once {t : Table} {input : Bytes} {r : Rule}
    (hit : best input t = some r) :
    escape t input = r.value ++ escape t (input.drop r.key.length) := by
  have shorter := (advance hit).2.1
  cases input with
  | nil => simp at shorter
  | cons b bs => rw [escape]; split <;> grind

/-- A specification independent of table order. Each step splits off its
original input segment and its emitted bytes at once. -/
inductive Pass (t : Table) : Bytes → Bytes → Nat → Prop where
  | done : Pass t [] [] 0
  | copy {b bs out n} (miss : ∀ r ∈ t, ¬ Applies (b :: bs) r) (rest : Pass t bs out n) :
      Pass t (b :: bs) (b :: out) (n + 1)
  | emit {r : Rule} {bs out n} (yes : Longest t (r.key ++ bs) r) (rest : Pass t bs out n) :
      Pass t (r.key ++ bs) (r.value ++ out) (n + 1)

theorem one_pass (t : Table) (input : Bytes) :
    ∃ n, Pass t input (escape t input) n ∧ n ≤ input.length := by
  induction input using (measure (fun bs : Bytes => bs.length)).wf.induction with
  | _ input ih =>
    change ∀ bs : Bytes, bs.length < input.length →
      ∃ n, Pass t bs (escape t bs) n ∧ n ≤ bs.length at ih
    cases input with
    | nil => rw [escape]; exact ⟨0, .done, by decide⟩
    | cons b bs =>
      cases hit : best (b :: bs) t with
      | none =>
        have miss := (no_match _ _).mp hit
        obtain ⟨n, steps, bound⟩ := ih bs (by simp)
        rw [fallback miss]
        exact ⟨n + 1, .copy miss steps, by simp [bound]⟩
      | some r =>
        obtain ⟨split, shorter, _⟩ := advance hit
        obtain ⟨n, steps, bound⟩ := ih _ shorter
        have yes := longest hit
        rw [replace_once hit]
        refine ⟨n + 1, ?_, by omega⟩
        have witness := Pass.emit (r := r) (by rw [split]; exact yes) steps
        rw [split] at witness
        exact witness

theorem deterministic {t : Table} {input out : Bytes} {n : Nat}
    (consistent : ∀ a ∈ t, ∀ b ∈ t, a.key = b.key → a = b)
    (valid : Pass t input out n) : escape t input = out := by
  induction valid with
  | done => rw [escape]
  | copy miss _ ih => rw [fallback miss, ih]
  | emit yes _ ih => rw [replace_once (unambiguous consistent yes), List.drop_left, ih]

/- The physical cursor records how many source bytes have been consumed. -/

structure UnitByte where
  value : Int
  pair : Bool

def width (u : UnitByte) := if u.pair then 2 else 1

theorem atom_step (p stop c : Nat) (u : UnitByte) (lo : 1024 ≤ p)
    (read : p + width u ≤ stop) (hi : stop ≤ 1941020) (byte : 1 ≤ c ∧ c ≤ 255) :
    let packed := (p + width u) * 256 + c
    packed < 2^63 ∧ packed / 256 = p + width u ∧ packed % 256 = c ∧
    p < packed / 256 ∧ packed / 256 ≤ stop ∧ (u.pair → p + 1 < stop) := by
  cases eq : u.pair <;> simp [width, eq] at read ⊢ <;> omega

def cursor (p : Nat) : List UnitByte → Nat → Nat
  | [], _ => p
  | _ :: _, 0 => p
  | u :: rest, n + 1 => cursor (p + width u) rest n

theorem cursor_bound (p : Nat) (src : List UnitByte) (n : Nat) (fit : n ≤ src.length) :
    p + n ≤ cursor p src n ∧ cursor p src n ≤ p + 2 * n := by
  induction src generalizing p n with
  | nil => simp [cursor] at *; omega
  | cons u src ih =>
    cases n with
    | zero => simp [cursor]
    | succ n =>
      have := ih (p + width u) n (by simpa using fit)
      rw [cursor]
      cases eq : u.pair <;> simp [width, eq] at this ⊢ <;> omega

/-- Only the original input matters when comparing two physical ends.
The keys may have been written with different numbers of escapes. -/
theorem cursor_order (p : Nat) (src : List UnitByte) (i j : Nat)
    (a : i ≤ src.length) (b : j ≤ src.length) :
    cursor p src i ≤ cursor p src j ↔ i ≤ j := by
  induction src generalizing p i j with
  | nil => simp at a b; simp [a, b]
  | cons u src ih =>
    cases i <;> cases j
    · simp
    · have := (cursor_bound p (u :: src) _ b).1
      rw [cursor]
      omega
    · have := (cursor_bound p (u :: src) _ a).1
      rw [show cursor p (u :: src) 0 = p by rfl]
      omega
    · rw [cursor, cursor, ih _ _ _ (by simpa using a) (by simpa using b)]
      omega

def wordPrefix (p : Nat) : List UnitByte → Bytes → Nat
  | _, [] => p
  | [], _ :: _ => 0
  | u :: src, b :: bs =>
    if u.value = b then wordPrefix (p + width u) src bs else 0

theorem prefix_end (p : Nat) (src : List UnitByte) (key : Bytes) :
    wordPrefix p src key =
      if key.isPrefixOf (src.map UnitByte.value) then cursor p src key.length else 0 := by
  induction src generalizing p key with
  | nil => cases key <;> simp [wordPrefix, cursor, List.isPrefixOf]
  | cons u src ih =>
    cases key with
    | nil => simp [cursor, wordPrefix, List.isPrefixOf]
    | cons b bs =>
      by_cases eq : u.value = b
      · simp [wordPrefix, eq, ih, cursor]
      · simp [wordPrefix, eq, Ne.symm eq, List.isPrefixOf]

theorem physical_best {t : Table} {src : List UnitByte} {r : Rule} (p : Nat)
    (hit : best (src.map UnitByte.value) t = some r) :
    p < wordPrefix p src r.key ∧ wordPrefix p src r.key ≤ cursor p src src.length ∧
    ∀ q ∈ t, wordPrefix p src q.key ≤ wordPrefix p src r.key := by
  obtain ⟨_, ⟨positive, seen⟩, maximum⟩ := longest hit
  have bound : r.key.length ≤ src.length := by simpa using seen.length_le
  rw [prefix_end, if_pos (List.isPrefixOf_iff_prefix.mpr seen)]
  have := (cursor_bound p src _ bound).1
  refine ⟨by omega, (cursor_order p src _ _ bound (Nat.le_refl _)).mpr bound, ?_⟩
  intro q member
  rw [prefix_end]
  split
  · next ok =>
    have yes := List.isPrefixOf_iff_prefix.mp ok
    apply (cursor_order p src _ _ (by simpa using yes.length_le) bound).mpr
    by_cases nonempty : 0 < q.key.length
    · exact maximum q member ⟨nonempty, yes⟩
    · omega
  · exact Nat.zero_le _

theorem physical_miss {t : Table} {src : List UnitByte} (p : Nat)
    (miss : best (src.map UnitByte.value) t = none) :
    ∀ q ∈ t, wordPrefix p src q.key ≤ p := by
  intro q member
  rw [prefix_end]
  split
  · next ok =>
    have notPositive : ¬0 < q.key.length := fun pos =>
      (no_match _ _).mp miss q member ⟨pos, List.isPrefixOf_iff_prefix.mp ok⟩
    rw [show q.key.length = 0 by omega]
    exact (cursor_bound p src 0 (Nat.zero_le _)).2
  · exact Nat.zero_le _

/-- Exact lookup requires the key to reach the end, even if the field
or key is empty. Source positions are positive and zero means mismatch. -/
theorem entire_key (p : Nat) (src : List UnitByte) (key : Bytes) (positive : 0 < p) :
    wordPrefix p src key = cursor p src src.length ↔ key = src.map UnitByte.value := by
  rw [prefix_end]
  constructor
  · split
    · next yes =>
      intro eq
      have head := List.isPrefixOf_iff_prefix.mp yes
      have len : key.length ≤ src.length := by simpa using head.length_le
      have all := (cursor_order p src _ _ (Nat.le_refl _) len).mp (Nat.le_of_eq eq.symm)
      exact head.eq_of_length (by simp; omega)
    · intro eq
      have := (cursor_bound p src _ (Nat.le_refl _)).1
      omega
  · rintro rfl
    simp

/- Substitution takes place once per data field, before the output loop. -/

def substitute (t : Table) (data : Bytes) : Option Bytes → Bytes
  | some word => word
  | none => escape t data

theorem trusted (t : Table) (data word : Bytes) :
    substitute t data (some word) = word ∧ substitute t data none = escape t data :=
  ⟨rfl, rfl⟩

theorem group_keys (field a b : Int) (raw : 301 ≤ field)
    (left : 345 ≤ a) (right : 345 ≤ b) :
    field ≠ 0 ∧ -a ≠ 0 ∧ -b ≠ 0 ∧ field ≠ -a ∧ field ≠ -b ∧ (-a = -b ↔ a = b) := by omega

abbrev Words := Int → Bytes → Option Bytes

/-- A finite member without a mapping uses its original trusted label.
Text without a field mapping passes through the destination's escape table. -/
def fieldValue (t : Table) (words : Words) (field kind : Int) (data : Bytes) : Bytes :=
  let specific := words field data
  if kind = 336 then substitute t data specific
  else specific.getD ((words (-kind) data).getD data)

theorem field_priority (t : Table) (words : Words) (field kind : Int) (data word : Bytes)
    (found : words field data = some word) :
    fieldValue t words field kind data = word := by
  simp [fieldValue, found, substitute]

theorem field_fallback (t : Table) (words : Words) (field kind : Int) (data : Bytes)
    (miss : words field data = none) (finite : 345 ≤ kind) :
    fieldValue t words field 336 data = escape t data ∧
    fieldValue t words field kind data = (words (-kind) data).getD data := by
  simp [fieldValue, miss, substitute, show kind ≠ 336 by omega]

def Legal (xs : Bytes) := ∀ x ∈ xs, 1 ≤ x ∧ x ≤ 255

theorem legal_output {t : Table} {input : Bytes} (source : Legal input)
    (safe : ∀ r ∈ t, Legal r.value) : Legal (escape t input) := by
  obtain ⟨_, steps, _⟩ := one_pass t input
  suffices ∀ a b n, Pass t a b n → Legal a → Legal b from this _ _ _ steps source
  intro a b n path
  induction path with
  | done => exact fun h => h
  | copy _ _ ih =>
    simp only [Legal, List.forall_mem_cons] at *
    exact fun h => ⟨h.1, ih h.2⟩
  | emit yes _ ih =>
    simp only [Legal, List.forall_mem_append] at *
    exact fun h => ⟨safe _ yes.1, ih h.2⟩

/-- The final LF still needs one slot. This uses the actual readback of the
output buffer in NativeRender for an expansion consisting of this field. -/
theorem publish_field (m : Memory) (t : Table) (input : Bytes) (word : Option Bytes)
    (data : Legal input) (safe : ∀ r ∈ t, Legal r.value)
    (mapped : ∀ w, word = some w → Legal w) (out : Bytes) :
    let result := substitute t input word
    Render.publish m result true = some out ↔
      result.length < 540000 ∧ out = result ++ [10] := by
  have good : Legal (substitute t input word) := by
    cases word with
    | none => exact legal_output data safe
    | some w => exact mapped w rfl
  dsimp only
  rw [Render.transaction]
  exact ⟨fun h => ⟨h.2.1, h.2.2.2⟩, fun h => ⟨rfl, h.1, good, h.2⟩⟩

/- partNode reserves five slots below the suffix of decoded data. The
floor on the source subtraction is expressed as an addition, so an
oversized byte count cannot wrap around. See NativeComponentRows.
A nonzero previous sibling is assumed to have already been allocated. -/

def partNode (m : Memory) (previous : Nat) : Option (Nat × Memory) :=
  let row := (m 77).toNat
  if 940000 ≤ row ∧ row + 5 + (m 208).toNat ≤ 1552000 then
    let advanced := written m 77 (BitVec.ofNat 64 (row + 5))
    let fresh := written (written advanced (row + 3) 0#64) (row + 4) 0#64
    some (row, if previous = 0 then fresh
      else written fresh (previous + 3) (BitVec.ofNat 64 row))
  else none

/-- Maximum count when no decoded bytes have been stored. -/
theorem node_capacity (count : Nat) :
    940000 + 5 * count ≤ 1551995 ↔ count < 122400 := by omega

theorem node_gap {m next : Memory} {previous row : Nat}
    (ok : partNode m previous = some (row, next)) :
    row + 5 + (m 208).toNat ≤ 1552000 := by
  unfold partNode at ok
  dsimp only at ok
  split at ok
  · have eq := congrArg Prod.fst (Option.some.inj ok)
    dsimp only at eq
    omega
  · contradiction

theorem node_bounds {m next : Memory} {previous row : Nat}
    (ok : partNode m previous = some (row, next)) :
    row = (m 77).toNat ∧ 940000 ≤ row ∧ row + 5 ≤ 1552000 ∧
    ∀ offset : Fin 5, 940000 ≤ row + offset.val ∧ row + offset.val < 1552000 := by
  unfold partNode at ok
  dsimp only at ok
  split at ok
  · have eq := congrArg Prod.fst (Option.some.inj ok)
    dsimp only at eq
    refine ⟨eq.symm, by omega, by omega, ?_⟩
    intro i
    omega
  · contradiction

theorem node_init {m next : Memory} {previous row : Nat}
    (ok : partNode m previous = some (row, next))
    (prev : previous = 0 ∨ (940000 ≤ previous ∧ previous + 5 ≤ row)) :
    (next 77).toNat = row + 5 ∧ next (row + 3) = 0#64 ∧ next (row + 4) = 0#64 ∧
    (previous ≠ 0 → (next (previous + 3)).toNat = row) ∧
    ∀ k, k ≠ 77 → k ≠ row + 3 → k ≠ row + 4 →
      (previous = 0 ∨ k ≠ previous + 3) → next k = m k := by
  obtain ⟨eq, lo, hi, _⟩ := node_bounds ok
  have gap := node_gap ok
  unfold partNode at ok
  dsimp only at ok
  rw [← eq, if_pos (by omega), Option.some.injEq, Prod.mk.injEq] at ok
  rw [← ok.2]
  split
  · next zero =>
    simp [written, zero, show 77 ≠ row + 4 by omega, show 77 ≠ row + 3 by omega]
    grind
  · next nz =>
    simp [written, nz, show 77 ≠ row + 4 by omega, show 77 ≠ row + 3 by omega,
      show 77 ≠ previous + 3 by omega, show row ≠ previous by omega,
      show row + 4 ≠ previous + 3 by omega]
    grind

theorem node_frame {m next : Memory} {previous row : Nat}
    (ok : partNode m previous = some (row, next))
    (prev : previous = 0 ∨ (940000 ≤ previous ∧ previous + 5 ≤ row))
    (k : Nat) (other : k ≠ 77 ∧ (k < 940000 ∨ 1552000 ≤ k)) : next k = m k := by
  have := node_bounds ok
  exact (node_init ok prev).2.2.2.2 k (by omega) (by omega) (by omega) (by omega)

/-- Even an overflow during substitution cannot change the tree or its cursor. -/
theorem output_frame (m : Memory) (xs : Bytes) (k : Nat)
    (tree : k = 77 ∨ (940000 ≤ k ∧ k < 1552000)) :
    (Render.feed (Render.initial m) xs).1.mem k = m k := by
  have ne : k ≠ 75 := by omega
  rw [(Render.feed_frame _ xs (Render.initial_sound m)).2.2 k ne
    (by simp only [Render.initial]; omega)]
  simp [Render.initial, written, ne]

namespace Label

-- The caller has resolved each reference. A scalar read may append its
-- bytes directly (numbers, flags or live markers) or return a borrowed
-- span. In the latter case the caller appends the span.
structure Part where
  data : Bytes
  direct : Bool

def step (before : Bytes) (p : Part) : Bytes :=
  let after := if p.direct then before ++ p.data else before
  if before.length = after.length then after ++ p.data else after

theorem once (before : Bytes) (p : Part) :
    step before p = before ++ p.data := by
  rcases p with ⟨xs, flag⟩
  cases flag <;> cases xs <;> simp [step]

theorem ordered (parts : List Part) (before : Bytes) :
    parts.foldl step before = before ++ parts.flatMap Part.data := by
  induction parts generalizing before with
  | nil => simp
  | cons p ps ih => simp [ih, once, List.append_assoc]

-- The highest next node cell and the lowest next data cell are
-- independent of how allocation is interleaved.
theorem gap (nodes bytes : Nat) :
    940000 + 5 * nodes ≤ 1551999 - bytes ∧ bytes ≤ 1551999 ↔
    5 * nodes + bytes < 612000 := by omega

theorem output (m : Memory) (t : Table) (parts : List Part) (out : Bytes)
    (good : ∀ p ∈ parts, Legal p.data) (safe : ∀ r ∈ t, Legal r.value) :
    let result := substitute t (parts.flatMap Part.data) none
    Render.publish m (substitute t (parts.foldl step []) none) true = some out ↔
      result.length < 540000 ∧ out = result ++ [10] := by
  have legal : Legal (parts.flatMap Part.data) := by
    intro x hx
    obtain ⟨p, hp, hx⟩ := List.mem_flatMap.mp hx
    exact good p hp x hx
  rw [ordered, List.nil_append]
  exact publish_field m t _ none legal safe (by simp) out

end Label

end Axiom.Native.RenderWords
