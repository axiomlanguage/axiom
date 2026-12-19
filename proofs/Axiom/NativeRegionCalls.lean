import Axiom.NativeLifetime
import Axiom.NativeCalls
import Axiom.NativeFrameWindows

/-!
# From saved frame words to the lifetime model

This links the modeled stack and heap at the scalar return boundary.
The prologue writes the counters of each enabled pool at its specified
byte offsets. After arbitrary nested stack activity the epilogue reads
the same bounds, then applies them to the final heap. A disabled pool
has no runtime allocation and its logical counters are zero.
The two traces are overapproximations. Relating either trace to a
particular execution of the machine code is a separate obligation.
-/

namespace Axiom.Native.RegionCalls

open Call Lifetime Guards.Frames

def present (r : Pools) (m : Mark) : Prop :=
  (r.lists = false → m.objects = 0) ∧
  (r.grids = false → m.grids = 0 ∧ m.words = 0) ∧
  (r.texts = false → m.texts = 0 ∧ m.bytes = 0)

/-- Words outside the saved set, including padding, may have any value. -/
def image (r : Pools) (fp : Int) (m : Mark) (other : Tape) : Tape :=
  fun p =>
    if r.lists ∧ p = fp - 304 then BitVec.ofNat 64 m.objects
    else if r.grids ∧ p = fp - 288 then BitVec.ofNat 64 m.grids
    else if r.grids ∧ p = fp - 280 then BitVec.ofNat 64 m.words
    else if r.texts ∧ p = fp - 272 then BitVec.ofNat 64 m.texts
    else if r.texts ∧ p = fp - 264 then BitVec.ofNat 64 m.bytes
    else other p

def decode (r : Pools) (fp : Int) (m : Tape) : Mark :=
  let read (active : Bool) (i : Fin 5) :=
    if active then (m (fp + counterByte i 0)).toNat else 0
  ⟨read r.lists 0, read r.grids 1, read r.grids 2, read r.texts 3, read r.texts 4⟩

theorem exact_image {r : Pools} {m : Mark} (active : present r m)
    (limits : Bounded m) (fp : Int) (other : Tape) :
    decode r fp (image r fp m other) = m := by
  rcases r with ⟨l, g, t⟩
  rcases m with ⟨objects, grids, words, texts, bytes⟩
  unfold Bounded at limits
  have pos0 : counterByte 0 0 = -304 := by decide
  have pos1 : counterByte 1 0 = -288 := by decide
  have pos2 : counterByte 2 0 = -280 := by decide
  have pos3 : counterByte 3 0 = -272 := by decide
  have pos4 : counterByte 4 0 = -264 := by decide
  cases l <;> cases g <;> cases t <;>
    simp [decode, image, pos0, pos1, pos2, pos3, pos4, present, Int.sub_eq_add_neg,
      BitVec.toNat_ofNat] at * <;> omega

theorem exact_counters {r : Pools} {m : Mark} (active : present r m)
    (limits : Bounded m) {fp : Int} {before other after : Tape}
    {budget left : Word} {peak : Nat}
    (exec : Activity fp (saveRegion fp before (image r fp m other)) budget after left peak) :
    decode r fp after = m := by
  have reads := restore_snapshot _ _ _ _ _ _ _ exec
  unfold decode
  simp only [reads]
  exact exact_image active limits fp other

theorem scalar_exit {r : Pools} {s t : Heap} {root value : Value}
    (active : present r s.mark) (safe : Lifetime.Safe s) (run : Run s t)
    (live : Live s.mark root) (path : Reach t root value)
    {fp : Int} {before other after : Tape} {budget left : Word} {peak : Nat}
    (exec : Activity fp (saveRegion fp before (image r fp s.mark other)) budget after left peak) :
    let out := restore (decode r fp after) t
    Lifetime.Safe out ∧ Extends s out ∧ Reach out root value ∧ Live out.mark value ∧
    inspect out value = inspect t value ∧ out.cells = t.cells := by
  rw [exact_counters active safe.limits exec]
  have growth := (run_safe safe run).2
  exact ⟨(restored safe growth).1, (restored safe growth).2, rollback safe growth live path⟩

theorem next_allocation {r : Pools} {s t : Heap} (active : present r s.mark)
    (safe : Lifetime.Safe s) (run : Run s t) (p : Payload) (fits : Ready s.mark p)
    {fp : Int} {before other after : Tape} {budget left : Word} {peak : Nat}
    (exec : Activity fp (saveRegion fp before (image r fp s.mark other)) budget after left peak) :
    let out := restore (decode r fp after) t
    let id := fresh s.mark p
    inspect out id = none ∧ inspect (publish out p) id = some p ∧
    Lifetime.Safe (publish out p) ∧ Extends s (publish out p) := by
  rw [exact_counters active safe.limits exec]
  exact reuse safe (run_safe safe run).2 p fits

end Axiom.Native.RegionCalls
