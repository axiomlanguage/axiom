import Axiom.NativeInlineUnions

/-!
# Selecting a repeated spelling by its expected finite set

After lexical and project lookup, the visible member heads a family
for one spelling in one scope and unit. Position +4 links members of
the same set. Position +5 links distinct sets using this spelling.
The model represents the latter chain in traversal order.

Assumptions: identifiers and owners are resolved correctly, member and
set signatures are well formed, and every use starts at the visible
head. Parser behavior and conversion of other expressions are outside
the model. Selection is about literal labels, not runtime casts.
-/

namespace Axiom.Native.ExpectedLabels

structure Key where
  raw : Nat
  unit : Nat
  scope : Nat
  deriving DecidableEq

structure Member where
  id : Nat
  domain : Nat
  ordinal : Nat
  previous : Nat
  deriving DecidableEq

/-- Offset +4 remains part of the set's own membership list. -/
def fields (k : Key) (m : Member) : List Int :=
  [-4, m.domain, m.ordinal, k.raw, m.previous]

def link (xs : List Member) (index : Nat) :=
  ((xs[index + 1]?).map Member.id).getD 0

theorem layout (m : Member) (k : Key) (valid : 301 ≤ m.id ∧ m.id < 8192) :
    let base := 250000 + 12 * m.id
    (fields k m).length = 5 ∧ (fields k m)[4]? = some (m.previous : Int) ∧
    250000 ≤ base ∧ base + 4 < base + 5 ∧ base + 5 < base + 11 ∧
    base + 11 < 348304 ∧ (∀ j, m.id < j → base + 11 < 250000 + 12*j) := by
  dsimp only
  refine ⟨rfl, rfl, by omega, by omega, by omega, by omega, ?_⟩
  intro j later; omega

/-- Appending a new spelling candidate modifies only the old tail's
+5 link. In particular the +4 links, ordinals and owners are unchanged. -/
theorem append_links (xs : List Member) (m : Member) (i : Nat) (old : i < xs.length) :
    (xs ++ [m])[i]? = xs[i]? ∧
    link (xs ++ [m]) i = (if i + 1 = xs.length then m.id else link xs i) ∧
    (xs ++ [m])[xs.length]? = some m ∧ link (xs ++ [m]) xs.length = 0 := by
  refine ⟨List.getElem?_append_left old, ?_, by simp, ?_⟩
  · by_cases tail : i + 1 = xs.length
    · simp [link, tail]
    · rw [if_neg tail, link, link, List.getElem?_append_left (by omega)]
  · rw [link, List.getElem?_eq_none (by simp)]; rfl

def Fitting (high : Nat) (m : Member) : Prop :=
  301 ≤ m.id ∧ m.id ≤ high ∧ 344 < m.domain ∧ m.domain ≤ high ∧
  m.ordinal < 62 ∧ m.previous ≤ high

structure Valid (high : Nat) (xs : List Member) : Prop where
  counter : 363 ≤ high ∧ high < 8192
  fields : ∀ x ∈ xs, Fitting high x
  increasing : xs.Pairwise (fun a b => a.id < b.id)
  domains : (xs.map Member.domain).Nodup

variable {high : Nat} {xs ys : List Member} {m : Member}

theorem tail_valid {x : Member} (good : Valid high (x :: xs)) :
    Valid high xs ∧ ∀ y ∈ xs, x.domain ≠ y.domain := by
  have members := List.nodup_cons.mp (show (x.domain :: xs.map Member.domain).Nodup from good.domains)
  refine ⟨⟨good.counter, fun y h => good.fields y (by simp [h]),
      (List.pairwise_cons.mp good.increasing).2, members.2⟩, ?_⟩
  intro y inside same
  exact members.1 (List.mem_map.mpr ⟨y, inside, same.symm⟩)

theorem bound (good : Valid high xs) (first : Nat) (within : first ≤ high)
    (lo : ∀ x ∈ xs, first < x.id) : xs.length + first ≤ high := by
  induction xs generalizing first with
  | nil => simp; omega
  | cons x rest ih =>
    have next := ih (tail_valid good).1 x.id (good.fields _ (by simp)).2.1
      (List.pairwise_cons.mp good.increasing).1
    have start := lo x (by simp)
    rw [List.length_cons]
    omega

