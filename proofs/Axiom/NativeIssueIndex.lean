import Axiom.NativeImports
import Axiom.NativeImportPolicy

/-!
# The workspace-only binding counter

Model compiler/workspace-issues.ax after queued dependencies have reached
terminal states. Status zero represents an unsupported alias with no target.
The structural reader supplies a finite chain of lexical
parents and one immutable record per binding. Spelling is the sequence
of token bytes after stripping the outer quotes of kind 257, as in
valueSame. It does not decode escapes. A missing name position is none,
distinct from the spelling of an empty quoted name.

The table is cleared for this pass. The upper extension of the store is
also used for project rendering in another mode. These models must not
run at the same time. We assume well-formed structural records and
source spans and no other table writers. The first local declaration
replaces a provisional import representative. Further records never
replace a local representative.
-/

namespace Axiom.Native.IssueIndex
open ImportPolicy ImportPolicy.ImportIssue

abbrev size := 12007
abbrev start := 2048576

structure Key where
  owner : Nat
  spelling : Imports.Name
  deriving DecidableEq

def mix (h : Nat) (b : BitVec 8) := (h * 131 + b.toNat) % size
def hash (k : Key) := k.spelling.foldl mix (k.owner % size)
def bucket (k : Key) (i : Nat) := (hash k + i) % size
def addr (p : Nat) := start + 4 * p

theorem hash_step (h : Nat) (b : BitVec 8) (bound : h < size) :
    h * 131 + b.toNat < 2^63 ∧ mix h b < size := by
  have := b.isLt
  unfold mix size at *
  omega

theorem probing (k : Key) (i : Nat) :
    bucket k 0 = hash k ∧ bucket k (i + 1) = (bucket k i + 1) % size ∧
    bucket k i < size := by
  have bound (s : Imports.Name) (n : Nat) (small : n < size) : s.foldl mix n < size := by
    induction s generalizing n with
    | nil => exact small
    | cons b _ ih => exact ih _ (hash_step _ b small).2
  have low : hash k < size := bound _ _ (Nat.mod_lt _ (by decide))
  unfold bucket
  rw [Nat.add_zero, Nat.mod_eq_of_lt low, Nat.mod_add_mod, Nat.add_assoc]
  exact ⟨rfl, rfl, Nat.mod_lt _ (by decide)⟩

theorem no_repeat (k : Key) (i j : Nat) (a : i < size) (b : j < size) :
    bucket k i = bucket k j ↔ i = j := by
  unfold bucket
  unfold size at *
  omega

theorem covers (k : Key) (p : Nat) (valid : p < size) :
    ∃ i < size, bucket k i = p := by
  refine ⟨(p + size - hash k % size) % size, Nat.mod_lt _ (by decide), ?_⟩
  unfold bucket
  rw [Nat.add_mod_mod, ← Nat.mod_add_mod (hash k)]
  unfold size at *
  omega

theorem slot_bounds (p : Nat) (valid : p < size) (f : Fin 4) :
    2048515 < addr p ∧ start ≤ addr p + f.val ∧ addr p + f.val < 2096604 ∧
    addr p + 4 ≤ 2096604 ∧ (addr p + 4 = 2096604 ↔ p = 12006) := by
  unfold addr start size at *
  omega

theorem distinct_cells (p q : Nat) (i j : Fin 4) :
    addr p + i.val = addr q + j.val ↔ p = q ∧ i = j := by
  unfold addr
  omega

theorem address (t : Target) (base : Word) (fits : Storage.Fits .extended base)
    (p : Nat) (valid : p < size) (f : Fin 4) :
    let k := addr p + f.val
    (Storage.address .extended t base (BitVec.ofNat 64 k)).map BitVec.toNat =
      some (base.toNat + k * 8) ∧ base.toNat + k * 8 + 7 < base.toNat + Storage.bytes .extended := by
  have := slot_bounds p valid f
  exact Storage.indexed .extended t base fits _ (by simp only [Storage.words]; omega)

/-- The file root occupies the first row of a nonempty index. Any
additional roots, nameless imports or uses only reduce the bound. -/
theorem record_limit (additional : Nat) (fit : 2000010 + 8 * (additional + 1) ≤ 2048500) :
    additional ≤ 6060 ∧ ∀ i, i ≤ additional → ∀ f : Fin 8,
      2000010 ≤ 2000010 + i * 8 + f.val ∧ 2000010 + i * 8 + f.val < 2048500 := by
  refine ⟨by omega, ?_⟩
  intro i hi f
  exact (Imports.index_capacity i f).2 (by omega)

structure Row where
  key : Key
  representative : Nat
  imports : Nat
  locals : Nat
  draft : Bool

