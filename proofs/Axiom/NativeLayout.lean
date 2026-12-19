import Axiom.NativeTokens

/-!
# Checking a formatted stream without a second output buffer

The read-only branch of formatByte in compiler/format-input.ax stores
the next position at 2048508. A negative cursor is modelled by none.
The structural reader forbids NUL in input and leaves a zero sentinel
at the exclusive end. The formatter copies bytes from that input or
adds ASCII spaces and line feeds. For any valid list of line spans
we prove the byte count and derive nonzero output from NUL-free input.
A comparison reads at most the sentinel. The choice of spans and
indentation remains outside these proofs.
-/

namespace Axiom.Native.Layout

def Loaded (read : Nat → Nat) : Nat → List Nat → Prop
  | first, [] => read first = 0
  | first, x :: rest => read first = x ∧ Loaded read (first + 1) rest

def step (read : Nat → Nat) : Option Nat → Nat → Option Nat
  | none, _ => none
  | some p, c => if read p = c then some (p+1) else none

def compareBytes (read : Nat → Nat) (cursor : Option Nat) (out : List Nat) :=
  out.foldl (step read) cursor

theorem mismatch (read : Nat → Nat) (out : List Nat) :
    compareBytes read none out = none := by
  induction out with
  | nil => rfl
  | cons _ _ ih => exact ih

theorem fragments (read : Nat → Nat) (p : Option Nat) (left right : List Nat) :
    compareBytes read p (left ++ right) =
      compareBytes read (compareBytes read p left) right := by
  simp [compareBytes]

-- The bound holds for every prefix of the output, including a prefix
-- longer than the entire input. No later step reads a negative cursor.
theorem cursor_bound (read : Nat → Nat) (start p : Nat) (src out : List Nat)
    (loaded : Loaded read start src) (clean : 0 ∉ out)
    (live : compareBytes read (some start) out = some p) :
    start ≤ p ∧ p ≤ start + src.length := by
  induction out generalizing start src with
  | nil =>
    change some start = some p at live
    cases live
    omega
  | cons b tail ih =>
    change compareBytes read (step read (some start) b) tail = some p at live
    simp only [List.mem_cons, not_or] at clean
    cases src with
    | nil =>
      change read start = 0 at loaded
      rw [step, loaded, if_neg clean.1, mismatch] at live
      contradiction
    | cons a rest =>
      rw [Loaded] at loaded
      rw [step, loaded.1] at live
      split at live
      · have h := ih (start + 1) rest loaded.2 clean.2 live
        simp only [List.length_cons]
        omega
      · rw [mismatch] at live
        contradiction

-- This equivalence checks both content and length. A matching but
-- shorter prefix must not be reported as already formatted.
theorem exact_check (read : Nat → Nat) (start : Nat) (src out : List Nat)
    (loaded : Loaded read start src) (clean : 0 ∉ out) :
    compareBytes read (some start) out = some (start + src.length) ↔ out = src := by
  induction src generalizing start out with
  | nil =>
    cases out with
    | nil => simp [compareBytes]
    | cons b tail =>
      change read start = 0 at loaded
      have ne : 0 ≠ b := by intro eq; exact clean (by simp [eq])
      change compareBytes read (step read (some start) b) tail = _ ↔ _
      rw [step, loaded, if_neg ne, mismatch]
      simp
  | cons a rest ih =>
    rw [Loaded] at loaded
    cases out with
    | nil => simp [compareBytes]
    | cons b tail =>
      simp only [List.mem_cons, not_or] at clean
      change compareBytes read (step read (some start) b) tail = _ ↔ _
      rw [step, loaded.1]
      by_cases same : a = b
      · subst b
        rw [if_pos rfl, List.length_cons,
          show start + (rest.length + 1) = start + 1 + rest.length by omega,
          ih (start + 1) tail loaded.2 clean.2]
        simp
      · rw [if_neg same, mismatch]
        simp [Ne.symm same]

-- Relative source offsets of one call to layoutWrite. Line selection
-- and the choice of depth are inputs to this model.
structure Line where
  first : Nat
  stop : Nat
  depth : Nat
  blank : Bool

def Line.valid (src : List Nat) (l : Line) := l.first ≤ l.stop ∧ l.stop ≤ src.length

def Line.cost (l : Line) :=
  l.stop - l.first + l.depth * 4 + (if l.blank then 1 else 0) + 1

def Line.write (src : List Nat) (l : Line) :=
  (if l.blank then [10] else []) ++ List.replicate (l.depth * 4) 32 ++
  (src.drop l.first).take (l.stop - l.first) ++ [10]

def render (src : List Nat) (lines : List Line) := lines.flatMap (Line.write src)

theorem line_length (src : List Nat) (l : Line) (fits : l.valid src) :
    (l.write src).length = l.cost := by
  unfold Line.valid at fits
  unfold Line.write Line.cost
  split <;> simp <;> omega

