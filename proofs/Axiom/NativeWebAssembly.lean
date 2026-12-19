import Axiom.NativeFlow
import Axiom.NativeGrid
import Axiom.NativeTextPool

/-!
# The WebAssembly lowering

Use the instruction certificate exported by the Axiom compiler. In the
model, each Wasm local holds one original word. Structured branches use
the ordinal of the target in its function. The emitter gives every
function 32 source locals and 64 operand locals, followed by five saved
allocation counts and the loop selector. NativeLoopRegions checks the
extra five locals per nested allocation scope. Assume a valid literal table, correct
assignment of ordinals, faithful Wasm instruction selection, and a host
honouring byte, argument and exit operations. These are not proofs about
the JavaScript adapter, the browser or arbitrary WebAssembly binaries.
-/
namespace Axiom.Native.WebAssembly

def depth (current dest total : Nat) :=
  if dest > current then dest - current - 1 else total - current

/-- Inner blocks end with the next labels, outermost is the dispatch
loop. A branch to the loop reloads the saved ordinal. -/
def resume (total current distance selector : Nat) :=
  if distance < total - current then current + distance + 1 else selector

theorem forward (total current dest : Nat) (later : current < dest) (ok : dest ≤ total) :
    depth current dest total < total - current ∧
    ∀ stale, resume total current (depth current dest total) stale = dest := by
  unfold depth resume
  rw [if_pos later]
  have h : dest - current - 1 < total - current := by omega
  exact ⟨h, fun _ => by rw [if_pos h]; omega⟩

theorem dispatch (total current dest : Nat) (here : current ≤ total) (back : dest ≤ current) :
    depth current dest total = total - current ∧ dest ≤ total ∧
    resume total current (depth current dest total) dest = dest := by
  simp [depth, resume, Nat.not_lt.mpr back, Nat.le_trans back here]

theorem branch (total current dest selector : Nat) (here : current ≤ total) (valid : dest ≤ total) :
    let target := if dest ≤ current then dest else selector
    depth current dest total ≤ total - current ∧
    resume total current (depth current dest total) target = dest := by
  by_cases h : current < dest
  · exact ⟨Nat.le_of_lt (forward _ _ _ h valid).1, (forward _ _ _ h valid).2 _⟩
  · have back := Nat.le_of_not_lt h
    obtain ⟨d, _, r⟩ := dispatch _ _ _ here back
    simp only [if_pos back]
    exact ⟨Nat.le_of_eq d, r⟩

theorem labels (n : Nat) (ok : 1 ≤ n ∧ n ≤ 62324) :
    2048 < 2049 + 3 * n ∧ 2049 + 3 * n < 189024 := by omega

theorem scratch (id handle : Nat) (bound : id < 8192) (text : handle < 8192) :
    190228 < 200000 + id ∧ 200000 + id < 210000 ∧
    210000 + (29 + id) < 220000 ∧ 220000 + handle < 228200 ∧
    228200 + 150 < 228400 ∧ 228400 + 150 < 230000 ∧ 230000 + 3 * 6000 ≤ 250000 := by omega

open Flow

/-- Every input, result and explicit local access of a reachable
instruction is below the reserved Wasm locals. For an
accepted trace the verifier's height equals that of the live frame. -/
theorem trace_slots {text : String} {p : Program} {f : Frame} {stack : List Frame}
    (valid : check text = some p) (run : Reach p f stack) :
    ∃ r, p.code[f.pc]? = some r ∧ r.live = true ∧ f.depth = r.depth ∧
      (r.op = 6 ∨ r.op = 7 → r.a < 32) ∧ (r.op = 6 → f.assigned r.a) ∧
      (∀ i, i < taken r → 32 ≤ 32 + r.depth - taken r + i ∧ 32 + r.depth - taken r + i < 96) ∧
      (∀ i, i < given r → 32 ≤ 32 + r.depth - taken r + i ∧ 32 + r.depth - taken r + i < 96) ∧
      (r.op = 13 → r.depth = 1) := by
  have ok := (from_trace valid).2
  obtain ⟨r, pc, live, _, h, inputs, outputs, localOK, read, ret⟩ := reachable_safe ok run
  obtain ⟨other, same, _, height, _⟩ := (preservation ok run).1
  rw [pc] at same
  cases Option.some.inj same
  unfold post at outputs
  refine ⟨r, pc, live, by omega, localOK, read, ?_, ?_, ?_⟩
  · intro i hi; omega
  · intro i hi; omega
  · intro result; specialize ret result; omega

