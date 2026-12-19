import Axiom.NativeLifetime

/-!
# Repeated list, text and grid allocations

This file compares the retained allocation sequence with restoration
after every iteration in compiler/lifetime-loop.ax. The same restoration
can be modeled by a call returning an integer. NativeLoopRegions gives
the conditions for that step when a loop has no escaping references.
It does not derive those assumptions from the parser, assembly or ELF.
-/
namespace Axiom.Native.Lifetime.Iterations

/-- The caller already owns one five-byte joined string. -/
def cost (n : Nat) : Mark := ⟨n, n, 33 * n, n + 1, 16 * (n + 1)⟩

def joined := Payload.text [97, 98]
def row (n : Nat) := Payload.object [.text (n + 1), .text 0]
def pixels (i : Nat) := Payload.grid ⟨33, 1⟩ (fun _ => BitVec.ofNat 64 i)

def room (m : Mark) (n : Nat) : Prop :=
  Ready m joined ∧ Ready (bump m joined) (row n) ∧
  Ready (bump (bump m joined) (row n)) (pixels (n+1))

theorem capacity (n : Nat) : Bounded (cost n) ↔ n ≤ 31775 := by
  unfold Bounded cost
  simp only
  omega

theorem next_fits (n : Nat) : room (cost n) n ↔ n < 31775 := by
  simp [room, Ready, Arena.payloadWords, cost, joined, row, pixels, bump, Live, Shape.area, Grid.Shape]
  omega

def allocate (s : Heap) (n i : Nat) :=
  publish (publish (publish s joined) (row n)) (pixels i)

theorem step {s : Heap} {n : Nat} (before : s.mark = cost n)
    (fits : n < 31775) (i : Nat) :
    Run s (allocate s n i) ∧ (allocate s n i).mark = cost (n + 1) := by
  have ok : room s.mark n := before.symm ▸ (next_fits n).mpr fits
  constructor
  · exact .make (.make (.make .idle ok.1) ok.2.1) ok.2.2
  · simp [allocate, joined, row, pixels, publish, bump, before, cost,
      TextPool.rounded, Shape.area, Mark.mk.injEq]
    omega

def withoutCleanup (s : Heap) : Nat → Heap
  | 0 => s
  | n + 1 => allocate (withoutCleanup s n) n (n+1)

theorem retained {s : Heap} (start : s.mark = cost 0) (safe : Safe s)
    (n : Nat) (fits : n ≤ 31775) :
    let out := withoutCleanup s n
    Run s out ∧ Safe out ∧ out.mark = cost n ∧ (room out.mark n ↔ n < 31775) := by
  induction n with
  | zero => exact ⟨.idle, safe, start, by rw [withoutCleanup, start]; exact next_fits 0⟩
  | succ n ih =>
    obtain ⟨run, _, counts, _⟩ := ih (by omega)
    have after := (step counts fits (n+1)).2
    have ok : room (withoutCleanup s n).mark n := counts.symm ▸ (next_fits n).mpr fits
    have next : Run s (withoutCleanup s (n+1)) :=
      .make (.make (.make run ok.1) ok.2.1) ok.2.2
    refine ⟨next, (run_safe safe next).1, after, ?_⟩
    change room (allocate (withoutCleanup s n) n (n+1)).mark (n+1) ↔ n+1 < 31775
    rw [after]
    exact next_fits _

/-- Each iteration restores its entry counts. Its grid contents can vary. -/
def callsWithCleanup (s : Heap) : Nat → Heap
  | 0 => s
  | k + 1 =>
    let prior := callsWithCleanup s k
    restore prior.mark (allocate prior 0 (k+1))

theorem reusable {s : Heap} (start : s.mark = cost 0) (safe : Safe s) (n : Nat) :
    let out := callsWithCleanup s n
    Run s out ∧ Safe out ∧ out.mark = cost 0 ∧
    inspect out (.text 0) = inspect s (.text 0) := by
  induction n with
  | zero => exact ⟨.idle, safe, start, rfl⟩
  | succ n ih =>
    obtain ⟨run, prior, counts, kept⟩ := ih
    have body := (step counts (by decide) (n+1)).1
    have calls : Run s (callsWithCleanup s (n+1)) :=
      Run.call (r := ⟨301, 0, 0, 0⟩) (result := .scalar 0) run body trivial trivial
    have live : Live (callsWithCleanup s n).mark (.text 0) := by rw [counts]; exact Nat.zero_lt_succ 0
    have same := (rollback prior (run_safe prior body).2 live .here).2.2.1
    refine ⟨calls, (run_safe safe calls).1, counts, same.trans ?_⟩
    have a := live_later (grows (callsWithCleanup s n) joined).bounds live
    have b := live_later (grows (publish (callsWithCleanup s n) joined) (row 0)).bounds a
    exact (publish_preserves (pixels (n+1)) b).trans
      ((publish_preserves (row 0) a).trans ((publish_preserves joined live).trans kept))

/-- The observed boundary and the live caller text for any number of calls. -/
theorem witness (n : Nat) :
    let word := Payload.text [115,116,105,108,108]
    let caller := publish empty word
    let last := withoutCleanup caller 31775
    let out := callsWithCleanup caller n
    Safe last ∧ ¬room last.mark 31775 ∧ Safe out ∧
    out.mark = cost 0 ∧ inspect out (.text 0) = some word := by
  intro word caller last out
  have ready : Ready empty.mark word := by simp [Ready, word, empty]
  have valid : Safe caller := initialized empty_safe word ready
  have initial : caller.mark = cost 0 := rfl
  obtain ⟨_, ok, _, final⟩ := retained initial valid 31775 (by decide)
  obtain ⟨_, good, same, kept⟩ := reusable initial valid n
  exact ⟨ok, fun h => Nat.lt_irrefl _ (final.mp h), good, same, kept.trans rfl⟩

end Axiom.Native.Lifetime.Iterations