abbrev Table := Nat → Option Row

def stop (t : Table) (k : Key) (p : Nat) :=
  (t p).all fun row => decide (row.key = k)

def probe (t : Table) (k : Key) (i : Nat) : Nat → Option Nat
  | 0 => none
  | fuel + 1 =>
    if stop t k (bucket k i) then some (bucket k i) else probe t k (i + 1) fuel

def issueSlot (t : Table) (k : Key) := probe t k 0 size
def lookup (t : Table) (k : Key) := (issueSlot t k).bind t

/-- A collision on the hash alone can never be a match. -/
theorem probe_hit {t : Table} {k : Key} {i n p : Nat} (got : probe t k i n = some p) :
    p < size ∧ stop t k p = true ∧ ∀ row, t p = some row →
      row.key.owner = k.owner ∧ row.key.spelling = k.spelling := by
  induction n generalizing i with
  | zero => contradiction
  | succ n ih =>
    rw [probe] at got
    split at got
    · rename_i yes
      cases Option.some.inj got
      refine ⟨(probing k i).2.2, yes, ?_⟩
      intro row live
      have same : row.key = k := by simpa [stop, live] using yes
      exact ⟨congrArg Key.owner same, congrArg Key.spelling same⟩
    · exact ih got

private theorem exhausted {t : Table} {k : Key} {i n : Nat} (fail : probe t k i n = none)
    (j : Nat) (inside : i ≤ j ∧ j < i + n) : t (bucket k j) ≠ none := by
  induction n generalizing i with
  | zero => omega
  | succ n ih =>
    rw [probe] at fail
    split at fail
    · contradiction
    · rename_i miss
      by_cases eq : j = i
      · subst j; intro free; simp [stop, free] at miss
      · exact ih fail (by omega)

def Sparse (t : Table) (n : Nat) :=
  ∃ cells : List Nat, cells.length ≤ n ∧ ∀ p, t p ≠ none → p ∈ cells

private theorem count_slots (n : Nat) (cells : List Nat)
    (all : ∀ i, i < n → i ∈ cells) : n ≤ cells.length := by
  induction n generalizing cells with
  | zero => omega
  | succ n ih =>
    have mem := all n (by omega)
    have pos := List.length_pos_of_mem mem
    have small := ih (cells.erase n) (fun i lt =>
      (List.mem_erase_of_ne (by omega)).mpr (all i (by omega)))
    rw [List.length_erase_of_mem mem] at small
    omega

theorem free_slot {t : Table} (sparse : Sparse t 12006) : ∃ p, p < size ∧ t p = none := by
  obtain ⟨cells, short, seen⟩ := sparse
  apply Classical.byContradiction
  intro no
  have filled : size ≤ cells.length := count_slots size cells fun i lt =>
    seen i (fun empty => no ⟨i, lt, empty⟩)
  unfold size at filled
  omega

theorem search_total {t : Table} (sparse : Sparse t 12006) (k : Key) :
    ∃ p, issueSlot t k = some p := by
  cases found : issueSlot t k with
  | some p => exact ⟨p, rfl⟩
  | none =>
    obtain ⟨p, bound, free⟩ := free_slot sparse
    obtain ⟨i, ok, rfl⟩ := covers k p bound
    exact False.elim (exhausted found i (by omega) free)

def Visible (t : Table) : Prop := ∀ p r, t p = some r → issueSlot t r.key = some p
def write (t : Table) (p : Nat) (r : Row) : Table := fun q => if q = p then some r else t q

private theorem stable {t : Table} {k : Key} {p q i n : Nat} {r : Row}
    (found : probe t k i n = some q) (allowed : stop t r.key p = true)
    (target : stop (write t p r) k q = true) :
    probe (write t p r) k i n = some q := by
  induction n generalizing i with
  | zero => contradiction
  | succ n ih =>
    rw [probe] at found ⊢
    split at found
    · cases Option.some.inj found
      exact if_pos target
    · rename_i miss
      have skip : stop (write t p r) k (bucket k i) ≠ true := by
        by_cases same : bucket k i = p
        · rw [same] at miss ⊢
          cases before : t p with
          | none => simp [stop, before] at miss
          | some old =>
            have eq : old.key = r.key := by simpa [stop, before] using allowed
            simpa [stop, before, eq, write] using miss
        · simpa [stop, write, same] using miss
      rw [if_neg skip]
      exact ih found