def scan (domain : Nat) : List Member → Option Member
  | [] => none
  | x :: rest => if x.domain = domain then some x else scan domain rest

theorem selected (good : Valid high xs) (domain : Nat) (x : Member) :
    scan domain xs = some x ↔ x ∈ xs ∧ x.domain = domain := by
  induction xs with
  | nil => simp [scan]
  | cons y rest ih =>
    obtain ⟨safe, different⟩ := tail_valid good
    by_cases matchOwner : y.domain = domain
    · rw [scan, if_pos matchOwner]
      constructor
      · intro h
        obtain rfl := Option.some.inj h
        exact ⟨by simp, matchOwner⟩
      · rintro ⟨member, own⟩
        rcases List.mem_cons.mp member with rfl | later
        · rfl
        · exact False.elim (different _ later (matchOwner.trans own.symm))
    · rw [scan, if_neg matchOwner, ih safe]
      simp only [List.mem_cons]
      constructor
      · exact fun h => ⟨Or.inr h.1, h.2⟩
      · rintro ⟨rfl | later, own⟩
        · contradiction
        · exact ⟨later, own⟩

theorem unrelated (good : Valid high xs) (domain : Nat) :
    scan domain xs = none ↔ ∀ x ∈ xs, x.domain ≠ domain := by
  constructor
  · intro miss x inside own
    have := (selected good domain x).mpr ⟨inside, own⟩
    rw [miss] at this
    contradiction
  · intro absent
    cases hit : scan domain xs with
    | none => rfl
    | some x =>
      have h := (selected good _ _).mp hit
      exact False.elim (absent x h.1 h.2)

theorem unique (good : Valid high xs) {x y : Member}
    (a : x ∈ xs) (b : y ∈ xs) (same : x.domain = y.domain) : x = y := by
  have left := (selected good x.domain x).mpr ⟨a, rfl⟩
  have right := (selected good x.domain y).mpr ⟨b, same.symm⟩
  exact Option.some.inj (left.symm.trans right)

theorem traversal_bound (good : Valid high xs) : xs.length ≤ 7891 := by
  have limit := good.counter.2
  have size := bound good 300 (Nat.le_trans (by decide) good.counter.1)
    (fun x h => (good.fields x h).1)
  omega

theorem successor {before after : List Member} {a b : Member}
    (good : Valid high (before ++ a :: b :: after)) :
    link (before ++ a :: b :: after) before.length = b.id ∧
    a.id < b.id ∧ b.id ≤ high := by
  have order := (List.pairwise_append.mp good.increasing).2.1
  have larger := (List.pairwise_cons.mp order).1 b (by simp)
  refine ⟨?_, larger, (good.fields b (by simp)).2.1⟩
  rw [link, List.getElem?_append_right (by omega), Nat.add_sub_cancel_left]
  rfl

/-- On an already resolved −4 head, manyChoices checks exactly whether
the +5 link names a second spelling candidate. -/
theorem ambiguity_flag (good : Valid high xs) :
    link xs 0 ≠ 0 ↔ 2 ≤ xs.length := by
  cases xs with
  | nil => simp [link]
  | cons x rest =>
    cases rest with
    | nil => simp [link]
    | cons y ys =>
      have positive := (good.fields y (by simp)).1
      simp [link]; omega

/-- Kinds and flags belong to the defining set's signature, not the
member's descriptor. Only a named finite set can extend a family. -/
structure Types where
  kind : Nat → Int
  flag : Nat → Nat

def finite (types : Types) (id : Nat) : Bool :=
  decide (344 < id ∧ id < 8192 ∧ types.kind id = -1)

def named (types : Types) (id : Nat) := finite types id && types.flag id == 0

/-- The current block or file must resolve the same binding. No import
or outer block supplies a writable head. The unit is compared at +11. -/
def extend (types : Types) (binding current : Key) (high : Nat) (xs : List Member)
    (domain ordinal previous : Nat) : Option (List Member) :=
  if binding = current ∧ named types domain ∧
      xs.all (fun x => named types x.domain) ∧ scan domain xs = none ∧
      high + 1 < 8192 ∧ ordinal < 62 then
    some (xs ++ [⟨high + 1, domain, ordinal, previous⟩])
  else none

