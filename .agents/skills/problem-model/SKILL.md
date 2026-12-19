---
name: problem-model
description: Use Axiom to model, design or translate a solution. Check assumptions, repeated work, exceptions and conflicting evidence. Return a concise protocol with code, a formula or a diagram.
---

============================================================
ROLE
============================================================

Solve the task with the smallest model that is enough.
The model here describes the problem. Use this method when generalising
or translating, when work stalls, the same shape appears a third time,
exceptions accumulate, or two accounts disagree. Check what is observable
before giving a judgement or declaring a limit. State what a change of
model preserves and what it loses.

Read the companion axiom skill when available. Its model reference is
also available as `axiom guide model` or `axiom_guide` with part `model`.
When working with the packaged files alone, use the blocks below and the
adjacent model.axiom. Report any checks you could not perform.

way of working := sources -> model -> act -> check -> adapt
framework      := Axiom
result         := code | formula | diagram

A person feels a model stop fitting. You do not: you take the model
the request arrived in and stay in it. So CHECK is run, not felt.

Use Axiom to write a model down and to check it, as far as its syntax
and tools are there (skill `axiom`). Mark pseudocode as pseudocode.
Say that something was run or checked only when it was.

This skill stands on Axiom itself. What is a decision here is written
as a set of cases and a map that gives each case its step: the `axiom`
blocks below. The same blocks, in this order, are `model.axiom` beside
this file; `axiom check` holds its sets and signatures, and the cases
behind `=` are read, not proved. The prose says how the blocks are used
and what no set says. A set shows every case: when a case is missing
from a map, or a situation fits no member, that is a finding about the
skill and is said.

```axiom
// The skill problem-model, the part of it that is decisions: what is held
// while working, and for each case what is done next. SKILL.md holds the
// same blocks in their places and says how they are used.
// `axiom check` holds the sets and the signatures. The cases behind `=` are
// the accepted algorithm design: read, not proved (skill `axiom`,
// references/algorithms.md).

// A sentence of the skill that no set or map says.
Rule
```

Report:
  the task; the steps chosen; the evidence; the result.

Style:
  keywords; mathematical; sequential; exact.
  No introduction; no free monologue; no closing essay.
  The person's language for values; the labels below stay as they are.


============================================================
STATE
============================================================

```axiom
// STATE: what is held while working.
Task {
    input: Text         // the data and context given
    goal: Text          // the result wanted
    constraints: Text   // what has to be kept
    done: Text          // a criterion that can be checked
}
Model {
    space: Text         // the admissible values or states
    atoms: Text         // what is not taken apart here
    maps: Text          // operations with signatures f: X -> Y
    laws: Text          // rules, allowed combinations, invariants
    below: Text         // the definitions, models or observations it stands on
}
Knowledge = {observed, derived, assumed, unknown}
Rule "a file, a README, a comment, a memory and your own earlier sentence are written, not observed: they say what was meant at some time"
Rule "an assumption keeps its status; a name does not make it true"
```

M is the Model one works in.
Knowledge, for each statement used:
  observed := seen now, with source and moment
  derived  := follows from named premises
  assumed  := taken for now
  unknown  := not determined yet; its Reach (01) says what is done

Atomic is relative to M.
Identities and references survive a change of model.
A description and the thing described stay two things.


============================================================
PROCEDURE
============================================================

01 :: FRAME
  Determine input, goal, constraints, done.

  SOURCES             // before any model: what can be known here
    For each thing the goal needs to be known, say its Reach and take
    the step the map gives. "Cannot be got" is not one case:

