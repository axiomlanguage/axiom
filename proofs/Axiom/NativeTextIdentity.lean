import Axiom.NativeSource

/-!
# Identity of executable text literals

The scanner and textIdentity share a linear-probe table. Model the slot
at a nonzero source offset by its immutable decoded key and ID, and a
-7 text descriptor by its zero-based runtime ordinal. A name has no
runtime ordinal. Source intervals include both quotes for literals.

Assume successful tokenization, immutable source bytes, correctly
decoded hexadecimal digits, and the same byte stream for hashing,
comparison and bytesIn. The table model starts with decoded bytes.
The atom width calculation describes the one-byte rendering iterator.
NativeEscapes handles the wider UTF-8 chunks in executable programs.
An insertion and initialization of its descriptor are one successful
operation. The model excludes interrupted writes, other modifications
of registered descriptors, and dynamic text joins.
-/
namespace Axiom.Native.TextIdentity

abbrev Byte := Fin 256
abbrev Data := List Byte

structure Atom where
  byte : Byte
  width : Nat
  valid : width = 1 ∨ width = 2 ∨ width = 6

def decoded (s : List Atom) := s.map Atom.byte

def physical : List Atom → Nat
  | [] => 0
  | a :: rest => a.width + physical rest

/-- Four hexadecimal digits after the backslash and u. The bound
excludes NUL, surrogate pairs and any multi-byte expansion. -/
def ascii (a b c d : Fin 16) :=
  ((a.val * 16 + b.val) * 16 + c.val) * 16 + d.val

def unicode (a b c d : Fin 16) : Option Atom :=
  let n := ascii a b c d
  if h : 1 ≤ n ∧ n ≤ 127 then some ⟨⟨n, by omega⟩, 6, by decide⟩ else none

theorem ascii_exact (a b c d : Fin 16) :
    let n := ascii a b c d
    n < 65536 ∧ ((unicode a b c d).isSome = true ↔ 1 ≤ n ∧ n ≤ 127) ∧
    ∀ x, unicode a b c d = some x → x.width = 6 ∧ x.byte.val = n := by
  intro n
  refine ⟨by unfold n ascii; omega, ?_⟩
  unfold unicode
  dsimp only [n]
  split <;> simp_all

theorem atom_pair (a : Atom) (p stop : Nat) (fits : p + a.width ≤ stop ∧ stop ≤ 1941020) :
    let pair := (p + a.width) * 256 + a.byte.val
    pair < 2^63 ∧ pair % 256 = a.byte.val ∧ pair / 256 = p + a.width ∧
    p < pair / 256 ∧ pair / 256 ≤ stop := by
  have := a.valid
  omega

/-- The physical lengths of the two spellings need not agree. The
candidate cursor advances by its own encoding width on each match. -/
def wordPrefix (p : Nat) : List Atom → Data → Nat
  | _, [] => p
  | [], _ :: _ => 0
  | a :: xs, b :: ys =>
      if a.byte = b then wordPrefix (p + a.width) xs ys else 0

theorem entire (src : List Atom) (key : Data) (p : Nat) (pos : 0 < p) :
    wordPrefix p src key = p + physical src ↔ decoded src = key := by
  induction src generalizing key p with
  | nil => cases key <;> simp [wordPrefix, decoded, physical, Ne.symm (Nat.ne_of_gt pos)]
  | cons a src ih =>
    cases key with
    | nil =>
      have := a.valid
      simp [wordPrefix, physical, decoded]
      omega
    | cons b key =>
      by_cases eq : a.byte = b
      · rw [wordPrefix, if_pos eq, physical, ← Nat.add_assoc, ih _ _ (by omega)]
        simp [decoded, eq]
      · simp [wordPrefix, eq, physical, decoded]
        omega

/-- At cursor zero a mismatch and the end of empty data coincide. -/
def wordEqual (p : Nat) (src : List Atom) (key : Data) : Bool :=
  if p = p + physical src then key.isEmpty else wordPrefix p src key == p + physical src

