import Axiom.NativeSignatures

/-!
# Direct frame accesses in emitted function bodies

The signature checker fixes entries and complete epilogues. Check the
remaining lines for frame-pointer, saved-link and depth-register uses.
Only the local reads and writes from emit.ax, arm.ax and x86.ax are
permitted there. The checker also verifies that splitting at functions
and returns loses no lines from the first AxFn label to the end.

The semantics below projects the direct local accesses visited in one
frame. Events need not visit every line and may repeat on a loop. They
have arbitrary store values. Operand writes and call setup use the layout
of NativeCalls.Activity. This assumes the emitted dialect, a stable frame
pointer during visits and entry through the checked sequences. It does
not decode arbitrary assembly, account for aliases through other registers,
prove operand-stack discipline or check initialization of local values.
-/

namespace Axiom.Native.FrameAccess

open Guards Guards.Frames Signatures Call

structure Local where
  slot : Fin 32
  store : Bool
  deriving DecidableEq

def displacement (op : Local) := 8 * (op.slot.val + 1)

/-- The immediates are byte distances below the current frame pointer. -/
def spelling (arm : Bool) (op : Local) : String :=
  let d := displacement op
  if arm then
    if op.store then s!"    stur x0, [x29, #-{d}]"
    else s!"    ldur x0, [x29, #-{d}]"
  else if op.store then s!"    movq %rax, -{d}(%rbp)"
  else s!"    movq -{d}(%rbp), %rax"

def locals : List Local :=
  (List.finRange 32).flatMap fun i => [⟨i, false⟩, ⟨i, true⟩]

private def table (arm : Bool) := locals.map fun a => (spelling arm a, a)

/-- Keep a fixed table for each architecture so the full compiler listing
can be checked without rebuilding the same strings at each local access. -/
def decode (p : Platform) (line : String) : Option Local :=
  (if p.arm then table true else table false).lookup line

theorem decoded {p : Platform} {line : String} {a : Local} (ok : decode p line = some a) :
    line = spelling p.arm a := by
  have mem : (line, a) ∈ table p.arm := by
    unfold decode at ok
    have same : (if p.arm then table true else table false) = table p.arm := by
      cases p.arm <;> rfl
    rw [same] at ok
    obtain ⟨_, _, eq, _⟩ := List.lookup_eq_some_iff.mp ok
    rw [eq]
    simp
  obtain ⟨b, _, eq⟩ := List.mem_map.mp mem
  have := Prod.mk.inj eq
  exact this.1.symm.trans (congrArg (spelling p.arm) this.2)

/-- The ordinary emitter uses x29 and rbp for local accesses. A depth
update, frame replacement or implicit return here is also disallowed. -/
def sensitive (p : Platform) (line : String) : Bool :=
  if p.arm then
    line.contains "x29" || line.contains "w29" || line.contains "x19" ||
    line.contains "w19" || line.contains "x30" || line.contains "w30" ||
    line.contains "fp" || line.contains "lr" || line.startsWith "    ret"
  else
    line.contains "%rbp" || line.contains "%ebp" || line.contains "%bp" ||
    line.contains "%r15" || line.startsWith "    leave" ||
    line.startsWith "    enter" || line.startsWith "    ret"

def allowed (p : Platform) (line : String) := !sensitive p line || (decode p line).isSome

def middle (p : Platform) (flags : Pools) (row : Row) (body : Lines) :=
  body.tail.drop (Signatures.start p flags row).length

def ending (p : Platform) (flags : Pools) (row : Row) (part : Lines) : Lines :=
  if part.getLastD "" == "    ret" then epilogue p flags (Lifetime.reclaim row.result) else []

def interior (p : Platform) (flags : Pools) (row : Row) (part : Lines) : Lines :=
  part.take (part.length - (ending p flags row part).length)

def checkPart (p : Platform) (flags : Pools) (row : Row) (part : Lines) : Bool :=
  let core := interior p flags row part
  (core ++ ending p flags row part == part) && core.all (allowed p)

def checkBody (p : Platform) (flags : Pools) (row : Row) (body : Lines) : Bool :=
  let rest := middle p flags row body
  let blocks := pieces rest
  blocks.flatten == rest && blocks.all (checkPart p flags row)

/-- This is a strengthening of the signature-directed check. A source
manifest from an unrelated program cannot be trusted as type information. -/
def check (p : Platform) (lines : Lines) (text : String) : Option Manifest := do
  let m ← checkListing p lines text
  let fs := routines lines
  if fs.flatten == lines.dropWhile (fun s => !s.startsWith "AxFn") &&
      (m.rows.zip fs).all (fun pair => checkBody p m.flags pair.1 pair.2)
    then some m else none

