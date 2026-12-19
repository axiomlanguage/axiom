# Plan of experiment 3, written before its run

Written on 2026-12-11, while the main runs of experiments 1 and 2 were still
going; a first look at their partial data existed (the skill did not move
accuracy on the questions; gpt-6.2-sol answered from the note without
looking at base in the trial runs).

## Question

All runs so far use the lowest reasoning effort. Does a higher effort do
what the skill is meant to do, and does the skill still change anything at
a higher effort?

## Design

- Effort `high` instead of `low`; conditions base and skill only.
- Part a (`data/effort1.jsonl`): the 71 questions of experiment 1, one reply
  per cell, models claude-haiku-5-5, claude-sonnet-5-5, gpt-6.2-sol,
  gpt-6.2-astra: 4 x 71 x 2 = 568 replies.
- Part b (`data/effort2.jsonl`): the 20 project versions of experiment 2,
  two runs per cell, models claude-haiku-5-5, gpt-6.2-sol, gpt-6.2-astra:
  3 x 20 x 2 x 2 = 240 runs.
- claude-haiku-4-5 takes no effort setting and is left out.

## Reading

Description only, no test is primary: per model the accuracy at base and
with the skill at both efforts (part a: questions with something to notice;
part b: correct on stale versions and share of runs that looked), with the
sign-flip p value of skill against base at each effort. Output tokens at
base as the price of the higher effort.
