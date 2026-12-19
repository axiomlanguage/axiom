import Axiom.NativeProductCases
import Axiom.NativeContracts

/-!
# Sparse finite subsets

Model choice-subsets.ax and the case mask in cases.ax. A subset of a
named finite set keeps the original ordinal of every member.
The effective domain below expands a full parent to its all-ones mask.
The caller resolves the canonical owner and supplies accurate signatures
and ordinal bounds. Masks here describe nonempty subsets of a single
named owner. Anonymous sets, Booleans, unions, product cases and the
syntax of the declaration are separate checks.

A dynamic value is assumed well typed at its origin. Static containment
does not inspect a runtime word. A known constant or literal is checked
by its own ordinal. The dispatch model checks the emitted equality tests,
excluding the bodies, control transfers inside them and the assembler.
-/

namespace Axiom.Native.Subsets

open ProductCases

structure Domain where
  owner : Nat
  size : Nat
  mask : Nat
  deriving DecidableEq

def Valid (d : Domain) :=
  345 ≤ d.owner ∧ d.owner < 8192 ∧ 1 ≤ d.size ∧ d.size ≤ 62 ∧
    0 < d.mask ∧ d.mask < 2^d.size

def full (owner size : Nat) : Domain := ⟨owner, size, 2^size - 1⟩

abbrev Member (d : Domain) (i : Nat) := d.mask / 2^i % 2 = 1

theorem member_bit (d : Domain) (i : Nat) : Member d i ↔ d.mask.testBit i = true := by
  simp [Member, Nat.testBit_eq_decide_div_mod_eq]

theorem full_exact (owner size i : Nat) : Member (full owner size) i ↔ i < size := by
  rw [member_bit]
  simp [full, Nat.testBit_two_pow_sub_one]

theorem ordinal_bound {d : Domain} (valid : Valid d) {i : Nat} (inside : Member d i) :
    i < d.size ∧ i < 62 ∧ 2^i < (2:Nat)^62 := by
  have bit := Nat.ge_two_pow_of_testBit ((member_bit _ _).mp inside)
  have limit := valid.2.2.2.2.2
  have order : i < d.size := by
    apply Nat.lt_of_not_ge
    intro ge
    have := Nat.pow_le_pow_right (by decide : 0 < 2) ge
    omega
  have small := Nat.lt_of_lt_of_le order valid.2.2.2.1
  exact ⟨order, small, Nat.pow_lt_pow_right (by decide) small⟩

/-- This uses the same division, remainder and addition as the existing
case checker. It allows holes instead of demanding an all-ones mask. -/
theorem sparse_exact (d : Domain) (labels : List Nat) :
    cover 0 labels = some d.mask ↔
    labels.Nodup ∧ ∀ i, i ∈ labels ↔ Member d i := by
  constructor
  · intro ok
    have accepted := (coverage_accepts 0 labels).mp (by simp [ok])
    refine ⟨accepted.1, ?_⟩
    intro i
    rw [member_bit, coverage_bits ok]
    simp
  · rintro ⟨unique, all⟩
    have accepted := (coverage_accepts 0 labels).mpr ⟨unique, by simp⟩
    obtain ⟨mask, ok⟩ := Option.isSome_iff_exists.mp accepted
    rw [ok]
    congr 1
    apply Nat.eq_of_testBit_eq
    intro i
    apply Bool.eq_iff_iff.mpr
    rw [coverage_bits ok, all, member_bit]
    simp

theorem sparse_valid {owner size mask : Nat} {labels : List Nat}
    (named : 345 ≤ owner ∧ owner < 8192) (bounded : 1 ≤ size ∧ size ≤ 62)
    (nonempty : labels ≠ []) (ordinals : ∀ i ∈ labels, i < size)
    (ok : cover 0 labels = some mask) : Valid ⟨owner, size, mask⟩ := by
  refine ⟨named.1, named.2, bounded.1, bounded.2, ?_, ?_⟩
  · obtain ⟨i, mem⟩ := List.exists_mem_of_ne_nil labels nonempty
    have on := (coverage_bits ok i).mpr (Or.inl mem)
    exact Nat.lt_of_lt_of_le (Nat.two_pow_pos _) (Nat.ge_two_pow_of_testBit on)
  · apply Nat.lt_pow_two_of_testBit
    intro i ge
    cases hit : mask.testBit i with
    | false => rfl
    | true =>
      have member := (coverage_bits ok i).mp hit
      simp at member
      exact False.elim (Nat.not_le.mpr (ordinals i member) ge)

