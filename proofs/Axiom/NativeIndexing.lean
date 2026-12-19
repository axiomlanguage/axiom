import Axiom.NativeRustSlots

/-!
# Checked list selection and ordered cursor lookup

The compiler distinguishes a count from a selection by local type.
The cursor model assumes immutable, ordered input. A successful probe
uses one start position. A selected span is read once after the search.
-/
namespace Axiom.Native.Indexing

def midpoint (lo hi : Nat) := lo + (hi - lo) / 2

theorem halves {lo hi : Nat} (more : lo < hi) :
    lo ≤ midpoint lo hi ∧ midpoint lo hi < hi ∧
    2 * (midpoint lo hi - lo) ≤ hi - lo ∧
    2 * (hi - (midpoint lo hi + 1)) ≤ hi - lo := by
  unfold midpoint
  omega

theorem safe_midpoint {lo hi : Nat} (more : lo < hi) (fits : hi < 2^63) :
    hi - lo < 2^63 ∧ midpoint lo hi + 1 < 2^63 ∧
    midpoint lo hi = (lo + hi) / 2 := by
  unfold midpoint
  omega

/-- `n` is the actual length of the snapshot. An attempted out-of-bounds
probe fails, as does needing more than the supplied number of probes. -/
def upper (key : Nat → Int) (pos : Int) (n : Nat) : Nat → Nat → Nat → Option Nat
  | 0, lo, hi => if lo < hi then none else some lo
  | fuel+1, lo, hi =>
      if lo < hi then
        let mid := midpoint lo hi
        if mid < n then
          if key mid ≤ pos then upper key pos n fuel (mid+1) hi
          else upper key pos n fuel lo mid
        else none
      else some lo

/-- Linear reference. The most recent start at or before pos wins.
Zero means there is no preceding start. -/
def scan (key : Nat → Int) (pos : Int) : Nat → Nat
  | 0 => 0
  | i+1 => if key i ≤ pos then i+1 else scan key pos i

def Sorted (key : Nat → Int) (n : Nat) :=
  ∀ i j, i ≤ j → j < n → key i ≤ key j

theorem boundary (key : Nat → Int) (pos : Int) (n : Nat) (order : Sorted key n) :
    scan key pos n ≤ n ∧ ∀ i, i < n → (key i ≤ pos ↔ i < scan key pos n) := by
  induction n with
  | zero => simp [scan]
  | succ k ih =>
    have prev := ih (fun i j ij h => order i j ij (by omega))
    rw [scan]
    split
    · refine ⟨Nat.le_refl _, fun i h => ?_⟩
      have := order i k (by omega) (by omega)
      omega
    · refine ⟨by omega, fun i h => ?_⟩
      by_cases same : i = k
      · subst i
        omega
      exact prev.2 i (by omega)

theorem search (key : Nat → Int) (pos : Int) (n : Nat) (order : Sorted key n)
    (fuel lo hi : Nat) (start : lo ≤ scan key pos n) (stop : scan key pos n ≤ hi)
    (inside : hi ≤ n) (enough : hi - lo < 2^fuel) :
    upper key pos n fuel lo hi = some (scan key pos n) := by
  induction fuel generalizing lo hi with
  | zero =>
    simp only [Nat.pow_zero] at enough
    rw [upper, if_neg (by omega), show lo = scan key pos n by omega]
  | succ fuel ih =>
    rw [upper]
    by_cases more : lo < hi
    · have half := halves more
      have valid : midpoint lo hi < n := by omega
      have side := (boundary key pos n order).2 _ valid
      rw [Nat.pow_succ] at enough
      simp only [if_pos more, if_pos valid]
      split <;> exact ih _ _ (by omega) (by omega) (by omega) (by omega)
    · rw [if_neg more, show lo = scan key pos n by omega]

theorem exact_lookup (key : Nat → Int) (pos : Int) (n fuel : Nat)
    (order : Sorted key n) (enough : n < 2^fuel) :
    upper key pos n fuel 0 n = some (scan key pos n) :=
  search key pos n order fuel 0 n (Nat.zero_le _) (boundary key pos n order).1 (Nat.le_refl n)
    (by simpa using enough)