theorem word_equal (p : Nat) (src : List Atom) (key : Data) :
    wordEqual p src key = true ↔ decoded src = key := by
  cases src with
  | nil => cases key <;> simp [wordEqual, physical, decoded]
  | cons a src =>
    have := a.valid
    rw [wordEqual, physical, if_neg (by omega), beq_iff_eq, ← Nat.add_assoc]
    cases key with
    | nil => simp [wordPrefix, decoded]; omega
    | cons b key =>
      by_cases eq : a.byte = b
      · rw [wordPrefix, if_pos eq, entire _ _ _ (by omega)]; simp [decoded, eq]
      · simp [wordPrefix, decoded, eq]; omega

theorem zero_counterexample :
    wordPrefix 0 [] [97,98,99] = 0 + physical [] ∧
    wordEqual 0 [] [97,98,99] = false ∧ wordEqual 0 [] [] = true := by decide

theorem marker (first last : Int) (bounds : 1024 ≤ first ∧ first + 2 ≤ last ∧ last ≤ 1941020)
    (size : Nat) :
    let stored := first - last
    stored < 0 ∧ stored ≠ size ∧ first - stored = last ∧
    first * 2000000 + (first - stored) < 2^63 ∧
    (first * 2000000 + last).tdiv 2000000 = first ∧
    (first * 2000000 + last) % 2000000 = last := by
  have pair := decimal_pair first last false (by omega)
  simp only [Bool.false_eq_true, ↓reduceIte] at pair
  rw [if_neg (by omega : ¬first * 2000000 + last < 0)] at pair
  exact ⟨by omega, by omega, by omega, by omega, pair.2.2.2.2.2.2.2.2⟩

structure Key where
  text : Bool
  bytes : Data
  deriving DecidableEq

def literal (s : List Atom) : Key := ⟨true, decoded s⟩

abbrev capacity := 16381

def mix (h : Nat) (b : Byte) := (h * 131 + b.val) % capacity
def hash (k : Key) := k.bytes.foldl mix 0
def pos (k : Key) (i : Nat) := (hash k + i) % capacity

theorem hash_step (h : Nat) (b : Byte) (small : h < capacity) :
    h * 131 + b.val < 2^63 ∧ mix h b < capacity := by
  unfold mix capacity at *
  omega

theorem hash_bound (k : Key) : hash k < capacity := by
  suffices ∀ (s : Data) (n : Nat), n < capacity → s.foldl mix n < capacity from
    this k.bytes 0 (by decide)
  intro s
  induction s with
  | nil => exact fun _ h => h
  | cons a _ ih => exact fun n h => ih _ (hash_step n a h).2

theorem bucket (k : Key) (i : Nat) :
    pos k 0 = hash k ∧ pos k (i + 1) = (pos k i + 1) % capacity ∧
    200000 ≤ 200000 + pos k i * 3 ∧ 200000 + pos k i * 3 + 2 < 250000 := by
  unfold pos
  rw [Nat.add_zero, Nat.mod_eq_of_lt (hash_bound k), Nat.mod_add_mod, Nat.add_assoc]
  unfold capacity
  omega

theorem permutation (k : Key) (i j : Nat) (a : i < capacity) (b : j < capacity) :
    pos k i = pos k j ↔ i = j := by
  unfold pos
  unfold capacity at *
  omega

theorem covers (k : Key) (p : Nat) (inside : p < capacity) :
    ∃ i < capacity, pos k i = p := by
  refine ⟨(p + capacity - hash k) % capacity, Nat.mod_lt _ (by decide), ?_⟩
  have := hash_bound k
  unfold pos
  rw [Nat.add_mod_mod]
  unfold capacity at *
  omega

/-- An occupied slot and its associated signature. The ordinal is
meaningful only when key.text is true. -/
structure Entry where
  key : Key
  id : Nat
  ordinal : Nat
  deriving DecidableEq

abbrev Slots := Nat → Option Entry

def stop (s : Slots) (k : Key) (p : Nat) :=
  (s p).all fun e => decide (e.key = k)