theorem mask_identity (left right : Domain) :
    left.mask = right.mask ↔ ∀ i, Member left i ↔ Member right i := by
  constructor
  · intro eq i
    simp only [Member, eq]
  · intro same
    apply Nat.eq_of_testBit_eq
    intro i
    rw [Bool.eq_iff_iff, ← member_bit, ← member_bit, same]

theorem safe_bits {d : Domain} (valid : Valid d) (i : Nat) (bound : i < d.size) :
    0 < 2^i ∧ 2^i < (2:Nat)^62 ∧ d.mask + 2^i < 2^63 ∧ 2^d.size < (2:Nat)^63 := by
  have size := valid.2.2.2.1
  have power := Nat.pow_lt_pow_right (by decide : 1 < 2) bound
  have cap := Nat.pow_le_pow_right (by decide : 0 < 2) size
  have prior := valid.2.2.2.2.2
  exact ⟨Nat.two_pow_pos _, by omega, by omega, by omega⟩

/-- Membership is tested in the original domain after resolving a
possibly overloaded spelling. No other nominal owner may supply the bit. -/
def literal (d : Domain) (owner : Nat) (i : Int) : Option Nat :=
  if owner = d.owner ∧ 0 ≤ i ∧ i < 62 then
    if Member d i.toNat then some i.toNat else none
  else none

theorem literal_exact (d : Domain) (owner : Nat) (i : Int) (out : Nat) :
    literal d owner i = some out ↔
    owner = d.owner ∧ 0 ≤ i ∧ i < 62 ∧ Member d i.toNat ∧ out = i.toNat := by
  unfold literal
  split
  · split <;> grind
  · grind

theorem overload {types : ExpectedLabels.Types} {d : Domain} {high : Nat}
    {chain : List ExpectedLabels.Member} (good : ExpectedLabels.Valid high chain) (valid : Valid d)
    {owner index : Nat} (hit : ExpectedLabels.choose types chain (some d.owner) = some (owner, index)) :
    literal d owner index = some index ↔ Member d index := by
  have eq := (ExpectedLabels.ordinal_bound good hit).1
  rw [literal_exact, eq]
  simp only [Int.toNat_natCast, Int.natCast_nonneg, true_and, and_true]
  exact ⟨And.right, fun h => ⟨by have := ordinal_bound valid h; omega, h⟩⟩

/-- The low-bit loop in choiceFits is the same arithmetic as allow.
Requiring the same root is essential, even with identical masks. -/

def fits (given required : Domain) :=
  given.owner == required.owner && Contracts.allow 62 given.mask required.mask

theorem fits_exact {given : Domain} (valid : Valid given) (required : Domain) :
    fits given required = true ↔
      given.owner = required.owner ∧ ∀ i, Member given i → Member required i := by
  have small : given.mask < 2^62 :=
    Nat.lt_of_lt_of_le valid.2.2.2.2.2 (Nat.pow_le_pow_right (by decide) valid.2.2.2.1)
  rw [fits, Bool.and_eq_true, beq_iff_eq, Contracts.effects _ _ _ small]
  refine and_congr_right fun _ => ?_
  constructor
  · intro incl i bit
    have le := incl i (ordinal_bound valid bit).2.1
    unfold Member at *
    omega
  · intro incl i _
    specialize incl i
    unfold Member at incl
    omega

/-- An accepted dynamic assignment emits no remapping instruction.
Represent rejection by none and acceptance by the original word. -/
def assign (given required : Domain) (w : Word) : Option Word :=
  if fits given required then some w else none

theorem preserves {given required : Domain} {w out : Word}
    (valid : Valid given) (typed : Member given w.toNat) (ok : assign given required w = some out) :
    given.owner = required.owner ∧ out = w ∧ Member required out.toNat := by
  unfold assign at ok
  split at ok
  · next accepted =>
    obtain ⟨same, incl⟩ := (fits_exact valid required).mp accepted
    rw [← Option.some.inj ok]
    exact ⟨same, rfl, incl _ typed⟩
  · contradiction

theorem widening {d : Domain} (valid : Valid d) (w : Word) :
    assign d (full d.owner d.size) w = some w := by
  have ok : fits d (full d.owner d.size) := by
    rw [fits_exact valid]
    exact ⟨rfl, fun _ h => (full_exact _ _ _).mpr (ordinal_bound valid h).1⟩
  simp [assign, ok]

theorem narrowing_refused {given required : Domain} {i : Nat}
    (valid : Valid given) (possible : Member given i) (omitted : ¬Member required i) (w : Word) :
    assign given required w = none := by
  have no := fun yes => omitted (((fits_exact valid required).mp yes).2 i possible)
  exact if_neg no