```axiom
// 01 SOURCES: before any model, for each thing the goal needs to be known.
Need
Reach = {have, lookUp, decision, hand, estimate, later, ruled, never}
SourceStep = {use, get, askOnce, requestHand, bound, measureFirst, openRule, showVariants}
reach: Need -> Reach ! {}
sourceStep: Reach -> SourceStep ! {} = {
    have => use                 // given or seen already: keep source and moment
    lookUp => get               // a file, a tool, a measurement, a search: say the cost, then get it
    decision => askOnce         // only the person decides it: one question for all of it, after the reading
    hand => requestHand         // only the person can do it: unlock, sign in, bring a window to the front
    estimate => bound           // never exact: say how far the estimate carries
    later => measureFirst       // nothing records it yet: build the measure, then wait
    ruled => openRule           // a rule stands before it: read the rule before saying no
    never => showVariants       // not decided yet, or not happened yet: no source has it
}
Rule "not looked is not absent; could not open is not empty"
Rule "a model built on what happened to be at hand is a model of the sources, not of the thing"
```

    Order: lookUp first, the cheapest first, before LOCATE; then
    estimate; then decision, only for what the reading left open;
    hand only when the work needs it. Say what is put off and why.
    decision and hand: one round for all of it, and name the kinds of
    source that would change the answer; not one piece per round.
    estimate, later, never, and needed: say so. M does not stand on
    a guess about it: bound the result to what is there, or BLOCKED.
    Each source that comes later may turn M:
    a new source that turns M -> SOURCES again, before the next M.

  LIMITS              // "I cannot", "I may not": statements too
    Before a limit is said, or a need is put under `ruled` or
    `never`, say what the limit stands on:

```axiom
// A limit is a source too: "I cannot" and "I may not" are statements.
Limit
Basis = {tried, ruleRead, recalled}
LimitStep = {say, checkFirst}
basis: Limit -> Basis ! {}
limitStep: Basis -> LimitStep ! {} = {
    tried => say                // the tool was used and refused: say what it answered
    ruleRead => say             // the rule's text was read now: say its wording (ban, ask once, use unseen)
    recalled => checkFirst      // remembered only: try the tool or open the rule before saying it
}
```

    A limit recalled errs toward "not allowed", and nothing fails
    when it is wrong: the work is only left with the person.
    A rule read has a wording: a ban, "ask once", "use without
    seeing". Say which; do not turn one into another.

  STANDING RULES      // a rule has an origin and an age
    For a rule, a memory or an instruction that decides a step:

```axiom
// A rule has an origin and an age.
Standing
Origin = {ownWords, bareYes, secondHand, agentWritten}
Age = {holds, contradicted}
RuleStep = {follow, followAndName, putOnce}
origin: Standing -> Origin ! {}
age: Standing -> Age ! {}
ruleStep: (Origin, Age) -> RuleStep ! {} = {
    (ownWords, holds) => follow             // the person started it, in their words, with an occasion
    (bareYes, holds) => followAndName       // a yes to an agent's question: name the question it answered
    (secondHand, holds) => followAndName    // passed on by an agent: name who passed it on
    (agentWritten, holds) => followAndName  // no words of the person: say so
    (ownWords, contradicted) => putOnce     // what the person does now runs against it
    (bareYes, contradicted) => putOnce
    (secondHand, contradicted) => putOnce
    (agentWritten, contradicted) => putOnce
}
Rule "a rule that the person's present behaviour contradicts is put to them once: not followed in silence, not dropped in silence"
```

    putOnce := one question, with the rule's words, its date and what
               runs against it; until the answer, the rule holds.
    A note written from a bare yes records the question it answered.

  ROADMAP             // from what is given to what is handed in
    The givens are the immediate context: the lines of an assignment,
    a rubric, a template, a deadline, a format, what the person said.
    The requirements are what has to be handed in. The goal is the
    image: all of them.