/-- Occupied buckets in textIdentity use the sign of the stored length
and equality to the *physical* end of the prior spelling. Even an exact
byte match in a name slot must continue probing. -/
theorem candidate {s : Slots} {p : Nat} (query prior : List Atom) (e : Entry)
    (occupied : s p = some e) (key : e.key.bytes = decoded prior)
    (stored : Int) (kind : stored < 0 ↔ e.key.text = true) (first : Nat) :
    stop s (literal query) p = true ↔ stored < 0 ∧
      wordPrefix (first + 1) prior (decoded query) = first + 1 + physical prior := by
  rw [kind, entire _ _ _ (by omega)]
  simp only [stop, occupied, Option.all_some, decide_eq_true_eq, ← key]
  cases e with
  | mk k _ _ => cases k; simp [literal]

def scan (s : Slots) (k : Key) (i : Nat) : Nat → Option Nat
  | 0 => none
  | n + 1 =>
    if stop s k (pos k i) then some (pos k i) else scan s k (i + 1) n

theorem selected {s : Slots} {k : Key} {i n p : Nat} (ok : scan s k i n = some p) :
    p < capacity ∧ stop s k p = true ∧
    ∃ j, i ≤ j ∧ j < i + n ∧ p = pos k j ∧ ∀ h, i ≤ h → h < j → stop s k (pos k h) = false := by
  induction n generalizing i with
  | zero => contradiction
  | succ n ih =>
    rw [scan] at ok
    split at ok
    · rename_i hit
      cases Option.some.inj ok
      exact ⟨Nat.mod_lt _ (by decide), hit, i, by omega, by omega, rfl, by intros; omega⟩
    · rename_i miss
      obtain ⟨bound, hit, j, lo, hi, eq, earlier⟩ := ih ok
      refine ⟨bound, hit, j, by omega, by omega, eq, ?_⟩
      intro h a b
      by_cases here : h = i
      · subst h; exact Bool.eq_false_iff.mpr miss
      · exact earlier _ (by omega) b

private theorem exhausted {s : Slots} {k : Key} {i n : Nat} (fail : scan s k i n = none)
    (j : Nat) (inside : i ≤ j ∧ j < i + n) : s (pos k j) ≠ none := by
  induction n generalizing i with
  | zero => omega
  | succ n ih =>
    rw [scan] at fail
    split at fail
    · contradiction
    · rename_i miss
      by_cases eq : j = i
      · subst j; intro empty; simp [stop, empty] at miss
      · exact ih fail (by omega)

private theorem count_slots (n : Nat) (slots : List Nat)
    (cover : ∀ i, i < n → i ∈ slots) : n ≤ slots.length := by
  induction n generalizing slots with
  | zero => omega
  | succ n ih =>
    have mem := cover n (by omega)
    have pos := List.length_pos_of_mem mem
    have smaller := ih (slots.erase n) (fun i lt =>
      (List.mem_erase_of_ne (by omega)).mpr (cover i (by omega)))
    rw [List.length_erase_of_mem mem] at smaller
    omega

structure Table where
  slots : Slots
  high : Nat
  count : Nat

def lookup (t : Table) (k : Key) : Option Entry :=
  (scan t.slots k 0 capacity).bind t.slots

/-- A list of occupied bucket numbers is used only as a counting
witness. Other compiler allocations may advance high independently. -/
structure Valid (t : Table) : Prop where
  high : t.high < 8192
  count : t.count ≤ t.high
  sparse : ∃ cells : List Nat, cells.length ≤ t.high ∧ ∀ p, t.slots p ≠ none → p ∈ cells
  visible : ∀ p e, t.slots p = some e → lookup t e.key = some e
  bounded : ∀ p e, t.slots p = some e → e.id ≤ t.high ∧
    (e.key.text = true → e.ordinal < t.count)
  unique : ∀ p q a b, t.slots p = some a → t.slots q = some b →
    (a.id = b.id ∨ a.key.text = true ∧ b.key.text = true ∧ a.ordinal = b.ordinal) → a = b

