import Axiom.NativeGallery
import Axiom.NativeProjection

/-!
# Exact intersection of two progressions

The model starts after conversion to a common decimal unit. We
use mathematical integers, and justify the modular reductions in
gridProduct and gridIndex, including the case of negative offsets.
The linked certificate separately covers gridPlus.
-/
namespace Axiom.Native.Progression
open Numeric

def product (x y m : Int) :=
  if y = 0 then 0 else if x ≤ (2^63-1) / y then x*y % m
  else Gallery.run 0 x m y.toNat

theorem product_exact {x y m : Int} (hx : Gallery.reduced x m) (hy : Gallery.reduced y m) :
    product x y m = x*y % m := by
  have hm : 0 < m := by have := hx.1; have := hx.2; omega
  unfold product
  split
  · subst y; simp
  split
  · rfl
  have eq := (Gallery.multiply ⟨Int.le_refl 0, hm⟩ hx y.toNat).2
  simpa [Int.toNat_of_nonneg hy.1] using eq

theorem fast_safe {x y : Int} (hx : 0 ≤ x) (hy : 0 < y) (guard : x ≤ (2^63-1) / y) :
    0 ≤ x*y ∧ x*y < 2^63 := by
  exact ⟨Int.mul_nonneg hx (by omega), by have := (Int.le_ediv_iff_mul_le hy).mp guard; omega⟩

private theorem reduced (z : Int) {m : Int} (hm : 0 < m) : Gallery.reduced (z % m) m :=
  ⟨Int.emod_nonneg z (by omega), Int.emod_lt_of_pos z hm⟩

private theorem times (a b n : Int) : (a*(b%n))%n = a*b%n := by
  rw [Int.mul_emod, Int.emod_emod, ← Int.mul_emod]

private theorem minus (a b n : Int) : (a-b)%n = (a%n-b%n)%n := by simp

/-- The inner loop of gridIndex. Its second Euclidean argument decreases
strictly until the first is the common divisor. -/
def solve (m a b x y : Int) : Int :=
  if 0 < b then
    solve m b (a%b) y ((x - product ((a/b)%m) y m)%m)
  else x
termination_by b.toNat
decreasing_by have := Int.emod_lt_of_pos a (by omega : 0 < b); omega

private theorem advance (u d m a b x y : Int) (hm : 0 < m)
    (hy : Gallery.reduced y m)
    (ix : (u*x)%m = (a*d)%m) (iy : (u*y)%m = (b*d)%m) :
    (u*((x - product ((a/b)%m) y m)%m))%m = (a%b*d)%m := by
  have mul : (u * product ((a/b)%m) y m)%m = ((a/b)*(b*d))%m := by
    rw [product_exact (reduced _ hm) hy, times,
        show u * ((a / b % m) * y) = (a/b % m) * (u*y) by grind,
        Int.mul_emod, Int.emod_emod, iy, ← Int.mul_emod]
  rw [times, Int.mul_sub, minus, ix, mul, ← minus,
      show a*d - (a/b)*(b*d) = (a%b)*d by rw [Int.emod_def]; grind]

theorem solver (u d m a b x y : Int) (hm : 0 < m) (ha : 0 ≤ a) (hb : 0 ≤ b)
    (one : Int.gcd a b = 1)
    (hx : Gallery.reduced x m) (hy : Gallery.reduced y m)
    (ix : (u*x)%m = (a*d)%m) (iy : (u*y)%m = (b*d)%m) :
    Gallery.reduced (solve m a b x y) m ∧
    u * solve m a b x y % m = d%m := by
  rw [solve]
  split
  · rename_i pos
    have same : Int.gcd b (a%b) = 1 := by
      rw [Int.emod_def, Int.gcd_sub_mul_left_right, Int.gcd_comm]
      exact one
    exact solver u d m b (a%b) y _ hm hb (Int.emod_nonneg _ (by omega)) same hy
      (reduced _ hm) iy (advance _ _ _ _ _ _ _ hm hy ix iy)
  · have bz : b = 0 := by omega
    subst b
    simp at one
    have aa : a = 1 := by omega
    exact ⟨hx, by simpa [aa] using ix⟩
termination_by b.toNat
decreasing_by have := Int.emod_lt_of_pos a (by omega : 0 < b); omega

def index (s t delta : Int) : Int :=
  let g : Int := Int.gcd t s
  let m := t/g
  solve m (s/g) m ((delta/g)%m) 0