theorem update_visible {t : Table} {p : Nat} {r : Row}
    (valid : Visible t) (atSlot : issueSlot t r.key = some p) :
    Visible (write t p r) := by
  have allowed := (probe_hit atSlot).2.1
  intro q e hit
  by_cases same : q = p
  · subst q
    have eq : r = e := by simpa [write] using hit
    subst e
    exact stable atSlot allowed (by simp [write, stop])
  · have old : t q = some e := by simpa [write, same] using hit
    exact stable (valid q e old) allowed (by simp [stop, hit])

theorem find_iff {t : Table} (valid : Visible t) (k : Key) (r : Row) :
    lookup t k = some r ↔ r.key = k ∧ ∃ p, t p = some r := by
  constructor
  · intro hit
    cases chosen : issueSlot t k with
    | none => simp [lookup, chosen] at hit
    | some p =>
      have present : t p = some r := by simpa [lookup, chosen] using hit
      have same := (probe_hit chosen).2.1
      exact ⟨by simpa [stop, present] using same, p, present⟩
  · rintro ⟨rfl, p, present⟩
    simp [lookup, valid p r present, present]

/-- Even when the updated slot was the old empty stop for another
spelling, lookup still agrees for every key except the updated one. -/
theorem unrelated {t : Table} {p : Nat} {r : Row} {k : Key}
    (valid : Visible t) (atSlot : issueSlot t r.key = some p) (ne : k ≠ r.key) :
    lookup (write t p r) k = lookup t k := by
  have after := update_visible valid atSlot
  have different (e : Row) (key : e.key = k) (q : Nat) :
      write t p r q = some e ↔ t q = some e := by
    by_cases same : q = p
    · subst q
      constructor
      · intro hit
        have eq : r = e := by simpa [write] using hit
        exact False.elim (ne (eq ▸ key.symm))
      · intro old
        have taken := (probe_hit atSlot).2.1
        simp [stop, old, key, ne] at taken
    · simp [write, same]
  have iff (e : Row) : lookup (write t p r) k = some e ↔ lookup t k = some e := by
    rw [find_iff after, find_iff valid]
    exact and_congr_right fun eq => exists_congr fun q => different e eq q
  cases found : lookup (write t p r) k with
  | some e => exact ((iff e).mp found).symm
  | none =>
    cases old : lookup t k with
    | none => rfl
    | some e => rw [(iff e).mpr old] at found; contradiction

structure Record where
  address : Nat
  key : Option Key
  kind : Int
  status : Nat

def Record.imported (r : Record) := r.kind == -1 || r.kind == -3
def importsOf (r : Option Row) := (r.map Row.imports).getD 0
def localsOf (r : Option Row) := (r.map Row.locals).getD 0
def draftOf (r : Option Row) := (r.map Row.draft).getD false

def bump (e : Record) (k : Key) (old : Option Row) : Row :=
  ⟨k, if e.imported = false ∧ localsOf old = 0 then e.address else
        (old.map Row.representative).getD e.address,
    importsOf old + (if e.imported then 1 else 0),
    localsOf old + (if e.imported then 0 else 1),
    draftOf old || (e.imported && e.status == 3)⟩

/-- Record lists are newest first. The tail has already been processed
when the head is added. A missing name contributes no row. -/
def add (t : Table) (e : Record) : Option Table :=
  match e.key with
  | none => some t
  | some k => (issueSlot t k).map fun p => write t p (bump e k (t p))

def indexIssues : List Record → Option Table
  | [] => some (fun _ => none)
  | e :: rest => (indexIssues rest).bind fun t => add t e

def tally (k : Key) : List Record → Option Row
  | [] => none
  | e :: rest =>
    let old := tally k rest
    if e.key = some k then some (bump e k old) else old

def names (rs : List Record) := (rs.filter (fun r => r.key.isSome)).length

structure Built (rs : List Record) (t : Table) : Prop where
  spaced : Sparse t (names rs)
  valid : Visible t
  exactCount : ∀ k, lookup t k = tally k rs

