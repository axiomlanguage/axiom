import Axiom.NativeArena

/-!
# Typed union payloads and nested lists

The source checker chooses the case number and its payload type. This
model starts with that decision and the resulting two-word construction
from compiler/unions.ax. It uses the same immutable arena as typed lists.
It covers representation and lookup, leaving name resolution, choice of
type and the implementation of branching outside the proof.
-/

namespace Axiom.Native.Value
open Arena

def selectCase (h : Heap) (id wanted : Word) : Option Word := do
  let tag ← read h id 1
  if tag = wanted then read h id 0 else none

theorem case_result {h first later : Heap} {payload tag id : Word}
    (made : allocate h [payload, tag] = some (id, first))
    (steps : Grows first later) (wanted : Word) :
    selectCase later id wanted = if tag = wanted then some payload else none := by
  have found := (stable steps (fresh_allocation made).2.2.1).1
  by_cases same : tag = wanted <;>
    simp [selectCase, Arena.read, found, same]

theorem wrong_case_hidden {h first later : Heap} {payload tag id wanted : Word}
    (made : allocate h [payload, tag] = some (id, first))
    (steps : Grows first later) (different : tag ≠ wanted) :
    selectCase later id wanted = none := by
  rw [case_result made steps, if_neg different]

theorem no_extra_field {h first later : Heap} {payload tag id i : Word}
    (made : allocate h [payload, tag] = some (id, first))
    (steps : Grows first later) (outside : 2 ≤ i.toNat) :
    read later id i = none := by
  have found := (stable steps (fresh_allocation made).2.2.1).1
  simp only [Arena.read, found, Option.bind_some]
  exact List.getElem?_eq_none (by simpa using outside)

/-- An inner list remains readable via its outer list, even when unrelated
allocations intervene. Out-of-range inner indices retain their failure. -/
theorem nested_lookup {h mid first later : Heap} {inner outer index pos : Word}
    {row rows : List Word}
    (created : allocate h row = some (inner, mid))
    (wrapped : allocate mid rows = some (outer, first))
    (atPos : rows[pos.toNat]? = some inner)
    (steps : Grows first later) :
    (read later outer pos).bind (fun id => read later id index) = row[index.toNat]? := by
  have outFound := (stable steps (fresh_allocation wrapped).2.2.1).1
  have midFound := (stable (.add .refl wrapped) (fresh_allocation created).2.2.1).1
  have inFound := (stable steps midFound).1
  simp [Arena.read, outFound, atPos, inFound]

end Axiom.Native.Value

/-!
The bounded reliability example on axlang.dev and compiler/rounding.ax.
Natural numbers model the byte domain. This proves the operation's range
and deterministic replay results, without a probability or hardware model.
-/

namespace Axiom.Native.Rounding

def bucket (n : Nat) := if n > 63 then 64 else (n + 4) / 8 * 8
def flip (n : Nat) := if n % 2 = 0 then n + 1 else n - 1

theorem bucket_domain (n : Nat) : bucket n ≤ 64 ∧ bucket n % 8 = 0 := by
  unfold bucket
  split <;> omega

theorem bucket_error (n : Nat) :
    bucket n ≤ min n 63 + 4 ∧ min n 63 ≤ bucket n + 4 := by
  unfold bucket
  split <;> omega

theorem flip_byte (n : Nat) (byte : n < 256) : flip n < 256 ∧ flip (flip n) = n := by
  unfold flip
  by_cases even : n % 2 = 0
  · simp only [if_pos even]
    split <;> omega
  · simp only [if_neg even]
    split <;> omega

theorem order_matters :
    bucket (flip 25) = 24 ∧ flip (bucket 25) = 25 := by decide

def nearest (n : Nat) := (n + 4) / 8 * 8
def toggle (n mask : Nat) := if n / mask % 2 = 0 then n + mask else n - mask

theorem capped (n : Nat) : bucket n = nearest (min n 63) := by
  unfold bucket nearest
  split <;> omega

/-- The low bit cannot move a multiple of eight across the halfway
point before rounding. After rounding it always increases it by one. -/
theorem low_before_after (k : Nat) :
    nearest (toggle (8 * k) 1) = 8 * k ∧
    toggle (nearest (8 * k)) 1 = 8 * k + 1 := by
  simp only [toggle, nearest, Nat.div_one]
  split <;> split <;> omega

def worst (change : Nat → Nat) : Nat :=
  [16, 18, 25, 59].foldl (fun largest x =>
    let a := bucket x
    let b := change x
    max largest ((a - b) + (b - a))) 0

def impacts (bit : Nat) : Nat × Nat × Nat :=
  let mask := 2^bit
  (worst (fun x => bucket (toggle x mask)),
   worst (fun x => nearest (toggle (min x 63) mask)),
   worst (fun x => toggle (bucket x) mask))

/-- All 96 independent replays from compiler/bit-impact.ax. -/
theorem impact_table : (List.range 8).map impacts =
    [(0, 0, 1), (0, 0, 2), (8, 8, 4), (8, 8, 8),
     (16, 16, 16), (32, 32, 32), (48, 64, 64), (48, 128, 128)] := by decide

end Axiom.Native.Rounding