variable {types : Types} {binding current : Key} {domain ordinal previous : Nat}

theorem extension_gate (good : Valid high xs) :
    (extend types binding current high xs domain ordinal previous).isSome ↔
    binding = current ∧ named types domain = true ∧
    (∀ x ∈ xs, named types x.domain = true) ∧ (∀ x ∈ xs, x.domain ≠ domain) ∧
    high + 1 < 8192 ∧ ordinal < 62 := by
  simp [extend, unrelated good, List.all_eq_true]

theorem rejected_extension
    (bad : binding.unit ≠ current.unit ∨ binding.scope ≠ current.scope ∨
      types.flag domain ≠ 0 ∨ types.kind domain ≠ -1 ∨ high ≥ 8191 ∨ ordinal ≥ 62) :
    extend types binding current high xs domain ordinal previous = none := by
  unfold extend
  split
  · next ok =>
    obtain ⟨rfl, eligible, _, _, _, _⟩ := ok
    simp [named, finite] at eligible
    simp at bad
    omega
  · rfl

theorem declared (good : Valid high xs) (setId : domain ≤ high) (prior : previous ≤ high)
    (ok : extend types binding current high xs domain ordinal previous = some ys) :
    Valid (high + 1) ys ∧
    scan domain ys = some ⟨high + 1, domain, ordinal, previous⟩ ∧
    ∀ x ∈ xs, scan x.domain ys = some x := by
  unfold extend at ok
  split at ok
  · next gate =>
    obtain rfl := Option.some.inj ok
    let fresh : Member := ⟨high + 1, domain, ordinal, previous⟩
    have counter := good.counter
    obtain ⟨_, isNamed, _, absent, limit, index⟩ := gate
    have different := (unrelated good domain).mp absent
    simp only [named, finite, Bool.and_eq_true, decide_eq_true_eq] at isNamed
    have valid : Valid (high + 1) (xs ++ [fresh]) := by
      refine ⟨by omega, ?_, ?_, ?_⟩
      · intro x inside
        rcases List.mem_append.mp inside with old | last
        · have before := good.fields x old
          unfold Fitting at *
          omega
        · obtain rfl := List.mem_singleton.mp last
          simp only [fresh, Fitting]
          omega
      · rw [List.pairwise_append]
        refine ⟨good.increasing, by simp, ?_⟩
        intro x old y last
        have before := (good.fields x old).2.1
        obtain rfl := List.mem_singleton.mp last
        exact Nat.lt_succ_of_le before
      · simp only [List.map_append, List.map_cons, List.map_nil, List.nodup_append]
        refine ⟨good.domains, by simp, ?_⟩
        intro a live b last eq
        obtain ⟨x, inside, rfl⟩ := List.mem_map.mp live
        obtain rfl := List.mem_singleton.mp last
        exact different x inside eq
    exact ⟨valid, (selected valid domain fresh).mpr ⟨by simp, rfl⟩,
      fun x old => (selected valid x.domain x).mpr ⟨by simp [old], rfl⟩⟩
  · contradiction

/-- Selection keeps the static domain next to the emitted ordinal in
this model. At runtime only the ordinal is a word. -/
def choose (types : Types) (xs : List Member) : Option Nat → Option (Nat × Nat)
  | none => none
  | some ty =>
    if finite types ty then (scan ty xs).map (fun m => (ty, m.ordinal)) else none

theorem value_exact (good : Valid high xs) (ty out tag : Nat) :
    choose types xs (some ty) = some (out, tag) ↔
      finite types ty = true ∧ out = ty ∧
      ∃ m ∈ xs, m.domain = ty ∧ m.ordinal = tag := by
  rw [choose]
  split
  · next valid =>
    constructor
    · intro ok
      obtain ⟨item, hit, eq⟩ := Option.map_eq_some_iff.mp ok
      have lookup := (selected good _ _).mp hit
      exact ⟨valid, (Prod.mk.inj eq).1.symm, item, lookup.1, lookup.2, (Prod.mk.inj eq).2⟩
    · rintro ⟨_, rfl, item, member, same, rfl⟩
      rw [(selected good _ _).mpr ⟨member, same⟩]; rfl
  · next invalid => simp [invalid]

