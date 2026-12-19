import Axiom.NativeProjectNames

/-!
# Lexical declaration blocks

`compiler/scopes.ax` uses two consecutive signature rows per member.
The binding row has kind −17, then the raw spelling, prior link and
owning block. The following row holds its declaration. Direct lookup
walks one member list. Only the first name of a path may use parents.

This model assumes interned spellings, checked block IDs, valid parent
and alias targets, and exclusive use of each allocated signature. The
active block in cell 98 is supplied by the parser. The lists below are
witnesses for the physical links. No source syntax is interpreted here.
-/

namespace Axiom.Native.Scopes

def base (id : Nat) := 250000 + id * 12

theorem pair_layout (high scope : Nat) (counter : 363 ≤ high)
    (owner : 344 ≤ scope ∧ scope ≤ high) (room : high + 1 < 8191) :
    let node := high + 1
    let id := node + 1
    364 ≤ node ∧ node < id ∧ 364 < id ∧ id < 8192 ∧ id - 1 = node ∧
    98 < base scope ∧ base scope + 11 < base node ∧
    base node + 3 < base id ∧ base id + 11 < 348304 ∧
    (∀ old, old ≤ high → base old + 11 < base node) := by
  simp only [base]
  refine ⟨by omega, by omega, by omega, by omega, by omega, by omega, by omega,
    by omega, by omega, ?_⟩
  intro old bound; omega

structure Link where
  raw : Nat
  previous : Nat
  owner : Nat

/-- Only rows with kind −17 inhabit the link map. A block's head is
offset 1 of its own signature, zero for the empty list. -/
structure Table where
  high : Nat
  head : Nat → Nat
  link : Nat → Option Link

def scopeOf (t : Table) (id : Nat) : Nat :=
  if id ≤ 364 ∨ 8192 ≤ id then 0 else
    match t.link (id - 1) with
    | none => 0
    | some row => row.owner

abbrev Members := List (Nat × Nat)

inductive Chain (t : Table) (owner : Nat) : Nat → Members → Prop where
  | nil : Chain t owner 0 []
  | node {i : Nat} {row : Link} {rest : Members}
      (range : 364 ≤ i ∧ i < 8191) (stored : t.link i = some row)
      (parent : row.owner = owner) (earlier : row.previous < i)
      (tail : Chain t owner row.previous rest)
      (unique : ∀ id, (row.raw, id) ∉ rest) :
      Chain t owner i ((row.raw, i + 1) :: rest)

structure Valid (t : Table) : Prop where
  counter : 363 ≤ t.high ∧ t.high < 8192
  clear : ∀ i, t.high ≤ i → t.link i = none
  heads : ∀ owner, t.head owner < t.high
  lists : ∀ owner, ∃ rows, Chain t owner (t.head owner) rows

def empty : Table := ⟨363, fun _ => 0, fun _ => none⟩

theorem initial : Valid empty :=
  ⟨by decide, fun _ _ => rfl, fun _ => by simp [empty], fun _ => ⟨[], .nil⟩⟩

/-- The first argument is a proof bound on traversals. A successful
lookup returns the declaration ID, never the link ID. -/
def walk (t : Table) (raw : Nat) : Nat → Nat → Option Nat
  | 0, _ => none
  | fuel + 1, i =>
    if i = 0 then none else
    match t.link i with
    | none => none
    | some row => if row.raw = raw then some (i + 1) else walk t raw fuel row.previous

def direct (t : Table) (owner raw : Nat) :=
  if owner = 0 then none else walk t raw 8192 (t.head owner)

variable {t u : Table} {scope start raw id : Nat} {rows : Members}

theorem walk_exact (chain : Chain t scope start rows) (raw id fuel : Nat) (limit : start ≤ fuel) :
    walk t raw fuel start = some id ↔ (raw, id) ∈ rows := by
  induction chain generalizing fuel with
  | nil => cases fuel <;> simp [walk]
  | @node i row rest range stored parent earlier tail unique ih =>
    cases fuel with
    | zero => omega
    | succ n =>
      simp only [walk, if_neg (show i ≠ 0 by omega), stored, List.mem_cons, Prod.mk.injEq]
      by_cases same : row.raw = raw
      · subst raw
        simp [unique id, eq_comm]
      · rw [if_neg same, ih n (by omega)]
        simp [Ne.symm same]

