import Axiom.NativeDeclarationShapes
import Axiom.NativeIssueIndex
import Axiom.NativeRustSlots
import Axiom.NativeSourceScanner

/-!
# Body and type intervals in compiler/body-reader.ax

Assume the token adapter skips a correctly paired group in one step
and preserves the positions of its endpoints. Hidden tokens may include
any signs. The tag reset assumes the document has exclusive access to
the name table. The opening predicate is checked against linked
code, under the calling and instruction assumptions of NativeRustSlots.
-/

namespace Axiom.Native.BodyReader
open DeclarationShapes

/-- Classify an outer token as a hit or a miss. The hit can stand for a
line break, a contextual word, or a requested delimiter. -/
def seek (hit : Sign → Bool) (stop : Nat) : List Step → Nat
  | [] => stop
  | t :: ts => if hit t.sign then t.pos else seek hit stop ts

variable {start stop : Nat} {xs : List Step}

theorem earliest (ok : Interval stop start xs) (hit : Sign → Bool) :
    let pos := seek hit stop xs
    start ≤ pos ∧ pos ≤ stop ∧
    (pos < stop ↔ ∃ t ∈ xs, t.pos = pos ∧ hit t.sign) ∧
    (∀ t ∈ xs, hit t.sign → pos ≤ t.pos) := by
  induction xs generalizing start with
  | nil => simp [seek, show start = stop from ok]
  | cons t ts ih =>
    obtain ⟨rfl, adv, tail⟩ := ok
    have ⟨lo, hi, found, first⟩ := ih tail
    simp only [seek]
    by_cases h : hit t.sign
    · rw [if_pos h]
      refine ⟨Nat.le_refl _, by omega, iff_of_true (by omega) ⟨t, by simp, rfl, h⟩, ?_⟩
      intro x hx _
      rcases List.mem_cons.mp hx with rfl | mem
      · exact Nat.le_refl _
      · exact Nat.le_trans (Nat.le_of_lt adv) (within tail mem).1
    · rw [if_neg h]
      refine ⟨by omega, hi, ?_, ?_⟩
      · simpa [List.mem_cons, h, or_and_right, exists_or] using found
      · intro x hx yes
        rcases List.mem_cons.mp hx with rfl | mem
        · exact (h yes).elim
        · exact first _ mem yes

theorem hidden_tokens (xs : List Step) (replace : Step → List Sign) (hit : Sign → Bool) :
    seek hit stop (xs.map fun t => {t with hidden := replace t}) = seek hit stop xs := by
  induction xs <;> simp_all [seek]

/-- After a nonempty label and a visible arrow, even an empty action
cannot make the passive reader repeat a visit. A closing brace may lie
between the action's end and the next cursor. -/
theorem window (ok : Interval stop start xs) (hit : Sign → Bool)
    (arrow : Step) (atArrow : arrow ∈ xs) (selected : arrow.pos = seek hit stop xs)
    (nonempty : start < arrow.pos) (action limit next : Nat)
    (lo : arrow.next ≤ action) (order : action ≤ limit) (close : limit ≤ next)
    (hi : next ≤ stop) :
    start < seek hit stop xs ∧ seek hit stop xs < action ∧
    limit - action < stop - start ∧ stop - next < stop - start := by
  have := within ok atArrow
  omega

open IssueIndex

/-- Each loop iteration in syntaxReport clears just the owner tag.
Model the stores in their execution order. -/
def clear (m : Nat → Nat) : Nat → Nat → Nat
  | 0 => m
  | n + 1 => fun p => if p = addr n then 0 else clear m n p

theorem cleared (m : Nat → Nat) (n p : Nat) :
    clear m n p = if ∃ i < n, p = addr i then 0 else m p := by
  induction n with
  | zero => simp [clear]
  | succ n ih =>
    simp only [clear, ih]
    have step : (∃ i < n + 1, p = addr i) ↔ p = addr n ∨ ∃ i < n, p = addr i := by
      constructor
      · rintro ⟨i, h, rfl⟩
        rcases Nat.lt_or_eq_of_le (Nat.le_of_lt_succ h) with lt | rfl
        · exact Or.inr ⟨i, lt, rfl⟩
        · exact Or.inl rfl
      · rintro (rfl | ⟨i, h, rfl⟩)
        · exact ⟨n, by omega, rfl⟩
        · exact ⟨i, by omega, rfl⟩
    simp only [step]
    grind

theorem new_pass (m : Nat → Nat) (k : Key) (i : Nat) (f : Fin 4) :
    let row := addr (bucket k i)
    clear m size (row + f.val) = if f.val = 0 then 0 else m (row + f.val) := by
  have bound := (probing k i).2.2
  dsimp only
  rw [cleared]
  split
  · next h =>
    obtain ⟨j, _, e⟩ := h
    have zero : f.val = 0 := by unfold addr at e; omega
    simp [zero]
  · next h =>
    have nz : f.val ≠ 0 := fun e => h ⟨bucket k i, bound, by simp [e]⟩
    simp [nz]

theorem outside (m : Nat → Nat) (p : Nat) (safe : p < 2048576 ∨ 2096604 ≤ p) :
    clear m size p = m p := by
  rw [cleared, if_neg]
  rintro ⟨i, hi, rfl⟩
  unfold addr IssueIndex.start size at *
  omega

open RustSlots RustSlots.Op