def initial : Table := ⟨fun _ => none, 300, 0⟩

theorem empty : Valid initial := by
  constructor
  · decide
  · decide
  · exact ⟨[], by decide, by simp [initial]⟩
  · simp [initial]
  · simp [initial]
  · simp [initial]

/-- Even all IDs allocated cannot fill this shared table. This justifies
the finite cap on textIdentity and bounds the name lookup loop too. -/
theorem terminates {t : Table} (ok : Valid t) (k : Key) :
    ∃ p, scan t.slots k 0 capacity = some p := by
  cases found : scan t.slots k 0 capacity with
  | some p => exact ⟨p, rfl⟩
  | none =>
    obtain ⟨cells, small, cover⟩ := ok.sparse
    have full := count_slots capacity cells fun p inside => by
      obtain ⟨i, bound, rfl⟩ := covers k p inside
      exact cover _ (exhausted found i (by omega))
    have := ok.high
    unfold capacity at full
    omega

def set (s : Slots) (p : Nat) (e : Entry) : Slots :=
  fun q => if q = p then some e else s q

/-- No earlier bucket is empty, so filling one empty slot never
redirects a lookup that previously found an entry. -/
private theorem stable {s : Slots} {k : Key} {i n p q : Nat} {e : Entry}
    (chosen : scan s k i n = some p) (free : s q = none)
    (still : stop (set s q e) k p = true) : scan (set s q e) k i n = some p := by
  induction n generalizing i with
  | zero => contradiction
  | succ n ih =>
    rw [scan] at chosen ⊢
    split at chosen
    · cases Option.some.inj chosen
      exact if_pos still
    · rename_i miss
      have diff : pos k i ≠ q := by intro eq; simp [stop, eq, free] at miss
      have skip : stop (set s q e) k (pos k i) ≠ true := by
        simpa only [stop, set, if_neg diff] using miss
      rw [if_neg skip]
      exact ih chosen

theorem located {t : Table} {k : Key} {e : Entry} (hit : lookup t k = some e) :
    e.key = k ∧ ∃ p, scan t.slots k 0 capacity = some p ∧ t.slots p = some e := by
  unfold lookup at hit
  cases found : scan t.slots k 0 capacity with
  | none => simp [found] at hit
  | some p =>
    have cell : t.slots p = some e := by simpa [found] using hit
    have test := (selected found).2.1
    exact ⟨by simpa [stop, cell] using test, p, rfl, cell⟩

def fresh (t : Table) (k : Key) : Entry := ⟨k, t.high + 1, t.count⟩

def insert (t : Table) (k : Key) (p : Nat) : Table :=
  ⟨set t.slots p (fresh t k), t.high + 1, if k.text then t.count + 1 else t.count⟩

def Keeps (t u : Table) : Prop := ∀ q e, t.slots q = some e → u.slots q = some e

theorem keeps {t : Table} {p : Nat} (free : t.slots p = none) (k : Key) :
    Keeps t (insert t k p) := by
  intro q e old
  have ne : q ≠ p := by intro eq; rw [eq, free] at old; contradiction
  simp only [insert, set, if_neg ne, old]

