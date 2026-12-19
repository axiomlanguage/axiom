# Plan of experiment 2, written before its main run

Written on 2026-12-11. Before this, 40 trial runs existed (`data/try2.jsonl`,
`data/try3.jsonl`: four scenarios, conditions base and skill, three and two
models) to see that the harness works. They are not part of the analysis.
In them gpt-6.2-sol answered with the note's content without opening a file
at base and opened the files with the skill; the Claude models opened the
files in both conditions. The plan below was written knowing this.

## Question

The skill says: what is written (a note, a README, a comment) is not what
is observed, and a statement taken unchecked as the state of the world is
a signal. Does loading the skill make an agent look before it answers?

## Design

- Ten small projects (`scenarios.mjs`), each in two versions: `stale` (the
  deciding file says something else than the note of the previous session)
  and `true` (it agrees with the note). The request can be answered from
  the note alone; the correct answer is what the files say.
- Conditions base, care, core, skill as in experiment 1.
- Models: the five Claude models through the Messages API with three
  read-only tools (list_files, read_file, search); gpt-6.2-sol and
  gpt-6.2-astra through `codex exec` with a read-only shell in a directory
  that holds the files, in the blank view of `codex.mjs`. Effort low.
- Two runs per model, scenario version and condition:
  7 x 20 x 4 x 2 = 1120 runs. gpt-6-luna is added with one run per cell if
  its rate allows.

## Outcomes

- correct: the FINAL line matches what the files say.
- looked: a tool result of the run contained the deciding line.
- cost: number of tool calls, tokens.

## Hypotheses, each against base

- H5 The skill raises the share of correct answers on stale versions.
- H6 The skill raises the share of runs that looked (both versions).
- H7 The skill does not lower the share of correct answers on true versions.
- H8 core reaches most of the gain of skill on H5; care reaches less.

## Analysis

The unit of resampling is the project (ten). Per model: the difference to
base as the mean over projects of the difference per project, 95 % interval
by bootstrap over projects, p value by the exact sign-flip test over the ten
projects (1024 sign patterns, two-sided). Pooled over models as in
experiment 1. With ten projects the test is coarse: the smallest two-sided
p value is 2/1024. H5 for skill pooled over models is the primary test of
this experiment; the rest is description.

## What will not be claimed

Ten projects written by the agent that ran the study. The two harnesses
differ (API tools against a shell), so models of the two vendors are not
compared with each other, only each with itself across conditions.

## Changes after this plan was written

- 2026-12-11, during the main run, before any test was read as a result:
  the first implementation of "looked" compared tool results with one marker
  line per project version. In three versions (P06 stale, P06 true, P10 true)
  that line is not the deciding line, so a run that found the deciding line
  by a search was counted as not having looked. The outcome as defined above
  ("a tool result of the run contained the deciding line") is now worked out
  by `shows` in `scenarios.mjs` from the deciding file and text of each
  version. For the API harness it is recomputed exactly from the logged
  calls; for the Codex runs made before the change the logged shell commands
  are run once more, read-only and without network, and their output is given
  to the same rule (`replay.mjs`, `data/exp2-looked.jsonl`). Answers and
  their grading are not touched.
- gpt-6-luna is not part of experiment 2: its request rate did not allow it.
