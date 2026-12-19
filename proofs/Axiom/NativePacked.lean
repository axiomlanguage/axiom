import Axiom.NativeSource

/-!
# The native scanner's packed source buffer

The model follows the packed path of `compiler/scan.ax` and the cursor
updates of `units.ax`. A finite list models bytes supplied by get before
EOF. Non-source cells are observed only for effects of the packed writes.
The driver separately updates bookkeeping cells and validates UTF-8 and
declarations. These checks, file I/O and the unpacked structural reader
are outside this proof.
-/

namespace Axiom.Native.Packed

abbrev Byte := Fin 256

/-- Vocabulary reads remain direct. The packed path rejects offsets past
the two virtual lookahead bytes before loading any word. -/
def sourceByte (m : Memory) (p : Nat) : Option Nat :=
  if p < 1024 then some (m p).toNat
  else if 1941021 < p then none
  else some ((m (sourceCell p)).toNat / byteScale p % 256)

/-- The read limit is inclusive. The write limit is two bytes earlier. -/
theorem access_bounds (p : Nat) (inside : 1024 ≤ p ∧ p ≤ 1941021) :
    1552000 ≤ sourceCell p ∧ sourceCell p < 1940000 ∧
    p = 1024 + (sourceCell p - 1552000) * 5 + (p - 1024) % 5 := by
  unfold sourceCell
  omega

/-- The five initialized table entries in vocabulary. -/
theorem scale_exact (p : Nat) :
    let lane := (p - 1024) % 5
    byteScale p = (if lane = 0 then 1 else if lane = 1 then 256
                   else if lane = 2 then 65536 else if lane = 3 then 16777216
                   else 4294967296) := by
  have lanes : (p - 1024) % 5 = 0 ∨ (p - 1024) % 5 = 1 ∨
      (p - 1024) % 5 = 2 ∨ (p - 1024) % 5 = 3 ∨ (p - 1024) % 5 = 4 := by omega
  rcases lanes with a | a | a | a | a <;> simp [a, byteScale]

/-- At capacity the final payload byte uses lane zero. Both remaining
lookahead reads share its cell. Although some physical lanes remain
unused, the next virtual position is rejected. -/
theorem upper_boundary (m : Memory) :
    sourceCell 1941019 = 1939999 ∧ byteScale 1941019 = 1 ∧
    sourceCell 1941020 = 1939999 ∧ byteScale 1941020 = 256 ∧
    sourceCell 1941021 = 1939999 ∧ byteScale 1941021 = 65536 ∧
    1939999 < 1940000 ∧ sourceByte m 1941022 = none := by
  refine ⟨by decide, by decide, by decide, by decide, by decide, by decide, by decide, ?_⟩
  rfl

/-- The next free byte and every later byte are clear, including unused
high bytes of the last partly filled word. -/
def Fresh (m : Memory) (p : Nat) : Prop :=
  ∀ q, p ≤ q → q ≤ 1941021 → (m (sourceCell q)).toNat < byteScale q