/-- The browser demo uses strict comparison. Rewrite its branch in
mathematical integers, without subtracting from the runtime query. -/
def lower (key : Nat → Int) (query : Int) (n : Nat) : Nat → Nat → Nat → Option Nat
  | 0, lo, hi => if lo < hi then none else some lo
  | fuel+1, lo, hi =>
      if lo < hi then
        let mid := midpoint lo hi
        if mid < n then
          if key mid < query then lower key query n fuel (mid+1) hi
          else lower key query n fuel lo mid
        else none
      else some lo

theorem compare_strict (key : Nat → Int) (query : Int) (n fuel lo hi : Nat) :
    lower key query n fuel lo hi = upper key (query - 1) n fuel lo hi := by
  induction fuel generalizing lo hi with
  | zero => rfl
  | succ fuel ih =>
    have strict : ∀ i, key i < query ↔ key i ≤ query - 1 := fun _ => by omega
    simp only [lower, upper, strict, ih]

theorem insertion_point (key : Nat → Int) (query : Int) (n fuel : Nat)
    (order : Sorted key n) (enough : n < 2^fuel) :
    ∃ p, lower key query n fuel 0 n = some p ∧ p ≤ n ∧
      (∀ i, i < p → key i < query) ∧ (∀ i, p ≤ i → i < n → query ≤ key i) := by
  obtain ⟨small, side⟩ := boundary key (query - 1) n order
  refine ⟨scan key (query - 1) n, ?_, small, ?_, ?_⟩
  · rw [compare_strict, exact_lookup key _ _ _ order enough]
  · intro i before
    have := (side i (by omega)).2 before
    omega
  · intro i after inside
    have := side i inside
    omega

structure Span where
  first : Int
  last : Int
  dest : Int
  limit : Int

def project (s : Span) (pos : Int) :=
  if pos ≥ s.last then s.limit + (pos - s.last)
  else if pos - s.first ≥ s.limit - s.dest then s.limit
  else s.dest + (pos - s.first)

theorem clamped (s : Span) (pos : Int) (ordered : s.dest ≤ s.limit)
    (start : s.first ≤ pos) (finish : pos ≤ s.last) :
    s.dest ≤ project s pos ∧ project s pos ≤ s.limit ∧
    (pos < s.last → project s pos = min (s.dest + (pos - s.first)) s.limit) ∧
    (pos = s.last → project s pos = s.limit) := by
  unfold project
  split <;> first | omega | split <;> omega

def locate (get : Nat → Span) (n : Nat) (pos : Int) : Nat → Option Int
  | 0 => some pos
  | i+1 => if i < n then some (project (get i) pos) else none

theorem cursor (get : Nat → Span) (pos : Int) (n fuel : Nat)
    (order : Sorted (fun i => (get i).first) n) (enough : n < 2^fuel) :
    let key := fun i => (get i).first
    (upper key pos n fuel 0 n).bind (locate get n pos) =
      some (match scan key pos n with
        | 0 => pos
        | i+1 => project (get i) pos) := by
  intro key
  have small := (boundary key pos n order).1
  rw [exact_lookup _ _ _ _ order enough, Option.bind_some]
  cases e : scan key pos n with
  | zero => rfl
  | succ i => simp [locate, show i < n by omega]

open RustSlots RustSlots.Op

def countCall (id ty : Int) : Int :=
  if id = 337 ∧ 0 ≤ ty ∧ ty < 10000 then 1 else 0

def code : List Op :=
  [enterPair, arg, lit 337, Op.eq, dup, ifZero 4, popTop, argTwo, lit 0, Op.ge,
   dup, ifZero 4, popTop, argTwo, lit 10000, Op.lt, ret, endFn]

set_option maxRecDepth 4096 in
theorem decision (id ty : Int) :
    runWith id ty 0 18 code [] = .returned (countCall id ty) := by
  by_cases hit : id = 337
  · subst id
    by_cases lo : 0 ≤ ty <;> by_cases hi : ty < 10000 <;>
      simp [runWith, code, countCall, lo, hi]
  · simp [runWith, code, countCall, hit]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (id ty : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (runWith id.toInt ty.toInt 0 18 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (id ty : Word) :
    evaluate cpu l image id ty = some (.returned (countCall id.toInt ty.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (id ty : Word) : evaluate cpu l image id ty = none := by
  simp [evaluate, bad]

end Axiom.Native.Indexing
