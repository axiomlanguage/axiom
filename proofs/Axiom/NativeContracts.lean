/-!
# Open function contracts and assembly dispatch

The table projects resolved function signatures. A missing row also
represents a non-function. Calls carry the argument types *after*
argument checking and conversions, plus the encoded op 14 arity.
Definitions represent the entire emitted body list, without a reachability
filter. Assume valid scanned positions and a faithful projection of all
call and definition instructions. The gate concerns contracts, body
availability and symbolic values. Parsing, source ownership resolution,
type conversions, stack verification, main's input/output convention
and assembly are separate.
-/

namespace Axiom.Native.Contracts

structure Owner where
  file : Nat
  scope : Nat
  deriving DecidableEq

structure Signature where
  owner : Owner
  args : List Nat
  result : Nat
  effects : Nat
  arity : 1 ≤ args.length ∧ args.length ≤ 6
  mask : effects < 2^62

structure Entry where
  sig : Signature
  marker : Int

inductive Body where
  | pending
  | inlineCode (start : Int)
  | separate (paren stop : Int)
  deriving DecidableEq

def dispatch (m : Int) : Body :=
  if m = 0 then .pending
  else if m > 0 then .inlineCode m
  else .separate ((-m).tdiv 2000000) ((-m) % 2000000)

def encode (paren stop : Int) := -(paren * 2000000 + stop)

theorem dispatch_exact (m : Int) :
    (dispatch m = .pending ↔ m = 0) ∧
    (0 < m → dispatch m = .inlineCode m) := by
  unfold dispatch
  split <;> simp_all <;> split <;> simp_all <;> omega

theorem body_span (paren stop : Int) (span : 1024 ≤ paren ∧ paren < stop ∧ stop ≤ 1941020) :
    let m := encode paren stop
    0 < paren * 2000000 ∧ paren * 2000000 < 2^63 ∧
    -(2^63) < m ∧ m < 0 ∧ -m < 2^63 ∧ dispatch m = .separate paren stop := by
  unfold encode
  dsimp only
  refine ⟨by omega, by omega, by omega, by omega, by omega, ?_⟩
  rw [dispatch, if_neg (by omega), if_neg (by omega), Int.neg_neg, Int.tdiv_eq_ediv]
  congr 1
  · split <;> omega
  · omega

theorem layout (id : Nat) (e : Entry) (i : Fin e.sig.args.length)
    (inRange : 302 ≤ id ∧ id < 8192) :
    let base := 250000 + 12 * id
    250000 ≤ base ∧ base + 3 + i.val < base + 9 ∧
    base + 9 < base + 10 ∧ base + 10 < base + 11 ∧ base + 11 < 348304 ∧
    (∀ j, id < j → base + 11 < 250000 + 12 * j) := by
  have := e.sig.arity
  dsimp
  refine ⟨by omega, by omega, by omega, by omega, by omega, ?_⟩
  intro j later; omega

structure Book where
  lookup : Nat → Option Entry
  definitions : List Nat

def written (book : Book) (id : Nat) :=
  match book.lookup id with
  | some e => e.marker != 0
  | none => false

structure Valid (book : Book) : Prop where
  ids : ∀ id e, book.lookup id = some e → 302 ≤ id ∧ id < 8192
  unique : book.definitions.Nodup
  complete : ∀ id, id ∈ book.definitions ↔ written book id = true

def empty : Book := ⟨fun _ => none, []⟩

theorem initial : Valid empty := by
  constructor <;> simp [empty, written]

/-- Append to the definition chain only when publishing a body. -/
def put (b : Book) (id : Nat) (entry : Entry) : Book where
  lookup j := if j = id then some entry else b.lookup j
  definitions := if entry.marker = 0 then b.definitions else b.definitions ++ [id]

variable {b out : Book} {id : Nat} {e : Entry}

