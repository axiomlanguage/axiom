import Axiom.NativeGuards

/-!
# Selecting the native cell allocation from resolved effects

This models declareEffect, effectBit and effectMask in compiler/contracts.ax.
Inputs are resolved declarations. Each named slot is the counter at its
declaration and carries its original spelling through imports. Assume faithful
name resolution and a single entry signature (identifier 302), with cell 196
initially clear. On failure compilation stops before emitting any assembly.
The final results compare a separately checked listing with the source
policy. They do not prove the emitter or loader implements that connection.
-/

namespace Axiom.Native.StorageSelection

inductive Effect where
  | terminal | storage | process | files
  | named (slot : Fin 58) (declaration : String)
  deriving DecidableEq

def bit : Effect → Nat
  | .terminal => 0
  | .storage => 1
  | .process => 2
  | .files => 3
  | .named i _ => i.val + 4

def marked : Effect → Bool
  | .named _ name => name == "ExtendedStorage"
  | _ => false

theorem flag_range (e : Effect) :
    bit e < 62 ∧ 0 < 2 ^ bit e ∧ 2 ^ bit e < 2^62 ∧ (bit e = 1 ↔ e = .storage) := by
  have bound : bit e < 62 := by cases e <;> simp [bit] <;> omega
  refine ⟨bound, Nat.two_pow_pos _, Nat.pow_lt_pow_right (by decide) bound, ?_⟩
  cases e <;> simp [bit] <;> omega

/-- Adding any absent power of two sets exactly that bit without carry. -/
theorem insert_bit (mask i j : Nat) (clear : mask.testBit i = false) :
    (mask + 2^i).testBit j = true ↔ j = i ∨ mask.testBit j = true := by
  induction i generalizing mask j with
  | zero =>
    cases j with
    | zero =>
      rw [Nat.add_comm, Nat.testBit_two_pow_add_eq, clear]
      simp
    | succ j =>
      have even : mask % 2 = 0 := Nat.mod_two_eq_zero_iff_testBit_zero.mpr clear
      rw [Nat.testBit_add_one, Nat.testBit_add_one, show (mask + 2^0) / 2 = mask / 2 by omega]
      simp
  | succ i ih =>
    rw [Nat.testBit_add_one] at clear
    cases j with
    | zero =>
      rw [Nat.add_comm, Nat.testBit_two_pow_add_gt (by omega)]
      simp
    | succ j =>
      rw [Nat.testBit_add_one, Nat.testBit_add_one, Nat.pow_succ,
        show (mask + 2^i * 2) / 2 = mask / 2 + 2^i by omega, ih _ _ clear]
      simp

def scan (owner mask : Nat) (flag : Bool) : List Effect → Option (Nat × Bool)
  | [] => some (mask, flag)
  | e :: es =>
    let next := flag || (owner == 302 && marked e)
    if mask / 2 ^ bit e % 2 = 1 then none
    else scan owner (mask + 2 ^ bit e) next es

/-- Aliases of one slot count as a repeated flag even if their source
references use different spellings. -/
theorem accepted (owner mask : Nat) (flag : Bool) (es : List Effect) :
    (scan owner mask flag es).isSome ↔
    (es.map bit).Nodup ∧ ∀ i ∈ es.map bit, mask.testBit i = false := by
  induction es generalizing mask flag with
  | nil => simp [scan]
  | cons e es ih =>
    rw [scan]
    split
    · next duplicate =>
      have set : mask.testBit (bit e) = true := by
        simp [Nat.testBit_eq_decide_div_mod_eq, duplicate]
      simp [set]
    · next fresh =>
      have clear : mask.testBit (bit e) = false := by
        simp [Nat.testBit_eq_decide_div_mod_eq, fresh]
      rw [ih, List.map_cons, List.nodup_cons, List.forall_mem_cons]
      have added := fun i => insert_bit mask (bit e) i clear
      grind

theorem accumulated {owner mask out : Nat} {flag result : Bool} {es : List Effect}
    (ok : scan owner mask flag es = some (out, result)) :
    (∀ i, out.testBit i = true ↔ i ∈ es.map bit ∨ mask.testBit i = true) ∧
    (result = true ↔ flag = true ∨ (owner = 302 ∧ ∃ e ∈ es, marked e = true)) := by
  induction es generalizing mask flag with
  | nil => simp [scan] at ok; simp [ok.1, ok.2]
  | cons e es ih =>
    rw [scan] at ok
    split at ok
    · contradiction
    · next fresh =>
      have clear : mask.testBit (bit e) = false := by
        simp [Nat.testBit_eq_decide_div_mod_eq, fresh]
      obtain ⟨bits, mark⟩ := ih ok
      constructor
      · intro i
        rw [bits, insert_bit _ _ i clear, List.map_cons, List.mem_cons]
        grind
      · simp only [mark, Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq, List.mem_cons]
        grind

/-- This bound holds after every successful prefix of the accumulation. -/
theorem mask_fits {owner out : Nat} {flag result : Bool} {es : List Effect}
    (ok : scan owner 0 flag es = some (out, result)) : out < 2^62 := by
  apply Nat.lt_pow_two_of_testBit
  intro i hi
  cases set : out.testBit i with
  | false => rfl
  | true =>
    have hit := (accumulated ok).1 i
    simp at hit
    obtain ⟨e, _, eq⟩ := hit.mp set
    have := (flag_range e).1
    omega

