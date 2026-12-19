import Axiom.NativeRustSlots

/-!
# The native compiler's process entry

The driver accepts only ordinary assembly targets. Opcode and label
recovery from the linked compilers lives in CheckRustSlots.lean.
The argument model assumes a single invocation with live C strings.
-/
namespace Axiom.Native.Driver

open RustSlots RustSlots.Op

def accepts (word : Int) : Int := if 6 ≤ word ∧ word < 10 then 1 else 0

theorem targets (word : Int) :
    accepts word = 1 ↔ word = 6 ∨ word = 7 ∨ word = 8 ∨ word = 9 := by
  unfold accepts
  split <;> omega

theorem rejects_images : accepts 38 = 0 ∧ accepts 53 = 0 ∧ accepts 54 = 0 := by decide

def code : List Op :=
  [enter, arg, lit 6, Op.ge, dup, ifZero 4, popTop, arg, lit 10, Op.lt, ret, endFn]

theorem decision (word : Int) :
    run word 13 code [] = .returned (accepts word) := by
  by_cases lo : 6 ≤ word
  · by_cases hi : word < 10 <;> simp [run, runWith, code, accepts, lo, hi]
  · simp [run, runWith, code, accepts, lo]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (word : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (run word.toInt 13 code []) else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (word : Word) :
    evaluate cpu l image word = some (.returned (accepts word.toInt)) := by
  simp [evaluate, valid, same, decision]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (word : Word) : evaluate cpu l image word = none := by
  simp [evaluate, bad]

/-!
## Selection of the compiler output format

The caller passes its original input to the linked assembly predicate.
Only the two ELF words reach subtraction by 40. Only one of the four
assembly words reaches subtraction by 5.
-/
namespace TargetMode

def select (word : Int) : Int :=
  if word = 38 then 18 else if word = 53 ∨ word = 54 then word - 40
  else if accepts word = 0 then 0 else word - 5

theorem choices (word : Int) :
    select word = if word = 6 then 1 else if word = 7 then 2
      else if word = 8 then 3 else if word = 9 then 4
      else if word = 38 then 18 else if word = 53 then 13
      else if word = 54 then 14 else 0 := by
  unfold select accepts
  repeat' first | omega | split

/-- The command table has 57 one-based positions before the terminator.
The byte scanner and the output stream are tested separately. -/
def listed (driver : Bool) : List Int :=
  ((List.range' 1 57).map Int.ofNat).filter fun word =>
    select word != 0 && (!driver || accepts word == 1)

theorem inventory : listed false = [6, 7, 8, 9, 38, 53, 54] ∧
    listed true = [6, 7, 8, 9] := by decide

theorem listed_iff (driver : Bool) (word : Int) :
    word ∈ listed driver ↔ select word ≠ 0 ∧ (driver = false ∨ accepts word = 1) := by
  rw [choices, targets]
  cases driver
  · rw [inventory.1]
    simp only [List.mem_cons, List.not_mem_nil, or_false, true_or, and_true]
    repeat' first | omega | split
  · rw [inventory.2]
    simp only [List.mem_cons, List.not_mem_nil, or_false, Bool.true_eq_false, false_or]
    repeat' first | omega | split

def instructions : List Op :=
  [enter, arg, lit 38, Op.eq, ifZero 3, lit 18, ret, jumpNext,
   arg, lit 53, Op.eq, dup, lit 0, Op.eq, ifZero 4, popTop, arg, lit 54, Op.eq,
   ifZero 5, arg, lit 40, Op.sub, ret, jumpNext,
   arg, callOne, lit 0, Op.eq, ifZero 3, lit 0, ret, jumpNext,
   arg, lit 5, Op.sub, ret, endFn]

def invoke (word : Int) := run word 13 Driver.code []

theorem invoked (word : Int) : invoke word = .returned (accepts word) :=
  Driver.decision word

set_option maxRecDepth 8192 in
set_option maxHeartbeats 1000000 in
theorem decision (w : Int) :
    runWith w 0 0 38 instructions [] invoke = .returned (select w) := by
  by_cases wasm : w = 38
  · subst w
    decide
  by_cases first : w = 53
  · subst w
    decide
  by_cases second : w = 54
  · subst w
    decide
  by_cases hit : 6 ≤ w ∧ w < 10
  · have safe : signed (w-5) := by unfold signed; omega
    simp [runWith, instructions, invoked, select, accepts, safe, hit, wasm, first, second]
  · simp [runWith, instructions, invoked, select, accepts, hit, wasm, first, second]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry instructions

def linked (cpu : Target) (caller helper : Link) (image predicate : RustSlots.Bytes) : Prop :=
  fits cpu caller = true ∧ fits cpu helper = true ∧ caller.callee = helper.entry ∧
  caller.depthTrap = helper.depthTrap ∧ caller.listCount = helper.listCount ∧
  caller.gridCount = helper.gridCount ∧ caller.textState = helper.textState ∧
  image = bytes cpu caller ∧ predicate = Driver.bytes cpu helper

instance (cpu : Target) (c h : Link) (i p : RustSlots.Bytes) :
    Decidable (linked cpu c h i p) := by unfold linked; infer_instance

def evaluate (cpu : Target) (caller helper : Link) (image predicate : RustSlots.Bytes)
    (w : Word) : Option Outcome :=
  if linked cpu caller helper image predicate then
    some (runWith w.toInt 0 0 38 instructions [] invoke)
  else none

theorem machine (cpu : Target) (caller helper : Link) (image predicate : RustSlots.Bytes)
    (checked : linked cpu caller helper image predicate) (w : Word) :
    evaluate cpu caller helper image predicate w = some (.returned (select w.toInt)) := by
  simp [evaluate, checked, decision]

theorem rejects (cpu : Target) (caller helper : Link) (image predicate : RustSlots.Bytes)
    (different : caller.callee ≠ helper.entry ∨ image ≠ bytes cpu caller ∨
      predicate ≠ Driver.bytes cpu helper) (w : Word) :
    evaluate cpu caller helper image predicate w = none := by
  have bad : ¬linked cpu caller helper image predicate := by
    rintro ⟨_, _, destination, _, _, _, _, body, target⟩
    rcases different with h | h | h
    · exact h destination
    · exact h body
    · exact h target
  simp [evaluate, bad]

end TargetMode

/-- Arguments after the optional compiler prefix. An empty suffix must
not request the compiler's stdin bootstrap protocol. -/
def arguments : List String → List String
  | [] => ["axiomc", "--help"]
  | first::rest => "axiomc" :: first :: rest

theorem first_command (args : List String) :
    (arguments args)[1]? = some (args.headD "--help") := by cases args <;> rfl

theorem preserves_arguments (first : String) (rest : List String) :
    (arguments (first :: rest)).drop 1 = first :: rest := by rfl

/-- A trailing null pointer is not an empty argument. Only index argc
holds this sentinel. A failed count conversion never reaches the caller. -/
def vector (xs : List String) := (arguments xs).map some ++ [none]

theorem frame (xs : List String) (fitsCount : (arguments xs).length < 2^31) :
    let n := (arguments xs).length
    2 ≤ n ∧ n < 2^31 ∧ (vector xs).length = n + 1 ∧
    (vector xs)[n]? = some none ∧
    ∀ i, i < n → (vector xs)[i]? = some ((arguments xs)[i]?) := by
  intro n
  have size : 2 ≤ n := by cases xs <;> simp [n, arguments]
  refine ⟨size, fitsCount, by simp [vector, n], ?_, ?_⟩
  · simp [vector, n]
  · intro i hi
    have bound : i < ((arguments xs).map some).length := by simpa [n] using hi
    rw [vector, List.getElem?_append_left bound, List.getElem?_map, List.getElem?_eq_getElem hi]
    rfl

end Axiom.Native.Driver