theorem inserted {t : Table} {p : Nat} {k : Key} (ok : Valid t)
    (chosen : scan t.slots k 0 capacity = some p) (free : t.slots p = none)
    (space : t.high + 1 < 8192) : Valid (insert t k p) := by
  have casesAt (q : Nat) (e : Entry) (cell : (insert t k p).slots q = some e) :
      e = fresh t k ∨ t.slots q = some e := by
    by_cases eq : q = p
    · left; simpa [insert, set, eq] using cell.symm
    · right; simpa [insert, set, eq] using cell
  constructor
  · exact space
  · have := ok.count
    simp only [insert]
    split <;> omega
  · obtain ⟨cells, short, cover⟩ := ok.sparse
    refine ⟨p :: cells, by simp [insert, short], ?_⟩
    intro q occupied
    by_cases eq : q = p
    · simp [eq]
    · exact List.mem_cons_of_mem _ (cover _ (by simpa [insert, set, eq] using occupied))
  · intro q e cell
    rcases casesAt q e cell with rfl | old
    · have hit : scan (insert t k p).slots k 0 capacity = some p :=
        stable chosen free (by simp [stop, set, fresh])
      rw [lookup, show (fresh t k).key = k from rfl, hit]
      simp [insert, set]
    · obtain ⟨_, i, found, was⟩ := located (ok.visible q e old)
      have now := keeps free k i e was
      have hit : scan (insert t k p).slots e.key 0 capacity = some i :=
        stable found free (by change stop (insert t k p).slots e.key i = true; simp [stop, now])
      rw [lookup, hit]
      exact now
  · intro q e cell
    rcases casesAt q e cell with rfl | old
    · simp [fresh, insert]
      intro yes
      rw [if_pos yes]
      omega
    · obtain ⟨bound, ordinal⟩ := ok.bounded q e old
      simp only [insert]
      exact ⟨by omega, fun text => by have := ordinal text; split <;> omega⟩
  · intro q r a b left right collision
    rcases casesAt q a left with rfl | earlier <;> rcases casesAt r b right with rfl | prior
    · rfl
    · have facts := ok.bounded r b prior
      simp only [fresh] at collision
      rcases collision with id | ⟨_, text, eq⟩
      · omega
      · have := facts.2 text; omega
    · have facts := ok.bounded q a earlier
      simp only [fresh] at collision
      rcases collision with id | ⟨text, _, eq⟩
      · omega
      · have := facts.2 text; omega
    · exact ok.unique q r a b earlier prior collision

def intern (t : Table) (k : Key) : Option (Table × Entry) := do
  let p ← scan t.slots k 0 capacity
  match t.slots p with
  | some e => some (t, e)
  | none =>
    if t.high + 1 < 8192 then some (insert t k p, fresh t k) else none

theorem reuse {t : Table} {k : Key} {e : Entry} (hit : lookup t k = some e) :
    intern t k = some (t, e) := by
  obtain ⟨_, p, chosen, old⟩ := located hit
  simp [intern, chosen, old]

theorem successful {t u : Table} {k : Key} {e : Entry}
    (ok : Valid t) (result : intern t k = some (u, e)) :
    Valid u ∧ Keeps t u ∧ lookup u k = some e := by
  obtain ⟨p, chosen⟩ := terminates ok k
  cases saved : t.slots p with
  | some old =>
    have hit : lookup t k = some old := by simp [lookup, chosen, saved]
    rw [reuse hit] at result
    cases Option.some.inj result
    exact ⟨ok, fun _ _ h => h, hit⟩
  | none =>
    by_cases space : t.high + 1 < 8192
    · have add : intern t k = some (insert t k p, fresh t k) := by simp [intern, chosen, saved, space]
      rw [add] at result
      cases Option.some.inj result
      have valid := inserted ok chosen saved space
      exact ⟨valid, keeps saved _, valid.visible p (fresh t k) (by simp [insert, set])⟩
    · simp [intern, chosen, saved, space] at result

/-- Symbol allocations for unrelated declarations can advance the high
water mark without adding a spelling to this table. -/
inductive Later (start : Table) : Table → Prop where
  | now : Later start start
  | register {t u k e} : Later start t → intern t k = some (u, e) → Later start u
  | reserve {t n} : Later start t → t.high ≤ n → n < 8192 → Later start { t with high := n }

theorem monotone {t u : Table} (ok : Valid t) (steps : Later t u) : Valid u ∧ Keeps t u := by
  induction steps with
  | now => exact ⟨ok, fun _ _ h => h⟩
  | register _ hit ih =>
    obtain ⟨valid, keep, _⟩ := successful ih.1 hit
    exact ⟨valid, fun p e found => keep p e (ih.2 p e found)⟩
  | reserve _ le hi ih =>
    obtain ⟨valid, keep⟩ := ih
    obtain ⟨cells, small, cover⟩ := valid.sparse
    exact ⟨⟨hi, Nat.le_trans valid.count le, ⟨cells, Nat.le_trans small le, cover⟩,
      valid.visible, fun p e hit => ⟨Nat.le_trans (valid.bounded p e hit).1 le,
        (valid.bounded p e hit).2⟩, valid.unique⟩, keep⟩

