import Axiom.NativeRustSlots
import Axiom.NativeNavigation

/-!
# Editor completions in compiler/navigation-*.ax

The numeric protocol starts with a fresh store. The index supplies the
candidate spellings in source order. Visibility is fixed for one scope,
reference prefix and documentation mode. We model a resolved class by
its key and a display spelling by its token ID. This leaves lexical
classification, canonicalisation, link construction and the host outside
the model. The storage inequalities use half-open intervals.
-/

namespace Axiom.Native.Options

open Navigation

def gap (bottom top : Nat) : Prop :=
  900000 ≤ bottom ∧ bottom ≤ top ∧ top ≤ 1870000

theorem initial : gap 900000 1870000 := by unfold gap; omega

theorem append (lo hi : Nat) (valid : gap lo hi) (ok : lo + 3 ≤ hi) :
    gap (lo + 3) hi ∧ lo + 2 < hi := by
  unfold gap at *
  omega

theorem allocate (lo hi width : Nat) (valid : gap lo hi)
    (ok : lo + width ≤ hi) (positive : 0 < width) :
    gap lo (hi - width) ∧ hi - width + width = hi ∧ hi - width < hi := by
  unfold gap at *
  omega

theorem both_orders (lo hi width : Nat) (valid : gap lo hi)
    (ok : lo + 3 + width ≤ hi) :
    gap (lo + 3) (hi - width) ∧ lo + 2 < hi - width := by
  unfold gap at *
  omega

theorem rewind (lo hi mark : Nat) (valid : gap lo hi)
    (saved : hi ≤ mark ∧ mark ≤ 1870000) : gap lo mark := by
  unfold gap at *
  omega

-- The first cell records the query number. A new query can reuse
-- every temporary row without making a previous head visible.
structure Bucket where
  epoch : Nat
  head : Nat

def touch (q : Nat) (b : Bucket) : Bucket :=
  if b.epoch = q then b else ⟨q, 0⟩

theorem fresh (completed : Nat) (b : Bucket) (past : b.epoch ≤ completed)
    (room : completed < 500000) :
    touch (completed + 1) b = ⟨completed + 1, 0⟩ ∧ completed + 1 < 2^63 := by
  have ne : b.epoch ≠ completed + 1 := by omega
  simp [touch, ne]
  omega

theorem current (q head : Nat) : (touch q ⟨q, head⟩).head = head := by
  simp [touch]

theorem separate_buckets (hash list key : Nat) :
    let a := 871000 + 2 * (hash % 8191)
    let b := 871000 + 2 * (8191 + (list * 131 + key) % 6271)
    a + 1 < b ∧ b + 1 < 900000 := by
  dsimp
  omega

namespace Reserve
open RustSlots RustSlots.Op

def accepts (lo hi width : Int) : Prop :=
  900000 ≤ lo ∧ hi ≤ 1870000 ∧ 0 < width ∧ lo + width ≤ hi

instance (lo hi width : Int) : Decidable (accepts lo hi width) := by
  unfold accepts
  infer_instance

def start (lo hi width : Int) := if accepts lo hi width then hi - width else 0

theorem exact (lo hi width : Int) :
    (start lo hi width = 0 ↔ ¬ accepts lo hi width) ∧
    (start lo hi width ≠ 0 →
      900000 ≤ lo ∧ lo ≤ start lo hi width ∧ start lo hi width < hi ∧
      start lo hi width + width = hi ∧ hi ≤ 1870000) := by
  unfold start accepts
  split <;> omega

def code : List RustSlots.Op :=
  [enterTriple,
   arg, lit 900000, RustSlots.Op.lt, ifZero 3, lit 0, ret, jumpNext,
   argTwo, lit 1870000, RustSlots.Op.gt, ifZero 3, lit 0, ret, jumpNext,
   argTwo, arg, RustSlots.Op.lt, ifZero 3, lit 0, ret, jumpNext,
   argThree, lit 1, RustSlots.Op.lt, ifZero 3, lit 0, ret, jumpNext,
   argThree, argTwo, arg, RustSlots.Op.sub, RustSlots.Op.gt, ifZero 3, lit 0, ret, jumpNext,
   argTwo, argThree, RustSlots.Op.sub, ret, endFn]

-- Even an invalid width cannot cause a subtraction trap. First check
-- the cursors, then the gap, and only then subtract the width.
set_option maxHeartbeats 3000000 in
set_option maxRecDepth 8192 in
theorem decision (lo hi width : Int) :
    runWith lo hi width 43 code [] = .returned (start lo hi width) := by
  by_cases a : lo < 900000
  · simp [runWith, code, a, start, show ¬ accepts lo hi width by unfold accepts; omega]
  by_cases b : hi > 1870000
  · simp [runWith, code, a, b, start, show ¬ accepts lo hi width by unfold accepts; omega]
  by_cases c : hi < lo
  · simp [runWith, code, a, b, c, start, show ¬ accepts lo hi width by unfold accepts; omega]
  by_cases d : width < 1
  · simp [runWith, code, a, b, c, d, start, show ¬ accepts lo hi width by unfold accepts; omega]
  have gapSafe : signed (hi - lo) := by unfold signed; omega
  by_cases e : width > hi - lo
  · simp [runWith, code, a, b, c, d, gapSafe, e, start,
      show ¬ accepts lo hi width by unfold accepts; omega]
  have safe : signed (hi - width) := by unfold signed; omega
  simp [runWith, code, a, b, c, d, gapSafe, e, safe, start,
    show accepts lo hi width by unfold accepts; omega]

def bytes (cpu : Target) (l : Link) := encode cpu l l.entry code

