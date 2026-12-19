/**
 * The state of the file in the bar is a word or two: "Saved", "Read only",
 * "Not saved". The whole sentence is its tooltip and is said to a screen
 * reader. Tested in test/status.test.mjs.
 */

/** The longest text the bar shows as it is. */
const SHORT = 24;

/**
 * The words the bar shows for a status: the text itself when it is short,
 * else what it says before its first colon, semicolon or full stop that is
 * followed by a space, when that is short, else `fallback`.
 */
export function shortStatus(text: string, fallback: string): string {
  const plain = text.trim().replace(/[.;:]$/, "");
  if (plain.length <= SHORT) return plain;
  // A colon, semicolon or full stop ends the lead only before a space: `axiom:/css.axiom` is one word.
  const lead = /^(.+?)[:;.](?=\s)/.exec(plain)?.[1].trim() ?? "";
  return lead && lead.length <= SHORT ? lead : fallback;
}
