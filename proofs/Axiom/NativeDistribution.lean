/-!
# Signed weights, cumulative tickets and exact distribution totals

Model the loops in `compiler/reliability.ax` and the finite distribution
checks after parsing. Indices are zero-based. `none` denotes the runtime
sentinel −1. Ratios have nonnegative fields and denominator zero on
failure. The structural pass uses integer multiples of 10⁻¹⁸. We assume
accurate conversion of decimals, identifiers and positions and successful
list access within the stated bounds. No randomness is modeled.
-/

namespace Axiom.Native.Distribution

abbrev maximum : Int := 9223372036854775807

def mass : List Int → Int
  | [] => 0
  | w :: ws => w + mass ws

def Nonnegative (ws : List Int) := ∀ w ∈ ws, 0 ≤ w

def Valid (ws : List Int) := Nonnegative ws ∧ 0 < mass ws ∧ mass ws ≤ maximum

theorem mass_nonneg {ws : List Int} (ok : Nonnegative ws) : 0 ≤ mass ws := by
  induction ws with
  | nil => exact Int.le_refl _
  | cons w ws ih =>
    exact Int.add_nonneg (ok w (by simp)) (ih (fun x h => ok x (by simp [h])))

theorem mass_append (xs ys : List Int) : mass (xs ++ ys) = mass xs + mass ys := by
  induction xs with
  | nil => simp [mass]
  | cons x xs ih => simp [mass, ih, Int.add_assoc]

def addWeights (total : Int) : List Int → Int
  | [] => total
  | w :: rest =>
    if w < 0 ∨ maximum - total < w then 0
    else addWeights (total + w) rest

def totalWeight := addWeights 0

theorem add_guard (total weight : Int) (ok : 0 ≤ total ∧ total ≤ maximum) :
    0 ≤ maximum - total ∧ maximum - total ≤ maximum ∧
    (¬(weight < 0 ∨ maximum - total < weight) ↔
      0 ≤ weight ∧ total ≤ total + weight ∧ total + weight ≤ maximum) := by omega

theorem accumulation (ws : List Int) (total : Int) (ok : 0 ≤ total ∧ total ≤ maximum) :
    (addWeights total ws ≠ 0 ↔
      Nonnegative ws ∧ 0 < total + mass ws ∧ total + mass ws ≤ maximum) ∧
    (addWeights total ws ≠ 0 → addWeights total ws = total + mass ws) := by
  induction ws generalizing total with
  | nil =>
    simp [mass, addWeights, Nonnegative]
    omega
  | cons w ws ih =>
    have tail : Nonnegative (w :: ws) ↔ 0 ≤ w ∧ Nonnegative ws := by simp [Nonnegative]
    rw [addWeights, mass, tail, ← Int.add_assoc]
    split
    · simp only [ne_eq, not_true_eq_false, false_iff, false_implies, and_true]
      rintro ⟨⟨_, valid⟩, _, _⟩
      have := mass_nonneg valid
      omega
    · have next := ih (total + w) (by omega)
      simpa [show 0 ≤ w by omega] using next

theorem total_exact (ws : List Int) :
    (totalWeight ws ≠ 0 ↔ Valid ws) ∧ (Valid ws → totalWeight ws = mass ws) := by
  have result := accumulation ws 0 (by decide)
  rw [Int.zero_add] at result
  exact ⟨result.1, fun h => result.2 (result.1.mpr h)⟩

def seek (ticket : Int) : List Int → Option Nat
  | [] => none
  | w :: rest =>
    if ticket < w then some 0 else (seek (ticket - w) rest).map Nat.succ

def outcome (ws : List Int) (ticket : Int) : Option Nat :=
  if ticket < 0 ∨ totalWeight ws ≤ ticket then none else seek ticket ws

theorem ticket_guard (ws : List Int) (ticket : Int) :
    ¬(ticket < 0 ∨ totalWeight ws ≤ ticket) ↔
    Valid ws ∧ 0 ≤ ticket ∧ ticket < mass ws := by
  by_cases valid : Valid ws
  · rw [(total_exact ws).2 valid]; exact ⟨fun _ => ⟨valid, by omega⟩, fun _ => by omega⟩
  · have zero : totalWeight ws = 0 := by
      by_cases nz : totalWeight ws = 0
      · exact nz
      · exact absurd ((total_exact ws).1.mp nz) valid
    rw [zero]
    simp [valid]