/-- Two short-circuit jumps each skip a pop and the next comparison. -/
def code : List Op :=
  [enter, arg, lit 40, Op.eq, dup, lit 0, Op.eq, ifZero 4,
   popTop, arg, lit 91, Op.eq, dup, lit 0, Op.eq, ifZero 4,
   popTop, arg, lit 123, Op.eq, ret, endFn]

def answer (k : Int) : Outcome :=
  .returned (if k = 40 ∨ k = 91 ∨ k = 123 then 1 else 0)

set_option maxRecDepth 4096 in
theorem classify (k : Int) : RustSlots.run k 22 code [] = answer k := by
  by_cases l : k = 40
  · subst k; decide
  by_cases m : k = 91
  · subst k; decide
  by_cases r : k = 123
  · subst k; decide
  simp [RustSlots.run, RustSlots.runWith, code, answer, l, m, r]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (k : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then some (RustSlots.run k.toInt 22 code []) else none

theorem predicate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (k : Word)
    (valid : fits cpu l) (exactBytes : image = bytes cpu l) :
    evaluate cpu l image k = some (.returned 1) ↔ SourceScanner.Opening k.toInt := by
  simp [evaluate, valid, exactBytes, classify, answer, SourceScanner.Opening]
  grind

theorem different (cpu : Target) (l : Link) (image : RustSlots.Bytes) (k : Word)
    (bad : image ≠ bytes cpu l) : evaluate cpu l image k = none := by
  simp [evaluate, bad]

end Axiom.Native.BodyReader

/-!
## Numbering finite cases in product-cases.ax and body-reader.ax

The last component is the least significant digit. Lists below put it
first so removing it is a single division and remainder. Both consumers
supply the digits in the order of the declared inputs.
-/
namespace Axiom.Native.ProductIndex
open RustSlots RustSlots.Op

def append (prior radix digit : Int) : Int := prior * radix + digit

theorem extend {size p r d : Int} (prior : 0 ≤ p ∧ p < size)
    (digit : 0 ≤ d ∧ d < r) : 0 ≤ append p r d ∧ append p r d < size * r := by
  have lo := Int.mul_nonneg prior.1 (show 0 ≤ r by omega)
  have hi := Int.mul_le_mul_of_nonneg_right (show p + 1 ≤ size by omega) (show 0 ≤ r by omega)
  rw [Int.add_mul, Int.one_mul] at hi
  unfold append
  omega

theorem recover (p r d : Int) (digit : 0 ≤ d ∧ d < r) :
    append p r d / r = p ∧ append p r d % r = d := by
  unfold append
  rw [Int.add_comm, Int.add_mul_ediv_right _ _ (by omega),
    Int.ediv_eq_zero_of_lt digit.1 digit.2, Int.zero_add,
    Int.add_mul_emod_self_right, Int.emod_eq_of_lt digit.1 digit.2]
  exact ⟨rfl, rfl⟩

inductive Row : List Int → List Int → Int → Int → Prop where
  | empty : Row [] [] 1 0
  | push {rs ds size prior r d} (rest : Row rs ds size prior)
      (valid : 0 ≤ d ∧ d < r) (bounded : size * r ≤ 62) :
      Row (r :: rs) (d :: ds) (size * r) (append prior r d)

theorem bounded {rs ds size p} (input : Row rs ds size p) :
    0 ≤ p ∧ p < size ∧ size ≤ 62 := by
  induction input with
  | empty => decide
  | push _ digit limit ih =>
    have next := extend ⟨ih.1, ih.2.1⟩ digit
    exact ⟨next.1, next.2, limit⟩

theorem unique {rs ds size p} (left : Row rs ds size p) :
    ∀ {other capacity q}, Row rs other capacity q → p = q → ds = other := by
  induction left with
  | empty => intro other capacity q right _; cases right; rfl
  | @push rs ds size prior r d _ digit _ ih =>
    intro other capacity q right eq
    cases right with
    | @push _ more _ prev _ value rest valid _ =>
      have a := recover prior r d digit
      have b := recover prev r value valid
      rw [eq] at a
      rw [ih rest (a.1.symm.trans b.1), a.2.symm.trans b.2]

def code : List Op := [enterTriple, arg, argTwo, Op.mul, argThree, Op.add, ret, endFn]
def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (p r d : Word) : Option Outcome :=
  if fits cpu l ∧ image = bytes cpu l then
    some (runWith p.toInt r.toInt d.toInt 8 code [])
  else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fits cpu l) (same : image = bytes cpu l) (p r d : Word) (size : Int)
    (prior : 0 ≤ p.toInt ∧ p.toInt < size) (digit : 0 ≤ d.toInt ∧ d.toInt < r.toInt)
    (limit : size * r.toInt ≤ 62) :
    evaluate cpu l image p r d = some (.returned (append p.toInt r.toInt d.toInt)) := by
  have bound := extend prior digit
  have lo := Int.mul_nonneg prior.1 (show 0 ≤ r.toInt by omega)
  unfold append at bound
  have mulFits : signed (p.toInt * r.toInt) := by unfold signed; omega
  have addFits : signed (p.toInt * r.toInt + d.toInt) := by unfold signed; omega
  simp [evaluate, valid, same, code, runWith, append, mulFits, addFits]

theorem changed (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (bad : image ≠ bytes cpu l) (p r d : Word) : evaluate cpu l image p r d = none := by
  simp [evaluate, bad]

end Axiom.Native.ProductIndex
