import Axiom.NativeWorkspaceRecords

/-!
# Type headers, unnamed children and their retained positions

Model the role pass in declaration-shapes.ax and the two-ended snapshot
in project-snapshot.ax. The input adapter has classified brackets, names,
capital initials and the next token. A marked name is a candidate for the
file index. Tokenization, file loading, and mapping data to actual bytes
are separate assumptions. The occurrence index starts empty for each
file. A validated header belongs to one enclosing instance.
-/
namespace Axiom.Native.StructureHeads

inductive Input where
  | newline
  | push
  | pop
  | word (imports renamed capital : Bool)
  | other
  deriving Repr

structure Scan where
  depth : Nat
  line : Bool
  importing : Bool
  deriving Repr

def pack (s : Scan) (remember : Bool) :=
  8 * s.depth + s.line.toNat + 2 * s.importing.toNat + 4 * remember.toNat

theorem bits (s : Scan) (b : Bool) :
    pack s b - pack s b % 8 = 8 * s.depth ∧
    pack s b % 4 - pack s b % 2 = 2 * s.importing.toNat ∧
    (pack s b % 2 = 1 ↔ s.line = true) ∧
    (4 ≤ pack s b % 8 ↔ b = true) := by
  rcases s with ⟨depth, line, active⟩
  cases line <;> cases active <;> cases b <;> simp [pack] <;> omega

theorem fits (s : Scan) (seen : Bool) (bounded : s.depth ≤ 10000) :
    pack s seen < 80008 := by
  have a := Bool.toNat_le s.line
  have b := Bool.toNat_le s.importing
  have c := Bool.toNat_le seen
  unfold pack
  omega

abbrev first (s : Scan) := s.depth = 0 ∧ s.line = true

def consume (s : Scan) : Input → Scan × Bool
  | .newline => (⟨s.depth, true, if s.depth = 0 then false else s.importing⟩, false)
  | .push => (⟨s.depth + 1, false, s.importing⟩, false)
  | .pop => (⟨s.depth - 1, false, s.importing⟩, false)
  | .word imports renamed capital =>
    if first s ∧ imports then (⟨0, false, true⟩, false)
    else (⟨s.depth, false, s.importing⟩,
      decide (capital ∧ (first s ∨ (s.importing ∧ ¬ renamed))))
  | .other => (⟨s.depth, false, s.importing⟩, false)

/-- Arithmetic in knownStep after distinguishing the token classes. -/
def packedStep (n : Nat) (k : Input) : Nat :=
  let d := n - n % 8
  let active := n % 4 - n % 2
  let beginning := d = 0 ∧ n % 2 = 1
  match k with
  | .newline => if d = 0 then 1 else d + active + 1
  | .push => d + 8 + active
  | .pop => (if d > 0 then d - 8 else d) + active
  | .word imports renamed capital =>
    if beginning ∧ imports then 2
    else if capital ∧ (beginning ∨ (active = 2 ∧ ¬ renamed)) then d + active + 4
    else d + active
  | .other => d + active

theorem simulation (s : Scan) (previous : Bool) (k : Input) :
    packedStep (pack s previous) k = pack (consume s k).1 (consume s k).2 := by
  obtain ⟨d, act, atLine, _⟩ := bits s previous
  have zero : 8 * s.depth = 0 ↔ s.depth = 0 := by omega
  have imported : 2 * s.importing.toNat = 2 ↔ s.importing = true := by
    cases s.importing <;> decide
  cases k <;> simp only [packedStep, d, act, atLine, zero, imported, consume, first]
  · split <;> simp_all [pack] <;> omega
  · simp [pack, Nat.mul_add]
  · simp [pack]; split <;> omega
  · split
    · simp [pack]
    · simp only [pack, Bool.toNat_false, Nat.add_zero]
      split
      · rename_i h
        rw [decide_eq_true h]
        simp
      · rename_i h
        rw [decide_eq_false h]
        simp
  · simp [pack]

theorem recorded (s : Scan) (old : Bool) (imports renamed capital : Bool) :
    4 ≤ packedStep (pack s old) (.word imports renamed capital) % 8 ↔
      ¬ (first s ∧ imports) ∧ capital ∧ (first s ∨ (s.importing ∧ ¬ renamed)) := by
  rw [simulation, (bits _ _).2.2.2]
  simp only [consume]
  split <;> simp_all

theorem group_line (s : Scan) :
    (consume s .newline).1.importing = true ↔ 0 < s.depth ∧ s.importing := by
  simp only [consume]
  split <;> simp_all <;> omega

