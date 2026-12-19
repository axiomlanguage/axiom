/-!
# A 64-bit extended Hamming word and checked dispatch

Model `ProtectedWord` and `dispatch_checked` in
`crates/axiom-core/src/reliability.rs`. Physical bits 0 through 63 are
the eight little-endian data bytes. Bits 64 through 70 store the seven
Hamming checks, and bit 71 stores overall parity. A column contributes
its binary position to the syndrome. XOR of booleans is inequality.

Assume a trusted encoder, a correctly executed decoder, this wire layout
and at most two distinct bit flips in one word. The bit functions
abstract byte serialization. No claim is made about larger errors,
faults in the checker itself, authenticity or a separate command.
-/

namespace Axiom.Native.Reliability

abbrev Bits (n : Nat) := Fin n → Bool
abbrev Data := Bits 64
abbrev Checks := Bits 7

def xor (a b : Bool) := a != b

private theorem xor_shift : ∀ a b c : Bool, xor (xor a b) c = xor (xor a c) b := by decide

private theorem xor_one : ∀ a b c : Bool,
    xor a ((!b) && c) = xor (xor a (b && c)) c := by decide

private theorem self_zero : ∀ a : Bool, xor a a = false := by decide
private theorem zero_right : ∀ a : Bool, xor a false = a := by decide
private theorem zero_left : ∀ a : Bool, xor false a = a := by decide

variable {n : Nat}

def toggle (bits : Bits n) (i : Fin n) : Bits n :=
  fun j => if j = i then !(bits j) else bits j

theorem restore (bits : Bits n) (i : Fin n) : toggle (toggle bits i) i = bits := by
  funext j
  by_cases same : j = i <;> simp [toggle, same]

/-- XOR of the selected bits in a prefix. Selecting all bits is parity. -/
def dot (bits mask : Bits n) : Nat → Bool
  | 0 => false
  | k + 1 =>
    if h : k < n then xor (dot bits mask k) (bits ⟨k, h⟩ && mask ⟨k, h⟩)
    else dot bits mask k

theorem dot_flip (bits mask : Bits n) (i : Fin n) (k : Nat) :
    dot (toggle bits i) mask k = xor (dot bits mask k) (if i.val < k then mask i else false) := by
  induction k with
  | zero => rfl
  | succ k ih =>
    simp only [dot]
    by_cases within : k < n
    · rw [dif_pos within, dif_pos within, ih]
      by_cases last : i.val = k
      · subst k
        simp only [toggle, ↓reduceIte, Nat.lt_irrefl, Nat.lt_succ_self, zero_right]
        exact xor_one _ _ _
      · have different : (⟨k, within⟩ : Fin n) ≠ i :=
          fun eq => last (congrArg Fin.val eq).symm
        simp only [toggle, if_neg different, show i.val < k + 1 ↔ i.val < k by omega]
        exact xor_shift _ _ _
    · rw [dif_neg within, dif_neg within, ih, if_pos (by omega), if_pos (by omega)]

def parity (bits : Bits n) := dot bits (fun _ => true) n

theorem parity_flip (bits : Bits n) (i : Fin n) :
    parity (toggle bits i) = !parity bits := by
  rw [parity, dot_flip, if_pos i.isLt]
  unfold parity
  cases dot bits (fun _ => true) n <;> rfl

inductive Place where
  | data (i : Fin 64)
  | check (i : Fin 7)
  | overall
  deriving DecidableEq

def physical : Place → Nat
  | .data i => i.val
  | .check i => 64 + i.val
  | .overall => 71

def wire (p : Fin 72) : Place :=
  if h : p.val < 64 then .data ⟨p.val, h⟩
  else if k : p.val < 71 then .check ⟨p.val - 64, by omega⟩
  else .overall

theorem wire_exact (p : Fin 72) :
    physical (wire p) = p.val ∧ p.val / 8 < 9 ∧ p.val % 8 < 8 ∧
    8 * (p.val / 8) + p.val % 8 = p.val := by
  refine ⟨?_, by omega, by omega, ?_⟩
  · unfold wire
    split
    · rfl
    · split <;> simp only [physical] <;> omega
  · rw [Nat.add_comm, Nat.mod_add_div]

