import Axiom.NativeMemory

/-!
# Bounded filename patterns

Arithmetic and stack invariants for `compiler/filename.ax`,
`filename-pattern.ax` and `filename-match.ax`. The matcher reuses the
bracket stack only after indexing. We assume this phase separation,
validated byte ranges and valid links between allocated nodes.
The model covers concrete guard arithmetic, whole-record writes, frame
lifetime and a bound on charged and uncharged loop steps. It does not
prove pattern compilation, which transitions are chosen, equivalence to
any regex dialect, character semantics or native code generation.
-/

namespace Axiom.Native.Pattern

/-- The decoder checks n < capacity before storing a scalar. The two
destinations are disjoint and precede the declaration index. -/
theorem decode_bounds (pattern name : Nat) (p : pattern < 2048) (n : name < 512) :
    1993392 ≤ 1993500 + pattern ∧ 1993500 + pattern < 1995548 ∧
    1995548 ≤ 1995600 + name ∧ 1995600 + name < 1996112 ∧ 1996112 < 2000010 := by omega

/-- Character positions are consumed only after checking the exclusive
end. The same fact handles lookahead, escapes and continuation bytes. -/
theorem checked_read (start p stop : Nat) (inside : start ≤ p ∧ p < stop)
    (room : stop ≤ 2048576) :
    p < 2048576 ∧ start < p + 1 ∧ p + 1 ≤ stop ∧ stop - (p + 1) < stop - p := by omega

/-- Arithmetic in the one-, two- and three-continuation decoder
branches. The first-byte and second-byte filters exclude overlong
encodings, surrogate values and values beyond the scalar range. -/
def continuation (v b : Nat) := v * 64 + b - 128

abbrev tailByte (b : Nat) := 128 ≤ b ∧ b ≤ 191

theorem two_bytes (a b : Nat) (head : 194 ≤ a ∧ a < 224) (tail : tailByte b) :
    let value := continuation (a % 32) b
    128 ≤ value ∧ value < 2048 ∧ value + 128 < 2^63 := by
  simp only [continuation]; omega

theorem three_bytes (a b c : Nat) (head : 224 ≤ a ∧ a < 240)
    (second : tailByte b) (third : tailByte c)
    (low : a = 224 → 160 ≤ b) (high : a = 237 → b ≤ 159) :
    let first := continuation (a % 16) b
    let value := continuation first c
    2048 ≤ value ∧ value < 65536 ∧ (value < 55296 ∨ 57344 ≤ value) ∧
    first + 128 < 2^63 ∧ value + 128 < 2^63 := by
  simp only [continuation]; omega

theorem four_bytes (a b c d : Nat) (head : 240 ≤ a ∧ a ≤ 244)
    (second : tailByte b) (third : tailByte c) (fourth : tailByte d)
    (low : a = 240 → 144 ≤ b) (high : a = 244 → b ≤ 143) :
    let first := continuation (a % 8) b
    let next := continuation first c
    let value := continuation next d
    65536 ≤ value ∧ value ≤ 1114111 ∧
    first + 128 < 2^63 ∧ next + 128 < 2^63 ∧ value + 128 < 2^63 := by
  simp only [continuation]; omega

theorem pattern_cursor (p size : Nat) (bound : size ≤ 2048) (active : p < size) :
    1993500 + p < 1995548 ∧ p + 1 ≤ size ∧
    (p + 1 < size → 1993500 + p + 1 < 1995548) ∧
    1993500 + p + 1 - 1 = 1993500 + p := by omega

/-- Repetition bounds and the sentinel 1001 are safe in signed words
even before clamping. A guarded nested parser entry reaches at most 32. -/
theorem parser_arithmetic (prior byte depth : Nat)
    (limit : prior ≤ 1000) (digit : 48 ≤ byte ∧ byte ≤ 57) (nested : depth < 32) :
    let raw := prior * 10 + byte
    48 ≤ raw ∧ raw < 2^63 ∧ raw - 48 ≤ 10009 ∧
    (if 1000 < raw - 48 then 1001 else raw - 48) ≤ 1001 ∧ depth + 1 ≤ 32 := by
  simp only
  split <;> omega