def evaluate (cpu : Target) (l : Link) (image : RustSlots.Bytes) (lo hi width : Word) : Option Outcome :=
  if fitsSpan image.length cpu l ∧ image = bytes cpu l then
    some (runWith lo.toInt hi.toInt width.toInt 43 code [])
  else none

theorem machine (cpu : Target) (l : Link) (image : RustSlots.Bytes)
    (valid : fitsSpan image.length cpu l) (same : image = bytes cpu l)
    (lo hi width : Word) :
    evaluate cpu l image lo hi width = some (.returned (start lo.toInt hi.toInt width.toInt)) := by
  unfold evaluate
  rw [if_pos ⟨valid, same⟩, decision]

end Reserve

def row (id : Nat) := 1870000 - 4 * id

theorem reserved (n id lo : Nat) (ok : lo + 4 * n ≤ 1870000)
    (positive : 0 < id) (bound : id ≤ n) :
    lo ≤ row n ∧ row n ≤ row id ∧ row id + 3 < 1870000 := by
  unfold row
  omega

theorem distinct_records (a b n : Nat) (ok : 4 * n ≤ 970000)
    (le : a < b) (bound : b ≤ n) : row b + 3 < row a := by
  unfold row
  omega

theorem table_separation (i w h : Nat) (hash : i < 65521)
    (word : 1 ≤ w ∧ w ≤ 65520) (bucket : h < 8191 + 6271) :
    slot i + 9 < 725210 + w ∧ 725210 + w < 800000 ∧
    800000 + 4096 < 805000 + w ∧ 805000 + w < 871000 ∧
    871000 + 2 * h + 1 < 900000 := by
  unfold slot
  omega

theorem owner_keys (f i : Nat) (doc : 1 ≤ f ∧ f ≤ 16384) (hash : i < 65521) :
    (file f - 1024) / 4 = f ∧ (slot i - 70000) / 10 = i ∧
    f < 16385 + i ∧ 1870000 + (16385 + i) < 1952000 ∧
    1952000 + (16385 + i) < 2048400 ∧ 2048403 < 2097152 := by
  unfold file slot
  omega

theorem display_code (word sign : Nat) (tag : sign < 3) (cap : word ≤ 65520) :
    (3 * word + sign) / 3 = word ∧ (3 * word + sign) % 3 = sign ∧
    3 * word + sign ≤ 196562 := by omega

/-- A candidate is considered once, even if it cannot be resolved. -/
def visible (found : Nat → Bool) (seen : List Nat) : List Nat → List Nat
  | [] => []
  | x :: xs =>
    if x ∈ seen then visible found seen xs
    else if found x then x :: visible found (x :: seen) xs
    else visible found (x :: seen) xs

theorem offered (found : Nat → Bool) (seen xs : List Nat) (k : Nat) :
    k ∈ visible found seen xs ↔ k ∈ xs ∧ k ∉ seen ∧ found k = true := by
  induction xs generalizing seen with
  | nil => simp [visible]
  | cons x xs ih =>
    simp only [visible]
    split
    · rename_i used
      rw [ih]
      simp only [List.mem_cons]
      grind
    · split <;> simp only [List.mem_cons, ih] <;> grind

theorem once (found : Nat → Bool) (seen xs : List Nat) :
    (visible found seen xs).Nodup := by
  induction xs generalizing seen with
  | nil => exact List.nodup_nil
  | cons x xs ih =>
    simp only [visible]
    split
    · exact ih _
    · split
      · exact List.nodup_cons.mpr ⟨by simp [offered], ih _⟩
      · exact ih _

theorem in_order (found : Nat → Bool) (seen xs : List Nat) :
    (visible found seen xs).Sublist xs := by
  induction xs generalizing seen with
  | nil => exact .slnil
  | cons x xs ih =>
    simp only [visible]
    split
    · exact .cons _ (ih _)
    · split
      · exact .cons₂ _ (ih _)
      · exact .cons _ (ih _)

def children (target : List Nat) (members : Nat → List Nat) : List Nat :=
  match target with
  | [d] => members d
  | _ => []

theorem require_one (target : List Nat) (members : Nat → List Nat) (k : Nat) :
    k ∈ children target members ↔ ∃ d, target = [d] ∧ k ∈ members d := by
  match target with
  | [] => simp [children]
  | [_] => simp [children]
  | _ :: _ :: _ => simp [children]

def join (left right : List Nat) :=
  left ++ visible (fun _ => true) left right

def keep (left right : List Nat) (share : Bool) :=
  left.filter fun k => (right.contains k) == share

theorem union_exact (left right : List Nat) (k : Nat) :
    k ∈ join left right ↔ k ∈ left ∨ k ∈ right := by
  simp only [join, List.mem_append, offered]
  grind

theorem union_order (left right : List Nat) :
    (join left right).take left.length = left ∧
    ((join left right).drop left.length).Sublist right := by
  simp [join, in_order]

theorem intersection_exact (left right : List Nat) (k : Nat) :
    k ∈ keep left right true ↔ k ∈ left ∧ k ∈ right := by
  simp [keep]

theorem difference_exact (left right : List Nat) (k : Nat) :
    k ∈ keep left right false ↔ k ∈ left ∧ k ∉ right := by
  simp [keep]

theorem filter_order (left right : List Nat) (share : Bool) :
    (keep left right share).Sublist left := List.filter_sublist

def display (entries : List (Nat × Nat)) (k : Nat) : Option Nat :=
  entries.foldl (fun last pair => if pair.1 = k then some pair.2 else last) none

theorem latest (entries : List (Nat × Nat)) (k word : Nat) :
    display (entries ++ [(k, word)]) k = some word := by
  simp [display]

theorem unaffected (entries : List (Nat × Nat)) (k other word : Nat) (h : other ≠ k) :
    display (entries ++ [(other, word)]) k = display entries k := by
  simp [display, h]

end Axiom.Native.Options