theorem installed (valid : Valid b) (bound : 302 ≤ id ∧ id < 8192)
    (absent : written b id = false) (entry : Entry) : Valid (put b id entry) := by
  have missing : id ∉ b.definitions := by rw [valid.complete, absent]; simp
  constructor
  · intro j f found
    simp only [put] at found
    split at found
    · next eq => exact eq.symm ▸ bound
    · exact valid.ids _ _ found
  · simp only [put]
    split
    · exact valid.unique
    · simp only [List.nodup_append, List.mem_singleton]
      refine ⟨valid.unique, by simp, ?_⟩
      rintro a live _ rfl rfl
      contradiction
  · intro j
    by_cases same : j = id
    · subst j
      by_cases pending : entry.marker = 0 <;> simp [put, written, pending, missing]
    · have prior := valid.complete j
      unfold written at prior
      by_cases pending : entry.marker = 0 <;> simpa [put, written, pending, same] using prior

def fill (b : Book) (id : Nat) (owner : Owner) (arity : Nat) (paren stop : Int) : Option Book :=
  match b.lookup id with
  | none => none
  | some entry =>
    if 302 ≤ id ∧ id < 8192 ∧ entry.sig.owner = owner ∧
        entry.sig.args.length = arity ∧ entry.marker = 0 ∧
        1024 ≤ paren ∧ paren < stop ∧ stop ≤ 1941020
    then some (put b id {entry with marker := encode paren stop})
    else none

/-- The caller of fill first checks that a separate todo has not
already claimed the signature. A todo negates the source position of
the open name in word ten. It leaves the body marker at zero. -/
def fillAt (pos : Int) (b : Book) (id : Nat) (owner : Owner)
    (arity : Nat) (paren stop : Int) : Option Book :=
  if pos < 0 then none else fill b id owner arity paren stop

theorem todo_pending {pos : Int} (bound : 1024 ≤ pos ∧ pos < 1941020)
    {b : Book} {id : Nat} {e : Entry} (present : b.lookup id = some e)
    (pending : e.marker = 0) (owner : Owner) (arity : Nat) (paren stop : Int) :
    -1941020 < -pos ∧ -(-pos) = pos ∧ written b id = false ∧
    fillAt (-pos) b id owner arity paren stop = none ∧
    fillAt pos b id owner arity paren stop = fill b id owner arity paren stop := by
  simp [written, present, pending, fillAt, show ¬pos < 0 by omega]
  omega

theorem fill_gate (b : Book) (id : Nat) (owner : Owner) (arity : Nat) (paren stop : Int) :
    (fill b id owner arity paren stop).isSome ↔
      (∃ e, b.lookup id = some e ∧ 302 ≤ id ∧ id < 8192 ∧ e.sig.owner = owner ∧
        e.sig.args.length = arity ∧ e.marker = 0) ∧
      1024 ≤ paren ∧ paren < stop ∧ stop ≤ 1941020 := by
  cases h : b.lookup id <;> simp [fill, h, and_assoc]

theorem owner_only (known : b.lookup id = some e) (owner : Owner) (arity : Nat) (p q : Int)
    (elsewhere : e.sig.owner.file ≠ owner.file ∨ e.sig.owner.scope ≠ owner.scope) :
    fill b id owner arity p q = none := by
  have other : e.sig.owner ≠ owner := by
    intro equal
    simp [equal] at elsewhere
  simp [fill, known, other]

theorem fill_preserves (valid : Valid b) {owner : Owner} {arity : Nat} {p q : Int}
    (ok : fill b id owner arity p q = some out) :
    Valid out ∧ out.definitions = b.definitions ++ [id] ∧
    (∀ j, (out.lookup j).map Entry.sig = (b.lookup j).map Entry.sig) ∧
    (∀ j, j ≠ id → out.lookup j = b.lookup j) ∧
    (∀ owner' arity' p' q', fill out id owner' arity' p' q' = none) ∧
    ∃ e, b.lookup id = some e ∧ e.sig.owner = owner ∧ e.sig.args.length = arity ∧ e.marker = 0 ∧
      out.lookup id = some ⟨e.sig, encode p q⟩ ∧ dispatch (encode p q) = .separate p q := by
  cases h : b.lookup id with
  | none => simp [fill, h] at ok
  | some entry =>
    simp only [fill, h] at ok
    split at ok
    · next guard =>
      obtain rfl := Option.some.inj ok
      obtain ⟨_, _, same, count, pending, spanOK⟩ := guard
      have span := body_span p q spanOK
      have nonzero : encode p q ≠ 0 := by omega
      refine ⟨installed valid (valid.ids _ _ h) (by simp [written, h, pending]) _,
        by simp [put, nonzero], ?_, fun j ne => by simp [put, ne], ?_,
        entry, rfl, same, count, pending, by simp [put], span.2.2.2.2.2⟩
      · intro j
        by_cases eq : j = id <;> simp [put, eq, h]
      · intro owner' arity' p' q'
        simp [fill, put, nonzero]
    · contradiction