/-- Check once before all writes. A rejected node returns zero and a
rejected frame stops the match. Neither touches the destination. -/
def write {width : Nat} (m : Memory) (first limit : Nat) (v : Fin width → Word) : Memory :=
  fun p => if ok : first + width ≤ limit ∧ first ≤ p ∧ p < first + width
    then v ⟨p - first, by omega⟩ else m p

theorem rejected_write {width : Nat} (m : Memory) (first limit : Nat)
    (v : Fin width → Word) (full : limit < first + width) :
    write m first limit v = m := by
  funext p; rw [write, dif_neg (by omega)]

theorem field_written {width : Nat} (m : Memory) (first limit : Nat)
    (v : Fin width → Word) (room : first + width ≤ limit) (i : Fin width) :
    write m first limit v (first + i.val) = v i := by
  rw [write, dif_pos (by omega)]
  congr 1
  exact Fin.ext (by simp)

theorem other_cells {width : Nat} (m : Memory) (first limit : Nat)
    (v : Fin width → Word) (p : Nat) (outside : p < first ∨ first + width ≤ p) :
    write m first limit v p = m p := by
  rw [write, dif_neg (by omega)]

def node (slot : Nat) := 1975010 + 6 * slot
def address (slot : Nat) := 1979220 + 5 * slot

theorem allocation_guards (nodes frames : Nat) :
    (node nodes + 6 ≤ 1979210 ↔ nodes < 700) ∧
    (address frames + 5 ≤ 1985010 ↔ frames < 1158) := by
  unfold node address; omega

theorem node_field (nodes slot : Nat) (count : nodes ≤ 700)
    (live : slot < nodes) (i : Fin 6) :
    1975000 ≤ node slot + i.val ∧ node slot + i.val < node nodes ∧
    node nodes ≤ 1979210 ∧ 1979210 < address 0 := by
  unfold node address; omega

theorem stack_field (frames slot : Nat) (count : frames ≤ 1158)
    (live : slot < frames) (i : Fin 5) :
    1979220 ≤ address slot + i.val ∧ address slot + i.val < address frames ∧
    address frames ≤ 1985010 ∧ 1985010 < 1985140 := by
  unfold address; omega

/-- The editor borrows the compiled node vector and allocates a separate
    scratch vector for the stack. Their local indices start at zero. -/
theorem editor_offsets (nodes frames n f : Nat) (i : Fin 6) (j : Fin 5)
    (nn : nodes ≤ 700) (ff : frames ≤ 1158) (liveN : n < nodes) (liveF : f < frames) :
    node n + i.val - 1975010 = 6*n + i.val ∧
    node n + i.val - 1975010 < 6*nodes ∧ 6*nodes ≤ 4200 ∧
    address f + j.val - 1979220 = 5*f + j.val ∧
    address f + j.val - 1979220 < 5*frames ∧ 5*frames ≤ 5790 ∧
    node n + i.val < address f + j.val := by
  unfold node address
  omega

/-- Taking one scalar beyond a window records overflow without ever
    confusing a truncated prefix with the complete input. -/
theorem editor_limit (size capacity : Nat) :
    (min size (capacity + 1) ≤ capacity ↔ size ≤ capacity) ∧
    (size ≤ capacity → min size (capacity + 1) = size) := by omega

/-- Starting at the first unused address and stepping back five words
visits only complete records. Each such step strictly decreases the top. -/
theorem backtrack (frames : Nat) (active : 0 < frames) (count : frames ≤ 1158) :
    address frames - 5 = address (frames - 1) ∧
    1979220 ≤ address frames - 5 ∧ address frames - 5 + 4 < 1985010 ∧
    address frames - 5 < address frames := by
  unfold address; omega

theorem stack_full (m : Memory) (values : Fin 5 → Word) :
    address 1158 = 1985010 ∧ write m (address 1158) 1985010 values = m :=
  ⟨rfl, rejected_write _ _ _ _ (by decide)⟩

theorem node_full (m : Memory) (values : Fin 6 → Word) :
    node 700 = 1979210 ∧ write m (node 700) 1979210 values = m :=
  ⟨rfl, rejected_write _ _ _ _ (by decide)⟩

/-- Each choice or group stores a position, a node (zero for end),
its enclosing group pointer and a repetition count. -/
structure Frame where
  group : Bool
  current : Nat
  pos : Nat
  parent : Nat
  done : Nat

abbrev Stack := List Frame

