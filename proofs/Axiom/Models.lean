/-!
# A model carried by another

docs/sketch/76-models.axiom, points 4 and 6. A model is a block of sets,
maps and laws. One model stands on another when its values are written in
the other and read back, and when a step of the lower model, read back, is
the step of the upper one.

What is proved, of the model below:
- carrying goes on: Program on Memory and Memory on Bits is Program on Bits;
- a map that is carried by a map that is carried is carried all the way;
- a run of carried steps is carried: read at its end, it is the run above.

What the model leaves out: sets are types of Lean and maps are total. A
`decode` that reads only some of what can be written below is not in it,
nor is a map of more than one input, an effect, or two writers. That a
state between two steps of a run reads as neither end above is not a
theorem here: it is what the third theorem does not say. The Rust core
derives no hierarchy yet; nothing here is about it.
-/

namespace Axiom

/-- How the values of an upper model stand in a lower one: `encode` writes a
value below, `decode` reads what is written, and a value written and read is
that value. -/
structure Carried (Upper Lower : Type) where
  encode : Upper → Lower
  decode : Lower → Upper
  back : ∀ value, decode (encode value) = value

/-- Carrying goes on: what stands on a model stands on what carries that
model. So the models are ordered by it and not by where they are written. -/
def Carried.onto {Upper Middle Lower : Type} (first : Carried Upper Middle)
    (second : Carried Middle Lower) : Carried Upper Lower where
  encode := fun value => second.encode (first.encode value)
  decode := fun written => first.decode (second.decode written)
  back := fun value =>
    (congrArg first.decode (second.back (first.encode value))).trans (first.back value)

/-- A map below carries a map above: what it gives, read, is what the map
above gives for what was read. -/
def Carries {Upper Lower : Type} (way : Carried Upper Lower) (above : Upper → Upper)
    (below : Lower → Lower) : Prop :=
  ∀ written, way.decode (below written) = above (way.decode written)

/-- Every value above is read from something written below. -/
theorem every_value_is_written {Upper Lower : Type} (way : Carried Upper Lower)
    (value : Upper) : ∃ written, way.decode written = value :=
  ⟨way.encode value, way.back value⟩

/-- A map carried by a map that is carried is carried all the way down. -/
theorem a_map_is_carried_all_the_way {Upper Middle Lower : Type}
    (first : Carried Upper Middle) (second : Carried Middle Lower)
    (above : Upper → Upper) (middle : Middle → Middle) (below : Lower → Lower)
    (upper : Carries first above middle) (lower : Carries second middle below) :
    Carries (first.onto second) above below :=
  fun written =>
    (congrArg first.decode (lower written)).trans (upper (second.decode written))

/-- One step after another, from a state. -/
def run {State : Type} : List (State → State) → State → State
  | [], state => state
  | step :: rest, state => run rest (step state)

/-- A run of carried steps is carried: read at its end, it is the run of the
steps above from what was read at its start. -/
theorem a_run_is_carried {Upper Lower : Type} (way : Carried Upper Lower)
    (steps : List ((Upper → Upper) × (Lower → Lower)))
    (each : ∀ pair, pair ∈ steps → Carries way pair.1 pair.2) (written : Lower) :
    way.decode (run (steps.map (·.2)) written)
      = run (steps.map (·.1)) (way.decode written) := by
  induction steps generalizing written with
  | nil => rfl
  | cons pair rest rest_is_carried =>
    show way.decode (run (rest.map (·.2)) (pair.2 written))
      = run (rest.map (·.1)) (pair.1 (way.decode written))
    rw [rest_is_carried (fun other among => each other (List.Mem.tail _ among)),
      each pair (List.Mem.head _) written]

end Axiom