/-- The low-bit loop from allow, with a bound for the largest mask.
A zero requirement terminates immediately. -/
def allow : Nat → Nat → Nat → Bool
  | 0, need, _ => need == 0
  | n+1, need, available =>
    if need = 0 then true else
      decide (need % 2 ≤ available % 2) && allow n (need / 2) (available / 2)

def Includes (available required width : Nat) :=
  ∀ i, i < width → required / 2^i % 2 ≤ available / 2^i % 2

theorem effects (n required available : Nat) (fits : required < 2^n) :
    allow n required available = true ↔ Includes available required n := by
  induction n generalizing required available with
  | zero =>
    have zero : required = 0 := by simp at fits; omega
    simp [allow, zero, Includes]
  | succ n ih =>
    rw [Nat.pow_succ] at fits
    by_cases zero : required = 0
    · simp [allow, zero, Includes]
    have shift (v i : Nat) : v / 2 / 2^i = v / 2^(i+1) := by
      rw [Nat.div_div_eq_div_mul, Nat.pow_succ, Nat.mul_comm 2]
    rw [allow, if_neg zero, Bool.and_eq_true, decide_eq_true_eq, ih _ _ (by omega)]
    constructor
    · rintro ⟨first, rest⟩ i bound
      cases i with
      | zero => simpa using first
      | succ i => simpa only [shift] using rest i (by omega)
    · intro all
      refine ⟨by simpa using all 0 (by omega), ?_⟩
      intro i bound
      rw [shift, shift]
      exact all (i+1) (by omega)

inductive Mode where
  | check
  | assembly
  deriving DecidableEq

structure Call where
  target : Nat
  arity : Nat
  args : List Nat

/-- The caller's effect budget comes from its signature. Actual argument
types have already passed through the conversions in argumentValue. -/
def call (mode : Mode) (b : Book) (caller : Nat) (c : Call) : Option Nat :=
  match b.lookup caller, b.lookup c.target with
  | some fromRow, some dest =>
    if c.arity = dest.sig.args.length ∧ c.args = dest.sig.args ∧
      allow 62 dest.sig.effects fromRow.sig.effects = true ∧
      (mode = .check ∨ dest.marker ≠ 0)
    then some dest.sig.result else none
  | _, _ => none

theorem call_exact (mode : Mode) (b : Book) (caller : Nat) (c : Call) (r : Nat) :
    call mode b caller c = some r ↔
      ∃ fromRow dest, b.lookup caller = some fromRow ∧ b.lookup c.target = some dest ∧
      c.arity = dest.sig.args.length ∧ c.args = dest.sig.args ∧
      Includes fromRow.sig.effects dest.sig.effects 62 ∧
      (mode = .check ∨ dest.marker ≠ 0) ∧ dest.sig.result = r := by
  cases h : b.lookup caller with
  | none => simp [call, h]
  | some src =>
    cases d : b.lookup c.target with
    | none => simp [call, h, d]
    | some dest =>
      simp [call, h, d, effects 62 _ _ dest.sig.mask, and_assoc]

theorem open_call {caller : Nat} {c : Call}
    (source : b.lookup caller = some e) {dest : Entry}
    (pending : b.lookup c.target = some dest) (absent : dest.marker = 0) :
    (call .check b caller c = some dest.sig.result ↔
      c.arity = dest.sig.args.length ∧ c.args = dest.sig.args ∧
      Includes e.sig.effects dest.sig.effects 62) ∧ call .assembly b caller c = none := by
  simp [call, source, pending, absent, effects 62 _ _ dest.sig.mask]

private def bySignature (c : Call) : Option Signature → Option Signature → Option Nat
  | some caller, some dest =>
    if c.arity = dest.args.length ∧ c.args = dest.args ∧ allow 62 dest.effects caller.effects = true
    then some dest.result else none
  | _, _ => none