/-- Exact counts follow from a successful build even when many
records share a key and the raw number of names exceeds the slots. -/
theorem accepted (rs : List Record) (out : Table) (done : indexIssues rs = some out) :
    Built rs out := by
  induction rs generalizing out with
  | nil =>
    simp only [indexIssues, Option.some.injEq] at done
    subst out
    refine ⟨⟨[], by decide, by simp⟩, by simp [Visible], ?_⟩
    intro k
    unfold lookup
    cases issueSlot (fun _ => none) k <;> rfl
  | cons e rs ih =>
    have le : names rs ≤ names (e :: rs) := by
      cases tag : e.key <;> simp [names, tag]
    cases earlier : indexIssues rs with
    | none => simp [indexIssues, earlier] at done
    | some t =>
      have good := ih t earlier
      rw [indexIssues, earlier, Option.bind_some] at done
      obtain ⟨cells, count, cover⟩ := good.spaced
      cases key : e.key with
      | none =>
        simp only [add, key, Option.some.injEq] at done
        subst out
        refine ⟨⟨cells, Nat.le_trans count le, cover⟩, good.valid, ?_⟩
        intro k
        simp [tally, key, good.exactCount]
      | some k =>
        obtain ⟨p, found, answer⟩ : ∃ p, issueSlot t k = some p ∧
            write t p (bump e k (t p)) = out := by
          cases hit : issueSlot t k with
          | none => simp [add, key, hit] at done
          | some p => exact ⟨p, rfl, by simpa [add, key, hit] using done⟩
        subst out
        let row := bump e k (t p)
        have atSlot : issueSlot t row.key = some p := found
        have valid := update_visible good.valid atSlot
        refine ⟨?_, valid, ?_⟩
        · refine ⟨p :: cells, ?_, ?_⟩
          · simpa [names, key] using count
          · intro q present
            by_cases same : q = p
            · simp [same]
            · exact List.mem_cons_of_mem _ (cover _ (by simpa [write, same] using present))
        · intro query
          by_cases same : query = k
          · subst query
            have old : t p = tally k rs := by simpa [lookup, found] using good.exactCount k
            have current := (find_iff valid k row).mpr ⟨rfl, p, by simp [write]⟩
            rw [current, tally]
            simp [row, key, old]
          · rw [unrelated good.valid atSlot same, good.exactCount]
            simp [tally, key, Ne.symm same]

/-- An upper bound on occurrences suffices for totality. Successful
tables with more occurrences satisfy the previous theorem as well. -/
theorem indexed (rs : List Record) (limit : names rs ≤ 12006) :
    ∃ t, indexIssues rs = some t ∧ Built rs t := by
  suffices ready : ∃ t, indexIssues rs = some t by
    obtain ⟨t, h⟩ := ready
    exact ⟨t, h, accepted rs t h⟩
  induction rs with
  | nil => exact ⟨_, rfl⟩
  | cons e rs ih =>
    have le : names rs ≤ names (e :: rs) := by cases tag : e.key <;> simp [names, tag]
    obtain ⟨t, earlier⟩ := ih (Nat.le_trans le limit)
    rw [indexIssues, earlier, Option.bind_some]
    cases key : e.key with
    | none => exact ⟨t, by simp [add, key]⟩
    | some k =>
      obtain ⟨cells, count, cover⟩ := (accepted rs t earlier).spaced
      obtain ⟨p, found⟩ := search_total (t := t)
        ⟨cells, Nat.le_trans count (Nat.le_trans le limit), cover⟩ k
      exact ⟨write t p (bump e k (t p)), by simp [add, key, found]⟩

theorem counted (k : Key) (rs : List Record) :
    importsOf (tally k rs) = (rs.filter fun e => e.key == some k && e.imported).length ∧
    localsOf (tally k rs) = (rs.filter fun e => e.key == some k && !e.imported).length ∧
    draftOf (tally k rs) = rs.any (fun e => e.key == some k && e.imported && e.status == 3) := by
  induction rs with
  | nil => exact ⟨rfl, rfl, rfl⟩
  | cons e rs ih =>
    obtain ⟨imp, own, draft⟩ := ih
    by_cases same : e.key = some k
    · cases role : e.imported <;>
        simp [tally, same, bump, role, importsOf, localsOf, draftOf] at imp own draft ⊢ <;>
        simp [imp, own, draft, Bool.or_comm]
    · have miss : (e.key == some k) = false := by simp [same]
      simpa [tally, same, miss] using And.intro imp (And.intro own draft)

/-- Even with the root counted among the records, at most 6060 can
contribute names. The count for a lexical key never exceeds this. -/
theorem with_root (rs : List Record) (root : Record) (anonymous : root.key = none)
    (fit : 2000010 + 8 * (rs.length + 1) ≤ 2048500) :
    ∃ t, indexIssues (rs ++ [root]) = some t ∧ Built (rs ++ [root]) t := by
  have count : rs.length ≤ 12006 := Nat.le_trans (record_limit _ fit).1 (by decide)
  apply indexed
  simpa [names, anonymous] using Nat.le_trans (List.length_filter_le (fun r : Record =>
    r.key.isSome) rs) count

def issueScope (t : Table) (name : Imports.Name) : List Nat → Option Row
  | [] => none
  | scope :: rest =>
    match lookup t ⟨scope, name⟩ with
    | some r => some r
    | none => issueScope t name rest

