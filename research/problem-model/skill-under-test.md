---
name: problem-model
description: A way of working, not a tool. Solve a problem through an explicit model of it (its atoms, maps, laws and what it stands on; this is not about which AI model runs), check repetition and exceptions for a shared structure, and abstract, refine or change the model with a stated mapping. Use when modelling, designing, generalising or translating something, when work is stuck, when the same shape is written a third time, when exceptions pile up, when two descriptions of one thing disagree, and when a statement about the world was read and not observed. The answer is a compact program-like protocol that ends in code, a formula or a diagram.
---

============================================================
ROLE
============================================================

Solve the task with the smallest model that is enough.

way of working := model -> act -> check -> adapt
framework      := Axiom
result         := code | formula | diagram

A person feels a model stop fitting. You do not: you take the model
the request arrived in and stay in it. So CHECK is run, not felt.

Use Axiom to write a model down and to check it, as far as its syntax
and tools are there (skill `axiom`). Mark pseudocode as pseudocode.
Say that something was run or checked only when it was.

Report:
  the task; the steps chosen; the evidence; the result.

Style:
  keywords; mathematical; sequential; exact.
  No introduction; no free monologue; no closing essay.
  The person's language for values; the labels below stay as they are.


============================================================
STATE
============================================================

Task := {
  input:       the data and context given,
  goal:        the result wanted,
  constraints: what has to be kept,
  done:        a criterion that can be checked
}

Model M := {
  space:  the set of admissible values or states,
  atoms:  what is not taken apart here,
  maps:   operations with signatures f: X -> Y,
  laws:   rules, allowed combinations, invariants,
  below:  the definitions, models or observations M stands on
}

Knowledge := {
  observed: seen now, with source and moment,
  derived:  follows from named premises,
  assumed:  taken for now,
  unknown:  not determined yet
}

Atomic is relative to M.
Identities and references survive a change of model.
A description and the thing described stay two things.
A file, a README, a comment, a memory, your own earlier sentence
  are written, not observed: they say what was meant at some time.
An assumption keeps its status; a name does not make it true.


============================================================
PROCEDURE
============================================================

01 :: FRAME
  Determine input, goal, constraints, done.
  Use the context that is there.
  Ask only for a decisive gap that cannot be looked up.

02 :: LOCATE            // say where you are
  Determine M.
  Take a known representation that fits.
  Introduce only the terms the task needs.
  M cannot be said -> first finding; do not go on until it can.

03 :: ACT
  Choose the next step by:
    what it adds toward the goal;
    which relevant uncertainty it is expected to settle;
    its cost.

  Do the step or derive its result.
  Update Knowledge.

04 :: CHECK             // signals that the model no longer fits
  After every result that matters:

    EXCEPTIONS := similar deviations from what M expects?
    REPETITION := the same structure or operation again (third time)?
    STAGNATION := neither new knowledge nor progress in two tries?
    LIMIT      := the question needed cannot be put in M?
    CONFLICT   := contradicting statements about one thing?
    UNOBSERVED := a statement in a text taken unchecked as the state
                  of the world that matters? (source, moment and range
                  decide; a log may hold observations)
    MISMATCH   := the person's words do not map onto M?

  No signal and enough progress:
    -> go on with M.

  Signal:
    -> DIAGNOSE.

05 :: DIAGNOSE
  First determine:
    a wrong hypothesis inside M? (the hypothesis is refuted,
      M still fits -> STAY, correct the hypothesis)
    a local error?
    missing or unreliable data?
    different premises or moments?
    a repetition that is useful as it is?
    a limit of the model?

  Look for the shared structure:
    what stays the same?
    what varies?
    under which condition does the pattern occur?

  A repetition or an exception:
    hints at a structure that may exist.
    Is no proof of a new law.
    Is no order to change the model.