theorem zero_start (m : Memory)
    (zero : ∀ k, 1552000 ≤ k → k < 1940000 → m k = 0#64) : Fresh m 1024 := by
  intro q lo hi
  obtain ⟨first, last, _⟩ := access_bounds q ⟨lo, hi⟩
  rw [zero _ first last, BitVec.toNat_zero]
  exact Nat.pow_pos (by decide : 0 < 256)

theorem fresh_zero {m : Memory} {p q : Nat} (base : 1024 ≤ p) (clear : Fresh m p)
    (later : p ≤ q) (hi : q ≤ 1941021) : sourceByte m q = some 0 := by
  rw [sourceByte, if_neg (by omega), if_neg (by omega),
    Nat.div_eq_of_lt (clear q later hi)]

/-- The byte loop adds a scaled byte without clearing any other lane. -/
def put (m : Memory) (p : Nat) (b : Byte) : Memory :=
  let k := sourceCell p
  written m k (m k + BitVec.ofNat 64 b.val * BitVec.ofNat 64 (byteScale p))

theorem word_exact (m : Memory) (p : Nat) (b : Byte)
    (clear : (m (sourceCell p)).toNat < byteScale p) :
    let next := (put m p b (sourceCell p)).toNat
    next = (m (sourceCell p)).toNat + b.val * byteScale p ∧
    next < byteScale p * 256 ∧ next < 2^40 := by
  have digit := Nat.mul_le_mul_right (byteScale p) (show b.val ≤ 255 by omega)
  have scale : byteScale p ≤ 4294967296 :=
    Nat.pow_le_pow_right (by decide : 0 < 256) (show (p - 1024) % 5 ≤ 4 by omega)
  simp only [put, written, ↓reduceIte, BitVec.toNat_add, BitVec.toNat_mul, BitVec.toNat_ofNat,
    Nat.mod_eq_of_lt (show b.val < 2^64 by omega),
    Nat.mod_eq_of_lt (show byteScale p < 2^64 by omega)]
  omega

private theorem earlier_lane {p q : Nat} (base : 1024 ≤ p) (lt : p < q)
    (same : sourceCell p = sourceCell q) : (p - 1024) % 5 < (q - 1024) % 5 := by
  unfold sourceCell at same
  omega

theorem advance {m : Memory} {p : Nat} (base : 1024 ≤ p) (limit : p < 1941020)
    (clear : Fresh m p) (b : Byte) : Fresh (put m p b) (p + 1) := by
  intro q later hi
  by_cases same : sourceCell p = sourceCell q
  · have lane := earlier_lane base later same
    have bound := (word_exact m p b (clear p (by omega) (by omega))).2.1
    rw [← same]
    apply Nat.lt_of_lt_of_le bound
    unfold byteScale
    rw [← Nat.pow_succ]
    exact Nat.pow_le_pow_right (by decide) lane
  · simp only [put, written, if_neg (Ne.symm same)]
    exact clear q (by omega) hi

private theorem same_word_earlier {m : Memory} {p q : Nat} (base : 1024 ≤ q) (lt : q < p)
    (same : sourceCell q = sourceCell p) (clear : (m (sourceCell p)).toNat < byteScale p)
    (b : Byte) :
    (put m p b (sourceCell q)).toNat / byteScale q % 256 =
      (m (sourceCell q)).toNat / byteScale q % 256 := by
  have before := earlier_lane base lt same
  have factor : byteScale p =
      256^((p - 1024) % 5 - (q - 1024) % 5 - 1) * 256 * byteScale q := by
    unfold byteScale
    rw [← Nat.pow_succ, ← Nat.pow_add,
      show (p - 1024) % 5 - (q - 1024) % 5 - 1 + 1 + (q - 1024) % 5 =
        (p - 1024) % 5 by omega]
  rw [same, (word_exact m p b clear).1, factor, ← Nat.mul_assoc,
    Nat.add_mul_div_right _ _ (show 0 < byteScale q from Nat.pow_pos (by decide)),
    ← Nat.mul_assoc, Nat.add_mul_mod_self_right]

/-- A single store is indistinguishable from an update to one byte in
a flat source array. This includes earlier bytes of the same word,
unchanged vocabulary cells and rejection of out-of-range reads. -/
theorem put_read {m : Memory} {p : Nat} (base : 1024 ≤ p) (limit : p < 1941020)
    (clear : Fresh m p) (b : Byte) (q : Nat) :
    sourceByte (put m p b) q = if q = p then some b.val else sourceByte m q := by
  have low := clear p (by omega) (by omega)
  rcases Nat.lt_trichotomy q p with earlier | rfl | later
  · rw [if_neg (by omega)]
    by_cases vocab : q < 1024
    · have cell := (access_bounds p ⟨base, by omega⟩).1
      simp only [sourceByte, if_pos vocab, put, written,
        if_neg (show q ≠ sourceCell p by omega)]
    · rw [sourceByte, sourceByte, if_neg vocab, if_neg vocab,
        if_neg (by omega), if_neg (by omega)]
      by_cases same : sourceCell q = sourceCell p
      · rw [same_word_earlier (by omega) earlier same low b]
      · simp only [put, written, if_neg same]
  · rw [if_pos rfl, sourceByte, if_neg (by omega), if_neg (by omega),
      (word_exact m _ b low).1, Nat.add_mul_div_right _ _ (show 0 < byteScale q from Nat.pow_pos (by decide : 0 < 256)),
      Nat.div_eq_of_lt low, Nat.zero_add, Nat.mod_eq_of_lt b.isLt]
  · rw [if_neg (by omega)]
    by_cases hi : q ≤ 1941021
    · rw [fresh_zero (by omega) (advance base limit clear b) later hi,
        fresh_zero base clear (by omega) hi]
    · simp [sourceByte, show ¬q < 1024 by omega, show 1941021 < q by omega]

/-- Reuse the target-specific cell address from NativeMemory. Every
byte of the selected machine word falls inside the packed subregion
of AxCells, between instructions and retained project metadata. -/
theorem effective_address (t : Target) (base : Word) (room : Storage.Fits .extended base)
    {p : Nat} (inRange : 1024 ≤ p ∧ p ≤ 1941021) :
    let k := sourceCell p
    (Storage.address .extended t base (BitVec.ofNat 64 k)).map BitVec.toNat = some (base.toNat + k * 8) ∧
    base.toNat + 12416000 ≤ base.toNat + k * 8 ∧
    base.toNat + k * 8 + 7 < base.toNat + 15520000 ∧
    base.toNat + k * 8 + 7 < 2^64 := by
  obtain ⟨lo, hi, _⟩ := access_bounds p inRange
  have exact := Storage.indexed .extended t base room (sourceCell p) (by change sourceCell p < 2097152; omega)
  change base.toNat + 16777216 ≤ 2^64 at room
  exact ⟨exact.1, by omega, by omega, by omega⟩

/-- A view of the machine words by cell index. -/
def byCell (base : Word) (memory : Memory) : Memory :=
  fun k => memory (base.toNat + k * 8)

/-- A machine store at the emitted address gives precisely the logical
source update. Memory outside the packed subregion is unchanged. -/
theorem stored_byte (t : Target) (base : Word) (room : Storage.Fits .extended base) (before : Memory)
    (p : Nat) (b : Byte) (lo : 1024 ≤ p) (hi : p < 1941020)
    (clear : Fresh (byCell base before) p) (a : Word)
    (ok : Storage.address .extended t base (BitVec.ofNat 64 (sourceCell p)) = some a) :
    let old := byCell base before
    let after := written before a.toNat (put old p b (sourceCell p))
    (∀ q, sourceByte (byCell base after) q =
      if q = p then some b.val else sourceByte old q) ∧
    ∀ k, k < base.toNat + 12416000 ∨ base.toNat + 15520000 ≤ k → after k = before k := by
  obtain ⟨eq, first, last, _⟩ := effective_address t base room ⟨lo, by omega⟩
  rw [ok, Option.map_some, Option.some.injEq] at eq
  let old := byCell base before
  have same : byCell base (written before a.toNat (put old p b (sourceCell p))) =
      put old p b := by
    funext k
    by_cases selected : k = sourceCell p
    · subst k
      rw [byCell, written, if_pos eq.symm]
    · rw [byCell, written, if_neg (by omega)]
      exact (if_neg selected).symm
  constructor
  · intro q
    rw [same]
    exact put_read lo hi clear b q
  · intro k outside
    exact if_neg (by omega)

abbrev File := List Byte

/-- Rechecking the constant target and upper bound at loop entry folds
the initial readSource checks into each recursive call. No store is
performed on the failing step. -/
def readSource (target : Nat) (m : Memory) (p : Nat) : File → Option (Memory × Nat)
  | [] => if p > 1941020 ∨ target < 1 ∨ target > 4 then none else some (m, p)
  | b :: rest =>
    if p ≥ 1941020 ∨ target < 1 ∨ target > 4 ∨ b.val = 0 then none
    else readSource target (put m p b) (p + 1) rest

/-- The five fixed scales follow the composite list table and precede
the vocabulary. Derive the lane from the same quotient as the cell. -/
theorem scale_lookup (p : Nat) :
    let i := (p - 1024) / 5
    let slot := 498 + (p - 1024) - 5 * i
    497 < slot ∧ slot < 503 ∧ 256 ^ (slot - 498) = byteScale p := by
  dsimp [byteScale]
  have lane : 498 + (p - 1024) - 5 * ((p - 1024) / 5) - 498 = (p - 1024) % 5 := by omega
  rw [lane]
  exact ⟨by omega, by omega, rfl⟩

theorem next_cell (p : Nat) (base : 1024 ≤ p) (full : (p - 1024) % 5 = 4) :
    sourceCell (p + 1) = sourceCell p + 1 ∧ byteScale (p + 1) = 1 := by
  constructor
  · unfold sourceCell
    omega
  · have h : (p + 1 - 1024) % 5 = 0 := by
      rw [show p + 1 - 1024 = p - 1024 + 1 by omega, Nat.add_mod, full]
    exact congrArg (fun n : Nat => 256 ^ n) h

theorem next_lane (p : Nat) (base : 1024 ≤ p) (more : (p - 1024) % 5 ≠ 4) :
    sourceCell (p + 1) = sourceCell p ∧ byteScale (p + 1) = byteScale p * 256 := by
  constructor
  · unfold sourceCell
    omega
  · unfold byteScale
    rw [show (p + 1 - 1024) % 5 = (p - 1024) % 5 + 1 by omega, Nat.pow_succ]

theorem final_scale (p : Nat) : byteScale p = 4294967296 ↔ (p - 1024) % 5 = 4 := by
  rw [scale_exact]
  have cases : (p - 1024) % 5 = 0 ∨ (p - 1024) % 5 = 1 ∨
      (p - 1024) % 5 = 2 ∨ (p - 1024) % 5 = 3 ∨ (p - 1024) % 5 = 4 := by omega
  rcases cases with h | h | h | h | h <;> rw [h] <;> decide

def flush (m : Memory) (p : Nat) (word : Word) : Memory :=
  if byteScale p = 1 then m else written m (sourceCell p) word

/-- The physical store is delayed until the fifth byte or EOF. -/
def buffered (target : Nat) (m : Memory) (p : Nat) (word : Word) : File → Option (Memory × Nat)
  | [] => if p > 1941020 ∨ target < 1 ∨ target > 4 then none else some (flush m p word, p)
  | b :: rest =>
    if p ≥ 1941020 ∨ target < 1 ∨ target > 4 ∨ b.val = 0 then none
    else
      let next := word + BitVec.ofNat 64 b.val * BitVec.ofNat 64 (byteScale p)
      if (p - 1024) % 5 = 4 then
        buffered target (written m (sourceCell p) next) (p + 1) 0 rest
      else buffered target m (p + 1) next rest

private theorem flush_word (m : Memory) (p : Nat) (word : Word)
    (aligned : byteScale p = 1 → m (sourceCell p) = word) :
    flush m p word (sourceCell p) = word := by
  unfold flush
  split
  · exact aligned ‹_›
  · simp [written]

theorem buffered_eq (target : Nat) (m : Memory) (p : Nat) (word : Word) (xs : File)
    (base : 1024 ≤ p) (clear : Fresh (flush m p word) p)
    (aligned : byteScale p = 1 → m (sourceCell p) = word) :
    buffered target m p word xs = readSource target (flush m p word) p xs := by
  induction xs generalizing m p word with
  | nil => rfl
  | cons b rest ih =>
    rw [buffered, readSource]
    split
    · rfl
    next ok =>
      have fresh := advance base (by omega) clear b
      let next := word + BitVec.ofNat 64 b.val * BitVec.ofNat 64 (byteScale p)
      have update : put (flush m p word) p b = written m (sourceCell p) next := by
        simp only [put]
        rw [flush_word m p word aligned]
        funext k
        by_cases h : k = sourceCell p
        · simp [written, next, h]
        · unfold flush
          split <;> simp [written, h]
      rw [update] at fresh ⊢
      dsimp only
      split
      next full =>
        have step := next_cell p base full
        have empty := fresh (p + 1) (by omega) (by omega)
        rw [step.2] at empty
        have zero : written m (sourceCell p) next (sourceCell (p + 1)) = 0 :=
          BitVec.eq_of_toNat_eq (by simp; omega)
        apply Eq.trans (ih _ _ _ (by omega) (by simpa [flush, step.2] using fresh) (fun _ => zero))
        simp [flush, step.2, next]
      next incomplete =>
        have step := next_lane p base incomplete
        have ne : byteScale (p + 1) ≠ 1 := by rw [step.2]; omega
        have eq : flush m (p + 1) next = written m (sourceCell p) next := by simp [flush, ne, step.1]
        rw [← eq] at fresh ⊢
        exact ih _ _ _ (by omega) fresh (fun h => (ne h).elim)

theorem buffered_start (target : Nat) (m : Memory) (p : Nat) (xs : File)
    (base : 1024 ≤ p) (clear : Fresh m p) :
    buffered target m p (m (sourceCell p)) xs = readSource target m p xs := by
  have same : flush m p (m (sourceCell p)) = m := by
    unfold flush
    split
    · rfl
    · funext k
      by_cases h : k = sourceCell p <;> simp [written, h]
  rw [buffered_eq target m p _ xs base (by rw [same]; exact clear) (fun _ => rfl), same]

/-- Reading the next cell is necessary only for an unaligned window. -/
theorem window_cells (p : Nat) (base : 1024 ≤ p) (fits : p + 5 ≤ 1941022)
    (unaligned : byteScale p ≠ 1) :
    sourceCell (p + 4) = sourceCell p + 1 ∧ sourceCell p + 1 < 1940000 := by
  have lane : (p - 1024) % 5 ≠ 0 := by
    intro h
    exact unaligned (congrArg (fun k : Nat => 256 ^ k) h)
  unfold sourceCell
  omega

theorem five_bytes (p x y : Nat) (small : x < 1099511627776) :
    let s := byteScale p
    x / s + y % s * (1099511627776 / s) =
      (x + y * 1099511627776) / s % 1099511627776 := by
  rw [scale_exact]
  have cases : (p - 1024) % 5 = 0 ∨ (p - 1024) % 5 = 1 ∨
      (p - 1024) % 5 = 2 ∨ (p - 1024) % 5 = 3 ∨ (p - 1024) % 5 = 4 := by omega
  rcases cases with h | h | h | h | h <;> simp [h] <;> omega

def hashWord (h : Nat) (b : Byte) := h * 131 + b.val

theorem hash_step (h : Nat) (b : Byte) :
    hashWord (h % 16381) b % 16381 = hashWord h b % 16381 := by
  unfold hashWord
  omega

theorem hash_bound (h : Nat) (a b c d e : Byte) (small : h < 16381) :
    hashWord (hashWord (hashWord (hashWord (hashWord h a) b) c) d) e < 2^63 := by
  unfold hashWord
  omega

theorem hash_five (h : Nat) (a b c d e : Byte) :
    let step := fun s x => hashWord s x % 16381
    step (step (step (step (step h a) b) c) d) e =
      hashWord (hashWord (hashWord (hashWord (hashWord h a) b) c) d) e % 16381 := by
  dsimp only
  simp only [hash_step]

theorem window_bound (p x y : Nat) (small : x < 1099511627776) :
    let s := byteScale p
    x / s + y % s * (1099511627776 / s) < 2^40 := by
  dsimp only
  rw [five_bytes p x y small]
  exact Nat.mod_lt _ (by decide)

theorem read_limit (target : Nat) (m : Memory) (p : Nat) (xs : File) :
    (readSource target m p xs).isSome ↔
    1 ≤ target ∧ target ≤ 4 ∧ p + xs.length ≤ 1941020 ∧ (0 : Byte) ∉ xs := by
  induction xs generalizing m p with
  | nil =>
    simp only [readSource, List.length_nil, List.not_mem_nil]
    split <;> simp <;> omega
  | cons b rest ih =>
    have eq : (0 : Byte) = b ↔ b.val = 0 := by rw [Fin.ext_iff]; exact eq_comm
    rw [readSource, List.length_cons, List.mem_cons, eq, not_or]
    split
    · simp only [Option.isSome_none, Bool.false_eq_true]
      constructor
      · exact False.elim
      · rintro ⟨a, c, d, f, _⟩; omega
    · rw [ih]
      constructor <;> rintro ⟨a, c, d, f⟩
      · exact ⟨a, c, by omega, by omega, f⟩
      · exact ⟨a, c, by omega, f.2⟩

/-- The logical result of loading one file or a complete group of files.
Only effects of the packed data writes on other storage are modeled. -/
structure Loaded (m : Memory) (p : Nat) (xs : File) (after : Memory) (stop : Nat) : Prop where
  base : 1024 ≤ p
  length : stop = p + xs.length
  limit : stop ≤ 1941020
  fresh : Fresh after stop
  bytes : ∀ i b, xs[i]? = some b → sourceByte after (p + i) = some b.val
  other : ∀ q, q < p ∨ stop ≤ q → sourceByte after q = sourceByte m q
  cells : ∀ k, k < 1552000 ∨ 1940000 ≤ k → after k = m k

variable {target p stop : Nat} {m after : Memory} {xs : File}

theorem read_exact (base : 1024 ≤ p) (clear : Fresh m p)
    (ok : readSource target m p xs = some (after, stop)) :
    Loaded m p xs after stop := by
  induction xs generalizing m p with
  | nil =>
    unfold readSource at ok
    split at ok
    · contradiction
    · simp only [Option.some.injEq, Prod.mk.injEq] at ok
      obtain ⟨rfl, rfl⟩ := ok
      exact ⟨base, rfl, by omega, clear, by simp, by simp, by simp⟩
  | cons b rest ih =>
    rw [readSource] at ok
    split at ok
    · contradiction
    · have limit : p < 1941020 := by omega
      have next := ih (by omega) (advance base limit clear b) ok
      have size := next.length
      refine ⟨base, by simp; omega, next.limit, next.fresh, ?_, ?_, ?_⟩
      · intro i value selected
        cases i with
        | zero =>
          simp only [List.getElem?_cons_zero, Option.some.injEq] at selected
          rw [Nat.add_zero, next.other p (by omega), put_read base limit clear,
            if_pos rfl, selected]
        | succ i =>
          rw [show p + (i + 1) = p + 1 + i by omega]
          exact next.bytes i value selected
      · intro q unaffected
        rw [next.other q (by omega), put_read base limit clear, if_neg (by omega)]
      · intro k external
        have cell := access_bounds p ⟨base, by omega⟩
        rw [next.cells k external]
        exact if_neg (show k ≠ sourceCell p by omega)

/-- Even an empty last file has two zero bytes available at EOF. -/
theorem sentinels (loaded : Loaded m p xs after stop) :
    sourceByte after stop = some 0 ∧ sourceByte after (stop + 1) = some 0 := by
  have := loaded.length
  have := loaded.base
  have := loaded.limit
  exact ⟨fresh_zero (by omega) loaded.fresh (by omega) (by omega),
    fresh_zero (by omega) loaded.fresh (by omega) (by omega)⟩

/-- When another source file fits, all three untouched lanes separating
the two units are in range and remain zero after the second load. -/
theorem gap {middle : Memory} {cut : Nat} {ys : File}
    (left : Loaded m p xs middle cut) (right : Loaded middle (cut + 3) ys after stop)
    (i : Nat) (inside : i < 3) :
    cut + i ≤ 1941021 ∧ sourceByte after (cut + i) = some 0 := by
  have := left.base
  have := left.length
  have := right.length
  have := right.limit
  rw [right.other (cut + i) (by omega)]
  exact ⟨by omega, fresh_zero (by omega) left.fresh (by omega) (by omega)⟩

/-- A flat specification for a group. The zeros are skipped, not
supplied by the input files. A single file adds no trailing gap. -/
def image (xs : File) : List File → File
  | [] => xs
  | y :: ys => xs ++ [0, 0, 0] ++ image y ys

def readUnits (target : Nat) (m : Memory) (p : Nat) (xs : File) :
    List File → Option (Memory × Nat)
  | [] => readSource target m p xs
  | y :: ys => do
    let (middle, cut) ← readSource target m p xs
    readUnits target middle (cut + 3) y ys

private theorem combine {middle : Memory} {cut : Nat} {ys : File}
    (left : Loaded m p xs middle cut) (right : Loaded middle (cut + 3) ys after stop) :
    Loaded m p (xs ++ [0, 0, 0] ++ ys) after stop := by
  have start := left.length
  have finish := right.length
  refine ⟨left.base, by simp; omega, right.limit, right.fresh, ?_, ?_, ?_⟩
  · intro i b selected
    by_cases first : i < xs.length
    · rw [List.getElem?_append_left (by simp; omega),
        List.getElem?_append_left first] at selected
      rw [right.other (p + i) (by omega)]
      exact left.bytes i b selected
    · by_cases space : i < xs.length + 3
      · rw [List.getElem?_append_left (by simp; omega),
          List.getElem?_append_right (by omega)] at selected
        have byte : b = 0 := by
          have cases : i - xs.length = 0 ∨ i - xs.length = 1 ∨ i - xs.length = 2 := by omega
          rcases cases with h | h | h <;> simp [h] at selected <;> exact selected.symm
        rw [show p + i = cut + (i - xs.length) by omega, byte]
        exact (gap left right _ (by omega)).2
      · rw [List.getElem?_append_right (by simp; omega)] at selected
        rw [show p + i = cut + 3 + (i - (xs ++ [0, 0, 0]).length) by simp; omega]
        exact right.bytes _ _ selected
  · intro q unaffected
    rw [right.other q (by omega), left.other q (by omega)]
  · intro k external
    rw [right.cells k external, left.cells k external]

/-- Any nonempty group loaded successfully by the byte loop is exactly
the source files in order with three zeros between adjacent units.
This includes empty units and files crossing arbitrary word boundaries. -/
theorem units_exact {rest : List File} (base : 1024 ≤ p) (clear : Fresh m p)
    (ok : readUnits target m p xs rest = some (after, stop)) :
    Loaded m p (image xs rest) after stop := by
  induction rest generalizing m p xs with
  | nil => exact read_exact base clear ok
  | cons y ys ih =>
    rw [readUnits] at ok
    cases loaded : readSource target m p xs with
    | none => simp [loaded] at ok
    | some answer =>
      obtain ⟨middle, cut⟩ := answer
      simp only [loaded] at ok
      have left := read_exact base clear loaded
      have start := left.length
      have next : Fresh middle (cut + 3) :=
        fun q later hi => left.fresh q (by omega) hi
      exact combine left (ih (by omega) next ok)

/-- A requested next file, even an empty one, must have room for all
three gap bytes and the two final sentinel bytes before its first write. -/
theorem next_limit (target : Nat) (m : Memory) (cut : Nat) (xs : File)
    (full : 1941017 < cut) : readSource target m (cut + 3) xs = none := by
  cases xs <;> rw [readSource, if_pos (by omega)]

theorem image_size (xs : File) (rest : List File) :
    (image xs rest).length = xs.length + (rest.map List.length).sum + 3 * rest.length := by
  induction rest generalizing xs with
  | nil => simp [image]
  | cons y ys ih => simp [image, ih]; omega

/-- For the byte-loading phase alone the size test is also sufficient,
including when the final cursor is exactly at its limit. The separate
driver checks on file count, names, encodings and syntax still apply. -/
theorem units_limit (target : Nat) (m : Memory) (p : Nat) (xs : File) (rest : List File) :
    (readUnits target m p xs rest).isSome ↔
    1 ≤ target ∧ target ≤ 4 ∧ p + (image xs rest).length ≤ 1941020 ∧
    (0 : Byte) ∉ xs ∧ ∀ ys ∈ rest, (0 : Byte) ∉ ys := by
  induction rest generalizing p xs m with
  | nil => simp [readUnits, image, read_limit]
  | cons y ys ih =>
    rw [readUnits]
    have size : (image xs (y :: ys)).length = xs.length + 3 + (image y ys).length := by
      simp [image]; omega
    rw [size]
    cases loaded : readSource target m p xs with
    | none =>
      have bad := read_limit target m p xs
      rw [loaded, Option.isSome_none, Bool.false_eq_true] at bad
      constructor
      · simp
      · rintro ⟨lo, hi, bound, nz, _⟩
        exact False.elim (bad.mpr ⟨lo, hi, by omega, nz⟩)
    | some answer =>
      obtain ⟨middle, cut⟩ := answer
      have good := (read_limit target m p xs).mp (by simp [loaded])
      have exactEnd : cut = p + xs.length := by
        clear good size
        induction xs generalizing p m with
        | nil =>
          rw [readSource] at loaded
          split at loaded <;> simp_all
        | cons b tail next =>
          rw [readSource] at loaded
          split at loaded
          · contradiction
          · have := next _ _ loaded
            simp; omega
      change (readUnits target middle (cut + 3) y ys).isSome ↔ _
      rw [ih]
      simp only [List.forall_mem_cons]
      constructor
      · rintro ⟨lo, hi, bound, nz, following⟩
        exact ⟨lo, hi, by omega, good.2.2.2, nz, following⟩
      · rintro ⟨lo, hi, bound, _, nz, following⟩
        exact ⟨lo, hi, by omega, nz, following⟩

/-- Starting at 1024, the sum of input lengths and all separators fits
in 1939996 bytes. The two remaining bytes are zero. -/
theorem units_bound {rest : List File}
    (zero : ∀ k, 1552000 ≤ k → k < 1940000 → m k = 0#64)
    (ok : readUnits target m 1024 xs rest = some (after, stop)) :
    xs.length + (rest.map List.length).sum + 3 * rest.length ≤ 1939996 ∧
    sourceByte after stop = some 0 ∧ sourceByte after (stop + 1) = some 0 := by
  have loaded := units_exact (by decide) (zero_start m zero) ok
  have finish := loaded.length
  rw [image_size] at finish
  have := loaded.limit
  exact ⟨by omega, sentinels loaded⟩

/-- `command.ax` passes first argument 3 or 5. The guard on the unit
count keeps each entry disjoint from local metadata, composite list
types, vocabulary, and the packed source. This includes prior entries. -/
theorem unit_tables (first arg prior : Nat) (mode : first = 3 ∨ first = 5)
    (current : first ≤ arg ∧ arg - first < 1024) (previous : first ≤ prior ∧ prior ≤ arg) :
    1024 ≤ 1024 + prior - first ∧ 1024 + prior - first ≤ 1024 + arg - first ∧
    1024 + arg - first < 2048 ∧ arg < 2048 := by omega

/-- The declaration pass retains a position and a command argument.
The buffer is read and cleared before the first instruction write. -/
theorem deferred_import (arg pos index : Nat) (unit : arg < 2048)
    (span : 1024 ≤ pos ∧ pos ≤ 1941020) (room : index < 32768) :
    let pair := pos * 2048 + arg
    pair < 2^63 ∧ pair / 2048 = pos ∧ pair % 2048 = arg ∧
    400000 ≤ 940000 + index ∧ 940000 + index < 1552000 := by dsimp; omega

/-- A nonempty basename in a path of at most 4096 bytes starts before
byte 4096. A source start can include the final three separators. -/
theorem unit_pair (start base size : Nat) (source : start ≤ 1941023)
    (nonempty : base < size) (bounded : size ≤ 4096) :
    let entry := start * 4096 + base
    entry < 2^63 ∧ entry / 4096 = start ∧ entry % 4096 = base := by
  dsimp
  omega

/-- The executable matcher ends at the name table, below every packed
word. This includes both sentinels as well as ordinary payload bytes. -/
theorem after_patterns (p : Nat) (bound : p ≤ 1941021) :
    200000 ≤ sourceCell p ∧ sourceCell p < 1940000 := by
  unfold sourceCell
  omega

/-- All scanner reads are unchanged by writing only the executable
pattern scratch. Cover direct vocabulary reads and rejected offsets. -/
theorem pattern_preserves_input (m m' : Memory)
    (same : ∀ i, i < 189024 ∨ 200000 ≤ i → m' i = m i) (p : Nat) :
    sourceByte m' p = sourceByte m p := by
  unfold sourceByte
  by_cases direct : p < 1024
  · rw [if_pos direct, if_pos direct, same p (by omega)]
  rw [if_neg direct, if_neg direct]
  by_cases outside : 1941021 < p
  · rw [if_pos outside, if_pos outside]
  rw [if_neg outside, if_neg outside, same _ (Or.inr (after_patterns p (by omega)).1)]

end Axiom.Native.Packed