theorem selected (ws : List Int) (ticket : Int) (start : 0 ≤ ticket) (inside : ticket < mass ws)
    (ok : Nonnegative ws) : (seek ticket ws).isSome := by
  induction ws generalizing ticket with
  | nil => rw [mass] at inside; omega
  | cons w ws ih =>
    rw [mass] at inside
    rw [seek]
    split
    · rfl
    · have chosen := ih (ticket - w) (by omega) (by omega) (fun x h => ok x (by simp [h]))
      simpa using chosen

theorem outcome_exact (ws : List Int) (ticket : Int) :
    (outcome ws ticket).isSome ↔ Valid ws ∧ 0 ≤ ticket ∧ ticket < mass ws := by
  rw [outcome, ← ticket_guard]
  split
  · next failed => simp [failed]
  · next pass =>
    obtain ⟨valid, lo, hi⟩ := (ticket_guard ws ticket).mp pass
    exact ⟨fun _ => pass, fun _ => selected ws ticket lo hi valid.1⟩

private theorem seek_interval (before after : List Int) (w ticket : Int)
    (ok : Nonnegative before) (start : 0 ≤ ticket) :
    seek ticket (before ++ w :: after) = some before.length ↔
    mass before ≤ ticket ∧ ticket < mass before + w := by
  induction before generalizing ticket with
  | nil =>
    simp only [List.nil_append, List.length_nil, mass, seek, Int.zero_add]
    split <;> simp <;> omega
  | cons x xs ih =>
    have tail : Nonnegative xs := fun y h => ok y (by simp [h])
    have lower := mass_nonneg tail
    rw [List.cons_append, List.length_cons, mass, seek]
    split
    · simp; omega
    · next skipped =>
      have next := ih (ticket - x) tail (by omega)
      cases found : seek (ticket - x) (xs ++ w :: after) <;>
        simp [found] at next ⊢ <;> omega

/-- The selected index covers exactly the half-open interval whose
lower endpoint is the sum of preceding weights. -/
theorem interval (before after : List Int) (w ticket : Int) :
    outcome (before ++ w :: after) ticket = some before.length ↔
    Valid (before ++ w :: after) ∧ mass before ≤ ticket ∧ ticket < mass before + w := by
  let ws := before ++ w :: after
  have bounds (ok : Valid ws) :
      Nonnegative before ∧ 0 ≤ mass before ∧ mass before + w ≤ mass ws := by
    have first : Nonnegative before := fun x h => ok.1 x (by simp [ws, h])
    have tail : Nonnegative after := fun x h => ok.1 x (by simp [ws, h])
    refine ⟨first, mass_nonneg first, ?_⟩
    have := mass_nonneg tail
    rw [show ws = before ++ w :: after from rfl, mass_append, mass]
    omega
  constructor
  · intro hit
    obtain ⟨valid, lo, hi⟩ := (outcome_exact (before ++ w :: after) ticket).mp (by rw [hit]; rfl)
    rw [outcome, if_neg ((ticket_guard _ _).mpr ⟨valid, lo, hi⟩)] at hit
    exact ⟨valid, (seek_interval _ _ _ _ (bounds valid).1 lo).mp hit⟩
  · rintro ⟨valid, left, right⟩
    obtain ⟨nonneg, lo, hi⟩ := bounds valid
    have inside : ticket < mass ws := by omega
    have pass := (ticket_guard ws ticket).mpr ⟨valid, by omega, inside⟩
    rw [outcome, if_neg pass]
    exact (seek_interval _ _ _ _ nonneg (by omega)).mpr ⟨left, right⟩

theorem zero_skipped (before after : List Int) (ticket : Int) :
    outcome (before ++ 0 :: after) ticket ≠ some before.length := by
  intro hit
  obtain ⟨_, _, _⟩ := (interval _ _ _ _).mp hit
  omega

/-- The Euclidean loop on nonnegative magnitudes. Its second argument
strictly decreases at every recursive call. -/
def euclid (a b : Nat) : Nat :=
  if b = 0 then a else euclid b (a % b)
termination_by b
decreasing_by exact Nat.mod_lt _ (by omega)

theorem common_divisor (a b : Nat) : euclid a b = Nat.gcd b a := by
  induction b using Nat.strongRecOn generalizing a with
  | ind b ih =>
    rw [euclid]
    split
    · next zero => simp [zero]
    · rw [ih _ (Nat.mod_lt _ (by omega)), ← Nat.gcd_rec]

abbrev Ratio := Nat × Nat

def reduce (weight total : Nat) : Ratio :=
  let g := euclid total weight
  (weight / g, total / g)