variable {p : Platform} {lines : Lines} {text : String} {m : Manifest}
  {row : Row} {body part : Lines} {line : String}

theorem checked (ok : check p lines text = some m) :
    checkListing p lines text = some m ∧
    (routines lines).flatten = lines.dropWhile (fun s => !s.startsWith "AxFn") ∧
    ∀ pair ∈ m.rows.zip (routines lines), checkBody p m.flags pair.1 pair.2 = true := by
  unfold check at ok
  obtain ⟨manifest, valid, h⟩ := Option.bind_eq_some_iff.mp ok
  dsimp only at h
  split at h
  · next all =>
    cases Option.some.inj h
    simp only [Bool.and_eq_true, List.all_eq_true, beq_iff_eq] at all
    exact ⟨valid, all⟩
  · contradiction

def SiteLine (p : Platform) (flags : Pools) (row : Row) (body : Lines) (line : String) :=
  ∃ block ∈ pieces (middle p flags row body), line ∈ interior p flags row block

/-- All lines after the label are covered by the exact entry and a
partition into independently checked interiors and return sequences. -/
theorem partition (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines)) :
    let blocks := pieces (middle p m.flags row body)
    body.tail = Signatures.start p m.flags row ++ blocks.flatten ∧
    ∀ block ∈ blocks,
      block = interior p m.flags row block ++ ending p m.flags row block ∧
      ∀ l ∈ interior p m.flags row block, allowed p l = true := by
  obtain ⟨valid, _, all⟩ := checked ok
  have entry := (frame_exact ((paired valid).2.2.2 _ pair)).2.2.2.1
  simp only [accepts, Bool.and_eq_true, List.isPrefixOf_iff_prefix] at entry
  have h := all _ pair
  simp only [checkBody, checkPart, Bool.and_eq_true, List.all_eq_true, beq_iff_eq] at h
  intro blocks
  constructor
  · rw [show blocks.flatten = middle p m.flags row body from h.1]
    obtain ⟨rest, eq⟩ := entry.1
    unfold middle Signatures.start
    rw [← eq, List.drop_left]
  · intro block mem
    exact ⟨(h.2 _ mem).1.symm, (h.2 _ mem).2⟩

theorem classified (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines))
    (site : SiteLine p m.flags row body line) (uses : sensitive p line) :
    ∃ a, decode p line = some a ∧ line = spelling p.arm a := by
  obtain ⟨block, mem, inside⟩ := site
  have safe := ((partition ok pair).2 _ mem).2 _ inside
  simp only [allowed, uses, Bool.not_true, Bool.false_or] at safe
  obtain ⟨a, h⟩ := Option.isSome_iff_exists.mp safe
  exact ⟨a, h, decoded h⟩

/-- Both architectures address these slots by subtracting a small
positive displacement. Model the actual machine subtraction before
interpreting the address as a location on the stack tape. -/

def address (fp : Word) (a : Local) : Word :=
  fp - BitVec.ofNat 64 (displacement a)

theorem displacement_range (a : Local) :
    8 ≤ displacement a ∧ displacement a ≤ 256 ∧ displacement a % 8 = 0 := by
  unfold displacement
  omega

theorem location (fp : Word) (room : 304 ≤ fp.toNat) (a : Local) :
    ((address fp a).toNat : Int) = (fp.toNat : Int) + localByte a.slot 0 := by
  have limit := displacement_range a
  have immediate : (BitVec.ofNat 64 (displacement a)).toNat = displacement a := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
  rw [address, BitVec.toNat_sub_of_le (by rw [BitVec.le_def, immediate]; omega), immediate]
  unfold displacement localByte at *
  omega

/-- Every byte addressed lies in the 256-byte local region. All five
counter words are strictly lower and saved control words strictly higher. -/
theorem byte_bounds (fp : Word) (room : 304 ≤ fp.toNat) (a : Local) (byte : Fin 8)
    (i : Fin 5) (j : Fin 8) :
    let point := (address fp a).toNat + byte.val
    fp.toNat - 256 ≤ point ∧ point < fp.toNat ∧ point < 2^64 ∧
    (fp.toNat : Int) + counterByte i j < point ∧
      (fp.toNat % 8 = 0 → (address fp a).toNat % 8 = 0) := by
  have here := location fp room a
  have lower := (counter_layout i j a.slot 0 0 byte).2.2.2.2
  have upper := fp.isLt
  intro point
  unfold localByte at *
  unfold point
  omega