theorem member_owner (chain : Chain t scope start rows) (member : (raw, id) ∈ rows) :
    364 < id ∧ id < 8192 ∧ scopeOf t id = scope := by
  induction chain with
  | nil => cases member
  | @node i row rest range stored parent earlier tail unique ih =>
    rcases List.mem_cons.mp member with here | prior
    · obtain ⟨rfl, rfl⟩ := Prod.mk.inj here
      refine ⟨by omega, by omega, ?_⟩
      rw [scopeOf, if_neg (by omega), Nat.add_sub_cancel, stored]
      exact parent
    · exact ih prior

theorem direct_exact (valid : Valid t) (active : scope ≠ 0)
    (chain : Chain t scope (t.head scope) rows) (raw id : Nat) :
    direct t scope raw = some id ↔ (raw, id) ∈ rows := by
  have := valid.counter
  have := valid.heads scope
  rw [direct, if_neg active]
  exact walk_exact chain _ _ _ (by omega)

theorem recovery (valid : Valid t) (found : direct t scope raw = some id) :
    364 < id ∧ id < 8192 ∧ scopeOf t id = scope := by
  by_cases zero : scope = 0
  · simp [direct, zero] at found
  obtain ⟨items, chain⟩ := valid.lists scope
  exact member_owner chain ((direct_exact valid zero chain _ _).mp found)

theorem distinct_owners (valid : Valid t) {other first second : Nat}
    (different : scope ≠ other)
    (a : direct t scope raw = some first) (b : direct t other raw = some second) :
    first ≠ second := by
  intro same
  subst second
  exact different ((recovery valid a).2.2.symm.trans (recovery valid b).2.2)

/-- Interning a name or allocating new rows above an old head leaves
every binding reachable through that head unchanged. -/
private theorem transfer (chain : Chain t scope start rows)
    (same : ∀ j, j ≤ start → u.link j = t.link j) : Chain u scope start rows := by
  induction chain with
  | nil => exact .nil
  | node range stored parent earlier tail unique ih =>
    exact .node range ((same _ (Nat.le_refl _)).trans stored) parent earlier
      (ih (fun j le => same j (by omega))) unique

/-- Other users of the shared counter can advance it between member
allocations. They cannot manufacture a binding row. -/
theorem advance (valid : Valid t) (n : Nat) (larger : t.high ≤ n) (room : n < 8192) :
    Valid { t with high := n } := by
  refine ⟨⟨Nat.le_trans valid.counter.1 larger, room⟩, ?_, ?_, ?_⟩
  · exact fun i live => valid.clear i (Nat.le_trans larger live)
  · exact fun owner => Nat.lt_of_lt_of_le (valid.heads owner) larger
  · intro owner
    obtain ⟨items, chain⟩ := valid.lists owner
    exact ⟨items, transfer chain (fun _ _ => rfl)⟩

def allowed (raw : Nat) (choice : Bool) :=
  decide ((321 ≤ raw ∧ raw ≤ 330) ∨ (choice = true ∧ raw = 319) ∨
    (344 < raw ∧ raw ≠ 355 ∧ raw ≠ 356 ∧ raw ≠ 357 ∧ raw ≠ 362 ∧ raw ≠ 363))

def push (t : Table) (scope raw : Nat) : Table where
  high := t.high + 2
  head owner := if owner = scope then t.high + 1 else t.head owner
  link i := if i = t.high + 1 then some ⟨raw, t.head scope, scope⟩ else t.link i

def declare (t : Table) (scope raw : Nat) (choice : Bool) : Option Table :=
  if allowed raw choice ∧ direct t scope raw = none ∧ t.high + 1 < 8191
  then some (push t scope raw) else none

theorem declare_gate (t : Table) (scope raw : Nat) (choice : Bool) :
    (declare t scope raw choice).isSome ↔
      allowed raw choice = true ∧ direct t scope raw = none ∧ t.high ≤ 8189 := by
  unfold declare
  have size : t.high + 1 < 8191 ↔ t.high ≤ 8189 := by omega
  simp only [size]
  split <;> simp_all

private theorem old_chain (valid : Valid t) (owner scope raw : Nat)
    (chain : Chain t owner (t.head owner) rows) :
    Chain (push t scope raw) owner (t.head owner) rows := by
  have := valid.heads owner
  exact transfer chain (by intro j le; simp [push, show j ≠ t.high + 1 by omega])