theorem activation (arity remaining : Nat) (args : 1 ≤ arity ∧ arity ≤ 6)
    (budget : 0 < remaining ∧ remaining ≤ 512) :
    arity + (102 - arity) = 102 ∧ arity ≤ 32 ∧ remaining - 1 < 512 ∧
    remaining - 1 + 1 = remaining := by omega

/-- The amounts here are page and byte counts, not program inputs.
`cells` is zero for no storage, or the size selected at the entry. -/
structure Layout where
  cells : Nat
  blocks : Bool
  literals : Nat
  grids : Bool
  joins : Bool
  printing : Bool

def Layout.valid (s : Layout) :=
  (s.cells = 0 ∨ s.cells = 1048576 ∨ s.cells = 2097152) ∧ s.literals ≤ 2097152

def portion (enabled : Bool) (amount : Nat) := if enabled then amount else 0
def Layout.arena (s : Layout) := s.cells / 8192 * 65536
def Layout.texts (s : Layout) := s.arena + portion s.blocks 8388608
def Layout.maps (s : Layout) := s.texts + (s.literals + 65535) / 65536 * 65536
def Layout.offsets (s : Layout) := s.maps + portion s.grids 9437184
def Layout.scratch (s : Layout) := s.offsets + portion s.joins 8519680
def Layout.pages (s : Layout) :=
  s.cells / 8192 + portion s.blocks 128 + (s.literals + 65535) / 65536 +
    portion s.grids 144 + portion s.joins 130 + portion s.printing 1

theorem optional_size (enabled : Bool) (pages : Nat) :
    portion enabled (pages * 65536) = portion enabled pages * 65536 ∧
    portion enabled pages ≤ pages := by
  cases enabled <;> simp [portion]

/-- The exact memory is a concatenation of disjoint half-open intervals.
Each empty interval costs zero pages. Only literal padding is rounded. -/
theorem partition (s : Layout) (ok : s.valid) :
    s.arena = 8 * s.cells ∧ s.arena ≤ s.texts ∧
    s.texts + s.literals ≤ s.maps ∧ s.maps < s.texts + s.literals + 65536 ∧
    s.maps ≤ s.offsets ∧ s.offsets ≤ s.scratch ∧
    s.scratch + portion s.printing 65536 = s.pages * 65536 ∧
    s.pages ≤ 691 ∧ s.pages * 65536 < 2^32 := by
  obtain ⟨cells, limit⟩ := ok
  have blocks := optional_size s.blocks 128
  have grids := optional_size s.grids 144
  have joins := optional_size s.joins 130
  have printing := optional_size s.printing 1
  simp only [Layout.pages, Layout.scratch, Layout.offsets, Layout.maps, Layout.texts, Layout.arena]
  simp only [show 128 * 65536 = (8388608 : Nat) by decide,
    show 144 * 65536 = (9437184 : Nat) by decide,
    show 130 * 65536 = (8519680 : Nat) by decide,
    show 1 * 65536 = (65536 : Nat) by decide] at blocks grids joins printing
  omega

/-- Even without literal padding the selected regions cannot fit in
fewer pages. This also covers a module with no memory at all. -/
theorem capacity_iff (s : Layout) (ok : s.valid) (pages : Nat) :
    s.pages ≤ pages ↔ s.texts + s.literals + portion s.grids 9437184 +
      portion s.joins 8519680 + portion s.printing 65536 ≤ pages * 65536 := by
  have h := partition s ok
  unfold Layout.scratch Layout.offsets at h
  omega

theorem no_storage :
    (Layout.mk 0 false 0 false false false).pages = 0 := by decide

