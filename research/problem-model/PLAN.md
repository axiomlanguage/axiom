# Plan of the study, written before the main runs

Written on 2026-12-11 after two pilots and before any reply of the main runs
existed. The pilots' replies are not part of the analysis.

## Question

Does loading the skill `problem-model` (DotNaos/axiom `ea4e3e8`,
`skills/problem-model/SKILL.md`, copied to `skill-under-test.md`) change what
a language model answers, and at what price?

## What the pilots showed

- Pilot 1 (first block, 40 tasks, conditions base and skill, one reply each,
  effort low): Claude Sonnet 5.5, Opus 5.5 and Fable 5.2 answered 40 of 40
  correctly with and without the skill; Haiku 5.5 38 and 39 of 40.
- So a second, harder block of 31 tasks was written (`tasks-hard.mjs`).
  Pilot 2 (all 71 tasks, base only): Sonnet 5.5, Opus 5.5 and Fable 5.2
  71 of 71, Haiku 5.5 66, Haiku 4.5 57.
- No task was removed or changed because of a model's reply. All 71 tasks
  stay; the three strongest models agree with every answer in the files.
- Consequence: Claude Haiku 4.5 (no extended thinking) is added as a weaker
  model, and a second experiment with files and tools is added, because
  single questions leave the strong models no room to improve.

## Experiment 1: single questions

- 71 tasks in seven families (M, K, U, A, S, L, D; see `tasks.mjs`), each
  with one answer a program checks (`grade.mjs`).
- Four conditions (`conditions.mjs`): base (task only), care (one sentence
  of general advice), core (steps 04 to 06 of the skill, word for word),
  skill (the whole skill). The task and the answer format are identical.
- Models: claude-haiku-4-5, claude-haiku-5-5, claude-sonnet-5-5,
  claude-opus-5-5, claude-fable-5-2 (Anthropic API, no tools, no system
  prompt), gpt-6-luna, gpt-6.2-sol, gpt-6.2-astra (`codex exec`). Effort
  low everywhere; Haiku 4.5 has no effort setting.
- Two replies per model, task and condition: 8 x 71 x 4 x 2 = 4544 replies.

Outcome: a reply is correct if its FINAL line matches the task's answer.

Hypotheses, each for accuracy against base:

- H1 The skill raises accuracy on the families with something to notice
  (M, U, A, S, L).
- H2 The skill does not lower accuracy on the twins with nothing to notice
  (K, D).
- H3 The gain is larger for models with lower accuracy at base.
- H4 core reaches most of the gain of skill; care reaches less.

Analysis:

- Unit of resampling is the task. Per model and condition: accuracy as the
  mean over tasks of the mean over replies.
- Contrast with base: the mean over tasks of the difference per task;
  95 % interval by bootstrap over tasks (10,000 draws); p value by a
  sign-flip permutation test over tasks (10,000 draws, two-sided).
- Pooled over models: the difference per task averaged over the models,
  then the same two procedures. The three pooled contrasts (care, core,
  skill against base, families M, U, A, S, L) are the primary tests,
  Holm-corrected at 0.05. Everything else is reported as description.
- H3: Spearman correlation over models between accuracy at base and the
  gain of skill; with eight models this is description, not a test.
- Cost: input and output tokens per reply, and their price where a price
  list exists (Claude models).
- Kinds of error: trap (the familiar or the written answer), abstain
  (UNDETERMINED where a value exists), wrong, missing FINAL line.

## Experiment 2: files and a note

Planned before its data exist; its plan is in `PLAN-2.md`, written before
its main run.

## What will not be claimed

One skill text, one set of 71 tasks written by the same agent that ran the
study, two replies per cell, eight models of two vendors in two different
harnesses. Results are about this text and these tasks.

## Changes after this plan was written (before any analysis)

- 2026-12-11, about twenty minutes into the main run: the machine's Codex
  was found to give every GPT call the owner's standing instructions (a
  global AGENTS.md of 55 KB), a list of about 130 skills and hooks. The GPT
  part of the run was stopped; its 384 replies so far are kept apart in
  `data/main-machine-codex.jsonl` and are not part of the planned analysis.
  The GPT models were started again through `codex.mjs` with a private view
  in which these three are blank. The Claude replies were not touched.
- gpt-6-luna answers about four requests a minute on this account. It gets
  one reply per cell instead of two (`data/main-luna.jsonl`).
- 2026-12-11, later: the run of gpt-6-luna was stopped at 104 of 284
  replies. The account served it at about three requests a minute, the run
  would have taken well over the one-hour limit. The model is
  left out of the analysis; its replies stay in `data/main-luna.jsonl`.
  Experiment 1 is analysed with seven models.