private theorem new_chain (valid : Valid t) (active : scope ≠ 0)
    (chain : Chain t scope (t.head scope) rows) (absent : direct t scope raw = none)
    (space : t.high + 1 < 8191) :
    let next := push t scope raw
    Chain next scope (next.head scope) ((raw, next.high) :: rows) := by
  have low := valid.counter.1
  simp only [push, ↓reduceIte]
  refine .node (row := ⟨raw, t.head scope, scope⟩) ⟨by omega, space⟩
    (if_pos rfl) rfl (Nat.lt_succ_of_lt (valid.heads scope))
    (old_chain valid scope scope raw chain) ?_
  intro id member
  have hit := (direct_exact valid active chain raw id).mpr member
  rw [absent] at hit
  contradiction

theorem allocation (valid : Valid t) (active : 344 ≤ scope ∧ scope ≤ t.high)
    {choice : Bool} (ok : declare t scope raw choice = some u) :
    Valid u ∧ u.high = t.high + 2 ∧ t.link (u.high-1) = none ∧
    scopeOf u u.high = scope ∧ direct u scope raw = some u.high ∧
    (∀ again, declare u scope raw again = none) ∧
    (∀ owner name, owner ≠ scope ∨ name ≠ raw →
      direct u owner name = direct t owner name) := by
  unfold declare at ok
  split at ok
  · next guard =>
    obtain rfl := Option.some.inj ok
    have counter := valid.counter
    have nonzero : scope ≠ 0 := by omega
    have space := guard.2.2
    have absent := guard.2.1
    let next := push t scope raw
    have good : Valid next := by
      refine ⟨by simp only [next, push]; omega, ?_, ?_, ?_⟩
      · intro i bound
        simp only [next, push] at bound ⊢
        rw [if_neg (by omega), valid.clear _ (by omega)]
      · intro owner
        have := valid.heads owner
        simp only [next, push]
        split <;> omega
      · intro owner
        obtain ⟨items, chain⟩ := valid.lists owner
        by_cases same : owner = scope
        · subst owner
          exact ⟨_, new_chain valid nonzero chain absent space⟩
        · refine ⟨items, ?_⟩
          have equal : next.head owner = t.head owner := by simp [next, push, same]
          rw [equal]
          exact old_chain valid owner scope raw chain
    obtain ⟨items, chain⟩ := valid.lists scope
    have extended := new_chain valid nonzero chain absent space
    have hit : direct next scope raw = some next.high :=
      (direct_exact good nonzero extended _ _).mpr (List.mem_cons_self)
    refine ⟨good, rfl, valid.clear _ (by simp only [push]; omega),
      (recovery good hit).2.2, hit, ?_, ?_⟩
    · intro again; simp [declare, show direct (push t scope raw) scope raw = _ from hit]
    · intro owner name different
      by_cases zero : owner = 0
      · simp [direct, zero]
      have same : ∀ id, direct next owner name = some id ↔ direct t owner name = some id := by
        intro id
        by_cases equal : owner = scope
        · subst owner
          rw [direct_exact good nonzero extended, direct_exact valid nonzero chain]
          simp [show name ≠ raw by exact different.resolve_left (by simp)]
        · obtain ⟨prior, old⟩ := valid.lists owner
          have unchanged : Chain next owner (next.head owner) prior := by
            rw [show next.head owner = t.head owner by simp [next, push, equal]]
            exact old_chain valid owner scope raw old
          rw [direct_exact good zero unchanged, direct_exact valid zero old]
      change direct next owner name = direct t owner name
      exact Option.ext same
  · contradiction

def words (row : Link) : List Int := [-17, row.raw, row.previous, row.owner]

theorem link_fields {choice : Bool} (ok : declare t scope raw choice = some u) :
    u.head scope = u.high - 1 ∧
    (u.link (u.high - 1)).map words = some ([-17, raw, t.head scope, scope] : List Int) ∧
    (∀ i, i ≤ t.high → u.link i = t.link i) ∧
    (∀ old, old ≤ t.high → scopeOf u old = scopeOf t old) := by
  unfold declare at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    refine ⟨by simp [push], by simp [push, words], ?_, ?_⟩
    · intro i old
      simp [push, show i ≠ t.high + 1 by omega]
    · intro id old
      simp [scopeOf, push, show id - 1 ≠ t.high + 1 by omega]
  · contradiction

/-- Parent is offset 2 of a −16 row. Target is offset 1 of a −18
alias and denotes the resolved block itself, even for a chain of aliases. -/
structure Blocks where
  kind : Nat → Int
  target : Nat → Nat
  parent : Nat → Nat

def root (b : Blocks) (id : Nat) : Option Nat :=
  if id < 344 ∨ 8192 ≤ id then none else
  if b.kind id = -16 then some id else
  if b.kind id = -18 then some (b.target id) else none

