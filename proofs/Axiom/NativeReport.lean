import Axiom.NativeIssueIndex

/-!
# Workspace report positions

Model the byte loop in `deltaUnits` and the single-row checkpoint cache.
Offsets in a row's byte list are relative to its first structural byte.
Only a scalar boundary in a validated UTF-8 row gives a UTF-16 position.
Intermediate sums and cache entries work even at cuts inside a scalar.
We assume a stable source during each scan and a reset on replacement.
Token boundaries, origin labels for converted rows and JSON output are
outside this model.
-/

namespace Axiom.Native.Report

abbrev Bytes := List UInt8

def weight (b : UInt8) : Nat :=
  (if b.toNat < 128 ∨ 192 ≤ b.toNat then 1 else 0) +
  (if 240 ≤ b.toNat then 1 else 0)

def deltaUnits (bs : Bytes) : Nat := (bs.map weight).sum
def units (bs : Bytes) (n : Nat) := deltaUnits (bs.take n)
def scan (bs : Bytes) (lo hi : Nat) := deltaUnits ((bs.drop lo).take (hi - lo))

theorem append (a b : Bytes) : deltaUnits (a ++ b) = deltaUnits a + deltaUnits b := by
  simp [deltaUnits, List.sum_append]

theorem cut (bs : Bytes) (lo hi : Nat) (ord : lo ≤ hi) :
    units bs lo + scan bs lo hi = units bs hi := by
  unfold units scan
  rw [← append, ← List.take_add, Nat.add_sub_of_le ord]

theorem split_scan (bs : Bytes) (lo mid hi : Nat) (left : lo ≤ mid) (right : mid ≤ hi) :
    scan bs lo mid + scan bs mid hi = scan bs lo hi := by
  have := cut bs lo mid left
  have := cut bs mid hi right
  have := cut bs lo hi (Nat.le_trans left right)
  omega

theorem bounded (bs : Bytes) (n : Nat) : units bs n ≤ 2 * n := by
  have bound (xs : Bytes) : deltaUnits xs ≤ 2 * xs.length := by
    induction xs with
    | nil => decide
    | cons b xs ih =>
      have small : weight b ≤ 2 := by unfold weight; split <;> split <;> decide
      simp only [deltaUnits, List.map_cons, List.sum_cons, List.length_cons] at *
      omega
  have := bound (bs.take n)
  rw [List.length_take] at this
  unfold units
  omega

def encode (xs : List Char) : Bytes := xs.flatMap String.utf8EncodeChar
def width (c : Char) : Nat := if c.toNat ≤ 65535 then 1 else 2
def utf16 (xs : List Char) : Nat := (xs.map width).sum