/-- The maximal runs of data positions are 3, 5–7, 9–15, 17–31,
33–63 and 65–71. The other positive positions are powers of two. -/
def position (i : Fin 64) : Nat :=
  let k := i.val
  if k = 0 then 3 else if k < 4 then k + 4 else if k < 11 then k + 5
  else if k < 26 then k + 6 else if k < 57 then k + 7 else k + 8

def column : Place → Checks
  | .data i => fun lane => (position i).testBit lane.val
  | .check i => fun lane => decide (lane = i)
  | .overall => fun _ => false

def number (c : Checks) :=
  (if c 0 then 1 else 0) + (if c 1 then 2 else 0) + (if c 2 then 4 else 0) +
  (if c 3 then 8 else 0) + (if c 4 then 16 else 0) + (if c 5 then 32 else 0) +
  (if c 6 then 64 else 0)

/-- Count lower data positions by removing all reserved powers of two
and the unused zero position. Syndromes 72 through 127 have no wire. -/
def locate (p : Nat) : Option Place :=
  if p ≥ 72 then none
  else if p = 0 then some .overall
  else if p = 1 then some (.check 0)
  else if p = 2 then some (.check 1)
  else if p = 4 then some (.check 2)
  else if p = 8 then some (.check 3)
  else if p = 16 then some (.check 4)
  else if p = 32 then some (.check 5)
  else if p = 64 then some (.check 6)
  else
    let k := if p < 4 then p - 3 else if p < 8 then p - 4 else if p < 16 then p - 5
      else if p < 32 then p - 6 else if p < 64 then p - 7 else p - 8
    if h : k < 64 then some (.data ⟨k, h⟩) else none

/-- The only finite enumeration here concerns the fixed columns.
There is no enumeration of data words. -/
theorem locate_column (place : Place) : locate (number (column place)) = some place := by
  cases place with
  | overall => rfl
  | check i =>
    have check : ∀ j : Fin 7, locate (number (column (.check j))) = some (.check j) := by decide
    exact check i
  | data i =>
    have data : ∀ j : Fin 64, locate (number (column (.data j))) = some (.data j) := by decide
    exact data i

theorem distinct_columns (a b : Place) (different : a ≠ b) : column a ≠ column b := by
  intro same
  have eq := locate_column a
  rw [same, locate_column] at eq
  exact different (Option.some.inj eq.symm)

theorem number_zero (c : Checks) (zero : number c = 0) : c = fun _ => false := by
  have all : ∀ i : Fin 7, i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 := by decide
  simp [number] at zero
  funext i
  rcases all i with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> grind

structure ProtectedWord where
  data : Data
  check : Checks
  overall : Bool

def checksum (data : Data) : Checks :=
  fun lane => dot data (fun i => column (.data i) lane) 64

def encode (data : Data) : ProtectedWord :=
  ⟨data, checksum data, xor (parity data) (parity (checksum data))⟩

def flip (w : ProtectedWord) : Place → ProtectedWord
  | .data i => { w with data := toggle w.data i }
  | .check i => { w with check := toggle w.check i }
  | .overall => { w with overall := !w.overall }

def syndrome (w : ProtectedWord) : Checks :=
  fun lane => xor (checksum w.data lane) (w.check lane)

def odd (w : ProtectedWord) := xor (xor (parity w.data) (parity w.check)) w.overall

theorem flip_twice (w : ProtectedWord) (p : Place) : flip (flip w p) p = w := by
  cases p <;> simp [flip, restore]

private theorem left_not : ∀ a b : Bool, xor (!a) b = !xor a b := by decide
private theorem right_not : ∀ a b : Bool, xor a (!b) = !xor a b := by decide
private theorem one_right : ∀ a : Bool, xor a true = !a := by decide

theorem parity_changes (w : ProtectedWord) (p : Place) :
    odd (flip w p) = !odd w := by
  cases p <;> simp only [flip, odd, parity_flip, left_not, right_not]

