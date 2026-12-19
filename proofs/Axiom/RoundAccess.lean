import Std

namespace Axiom.RoundAccess

-- For a known expression the low bit is constant, the next bit
-- multiplies the round index, and the high part names an invariant.
def colour (code round : Nat) (value : Nat → Nat) :=
  (code % 2 + (code % 4 / 2) * round +
    (if code / 4 = 0 then 0 else value (code / 4))) % 2

def combine (a b : Nat) :=
  4 * (if a / 4 = b / 4 then 0 else a / 4 + b / 4) +
  2 * ((a % 4 / 2 + b % 4 / 2) % 2) + (a % 2 + b % 2) % 2

theorem separated (a b j k : Nat) (v : Nat → Nat)
    (left : a % 4 < 2) (right : b % 4 < 2) (opposite : combine a b = 1) :
    colour a j v ≠ colour b k v := by
  unfold combine at opposite
  have same : a / 4 = b / 4 := by split at opposite <;> omega
  unfold colour
  rw [same, show a % 4 / 2 = 0 by omega, show b % 4 / 2 = 0 by omega,
    Nat.zero_mul, Nat.zero_mul]
  split at opposite <;> omega

theorem evenStride (start step i : Nat) (even : step % 2 = 0) :
    (start + i * step) % 2 = start % 2 := by
  rw [Nat.add_mod, Nat.mul_mod, even]
  simp

theorem distinctCells (x y u v : Nat) (different : (x + y) % 2 ≠ (u + v) % 2) :
    (x, y) ≠ (u, v) := by
  intro equal
  cases equal
  contradiction

end Axiom.RoundAccess