theorem checked_address (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines))
    (site : SiteLine p m.flags row body line) (uses : sensitive p line)
    (fp : Word) (room : 304 ≤ fp.toNat) :
    ∃ a, line = spelling p.arm a ∧
      ((address fp a).toNat : Int) = (fp.toNat : Int) + localByte a.slot 0 ∧
      ∀ byte : Fin 8, fp.toNat - 256 ≤ (address fp a).toNat + byte.val ∧
        (address fp a).toNat + byte.val < fp.toNat := by
  obtain ⟨a, _, textEq⟩ := classified ok pair site uses
  refine ⟨a, textEq, location fp room a, ?_⟩
  intro b
  have h := byte_bounds fp room a b 0 0
  exact ⟨h.1, h.2.1⟩

structure Event where
  line : String
  value : Word

/-- Ignore the read result and allow any source value for a store. -/
def applyLocal (fp : Word) (a : Local) (value : Word) (before : Tape) : Tape :=
  if a.store then written before (address fp a).toNat value else before

def execute (p : Platform) (fp : Word) (before : Tape) : List Event → Option Tape
  | [] => some before
  | e :: rest => do
    let a ← decode p e.line
    execute p fp (applyLocal fp a e.value before) rest

def Visits (p : Platform) (flags : Pools) (row : Row) (body : Lines) (trace : List Event) :=
  ∀ e ∈ trace, SiteLine p flags row body e.line ∧ sensitive p e.line = true

variable {trace : List Event} {fp : Word} {before after : Tape}

/-- Repetitions and any choice of branches are covered. A selected line
cannot silently disappear on a failed decode. -/
theorem total (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines))
    (visits : Visits p m.flags row body trace) (fp : Word) (before : Tape) :
    ∃ after, execute p fp before trace = some after := by
  induction trace generalizing before with
  | nil => exact ⟨before, rfl⟩
  | cons e rest ih =>
    obtain ⟨site, uses⟩ := visits e (by simp)
    obtain ⟨a, hit, _⟩ := classified ok pair site uses
    rw [execute, hit]
    exact ih (fun x mem => visits x (by simp [mem])) _

/-- Each decoded local store realizes the localWrite constructor at the
actual machine address. A following operand write or nested call can be
handled separately by the existing Activity rules. -/
theorem prepend (room : 304 ≤ fp.toNat) (ran : execute p fp before trace = some after)
    {budget left : Word} {last : Tape} {depth : Nat}
    (next : Activity fp.toNat after budget last left depth) :
    Activity fp.toNat before budget last left depth := by
  induction trace generalizing before with
  | nil =>
    have same := Option.some.inj ran
    exact same.symm ▸ next
  | cons e rest ih =>
    rw [execute] at ran
    obtain ⟨a, _, tail⟩ := Option.bind_eq_some_iff.mp ran
    have activity := ih tail
    unfold applyLocal at activity
    split at activity
    · rw [location fp room a] at activity
      exact .localWrite a.slot e.value activity
    · exact activity

/-- Counter snapshots, saved control data and the caller's entire live
region survive any finite trace of checked direct accesses. -/
theorem protected_words (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines))
    (visits : Visits p m.flags row body trace) (room : 304 ≤ fp.toNat)
    (before : Tape) (budget : Word) :
    ∃ after, execute p fp before trace = some after ∧
      Activity fp.toNat before budget after budget 0 ∧ Above fp.toNat before after ∧
      ∀ i : Fin 5, after (fp.toNat + counterByte i 0) = before (fp.toNat + counterByte i 0) := by
  obtain ⟨out, ran⟩ := total ok pair visits fp before
  have activity := prepend room ran (Activity.done (budget := budget))
  exact ⟨out, ran, activity, untouched activity, region_preserved activity⟩

/-- Every routine, including the last one, is paired with a checked row.
The zip cannot truncate the suffix of a listing. -/

theorem listed (ok : check p lines text = some m) (member : body ∈ routines lines) :
    ∃ row, (row, body) ∈ m.rows.zip (routines lines) ∧ body.head? = some (label row) := by
  have valid := paired (checked ok).1
  obtain ⟨i, atBody⟩ := List.mem_iff_getElem?.mp member
  have bound : i < m.rows.length := by
    rw [valid.2.2.1]
    exact (List.getElem?_eq_some_iff.mp atBody).choose
  have pair : (m.rows[i], body) ∈ m.rows.zip (routines lines) :=
    List.mem_of_getElem? (i := i)
      (List.getElem?_zip_eq_some.mpr ⟨List.getElem?_eq_getElem bound, atBody⟩)
  exact ⟨_, pair, (frame_exact (valid.2.2.2 _ pair)).1⟩

