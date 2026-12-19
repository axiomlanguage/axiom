// Find, replace and go to a line (web/src/find.ts).
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { matchesOf, nextMatch, matchAt, replaceAll, lineOffset } = await import(`${root}out/web/find.js`);

test("a query is found wherever it stands, case ignored unless asked, never overlapping", () => {
  assert.deepEqual(matchesOf("Box box BOX", "box"), [[0, 3], [4, 7], [8, 11]]);
  assert.deepEqual(matchesOf("Box box BOX", "box", true), [[4, 7]]);
  assert.deepEqual(matchesOf("aaaa", "aa"), [[0, 2], [2, 4]]);
  assert.deepEqual(matchesOf("abc", ""), []);
});

test("the next match follows the selection and goes round at the ends", () => {
  const m = [[0, 3], [4, 7], [8, 11]];
  assert.equal(nextMatch(m, 1, 1, 1), 1);
  assert.equal(nextMatch(m, 4, 4, 1), 1, "a caret at a match finds that match");
  assert.equal(nextMatch(m, 4, 7, 1), 2, "the match selected goes on to the next");
  assert.equal(nextMatch(m, 8, 11, 1), 0, "past the last, the first");
  assert.equal(nextMatch(m, 4, 7, -1), 0);
  assert.equal(nextMatch(m, 0, 3, -1), 2, "before the first, the last");
  assert.equal(nextMatch([], 0, 0, 1), -1);
  assert.equal(matchAt(m, 4, 7), 2);
  assert.equal(matchAt(m, 5, 7), 0);
});

test("replace all writes the text once with every match replaced", () => {
  assert.equal(replaceAll("a-b-c", matchesOf("a-b-c", "-"), " + "), "a + b + c");
});

test("go to line takes a line, or a line and a column, and stays inside the text", () => {
  const text = "one\ntwo\nthree";
  assert.equal(lineOffset(text, "2"), 4);
  assert.equal(lineOffset(text, "3:3"), 10);
  assert.equal(lineOffset(text, "2:99"), 7, "a column past the end is the end of the line");
  assert.equal(lineOffset(text, "99"), 8, "a line past the end is the last");
  assert.equal(lineOffset(text, "0"), 0);
  assert.equal(lineOffset(text, "x"), null);
});
