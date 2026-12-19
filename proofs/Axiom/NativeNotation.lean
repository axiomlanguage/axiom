import Axiom.NativeArguments

/-!
# Reading and writing Axiom notation

A word list is ordered by rendering preference. Reading may accept
synonyms for the same sign. Signs use an empty list. The native writer
targets signs or the shipped English table, while customized words
are an additional input mode.

This model starts after scanning, classification of protected spans and
determination of operator boundaries. Tokens carry their original bytes.
The preservation theorem is about token meanings. It assumes the same
token boundaries and name positions on rereading and excludes changes
to separator whitespace. It does not verify the scanner or settings parser.
-/

namespace Axiom.Native.Notation

-- Editor conversions are partial. Only accept pairs for which the
-- reverse conversion recovers the exact input, including separators.
-- A profile fixes both functions for the duration of a conversion.
def checked (forward back : Bytes → Bytes) (input : Bytes) : Option Bytes :=
  let output := forward input
  if back output = input then some output else none

theorem checked_pair (f g : Bytes → Bytes) (a b : Bytes) :
    checked f g a = some b ↔ f a = b ∧ g b = a := by
  simp only [checked]
  split <;> simp_all <;> grind

theorem checked_inverse (f g : Bytes → Bytes) (a b : Bytes) :
    checked f g a = some b ↔ checked g f b = some a := by
  rw [checked_pair, checked_pair, and_comm]

theorem checked_injective {f g : Bytes → Bytes} {a b shared : Bytes}
    (left : checked f g a = some shared) (right : checked f g b = some shared) : a = b :=
  ((checked_pair f g a shared).mp left).2.symm.trans ((checked_pair f g b shared).mp right).2

-- Different personal views of one stored spelling recover the same bytes.
theorem shared_storage {f g h k : Bytes → Bytes} {stored a b : Bytes}
    (first : checked f g stored = some a) (second : checked h k stored = some b) :
    checked g f a = checked k h b := by
  rw [(checked_inverse f g stored a).mp first, (checked_inverse h k stored b).mp second]

structure Entry where
  sign : Bytes
  word : Bytes
  deriving DecidableEq

abbrev Table := List Entry

def readWord (t : Table) (word : Bytes) : Option Bytes :=
  (t.find? (fun e => e.word == word)).map Entry.sign

def spelling (t : Table) (sign : Bytes) : Option Bytes :=
  (t.find? (fun e => e.sign == sign)).map Entry.word

/-- A word can be repeated only for the same sign. -/
def Unique (t : Table) := ∀ e ∈ t, readWord t e.word = some e.sign

/-- Exact recovery of the original spelling additionally requires one
preferred word per sign. -/
def Preferred (t : Table) := ∀ e ∈ t, spelling t e.sign = some e.word

def audit (t : Table) : Bool :=
  t.all fun e => readWord t e.word == some e.sign && spelling t e.sign == some e.word

theorem audit_exact (t : Table) : audit t = true ↔ Unique t ∧ Preferred t := by
  simp only [audit, Unique, Preferred, List.all_eq_true, Bool.and_eq_true, beq_iff_eq]
  constructor
  · intro ok; exact ⟨fun e h => (ok e h).1, fun e h => (ok e h).2⟩
  · rintro ⟨left, right⟩ e h
    exact ⟨left e h, right e h⟩

theorem collision {t : Table} {a b : Entry} (valid : Unique t)
    (first : a ∈ t) (second : b ∈ t) (same : a.word = b.word) : a.sign = b.sign := by
  have meaning := valid a first
  rw [same, valid b second] at meaning
  exact Option.some.inj meaning.symm

theorem write_read {t : Table} {sign word : Bytes} (valid : Unique t)
    (chosen : spelling t sign = some word) : readWord t word = some sign := by
  obtain ⟨e, found, rfl⟩ := Option.map_eq_some_iff.mp chosen
  have same : e.sign = sign := by simpa using List.find?_some found
  rw [valid e (List.mem_of_find?_eq_some found), same]

theorem read_write {t : Table} {sign word : Bytes} (valid : Preferred t)
    (found : readWord t word = some sign) : spelling t sign = some word := by
  obtain ⟨e, hit, rfl⟩ := Option.map_eq_some_iff.mp found
  have same : e.word = word := by simpa using List.find?_some hit
  rw [valid e (List.mem_of_find?_eq_some hit), same]

