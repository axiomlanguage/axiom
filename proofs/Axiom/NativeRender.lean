import Axiom.NativeNamedRecords
import Axiom.NativePacked

/-!
# Rendering a checked project

The model takes the sequence of byte requests from parts.ax and render-text.ax,
including any prefix before a syntax failure. It models the writes of renderByte
and the final loop in destinations.ax. Verified instructions are dead in this
phase. Parser scratch is separate, and no other writer touches cell 75 or the
output buffer. A failed guard stops the render. Observations cover the rendered
bytes, excluding diagnostics, OS I/O failures and machine faults.

The later lemmas assume valid token boundaries, resolved descriptor identities
and terminating scans of the supplied tables. They cover local arithmetic and
selection rules. They do not verify parsing, expansion or generated assembly.
-/

namespace Axiom.Native.Render

structure Buffer where
  mem : Memory
  pos : Nat

def initial (m : Memory) : Buffer := ⟨written m 75 400000#64, 400000⟩

def Sound (b : Buffer) : Prop :=
  400000 ≤ b.pos ∧ b.pos ≤ 940000 ∧ (b.mem 75).toNat = b.pos

def push (b : Buffer) (c : Int) : Buffer :=
  ⟨written (written b.mem b.pos (BitVec.ofNat 64 c.toNat)) 75
    (BitVec.ofNat 64 (b.pos + 1)), b.pos + 1⟩

abbrev Allowed (p : Nat) (c : Int) := 400000 ≤ p ∧ p < 940000 ∧ 1 ≤ c ∧ c ≤ 255

/-- Retain the partial memory even on rejection. -/
def feed (b : Buffer) : List Int → Buffer × Bool
  | [] => (b, true)
  | c :: cs => if Allowed b.pos c then feed (push b c) cs else (b, false)

theorem push_sound {b : Buffer} {c : Int} (h : Allowed b.pos c) :
    Sound (push b c) ∧ ((push b c).mem b.pos).toNat = c.toNat := by
  unfold Allowed at h
  have ne : b.pos ≠ 75 := by omega
  simp only [Sound, push, written, if_true, if_neg ne, BitVec.toNat_ofNat]
  omega

theorem initial_sound (m : Memory) : Sound (initial m) := by
  simp [Sound, initial, written]

theorem feed_frame (b : Buffer) (cs : List Int) (hb : Sound b) :
    Sound (feed b cs).1 ∧ b.pos ≤ (feed b cs).1.pos ∧
    ∀ k, k ≠ 75 → (k < b.pos ∨ 940000 ≤ k) → (feed b cs).1.mem k = b.mem k := by
  induction cs generalizing b with
  | nil => exact ⟨hb, Nat.le_refl _, fun _ _ _ => rfl⟩
  | cons c cs ih =>
    rw [feed]
    split
    · next h =>
      obtain ⟨ok, grows, outside⟩ := ih (push b c) (push_sound h).1
      refine ⟨ok, Nat.le_trans (Nat.le_succ _) grows, ?_⟩
      intro k reg other
      rw [outside k reg (by simp only [push]; omega)]
      have ne : k ≠ b.pos := by unfold Allowed at h; omega
      simp [push, written, reg, ne]
    · exact ⟨hb, Nat.le_refl _, fun _ _ _ => rfl⟩

/-- The packed program, signature and record tables, and upper project tables
are all outside the writes, even when the final request overflows. -/
theorem preserved (m : Memory) (cs : List Int) :
    let out := (feed (initial m) cs).1.mem
    (∀ k, 1024 ≤ k → (k < 400000 ∨ 940000 ≤ k) → out k = m k) ∧
    ∀ p, 1024 ≤ p → p ≤ 1941021 → Packed.sourceByte out p = Packed.sourceByte m p := by
  have same : ∀ k, 1024 ≤ k → (k < 400000 ∨ 940000 ≤ k) →
      (feed (initial m) cs).1.mem k = m k := by
    intro k lo far
    have ne : k ≠ 75 := by omega
    rw [(feed_frame _ cs (initial_sound m)).2.2 k ne far]
    simp [initial, written, ne]
  refine ⟨same, ?_⟩
  intro p lo hi
  obtain ⟨a, b, _⟩ := Packed.access_bounds p ⟨lo, hi⟩
  simp only [Packed.sourceByte, if_neg (by omega : ¬ p < 1024),
    same (sourceCell p) (by omega) (Or.inr (by omega))]

theorem feed_accepts (b : Buffer) (cs : List Int) (hb : Sound b) :
    (feed b cs).2 = true ↔ b.pos + cs.length ≤ 940000 ∧ ∀ c ∈ cs, 1 ≤ c ∧ c ≤ 255 := by
  induction cs generalizing b with
  | nil => simp [feed, hb.2.1]
  | cons c cs ih =>
    rw [feed]
    split
    · next h =>
      rw [ih _ (push_sound h).1]
      simp only [push, List.length_cons, List.forall_mem_cons]
      unfold Allowed at h
      grind
    · next h =>
      simp only [List.length_cons, List.forall_mem_cons]
      unfold Allowed at h
      unfold Sound at hb
      grind