theorem nonzero (src : List Nat) (lines : List Line) (clean : 0 ∉ src) :
    0 ∉ render src lines := by
  intro contains
  obtain ⟨l, _, zero⟩ := List.mem_flatMap.mp contains
  unfold Line.write at zero
  split at zero <;> simp [List.mem_replicate] at zero <;>
    exact clean (List.mem_of_mem_drop (List.mem_of_mem_take zero))

-- Even a line that takes the running total past the limit fits in
-- signed machine arithmetic before the size comparison.
theorem addition_bound (src : List Nat) (l : Line) (total : Nat)
    (valid : l.valid src) (small : src.length ≤ 1939996)
    (depth : l.depth ≤ src.length) (prior : total ≤ 2097152) :
    l.depth * 4 < 2^63 ∧ total + l.cost < 2^63 := by
  unfold Line.valid at valid
  unfold Line.cost
  split <;> omega

-- The native loop checks the limit after each addition. The preserved
-- BOM is charged after the last line, before writing to stdout.
def measure (bom total : Nat) : List Line → Option Nat
  | [] => if total + bom > 2097152 then none else some (total + bom)
  | l :: rest =>
      let next := total + l.cost
      if next > 2097152 then none else measure bom next rest

theorem measured_bytes (src : List Nat) (lines : List Line) (bom total : Nat)
    (valid : ∀ l ∈ lines, Line.valid src l) :
    measure bom total lines =
      let size := total + (render src lines).length + bom
      if size > 2097152 then none else some size := by
  induction lines generalizing total with
  | nil => simp [measure, render]
  | cons l rest ih =>
    have step : (render src (l :: rest)).length = l.cost + (render src rest).length := by
      unfold render
      rw [List.flatMap_cons, List.length_append, line_length src l (valid l (by simp))]
    rw [step, measure]
    dsimp only
    by_cases over : total + l.cost > 2097152
    · rw [if_pos over, if_pos (by omega)]
    · rw [if_neg over, ih _ (fun x hx => valid x (by simp [hx])), Nat.add_assoc total]

theorem formatted_check (read : Nat → Nat) (start : Nat) (src : List Nat)
    (lines : List Line) (loaded : Loaded read start src) (clean : 0 ∉ src) :
    compareBytes read (some start) (render src lines) = some (start + src.length) ↔
      render src lines = src :=
  exact_check read start src _ loaded (nonzero src lines clean)

def readByte (m : Memory) (p : Nat) := (Tokens.bytes m p).toNat

-- Descriptors written into source cells by the bracket scanner do
-- not change a comparison, even for the protected-newline marker.
theorem descriptors (m : Memory) (p v : Nat) (valid : v < Tokens.radix)
    (cursor : Option Nat) (out : List Nat) :
    compareBytes (readByte (Tokens.put m p v)) cursor out =
      compareBytes (readByte m) cursor out := by
  have same : readByte (Tokens.put m p v) = readByte m := by
    funext i
    simp only [readByte, (Tokens.put_get m p v i valid).1]
  rw [same]

-- Machine address bounds include the sentinel itself. The scratch
-- write does not change any of the input cells.
theorem addresses (cpu : Target) (base : Word) (room : Storage.Fits .extended base)
    (m : Memory) (value : Word) (start p : Nat) (src out : List Nat)
    (limit : start + src.length ≤ 1939997)
    (loaded : Loaded (readByte m) start src) (clean : 0 ∉ out)
    (live : compareBytes (readByte m) (some start) out = some p) :
    (Storage.address .extended cpu base (BitVec.ofNat 64 p)).map BitVec.toNat =
        some (base.toNat + p * 8) ∧
    (Storage.address .extended cpu base (BitVec.ofNat 64 2048508)).map BitVec.toNat =
        some (base.toNat + 2048508 * 8) ∧
    base.toNat + p * 8 + 7 < base.toNat + 2048508 * 8 ∧
    base.toNat + 2048508 * 8 + 7 < base.toNat + Storage.bytes .extended ∧
    written m 2048508 value p = m p := by
  have inside := cursor_bound _ _ _ _ _ loaded clean live
  have data := Storage.indexed .extended cpu base room p (by change p < 2097152; omega)
  have scratch := Storage.indexed .extended cpu base room 2048508 (by decide)
  exact ⟨data.1, scratch.1, by omega, scratch.2, if_neg (by omega)⟩

theorem prefix_bound (read : Nat → Nat) (start p n : Nat)
    (src : List Nat) (lines : List Line) (loaded : Loaded read start src)
    (clean : 0 ∉ src)
    (live : compareBytes read (some start) ((render src lines).take n) = some p) :
    start ≤ p ∧ p ≤ start + src.length :=
  cursor_bound read start p src _ loaded
    (fun zero => nonzero src lines clean (List.mem_of_mem_take zero)) live

end Axiom.Native.Layout
