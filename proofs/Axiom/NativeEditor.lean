import Axiom.NativeTokens
import Axiom.NativeReport

/-!
# Buffer queries in compiler/editor-input.ax and editor-path.ax

Assume the editor separates scalar values from lone UTF-16 units,
the scanner chooses the same logical boundaries on the replacement
text, and a leaf is classified correctly by the import grammar.
These results cover the offsets at those boundaries, the storage of
a validated group limit, and the decision to expose a list of paths.
They do not model the JavaScript engine, URL handling or file access.
-/
namespace Axiom.Native.Editor

inductive Atom where
  | scalar (c : Char)
  | lone (u : Fin 2048)

def width : Atom → Nat
  | .scalar c => Report.width c
  | .lone _ => 1

def send : Atom → Char
  | .scalar c => if c.toNat = 0 then '�' else c
  | .lone _ => '�'

theorem same_width (x : Atom) : Report.width (send x) = width x := by
  cases x with
  | lone => rfl
  | scalar c =>
    simp only [send, width]
    split
    · rename_i h
      simp only [Report.width, h]
      rfl
    · rfl

def units (xs : List Atom) := (xs.map width).sum

theorem same_length (xs : List Atom) : Report.utf16 (xs.map send) = units xs := by
  unfold Report.utf16 units
  simp only [List.map_map, Function.comp_def, same_width]

/-- The offset already counted includes the base and earlier text.
Adding the bytes scanned in this step recovers the original end. -/
theorem original_span (before body after : List Atom) (base : Nat) :
    let a := before.map send
    let b := body.map send
    let c := after.map send
    let input := Report.encode (a ++ b ++ c)
    let start := base + Report.units input (Report.encode a).length
    let stop := start + Report.scan input (Report.encode a).length (Report.encode (a ++ b)).length
    start = base + units before ∧ stop = base + units (before ++ body) := by
  dsimp only
  rw [Report.span, List.append_assoc, Report.boundary, same_length, same_length]
  simp [units, List.sum_append, Nat.add_assoc]

/-- A reserved byte exists strictly inside either keyword, even when
the group ends immediately after the last byte of the source. -/
theorem keyword_cell (start stop : Nat) (lo : 1 ≤ start) (size : start + 4 ≤ stop)
    (hi : stop ≤ 1939997) :
    1 ≤ start + 1 ∧ start + 1 ≤ 1939996 ∧ start < start + 1 ∧ start + 1 < stop := by
  omega

theorem mark_group (m : Memory) (start stop : Nat) (lo : 1 ≤ start)
    (size : start + 4 ≤ stop) (hi : stop ≤ 1939997) :
    let cell := start + 1
    let value := Tokens.token stop 0
    let marked := Tokens.put m cell value
    (Tokens.checkedPut m cell value).isSome ∧
    Tokens.bytes marked = Tokens.bytes m ∧
    Tokens.get marked cell / 1000 = stop ∧
    Tokens.get marked cell % 1000 = 0 ∧
    ∀ k, k ≠ cell → marked k = m k := by
  obtain ⟨left, right, _⟩ := keyword_cell start stop lo size hi
  obtain ⟨bound, limit, kind⟩ := Tokens.token_exact stop 0 hi (by decide)
  have step := Tokens.put_get m (start + 1) (Tokens.token stop 0)
  dsimp only
  refine ⟨?_, funext (fun k => (step k bound).1), ?_, ?_, fun k => (step k bound).2.2⟩
  · apply (Tokens.write_guard _ _ _).mpr
    unfold Tokens.radix at bound
    omega
  · rw [(step _ bound).2.1, if_pos rfl, limit]
  · rw [(step _ bound).2.1, if_pos rfl, kind]

/-- Each escape either shrinks or keeps its original span. A four-byte
store fits even for a single six-byte escape. -/
theorem escape_room (dest p stop width : Nat)
    (cursor : 1 ≤ dest ∧ dest ≤ p) (fit : p + 6 ≤ stop ∧ stop ≤ 1939996)
    (out : 1 ≤ width ∧ width ≤ 4) :
    dest < dest + width ∧ dest + width ≤ p + 6 ∧ dest + 3 < stop ∧ dest + 3 ≤ 1939996 := by
  omega

theorem lone_roundtrip (unit : Nat) (lo : 55296 ≤ unit) (hi : unit ≤ 57343) :
    let second := 128 + (unit / 64) % 64
    let third := 128 + unit % 64
    224 + unit / 4096 = 237 ∧ 160 ≤ second ∧ second < 192 ∧
    128 ≤ third ∧ third < 192 ∧
    53248 + (second - 128) * 64 + third - 128 = unit := by
  dsimp only
  omega

/-- The three-byte marker for an escaped unit cannot collide with
a three-byte encoding of a valid scalar value. -/
theorem no_scalar_collision (c : Nat) (valid : c < 55296 ∨ 57343 < c)
    (lead : 224 + c / 4096 = 237) : 128 + (c / 64) % 64 < 160 := by
  omega

inductive Buffer where
  | source | draft | document

/-- Each group has either a full list of paths or no result. -/
def checked : List (Option String) → Option (List String)
  | [] => some []
  | none :: _ => none
  | some x :: xs => (checked xs).map (x :: ·)

def publish : Buffer → List (Option String) → List String
  | .source, leaves => (checked leaves).getD []
  | _, _ => []

theorem missing_iff (xs : List (Option String)) :
    checked xs = none ↔ none ∈ xs := by
  induction xs with
  | nil => simp [checked]
  | cons x xs ih => cases x <;> simp [checked, ih]

theorem failed_suffix (before after : List (Option String)) (b : Buffer) :
    publish b (before ++ none :: after) = [] := by
  have h := (missing_iff (before ++ none :: after)).mpr (by simp)
  cases b <;> simp [publish, h]

theorem ordered (xs : List String) :
    checked (xs.map some) = some xs ∧ publish .source (xs.map some) = xs := by
  have h : checked (xs.map some) = some xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [checked, ih]
  exact ⟨h, by simp [publish, h]⟩

theorem inactive (xs : List (Option String)) :
    publish .draft xs = [] ∧ publish .document xs = [] := ⟨rfl, rfl⟩

end Axiom.Native.Editor
