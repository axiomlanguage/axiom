/-!
# Reproducing a compiler

Fix a snapshot and a target. Each function includes all inputs from
its environment, so the model assumes that repeating a build on those
inputs is deterministic. In particular a change of assembler, link
flags or compiler sources starts a new comparison.
-/
namespace Axiom.Native.Bootstrap

def builds {α : Type} (step : α → Option α) (first : α) : Nat → Option α
  | 0 => some first
  | n + 1 => (builds step first n).bind step

/-- The first generation may still have the parent's instruction
    selection. A stable pair in the following generations is enough. -/
theorem reproducible {α : Type} {step : α → Option α} {candidate output : α}
    (produced : step candidate = some output) (checked : step output = some output)
    (n : Nat) : builds step candidate (n + 1) = some output := by
  induction n with
  | zero => exact produced
  | succ n ih => rw [builds, ih]; exact checked

/-- Assembly equality suffices even when the seed was a module or
    a different executable. Reassemble before every compilation. -/
theorem native {Image Listing : Type}
    (assemble : Listing → Option Image) (compile : Image → Option Listing)
    {first final : Listing} {compiler next : Image}
    (linked : assemble first = some compiler)
    (produced : compile compiler = some final)
    (relinked : assemble final = some next)
    (matched : compile next = some final)
    (n : Nat) :
    builds (fun text => (assemble text).bind compile) first (n + 1) = some final := by
  apply reproducible
  · simp [linked, produced]
  · simp [relinked, matched]

/-- If an assembly or compilation fails, later stages cannot recover
    inside this chain. Choosing another seed starts a separate chain. -/
theorem failure {α : Type} {step : α → Option α} {first : α} {n : Nat}
    (failed : builds step first n = none) (more : Nat) :
    builds step first (n + more) = none := by
  induction more with
  | zero => exact failed
  | succ m ih => rw [Nat.add_succ, builds, ih]; rfl

/-- Two different trusted parents which reach the same fixed point
    give the same observable output at every later build. -/
theorem agreement {α β : Type} {step : α → Option α} {left right result : α}
    (a : step left = some result) (b : step right = some result)
    (checked : step result = some result) (observe : α → β) (i j : Nat) :
    (builds step left (i + 1)).map observe = (builds step right (j + 1)).map observe := by
  rw [reproducible a checked, reproducible b checked]

/-!
## The stream compiler in compiler/pack.ax

An edge records an unquoted spelling which the packer has resolved
to a top-level definition. This relation may overestimate semantic
dependencies, for instance when a local shadows a function name.
Number rows by their position in the input. The queue below is
written newest first, so the old queue is a literal tail. A new
entry must have an already discovered parent and be fresh.
-/

namespace Stream

variable {α : Type} {edge : α → α → Prop} {root x : α} {rows : List α}

inductive Reach (edge : α → α → Prop) (root : α) : α → Prop where
  | entry : Reach edge root root
  | follow {x y : α} : Reach edge root x → edge x y → Reach edge root y

inductive Discovery (edge : α → α → Prop) (root : α) : List α → Prop where
  | entry : Discovery edge root [root]
  | insert {x y : α} {rows : List α} : Discovery edge root rows → x ∈ rows → edge x y → y ∉ rows →
      Discovery edge root (y :: rows)

theorem unique (trace : Discovery edge root rows) : rows.Nodup := by
  induction trace with
  | entry => simp
  | insert _ _ _ fresh ih => exact List.nodup_cons.mpr ⟨fresh, ih⟩

theorem discovered (trace : Discovery edge root rows) :
    root ∈ rows ∧ ∀ z ∈ rows, Reach edge root z := by
  induction trace with
  | entry =>
    refine ⟨by simp, ?_⟩
    intro z hz
    simp at hz
    exact hz ▸ Reach.entry
  | insert _ parent step _ ih =>
    refine ⟨List.mem_cons_of_mem _ ih.1, ?_⟩
    intro z hz
    rcases List.mem_cons.mp hz with same | earlier
    · subst z
      exact .follow (ih.2 _ parent) step
    · exact ih.2 _ earlier

/-- When every discovered row has been visited, exactly the reachable
    rows are selected, even for cycles and multiple incoming edges. -/
theorem exact_selection (trace : Discovery edge root rows)
    (closed : ∀ a ∈ rows, ∀ b, edge a b → b ∈ rows) :
    x ∈ rows ↔ Reach edge root x := by
  refine ⟨(discovered trace).2 x, ?_⟩
  intro h
  induction h with
  | entry => exact (discovered trace).1
  | follow _ step ih => exact closed _ ih _ step

/-- Every completed discovery gives the same projection in source
    order. The search order and positions of hash collisions disappear. -/
theorem same_output [DecidableEq α] {other : List α}
    (a : Discovery edge root rows) (b : Discovery edge root other)
    (left : ∀ x ∈ rows, ∀ y, edge x y → y ∈ rows)
    (right : ∀ x ∈ other, ∀ y, edge x y → y ∈ other) (source : List α) :
    source.filter (fun r => decide (r ∈ rows)) =
      source.filter (fun r => decide (r ∈ other)) := by
  have eq : (fun r => decide (r ∈ rows)) = (fun r => decide (r ∈ other)) := by
    funext r
    have member : r ∈ rows ↔ r ∈ other :=
      (exact_selection a left).trans (exact_selection b right).symm
    by_cases h : r ∈ rows
    · simp [h, member.mp h]
    · have absent : r ∉ other := fun hr => h (member.mpr hr)
      simp [h, absent]
  rw [eq]

/-- Four archive bytes per word, a zero guard word at the next aligned
    position, hash slots, four-word rows and the queue. The layout
    table has ten triples. All these fit the smaller seed's store. -/
theorem packing (pos hash row field : Nat) (hp : pos ≤ 2399992)
    (hh : hash < 16384) (hr : row < 8192) (hf : field < 10) :
    pos / 4 + 1 < 600000 ∧
    610000 + hash < 630000 ∧
    630000 + 4 * row + 3 < 670000 ∧
    670000 + row < 680000 ∧
    680000 + 3 * field + 2 < 1048576 := by
  omega

/-- The archive guard bytes, three-word label and instruction records
    of the reduced compiler never overlap. Bounds here are inclusive
    for the last guard byte and the last valid instruction start. -/
theorem small (pos label pc : Nat) (hb : pos ≤ 939997)
    (hl : 0 < label ∧ label ≤ 16665) (hi : 400000 ≤ pc ∧ pc ≤ 1048573) :
    1024 + pos / 5 < 189024 ∧
    350000 + 3 * label + 2 < pc ∧ pc + 2 < 1048576 := by
  omega

theorem extended (pos label pc : Nat) (hb : pos ≤ 1939997)
    (hl : 0 < label ∧ label ≤ 62324) (hi : 400000 ≤ pc ∧ pc ≤ 1551997) :
    2048 + 3 * label + 2 < 189024 ∧
    pc + 2 < 1552000 + pos / 5 ∧
    1552000 + pos / 5 < 1940000 ∧ 1940000 ≤ 2097152 := by
  omega

end Stream

end Axiom.Native.Bootstrap
