import Axiom.NativeIssueIndex
import Axiom.NativeWorkspaceRecords

/-!
# Name resolution on a read-only workspace snapshot

Model the shared procedure in compiler/resolution.ax. A positive scope
belongs to a file exactly when its parent is zero. Only those scopes
can introduce imports. The host identifies lexical owners, supplies
the parent map and retains the declarations for the last selected key.

NativeIssueIndex supplies the open-addressed table, scope and spelling
keys, multiplicities and draft flags. We reason about positive logical ranks. An index supplied
in physical coordinates is rekeyed by rank. The original keys remain
unchanged in the implementation. Mapping canonical files, legacy groups and continuations to
the same facts in another client is outside this proof.
-/

namespace Axiom.Native.Resolution
open IssueIndex

abbrev Name := Imports.Name
abbrev Parent := Nat → Int

variable {t : Table} {rs : List Record} {up : Parent}

/-- Only a complete file-level import contributes a binding. -/
def FileOnly (rs : List Record) (up : Parent) :=
  ∀ k, aliases rs k ≠ [] → up k.owner = 0

/-- Parents must decrease. A malformed link cannot send the query
to itself, to a larger scope or around a cycle. -/
def ancestors (up : Parent) (s : Nat) : List Nat :=
  if _h : 0 < s ∧ 0 ≤ up s ∧ (up s).toNat < s then s :: ancestors up (up s).toNat else []
termination_by s
decreasing_by omega

/-- The guard at the start of resolveName accepts every earlier
lexical owner, including a link into the fixed table from the reserve. -/
theorem ranked_ascent (f : WorkspaceRecords.File) (i j : Nat)
    (live : j < WorkspaceRecords.length f) (earlier : i < j)
    (up : Parent) (link : up (WorkspaceRecords.rank (WorkspaceRecords.pos f j)) =
        (WorkspaceRecords.rank (WorkspaceRecords.pos f i) : Int)) :
    let scope := WorkspaceRecords.rank (WorkspaceRecords.pos f j)
    let owner := WorkspaceRecords.rank (WorkspaceRecords.pos f i)
    ancestors up scope = scope :: ancestors up owner := by
  have positive := (WorkspaceRecords.rank_bounds f j live).2.1
  have smaller := (WorkspaceRecords.rank_order f i j (by omega) live).mpr earlier
  dsimp only
  rw [ancestors, link]
  simp [positive, smaller]

theorem decreasing (up : Parent) (s : Nat) :
    (ancestors up s).length ≤ s ∧
    (∀ q ∈ ancestors up s, 0 < q ∧ q ≤ s) ∧ (ancestors up s).Pairwise (· > ·) := by
  induction s using Nat.strongRecOn with
  | ind s ih =>
    rw [ancestors]
    split
    · rename_i smaller
      obtain ⟨bound, within, strict⟩ := ih _ smaller.2.2
      rw [List.length_cons, List.forall_mem_cons, List.pairwise_cons]
      exact ⟨by omega, ⟨⟨by omega, Nat.le_refl _⟩, fun q h =>
        ⟨(within q h).1, Nat.le_trans (within q h).2 (Nat.le_of_lt smaller.2.2)⟩⟩,
        fun q h => Nat.lt_of_le_of_lt (within q h).2 smaller.2.2, strict⟩
    · simp

def choose (t : Table) (up : Parent) (name : Name) (s : Nat) :=
  let row := lookup t ⟨s, name⟩
  decide (localsOf row > 0 ∨ (up s = 0 ∧ importsOf row > 0))

def seek (t : Table) (up : Parent) (name : Name) (s : Nat) : Option Nat :=
  if _h : 0 < s ∧ 0 ≤ up s ∧ (up s).toNat < s then
    if choose t up name s then some s else seek t up name (up s).toNat
  else none
termination_by s
decreasing_by omega

theorem seek_list (t : Table) (up : Parent) (name : Name) (s : Nat) :
    seek t up name s = (ancestors up s).find? (choose t up name) := by
  induction s using Nat.strongRecOn with
  | ind s ih =>
    rw [seek, ancestors]
    split
    · rename_i smaller
      rw [ih _ smaller.2.2, List.find?_cons]
      cases choose t up name s <;> rfl
    · rfl