/-- The full unsigned guard precedes i32.wrap_i64. Reinterpreting a
negative index as an unsigned word therefore cannot reach any cell. -/
theorem guarded (n : Int) (signed : -(2^63) ≤ n ∧ n < 2^63) (bound : Nat)
    (small : bound ≤ 2097152) :
    n % (2^64) < (bound : Int) ↔ 0 ≤ n ∧ n < bound := by omega

variable (s : Layout)

theorem cell (ok : s.valid) (index : Nat) (within : index < s.cells) :
    (8*index) % 2^32 = 8*index ∧ 8*index + 8 ≤ s.arena := by
  have := partition s ok
  omega

def blockWord (id field : Nat) := s.arena + 256*id + 8*field

theorem block (ok : s.valid) (enabled : s.blocks = true)
    (id field : Nat) (published : id < 32768) (bound : field < 32) :
    s.arena ≤ blockWord s id field ∧ blockWord s id field + 8 ≤ s.texts ∧
    (blockWord s id field) % 2^32 = blockWord s id field := by
  have := partition s ok
  have h : s.texts = s.arena + 8388608 := by simp [Layout.texts, portion, enabled]
  unfold blockWord
  omega

theorem separate (a b i j : Nat) (left : i < 32) (right : j < 32) :
    blockWord s a i = blockWord s b j ↔ a = b ∧ i = j := by
  unfold blockWord
  omega

theorem published_prefix (used id i j : Nat) (live : id < used) (field : i < 32) :
    blockWord s id i + 8 ≤ blockWord s used j := by
  unfold blockWord
  omega

theorem element (ok : s.valid) (enabled : s.blocks = true) (id index count used : Nat)
    (handle : id < used) (space : used ≤ 32768)
    (valid : index < count) (length : count ≤ 31) :
    blockWord s id 0 + 8 ≤ blockWord s id (index + 1) ∧
    blockWord s id (index + 1) + 8 ≤ s.texts := by
  exact ⟨by unfold blockWord; omega, (block s ok enabled id (index + 1) (by omega) (by omega)).2.1⟩

theorem append (ok : s.valid) (enabled : s.blocks = true)
    {a b fresh left right : Nat} (ha : a < fresh) (hb : b < fresh)
    (space : fresh < 32768) (combined : left + right < 32) :
    blockWord s a 1 + 8 * left ≤ blockWord s fresh 0 ∧
    blockWord s b 1 + 8 * right ≤ blockWord s fresh 0 ∧
    blockWord s fresh 1 + 8 * left = blockWord s fresh (left+1) ∧
    blockWord s fresh 1 + 8 * (left + right) ≤ s.texts := by
  have h := (block s ok enabled fresh (left+right) space combined).2.1
  unfold blockWord at *
  omega

theorem directory (ok : s.valid) (count id : Nat) (limit : count < 8192) (present : id < count)
    (fits : 8*count ≤ s.literals) :
    s.texts + 4*id + 4 ≤ s.texts + 4*count ∧ s.texts + 4*count < s.maps ∧
    8*count + 1939996 ≤ 2097152 := by
  have := partition s ok
  omega

theorem payload (ok : s.valid) (count offset size index : Nat)
    (afterTable : s.texts + 4*count ≤ offset) (fits : offset + 4 + size ≤ s.texts + s.literals)
    (valid : index < size) :
    s.texts + 4*count ≤ offset ∧ offset + 3 < offset + 4 + index ∧
    offset + 4 + index < s.maps ∧ (offset + index) % 2^32 = offset + index := by
  have := partition s ok
  omega

theorem path (ok : s.valid) (pos count i : Nat)
    (span : pos + count ≤ s.cells) (limit : count ≤ 4095) (inside : i < count) :
    i < 4095 ∧ pos+i < s.cells ∧ 8*(pos+i) + 8 ≤ s.arena := by
  exact ⟨by omega, by omega, (cell s ok (pos+i) (by omega)).2⟩

theorem grid_shape {width height used : Nat} (shape : Grid.Shape width height)
    (before : used ≤ 8388608) :
    0 < 8 * (width * height) ∧ used + 8 * (width * height) < 2^64 := by
  have := Nat.mul_le_mul shape.2.1 shape.2.2.2
  have := Nat.mul_pos shape.1 shape.2.2.1
  omega