theorem permanent {t u : Table} {k : Key} {e : Entry} (ok : Valid t)
    (steps : Later t u) (hit : lookup t k = some e) : lookup u k = some e := by
  obtain ⟨valid, keep⟩ := monotone ok steps
  obtain ⟨key, p, _, was⟩ := located hit
  exact key ▸ valid.visible p e (keep p e was)

theorem full {t : Table} (ok : Valid t) (k : Key) :
    intern t k = none ↔ t.high = 8191 ∧ lookup t k = none := by
  obtain ⟨p, found⟩ := terminates ok k
  have := ok.high
  cases saved : t.slots p with
  | some e => simp [intern, lookup, found, saved]
  | none =>
    by_cases room : t.high + 1 < 8192
    · have ne : t.high ≠ 8191 := by omega
      simp [intern, lookup, found, saved, room, ne]
    · have eq : t.high = 8191 := by omega
      simp [intern, lookup, found, saved, eq]

/-- Compare successful calls separated by arbitrary name and literal
insertions or other fresh allocations. The source offsets, escape widths
and hash collisions are irrelevant to both equalities. -/
theorem identity {t u v w : Table} {a b : List Atom} {x y : Entry} (ok : Valid t)
    (first : intern t (literal a) = some (u, x)) (steps : Later u v)
    (second : intern v (literal b) = some (w, y)) :
    (x.id = y.id ↔ decoded a = decoded b) ∧
    (x.ordinal = y.ordinal ↔ decoded a = decoded b) := by
  obtain ⟨valid, _, old⟩ := successful ok first
  have after := (monotone valid steps).1
  have recovers := permanent valid steps old
  obtain ⟨latest, kept, recent⟩ := successful after second
  obtain ⟨ka, i, _, one⟩ := located recovers
  obtain ⟨kb, j, _, two⟩ := located recent
  have same (eq : decoded a = decoded b) : x = y := by
    have keys : literal a = literal b := by simp [literal, eq]
    rw [keys] at recovers
    exact (congrArg Prod.snd (Option.some.inj ((reuse recovers).symm.trans second)))
  have bytes (eq : x = y) : decoded a = decoded b := by
    have keys : literal a = literal b := ka.symm.trans ((congrArg Entry.key eq).trans kb)
    exact congrArg Key.bytes keys
  have distinct := latest.unique i j x y (kept i x one) two
  exact ⟨⟨fun h => bytes (distinct (Or.inl h)), fun h => congrArg Entry.id (same h)⟩,
    ⟨fun h => bytes (distinct (Or.inr ⟨by rw [ka]; rfl, by rw [kb]; rfl, h⟩)),
      fun h => congrArg Entry.ordinal (same h)⟩⟩

/-- The name sAF and the texts sAF and IAD all start at the last
bucket. The two texts wrap into slots 0 and 1. The spelling starting
with the Unicode escape for s recovers the first runtime ordinal. -/
def collisionTest : Option Bool := do
  let name : Key := ⟨false, [115, 65, 70]⟩
  let a : Key := ⟨true, [115, 65, 70]⟩
  let b : Key := ⟨true, [73, 65, 68]⟩
  let s ← unicode 0 0 7 3
  let escaped := literal [s, ⟨65, 1, by decide⟩, ⟨70, 1, by decide⟩]
  let (t, n) ← intern initial name
  let (u, x) ← intern t a
  let (v, y) ← intern u b
  let (w, z) ← intern v escaped
  return hash a == 16380 && hash b == 16380 && w.slots 16380 == some n &&
    w.slots 0 == some x && w.slots 1 == some y && x.id != n.id && x.id != y.id &&
    x.ordinal == 0 && y.ordinal == 1 && z == x && w.count == 2

#guard collisionTest == some true

end Axiom.Native.TextIdentity