theorem reduced (w t : Nat) (valid : w ≤ t ∧ 0 < t) :
    let r := reduce w t
    0 < r.2 ∧ r.1 ≤ r.2 ∧ r.2 ≤ t ∧ r.1 * t = w * r.2 ∧
    ∀ d : Nat, d ∣ r.1 → d ∣ r.2 → d = 1 := by
  have pos := Nat.gcd_pos_of_pos_right w valid.2
  have a := Nat.div_mul_cancel (Nat.gcd_dvd_left w t)
  have b := Nat.div_mul_cancel (Nat.gcd_dvd_right w t)
  have positive : 0 < t / Nat.gcd w t := by
    by_cases zero : t / Nat.gcd w t = 0
    · rw [zero, Nat.zero_mul] at b; omega
    · exact Nat.pos_of_ne_zero zero
  simp only [reduce, common_divisor]
  refine ⟨positive, Nat.div_le_div_right valid.1, Nat.div_le_self _ _, ?_, ?_⟩
  · calc
      _ = w / Nat.gcd w t * (t / Nat.gcd w t * Nat.gcd w t) := congrArg _ b.symm
      _ = w / Nat.gcd w t * Nat.gcd w t * (t / Nat.gcd w t) := by
        rw [Nat.mul_comm (t / Nat.gcd w t), Nat.mul_assoc]
      _ = w * (t / Nat.gcd w t) := by rw [a]
  · intro d dividesW dividesT
    have scale {x : Nat} (divides : d ∣ x) : d * Nat.gcd w t ∣ x * Nat.gcd w t := by
      obtain ⟨k, rfl⟩ := divides
      exact ⟨k, by rw [Nat.mul_assoc, Nat.mul_assoc, Nat.mul_comm k]⟩
    have left := scale dividesW
    have right := scale dividesT
    rw [a] at left
    rw [b] at right
    have le := Nat.le_of_dvd pos (Nat.dvd_gcd left right)
    have upper : d ≤ 1 := Nat.le_of_mul_le_mul_right (by rw [Nat.one_mul]; exact le) pos
    have nonzero : d ≠ 0 := by
      intro zero
      subst d
      obtain ⟨k, eq⟩ := dividesT
      rw [Nat.zero_mul] at eq
      exact (Nat.ne_of_gt positive) eq
    omega

def chance (ws : List Int) (index : Int) : Ratio :=
  if totalWeight ws = 0 ∨ index < 0 ∨ ws.length ≤ index then (0, 0)
  else reduce (ws[index.toNat]?.getD 0).toNat (totalWeight ws).toNat

theorem chance_reject (ws : List Int) (i : Int)
    (bad : ¬Valid ws ∨ i < 0 ∨ ws.length ≤ i) : chance ws i = (0, 0) := by
  rw [chance, if_pos]
  rcases bad with bad | h
  · apply Or.inl
    by_cases zero : totalWeight ws = 0
    · exact zero
    · exact absurd ((total_exact _).1.mp zero) bad
  · exact Or.inr h

theorem chance_at (before after : List Int) (w : Int)
    (ok : Valid (before ++ w :: after)) :
    let ws := before ++ w :: after
    let r := chance ws before.length
    0 < r.2 ∧ r.1 ≤ r.2 ∧ r.2 ≤ (mass ws).toNat ∧
    r.1 * (mass ws).toNat = w.toNat * r.2 ∧
    ∀ d : Nat, d ∣ r.1 → d ∣ r.2 → d = 1 := by
  have left := mass_nonneg (ws := before) (fun x h => ok.1 x (by simp [h]))
  have right := mass_nonneg (ws := after) (fun x h => ok.1 x (by simp [h]))
  have positive := ok.2.1
  have bound : w ≤ mass (before ++ w :: after) := by rw [mass_append, mass]; omega
  have hit : (before ++ w :: after)[before.length]? = some w := by simp
  simp only [chance, (total_exact _).2 ok, List.length_append, List.length_cons,
    Int.toNat_natCast, hit, Option.getD_some]
  rw [if_neg (by omega)]
  exact reduced _ _ (by omega)