/-- Literal snapshot of the 18 ASCII pairs in lib/operators.axiom.
The audit checks this list, not the extraction of a future library. -/
def ascii (s : String) : Bytes := s.toList.map (fun c => BitVec.ofNat 8 c.toNat)

def entry (sign word : String) : Entry := ⟨ascii sign, ascii word⟩

def english : Table :=
  [entry "|" "union", entry "&" "intersect", entry "\\" "without",
   entry "->" "to", entry "!" "does", entry "=>" "gives", entry ".." "through",
   entry "+" "plus", entry "-" "minus", entry "*" "times", entry "/" "over",
   entry "%" "mod", entry "==" "is", entry "!=" "isnt", entry "<" "below",
   entry "<=" "upto", entry ">" "above", entry ">=" "atleast"]

theorem english_valid : Unique english ∧ Preferred english :=
  (audit_exact english).mp (by decide)

theorem signs_valid : Unique [] ∧ Preferred [] := by simp [Unique, Preferred]

/-- operatorIndex packs a one- or two-byte sign code together with a
byte offset into the embedded operator table. A slot starts at one. -/
theorem operator_slot (slot code pos : Nat)
    (valid : 1 ≤ slot ∧ slot ≤ 39) (sign : code ≤ 65535) (offset : pos < 2000000) :
    1985160 < 1985160 + slot ∧ 1985160 + slot < 1985200 ∧
    (code * 2000000 + pos) / 2000000 = code ∧
    (code * 2000000 + pos) % 2000000 = pos ∧ code * 2000000 + pos < 2^63 := by omega

/-- Untranslatable signs and identifiers in name positions retain their
classification. Opaque bytes may themselves contain words or signs. -/
inductive Kept where
  | quoted | comment | foreign | name | tight | other
  deriving DecidableEq

inductive Token where
  | keep (kind : Kept) (raw : Bytes)
  | word (raw : Bytes)
  | sign (raw : Bytes)
  deriving DecidableEq

def raw : Token → Bytes
  | .keep _ b | .word b | .sign b => b

def read (t : Table) : Token → Token
  | .word w => match readWord t w with
    | none => .word w
    | some s => .sign s
  | x => x

def spell (t : Table) : Token → Token
  | .sign s => match spelling t s with
    | none => .sign s
    | some w => .word w
  | x => x

def rewrite (src dst : Table) (x : Token) := spell dst (read src x)

/-- A name left unrecognized in the input must not acquire a new
operator meaning in the output. This is a real restriction on round trips. -/
def Compatible (src dst : Table) : Token → Prop
  | .word w => readWord src w = none → readWord dst w = none
  | _ => True

theorem protected_span (src dst : Table) (kind : Kept) (bytes : Bytes) :
    rewrite src dst (.keep kind bytes) = .keep kind bytes := rfl

private theorem written_sign {t : Table} (valid : Unique t) (s : Bytes) :
    read t (spell t (.sign s)) = .sign s := by
  cases choice : spelling t s with
  | none => simp [read, spell, choice]
  | some w => simp [read, spell, choice, write_read valid choice]

theorem token_meaning {src dst : Table} (valid : Unique dst)
    (x : Token) (compatible : Compatible src dst x) :
    read dst (rewrite src dst x) = read src x := by
  cases x with
  | keep => rfl
  | sign => exact written_sign valid _
  | word w =>
    unfold rewrite
    cases choice : readWord src w with
    | some sign => simpa [read, choice] using written_sign valid sign
    | none =>
      have unchanged := compatible choice
      simp [read, spell, choice, unchanged]

abbrev Stream := List Token

def convert (src dst : Table) (xs : Stream) := xs.map (rewrite src dst)

def Meaning (src : Table) (xs : Stream) := xs.map (read src)

def Canonical (src : Table) (xs : Stream) := convert src src xs = xs

theorem preservation {src dst : Table} (valid : Unique dst)
    (xs : Stream) (ready : ∀ x ∈ xs, Compatible src dst x) :
    Meaning dst (convert src dst xs) = Meaning src xs := by
  rw [Meaning, Meaning, convert, List.map_map]
  exact List.map_congr_left (fun x mem => token_meaning valid x (ready x mem))