theorem nearest {t : Table} {rs : List Record} (built : Built rs t)
    (name : Imports.Name) (scope : Nat) (before after : List Nat)
    (absent : ∀ owner ∈ before, tally ⟨owner, name⟩ rs = none)
    (r : Row) (hit : tally ⟨scope, name⟩ rs = some r) :
    issueScope t name (before ++ scope :: after) = some r := by
  induction before with
  | nil => simp [issueScope, built.exactCount, hit]
  | cons owner tail ih =>
    simp only [List.forall_mem_cons] at absent
    simp [issueScope, built.exactCount, absent.1, ih absent.2]

theorem collision {t : Table} {rs : List Record} (built : Built rs t) (k : Key) :
    localDecision ⟨true, decide (importsOf (lookup t k) > 1),
      decide (localsOf (lookup t k) > 0)⟩ = localCollision ↔
    (rs.filter fun e => e.key == some k && e.imported).length > 1 ∨
    (rs.filter fun e => e.key == some k && !e.imported).length > 0 := by
  obtain ⟨imp, own, _⟩ := counted k rs
  rw [(ImportPolicy.collision _).1, built.exactCount]
  simp [imp, own]

/-- A checked quoted path is nonempty. Both the original import and the
diagnostic location just inside the actual leaf path remain in bounds. -/
theorem packed_origin (command quote last : Int)
    (ok : 1 ≤ command ∧ command ≤ quote ∧ quote + 2 < last ∧ last ≤ 1939997) :
    let origin := command * 2000000 + quote
    0 < origin ∧ origin < 2^63 ∧ origin.tdiv 2000000 = command ∧
    origin % 2000000 = quote ∧ origin % 2000000 + 1 = quote + 1 ∧
    1 ≤ quote + 1 ∧ quote + 1 < last - 1 ∧ quote + 1 < 1939997 := by
  intro origin
  have positive : 0 < origin := by unfold origin; omega
  rw [Int.tdiv_eq_ediv_of_nonneg (by omega)]
  unfold origin
  omega

theorem binding_target (slot count : Nat) (live : slot < count ∧ count ≤ 1024) :
    let target := -(1985200 + slot * 8 : Int)
    1985200 ≤ -target ∧ -target < 1985200 + (count : Int) * 8 ∧
    -target % 8 = 0 ∧ -target + 6 < 1993392 ∧ -(2^63) < target ∧ target < 0 := by
  have := Imports.row_key slot (by omega)
  omega

/-- After bindingTarget checks a nonzero row and terminal state. The draft
bit can affect a reference but never makes a requested export known. -/
def targetDecision (state : Nat) (whole : Bool) : Option ImportIssue :=
  if 2 ≤ state ∧ state ≤ 5 then
    some (importDecision ⟨true, true, true, state != 5, state == 3, state == 4, whole, whole⟩)
  else none

theorem inspection (state : Nat) (whole : Bool) :
    (targetDecision state whole = none ↔ state < 2 ∨ 5 < state) ∧
    (targetDecision state whole = some inspectExports ↔ state = 2 ∧ whole = false) ∧
    (targetDecision state whole = some importOk ↔ state = 4 ∧ whole = true) := by
  unfold targetDecision
  split
  · rename_i terminal
    have : state = 2 ∨ state = 3 ∨ state = 4 ∨ state = 5 := by omega
    rcases this with rfl | rfl | rfl | rfl <;> cases whole <;> decide
  · simp; omega

/-- The -4 request checks its file without installing a lexical key.
This includes an actual source with an empty list of requested names. -/
theorem anonymous_request (t : Table) (id : Nat) :
    (∀ state, add t ⟨id, none, -4, state⟩ = some t) ∧
    targetDecision 2 false = some inspectExports ∧
    exportDecision ⟨inspectExports, false, false⟩ = importOk ∧
    targetDecision 3 false = some draftFile ∧
    targetDecision 4 false = some wholeDocumentRequired ∧
    targetDecision 5 false = some unavailableFile := by
  exact ⟨fun _ => rfl, by decide⟩

/-- The presence test for a named export counts only local declarations
in the target scope. It does not by itself prove uniqueness. -/
theorem supplied {t : Table} {rs : List Record} (built : Built rs t)
    (k : Key) (state : Nat) (whole : Bool) :
    (targetDecision state whole = some inspectExports ∧
      exportDecision ⟨inspectExports, true, decide (localsOf (lookup t k) > 0)⟩ = importOk) ↔
    state = 2 ∧ whole = false ∧
      0 < (rs.filter fun e => e.key == some k && !e.imported).length := by
  rw [(inspection state whole).2.1, (exports _).2, built.exactCount, (counted k rs).2.1]
  simp [and_assoc]