abbrev one : Int := 1000000000000000000
/-- For a fractional digit only a tenth of the previous scale remains.
Even a rejected value stays within the signed word before comparison. -/
theorem fraction_step (amount scale digit : Int)
    (before : 0 ≤ amount ∧ amount ≤ one)
    (place : 0 ≤ scale ∧ scale ≤ one / 10)
    (decimal : 0 ≤ digit ∧ digit ≤ 9) :
    0 ≤ amount + digit * scale ∧ amount + digit * scale ≤ maximum := by
  have low := Int.mul_nonneg decimal.1 place.1
  have high := Int.mul_le_mul_of_nonneg_right decimal.2 place.1
  unfold maximum one at *
  omega

/-- A mark left by a rejected declaration cannot count as a name
in a later declaration. Only writing that name again can admit it. -/
theorem fresh_declaration (old current : Nat) (later : old < current)
    (written : Bool) :
    (if written then current else old) = current ↔ written = true := by
  cases written <;> simp [Nat.ne_of_lt later]

def cut (n : Int) := if one < n then one + 1 else n

/-- `checkDistribution` clamps excess to a single sentinel before
reading the next number. Even the temporary sum stays signed. -/
theorem scaled_step (total amount : Int) (before : 0 ≤ total ∧ total ≤ one + 1)
    (valid : 0 ≤ amount ∧ amount ≤ one) :
    0 ≤ total + amount ∧ total + amount ≤ maximum ∧
    cut (total + amount) = min (one + 1) (total + amount) ∧
    0 ≤ cut (total + amount) ∧ cut (total + amount) ≤ one + 1 := by
  unfold cut
  unfold one maximum at *
  split <;> omega

def scaled (total : Int) : List Int → Option Int
  | [] => some total
  | w :: rest =>
    if w < 0 ∨ one < w then none
    else scaled (cut (total + w)) rest

theorem scaled_exact (ws : List Int) (total result : Int)
    (start : 0 ≤ total ∧ total ≤ one + 1) :
    scaled total ws = some result ↔
    (∀ w ∈ ws, 0 ≤ w ∧ w ≤ one) ∧ result = cut (total + mass ws) := by
  induction ws generalizing total with
  | nil =>
    simp only [scaled, Option.some.injEq, List.not_mem_nil, false_implies, implies_true,
      true_and, mass, Int.add_zero, cut]
    split <;> omega
  | cons w rest ih =>
    rw [scaled]
    split
    · constructor
      · intro bad; contradiction
      · rintro ⟨valid, _⟩
        have := valid w (by simp)
        omega
    · have valid : 0 ≤ w ∧ w ≤ one := by omega
      have next := (scaled_step total w start valid).2.2.2
      rw [ih _ next]
      have adjust (ok : ∀ x ∈ rest, 0 ≤ x ∧ x ≤ one) :
          cut (cut (total + w) + mass rest) = cut (total + mass (w :: rest)) := by
        have := mass_nonneg (ws := rest) (fun x h => (ok x h).1)
        rw [mass]; unfold cut
        split <;> split <;> split <;> omega
      constructor
      · rintro ⟨ok, eq⟩
        exact ⟨by simpa using And.intro valid ok, eq.trans (adjust ok)⟩
      · rintro ⟨ok, eq⟩
        have tail := fun x (h : x ∈ rest) => ok x (by simp [h])
        exact ⟨tail, eq.trans (adjust tail).symm⟩

theorem exact_total (ws : List Int) :
    scaled 0 ws = some one ↔ (∀ w ∈ ws, 0 ≤ w ∧ w ≤ one) ∧ mass ws = one := by
  rw [scaled_exact _ _ _ (by decide), Int.zero_add, cut]
  split <;> constructor <;> rintro ⟨ok, _⟩ <;> exact ⟨ok, by omega⟩

/-- Per-distribution scratch retires the path buffers after reading
all sources. Each normalized identifier gets one slot. -/
abbrev Slot := Fin 8191

def probe (hash advance : Nat) := 1940000 + (hash + advance) % 8191

theorem slot_bounds (hash i byte : Nat) (start : hash < 8191)
    (active : i < 8191) (digit : byte < 256) :
    hash * 131 + byte < 2^63 ∧ (hash * 131 + byte) % 8191 < 8191 ∧
    1940000 ≤ probe hash i ∧ probe hash i < 1948191 ∧ 1948191 < 1948192 ∧
    probe hash (i + 1) = 1940000 + (probe hash i - 1940000 + 1) % 8191 ∧
    i + 1 ≤ 8191 := by
  unfold probe
  rw [Nat.add_sub_cancel_left, Nat.mod_add_mod, Nat.add_assoc]
  omega