theorem solution (s t delta : Int) (hs : 0 < s) (ht : 0 < t)
    (ok : (Int.gcd t s : Int) ∣ delta) :
    Gallery.reduced (index s t delta) (period s t) ∧
    index s t delta * s % t = delta % t := by
  let g : Int := Int.gcd t s
  have gp : 0 < g := by
    have := Int.gcd_pos_of_ne_zero_left s (by omega : t ≠ 0)
    unfold g
    omega
  have mp : 0 < t/g := period_positive s t ht
  have up : 0 < s/g := Int.ediv_pos_of_pos_of_dvd hs (by omega) (Int.gcd_dvd_right t s)
  have one : Int.gcd (s/g) (t/g) = 1 := by
    rw [Int.gcd_comm]
    exact Int.gcd_ediv_gcd_ediv_gcd (Int.gcd_pos_of_ne_zero_left s (by omega : t ≠ 0))
  have h := solver (s/g) (delta/g) (t/g) (s/g) (t/g) _ 0 mp (by omega) (by omega)
    one (reduced (delta/g) mp) ⟨Int.le_refl 0, mp⟩ (times _ _ _) (by simp)
  refine ⟨h.1, ?_⟩
  have eq : ((s/g) * index s t delta) % (t/g) = (delta/g) % (t/g) := h.2
  have lifted := congrArg (fun n => g*n) eq
  dsimp at lifted
  rw [← Int.mul_emod_mul_of_pos _ _ gp, ← Int.mul_emod_mul_of_pos _ _ gp,
    ← Int.mul_assoc, Int.mul_ediv_cancel' (show g ∣ s from Int.gcd_dvd_right t s),
    Int.mul_ediv_cancel' (show g ∣ t from Int.gcd_dvd_left t s),
    Int.mul_ediv_cancel' ok, Int.mul_comm s] at lifted
  exact lifted

/-- The combined period and computed origin describe exactly the two
input predicates, also for negative origins and non-coprime strides. -/
theorem intersection (s t a b n : Int) (hs : 0 < s) (ht : 0 < t)
    (ok : (Int.gcd t s : Int) ∣ b%t - a%s) :
    let r := index s t (b%t - a%s)
    let m := s * period s t
    (n % s = a % s ∧ n % t = b % t) ↔ n % m = (a%s + s*r) % m := by
  intro r m
  have solved := (solution s t _ hs ht ok).2
  have reduce (k : Int) : (a%s + s*k)%t = b%t ↔ k % period s t = r % period s t := by
    rw [← gcd_reduction k s t _ r ht solved, Int.emod_sub_emod b t (a%s)]
    rw [← Int.emod_sub_cancel_right (a%s), show a%s + s*k - a%s = s*k by omega, Int.mul_comm s]
  have first (x : Int) : x%s = a%s ↔ ∃ k : Int, x = a%s + s*k := by
    rw [← residue_exact, Int.emod_emod]
  constructor
  · rintro ⟨one,two⟩
    obtain ⟨k,rfl⟩ := (first n).mp one
    obtain ⟨q,eq⟩ := (residue_exact k _ _).mp ((reduce k).mp two)
    exact (residue_exact _ _ _).mpr ⟨q, by unfold m; rw [eq]; grind⟩
  · intro both
    obtain ⟨q,rfl⟩ := (residue_exact _ _ _).mp both
    let k := r + period s t * q
    have written : a % s + s * r + m * q = a % s + s * k := by unfold m k; grind
    rw [written]
    exact ⟨(first _).mpr ⟨k,rfl⟩, (reduce k).mpr ((residue_exact _ _ _).mpr ⟨q,rfl⟩)⟩

theorem incompatible (s t a b n : Int) (miss : ¬ (Int.gcd t s : Int) ∣ b%t - a%s) :
    ¬ (n%s = a%s ∧ n%t = b%t) := by
  rintro ⟨one,two⟩
  have h : n%s = (a%s)%s := by simpa using one
  obtain ⟨k,rfl⟩ := (residue_exact _ _ _).mp h
  apply gcd_impossible k s t (b%t - a%s) miss
  rw [Int.emod_sub_emod, Int.mul_comm k, ← show a%s + s*k - a%s = s*k by omega]
  exact (Int.emod_sub_cancel_right _).mpr two

/-- The representative is formed without an overflowing sum. -/
theorem representative (s m a k : Int) (hs : 0 < s) (hk : Gallery.reduced k m)
    (bound : s*m < 2^63) :
    0 ≤ a%s + s*k ∧ a%s + s*k < s*m ∧ s*k < 2^63 := by
  have start := reduced a hs
  have lower := Int.mul_nonneg (by omega : 0 ≤ s) hk.1
  have upper := Int.mul_le_mul_of_nonneg_left (show k+1 ≤ m from hk.2) (by omega : 0 ≤ s)
  rw [Int.mul_add, Int.mul_one] at upper
  unfold Gallery.reduced at *
  omega

/-- With a finite lower bound, the first reachable member is enough
to decide whether clipping at an upper bound leaves a witness. -/
theorem first_member (lo hi r m : Int) (hm : 0 < m) :
    lo + (r%m - lo%m)%m ≤ hi ↔ ∃ n : Int, lo ≤ n ∧ n ≤ hi ∧ n%m = r%m := by
  simp only [Int.emod_sub_emod, Int.sub_emod_emod]
  constructor
  · intro bound
    refine ⟨_, ?_, bound, ?_⟩
    · have := (reduced (r-lo) hm).1; omega
    · rw [Int.add_emod, Int.emod_emod, ← Int.add_emod, show lo + (r-lo) = r by omega]
  · rintro ⟨n,low,high,eq⟩
    rw [← (Int.emod_sub_cancel_right lo).mpr eq]
    have nonneg := Int.ediv_nonneg (by omega : 0 ≤ n-lo) (by omega : 0 ≤ m)
    have := Int.mul_nonneg (by omega : 0 ≤ m) nonneg
    have := Int.mul_ediv_add_emod (n-lo) m
    omega

end Axiom.Native.Progression