theorem different_owner {given required : Domain} (unrelated : given.owner ≠ required.owner)
    (w : Word) : assign given required w = none := by
  simp [assign, fits, unrelated]

/-- A known value can be checked against the target mask. The definition
uses the source type's canonical owner and the original signed ordinal. -/
theorem constant_exact {given required : Domain} {i : Nat}
    (valid : Valid given) (typed : Member given i) :
    literal required given.owner i = some i ↔
      given.owner = required.owner ∧ Member required i := by
  have limit := (ordinal_bound valid typed).2.1
  rw [literal_exact]
  simp
  omega

/-- The emitted comparisons operate on ordinals alone. A fallthrough
represents rejectValue. No user-provided ordinal is used as a shift. -/
def dispatch (labels : List Nat) (w : Word) :=
  labels.find? fun i => BitVec.ofNat 64 i == w

theorem dispatch_hit {labels : List Nat} {d : Domain} (valid : Valid d)
    (complete : cover 0 labels = some d.mask) {w : Word} {i : Nat}
    (hit : dispatch labels w = some i) : i = w.toNat ∧ Member d i := by
  have present := List.mem_of_find?_eq_some hit
  have permitted := ((sparse_exact d _).mp complete).2 i |>.mp present
  have limit := (ordinal_bound valid permitted).2.1
  have same := List.find?_some hit
  have eq : BitVec.ofNat 64 i = w := beq_iff_eq.mp same
  rw [← eq, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  exact ⟨rfl, permitted⟩

theorem dispatch_exact {labels : List Nat} {d : Domain} (valid : Valid d)
    (complete : cover 0 labels = some d.mask) (w : Word) :
    dispatch labels w = some w.toNat ↔ Member d w.toNat := by
  constructor
  · intro hit
    exact (dispatch_hit valid complete hit).2
  · intro allowed
    have mem := ((sparse_exact d _).mp complete).2 _ |>.mpr allowed
    cases hit : dispatch labels w with
    | none =>
      have rejected := List.find?_eq_none.mp hit _ mem
      simp at rejected
    | some i => rw [(dispatch_hit valid complete hit).1]

theorem reject_forged {labels : List Nat} {d : Domain} (valid : Valid d)
    (complete : cover 0 labels = some d.mask) (w : Word) :
    dispatch labels w = none ↔ ¬ Member d w.toNat := by
  constructor
  · intro miss allowed
    have := (dispatch_exact valid complete w).mpr allowed
    simp [miss] at this
  · intro invalid
    cases hit : dispatch labels w with
    | none => rfl
    | some i =>
      obtain ⟨same, allowed⟩ := dispatch_hit valid complete hit
      exact False.elim (invalid (same ▸ allowed))

theorem reject_range {labels : List Nat} {d : Domain} (valid : Valid d)
    (complete : cover 0 labels = some d.mask) (w : Word)
    (invalid : w.toInt < 0 ∨ d.size ≤ w.toInt) : dispatch labels w = none := by
  rw [reject_forged valid complete]
  intro allowed
  have limit := ordinal_bound valid allowed
  have := BitVec.toInt_eq_toNat_of_lt (x := w) (by omega)
  omega

/- Interning by the pair (canonical owner, mask), modeled after the
newest-first +7 chain in choice-subsets.ax. Missing links end at zero.
The list is the already dereferenced view of that chain. -/

structure Entry where
  id : Nat
  owner : Nat
  mask : Nat
  deriving DecidableEq

structure Pool where
  high : Nat
  entries : List Entry
  deriving DecidableEq

def Chain (parent : Domain) (limit : Nat) : List Entry → Prop
  | [] => True
  | r :: rest =>
    parent.owner < r.id ∧ r.id < limit ∧ r.owner = parent.owner ∧
    0 < r.mask ∧ r.mask < parent.mask ∧ (∀ q ∈ rest, q.mask ≠ r.mask) ∧ Chain parent r.id rest

def Good (parent : Domain) (s : Pool) :=
  Valid parent ∧ parent.mask = 2^parent.size - 1 ∧
  parent.owner ≤ s.high ∧ s.high < 8192 ∧ Chain parent (s.high + 1) s.entries

def search (owner mask limit : Nat) : List Entry → Option Nat
  | [] => some 0
  | r :: rest =>
    if owner < r.id ∧ r.id < limit ∧ r.owner = owner then
      if r.mask = mask then some r.id else search owner mask r.id rest
    else none

variable {parent : Domain} {s : Pool} {rows : List Entry} {limit mask : Nat}

theorem chain_bound (valid : Chain parent limit rows)
    (room : parent.owner < limit) : rows.length + parent.owner < limit := by
  induction rows generalizing limit with
  | nil => simp [room]
  | cons r rs ih =>
    obtain ⟨lower, upper, _, _, _, _, tail⟩ := valid
    have := ih tail lower
    simp only [List.length_cons]
    omega

theorem search_missing (valid : Chain parent limit rows) :
    search parent.owner mask limit rows = some 0 ↔ ∀ r ∈ rows, r.mask ≠ mask := by
  induction rows generalizing limit with
  | nil => simp [search]
  | cons r rs ih =>
    obtain ⟨lo, hi, owner, _, _, _, tail⟩ := valid
    rw [search, if_pos ⟨lo, hi, owner⟩, List.forall_mem_cons]
    split
    · next same => simp [same, show r.id ≠ 0 by omega]
    · next diff => simp [diff, ih tail]

theorem search_found (valid : Chain parent limit rows) {r : Entry} (present : r ∈ rows) :
    parent.owner < r.id ∧ r.id < limit ∧ r.owner = parent.owner ∧
    0 < r.mask ∧ r.mask < parent.mask ∧
    search parent.owner r.mask limit rows = some r.id := by
  induction rows generalizing limit with
  | nil => contradiction
  | cons a rest ih =>
    obtain ⟨lo, hi, owner, pos, bound, unique, tail⟩ := valid
    rw [search, if_pos ⟨lo, hi, owner⟩]
    rcases List.mem_cons.mp present with rfl | found
    · exact ⟨lo, hi, owner, pos, bound, if_pos rfl⟩
    · obtain ⟨small, old, same, ok, room, hit⟩ := ih tail found
      exact ⟨small, Nat.lt_trans old hi, same, ok, room, (if_neg (Ne.symm (unique _ found))).trans hit⟩

def add (s : Pool) (parent : Domain) (mask : Nat) : Pool :=
  ⟨s.high + 1, ⟨s.high + 1, parent.owner, mask⟩ :: s.entries⟩

def intern (parent : Domain) (named : Bool) (s : Pool) (mask : Nat) : Option (Nat × Pool) := do
  if mask = parent.mask then return (parent.owner, s)
  if !named || mask == 0 || mask ≥ parent.mask then return ← none
  let id ← search parent.owner mask (s.high + 1) s.entries
  if id ≠ 0 then return (id, s)
  if s.high + 1 ≥ 8192 then return ← none
  return (s.high + 1, add s parent mask)

theorem parent_identity (parent : Domain) (named : Bool) (s : Pool) :
    intern parent named s parent.mask = some (parent.owner, s) := by
  simp [intern]

theorem reuse (valid : Good parent s) {r : Entry} (mem : r ∈ s.entries) :
    intern parent true s r.mask = some (r.id, s) := by
  obtain ⟨lo, _, _, pos, bound, eq⟩ := search_found valid.2.2.2.2 mem
  simp [intern, eq, show r.id ≠ 0 by omega, show r.mask ≠ 0 by omega,
    show r.mask ≠ parent.mask by omega, show ¬ r.mask ≥ parent.mask by omega]

theorem fresh (valid : Good parent s) (proper : 0 < mask ∧ mask < parent.mask)
    (absent : ∀ r ∈ s.entries, r.mask ≠ mask) (fits : s.high + 1 < 8192) :
    intern parent true s mask = some (s.high + 1, add s parent mask) ∧
    Good parent (add s parent mask) ∧
    intern parent true (add s parent mask) mask = some (s.high + 1, add s parent mask) := by
  have miss := (search_missing valid.2.2.2.2).mpr absent
  have lo := valid.2.2.1
  have built : Good parent (add s parent mask) := by
    refine ⟨valid.1, valid.2.1, Nat.le.step lo, fits, ?_⟩
    exact ⟨Nat.lt_succ_of_le lo, Nat.lt_succ_self _, rfl, proper.1, proper.2,
      absent, valid.2.2.2.2⟩
  refine ⟨?_, built, reuse built (List.mem_cons_self ..)⟩
  simp [intern, miss, show mask ≠ 0 by omega, show mask ≠ parent.mask by omega,
    show ¬ mask ≥ parent.mask by omega, show ¬ s.high + 1 ≥ 8192 by omega]

theorem capacity (valid : Good parent s) (proper : 0 < mask ∧ mask < parent.mask)
    (absent : ∀ r ∈ s.entries, r.mask ≠ mask) (fullTable : s.high = 8191) :
    intern parent true s mask = none := by
  have miss := (search_missing valid.2.2.2.2).mpr absent
  simp [intern, miss, show mask ≠ 0 by omega, show mask ≠ parent.mask by omega,
    show ¬ mask ≥ parent.mask by omega, show s.high + 1 ≥ 8192 by omega]

/-- Fresh rows include the canonical owner and membership mask at +5
and +6. Their +7 link cannot overwrite any field in an existing row. -/
theorem descriptor_bounds (valid : Good parent s) (fits : s.high + 1 < 8192) :
    let view := 250000 + (s.high + 1) * 12
    let base := 250000 + parent.owner * 12
    base + 7 < view ∧ view + 7 < 348304 ∧
    (∀ r ∈ s.entries, 250000 + r.id * 12 + 11 < view) ∧
    250000 ≤ base ∧ base + 7 < 348304 := by
  have := valid.2.2.1
  dsimp only
  refine ⟨by omega, by omega, ?_, by omega, by omega⟩
  intro r mem
  have := (search_found valid.2.2.2.2 mem).2.1
  omega

/-- Projection of the signed signature writes into the descriptor table.
The allocator's high-water mark is modeled separately by Pool.high. -/

def install (m : Nat → Int) (base view owner id mask : Nat) : Nat → Int :=
  fun k =>
    if k = base + 7 then id
    else if k = view then -1
    else if k = view + 1 then m (base + 1)
    else if k = view + 2 then m (base + 2)
    else if k = view + 4 then 2
    else if k = view + 5 then owner
    else if k = view + 6 then mask
    else if k = view + 7 then m (base + 7)
    else m k

theorem installed (m : Nat → Int) (valid : Good parent s)
    (fits : s.high + 1 < 8192) (mask : Nat) :
    let view := 250000 + (s.high + 1) * 12
    let base := 250000 + parent.owner * 12
    let out := install m base view parent.owner (s.high + 1) mask
    out (base + 7) = s.high + 1 ∧ out view = -1 ∧
    out (view + 1) = m (base + 1) ∧ out (view + 2) = m (base + 2) ∧
    out (view + 4) = 2 ∧ out (view + 5) = parent.owner ∧ out (view + 6) = mask ∧
    out (view + 7) = m (base + 7) ∧
    ∀ k, k ≠ base + 7 → (k < view ∨ view + 7 < k) → out k = m k := by
  have gap := (descriptor_bounds valid fits).1
  intro view base out
  change base + 7 < view at gap
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  all_goals try intro k outside away
  all_goals unfold out install
  all_goals repeat' first | rfl | omega | split

/-- examples/workflow.axiom orders Result as shipped, refused, waiting.
The ship contract carries ordinals 0 and 2 without renumbering them. -/
theorem workflow (owner : Nat) :
    let ship : Domain := ⟨owner, 3, 5⟩
    cover 0 [0, 2] = some ship.mask ∧ cover 0 [2, 0] = some ship.mask ∧
    cover 0 [0, 0] = none ∧ fits ship (full owner 3) = true ∧
    fits (full owner 3) ship = false ∧ literal ship owner 1 = none ∧
    literal ship owner 2 = some 2 ∧ dispatch [2, 0] 2#64 = some 2 ∧
    dispatch [0, 2] 1#64 = none ∧ dispatch [0, 2] (-1#64) = none := by
  simp only [fits, full, beq_self_eq_true, Bool.true_and]
  refine ⟨rfl, rfl, rfl, rfl, rfl, ?_, ?_, rfl, rfl, rfl⟩
  · unfold literal
    rw [if_pos ⟨rfl, by decide, by decide⟩, if_neg (by simp [Member])]
  · rw [literal_exact]
    simp [Member]

/-- Abstract calls supply the two decisions and the shipment result.
Only the paid, ready path requires ship's return contract. -/
theorem handle_result (owner : Nat) (named : 345 ≤ owner ∧ owner < 8192)
    (paid ready : Bool) (shipment : Word)
    (contract : paid → ready → Member ⟨owner, 3, 5⟩ shipment.toNat) :
    let outcome := if paid then (if ready then shipment else 2#64) else 1#64
    Member (full owner 3) outcome.toNat := by
  dsimp only
  rw [full_exact]
  cases paid <;> cases ready <;> simp
  have valid : Valid ⟨owner, 3, 5⟩ := by simp [Valid, named.1, named.2]
  exact (ordinal_bound valid (contract rfl rfl)).1

end Axiom.Native.Subsets