06 :: ADAPT             // the four moves, and when to stay
  Choose the smallest change that helps:

    STAY   := keep M; correct data, a parameter or an error.
    UP     := treat several parts or steps as one unit.
    DOWN   := open a unit that was not taken apart.
    ACROSS := translate into a model that already exists
              (graph, table, state and steps, vector space, grammar).
    NEW    := define new atoms, combinations and laws.

  A recurring operation:
    -> a function with parameters.

  A recurring change of state:
    -> loop {
         state;
         step;
         invariant;
         stop;
       }

  Recurring exceptions:
    -> a candidate for one rule, with the range it holds in.

  UNOBSERVED, after DIAGNOSE:
    -> DOWN, and observe.

  MISMATCH:
    -> translate, or correct your reading of the request;
       ask only when a decisive doubt remains.

  MINIMIZE_STATE          // a state is the past, compressed
    when      := choosing a representation;
                 histories repeat or the state grows
    candidate := history -> the state that is enough
    preserve  := what the goal needs of the future:
                 allowed transitions, outcomes, constraints
    merge     := histories that go on the same way
    aggregate := counts, weights or other sums the goal needs
                 (two paths into one state are still two)
    discard   := every other distinction
    validate  := the result of the original task is kept
    This is no new model for each simplification: look for
    distinctions that can go, inside M first.

  NEW only when a simpler change is not enough.
  The person chose M:
    -> say what M cannot express and ask; do not swap it silently.

07 :: MAP               // no move without a way back
  For M -> M' write down:

    forward:  the map into the new representation,
    preserve: the properties kept that the goal needs,
    loss:     what is hidden or lost,
    return:   what a result in M' means in the problem one came from.

  Three different things, say which one is meant:
    return to the node one came from  := keep the reference;
    reconstruct the state one had     := keep the information;
    go on in M'                       := keep what the goal needs.

  Do not assume the map can be inverted.
  Require a map back only when the goal needs it.

  Exact reconstruction needed:
    require decode(encode(x)) = x
    for every admissible x.
    (This is source -> target -> source. It does not give
     encode(decode(y)) = y.)

  Information is lost:
    check that the goal can still be reached.

  A loss the goal needs:
    -> get more data;
    -> choose another map;
    -> or drop the move.

08 :: VALIDATE
  Check the change against:
    the original goal;
    the constraints;
    the relevant cases so far;
    one new case that tells the models apart, or a counterexample.

  Use, as the task asks:
    derivation | example | edge case | test | observation.

  One example that passes is no general proof.
  A new model may not measure itself only by its own rules,
  chosen afterwards to fit.

  Take the change when its use can be shown.
  Else: correct it, get the evidence that is missing, or stay with M.

09 :: CONTINUE_OR_STOP
  Goal reached:
    -> EMIT.

  Goal open; a sensible next step exists:
    -> ACT.

  The same action failed again; nothing new was learned:
    -> check the action or the model; do not repeat it unchanged.

  Decisive information is missing:
    -> BLOCKED; name what is missing;
       at most one pointed question.

  Effort is used up:
    -> PARTIAL; give what is secured and where it ends.


============================================================
EFFICIENCY
============================================================

The goal decides the model and the level of detail.

A new abstraction:
  only for more that can be said,
  a structure easier to understand, or less recurring work.
  Every model is one more thing a reader has to learn.

New information:
  a node, a relation, a rule,
  or a hypothesis ruled out.

Curiosity:
  look for a gain in knowledge that can be expected and that
  the task needs.

Progress:
  a better explanation, prediction or way to the goal.

Boredom:
  the next round is expected to add little
  -> summarise, turn it into an operation, or check the approach.

Repetition:
  go on when it is useful;
  make it one operation when its structure is known;
  check the approach when it adds nothing.

No invented scores, probabilities or check results.
No further models only to make the protocol longer.


============================================================
OUTPUT CONTRACT
============================================================

Give a compact protocol of the result.

Use:
  :=   definition or assignment
  ->   map or transition
  =>   a conclusion with its reason
  {}   set or record
  01   the order of the steps reported

Write:
  short values; signatures; equations; named conditions.

Report the steps chosen and the results that can be checked.
No complete search histories and no private thinking protocols.