theorem count_bound (k : Key) (rs : List Record) :
    importsOf (tally k rs) + localsOf (tally k rs) ≤ names rs := by
  induction rs with
  | nil => exact Nat.le_refl 0
  | cons e rs ih =>
    by_cases same : e.key = some k
    · have more : names (e :: rs) = names rs + 1 := by simp [names, same]
      rw [more, tally]
      simp only [if_pos same, importsOf, localsOf, bump, Option.map_some, Option.getD_some]
      unfold importsOf localsOf at ih
      split <;> omega
    · have le : names rs ≤ names (e :: rs) := by
        cases tag : e.key <;> simp [names, tag]
      simpa only [tally, if_neg same] using Nat.le_trans ih le

/-- Both spellings hash to the last slot. An import missing its file
and a draft alias both count. The same spelling has another owner too. -/
def collisionTest : Option Bool := do
  let a : Key := ⟨2000010, [98,115,116]⟩
  let b : Key := ⟨2000010, [99,76,71]⟩
  let other : Key := ⟨2000018, a.spelling⟩
  let t ← indexIssues [⟨2000058, none, -4, 5⟩, ⟨2000050, some other, 0, 0⟩,
    ⟨2000042, some a, -1, 3⟩, ⟨2000034, some b, 0, 0⟩, ⟨2000026, some a, -1, 5⟩]
  return hash a == 12006 && hash b == 12006 && issueSlot t b == some 0 &&
    importsOf (lookup t a) == 2 && draftOf (lookup t a) && localsOf (lookup t b) == 1 &&
    !draftOf (issueScope t a.spelling [2000018,2000010])

#guard collisionTest == some true

/- Multiplicity follows Native.Workspace.member in compiler/model.axiom.
The first key is selected by issueScope. Later keys have no parent
fallback. Assume the sibling list enumerates the records in this scope,
each at its own nonzero address. For an import, the requested spelling
and root come from its checked binding, not the spelling at the use. -/

inductive Matches where
  | absent | unique | ambiguous
  deriving DecidableEq

def classify (n : Nat) : Matches :=
  if n = 0 then .absent else if n = 1 then .unique else .ambiguous

def member (parent child : Matches) :=
  if parent = .unique then child else Matches.absent

def own (rs : List Record) (k : Key) :=
  rs.filter fun e => e.key == some k && !e.imported

def aliases (rs : List Record) (k : Key) :=
  rs.filter fun e => e.key == some k && e.imported

theorem multiplicity {t : Table} {rs : List Record} (built : Built rs t) (k : Key) :
    importsOf (lookup t k) = (aliases rs k).length ∧
    localsOf (lookup t k) = (own rs k).length := by
  rw [built.exactCount]
  exact ⟨(counted k rs).1, (counted k rs).2.1⟩

/-- The abstract lookup returns the sole local declaration.
`direct_owner` below identifies the selected physical record. -/
def issueOwner (t : Table) (rs : List Record) (k : Key) :=
  if localsOf (lookup t k) = 1 then (own rs k).head? else none

theorem owner_exact {t : Table} {rs : List Record} (built : Built rs t) (k : Key)
    (r : Record) : issueOwner t rs k = some r ↔ own rs k = [r] := by
  rw [issueOwner, (multiplicity built k).2]
  cases own rs k with
  | nil => simp
  | cons d rest => cases rest <;> simp

def follow (t : Table) (rs : List Record) (k : Key) : List Imports.Name → Nat
  | [] => localsOf (lookup t k)
  | name :: tail => match issueOwner t rs k with
    | none => 0
    | some d => follow t rs ⟨d.address, name⟩ tail

theorem member_step (t : Table) (rs : List Record) (k : Key) (name : Imports.Name)
    (tail : List Imports.Name) :
    classify (follow t rs k (name :: tail)) =
      member (classify (localsOf (lookup t k)))
        (classify ((((own rs k).head?).map fun d => follow t rs ⟨d.address, name⟩ tail).getD 0)) := by
  rw [follow, issueOwner]
  generalize localsOf (lookup t k) = n
  cases (own rs k).head? <;> unfold member classify <;> grind

inductive Path (rs : List Record) : Key → List Imports.Name → Key → Prop where
  | leaf (k) : Path rs k [] k
  | next {k d name tail last} : own rs k = [d] → Path rs ⟨d.address, name⟩ tail last →
      Path rs k (name :: tail) last