private theorem projected (b : Book) (caller : Nat) (c : Call) :
    call .check b caller c =
      bySignature c ((b.lookup caller).map Entry.sig) ((b.lookup c.target).map Entry.sig) := by
  cases h : b.lookup caller <;> cases d : b.lookup c.target <;>
    simp [call, h, d, bySignature]

/-- Attaching an implementation cannot change which calls typecheck,
the required effects or the result type. This also covers self calls. -/
theorem check_unchanged (valid : Valid b) {owner : Owner} {arity : Nat} {p q : Int}
    (ok : fill b id owner arity p q = some out) (caller : Nat) (c : Call) :
    call .check out caller c = call .check b caller c := by
  have same := (fill_preserves valid ok).2.2.1
  rw [projected, projected, same, same]

/-- Once owners have served their purpose, indexDefinitions overwrites
word 11 of each written function with −1. The initial owner is a file
index or source position, always nonnegative. -/
def stamp : List Nat → Nat → Int → Int
  | [], _, old => old
  | id :: rest, query, old => stamp rest query (if query = id then -1 else old)

theorem stamp_exact (ids : List Nat) (query : Nat) (old : Int) :
    stamp ids query old = if query ∈ ids then -1 else old := by
  induction ids generalizing old with
  | nil => simp [stamp]
  | cons id rest ih =>
    rw [stamp, ih]
    by_cases same : query = id <;> simp [same]

theorem indexed (valid : Valid b) (live : b.lookup id = some e) :
    stamp b.definitions id e.sig.owner.file = -1 ↔ e.marker ≠ 0 := by
  simp only [stamp_exact, valid.complete]
  by_cases openBody : e.marker = 0 <;> simp [written, live, openBody] <;> omega

/-- Only the projections relevant to the contract pass are retained.
The surrounding verifier supplies the current caller, value signature
kind and type, and handles ordinary instructions and stack heights. -/
inductive Op where
  | beginBody (id arity : Nat)
  | invoke (caller : Nat) (site : Call)
  | symbolic (id : Nat) (kind : Int) (declared operand : Nat)
  | other

def labels : List Op → List Nat
  | [] => []
  | .beginBody id _ :: rest => id :: labels rest
  | _ :: rest => labels rest

def permit (mode : Mode) (b : Book) : Op → Bool
  | .beginBody id arity =>
    match b.lookup id with
    | none => false
    | some dest => decide (arity = dest.sig.args.length ∧ dest.marker ≠ 0)
  | .invoke caller c => (call mode b caller c).isSome
  | .symbolic id kind ty operand =>
    decide (mode = .check ∧ 344 ≤ id ∧ id < 8192 ∧ kind = -15 ∧ ty = operand)
  | .other => true

theorem symbolic_only (b : Book) (id : Nat) (kind : Int) (ty operand : Nat) :
    let op := Op.symbolic id kind ty operand
    (permit .check b op = true ↔ 344 ≤ id ∧ id < 8192 ∧ kind = -15 ∧ ty = operand) ∧
      permit .assembly b op = false := by
  simp [permit]

def Resolved (ids : List Nat) : Op → Prop
  | .invoke _ c => c.target ∈ ids
  | .symbolic .. => False
  | _ => True

theorem op_gate (valid : Valid b) (op : Op) :
    permit .assembly b op = true ↔ permit .check b op = true ∧ Resolved b.definitions op := by
  cases op with
  | invoke caller c =>
    rw [Resolved, valid.complete]
    cases h : b.lookup caller <;> cases d : b.lookup c.target <;>
      simp [permit, call, h, d, written, and_assoc]
  | _ => simp [permit, Resolved]

/-- The comparison with the definition list is the abstract form of
checking successive op 11 entries and requiring cursor 24 to end at zero.
No control-flow or reachability filter is applied to the op 14 sites. -/
def gate (mode : Mode) (b : Book) (code : List Op) : Bool :=
  decide (mode = .check ∨ written b 302 = true) &&
    decide (labels code = b.definitions) && code.all (permit mode b)