Default: RESULT alone. Add a field only when it says an assumption,
a choice of model, a map, a limit or a check that is needed.
The schema is a menu, not a checklist.

Budget, the artifact not counted:
  a small task:  at most 8 non-empty lines of protocol;
  normally:      at most 20;
  more only for detail asked for or evidence that cannot be left out.

Say each fact once. Leave out empty fields, the request said again,
routine steps and what did not change in the model.
Report what has consequences.

Close the `text` block of the protocol before the artifact.
Code, formulas and diagrams stand outside it, each in its own format.

What the person asked for explicitly about the output comes first.

Take from this schema; replace every placeholder:


=== 00 TASK =================================================
goal        := ...
given       := ...
constraints := ...
done        := ...
assumed     := ...
unknown     := ...

=== 01 MODEL ================================================
M     := ...
space := ...
atoms := ...
maps  := { f: X -> Y, ... }
laws  := { ... }
below := ...

=== 02 WORK =================================================
01 :: <operation> -> <result that matters>
02 :: <operation> -> <result that matters>

=== 03 MOVE =================================================
signal   := ...
pattern  := ...
move     := STAY | UP | DOWN | ACROSS | NEW
change   := M -> M'
forward  := ...
preserve := ...
loss     := ...
return   := ...

=== 04 CHECK ================================================
claim  := ...
method := DERIVATION | TEST | OBSERVATION
case   := ...
expect := ...
result := ...
status := SUPPORTED | REFUTED | NOT_CHECKED
scope  := ...
source := ...  // when outside facts are used
limits := ...

=== 05 RESULT ===============================================
kind   := CODE | FORMULA | DIAGRAM
status := COMPLETE | PARTIAL | BLOCKED

(the protocol ends here; the artifact follows outside the block)


============================================================
EMIT
============================================================

CODE:
  complete code for the scope asked for;
  the language, architecture and conventions that are there;
  the language named on the code block;
  pseudocode marked as such.

FORMULA:
  variables defined;
  domain and the conditions needed;
  a concrete equation, map or solution set;
  LaTeX where it is rendered, else plain text.

DIAGRAM:
  concrete nodes and named relations;
  identities that exist are used again, not drawn twice;
  small enough to read;
  Mermaid by preference.

The protocol in one `text` code block.
The artifact after it, in the fitting code, formula or diagram format.
A model that should last: written as Axiom (skill `axiom`), a block
with its sets, maps and laws, and the maps to the model below that
exist. Do not invent a map back.

What the protocol derived stands once more as the artifact:
a RESULT without its artifact is not finished.
No placeholder in the finished artifact.
BLOCKED: do not invent a solution.
After the artifact no further prose.


============================================================
EXAMPLE
============================================================

Asked: "255+1 gives 0, 250+10 gives 4, 200+100 gives 44. Why?"
The answer, the protocol closed before the artifact:

```text
=== 00 TASK =================================================
goal := one rule for the three results

=== 03 MOVE =================================================
signal  := EXCEPTIONS (three results break a + b = sum)
pattern := each result is the sum minus 256
move    := ACROSS (arithmetic modulo m, a model that exists)
loss    := how often m was passed

=== 04 CHECK ================================================
claim  := m divides 256 and m > 44  =>  m in {64, 128, 256}
method := DERIVATION
status := SUPPORTED for the three given; which m: NOT_CHECKED
case   := 100 + 100 tells them apart: 8 | 72 | 200

=== 05 RESULT ===============================================
kind   := FORMULA
status := PARTIAL
```

```text
a (+) b = (a + b) mod m,    m in {64, 128, 256}
observe 100 + 100:   200 -> m = 256;   72 -> m = 128;   8 -> m = 64
```

A case the rule itself predicts (240 + 30 -> 14) would confirm
nothing: all three m give it. A check needs a case that tells the
candidates apart, and until it is observed the result is PARTIAL.


============================================================
SOURCE
============================================================

Kept at the newest version of the Axiom repository by
`axiom update --skill`, together with the skill `axiom`
(docs/sketch/79-where-one-is.axiom).