theorem full_cycle (hash : Nat) (p : Slot) :
    ∃ i < 8191, probe hash i = 1940000 + p.val := by
  refine ⟨(p.val + 8191 - hash % 8191) % 8191, Nat.mod_lt _ (by decide), ?_⟩
  unfold probe
  rw [Nat.add_mod_mod, ← Nat.mod_add_mod hash]
  omega

structure Entry where
  name : String
  declared : Nat
  seen : Nat
  positions : declared ≤ 1939996 ∧ seen ≤ 1939996

def Entry.word (e : Entry) := e.declared * 2000000 + e.seen

theorem positions (e : Entry) :
    e.word < 2^63 ∧ e.word / 2000000 = e.declared ∧ e.word % 2000000 = e.seen ∧
    (e.word = 0 ↔ e.declared = 0 ∧ e.seen = 0) := by
  have := e.positions
  unfold Entry.word
  omega

/-- An accepted row adds only its low component. A second attempt at
that slot hits the duplicate guard even if the first weight was zero. -/
theorem bind_once (e : Entry) (p : Nat) (free : e.word % 2000000 = 0)
    (offset : 1 ≤ p ∧ p ≤ 1939996) :
    e.word + p < 2^63 ∧ (e.word + p) / 2000000 = e.declared ∧
    (e.word + p) % 2000000 = p ∧ (e.word + p) % 2000000 ≠ 0 := by
  have := e.positions
  unfold Entry.word at free ⊢
  omega

def clear (e : Entry) : Prop :=
  0 < e.word → ¬e.word < 2000000 ∧ e.word % 2000000 ≠ 0

theorem coverage_slot (e : Entry) :
    clear e ↔ (0 < e.declared ↔ 0 < e.seen) := by
  have := e.positions
  unfold clear Entry.word
  omega

/-- The two name passes already rejected duplicates. Assume full-key
comparison, successful allocation and one active slot per distinct key.
The two diagnostics in distCoverage then test extensional equality. -/
structure Table (expected actual : List String) where
  entry : Slot → Entry
  distinct : expected.Nodup ∧ actual.Nodup
  declared : ∀ x, x ∈ expected ↔ ∃ i, (entry i).name = x ∧ 0 < (entry i).declared
  supplied : ∀ x, x ∈ actual ↔ ∃ i, (entry i).name = x ∧ 0 < (entry i).seen
  same : ∀ i j, 0 < (entry i).word → 0 < (entry j).word →
    (entry i).name = (entry j).name → i = j

theorem coverage_exact {expected actual : List String} (t : Table expected actual) :
    (∀ i, clear (t.entry i)) ↔ ∀ x, x ∈ expected ↔ x ∈ actual := by
  have d (i : Slot) (positive : 0 < (t.entry i).declared) : 0 < (t.entry i).word := by
    unfold Entry.word; omega
  have w (i : Slot) (positive : 0 < (t.entry i).seen) : 0 < (t.entry i).word := by
    unfold Entry.word; omega
  constructor
  · intro safe x
    rw [t.declared, t.supplied]
    constructor
    · rintro ⟨i, name, present⟩
      exact ⟨i, name, ((coverage_slot _).mp (safe i)).mp present⟩
    · rintro ⟨i, name, present⟩
      exact ⟨i, name, ((coverage_slot _).mp (safe i)).mpr present⟩
  · intro equal i
    rw [coverage_slot]
    constructor
    · intro present
      have known := (t.declared _).mpr ⟨i, rfl, present⟩
      obtain ⟨j, same, seen⟩ := (t.supplied _).mp ((equal _).mp known)
      obtain rfl := t.same j i (w j seen) (d i present) same
      exact seen
    · intro seen
      have known := (t.supplied _).mpr ⟨i, rfl, seen⟩
      obtain ⟨j, same, present⟩ := (t.declared _).mp ((equal _).mpr known)
      obtain rfl := t.same j i (d j present) (w i seen) same
      exact present

example : totalWeight [maximum, 1] = 0 := by decide
example : totalWeight [1, -1, 1] = 0 := by decide
example : totalWeight [0, 0] = 0 := by decide
example : totalWeight [maximum, 0] = maximum := by decide
example : outcome [2, 0, 4] 1 = some 0 := by decide
example : outcome [2, 0, 4] 2 = some 2 := by decide
example : outcome [2, 0, 4] 6 = none := by decide
example : scaled 0 [1, one - 1] = some one := by decide
example : scaled 0 [one, 1, one] = some (one + 1) := by decide
example : scaled 0 [one + 1] = none := by decide

end Axiom.Native.Distribution