theorem missing (good : Valid high xs) (ty : Nat)
    (unrelatedSet : ∀ m ∈ xs, m.domain ≠ ty) :
    choose types xs (some ty) = none := by
  simp [choose, (unrelated good _).mpr unrelatedSet]

theorem ordinal_bound (good : Valid high xs) {expected out tag : Nat}
    (ok : choose types xs (some expected) = some (out, tag)) :
    out = expected ∧ tag < 62 ∧ (2 : Nat)^tag < 2^62 := by
  obtain ⟨_, same, x, inside, _, rfl⟩ := (value_exact good _ _ _).mp ok
  have small := (good.fields x inside).2.2.2.2.1
  have fit := Nat.pow_le_pow_right (by decide : 0 < 2) (show x.ordinal + 1 ≤ 62 by omega)
  rw [Nat.pow_succ] at fit
  have positive : 0 < 2^x.ordinal := Nat.pow_pos (by decide)
  exact ⟨same, small, by omega⟩

/-- A finite set is not a union. Its literal ordinal can never be
translated to a different domain by the inline union rule, even if
the family number happens to coincide. -/
theorem finite_boundary (good : Valid high xs) {expected out tag : Nat}
    (ok : choose types xs (some expected) = some (out, tag))
    (target family width : Nat) (names : List Nat) (different : target ≠ out) :
    types.kind out = -1 ∧
    InlineUnion.labelIndex target family width ⟨out, 0, names⟩ false tag = none := by
  obtain ⟨yes, rfl, _⟩ := (value_exact good _ _ _).mp ok
  simp only [finite, decide_eq_true_eq] at yes
  exact ⟨yes.2.2, by simp [InlineUnion.labelIndex, Ne.symm different]⟩

/-- An untyped spelling is legal only if there is exactly one choice.
Any lexical slot takes precedence before this rule is consulted. -/
def resolve (types : Types) (slot : Option Nat) (expected : Option Nat) (xs : List Member) :
    Option (Sum Nat (Nat × Nat)) :=
  match slot with
  | some index => some (.inl index)
  | none =>
    match xs with
    | [] => none
    | [x] => some (.inr (x.domain, x.ordinal))
    | _ :: _ :: _ => (choose types xs expected).map Sum.inr

theorem ambiguous (a b : Member) (rest : List Member) (types : Types) :
    resolve types none none (a :: b :: rest) = none ∧
    ∀ index expected, resolve types (some index) expected (a :: b :: rest) =
      some (.inl index) := ⟨rfl, fun _ _ => rfl⟩

theorem overloaded {a b : Member} {rest : List Member} (good : Valid high (a :: b :: rest))
    (expected out tag : Nat) :
    resolve types none (some expected) (a :: b :: rest) = some (.inr (out, tag)) ↔
      finite types expected = true ∧ out = expected ∧
      ∃ x ∈ a :: b :: rest, x.domain = expected ∧ x.ordinal = tag := by
  rw [← value_exact good]
  simp [resolve]

/-- When a bare left label borrows the type of the right equality
operand, reversing two compared words preserves both == and !=.
The expression producing the other word is outside this model. -/
theorem comparison (left right : Word) :
    (left == right) = (right == left) ∧ (left != right) = (right != left) := by
  have eq : (left == right) = (right == left) := by
    apply Bool.eq_iff_iff.mpr
    exact beq_iff_eq.trans (eq_comm.trans beq_iff_eq.symm)
  simp [bne, eq]

private def sample : List Member := [⟨510, 400, 0, 0⟩, ⟨612, 600, 1, 611⟩]
private def sets : Types := ⟨fun _ => -1, fun _ => 0⟩

theorem example_selection :
    resolve sets none (some 400) sample = some (.inr (400, 0)) ∧
    resolve sets none (some 600) sample = some (.inr (600, 1)) ∧
    resolve sets none (some 700) sample = none ∧
    resolve sets none none sample = none ∧
    resolve sets (some 2) (some 600) sample = some (.inl 2) ∧
    extend sets ⟨500, 1, 0⟩ ⟨500, 1, 0⟩ 612 sample 400 1 510 = none := by decide

end Axiom.Native.ExpectedLabels