/-- A nested block points to an older enclosing block. The outermost
block has parent zero. The witness lists the current block first. -/
inductive Route (b : Blocks) : Nat → List Nat → Prop where
  | top : Route b 0 []
  | enter {owner rest} (inside : 344 ≤ owner ∧ owner < 8192)
      (older : b.parent owner < owner) (outer : Route b (b.parent owner) rest) :
      Route b owner (owner :: rest)

def search (t : Table) (b : Blocks) (raw : Nat) : Nat → Nat → Option Nat
  | 0, _ => none
  | fuel + 1, owner =>
    if owner = 0 then none else
    match direct t owner raw with
    | some id => some id
    | none => search t b raw fuel (b.parent owner)

def nearest (t : Table) (raw : Nat) : List Nat → Option Nat
  | [] => none
  | owner :: rest =>
    match direct t owner raw with
    | some id => some id
    | none => nearest t raw rest

variable {b : Blocks} {owners : List Nat}

private theorem route_bound (route : Route b start owners) : start ≤ 8192 := by
  cases route <;> omega

def block (b : Blocks) (id owner : Nat) : Blocks where
  kind i := if i = id then -16 else b.kind i
  target := b.target
  parent i := if i = id then owner else b.parent i

private theorem route_kept (route : Route b start owners) (id owner : Nat)
    (later : start < id) : Route (block b id owner) start owners := by
  induction route with
  | top => exact .top
  | @enter current rest inside older _ ih =>
    have saved : (block b id owner).parent current = b.parent current := by
      simp [block, Nat.ne_of_lt later]
    refine .enter inside (by rw [saved]; exact older) ?_
    rw [saved]
    exact ih (Nat.lt_trans older later)

/-- Installing a block keeps the entire old route. Restoring slot 98
from the parser's saved parent agrees with following the new descriptor
or recovering the owner from the binding row. -/
theorem nested_block (valid : Valid t) (active : 344 ≤ scope ∧ scope ≤ t.high)
    (route : Route b scope owners) {choice : Bool}
    (ok : declare t scope raw choice = some u) :
    let next := block b u.high scope
    root next u.high = some u.high ∧ next.parent u.high = scope ∧
    next.parent u.high = scopeOf u u.high ∧
    Route next u.high (u.high :: owners) ∧ Route next scope owners := by
  intro next
  obtain ⟨safe, bound, _, owner, _⟩ := allocation valid active ok
  have small := safe.counter.2
  have older := route_kept route u.high scope (by omega)
  have parent : next.parent u.high = scope := by simp [next, block]
  refine ⟨?_, parent, parent.trans owner.symm, .enter ⟨by omega, small⟩ (by omega) ?_, older⟩
  · rw [root, if_neg (by omega), if_pos (by simp [next, block])]
  · rw [parent]; exact older

theorem lexical (route : Route b scope owners) (t : Table) (raw fuel : Nat)
    (room : scope ≤ fuel) : search t b raw fuel scope = nearest t raw owners := by
  induction route generalizing fuel with
  | top => cases fuel <;> simp [search, nearest]
  | @enter owner rest inside older outer ih =>
    cases fuel with
    | zero => omega
    | succ n =>
      rw [search, if_neg (by omega), nearest, ih n (by omega)]

theorem closest {before after : List Nat} (route : Route b start (before ++ scope :: after))
    (absent : ∀ x ∈ before, direct t x raw = none)
    (hit : direct t scope raw = some id) : search t b raw 8192 start = some id := by
  have size := route_bound route
  rw [lexical route t raw _ size]
  clear route size
  induction before with
  | nil => simp [nearest, hit]
  | cons x xs ih =>
    rw [List.cons_append, nearest, absent x (by simp)]
    exact ih (fun i h => absent i (by simp [h]))

theorem only_ancestors (valid : Valid t) (route : Route b start owners)
    (hit : search t b raw 8192 start = some id) : scopeOf t id ∈ owners := by
  have size := route_bound route
  rw [lexical route t raw _ size] at hit
  clear route
  induction owners with
  | nil => contradiction
  | cons owner rest ih =>
    cases found : direct t owner raw with
    | none =>
      simp only [nearest, found] at hit
      exact List.mem_cons_of_mem _ (ih hit)
    | some selected =>
      simp only [nearest, found] at hit
      obtain rfl := Option.some.inj hit
      exact List.mem_cons.mpr (.inl (recovery valid found).2.2)