def Occupied (rs : List Record) (k : Key) := own rs k ≠ [] ∨ aliases rs k ≠ []

theorem occupied (built : Built rs t) (file : FileOnly rs up) (name : Name) (s : Nat) :
    choose t up name s = true ↔ Occupied rs ⟨s, name⟩ := by
  simp only [choose, decide_eq_true_eq, (multiplicity built _).1, (multiplicity built _).2,
    gt_iff_lt, List.length_pos_iff, Occupied]
  exact ⟨fun h => h.imp_right And.right, fun h => h.imp_right fun imp => ⟨file _ imp, imp⟩⟩

/-- The found scope is characterized by an occupied spelling and the
complete absence of that spelling in every preceding lexical scope. -/
theorem nearest_iff (built : Built rs t) (file : FileOnly rs up) (name : Name) (s q : Nat) :
    seek t up name s = some q ↔ Occupied rs ⟨q, name⟩ ∧
      ∃ before after, ancestors up s = before ++ q :: after ∧
        ∀ i ∈ before, ¬ Occupied rs ⟨i, name⟩ := by
  rw [seek_list, List.find?_eq_some_iff_append]
  simp only [Bool.not_eq_true', ← Bool.not_eq_true, occupied built file]

theorem absent_iff (built : Built rs t) (file : FileOnly rs up) (name : Name) (s : Nat) :
    seek t up name s = none ↔ ∀ i ∈ ancestors up s, ¬ Occupied rs ⟨i, name⟩ := by
  rw [seek_list, List.find?_eq_none]
  simp only [occupied built file]

/-- The position map is defined on the full snapshot. In particular
a requested name from an import need not belong to the query interval.
`next` advances within the query or returns zero on malformed input. -/
structure Input where
  name : Nat → Name
  next : Nat → Nat
  limit : Nat

inductive Reads (x : Input) : Nat → List Name → Prop
  | done : Reads x x.limit []
  | more {p tail} : p < x.next p → Reads x (x.next p) tail →
      Reads x p (x.name p :: tail)

variable {x : Input} {p : Nat} {names : List Name}

theorem cursor_bound (read : Reads x p names) :
    p + names.length ≤ x.limit ∧ (p = x.limit ↔ names = []) := by
  induction read with
  | done => simp
  | more lt _ ih =>
    simp only [List.length_cons, List.cons_ne_nil, iff_false]
    omega

def count (t : Table) (k : Key) := localsOf (lookup t k)

/-- A successful name retains its lexical owner and exact spelling;
the client supplies the map from raw positions to spelling bytes. -/
abbrev Selection := Option (Key × Nat)
def total (sel : Selection) := (sel.map Prod.snd).getD 0

def directTail (t : Table) (rs : List Record) (x : Input)
    (head : Key) (p initial : Nat) : Selection :=
  if _inside : p < x.limit then
    if initial ≠ 1 then none
    else match issueOwner t rs head with
      | none => none
      | some d =>
        if d.address = 0 then none
        else if _step : p < x.next p ∧ x.next p ≤ x.limit then
          let k : Key := ⟨d.address, x.name p⟩
          directTail t rs x k (x.next p) (count t k)
        else none
  else if initial = 0 then none else some (head, initial)
termination_by x.limit - p
decreasing_by omega

def directNames (t : Table) (rs : List Record) (x : Input) (scope first : Nat) : Selection :=
  if scope = 0 ∨ first = 0 ∨ x.limit ≤ first then none
  else if x.next first ≤ first ∨ x.limit < x.next first then none
  else
    let k : Key := ⟨scope, x.name first⟩
    directTail t rs x k (x.next first) (count t k)

theorem malformed_step (t : Table) (rs : List Record) (head : Key) (initial : Nat)
    (inside : p < x.limit) (bad : x.next p ≤ p ∨ x.limit < x.next p) :
    directTail t rs x head p initial = none := by
  rw [directTail, dif_pos inside]
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · rw [dif_neg (by omega)]

def Positive (rs : List Record) := ∀ r ∈ rs, 0 < r.address

/-- Only the tail is read at successive positions. The head and
the corresponding local count are supplied by the caller. -/
theorem direct_exact (built : Built rs t) (live : Positive rs)
    (read : Reads x p names) (head : Key) :
    total (directTail t rs x head p (count t head)) = follow t rs head names := by
  induction read generalizing head with
  | done =>
    rw [directTail, dif_neg (by omega), follow]
    unfold count
    split <;> simp_all [total]
  | @more p tail advances rest ih =>
    have bound := (cursor_bound rest).1
    rw [directTail, dif_pos (by omega), follow]
    by_cases singleton : count t head = 1
    · rw [if_neg (fun h => h singleton)]
      cases selected : issueOwner t rs head with
      | none => rfl
      | some d =>
        have found : d ∈ own rs head := by rw [(owner_exact built _ _).mp selected]; simp
        have pos := live d (List.mem_filter.mp found).1
        simp only [if_neg (Nat.ne_of_gt pos), dif_pos (show p < x.next p ∧ x.next p ≤ x.limit by omega)]
        exact ih _
    · have missing : issueOwner t rs head = none := if_neg singleton
      rw [if_pos singleton, missing]; rfl

theorem direct_start (built : Built rs t) (live : Positive rs) {n : Name}
    (read : Reads x p (n :: names)) (start : 0 < p) (scope : Nat) (root : 0 < scope) :
    total (directNames t rs x scope p) = follow t rs ⟨scope, n⟩ names := by
  cases read with
  | more advances rest =>
    have := (cursor_bound rest).1
    rw [directNames, if_neg (by omega), if_neg (by omega)]
    exact direct_exact built live rest _

/-- A positive count is exactly the multiplicity of the final key.
Only a unique owned declaration can supply a scope for another step. -/
theorem leaf_iff (built : Built rs t) (live : Positive rs) (read : Reads x p names)
    (head : Key) (n : Nat) (positive : 0 < n) :
    total (directTail t rs x head p (count t head)) = n ↔
      ∃ last, IssueIndex.Path rs head names last ∧ (own rs last).length = n := by
  rw [direct_exact built live read, final_count built _ _ _ (Nat.ne_of_gt positive)]

theorem no_reexport (built : Built rs t) (live : Positive rs)
    (read : Reads x p names) (head : Key) (empty : own rs head = []) :
    total (directTail t rs x head p (count t head)) = 0 := by
  rw [direct_exact built live read]
  cases names <;> simp [follow, issueOwner, (multiplicity built head).2, empty]

/- The host stores whole, status, target and requested at the
representative address. Neither target nor requested is a query cursor. -/
structure Binding where
  whole : Bool
  status : Nat
  target : Int
  requested : Int

abbrev Host := Nat → Binding

structure NameLink where
  imports : Nat
  draft : Bool
  binding : Binding

def lookupBinding (t : Table) (host : Host) (k : Key) : NameLink :=
  let row := lookup t k
  let fields := if importsOf row = 1 ∧ localsOf row = 0 then
      host ((row.map Row.representative).getD 0)
    else ⟨false, 0, 0, 0⟩
  ⟨importsOf row, draftOf row, fields⟩

/-- A unique alias without a competitor is necessarily the record at
the slot's representative address. This also applies to imports that
currently have no target. -/
theorem sole_binding (built : Built rs t) (host : Host) (k : Key) (r : Record)
    (one : aliases rs k = [r]) (empty : own rs k = []) :
    (lookupBinding t host k).binding = host r.address := by
  obtain ⟨imp, localCount⟩ := multiplicity built k
  rw [one, List.length_singleton] at imp
  rw [empty, List.length_nil] at localCount
  have row : ∃ v, lookup t k = some v := by
    cases found : lookup t k with
    | none => rw [found] at imp; contradiction
    | some v => exact ⟨v, rfl⟩
  obtain ⟨v, found⟩ := row
  obtain ⟨d, seen, key, same⟩ := representative rs k v ((built.exactCount k).symm.trans found)
  have alias : d.imported = true := by
    cases role : d.imported with
    | true => rfl
    | false =>
      have : d ∈ own rs k := by simp [own, seen, key, role]
      rw [empty] at this
      contradiction
  have mem : d ∈ aliases rs k := by simp [aliases, seen, key, alias]
  rw [one, List.mem_singleton] at mem
  subst d
  rw [found] at imp localCount
  simp [lookupBinding, found, imp, localCount, same]

theorem draft_iff (built : Built rs t) (k : Key) :
    draftOf (lookup t k) = true ↔ ∃ r ∈ aliases rs k, r.status = 3 := by
  rw [built.exactCount, (counted k rs).2.2, List.any_eq_true]
  simp only [aliases, List.mem_filter, Bool.and_eq_true, beq_iff_eq]
  simp [and_assoc]

/-- A terminal status has no declaration key. Direct calls carry the
possibly nonadjacent head; a qualified namespace consumes its tail as
a fresh path in the imported file. -/
inductive Route where
  | missing | draftName | moduleName | documentName
  | direct (head : Key)
  | members (scope : Nat)
  deriving DecidableEq

def importedName (x : Input) (link : NameLink) (locals : Nat) (last doc : Bool) : Route :=
  let b := link.binding
  if link.draft then .draftName
  else if link.imports ≠ 1 ∨ locals ≠ 0 then .missing
  else if b.whole then
    if doc ∧ last ∧ b.status = 4 then .documentName else .missing
  else if b.status ≠ 2 ∨ b.target ≤ 0 then .missing
  else if b.requested = 0 then
    if last then .moduleName else .members b.target.toNat
  else if b.requested < 0 then .missing
  else .direct ⟨b.target.toNat, x.name b.requested.toNat⟩

def select (t : Table) (up : Parent) (host : Host) (x : Input) (k : Key) (last doc : Bool) :=
  let link := lookupBinding t host k
  if up k.owner = 0 ∧ 0 < link.imports then importedName x link (count t k) last doc
  else Route.direct k

theorem draft_priority (built : Built rs t) (file : FileOnly rs up)
    (host : Host) (x : Input) (k : Key) (last doc : Bool) :
    select t up host x k last doc = .draftName ↔ ∃ r ∈ aliases rs k, r.status = 3 := by
  rw [← draft_iff built]
  by_cases draft : draftOf (lookup t k) = true
  · obtain ⟨r, mem, _⟩ := (draft_iff built k).mp draft
    have present : aliases rs k ≠ [] := List.ne_nil_of_mem mem
    have imp := (multiplicity built k).1
    simp [select, lookupBinding, imp, file k present, List.length_pos_iff.mpr present,
      importedName, draft]
  · simp only [select, importedName, lookupBinding, draft]
    split <;> grind

theorem collision (built : Built rs t) (file : FileOnly rs up)
    (host : Host) (x : Input) (k : Key) (last doc : Bool)
    (aliasesHere : aliases rs k ≠ []) (conflict : (aliases rs k).length > 1 ∨ own rs k ≠ []) :
    select t up host x k last doc =
      if draftOf (lookup t k) then .draftName else .missing := by
  have someImport : 0 < importsOf (lookup t k) := by
    rw [(multiplicity built k).1]; exact List.length_pos_iff.mpr aliasesHere
  have blocked : importsOf (lookup t k) ≠ 1 ∨ count t k ≠ 0 := by
    rw [(multiplicity built k).1, count, (multiplicity built k).2]
    rcases conflict with many | localHere
    · exact .inl (by omega)
    · exact .inr (Nat.ne_of_gt (List.length_pos_iff.mpr localHere))
  simp only [select, lookupBinding, file k aliasesHere, someImport, importedName, blocked,
    ↓reduceIte, and_self]

def eligible (link : NameLink) (locals : Nat) :=
  link.draft = false ∧ link.imports = 1 ∧ locals = 0

theorem synthetic (x : Input) (link : NameLink) (locals : Nat) (last doc : Bool) :
    let b := link.binding
    (importedName x link locals last doc = .documentName ↔
      eligible link locals ∧ b.whole ∧ b.status = 4 ∧ doc ∧ last) ∧
    (importedName x link locals last doc = .moduleName ↔
      eligible link locals ∧ b.whole = false ∧ b.status = 2 ∧
        0 < b.target ∧ b.requested = 0 ∧ last) := by
  simp only [importedName, eligible]
  grind

theorem named_or_qualified (x : Input) (link : NameLink) (locals : Nat) (last doc : Bool) :
    let b := link.binding
    let ready := eligible link locals ∧ b.whole = false ∧ b.status = 2 ∧ 0 < b.target
    (∀ k, importedName x link locals last doc = .direct k ↔
      ready ∧ 0 < b.requested ∧ k = ⟨b.target.toNat, x.name b.requested.toNat⟩) ∧
    (∀ scope, importedName x link locals last doc = .members scope ↔
      ready ∧ b.requested = 0 ∧ last = false ∧ scope = b.target.toNat) := by
  simp only [importedName, eligible]
  grind

theorem unavailable (x : Input) (link : NameLink) (locals : Nat) (last doc : Bool)
    (clear : link.draft = false) (unavailable : link.binding.status ≠ 2)
    (notDocument : link.binding.status ≠ 4) :
    importedName x link locals last doc = .missing := by
  simp only [importedName]
  grind

/-- Kind and count projection. selected_key below accounts for the
retained declaration key of a successful direct walk. -/
inductive NameResult where
  | declarationNames (count : Nat)
  | draftName | moduleName | documentName
  deriving DecidableEq, Repr

def NameResult.hits : NameResult → Nat
  | .declarationNames n => n
  | .draftName => 0
  | .moduleName | .documentName => 1

def terminal : Route → NameResult
  | .draftName => .draftName
  | .moduleName => .moduleName
  | .documentName => .documentName
  | _ => .declarationNames 0

def execute (t : Table) (rs : List Record) (x : Input) (p : Nat) : Route → NameResult
  | .direct head => .declarationNames (total (directTail t rs x head p (count t head)))
  | .members scope => .declarationNames (total (directNames t rs x scope p))
  | other => terminal other

/-- The first lookup commits to its lexical key before consulting
any further path components. No later failure restarts the search. -/
def resolveName (t : Table) (rs : List Record) (up : Parent) (host : Host)
    (x : Input) (s first : Nat) (doc : Bool) : NameResult :=
  if first = 0 ∨ x.limit ≤ first ∨ x.next first ≤ first ∨ x.limit < x.next first then
    .declarationNames 0
  else match seek t up (x.name first) s with
    | none => .declarationNames 0
    | some q =>
      execute t rs x (x.next first)
        (select t up host x ⟨q, x.name first⟩ (x.next first == x.limit) doc)

/-- List semantics of the authorized direct walk, if there is one. -/
def routePath : Route → List Name → Option (Key × List Name)
  | .direct head, tail => some (head, tail)
  | .members scope, n :: rest => if scope = 0 then none else some (⟨scope, n⟩, rest)
  | _, _ => none

def answer (t : Table) (rs : List Record) (r : Route) (tail : List Name) : NameResult :=
  match routePath r tail with
  | some (head, rest) => .declarationNames (follow t rs head rest)
  | none => terminal r

theorem cursor_exact (built : Built rs t) (live : Positive rs)
    (read : Reads x p names) (pos : 0 < p) (r : Route) :
    execute t rs x p r = answer t rs r names := by
  cases r with
  | direct head => exact congrArg NameResult.declarationNames (direct_exact built live read head)
  | members scope =>
    cases names with
    | nil =>
      cases read
      simp [execute, directNames, answer, routePath, terminal, total]
    | cons n rest =>
      by_cases zero : scope = 0
      · simp [execute, directNames, answer, routePath, terminal, zero, total]
      · simp [execute, answer, routePath, zero, direct_start built live read pos scope (by omega)]
  | _ => rfl

variable {first : Nat} {name : Name}

theorem resolve_exact (built : Built rs t) (live : Positive rs) (up : Parent)
    (host : Host) (read : Reads x first (name :: names)) (pos : 0 < first) (s : Nat) (doc : Bool) :
    resolveName t rs up host x s first doc =
      match seek t up name s with
      | none => .declarationNames 0
      | some q => answer t rs (select t up host x ⟨q, name⟩ names.isEmpty doc) names := by
  cases read with
  | more step rest =>
    obtain ⟨bound, endAt⟩ := cursor_bound rest
    have last : (x.next first == x.limit) = names.isEmpty := by
      apply Bool.eq_iff_iff.mpr
      simp [endAt]
    rw [resolveName, if_neg (by omega), last]
    cases seek t up (x.name first) s with
    | none => rfl
    | some q => exact cursor_exact built live rest (by omega) _

theorem no_fallback (built : Built rs t) (file : FileOnly rs up) (live : Positive rs)
    (host : Host) (read : Reads x first (name :: names)) (pos : 0 < first) (s q : Nat)
    (before after : List Nat) (order : ancestors up s = before ++ q :: after)
    (clear : ∀ i ∈ before, ¬ Occupied rs ⟨i, name⟩) (hit : Occupied rs ⟨q, name⟩) (doc : Bool) :
    resolveName t rs up host x s first doc =
      answer t rs (select t up host x ⟨q, name⟩ names.isEmpty doc) names := by
  have chosen := (nearest_iff built file name s q).mpr ⟨hit, before, after, order, clear⟩
  rw [resolve_exact built live up host read pos, chosen]

private theorem answer_iff (built : Built rs t) (r : Route) (names : List Name)
    (n : Nat) (positive : 0 < n) :
    answer t rs r names = .declarationNames n ↔
      ∃ head rest last, routePath r names = some (head, rest) ∧
        IssueIndex.Path rs head rest last ∧ (own rs last).length = n := by
  unfold answer
  cases routePath r names with
  | none => cases r <;> simp [terminal, Nat.ne_of_lt positive]
  | some pair =>
    obtain ⟨head, rest⟩ := pair
    simp only [NameResult.declarationNames.injEq, Option.some.injEq, Prod.mk.injEq]
    rw [final_count built _ _ _ (Nat.ne_of_gt positive)]
    grind

/-- Exactly the successful declaration results have an authorized
direct walk ending in the stated number of local records. A synthetic
namespace or document has one hit but exposes no declaration. -/
theorem positive_iff (built : Built rs t) (live : Positive rs) (up : Parent) (host : Host)
    (read : Reads x first (name :: names)) (pos : 0 < first) (s : Nat) (doc : Bool)
    (n : Nat) (positive : 0 < n) :
    resolveName t rs up host x s first doc = .declarationNames n ↔
      ∃ q head rest last, seek t up name s = some q ∧
        routePath (select t up host x ⟨q, name⟩ names.isEmpty doc) names = some (head, rest) ∧
        IssueIndex.Path rs head rest last ∧ (own rs last).length = n := by
  rw [resolve_exact built live up host read pos]
  cases seek t up name s with
  | none => simp [Nat.ne_of_lt positive]
  | some q =>
    simp only [Option.some.injEq, answer_iff built _ _ n positive]
    grind

/-- The leaf key is returned precisely for the direct declaration
path with this multiplicity, including a one-element alias path. -/
theorem selected_key (built : Built rs t) (live : Positive rs) (read : Reads x p names)
    (head last : Key) (n : Nat) (positive : 0 < n) :
    directTail t rs x head p (count t head) = some (last, n) ↔
      IssueIndex.Path rs head names last ∧ (own rs last).length = n := by
  have retains (leaf : Key) (path : IssueIndex.Path rs head names leaf)
      (number : (own rs leaf).length = n) :
      directTail t rs x head p (count t head) = some (leaf, n) := by
    induction read generalizing head with
    | done =>
      cases path
      rw [directTail, dif_neg (by omega), count, (multiplicity built _).2, number,
        if_neg (Nat.ne_of_gt positive)]
    | @more p tail adv rest ih =>
      cases path with
      | @next _ d _ _ _ one remaining =>
        have bound := (cursor_bound rest).1
        have mem : d ∈ own rs head := by rw [one]; simp
        have pos := live d (List.mem_filter.mp mem).1
        have unique : count t head = 1 := by rw [count, (multiplicity built _).2, one]; rfl
        rw [directTail, dif_pos (by omega), if_neg (fun h => h unique),
          (owner_exact built _ _).mpr one]
        simp only [if_neg (Nat.ne_of_gt pos), dif_pos (show p < x.next p ∧ x.next p ≤ x.limit by omega)]
        exact ih _ remaining
  refine ⟨fun got => ?_, fun h => retains _ h.1 h.2⟩
  obtain ⟨leaf, path, number⟩ :=
    (leaf_iff built live read head n positive).mp (by rw [got]; rfl)
  have same := retains leaf path number
  rw [got] at same
  cases (Prod.mk.inj (Option.some.inj same)).1
  exact ⟨path, number⟩

end Axiom.Native.Resolution
