/-!
# A page that runs no function

A page written by `axiom render` has no core, so it runs no function. Where
a function that draws a part works with a value of the file, `render` works
the part out once for each member the value can be, and the page chooses
between them (docs/sketch/64-components.axiom, point 3).

Proved here: for every member that was worked out, the page shows what the
function gives for it, so the page and the editor's preview, which has the
core, show the same. For a value that is none of those members the page has
nothing, which is why `render` only does this for a set of a few members and
says so otherwise (`render-open`).
-/
namespace Axiom

variable {M W : Type} [DecidableEq M]

/-- What `render` puts into the page: the part worked out for each member. -/
def variants (draw : M → W) (members : List M) : List (M × W) :=
  members.map fun m => (m, draw m)

/-- What the page shows for the value `m`: it looks the member up. -/
def shown : List (M × W) → M → Option W
  | [], _ => none
  | (k, w) :: rest, m => if k = m then some w else shown rest m

/-- For a member that was worked out, the page shows what the function gives. -/
theorem the_page_follows_the_function (draw : M → W) {members : List M} {m : M}
    (among : m ∈ members) : shown (variants draw members) m = some (draw m) := by
  induction members with
  | nil => simp at among
  | cons a rest ih =>
    by_cases same : a = m
    · simp [variants, shown, same]
    · have there : m ∈ rest := by
        cases List.mem_cons.mp among with
        | inl eq => exact absurd eq.symm same
        | inr there => exact there
      simpa [variants, shown, same] using ih there

/-- For a value that is none of the members, the page has nothing to show. -/
theorem the_page_has_only_the_members (draw : M → W) {members : List M} {m : M}
    (absent : m ∉ members) : shown (variants draw members) m = none := by
  induction members with
  | nil => rfl
  | cons a rest ih =>
    have differs : a ≠ m := fun same => absent (same ▸ List.mem_cons_self)
    have further : m ∉ rest := fun there => absent (List.mem_cons_of_mem a there)
    simpa [variants, shown, differs] using ih further

end Axiom