/-- A single data bit contributes its position to each check lane.
A check bit changes only its own lane, overall parity changes none. -/
theorem syndrome_changes (w : ProtectedWord) (p : Place) (lane : Fin 7) :
    syndrome (flip w p) lane = xor (syndrome w lane) (column p lane) := by
  cases p with
  | data i =>
    simp only [syndrome, checksum, flip, dot_flip, if_pos i.isLt]
    exact xor_shift _ _ _
  | check i =>
    by_cases same : lane = i
    · subst lane
      simp [syndrome, flip, column, toggle, right_not, one_right]
    · simp [syndrome, flip, column, toggle, same, zero_right]
  | overall => simp [syndrome, flip, column, zero_right]

theorem clean_checks (data : Data) :
    odd (encode data) = false ∧ syndrome (encode data) = fun _ => false := by
  constructor
  · simp only [odd, encode, self_zero]
  · funext lane
    simp only [syndrome, encode, self_zero]

theorem single_checks (data : Data) (p : Place) :
    odd (flip (encode data) p) = true ∧ syndrome (flip (encode data) p) = column p := by
  obtain ⟨even, zero⟩ := clean_checks data
  constructor
  · rw [parity_changes, even]; rfl
  · funext lane
    rw [syndrome_changes, zero, zero_left]

theorem double_checks (data : Data) (p q : Place) (different : p ≠ q) :
    let w := flip (flip (encode data) p) q
    odd w = false ∧ number (syndrome w) ≠ 0 := by
  obtain ⟨parity, first⟩ := single_checks data p
  constructor
  · rw [parity_changes, parity]; rfl
  · intro zero
    have clear := number_zero _ zero
    apply distinct_columns p q different
    funext lane
    have eq := congrFun clear lane
    rw [syndrome_changes, first] at eq
    simpa [xor] using eq

inductive Integrity where
  | clean | corrected
  deriving DecidableEq

/-- A nonzero even-parity syndrome and an out-of-layout odd syndrome
both reject. A correction at a check position leaves the data untouched. -/
def decode (input : ProtectedWord) : Option (Data × Integrity) :=
  let code := number (syndrome input)
  if odd input then
    (locate code).map fun p => ((flip input p).data, .corrected)
  else if code = 0 then some (input.data, .clean)
  else none

theorem clean (data : Data) : decode (encode data) = some (data, .clean) := by
  obtain ⟨even, zero⟩ := clean_checks data
  rw [decode, even, zero]
  rfl

theorem correct_single (data : Data) (p : Place) :
    decode (flip (encode data) p) = some (data, .corrected) := by
  obtain ⟨parity, code⟩ := single_checks data p
  simp only [decode, parity, code, ↓reduceIte, locate_column, Option.map_some, flip_twice]
  rfl

theorem reject_double (data : Data) (p q : Place) (different : p ≠ q) :
    decode (flip (flip (encode data) p) q) = none := by
  obtain ⟨even, nonzero⟩ := double_checks data p q different
  simp [decode, even, nonzero]

theorem wire_flips (data : Data) (i : Fin 72) :
    decode (flip (encode data) (wire i)) = some (data, .corrected) ∧
    ∀ j : Fin 72, i ≠ j → decode (flip (flip (encode data) (wire i)) (wire j)) = none := by
  refine ⟨correct_single _ _, ?_⟩
  intro j different
  apply reject_double
  intro same
  apply different
  apply Fin.ext
  rw [← (wire_exact i).1, ← (wire_exact j).1, same]

inductive EffectError (ε : Type) where
  | uncorrectableInput | rejectedInput | backend (error : ε)

inductive Event where
  | validate (data : Data)
  | backend (data : Data)

/-- The trace records calls made by this wrapper only. It assumes pure
validation and makes no assumptions about the backend's result. -/
structure Report (α ε : Type) where
  trace : List Event
  result : Except (EffectError ε) (α × Integrity)

variable {α ε : Type}

def invoke (data : Data) (integrity : Integrity) (backend : Data → Except ε α) : Report α ε :=
  let result := match backend data with
    | .ok output => Except.ok (output, integrity)
    | .error e => Except.error (EffectError.backend e)
  ⟨[.validate data, .backend data], result⟩

