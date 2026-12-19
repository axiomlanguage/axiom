/-!
# One of the parts is chosen

A group holds the name that is chosen (`RadioGroup { selected = plan }`,
`Tabs { selected = view }`); a part of it is on when it is named so, and
pressing a part sets the value to its name (docs/sketch/62-events.axiom,
point 7; docs/sketch/64-components.axiom, point 5).

Proved here: the part that was pressed is on and every part with another
name is off; with parts that have different names and a value that names one
of them, exactly one is on; with a value that names none, none is.
-/
namespace Axiom

variable {N : Type} [DecidableEq N]

/-- A part named `name` is on when the group's value is its name. -/
def on (chosen name : N) : Bool := decide (name = chosen)

/-- Pressing the part named `name` sets the value of the group to its name. -/
def press (_chosen name : N) : N := name

/-- How many of the parts are on. -/
def lit (chosen : N) (names : List N) : Nat := (names.filter (on chosen)).length

theorem pressed_is_on (chosen name : N) : on (press chosen name) name = true := by
  simp [on, press]

theorem another_is_off {chosen name other : N} (differs : other ≠ name) :
    on (press chosen name) other = false := by
  simp [on, press, differs]

theorem lit_after_another {chosen a : N} {rest : List N} (differs : a ≠ chosen) :
    lit chosen (a :: rest) = lit chosen rest := by
  simp [lit, on, differs]

theorem lit_after_the_chosen {chosen : N} {rest : List N} :
    lit chosen (chosen :: rest) = lit chosen rest + 1 := by
  simp [lit, on]

/-- A value that names none of the parts leaves all of them off. -/
theorem none_is_on {chosen : N} {names : List N} (absent : chosen ∉ names) :
    lit chosen names = 0 := by
  induction names with
  | nil => rfl
  | cons a rest ih =>
    have differs : a ≠ chosen := fun same => absent (same ▸ List.mem_cons_self)
    have further : chosen ∉ rest := fun there => absent (List.mem_cons_of_mem a there)
    rw [lit_after_another differs]
    exact ih further

/-- Parts with different names, and a value that names one of them: exactly one is on. -/
theorem exactly_one_is_on {chosen : N} {names : List N} (different : names.Nodup)
    (among : chosen ∈ names) : lit chosen names = 1 := by
  induction names with
  | nil => simp at among
  | cons a rest ih =>
    have ⟨fresh, others⟩ := List.nodup_cons.mp different
    cases List.mem_cons.mp among with
    | inl same =>
      subst same
      rw [lit_after_the_chosen, none_is_on fresh]
    | inr there =>
      have differs : a ≠ chosen := fun same => fresh (same ▸ there)
      rw [lit_after_another differs]
      exact ih others there

/-- After a press, with parts of different names, exactly one part is on: the one that was pressed. -/
theorem a_press_leaves_one_on {chosen name : N} {names : List N} (different : names.Nodup)
    (among : name ∈ names) : lit (press chosen name) names = 1 :=
  exactly_one_is_on different among

end Axiom