/-- A list of tokens with balanced bracket classes. Matching the actual
delimiter shapes is a premise of the preceding structural scan. -/
inductive Balanced : List Input → Prop
  | empty : Balanced []
  | line : Balanced [.newline]
  | word (i r c) : Balanced [.word i r c]
  | other : Balanced [.other]
  | pair {xs} : Balanced xs → Balanced (.push :: xs ++ [.pop])
  | join {xs ys} : Balanced xs → Balanced ys → Balanced (xs ++ ys)

def run (s : Scan) : List Input → Scan × Bool
  | [] => (s, false)
  | x :: xs =>
    let (s', seen) := consume s x
    let (last, any) := run s' xs
    (last, seen || any)

theorem append_run (s : Scan) (xs ys : List Input) :
    run s (xs ++ ys) =
      ((run (run s xs).1 ys).1, (run s xs).2 || (run (run s xs).1 ys).2) := by
  induction xs generalizing s with
  | nil => simp [run]
  | cons x xs ih => simp [run, ih, Bool.or_assoc]

theorem hidden {xs : List Input} (ok : Balanced xs) (n : Nat) (line : Bool) :
    ∃ b, run ⟨n + 1, line, false⟩ xs = (⟨n + 1, b, false⟩, false) := by
  induction ok generalizing n line with
  | empty => exact ⟨line, rfl⟩
  | line => exact ⟨true, rfl⟩
  | word i r c => exact ⟨false, by simp [run, consume, first]⟩
  | other => exact ⟨false, rfl⟩
  | pair _ ih =>
    obtain ⟨b, h⟩ := ih (n+1) false
    exact ⟨false, by simp [run, consume, append_run, h]⟩
  | join _ _ left right =>
    obtain ⟨b, h⟩ := left n line
    obtain ⟨c, eq⟩ := right n b
    exact ⟨c, by simp [append_run, h, eq]⟩

/-- indexHeads may jump over a whole non-import group, independent
of words or line breaks inside it. This is not a shortcut for imports. -/
theorem skip_group {xs : List Input} (ok : Balanced xs) (line : Bool) :
    run ⟨0, line, false⟩ (.push :: xs ++ [.pop]) = (⟨0, false, false⟩, false) := by
  obtain ⟨_, h⟩ := hidden ok 0 false
  simp [run, consume, append_run, h]

/-- The temporary table ends where the next cache begins. -/
theorem cell (bucket : Fin 12007) (field : Fin 4) :
    2048575 < 2048576 + 4 * bucket.val + field.val ∧
    2048576 + 4 * bucket.val + field.val < 2096604 ∧
    (bucket.val + 1) % 12007 < 12007 := by omega

structure Slot where
  file : Nat
  owner : Nat
  spelling : List Nat
  count : Nat

/-- The probe returns the first reusable slot or an exact hit.
Spelling here is the canonical sequence used by valueSame. -/
def stopped (s : Slot) (root scope : Nat) (name : List Nat) :=
  s.file ≠ root ∨ (s.owner = scope ∧ s.spelling = name)

def next (s : Slot) (root : Nat) := if s.file = root then s.count + 1 else 1

theorem occurrence (s : Slot) (root scope : Nat) (name : List Nat)
    (atSlot : stopped s root scope name) (room : s.file = root → s.count < 6060) :
    (s.file = root → s.owner = scope ∧ s.spelling = name ∧ next s root = s.count + 1) ∧
    (s.file ≠ root → next s root = 1) ∧ 1 ≤ next s root ∧ next s root ≤ 6060 := by
  by_cases hit : s.file = root
  · obtain ⟨o, n⟩ := atSlot.resolve_left (fun h => h hit)
    have := room hit
    simp [next, hit, o, n]
    omega
  · simp [next, hit]

/-- Settings slots survive retirement. Their snapshot stamps cannot
match any ordinary root, even when the exact same rows are reused. -/
theorem settings_isolated (s : Slot) (snapshot : s.file = 1993400 ∨ s.file = 1993450)
    (f : WorkspaceRecords.File) (owner : Nat) (name : List Nat) :
    let root := WorkspaceRecords.pos f 0
    s.file ≠ root ∧ stopped s root owner name ∧ next s root = 1 := by
  have bounds := WorkspaceRecords.address f 0 f.present
  have fresh : s.file ≠ WorkspaceRecords.pos f 0 := by
    unfold WorkspaceRecords.base WorkspaceRecords.ceiling at bounds
    omega
  exact ⟨fresh, Or.inl fresh, if_neg fresh⟩

/-- The two insertion points may coincide exactly when only one cell
is free. After either insertion, the capacity test runs again. -/
theorem room (aliases parts : Nat) (space : aliases + parts < 10000) :
    1975010 + aliases ≤ 1985009 - parts ∧
    (∀ i, i < parts → 1975010 + aliases < 1985009 - i) ∧
    (∀ i, i < aliases → 1975010 + i < 1985009 - parts) ∧
    (0 < parts → 1985010 - parts = 1985009 - (parts - 1)) ∧
    aliases + (parts + 1) ≤ 10000 ∧ aliases + 1 + parts ≤ 10000 := by
  refine ⟨by omega, fun i hi => by omega, fun i hi => by omega, ?_⟩
  omega

def key (owner : Project.File) (pos : Nat) := owner.val * 2000000 + pos
def entry (owner : Project.File) (pos ord : Nat) := key owner pos * 8192 + ord

theorem restore (owner : Project.File) (pos ord : Nat)
    (atByte : 1 ≤ pos ∧ pos ≤ 1939996) (number : 1 ≤ ord ∧ ord < 8192) :
    let value := entry owner pos ord
    0 < value ∧ value < 2 ^ 63 ∧ value / 8192 = key owner pos ∧
    value % 8192 = ord ∧ value / 8192 / 2000000 = owner.val ∧
    value / 8192 % 2000000 = pos ∧ pos + 1023 - 1023 = pos ∧
    1024 ≤ pos + 1023 ∧ pos + 1023 ≤ 1941019 := by
  unfold entry key
  omega

theorem same_key (a b : Project.File) (i j : Nat) (p : i ≤ 1939996) (q : j ≤ 1939996) :
    key a i = key b j ↔ a = b ∧ i = j := by
  simp only [key, Fin.ext_iff]
  omega

theorem probe (aliases n lo hi : Nat)
    (capacity : aliases + n ≤ 10000) (more : lo < hi) (within : hi ≤ n) :
    let m := (lo + hi) / 2
    lo ≤ m ∧ m < hi ∧ 1975010 + aliases ≤ 1985009 - m ∧
    1985009 - m < 1985010 ∧ m - lo < hi - lo ∧ hi - (m + 1) < hi - lo := by
  omega

/-- Index i reads the retained cell at 1985009 - i. Model each
iteration of partOrdinal. The measure is the remaining interval. -/
def lookup (table : Nat → Nat) (wanted lo hi : Nat) : Nat :=
  if lo < hi then
    let m := (lo + hi) / 2
    let value := table m
    if wanted = value / 8192 then value % 8192
    else if wanted < value / 8192 then lookup table wanted lo m
    else lookup table wanted (m + 1) hi
  else 0
termination_by hi - lo
decreasing_by all_goals omega

def ordered (table : Nat → Nat) (n : Nat) :=
  ∀ i j, i < j → j < n → table i / 8192 < table j / 8192

theorem found (table : Nat → Nat) (n wanted lo hi i : Nat)
    (sorted : ordered table n) (within : hi ≤ n) (left : lo ≤ i) (right : i < hi)
    (hit : table i / 8192 = wanted) :
    lookup table wanted lo hi = table i % 8192 := by
  rw [lookup, if_pos (by omega : lo < hi)]
  let m := (lo + hi) / 2
  have mid : lo ≤ m ∧ m < hi := by unfold m; omega
  have eq : wanted = table m / 8192 ↔ i = m := by
    constructor
    · intro h
      rcases Nat.lt_trichotomy i m with l | e | g
      · have := sorted i m l (by omega); omega
      · exact e
      · have := sorted m i g (by omega); omega
    · rintro rfl; exact hit.symm
  change (if wanted = table m / 8192 then table m % 8192 else
    if wanted < table m / 8192 then lookup table wanted lo m
    else lookup table wanted (m + 1) hi) = _
  split
  · rename_i same
    rw [eq.mp same]
  · split
    · have bound : i < m := by
        rcases Nat.lt_trichotomy i m with l | e | g
        · exact l
        · omega
        · have := sorted m i g (by omega); omega
      exact found table n wanted lo m i sorted (by omega) left bound hit
    · have bound : m < i := by
        rcases Nat.lt_trichotomy m i with l | e | g
        · exact l
        · omega
        · have := sorted i m g (by omega); omega
      exact found table n wanted (m + 1) hi i sorted within bound right hit
termination_by hi - lo
decreasing_by all_goals omega

theorem absent (table : Nat → Nat) (wanted lo hi : Nat)
    (miss : ∀ i, lo ≤ i → i < hi → table i / 8192 ≠ wanted) :
    lookup table wanted lo hi = 0 := by
  rw [lookup]
  split
  · let m := (lo + hi) / 2
    have ne := (miss m (by unfold m; omega) (by unfold m; omega)).symm
    dsimp only
    rw [if_neg ne]
    split
    · exact absent table wanted lo m (fun i a b => miss i a (by unfold m at b; omega))
    · exact absent table wanted (m+1) hi (fun i a b => miss i (by unfold m at a; omega) b)
  · rfl
termination_by hi - lo
decreasing_by all_goals omega

structure Part where
  file : Project.File
  pos : Nat
  ord : Nat
  valid : 1 ≤ pos ∧ pos ≤ 1939996
  counted : 1 ≤ ord ∧ ord < 8192

def Part.word (r : Part) := entry r.file r.pos r.ord

/-- Tie the search to a retained snapshot. The caller has checked
the file interval. No other file can supply the occurrence, even if
a name at the same offset in another file has the same spelling. -/
theorem snapshot (mem : Nat → Nat) (rows : Nat → Part) (n : Nat)
    (saved : ∀ i, i < n → mem (1985009 - i) = (rows i).word)
    (sorted : ordered (fun i => mem (1985009 - i)) n)
    (owner : Project.File) (pos : Nat) (atByte : 1 ≤ pos ∧ pos ≤ 1939996) :
    let result := lookup (fun i => mem (1985009 - i)) (key owner (pos + 1023 - 1023)) 0 n
    (∀ i, i < n → (rows i).file = owner → (rows i).pos = pos → result = (rows i).ord) ∧
    (result = 0 ↔ ¬ ∃ i, i < n ∧ (rows i).file = owner ∧ (rows i).pos = pos) := by
  let table := fun i => mem (1985009 - i)
  have decode (i : Nat) (hi : i < n) :
      (table i / 8192 = key owner pos ↔ (rows i).file = owner ∧ (rows i).pos = pos) ∧
      table i % 8192 = (rows i).ord := by
    obtain ⟨_, _, k, number, _⟩ :=
      restore _ _ _ (rows i).valid (rows i).counted
    unfold table
    rw [saved i hi, Part.word, k, number]
    exact ⟨same_key _ _ _ _ (rows i).valid.2 atByte.2, rfl⟩
  rw [Nat.add_sub_cancel]
  have exactHit (i : Nat) (hi : i < n) (a : (rows i).file = owner) (b : (rows i).pos = pos) :
      lookup table (key owner pos) 0 n = (rows i).ord :=
    (found table n _ 0 n i sorted (Nat.le_refl n) (Nat.zero_le _) hi
      ((decode i hi).1.mpr ⟨a, b⟩)).trans (decode i hi).2
  refine ⟨exactHit, ?_, ?_⟩
  · rintro zero ⟨i, hi, a, b⟩
    have eq := zero.symm.trans (exactHit i hi a b)
    have := (rows i).counted
    omega
  · intro missing
    exact absent table _ 0 n (fun i _ hi h => missing ⟨i, hi, (decode i hi).1.mp h⟩)

def marker (title : Int) := if title < 0 then title * 2 + 1 else 0 - title * 2

def titleOf (flag : Int) :=
  let n := 0 - flag
  if n % 2 = 0 then n / 2 else 0 - (n + 1) / 2

theorem selection (title : Int) :
    titleOf (marker title) = title ∧ (marker title < 0 ↔ title ≠ 0) ∧
    ((0 - marker title) % 2 = 1 ↔ title < 0) := by
  unfold titleOf marker
  split <;> dsimp only <;> split <;> omega

theorem distinct (a b : Int) : marker a = marker b ↔ a = b := by
  constructor
  · intro h
    exact (selection a).1.symm.trans ((congrArg titleOf h).trans (selection b).1)
  · rintro rfl; rfl

theorem marker_fits (title : Int) (span : -4000000000000 < title ∧ title < 4000000000000) :
    -(2^63) < title * 2 ∧ title * 2 < 2^63 ∧ -(2^63) < marker title ∧
    0 - marker title + 1 < 2^63 := by
  unfold marker
  split <;> omega

/-- The empty visible name is dataSpan(0) with zero bytes.
Both decoded bounds are zero, independently of the event path. -/
theorem empty_title :
    (0 - (-1 : Int) - 1) / 2000000 = 0 ∧
    (0 - (-1 : Int) - 1) % 2000000 = 0 ∧ titleOf (marker (-1)) = -1 := by
  decide

end Axiom.Native.StructureHeads