def Frame.Valid (nodes length : Nat) (f : Frame) :=
  f.pos ≤ length ∧ f.done ≤ 1000 ∧
  ((f.current = 0 ∧ f.group = false) ∨ ∃ i < nodes, f.current = node i)

/-- Every nonzero enclosing pointer references an earlier group.
The strict bound makes a cyclic chain of saved frames impossible. -/
def Link (s : Stack) (bound ptr : Nat) :=
  ptr = 0 ∨ ∃ i < bound, ∃ f, s[i]? = some f ∧ f.group = true ∧ ptr = address i

structure Valid (nodes length : Nat) (s : Stack) : Prop where
  capacity : s.length ≤ 1158
  records : ∀ i f, s[i]? = some f → Frame.Valid nodes length f ∧ Link s i f.parent

def Active (nodes length : Nat) (s : Stack) (ptr : Nat) :=
  Valid nodes length s ∧ Link s s.length ptr

variable {s t : Stack} {nodes length ptr : Nat} {f : Frame}

theorem initially_valid (nodes length : Nat) : Active nodes length [] 0 :=
  ⟨⟨by decide, by simp⟩, Or.inl rfl⟩

private theorem extend {i : Nat} (link : Link s i ptr) (tail : Stack) : Link (s ++ tail) i ptr := by
  rcases link with rfl | ⟨j, inside, entry, present, group, eq⟩
  · exact .inl rfl
  · refine .inr ⟨j, inside, entry, ?_, group, eq⟩
    rw [List.getElem?_append_left (List.getElem?_eq_some_iff.mp present).choose, present]

private theorem shrink {i : Nat} (link : Link (s ++ t) i ptr) (valid : i ≤ s.length) :
    Link s i ptr := by
  rcases link with rfl | ⟨j, inside, entry, present, group, eq⟩
  · exact .inl rfl
  · rw [List.getElem?_append_left (by omega)] at present
    exact .inr ⟨j, inside, entry, present, group, eq⟩

theorem prefix_valid (ok : Valid nodes length (s ++ t)) : Valid nodes length s := by
  have cap := ok.capacity
  rw [List.length_append] at cap
  refine ⟨by omega, ?_⟩
  intro i entry old
  have inside := (List.getElem?_eq_some_iff.mp old).choose
  have present : (s ++ t)[i]? = some entry := by rw [List.getElem?_append_left inside, old]
  obtain ⟨good, link⟩ := ok.records _ _ present
  exact ⟨good, shrink link (by omega)⟩

/-- A choice preserves the active group. Pushing a group makes the
new record active. Only a successful guard permits either transition. -/
theorem push (ok : Active nodes length s ptr) (room : address s.length + 5 ≤ 1985010)
    (valid : Frame.Valid nodes length f) (saved : f.parent = ptr) :
    Active nodes length (s ++ [f]) (if f.group then address s.length else ptr) := by
  have free := (allocation_guards 0 s.length).2.mp room
  constructor
  · refine ⟨by simp; omega, ?_⟩
    intro i entry here
    have bound := (List.getElem?_eq_some_iff.mp here).choose
    simp only [List.length_append, List.length_cons, List.length_nil] at bound
    by_cases old : i < s.length
    · rw [List.getElem?_append_left old] at here
      obtain ⟨prior, link⟩ := ok.1.records _ _ here
      exact ⟨prior, extend link _⟩
    · rw [show i = s.length by omega] at here ⊢
      simp at here
      subst entry
      rw [saved]
      exact ⟨valid, extend ok.2 _⟩
  · split
    · next group => exact .inr ⟨s.length, by simp, f, by simp, group, rfl⟩
    · rcases extend ok.2 [f] with empty | ⟨i, inside, entry, found⟩
      · exact .inl empty
      · exact .inr ⟨i, by simp; omega, entry, found⟩