/-- Reading back the actual cells, from the oldest byte to the newest. -/
def flush (m : Memory) (p : Nat) : Nat → List Int
  | 0 => []
  | n + 1 => (m p).toNat :: flush m (p + 1) n

theorem feed_exact (b : Buffer) (cs : List Int) (ok : (feed b cs).2 = true) :
    (feed b cs).1.pos = b.pos + cs.length ∧
    flush (feed b cs).1.mem b.pos cs.length = cs := by
  induction cs generalizing b with
  | nil => exact ⟨rfl, rfl⟩
  | cons c cs ih =>
    rw [feed] at ok ⊢
    split at ok
    · next h =>
      rw [if_pos h]
      obtain ⟨valid, byte⟩ := push_sound h
      obtain ⟨len, rest⟩ := ih (push b c) ok
      have prev := (feed_frame _ cs valid).2.2 b.pos
        (by unfold Allowed at h; omega) (Or.inl (Nat.lt_succ_self _))
      change flush _ (b.pos + 1) _ = _ at rest
      change (feed (push b c) cs).1.pos = b.pos + 1 + cs.length at len
      rw [List.length_cons, flush, prev, byte, rest]
      unfold Allowed at h
      exact ⟨by omega, by congr 1; omega⟩
    · contradiction

/-- A completed expansion adds one mandatory LF. A syntax error may leave
a prefix in scratch but never reaches the publication loop. -/
def publish (m : Memory) (xs : List Int) (complete : Bool) : Option (List Int) :=
  let r := feed (initial m) (if complete then xs ++ [10] else xs)
  if complete && r.2 then some (flush r.1.mem 400000 (r.1.pos - 400000)) else none

theorem transaction (m : Memory) (xs : List Int) (complete : Bool) (out : List Int) :
    publish m xs complete = some out ↔
      complete = true ∧ xs.length < 540000 ∧ (∀ c ∈ xs, 1 ≤ c ∧ c ≤ 255) ∧ out = xs ++ [10] := by
  cases complete with
  | false => simp [publish]
  | true =>
    have accepts : (feed (initial m) (xs ++ [10])).2 = true ↔
        xs.length < 540000 ∧ ∀ c ∈ xs, 1 ≤ c ∧ c ≤ 255 := by
      rw [feed_accepts _ _ (initial_sound m)]
      rw [List.forall_mem_append]
      simp [initial]
      grind
    simp only [publish, if_true, Bool.true_and, true_and]
    split
    · next h =>
      obtain ⟨len, read⟩ := feed_exact _ _ h
      simp only [initial] at len read ⊢
      rw [len, Nat.add_sub_cancel_left, read, Option.some.injEq]
      exact ⟨fun e => ⟨(accepts.mp h).1, (accepts.mp h).2, e.symm⟩, fun a => a.2.2.symm⟩
    · next h =>
      have fail := mt accepts.mpr h
      simp only [reduceCtorEq, false_iff]
      exact fun a => fail ⟨a.1, a.2.1⟩

/- Packed spans and triple-quoted boundary lines. -/

def span (first last : Nat) := first * 2000000 + last

theorem span_exact {first last : Nat} (lo : 1024 ≤ first) (ordered : first < last)
    (hi : last ≤ 1941020) :
    0 < span first last ∧ span first last < 2^63 ∧
    span first last / 2000000 = first ∧ span first last % 2000000 = last ∧
    first + 2 ≤ 1941021 := by
  unfold span
  omega

/-- For a complete quoted token, the first lookahead in taggedWidth and
the CRLF lookahead even after the final body byte stay inside packed storage. -/
theorem quoted_reads {quote stop width p : Nat} (lo : 1024 ≤ quote)
    (hi : stop ≤ 1941020) (kind : width = 1 ∨ width = 3)
    (full : quote + 2 * width ≤ stop)
    (read : (quote ≤ p ∧ p ≤ quote + 2) ∨ (quote + width ≤ p ∧ p ≤ stop - width)) :
    quote + width ≤ stop - width ∧ 1024 ≤ p ∧ p ≤ 1941021 ∧
    1552000 ≤ sourceCell p ∧ sourceCell p < 1940000 := by
  obtain ⟨a, b, _⟩ := Packed.access_bounds p (by omega)
  omega

structure Block where
  start : Nat
  limit : Nat
  skip : Nat

def Bounds (first last : Nat) (b : Block) :=
  first ≤ b.start ∧ b.start ≤ b.limit ∧ b.limit ≤ last ∧ b.skip ≤ last

