// The four conditions. The task text and the answer format are the same
// in all of them; only the guidance in front of the task differs.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { SUFFIX } from './tasks.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
// The skill as it stood at DotNaos/axiom ea4e3e8 (skills/problem-model/SKILL.md).
export const SKILL = readFileSync(path.join(here, 'skill-under-test.md'), 'utf8');

// CORE: steps 04 CHECK, 05 DIAGNOSE and 06 ADAPT of the skill, word for word.
const from = SKILL.indexOf('04 :: CHECK');
const to = SKILL.indexOf('07 :: MAP');
if (from < 0 || to < from) throw new Error('skill-under-test.md: steps 04 to 06 not found');
export const CORE = SKILL.slice(from, to).trimEnd();

export const CARE = 'Work carefully. Think step by step, read the exact wording of the task, check your assumptions against it, and verify your answer before you give it.';

const guidance = { base: null, care: CARE, core: CORE, skill: SKILL };
export const conditions = Object.keys(guidance);

export function prompt(cond, task) {
  if (!(cond in guidance)) throw new Error('unknown condition ' + cond);
  const g = guidance[cond];
  const head = g === null ? '' : `The following guidance is loaded. Apply it to the task below.\n\n<guidance>\n${g}\n</guidance>\n\n`;
  return `${head}Task:\n${task.text}\n\n${SUFFIX}`;
}