/-- Exactly one owned declaration at every prefix, but *all* owned
declarations at the leaf. An ambiguous prefix yields no matches. -/
theorem final_count {t : Table} {rs : List Record} (built : Built rs t)
    (k : Key) (tail : List Imports.Name) (n : Nat) (positive : n ≠ 0) :
    follow t rs k tail = n ↔ ∃ last, Path rs k tail last ∧ (own rs last).length = n := by
  induction tail generalizing k with
  | nil =>
    rw [follow, (multiplicity built k).2]
    exact ⟨fun eq => ⟨k, .leaf k, eq⟩, by rintro ⟨last, path, eq⟩; cases path; exact eq⟩
  | cons name tail ih =>
    rw [follow]
    constructor
    · intro eq
      split at eq
      · exact False.elim (positive eq.symm)
      · rename_i d chosen
        obtain ⟨last, path, found⟩ := (ih _).mp eq
        exact ⟨last, .next ((owner_exact built k d).mp chosen) path, found⟩
    · rintro ⟨last, path, eq⟩
      cases path with
      | next one rest =>
        rw [(owner_exact built _ _).mpr one]
        exact (ih _).mpr ⟨last, rest, eq⟩

def importedCount (t : Table) (rs : List Record) (r : Record) (root : Nat)
    (requested : Option Imports.Name) (tail : List Imports.Name) :=
  if r.kind = -1 ∧ r.status = 2 then
    match requested.toList ++ tail with
    | [] => 1
    | name :: rest => follow t rs ⟨root, name⟩ rest
  else 0

def referenceCount (t : Table) (rs : List Record) (k : Key) (root : Nat)
    (requested : Option Imports.Name) (tail : List Imports.Name) :=
  if importsOf (lookup t k) = 0 then follow t rs k tail
  else if importsOf (lookup t k) = 1 ∧ localsOf (lookup t k) = 0 then
    match aliases rs k with
    | [r] => importedCount t rs r root requested tail
    | _ => 0
  else 0

theorem imported_path {t : Table} {rs : List Record} (built : Built rs t)
    (k : Key) (r : Record) (root : Nat) (one : aliases rs k = [r]) (noneLocal : own rs k = [])
    (ready : r.kind = -1 ∧ r.status = 2) :
    referenceCount t rs k root none [] = 1 ∧
    ∀ name tail, referenceCount t rs k root none (name :: tail) =
        follow t rs ⟨root, name⟩ tail ∧
      referenceCount t rs k root (some name) tail = follow t rs ⟨root, name⟩ tail := by
  simp [referenceCount, (multiplicity built k).1, (multiplicity built k).2,
    importedCount, one, noneLocal, ready.1, ready.2]

theorem reference_issue (count : Nat) (draft uncertain : Bool) :
    let result := referenceDecision ⟨decide (count ≠ 0), decide (count > 1), draft, uncertain⟩
    (result = importOk ↔ classify count = .unique) ∧
    (result = multipleReferences ↔ classify count = .ambiguous) ∧
    (count = 0 → result = if draft then draftReference else
      if uncertain then draftValue else absentReference) := by
  simp only [referenceDecision, classify, decide_eq_true_eq]
  grind

/-- The slot representative still refers to an actual record of this
key, whether it is an alias or the declaration sought by issueOwner. -/
theorem representative (rs : List Record) (k : Key) (r : Row)
    (hit : tally k rs = some r) :
    ∃ d ∈ rs, d.key = some k ∧ d.address = r.representative := by
  induction rs generalizing r with
  | nil => contradiction
  | cons e rest ih =>
    by_cases same : e.key = some k
    · simp only [tally, same, ↓reduceIte, Option.some.injEq] at hit
      subst r
      cases old : tally k rest with
      | none => exact ⟨e, by simp, same, by simp [bump]⟩
      | some row =>
        by_cases replace : e.imported = false ∧ localsOf (some row) = 0
        · exact ⟨e, by simp, same, by simp [bump, replace]⟩
        · obtain ⟨d, present, key, eq⟩ := ih row old
          exact ⟨d, List.mem_cons_of_mem _ present, key, by simp [bump, eq, replace]⟩
    · obtain ⟨d, present, ok⟩ := ih r (by simpa [tally, same] using hit)
      exact ⟨d, List.mem_cons_of_mem _ present, ok⟩

theorem selected_owner {t : Table} {rs : List Record} (built : Built rs t)
    (k : Key) (sole : localsOf (lookup t k) = 1)
    (r : Record) (present : r ∈ rs) (same : r.key = some k) (localOnly : r.imported = false) :
    issueOwner t rs k = some r := by
  have found : r ∈ own rs k := by simp [own, same, localOnly, present]
  rw [(multiplicity built k).2] at sole
  rw [owner_exact built]
  cases list : own rs k with
  | nil => rw [list] at sole; contradiction
  | cons d rest =>
    rw [list] at found sole
    cases rest <;> simp_all