/-- One successful iteration of renderBlock after scanning whitespace and
the rest of the line. The stop offset is at LF or the exclusive body end. -/
def line (first last origin stop indent : Nat) (blank : Bool) (b : Block) : Block :=
  let start := if blank ∧ origin = first ∧ stop < last then stop + 1 else b.start
  let limit := if blank ∧ stop = last then
      (if origin > start then origin - 1 else origin) else b.limit
  ⟨start, limit, if ¬blank ∧ indent < b.skip then indent else b.skip⟩

def Scanning (first last p : Nat) (b : Block) :=
  Bounds first last b ∧ b.start ≤ p ∧ (p ≤ last → b.limit = last) ∧ p ≤ last + 1

inductive Lines (first last : Nat) : Nat → Block → Prop where
  | start (ordered : first ≤ last) : Lines first last first ⟨first, last, last⟩
  | scan {origin stop indent b} (prev : Lines first last origin b)
      (order : origin + indent ≤ stop) (endLine : stop ≤ last) (blank : Bool) :
      Lines first last (stop + 1) (line first last origin stop indent blank b)

theorem line_bounds {first last p : Nat} {b : Block} (read : Lines first last p b) :
    Scanning first last p b := by
  induction read with
  | start => simp [Scanning, Bounds]; omega
  | scan _ _ _ _ ih =>
    simp only [Scanning, Bounds, line] at *
    grind

def encode (b : Block) := span (span b.start b.limit) b.skip

theorem triple_exact {first last : Nat} {b : Block} (hi : last ≤ 1941020)
    (done : Lines first last (last + 1) b) :
    Bounds first last b ∧ encode b < 2^63 ∧
    encode b / 4000000000000 = b.start ∧
    encode b / 2000000 % 2000000 = b.limit ∧ encode b % 2000000 = b.skip := by
  have bounds := (line_bounds done).1
  refine ⟨bounds, ?_⟩
  unfold Bounds at bounds
  unfold encode span
  omega

/-- Any prefix of the guarded indentation loop remains in the body, even
if the minimum is the original exclusive end on an entirely blank block. -/
inductive Trim (start stop skip : Nat) : Nat → Prop where
  | init (order : start ≤ stop) : Trim start stop skip start
  | step {p} (prev : Trim start stop skip p) (more : p < stop) (left : p - start < skip) :
      Trim start stop skip (p + 1)

theorem trim_range {start stop skip p : Nat} (trimmed : Trim start stop skip p) :
    start ≤ p ∧ p ≤ stop ∧ p - start ≤ skip := by
  induction trimmed <;> omega

/- recordSpace(3) for templates and recordSpace(1) for temporary field names. -/

theorem template_storage {cursor slot next : Nat}
    (ok : Record.Named.allocate cursor 3 = some (slot, next)) :
    348305 ≤ slot ∧ slot + 2 < 350000 ∧ cursor ≤ slot ∧ next = slot + 3 := by
  have := Record.Named.allocated ok
  omega

theorem property_storage {cursor slot next : Nat}
    (ok : Record.Named.allocate cursor 1 = some (slot, next))
    (m : Memory) (key : Word) :
    348305 ≤ slot ∧ slot < 350000 ∧ next = slot + 1 ∧
    ∀ k, k < cursor ∨ 350000 ≤ k → written m slot key k = m k := by
  have := Record.Named.allocated ok
  refine ⟨by omega, by omega, by omega, ?_⟩
  intro k outside
  exact if_neg (by omega)

/- Root and destination selection. -/

abbrev Table := List (Nat × Nat)

def lookup (key : Nat) : Table → Nat
  | [] => 0
  | (ty, body) :: older => if ty = key then body else lookup key older

/-- The empty table is the intermediate initial state. Each insertion passes
the duplicate test and stores a nonzero source span. Field uses key zero. -/
inductive Built : Table → Prop where
  | empty : Built []
  | add {ty body older} (prev : Built older) (free : lookup ty older = 0)
      (positive : 0 < body) : Built ((ty, body) :: older)

theorem lookup_exact {t : Table} (ok : Built t) (key body : Nat) :
    (key, body) ∈ t ↔ 0 < body ∧ lookup key t = body := by
  induction ok with
  | empty => simp [lookup]; omega
  | @add ty value older _ free pos ih =>
    by_cases eq : ty = key
    · subst ty
      simp [lookup, ih, free]
      grind
    · simp [lookup, ih, eq, Ne.symm eq]

theorem unique_body {t : Table} {key a b : Nat} (ok : Built t)
    (ha : (key, a) ∈ t) (hb : (key, b) ∈ t) :
    a = b ∧ lookup key t ≠ 0 := by
  have := (lookup_exact ok key a).mp ha
  have := (lookup_exact ok key b).mp hb
  omega