def route (validate : Data → Bool) (backend : Data → Except ε α) :
    Option (Data × Integrity) → Report α ε
  | none => ⟨[], .error .uncorrectableInput⟩
  | some (data, integrity) =>
    if validate data then invoke data integrity backend
    else ⟨[.validate data], .error .rejectedInput⟩

def dispatch (input : ProtectedWord) (validate : Data → Bool) (backend : Data → Except ε α) :
    Report α ε := route validate backend (decode input)

variable {input : ProtectedWord} {data : Data} {integrity : Integrity}
  (validate : Data → Bool) (backend : Data → Except ε α)

theorem uncorrectable (failed : decode input = none) :
    dispatch input validate backend = ⟨[], .error .uncorrectableInput⟩ := by
  exact congrArg (route validate backend) failed

theorem rejected (decoded : decode input = some (data, integrity))
    (failed : validate data = false) :
    dispatch input validate backend = ⟨[.validate data], .error .rejectedInput⟩ := by
  exact (congrArg (route validate backend) decoded).trans (by simp [route, failed])

theorem accepted (decoded : decode input = some (data, integrity))
    (approved : validate data = true) :
    dispatch input validate backend = invoke data integrity backend := by
  exact (congrArg (route validate backend) decoded).trans (by simp [route, approved])

theorem double_no_call (data : Data) (i j : Fin 72) (different : i ≠ j) :
    (dispatch (flip (flip (encode data) (wire i)) (wire j)) validate backend).trace = [] := by
  rw [uncorrectable _ _ ((wire_flips data i).2 j different)]

theorem corrected_once (data : Data) (i : Fin 72) (approved : validate data = true) :
    dispatch (flip (encode data) (wire i)) validate backend = invoke data .corrected backend :=
  accepted _ _ (wire_flips data i).1 approved

theorem backend_error (decoded : decode input = some (data, integrity))
    (approved : validate data = true) {e : ε} (error : backend data = .error e) :
    dispatch input validate backend =
      ⟨[.validate data, .backend data], .error (.backend e)⟩ := by
  rw [accepted _ _ decoded approved, invoke, error]

/-- Removing the sign position leaves the low 63 bits unchanged.
The nonnegative scan may drop each low bit by truncating division. -/
theorem split_sign (x : Int) (range : -(2^63) ≤ x ∧ x < 2^63) :
    let low := if x < 0 then x - (-(2^63)) else x
    0 ≤ low ∧ low < 2^63 ∧ low = x % 2^63 ∧
    low + (if x < 0 then 2^63 else 0) = x % 2^64 := by
  dsimp only
  split <;> omega

theorem drop_low_bit (x : Int) (nonnegative : 0 ≤ x) :
    x.tdiv 2 * 2 + x % 2 = x := by
  rw [Int.tdiv_eq_ediv_of_nonneg nonnegative]
  omega

/-- The reference scan uses Euclidean remainders and truncating quotient.
Subtracting the low bit is safe even at INT64_MIN. -/
theorem signed_step (x : Int) (range : -(2^63) ≤ x ∧ x < 2^63) :
    let bit := x % 2
    let next := (x - bit).tdiv 2
    0 ≤ bit ∧ bit ≤ 1 ∧ -(2^63) ≤ x - bit ∧ x - bit < 2^63 ∧
    next = x / 2 ∧ next * 2 + bit = x := by
  have exact : (2 : Int) ∣ x - x % 2 := Int.dvd_iff_emod_eq_zero.mpr (by omega)
  simp only [Int.tdiv_eq_ediv_of_dvd exact]
  omega

def toggleSign (x : Int) := if x < 0 then x - (-(2^63)) else x + (-(2^63))

/-- Position 71 changes only the sign. This formula avoids evaluating
positive 2^63 as an intermediate signed word. -/
theorem sign_bit (x : Int) (range : -(2^63) ≤ x ∧ x < 2^63) :
    -(2^63) ≤ toggleSign x ∧ toggleSign x < 2^63 ∧
    toggleSign (toggleSign x) = x ∧ toggleSign x % (2^63) = x % (2^63) := by
  unfold toggleSign
  split <;> split <;> omega

end Axiom.Native.Reliability
