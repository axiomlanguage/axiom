import Std

/- Counting distinct integer members on a segment with no internal
   endpoints. The compiler shifts the first integer of the segment to
   position zero. Its membership test is periodic within the segment.
   This proof concerns natural arithmetic, not the machine implementation. -/
namespace Axiom.Periodic

def hits (p : Nat → Bool) : Nat → Nat
  | 0 => 0
  | n + 1 => hits p n + (if p n then 1 else 0)

theorem shift (p : Nat → Bool) (period : Nat)
    (repeats : ∀ i, p (period + i) = p i) (n : Nat) :
    hits p (period + n) = hits p period + hits p n := by
  induction n with
  | zero => simp [hits]
  | succ n ih =>
    rw [← Nat.add_assoc, hits, ih, repeats, hits]
    omega

theorem blocks (p : Nat → Bool) (period : Nat)
    (repeats : ∀ i, p (period + i) = p i) (q r : Nat) :
    hits p (period * q + r) = q * hits p period + hits p r := by
  induction q with
  | zero => simp
  | succ q ih =>
    rw [Nat.mul_succ, Nat.add_comm (period * q) period, Nat.add_assoc,
        shift p period repeats, ih, Nat.succ_mul]
    omega

theorem count (p : Nat → Bool) (period width : Nat)
    (positive : 0 < period) (repeats : ∀ i, p (period + i) = p i) :
    hits p width =
      (width / period) * hits p period + hits p (width % period) ∧
    width % period < period := by
  constructor
  · have h := blocks p period repeats (width / period) (width % period)
    rw [Nat.div_add_mod] at h
    exact h
  · exact Nat.mod_lt _ positive

end Axiom.Periodic