/-- Interleave visits with the existing assumptions for operand pushes
and well-nested calls. An inner body must itself come from this listing.
The local case takes the actual visited text. It does not take a typed
local slot as a premise. The fallback in getD is unreachable by total. -/
inductive Walk (p : Platform) (lines : Lines) (m : Manifest) :
    Row → Lines → Word → Tape → Word → Tape → Word → Nat → Prop where
  | done : Walk p lines m entryRow routine ptr mem budget mem budget 0
  | batch (events : List Event) (seen : Visits p m.flags entryRow routine events)
      (next : Walk p lines m entryRow routine ptr ((execute p ptr mem events).getD mem)
        budget last left depth) :
    Walk p lines m entryRow routine ptr mem budget last left depth
  | operand (i : Fin 64) (v : Word)
      (next : Walk p lines m entryRow routine ptr
        (written mem ((ptr.toNat : Int) + operandByte i 0) v) budget last left depth) :
    Walk p lines m entryRow routine ptr mem budget last left depth
  | child (site : Site) (pending : Nat) (result : Word) (counters : Tape)
      (target : (childRow, childBody) ∈ m.rows.zip (routines lines))
      (arity : childRow.arity = site.args.length)
      (space : pending + site.args.length ≤ 64)
      (placed : site.top = (ptr.toNat : Int) - 304 - 16 * pending)
      (entering : enter budget = some fresh)
      (childFp : Word) (addressEq : site.fp = childFp.toNat) (childRoom : 304 ≤ childFp.toNat)
      (inside : Walk p lines m childRow childBody childFp
        (saveRegion site.fp (openFrame site mem) counters) fresh inner counter innerPeak)
      (next : Walk p lines m entryRow routine ptr
        (written inner (resultAt site) result) (counter + 1) last left restPeak) :
    Walk p lines m entryRow routine ptr mem budget last left (max (innerPeak + 1) restPeak)

theorem simulated (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines)) (room : 304 ≤ fp.toNat)
    {budget left : Word} {peak : Nat}
    (walk : Walk p lines m row body fp before budget after left peak) :
    Activity fp.toNat before budget after left peak := by
  induction walk with
  | done => exact .done
  | batch events seen _ ih =>
    have cont := ih pair room
    obtain ⟨_, ran⟩ := total ok pair seen _ _
    rw [ran] at cont
    exact prepend room ran cont
  | operand i v _ ih => exact .pushWord i v (ih pair room)
  | child site pending result counters target _ space placed entering childFp addressEq childRoom
      _ _ inner next =>
    have sub := inner target childRoom
    rw [← addressEq] at sub
    exact .nested site pending result counters space placed entering sub (next pair room)

theorem nested_preservation (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines)) (room : 304 ≤ fp.toNat)
    {used peak : Nat} {left : Word} (depth : used ≤ 512)
    (walk : Walk p lines m row body fp before (remaining used) after left peak) :
    Above fp.toNat before after ∧ left = remaining used ∧ used + peak ≤ 512 ∧
    ∀ i : Fin 5, after (fp.toNat + counterByte i 0) = before (fp.toNat + counterByte i 0) := by
  have h := simulated ok pair room walk
  obtain ⟨untouched, same, limit⟩ := balanced h used depth rfl
  exact ⟨untouched, same, limit, region_preserved h⟩

/-- Instantiates the signature and lifetime theorem from checked visits.
Arguments and heap operations retain the hypotheses of that theorem. -/
theorem returned_handle (ok : check p lines text = some m)
    (pair : (row, body) ∈ m.rows.zip (routines lines))
    (site : ReturnSite p m.flags row body part) (room : 304 ≤ fp.toNat)
    {s t : Lifetime.Heap} {v : Lifetime.Value}
    (safe : Lifetime.Safe s) (run : Lifetime.Run s t)
    (typed : Lifetime.compatible row.result v) (live : Lifetime.Live t.mark v)
    {other : Tape} {budget left : Word} {peak : Nat}
    (active : RegionCalls.present m.flags s.mark)
    (walk : Lifetime.reclaim row.result = true → Walk p lines m row body fp
      (saveRegion fp.toNat before (RegionCalls.image m.flags fp.toNat s.mark other))
      budget after left peak) :
    let returned := if Lifetime.reclaim row.result then
        Lifetime.restore (RegionCalls.decode m.flags fp.toNat after) t else t
    Lifetime.Safe returned ∧ Lifetime.Live returned.mark v ∧
    Lifetime.inspect returned v = Lifetime.inspect t v ∧
    (Lifetime.reference row.result → returned = t) := by
  obtain ⟨_, rfl, _, _, result⟩ :=
    return_preserved (checked ok).1 pair site safe run typed live active
      (fun scalar => simulated ok pair room (walk scalar))
  exact ⟨result.1, result.2.2.1, result.2.2.2.1, result.2.2.2.2.2.2⟩

end Axiom.Native.FrameAccess