/-- Every nonzero active pointer can read a complete group record,
including its valid nonzero node. -/
theorem active_group (ok : Active nodes length s ptr) (nonzero : ptr ≠ 0) (count : nodes ≤ 700) :
    ∃ i f, s[i]? = some f ∧ ptr = address i ∧ ptr + 4 < 1985010 ∧
      f.group = true ∧ f.pos ≤ length ∧ f.done + 1 ≤ 1001 ∧
      1975010 ≤ f.current ∧ f.current + 5 < 1979210 := by
  rcases ok.2 with empty | ⟨i, inside, entry, found, group, eq⟩
  · contradiction
  · have stackRoom := (stack_field s.length i ok.1.capacity inside 4).2
    obtain ⟨pos, repeats, absent | ⟨slot, live, loc⟩⟩ := (ok.1.records _ _ found).1
    · simp [group] at absent
    · have max : address i + 4 < 1985010 := Nat.lt_of_lt_of_le stackRoom.1 stackRoom.2.1
      refine ⟨i, entry, found, eq, by omega, group, pos, by omega, ?_, ?_⟩ <;>
        unfold node at loc <;> omega

/-- Both a failed alternative and a popped group restore a frame saved
strictly below that record. Discarding every newer record is safe. -/
theorem rewind (ok : Valid nodes length (s ++ f :: t)) :
    Active nodes length s f.parent ∧ Frame.Valid nodes length f ∧
    address s.length + 4 < 1985010 := by
  have here : (s ++ f :: t)[s.length]? = some f := by simp
  obtain ⟨entry, saved⟩ := ok.records _ _ here
  have room := ok.capacity
  simp only [List.length_append, List.length_cons] at room
  exact ⟨⟨prefix_valid ok, shrink saved (by omega)⟩, entry, by unfold address; omega⟩

/-- After group completion the top record can be reclaimed only if no
choice above it needs the saved data. Otherwise all records remain. -/
theorem resume (ok : Active nodes length (s ++ f :: t) (address s.length)) :
    let stack := s ++ f :: t
    let pop := address stack.length = address s.length + 5
    (pop ↔ t = []) ∧ Active nodes length (if pop then s else stack) f.parent := by
  have restored := (rewind ok.1).1
  simp only [List.length_append, List.length_cons]
  constructor
  · unfold address; rw [← List.length_eq_zero_iff]; omega
  · split
    · exact restored
    · refine ⟨ok.1, ?_⟩
      rcases extend restored.2 (f :: t) with empty | ⟨i, inside, entry, found⟩
      · exact .inl empty
      · exact .inr ⟨i, by simp; omega, entry, found⟩

/-- Project a matching run to its stack operations. Simple comparisons,
anchor checks and character consumption do not change the stack. -/
inductive Change (nodes length : Nat) : Stack → Nat → Stack → Nat → Prop where
  | save (room : address entries.length + 5 ≤ 1985010)
      (valid : Frame.Valid nodes length entry) (saved : entry.parent = current) :
      Change nodes length entries current (entries ++ [entry])
        (if entry.group then address entries.length else current)
  | finish (group : entry.group = true) :
      Change nodes length (older ++ entry :: newer) (address older.length)
        (if address (older ++ entry :: newer).length = address older.length + 5
         then older else older ++ entry :: newer) entry.parent
  | miss (choice : entry.group = false) (skipped : ∀ f ∈ newer, f.group = true) :
      Change nodes length (older ++ entry :: newer) current older entry.parent

inductive Trace (nodes length : Nat) : Stack → Nat → Prop where
  | start : Trace nodes length [] 0
  | step (prior : Trace nodes length old current)
      (move : Change nodes length old current next active) : Trace nodes length next active

theorem stack_invariant (trace : Trace nodes length s ptr) :
    Active nodes length s ptr ∧ address s.length ≤ 1985010 := by
  have active : Active nodes length s ptr := by
    induction trace with
    | start => exact initially_valid _ _
    | step prior move ih =>
      cases move with
      | save room entry parent => exact push ih room entry parent
      | finish group => exact (resume ih).2
      | miss choice skipped => exact (rewind ih.1).1
  have bound := active.1.capacity
  exact ⟨active, by unfold address; omega⟩

/-- Any push reached in a valid trace starts after all live records.
The writes are confined to the frame area or the rejected push leaves
the entire area untouched, including every saved parent pointer. -/
theorem push_storage (trace : Trace nodes length s ptr) (m : Memory)
    (values : Fin 5 → Word) :
    let top := address s.length
    let after := write m top 1985010 values
    (∀ k, k < top ∨ 1985010 ≤ k → after k = m k) ∧
    (if s.length < 1158 then
       ∀ i : Fin 5, top + i.val < 1985010 ∧ after (top + i.val) = values i
     else after = m) := by
  have guard := (allocation_guards nodes s.length).2
  have cap := (stack_invariant trace).1.1.capacity
  constructor
  · intro k outside
    by_cases free : s.length < 1158
    · exact other_cells _ _ _ _ k (by omega)
    · rw [rejected_write _ _ _ _ (by omega)]
  · split
    · intro i
      exact ⟨by omega, field_written _ _ _ _ (by omega) i⟩
    · have full : s.length = 1158 := by omega
      rw [full]
      exact (stack_full m values).2