/-- A path stops at an ordinary declaration and leaves the remaining
field suffix for record handling. Once a block is selected, each dot
uses direct lookup, with no enclosing scope or file fallback. -/
def path (t : Table) (b : Blocks) : Nat → List Nat → Option Project.Result
  | current, [] => some (current, [])
  | current, name :: rest =>
    match root b current with
    | none => some (current, name :: rest)
    | some owner => (direct t owner name).bind fun next => path t b next rest

inductive Qualified (t : Table) (b : Blocks) : Nat → List Nat → Project.Result → Prop where
  | stop : Qualified t b i [] (i, [])
  | field (ordinary : root b i = none) : Qualified t b i (name :: rest) (i, name :: rest)
  | member (block : root b i = some owner) (directHit : direct t owner name = some j)
      (belongs : scopeOf t j = owner) (later : Qualified t b j rest result) :
      Qualified t b i (name :: rest) result

theorem qualified (valid : Valid t) (current : Nat) (names : List Nat) (result : Project.Result) :
    path t b current names = some result ↔ Qualified t b current names result := by
  constructor
  · intro hit
    induction names generalizing current with
    | nil =>
      rw [path] at hit
      obtain rfl := Option.some.inj hit
      exact .stop
    | cons name rest ih =>
      cases block : root b current with
      | none =>
        simp only [path, block, Option.some.injEq] at hit
        subst result
        exact .field block
      | some owner =>
        simp only [path, block] at hit
        obtain ⟨j, directHit, later⟩ := Option.bind_eq_some_iff.mp hit
        exact .member block directHit (recovery valid directHit).2.2 (ih j later)
  · intro route
    induction route with
    | stop => rfl
    | field ordinary => simp [path, ordinary]
    | member block found _ _ ih => simp [path, block, found, ih]

theorem no_fallback (t : Table) (b : Blocks) (current owner name : Nat) (rest : List Nat)
    (selected : root b current = some owner) (missing : direct t owner name = none) :
    path t b current (name :: rest) = none := by simp [path, selected, missing]

theorem alias_path (t : Table) (b : Blocks) (id owner : Nat) (name : Nat) (rest : List Nat)
    (range : 344 ≤ id ∧ id < 8192) (alias : b.kind id = -18)
    (target : b.target id = owner) (block : root b owner = some owner) :
    path t b id (name :: rest) = path t b owner (name :: rest) := by
  have same : root b id = some owner := by
    rw [root, if_neg (by omega), if_neg (by omega), if_pos alias, target]
  simp [path, same, block]

/-- The file layer hands an explicit target and its remaining suffix
to scopePath. A raw project miss returns the token directly. -/
def file (t : Table) (b : Blocks) (m : Memory) (owner : Project.File)
    (raw : Nat) (fields : List Nat) : Option Project.Result := do
  let selector ← Project.find m (Project.key owner raw)
  let (start, rest) ← Project.reference m owner raw fields
  if selector = 0 then some (start, rest) else path t b start rest

def value (t : Table) (b : Blocks) (scope : Nat) (locals : List Nat) (raw : Nat)
    (fields : List Nat) (fallback : Option Project.Result) : Option Project.Result :=
  if raw ∈ locals ∨ raw < 301 then some (raw, fields)
  else
    match search t b raw 8192 scope with
    | some member => path t b member fields
    | none => fallback

theorem binder_first (t : Table) (b : Blocks) (scope raw : Nat) (locals fields : List Nat)
    (fallback : Option Project.Result) :
    value t b scope (raw :: locals) raw fields fallback = some (raw, fields) := by simp [value]

theorem local_path (locals fields : List Nat) (fallback : Option Project.Result)
    (word : 301 ≤ raw) (free : raw ∉ locals) (localHit : search t b raw 8192 scope = some id) :
    value t b scope locals raw fields fallback = path t b id fields := by
  simp [value, free, Nat.not_lt.mpr word, localHit]

theorem imported_path (t : Table) (b : Blocks) (m : Memory) (owner dest : Project.File)
    (label member : Nat) (rest : List Nat)
    (stored : Project.Probe.lookup m (Project.key owner label) = some (Project.space dest))
    (name : 301 ≤ member ∧ member ≠ 302)
    (resolved : Project.own m (Project.key dest member) = some id) :
    file t b m owner label (member :: rest) = path t b id rest := by
  have positive : 0 < Project.space dest := by unfold Project.space; omega
  have found := (Project.found _ _ _ positive).mpr stored
  have next := (Project.namespace_alias m owner dest label stored).2 member rest
  rw [if_neg (by omega), resolved] at next
  simp [file, found, next, Nat.ne_of_gt positive]

end Axiom.Native.Scopes