private theorem byte_cases (n : Nat) (small : n < 256) :
    weight (UInt8.ofNat n) =
      (if n < 128 ∨ 192 ≤ n then 1 else 0) + (if 240 ≤ n then 1 else 0) := by
  simp only [weight, UInt8.toNat_ofNat', Nat.mod_eq_of_lt (show n < 2^8 from small)]

private theorem continuation (n : Nat) :
    weight (UInt8.ofNat (n % 64 + 128)) = 0 := by
  rw [byte_cases _ (by omega)]
  split <;> split <;> omega

/-- A Lean Char excludes surrogates. A scalar above U+FFFF contributes
two UTF-16 code units, both charged to the first UTF-8 byte. -/
theorem scalar (c : Char) :
    deltaUnits (String.utf8EncodeChar c) = width c ∧
    width c ≤ (String.utf8EncodeChar c).length := by
  simp only [String.utf8EncodeChar, width, Char.toNat]
  split
  · simp only [deltaUnits, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
      List.length_cons, List.length_nil]
    rw [byte_cases _ (by omega)]
    repeat' first | omega | split
  · split
    · simp only [deltaUnits, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
        List.length_cons, List.length_nil, continuation]
      rw [byte_cases _ (by omega)]
      repeat' first | omega | split
    · split <;>
        simp only [deltaUnits, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil,
          List.length_cons, List.length_nil, continuation] <;>
        rw [byte_cases _ (by omega)] <;> repeat' first | omega | split

theorem encoding (xs : List Char) :
    deltaUnits (encode xs) = utf16 xs ∧ utf16 xs ≤ (encode xs).length := by
  induction xs with
  | nil => exact ⟨rfl, Nat.le_refl _⟩
  | cons c xs ih =>
    change deltaUnits (String.utf8EncodeChar c ++ encode xs) = width c + utf16 xs ∧
      width c + utf16 xs ≤ (String.utf8EncodeChar c ++ encode xs).length
    rw [append, (scalar c).1, ih.1, List.length_append]
    exact ⟨rfl, Nat.add_le_add (scalar c).2 ih.2⟩

/-- No assumption about which scalar a 4096-byte checkpoint may split. -/
theorem boundary (before after : List Char) :
    units (encode (before ++ after)) (encode before).length = utf16 before := by
  unfold units encode
  rw [List.flatMap_append, List.take_left]
  exact (encoding before).1

theorem span (a b c : List Char) :
    scan (encode (a ++ b ++ c)) (encode a).length (encode (a ++ b)).length = utf16 b := by
  have bound : (encode a).length ≤ (encode (a ++ b)).length := by
    simp [encode, List.flatMap_append]
  have eq := cut (encode (a ++ b ++ c)) _ _ bound
  rw [boundary (a ++ b) c, List.append_assoc a b c, boundary a (b ++ c)] at eq
  rw [List.append_assoc]
  simp only [utf16, List.map_append, List.sum_append] at eq ⊢
  omega

/- `reportUnits` in compiler/workspace-report.ax. Byte slices and
checkpoint contents are relative, storage and requests are absolute. -/

def block (pos first : Nat) := (pos - first) / 4096
def edge (i : Nat) := i * 4096
def addr (i : Nat) := 2096604 + i

structure Row where
  key : Nat
  first : Nat
  bytes : Bytes

def allowed (r : Row) (p : Nat) : Prop :=
  1 ≤ r.first ∧ r.first ≤ p ∧ p ≤ r.first + r.bytes.length ∧ p ≤ 1939997

theorem guard_exact (first pos last : Int) :
    ¬(first < 1 ∨ pos < first ∨ pos > last ∨ pos > 1939997) ↔
      1 ≤ first ∧ first ≤ pos ∧ pos ≤ last ∧ pos ≤ 1939997 ∧
      0 ≤ pos - first ∧ pos - first ≤ 1939996 := by omega

theorem block_bounds (r : Row) (p : Nat) (legal : allowed r p) :
    let n := block p r.first
    n ≤ 473 ∧ r.first + edge n ≤ p ∧ p - (r.first + edge n) < 4096 ∧
    edge n ≤ r.bytes.length ∧ p - r.first ≤ 1939996 ∧
    ∀ i < n, r.first + edge i + 4096 = r.first + edge (i + 1) ∧
      r.first + edge i + 4096 ≤ p := by
  unfold allowed at legal
  simp only [block, edge]
  exact ⟨by omega, by omega, by omega, by omega, by omega, fun i h => ⟨by omega, by omega⟩⟩

/-- The last entry is reachable. Neither the two control cells nor any
checkpoint can overlap a field of the issue index. -/
theorem separated (i : Nat) (bound : i ≤ 473) (p : Nat) (valid : p < IssueIndex.size)
    (f : Fin 4) :
    2048518 < 2048519 ∧ 2048519 < IssueIndex.addr p + f.val ∧
    IssueIndex.addr p + f.val < addr i ∧ 2096604 ≤ addr i ∧ addr i ≤ 2097077 ∧
    addr (block 1939997 1) = 2097077 := by
  have := IssueIndex.slot_bounds p valid f
  unfold IssueIndex.start at this
  unfold addr block
  omega

theorem address (i : Nat) (bound : i ≤ 473) (t : Target) (base : Word)
    (fits : Storage.Fits .extended base) :
    (Storage.address .extended t base (BitVec.ofNat 64 (addr i))).map BitVec.toNat =
      some (base.toNat + addr i * 8) ∧
    base.toNat + addr i * 8 + 7 < base.toNat + Storage.bytes .extended := by
  exact Storage.indexed .extended t base fits _ (by simp only [Storage.words, addr]; omega)

abbrev Cells := Nat → Nat

structure Cache where
  row : Nat       -- 2048518
  high : Nat      -- 2048519
  cells : Cells   -- checkpoint storage, indexed by physical cell

def write (cells : Cells) (i x : Nat) : Cells := fun k =>
  if k = addr i then x else cells k

/-- Clearing only the row invalidates even a cache with stale totals. -/
def invalidate (c : Cache) : Cache := { c with row := 0 }

def prepare (r : Row) (c : Cache) : Cache :=
  if c.row = r.key then c else ⟨r.key, 0, write c.cells 0 0⟩

def Exact (bs : Bytes) (cells : Cells) (high : Nat) :=
  ∀ i ≤ high, cells (addr i) = units bs (edge i)

def Current (r : Row) (c : Cache) :=
  c.row = r.key ∧ c.high ≤ 473 ∧ edge c.high ≤ r.bytes.length ∧ Exact r.bytes c.cells c.high

def Ready (r : Row) (c : Cache) := c.row = r.key → Current r c

theorem reset (r : Row) (key : r.key ≠ 0) (c : Cache) : Ready r (invalidate c) := by
  exact fun eq => False.elim (key eq.symm)

theorem prepared (r : Row) (c : Cache) (ok : Ready r c) : Current r (prepare r c) := by
  unfold prepare
  split
  · exact ok ‹_›
  · simp only [Current, Exact]
    refine ⟨trivial, Nat.zero_le _, Nat.zero_le _, ?_⟩
    intro i h
    have : i = 0 := Nat.eq_zero_of_le_zero h
    subst i
    rfl

/-- The recursive call is the state after i iterations. One more
iteration reads the preceding checkpoint and exactly one full block. -/
def fill (bs : Bytes) (cells : Cells) (start : Nat) : Nat → Cells
  | 0 => cells
  | steps + 1 =>
    let prior := fill bs cells start steps
    let i := start + steps
    let total := prior (addr i) + scan bs (edge i) (edge (i + 1))
    write prior (i + 1) total

theorem fill_exact (bs : Bytes) (cells : Cells) (start steps : Nat)
    (ok : Exact bs cells start) : Exact bs (fill bs cells start steps) (start + steps) := by
  induction steps with
  | zero => exact ok
  | succ j ih =>
    intro i bound
    simp only [fill, write]
    split
    · rename_i eq
      have : i = start + j + 1 := by unfold addr at eq; omega
      rw [this, ih _ (Nat.le_refl _), cut _ _ _ (by unfold edge; omega)]
    · rename_i ne
      exact ih _ (by unfold addr at ne; omega)

theorem fill_preserves (bs : Bytes) (cells : Cells) (start steps k : Nat)
    (outside : k ≤ addr start ∨ addr (start + steps) < k) :
    fill bs cells start steps k = cells k := by
  induction steps with
  | zero => rfl
  | succ j ih =>
    unfold addr at outside
    simp only [fill, write]
    rw [if_neg (by unfold addr; omega)]
    exact ih (by unfold addr; omega)

theorem step_bound (bs : Bytes) (cells : Cells) (i : Nat) (ok : Exact bs cells i)
    (next : i < 473) :
    let total := cells (addr i) + scan bs (edge i) (edge (i + 1))
    total = units bs (edge (i + 1)) ∧ total < 2^63 ∧ addr (i + 1) ≤ 2097077 := by
  have eq := cut bs (edge i) (edge (i + 1)) (by unfold edge; omega)
  have bound := bounded bs (edge (i + 1))
  simp only [ok i (Nat.le_refl i), eq]
  refine ⟨trivial, ?_⟩
  unfold edge addr at *
  omega

def grow (bs : Bytes) (c : Cache) (n : Nat) : Cache :=
  let count := n - c.high
  { c with high := c.high + count, cells := fill bs c.cells c.high count }

/-- Each retained checkpoint survives a later request. The high mark
moves only to the block containing the requested byte. -/
theorem grow_exact (r : Row) (c : Cache) (ok : Current r c) (n : Nat)
    (small : n ≤ 473) (fits : edge n ≤ r.bytes.length) :
    let next := grow r.bytes c n
    Current r next ∧ next.high = max c.high n ∧
      ∀ k, k ≤ addr c.high ∨ addr n < k → next.cells k = c.cells k := by
  obtain ⟨owner, old, prior, exactAt⟩ := ok
  have extent : edge (c.high + (n - c.high)) ≤ r.bytes.length := by
    by_cases seen : n ≤ c.high
    · rw [Nat.sub_eq_zero_of_le seen, Nat.add_zero]
      exact prior
    · rw [Nat.add_sub_of_le (Nat.le_of_not_ge seen)]
      exact fits
  simp only [grow, Current]
  refine ⟨⟨owner, by omega, extent, fill_exact _ _ _ _ exactAt⟩, by omega, ?_⟩
  intro k outside
  by_cases h : n ≤ c.high
  · rw [Nat.sub_eq_zero_of_le h]
    rfl
  · exact fill_preserves _ _ _ _ _ (by unfold addr at outside ⊢; omega)

/-- A backwards request reads only its own trailing fragment. -/
theorem backward (bs : Bytes) (c : Cache) (n : Nat) (seen : n ≤ c.high) :
    grow bs c n = c := by
  simp [grow, Nat.sub_eq_zero_of_le seen, fill]

/-- After checking `allowed`, return the position and the next cache. -/
def reportUnits (r : Row) (c : Cache) (p : Nat) : Nat × Cache :=
  let n := block p r.first
  let next := grow r.bytes (prepare r c) n
  (next.cells (addr n) + scan r.bytes (edge n) (p - r.first), next)

theorem report_exact (r : Row) (c : Cache) (p : Nat) (legal : allowed r p)
    (ok : Ready r c) :
    let out := reportUnits r c p
    out.1 = units r.bytes (p - r.first) ∧ out.1 ≤ 3879992 ∧ Current r out.2 ∧
    out.2.high = max (prepare r c).high (block p r.first) := by
  obtain ⟨limit, before, _, fits, small, _⟩ := block_bounds r p legal
  obtain ⟨current, high, _⟩ := grow_exact r _ (prepared r c ok) _ limit fits
  have atBlock := current.2.2.2 (block p r.first) (by rw [high]; omega)
  have bound := bounded r.bytes (p - r.first)
  simp only [reportUnits, atBlock, cut r.bytes (edge (block p r.first)) (p - r.first)
    (by omega)]
  exact ⟨trivial, by omega, current, high⟩

theorem frame (r : Row) (c : Cache) (p k : Nat) (legal : allowed r p)
    (ok : Ready r c) (outside : k < 2096604 ∨ 2097077 < k) :
    (reportUnits r c p).2.cells k = c.cells k := by
  obtain ⟨limit, _, _, fits, _⟩ := block_bounds r p legal
  have kept := (grow_exact r _ (prepared r c ok) _ limit fits).2.2 k
  simp only [reportUnits]
  rw [kept (by unfold addr; omega)]
  unfold prepare
  split
  · rfl
  · simp only [write, if_neg (show k ≠ addr 0 by unfold addr; omega)]

theorem row_change (r : Row) (c : Cache) (p : Nat) (legal : allowed r p)
    (other : c.row ≠ r.key) :
    let out := reportUnits r c p
    out.1 = units r.bytes (p - r.first) ∧ Current r out.2 ∧ out.2.high = block p r.first := by
  obtain ⟨same, _, current, high⟩ := report_exact r c p legal (fun eq => (other eq).elim)
  exact ⟨same, current, by simpa [prepare, other] using high⟩

/-- A row replacement may have the same key and arbitrarily different
contents. Clearing 2048518 is sufficient, regardless of stale slots. -/
theorem replacement (r : Row) (key : r.key ≠ 0) (c : Cache) (p : Nat) (legal : allowed r p) :
    let out := reportUnits r (invalidate c) p
    out.1 = units r.bytes (p - r.first) ∧ Current r out.2 ∧ out.2.high = block p r.first :=
  row_change r _ p legal (Ne.symm key)

/-- The caller may ask for any sequence of in-range positions in
one row, including repeats and decreases. -/
def reportMany (r : Row) (c : Cache) : List Nat → List Nat × Cache
  | [] => ([], c)
  | p :: ps =>
    let out := reportUnits r c p
    let rest := reportMany r out.2 ps
    (out.1 :: rest.1, rest.2)

theorem repeated (r : Row) (c : Cache) (ps : List Nat) (ok : Ready r c)
    (legal : ∀ p ∈ ps, allowed r p) :
    let out := reportMany r c ps
    out.1 = ps.map (fun p => units r.bytes (p - r.first)) ∧ Ready r out.2 := by
  induction ps generalizing c with
  | nil => exact ⟨rfl, ok⟩
  | cons p ps ih =>
    obtain ⟨same, _, current, _⟩ := report_exact r c p (legal p (by simp)) ok
    obtain ⟨rest, next⟩ := ih _ (fun _ => current) (fun q inPs => legal q (by simp [inPs]))
    simp only [reportMany, List.map_cons, same, rest]
    exact ⟨trivial, next⟩

theorem scalar_position (r : Row) (c : Cache) (p : Nat) (legal : allowed r p)
    (ok : Ready r c) (before after : List Char) (valid : r.bytes = encode (before ++ after))
    (scalarCut : p - r.first = (encode before).length) :
    (reportUnits r c p).1 = utf16 before ∧
    (reportUnits r c p).1 ≤ p - r.first ∧ (reportUnits r c p).1 ≤ 1939996 := by
  have bound := encoding before
  have range := (block_bounds r p legal).2.2.2.2.1
  rw [(report_exact r c p legal ok).1, valid, scalarCut, boundary]
  exact ⟨rfl, bound.2, by omega⟩

/-- The two calls in `findingStart` share the updated cache. Their
difference counts the exact highlighted text, including an empty span. -/
theorem finding (r : Row) (c : Cache) (p q : Nat) (left : allowed r p)
    (right : allowed r q) (ok : Ready r c) (a b d : List Char)
    (valid : r.bytes = encode (a ++ b ++ d))
    (start : p - r.first = (encode a).length)
    (stop : q - r.first = (encode (a ++ b)).length) :
    let first := reportUnits r c p
    let after := reportUnits r first.2 q
    p ≤ q ∧ first.1 = utf16 a ∧ after.1 = first.1 + utf16 b ∧ after.1 ≤ 1939996 := by
  have high := (report_exact r c p left ok).2.2.1
  have before := (scalar_position r c p left ok a (b ++ d)
    (by rw [valid, List.append_assoc]) start).1
  obtain ⟨total, _, limit⟩ := scalar_position r _ q right (fun _ => high) (a ++ b) d valid stop
  have ord : p ≤ q := by
    have count : (encode a).length ≤ (encode (a ++ b)).length := by
      simp [encode, List.flatMap_append]
    unfold allowed at left right
    omega
  refine ⟨ord, before, ?_, limit⟩
  rw [total, before]
  simp [utf16, List.sum_append]

-- The checkpoint follows the first byte of a four-byte scalar.
#guard scan (encode ['🌀']) 0 1 == 2
#guard scan (encode ['🌀']) 1 4 == 0

private def cacheExample : Bool := Id.run do
  let key := 1985200
  let row : Row := ⟨key, 37, List.replicate 4095 65 ++ encode ['🌀', 'x']⟩
  let initial : Cache := ⟨0, 99, fun _ => 54⟩
  let (answers, c) := reportMany row initial [4137, 37, 4132, 4136, 4136]
  let changed : Row := ⟨key, 37, List.replicate 4100 65⟩
  let different : Row := { changed with key := key + 8 }
  return answers == [4098, 0, 4095, 4097, 4097] &&
    c.high == 1 && c.cells (addr 1) == 4097 && c.cells (addr 2) == 54 &&
    (reportUnits changed (invalidate c) 4137).1 == 4100 &&
    (reportUnits different c 4137).1 == 4100 &&
    -- Reusing the same key without invalidation retains the old lead byte's extra unit.
    (reportUnits changed c 4137).1 != 4100

#guard cacheExample

end Axiom.Native.Report