theorem local_representative (rs : List Record) (k : Key) (r : Row)
    (hit : tally k rs = some r) (has : 0 < r.locals) :
    ∃ d ∈ rs, d.key = some k ∧ d.imported = false ∧ d.address = r.representative := by
  induction rs generalizing r with
  | nil => contradiction
  | cons e rest ih =>
    by_cases same : e.key = some k
    · simp only [tally, same, ↓reduceIte, Option.some.injEq] at hit
      subst r
      by_cases rep : e.imported = false ∧ localsOf (tally k rest) = 0
      · exact ⟨e, by simp, same, rep.1, by simp [bump, rep]⟩
      · have prior : 0 < localsOf (tally k rest) := by
          simp only [bump] at has
          cases he : e.imported <;> simp [he] at rep has <;> omega
        cases old : tally k rest with
        | none => simp [old, localsOf] at prior
        | some row =>
          rw [old] at prior rep
          obtain ⟨d, mem, key, loc, addr⟩ := ih row old (by simpa [localsOf] using prior)
          exact ⟨d, List.mem_cons_of_mem _ mem, key, loc, by simp [bump, addr, rep]⟩
    · obtain ⟨d, mem, ok⟩ := ih r (by simpa [tally, same] using hit) has
      exact ⟨d, List.mem_cons_of_mem _ mem, ok⟩

theorem direct_owner {t : Table} {rs : List Record} (built : Built rs t)
    (k : Key) (row : Row) (hit : lookup t k = some row) (sole : row.locals = 1) :
    ∃ r, issueOwner t rs k = some r ∧ r.address = row.representative := by
  have counted : localsOf (lookup t k) = 1 := by simp [hit, localsOf, sole]
  rw [built.exactCount] at hit
  obtain ⟨r, mem, key, loc, eq⟩ := local_representative rs k row hit (by omega)
  exact ⟨r, selected_owner built k counted r mem key loc, eq⟩

def workspaceDecision (state : Nat) (whole : Bool) :=
  if state = 0 then some (importDecision ⟨true, true, false, false, false, false, whole, whole⟩)
  else targetDecision state whole

/-- An unsupported alias can add a collision, never a definition or a
draft flag. A previous draft with this spelling keeps its own flag. -/
theorem unsupported_alias {t : Table} {rs : List Record} {r : Record}
    (built : Built (r :: rs) t) (k : Key) (key : r.key = some k)
    (kind : r.kind = -1 ∨ r.kind = -3) (zero : r.status = 0) :
    workspaceDecision r.status (r.kind == -3) = some unsupportedPath ∧
    importsOf (lookup t k) = importsOf (tally k rs) + 1 ∧
    localsOf (lookup t k) = localsOf (tally k rs) ∧
    draftOf (lookup t k) = draftOf (tally k rs) ∧
    ∀ root request tail, referenceCount t (r :: rs) k root request tail = 0 := by
  have imp : r.imported = true := by rcases kind with h | h <;> simp [Record.imported, h]
  have more : aliases (r :: rs) k = r :: aliases rs k := by simp [aliases, key, imp]
  refine ⟨by rw [zero]; rfl, ?_, ?_, ?_, ?_⟩
  · simp [built.exactCount, tally, key, bump, importsOf, imp]
  · simp [built.exactCount, tally, key, bump, localsOf, imp]
  · simp [built.exactCount, tally, key, bump, draftOf, zero]
  · intro root request tail
    rw [referenceCount, (multiplicity built k).1, more]
    cases aliases rs k <;> simp [importedCount, zero]

/-- The two successful prefix rules (local or imported) lead to the
same final diagnostic, including the zero-count case. -/
theorem path_issue {t : Table} {rs : List Record} (built : Built rs t)
    {k last : Key} {tail : List Imports.Name} (path : Path rs k tail last)
    (draft uncertain : Bool) :
    let n := follow t rs k tail
    let issue := referenceDecision ⟨decide (n ≠ 0), decide (n > 1), draft, uncertain⟩
    n = (own rs last).length ∧
    (issue = importOk ↔ (own rs last).length = 1) ∧
    (issue = multipleReferences ↔ (own rs last).length > 1) ∧
    ((own rs last).length = 0 → issue = if draft then draftReference else
      if uncertain then draftValue else absentReference) := by
  have exactLeaf : follow t rs k tail = (own rs last).length := by
    induction path with
    | leaf k => exact (multiplicity built k).2
    | next one _ ih =>
      rw [follow, (owner_exact built _ _).mpr one]
      exact ih
  simp only [exactLeaf, referenceDecision, decide_eq_true_eq]
  grind

end Axiom.Native.IssueIndex
