/-!
# The bound of working out

`axiom render`, the preview and the hover work a value out inside a bound of
steps and depth, and say so when a value is not reached inside it
(crates/axiom-core/src/evaluate.rs, docs/sketch/43-show.axiom, point 4).

Proved here, for a model of that evaluator: a value reached inside a bound
is the value under every larger bound. The bound decides whether a value is
shown and never which one. So raising the bound can only add values, and two
runs with different bounds never show two different values.

The model: numbers, the input, a sum, a comparison, a choice and the call of
a function of the file, which may call itself. Each step into a term costs
one of the bound, so the bound is one of depth; the core counts steps as well.
-/
namespace Axiom

/-- What a body is made of, as far as the bound goes. -/
inductive Term where
  /-- A number that is written. -/
  | number (n : Int)
  /-- The input of the function. -/
  | given
  /-- `a + b`. -/
  | sum (a b : Term)
  /-- `a < b`: 1 when it holds, 0 when not. -/
  | less (a b : Term)
  /-- `if c { yes } else { no }`. -/
  | choose (c yes no : Term)
  /-- The function at place `f` of the file, called with `a`. -/
  | call (f : Nat) (a : Term)

/-- The bodies of the functions of a file, by their place. -/
abbrev Functions := Nat → Term

/-- What `t` is worked out to for the input `x` inside the bound, or nothing. -/
def work (fs : Functions) : Nat → Int → Term → Option Int
  | 0, _, _ => none
  | _ + 1, _, .number n => some n
  | _ + 1, x, .given => some x
  | k + 1, x, .sum a b =>
    match work fs k x a, work fs k x b with
    | some m, some n => some (m + n)
    | _, _ => none
  | k + 1, x, .less a b =>
    match work fs k x a, work fs k x b with
    | some m, some n => some (if m < n then 1 else 0)
    | _, _ => none
  | k + 1, x, .choose c yes no =>
    match work fs k x c with
    | some v => if v = 0 then work fs k x no else work fs k x yes
    | none => none
  | k + 1, x, .call f a =>
    match work fs k x a with
    | some v => work fs k v (fs f)
    | none => none

/-- One more step of bound keeps a value that was reached. -/
theorem work_one_more (fs : Functions) {k : Nat} {x : Int} {t : Term} {v : Int}
    (reached : work fs k x t = some v) : work fs (k + 1) x t = some v := by
  induction k generalizing x t v with
  | zero => simp [work] at reached
  | succ k ih =>
    cases t with
    | number n => simpa [work] using reached
    | given => simpa [work] using reached
    | sum a b =>
      simp only [work] at reached ⊢
      split at reached
      · next m n ha hb => simpa [ih ha, ih hb] using reached
      · simp at reached
    | less a b =>
      simp only [work] at reached ⊢
      split at reached
      · next m n ha hb => simpa [ih ha, ih hb] using reached
      · simp at reached
    | choose c yes no =>
      simp only [work] at reached ⊢
      split at reached
      · next w hc =>
        rw [ih hc]
        by_cases zero : w = 0
        · simp only [zero, if_true] at reached ⊢
          exact ih reached
        · simp only [zero, if_false] at reached ⊢
          exact ih reached
      · simp at reached
    | call f a =>
      simp only [work] at reached ⊢
      split at reached
      · next w ha =>
        rw [ih ha]
        exact ih reached
      · simp at reached

/-- A value reached inside a bound is the value under every larger bound. -/
theorem work_under_a_larger_bound (fs : Functions) {k m : Nat} {x : Int} {t : Term} {v : Int}
    (larger : k ≤ m) (reached : work fs k x t = some v) : work fs m x t = some v := by
  induction larger with
  | refl => exact reached
  | step _ ih => exact work_one_more fs ih

/-- Two bounds that both reach a value reach the same one. -/
theorem work_shows_one_value (fs : Functions) {k m : Nat} {x : Int} {t : Term} {v w : Int}
    (first : work fs k x t = some v) (second : work fs m x t = some w) : v = w := by
  have a := work_under_a_larger_bound fs (Nat.le_max_left k m) first
  have b := work_under_a_larger_bound fs (Nat.le_max_right k m) second
  rw [a] at b
  exact Option.some.inj b

end Axiom