theorem grid_address (ok : s.valid) (enabled : s.grids = true)
    {id x y used : Nat} {r : Grid.Region} (handle : id < 32768)
    (within : r.valid used) (capacity : used ≤ 1048576)
    (column : x < r.width) (row : y < r.height) :
    let addr := s.maps + 1048576 + 8 * (r.first + r.offset x y)
    s.maps + 32*id + 24 ≤ s.maps + 1048576 ∧
    s.maps + 1048576 ≤ addr ∧ addr + 8 ≤ s.offsets ∧ addr % 2^32 = addr := by
  have := partition s ok
  have h : s.offsets = s.maps + 9437184 := by simp [Layout.offsets, portion, enabled]
  have bound := Grid.row_major r column row
  obtain ⟨_, _, _⟩ := within
  dsimp only
  omega

theorem joined (ok : s.valid) (enabled : s.joins = true)
    {id used left right : Nat} (handle : id < 32768) (aligned : used % 8 = 0)
    (accepted : used + ((left+right+15)/8)*8 ≤ 8388608) :
    let addr := s.offsets + 131072 + used + 4
    s.offsets + 4*id + 4 ≤ s.offsets + 131072 ∧
    s.offsets + 131072 ≤ addr ∧ addr + 4 + left + right ≤ s.scratch ∧
    addr % 2^32 = addr ∧ used + ((left+right+15)/8)*8 = TextPool.rounded used (left+right) := by
  have := partition s ok
  have h : s.scratch = s.offsets + 8519680 := by simp [Layout.scratch, portion, enabled]
  dsimp only [TextPool.rounded]
  omega

theorem formatter (ok : s.valid) (enabled : s.printing = true) {index : Nat} (valid : index < 8192) :
    let addr := (s.pages - 1) * 65536 + 8*index
    s.scratch ≤ addr ∧ addr + 8 ≤ s.pages * 65536 ∧ addr % 2^32 = addr := by
  have := partition s ok
  simp only [portion, enabled, ↓reduceIte] at this
  dsimp only
  omega

/-- Both writers use base 128. A nonnegative signed immediate stops
at 63, so that its last group cannot be read as a negative sign. -/
def cutoff (signed : Bool) := if signed then 64 else 128

theorem threshold (signed : Bool) : 0 < cutoff signed ∧ cutoff signed ≤ 128 := by
  cases signed <;> decide

def leb (signed : Bool) (n : Nat) : List Nat :=
  if n < cutoff signed then [n]
  else (n % 128 + 128) :: leb signed (n / 128)
termination_by n
decreasing_by have := threshold signed; omega

def decode : List Nat → Nat
  | [] => 0
  | b :: more => b % 128 + 128 * decode more

theorem roundtrip (signed : Bool) (n : Nat) : decode (leb signed n) = n := by
  have h := threshold signed
  rw [leb]
  split
  · simp only [decode]; omega
  · rw [decode, roundtrip signed (n/128)]
    omega
termination_by n
decreasing_by omega

theorem bytes (signed : Bool) (n : Nat) :
    (leb signed n).length > 0 ∧ (∀ b ∈ leb signed n, b < 256) ∧
    (∀ last, (leb signed n).getLast? = some last → last < cutoff signed) := by
  have h := threshold signed
  rw [leb]
  split
  · simp; omega
  · obtain ⟨live, bounds, sign⟩ := bytes signed (n/128)
    refine ⟨by simp, ?_, ?_⟩
    · intro b present
      rcases List.mem_cons.mp present with head | other
      · omega
      · exact bounds b other
    · cases eq : leb signed (n / 128) with
      | nil => simp [eq] at live
      | cons x rest => rw [eq] at sign; exact sign
termination_by n
decreasing_by omega

theorem measured_size (headBytes body : List Nat) :
    (headBytes ++ body ++ leb false body.length).length =
      (headBytes ++ leb false body.length ++ body).length ∧
    decode (leb false body.length) = body.length := by
  exact ⟨by simp; omega, roundtrip _ _⟩

end Axiom.Native.WebAssembly