theorem assembly_exact (valid : Valid b) (code : List Op) :
    gate .assembly b code = true ↔ gate .check b code = true ∧
      302 ∈ labels code ∧ ∀ op ∈ code, Resolved (labels code) op := by
  simp only [gate, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    op_gate valid, ← valid.complete]
  constructor
  · rintro ⟨⟨main, order⟩, all⟩
    refine ⟨⟨⟨Or.inl trivial, order⟩, fun op h => (all op h).1⟩, ?_, ?_⟩
    · rw [order]; exact main.resolve_left (by decide)
    · rw [order]; exact fun op h => (all op h).2
  · rintro ⟨⟨⟨_, order⟩, all⟩, main, resolved⟩
    rw [order] at main resolved
    exact ⟨⟨Or.inr main, order⟩, fun op h => ⟨all op h, resolved op h⟩⟩

theorem linked (valid : Valid b) {code : List Op} (ok : gate .assembly b code = true) :
    (labels code).Nodup ∧ 302 ∈ labels code ∧
    (∀ caller c, Op.invoke caller c ∈ code → c.target ∈ labels code) ∧
    (∀ id kind ty operand, Op.symbolic id kind ty operand ∉ code) := by
  obtain ⟨checked, entry, all⟩ := (assembly_exact valid code).mp ok
  simp only [gate, Bool.and_eq_true, decide_eq_true_eq] at checked
  have order := checked.1.2
  exact ⟨order.symm ▸ valid.unique, entry, fun caller c h => all (.invoke caller c) h,
    fun id kind ty value h => all (.symbolic id kind ty value) h⟩

theorem no_open_entry (b : Book) (code : List Op) (missing : written b 302 = false) :
    gate .assembly b code = false := by simp [gate, missing]

theorem no_unresolved {code : List Op} {caller : Nat} {c : Call} (valid : Valid b)
    (ok : gate .assembly b code = true) (site : Op.invoke caller c ∈ code) :
    ∃ dest, b.lookup c.target = some dest ∧ dest.marker ≠ 0 ∧
      c.arity = dest.sig.args.length ∧ c.args = dest.sig.args ∧ c.target ∈ labels code := by
  have all := ok
  simp only [gate, Bool.and_eq_true, List.all_eq_true] at all
  have passed := all.2 (Op.invoke caller c) site
  change (call .assembly b caller c).isSome = true at passed
  obtain ⟨r, found⟩ := Option.isSome_iff_exists.mp passed
  obtain ⟨_, dest, _, row, arity, args, _, gateOK, _⟩ := (call_exact _ _ _ _ _).mp found
  exact ⟨dest, row, gateOK.resolve_left (by decide), arity, args,
    (linked valid ok).2.2.1 caller c site⟩

private def unary : Signature := ⟨⟨0, 0⟩, [301], 301, 0, by decide, by decide⟩

private def sample : Book :=
  put (put (put empty 302 ⟨unary, 1024⟩) 400 ⟨unary, encode 1100 1130⟩)
    401 ⟨unary, 0⟩

private def cycle : List Op :=
  [.beginBody 302 1, .invoke 302 ⟨400, 1, [301]⟩,
   .beginBody 400 1, .invoke 400 ⟨302, 1, [301]⟩]

/-- The two written functions may call each other. The unused open
declaration is harmless until a call to it occurs anywhere in the stream. -/
theorem recursive_example :
    Valid sample ∧ gate .assembly sample cycle = true ∧
    gate .check sample (cycle ++ [.other, .invoke 400 ⟨401, 1, [301]⟩]) = true ∧
    gate .assembly sample (cycle ++ [.other, .invoke 400 ⟨401, 1, [301]⟩]) = false ∧
    gate .check sample (cycle ++ [.invoke 400 ⟨401, 1, [336]⟩]) = false := by
  refine ⟨?_, by decide⟩
  exact installed (installed (installed initial (by decide) rfl _) (by decide) rfl _)
    (by decide) rfl _

/-- The largest named effect bit cannot be silently dropped. The full
mask remains valid, including when every available effect is required. -/
theorem high_effect :
    allow 62 (2^61) (2^61 - 1) = false ∧
    allow 62 (2^62 - 1) (2^62 - 1) = true := by decide

end Axiom.Native.Contracts