/-- A sibling link is either a zero sentinel or a pointer into the
allocated node prefix. The latter case permits all six reads. -/
theorem link_bounds (target count : Nat) (limit : count ≤ 700)
    (valid : target = 0 ∨ ∃ i < count, target = node i)
    (live : target > 0) (field : Fin 6) :
    1975010 ≤ target + field.val ∧ target + field.val < 1979210 := by
  rcases valid with zero | ⟨i, allocated, eq⟩
  · omega
  · unfold node at eq; omega

/-- Successful consumption advances the position by one. The final
anchor position may be tested, but cannot be read as a character. -/
theorem consume (pos length : Nat) (limit : length ≤ 512) (active : pos < length) :
    1995600 ≤ 1995600 + pos ∧ 1995600 + pos < 1996112 ∧ pos + 1 ≤ length := by omega

theorem repeat_step (done most before after length : Nat) (limit : most ≤ 1001)
    (running : done < most) (position : before ≤ after ∧ after ≤ length)
    (advanced : after ≠ before) :
    done ≤ 1000 ∧ done + 1 ≤ 1001 ∧ length - after < length - before := by omega

/-- 1985147 holds a single budget for all starting positions of a file.
Each outer matching iteration and class comparison takes one tick.
A miss can additionally skip at most one record per stack slot. Moving
to another starting position never resets the shared budget. -/
structure Progress where
  fuel : Nat
  skips : Nat
  starts : Nat

inductive Tick : Progress → Progress → Nat → Prop where
  | attempt (room : next ≤ 1158) :
      Tick ⟨remaining + 1, prior, starts⟩ ⟨remaining, next, starts⟩ 1
  | classItem : Tick ⟨remaining + 1, prior, starts⟩ ⟨remaining, prior, starts⟩ 1
  | skip : Tick ⟨fuel, prior + 1, starts⟩ ⟨fuel, prior, starts⟩ 0
  | start : Tick ⟨fuel, prior, starts + 1⟩ ⟨fuel, 0, starts⟩ 0

def rank (state : Progress) := 1159 * state.fuel + state.skips + state.starts

theorem progress {before after : Progress} {cost : Nat} (step : Tick before after cost) :
    rank after < rank before ∧ after.fuel + cost = before.fuel := by
  cases step <;> simp [rank] <;> omega

/-- A counter for charged comparisons and another for all modeled
iterations, including the otherwise uncharged backtracking loop. -/
inductive Steps : Progress → Progress → Nat → Nat → Prop where
  | refl : Steps first first 0 0
  | next (prior : Steps first middle charges total) (step : Tick middle last cost) :
      Steps first last (charges + cost) (total + 1)

theorem run_bound {first last : Progress} {charges total : Nat}
    (run : Steps first last charges total) :
    last.fuel + charges = first.fuel ∧ rank last + total ≤ rank first := by
  induction run with
  | refl => simp
  | next prior step ih => have := progress step; omega

/-- At most 513 starts are possible, including the empty suffix. A
bound on every finite trace also excludes arbitrarily long executions
of the modeled loops. This is not a bound on machine instructions. -/
theorem file_bound (length : Nat) (limit : length ≤ 512)
    {last : Progress} {charges total : Nat}
    (run : Steps ⟨200000, 0, length + 1⟩ last charges total) :
    charges ≤ 200000 ∧ total ≤ 231800513 := by
  have result := run_bound run
  simp only [rank] at result
  omega

theorem no_more_attempts (skips starts : Nat) (next : Progress) :
    ¬ Tick ⟨0, skips, starts⟩ next 1 := by
  intro step
  have := progress step
  simp at this

example : address 1157 + 4 = 1985009 := by decide
example : node 699 + 5 = 1979209 := by decide
example : continuation (continuation (continuation (244 % 8) 143) 191) 191 =
    1114111 := by decide

end Axiom.Native.Pattern