theorem fresh_template {t : Table} (ok : Built t) (key : Nat) :
    lookup key t = 0 ↔ ∀ body, (key, body) ∉ t := by
  simp only [lookup_exact ok]
  constructor
  · intro h body
    omega
  · intro h
    specialize h (lookup key t)
    omega

/-- One signature row in increasing identifier order. The fourth offset
is the scope of a structure or the name span of a record. -/
structure Row where
  id : Nat
  kind : Int
  owner : Nat
  ty : Nat
  fourth : Nat
  templates : Table

def root (r : Row) : Bool :=
  decide (r.owner = 1985200 ∧
    ((r.kind = -22 ∧ r.fourth = 0) ∨ (r.kind = -10 ∧ r.fourth > 0)))

def destination (ty : Nat) (r : Row) : Bool :=
  decide (r.kind = -21 ∧ lookup ty r.templates ≠ 0)

/-- Both scans stop with failure on the second match. -/
def scan (keep : Row → Bool) (found : Option Row) : List Row → Option Row
  | [] => found
  | r :: rs =>
    if keep r then
      match found with
      | none => scan keep (some r) rs
      | some _ => none
    else scan keep found rs

theorem scan_exact (keep : Row → Bool) (found : Option Row) (rows : List Row) (r : Row) :
    scan keep found rows = some r ↔ found.toList ++ rows.filter keep = [r] := by
  induction rows generalizing found with
  | nil => cases found <;> simp [scan]
  | cons x xs ih =>
    cases h : keep x <;> cases found <;> simp [scan, h, ih]

def select (rows : List Row) : Option (Row × Row) := do
  let subject ← scan root none rows
  let dest ← scan (destination subject.ty) none rows
  return (subject, dest)

theorem select_exact (rows : List Row) (subject dest : Row) :
    select rows = some (subject, dest) ↔
      rows.filter root = [subject] ∧ rows.filter (destination subject.ty) = [dest] := by
  have single (test : Row → Bool) (x : Row) :
      scan test none rows = some x ↔ rows.filter test = [x] := by
    simpa using scan_exact test none rows x
  rw [← single, ← single]
  unfold select
  cases scan root none rows with
  | none => simp
  | some r =>
    simp only [Option.some.injEq]
    cases h : scan (destination r.ty) none rows <;> simp <;> grind

theorem reject_ambiguous :
    let s : Row := ⟨364, -22, 1985200, 375, 0, []⟩
    let r : Row := ⟨365, -10, 1985200, 375, span 1400 1403, []⟩
    let d : Row := ⟨366, -21, 1985208, 0, 0, [(375, span 1350 1360)]⟩
    select [s, d] = some (s, d) ∧ select [r, d] = some (r, d) ∧
    select [s, r, d] = none ∧ select [s] = none ∧
    select [s, d, { d with id := 367 }] = none := by
  exact ⟨rfl, rfl, rfl, rfl, rfl⟩

/- An explicit file and optional destination name only narrow the
second scan. The first scan must still find one unique entry. Assume
the mapping of rows to declared names is faithful to the snapshot. -/
def requested (ty owner : Nat) (name : Row → String) (wanted : Option String)
    (r : Row) : Bool :=
  destination ty r && r.owner == owner && wanted.all (· == name r)

theorem requested_exact (ty owner : Nat) (name : Row → String) (wanted : Option String)
    (rows : List Row) (r : Row) :
    scan (requested ty owner name wanted) none rows = some r ↔
      rows.filter (requested ty owner name wanted) = [r] := by
  simpa using scan_exact (requested ty owner name wanted) none rows r

theorem requested_owner {ty owner : Nat} {name : Row → String} {wanted : Option String}
    {rows : List Row} {r : Row}
    (h : scan (requested ty owner name wanted) none rows = some r) :
    r ∈ rows ∧ r.kind = -21 ∧ lookup ty r.templates ≠ 0 ∧ r.owner = owner ∧
    ∀ s, wanted = some s → name r = s := by
  have eq := (requested_exact _ _ _ _ _ _).mp h
  have hit : r ∈ rows.filter (requested ty owner name wanted) := by simp [eq]
  cases wanted <;> simp [requested, destination] at hit ⊢ <;> grind

theorem ambiguous_names :
    let a : Row := ⟨371, -21, 1985208, 0, 0, [(375, span 1350 1360)]⟩
    let b := { a with id := 372 }
    let names := fun r : Row => if r.id = 371 then "Html" else "SwiftUI"
    let choose := fun owner key => scan (requested 375 owner names key) none [a, b]
    choose 1985208 none = none ∧ choose 1985208 (some "SwiftUI") = some b ∧
    choose 1985200 (some "Html") = none ∧ choose 1985208 (some "Other") = none := by
  exact ⟨rfl, rfl, rfl, rfl⟩

end Axiom.Native.Render