/-- As in effectMask, a main signature without Storage clears cell 196
even if effectBit encountered a named marker. -/
def effectMask (owner : Nat) (prior : Bool) (es : List Effect) : Option (Nat × Bool) :=
  (scan owner 0 prior es).map fun (mask, flag) =>
    (mask, if owner = 302 ∧ mask / 2 % 2 = 0 then false else flag)

theorem duplicates (owner : Nat) (prior : Bool) (es : List Effect) :
    (effectMask owner prior es).isSome ↔ (es.map bit).Nodup := by
  simp [effectMask, accepted]

def Request (es : List Effect) := Effect.storage ∈ es ∧ ∃ e ∈ es, marked e = true

theorem storage_bit {owner mask : Nat} {prior flag : Bool} {es : List Effect}
    (ok : scan owner 0 prior es = some (mask, flag)) :
    mask / 2 % 2 = 1 ↔ Effect.storage ∈ es := by
  have onlyStorage : 1 ∈ es.map bit ↔ Effect.storage ∈ es := by
    rw [List.mem_map]
    constructor
    · rintro ⟨e, he, eq⟩
      exact (flag_range e).2.2.2.mp eq ▸ he
    · exact fun he => ⟨.storage, he, rfl⟩
  simpa [Nat.testBit_eq_decide_div_mod_eq, onlyStorage] using (accumulated ok).1 1

theorem nonentry {owner mask : Nat} {prior flag : Bool} {es : List Effect}
    (other : owner ≠ 302) (ok : effectMask owner prior es = some (mask, flag)) :
    flag = prior := by
  obtain ⟨⟨n, got⟩, ran, eq⟩ := Option.map_eq_some_iff.mp ok
  have mark := (accumulated ran).2
  simp [other] at mark eq
  grind

def choose (flag : Bool) : Storage.Layout :=
  if flag then .extended else .standard

theorem policy {owner mask : Nat} {flag : Bool} {es : List Effect}
    (ok : effectMask owner false es = some (mask, flag)) :
    (choose flag = .extended ↔ owner = 302 ∧ Request es) ∧
    (choose flag = .standard ↔ ¬ (owner = 302 ∧ Request es)) := by
  obtain ⟨⟨n, got⟩, ran, eq⟩ := Option.map_eq_some_iff.mp ok
  have mark := (accumulated ran).2
  have stored := storage_bit ran
  simp only [Prod.mk.injEq] at eq
  have cases : n / 2 % 2 = 0 ∨ n / 2 % 2 = 1 := by omega
  unfold Request choose
  grind

/-- Test an accepted listing against a successful resolved entry, even
when the listing is internally consistent for the wrong layout. -/
theorem matches_declaration (p : Guards.Platform) (lines : Guards.Lines)
    (checked : Guards.check p lines = none) (used : Guards.needsCells lines = true)
    {mask : Nat} {flag : Bool} {es : List Effect}
    (ok : effectMask 302 false es = some (mask, flag)) :
    Guards.cellDeclaration p.mac (choose flag) <+: Guards.atCells lines ↔
      (Guards.layout p lines = .extended ↔ Request es) := by
  have h := (policy ok).1
  simp only [true_and] at h
  constructor
  · intro seen
    rw [Guards.declared_layout p lines _ seen]
    exact h
  · intro same
    have eq : choose flag = Guards.layout p lines := by
      cases a : choose flag <;> cases b : Guards.layout p lines <;> grind
    rw [eq]
    exact (Guards.checked_storage p lines checked used).2

/-- Every index in the additional half admits an actual machine address
exactly when the entry requested Storage and the named marker. -/
theorem upper_half {mask : Nat} {flag : Bool} {es : List Effect}
    (ok : effectMask 302 false es = some (mask, flag)) (t : Target) (base : Word)
    (fits : Storage.Fits (choose flag) base) (i : Nat) (upper : 1048576 ≤ i ∧ i < 2097152) :
    (Storage.address (choose flag) t base (BitVec.ofNat 64 i)).map BitVec.toNat =
      some (base.toNat + i * 8) ↔ Request es := by
  have h := (policy ok).1
  simp only [true_and] at h
  rw [← h]
  cases s : choose flag with
  | extended =>
    rw [s] at fits
    exact iff_of_true (Storage.indexed .extended t base fits i upper.2).1 rfl
  | standard =>
    rw [s] at fits
    have n : (BitVec.ofNat 64 i).toNat = i := by
      rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    have signed := BitVec.toInt_eq_toNat_of_lt (x := BitVec.ofNat 64 i) (by omega)
    rw [Storage.address_exact _ t _ _ fits, Storage.subscript, dif_neg (by rw [Storage.words]; omega)]
    simp

theorem examples :
    let high := Effect.named 57 "ExtendedStorage"
    effectMask 302 false [high, .storage] = some (2^61 + 2, true) ∧
    effectMask 302 false [high] = some (2^61, false) ∧
    effectMask 302 false [.storage] = some (2, false) ∧
    effectMask 302 false [.storage, high, high] = none ∧
    effectMask 303 false [.storage, high] = some (2 + 2^61, false) := by decide

end Axiom.Native.StorageSelection