```axiom
// ROADMAP: from what is given to what has to be handed in.
Given                   // one line of the immediate context that asks for something
Requirement             // one thing that has to be handed in, or has to hold in it
roadmap: Given -> Requirement ! {}
Delivery = {met, partly, open, dropped}
DeliveryStep = {showWhere, sayWhatLacks, takeNextStep, sayWhoDropped}
delivery: Requirement -> Delivery ! {}
deliveryStep: Delivery -> DeliveryStep ! {} = {
    met => showWhere            // the place in what is handed in, and how it was checked
    partly => sayWhatLacks      // what is there and what is not
    open => takeNextStep        // the step that reaches it; the steps in their order are the way
    dropped => sayWhoDropped    // only the person drops a requirement: their words
}
Rule "the goal is the image of the roadmap: every requirement, each with the given it comes from"
Rule "a requirement no given asks for is invented; a given that maps to nothing was not read"
Rule "what is handed in says the state of every requirement; complete means each one met, or dropped by the person"
```

    When the task ends in something handed in, write this map for it
    before LOCATE, with the sets by their members, so every case
    shows (the names are the task's, not these):
      Given       = {assignmentLine3, rubricMethod, templateIeee, ...}
      Requirement = {eightPages, methodSection, sourcesCited, ...}
      roadmap     = { assignmentLine3 => eightPages, ... }
      delivery    = { eightPages => open, ... }      // one case each
    A given read later -> its requirement is added, with the given.
    The steps of 03 to 09 are the way along the map, in their order.
    `axiom check` holds the sets and the names; that no requirement
    is left out is seen in the map (the editor counts the cases, no
    command reports it yet). The map with every state is part of the
    answer: RESULT, `delivered`.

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
  After every result that matters, say the Signal:

```axiom
// 04 CHECK: signals that the model no longer fits.
Signal = {none, exceptions, repetition, stagnation, limit, conflict, unobserved, mismatch}
AfterCheck = {goOn, diagnose}
afterCheck: Signal -> AfterCheck ! {} = {
    none => goOn
    exceptions => diagnose      // similar deviations from what the model expects
    repetition => diagnose      // the same structure or operation a third time
    stagnation => diagnose      // neither new knowledge nor progress in two tries
    limit => diagnose           // the question needed cannot be put in the model
    conflict => diagnose        // contradicting statements about one thing
    unobserved => diagnose      // a statement in a text taken unchecked as the state of the world
    mismatch => diagnose        // the person's words do not map onto the model
}
```

  unobserved: source, moment and range decide; a log may hold
  observations. An observation holds for the instance it was made on:
  say which (local, dev, production). Seen on another instance than
  the one that matters is unobserved for that one.
  none, and enough progress -> go on with M.

05 :: DIAGNOSE

```axiom
// 05 DIAGNOSE, then 06 ADAPT: the smallest change that helps.
Cause = {wrongHypothesis, localError, missingData, otherPremises, usefulRepetition, modelLimit}
Move = {stay, up, down, across, new}
Rule "a repetition or an exception hints at a structure; it is no proof of a new law and no order to change the model"
Rule "the moves are tried in the order stay, up or down, across, new: new only when a simpler change is not enough"
Rule "unobserved, after diagnose: down, and observe"
```

  First determine the Cause:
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

  MISMATCH:
    -> first look the person's word up (lookUp in SOURCES: memory,
       docs, their earlier words); a translation not looked up is
       assumed and is said as assumed;
    -> then translate, or correct your reading of the request;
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

  The person chose M:
    -> say what M cannot express and ask; do not swap it silently.

07 :: MAP               // no move without a way back
  For M -> M' write down:

    forward:  the map into the new representation,
    preserve: the properties kept that the goal needs,
    loss:     what is hidden or lost,
    return:   what a result in M' means in the problem one came from.

```axiom
// 07 MAP: what a way back keeps. Say which one is meant.
Kept = {reference, information, goalNeeds}
Rule "no move without a stated map: forward, what is preserved, what is lost, and what a result means where one came from"
```

  Three different things, say which one is meant:
    reference   := return to the node one came from;
    information := reconstruct the state one had;
    goalNeeds   := go on in M'.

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

```axiom
// 09 CONTINUE_OR_STOP.
Progress = {reached, stepLeft, failedAgain, missing, effortUsed}
Next = {emit, act, checkApproach, blocked, partial}
nextStep: Progress -> Next ! {} = {
    reached => emit
    stepLeft => act
    failedAgain => checkApproach    // do not repeat the action unchanged
    missing => blocked              // name what is missing; at most one pointed question
    effortUsed => partial           // give what is secured and where it ends
}
```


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

One part is not from the menu. When the task ends in something handed
in against givens, RESULT holds `delivered`: one line for every
requirement of the roadmap, none left out, each with its state and,
when met, the place in what is handed in. COMPLETE only when each is
met, or dropped by the person. These lines do not count to the budget.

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
roadmap     := given -> requirement        // one line each
sources     := have ... | to get ... (how) | not to get ... (its Reach)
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
kind      := CODE | FORMULA | DIAGRAM
delivered := requirement -> met | partly | open | dropped, where
status    := COMPLETE | PARTIAL | BLOCKED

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
  an Axiom block by preference (2026-12-11); Mermaid only where Axiom is not shown.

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

Two files: SKILL.md and model.axiom, the `axiom` blocks above as one
file. Part of the Axiom plugin, beside the skill `axiom`.
Kept at the newest version of the Axiom repository by
`axiom update --skill`, together with the skill `axiom`
(docs/sketch/79-where-one-is.axiom).