/-- Synonyms normalize to the source's preferred spelling. -/
theorem back_to_preferred {src dst : Table} (valid : Unique dst)
    (xs : Stream) (ready : ∀ x ∈ xs, Compatible src dst x) :
    convert dst src (convert src dst xs) = convert src src xs := by
  simp only [convert, List.map_map]
  apply List.map_congr_left
  intro x h
  exact congrArg (spell src) (token_meaning valid x (ready x h))

theorem roundtrip {src dst : Table} (valid : Unique dst)
    (xs : Stream) (ready : ∀ x ∈ xs, Compatible src dst x) (preferred : Canonical src xs) :
    convert dst src (convert src dst xs) = xs :=
  (back_to_preferred valid xs ready).trans preferred

/-- Exact recovery from signs through English for streams without
colliding names. The sign form is already canonical. -/
theorem signs_english (xs : Stream) (ready : ∀ x ∈ xs, Compatible [] english x) :
    convert english [] (convert [] english xs) = xs := by
  apply roundtrip english_valid.1 xs ready
  unfold Canonical convert
  have same : rewrite [] [] = id := by funext x; cases x <;> rfl
  simp [same]

def kept : Token → Option (Kept × Bytes)
  | .keep reason bytes => some (reason, bytes)
  | _ => none

private theorem unchanged (src dst : Table) (x : Token) :
    kept (rewrite src dst x) = kept x := by
  cases x with
  | keep => rfl
  | sign s => cases h : spelling dst s <;> simp [rewrite, read, spell, kept, h]
  | word w =>
    cases h : readWord src w with
    | none => simp [rewrite, read, spell, kept, h]
    | some s => cases c : spelling dst s <;> simp [rewrite, read, spell, kept, h, c]

/-- Even for conflicting dictionaries, a protected span cannot disappear
or change its contents or relative order. -/
theorem protected_sequence (src dst : Table) (xs : Stream) :
    (convert src dst xs).filterMap kept = xs.filterMap kept := by
  induction xs with
  | nil => rfl
  | cons head rest ih =>
    simp only [convert, List.map_cons, List.filterMap_cons, unchanged] at *
    rw [ih]

/-- The custom-word table probes 3801 cells. Its packed token pointer,
operator slot and fold flag can be separated exactly. -/
theorem custom_slot (hash token slot fold : Nat) (bucket : hash < 3801)
    (pos : 1 ≤ token ∧ token ≤ 1939999) (valid : 1 ≤ slot ∧ slot ≤ 39) (bit : fold ≤ 1) :
    let packed := token * 128 + 2 * slot + fold
    1996200 ≤ 1996200 + hash ∧ 1996200 + hash < 2000010 ∧
    0 < packed ∧ packed < 2^63 ∧ packed / 128 = token ∧
    packed % 128 / 2 = slot ∧ packed % 2 = fold := by omega

/-- A one-byte sign occupies its own code. For two non-NUL bytes,
the split used by noteSpell inverts first*256 + second. Escaped
backslash is already decoded to the single byte 92 by operatorCode. -/
theorem sign_code (a b : BitVec 8) (nonzero : a.toNat > 0) :
    let code := a.toNat * 256 + b.toNat
    256 ≤ code ∧ code ≤ 65535 ∧ code / 256 = a.toNat ∧ code % 256 = b.toNat := by
  have := a.isLt
  have := b.isLt
  omega

private def sample : Stream :=
  [.keep .quoted (ascii "\"a -> b\""), .sign (ascii "->"), .keep .name (ascii "to"),
   .keep .comment (ascii "// + plus"), .keep .foreign (ascii "js\"a > 2\"")]

example : (convert [] english sample).filterMap kept = sample.filterMap kept := by decide
example : convert english [] (convert [] english sample) = sample := by decide
example : rewrite [entry "->" "nach"] [] (.word (ascii "nach")) = .sign (ascii "->") := by decide
example : audit [entry "+" "same", entry "-" "same"] = false := by decide
example : convert english [] (convert [] english [.word (ascii "to")]) ≠
    [.word (ascii "to")] := by decide

end Axiom.Native.Notation
