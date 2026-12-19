// The editing commands on whole lines (web/src/lines.ts). A text is written
// with `[` and `]` where the selection starts and ends, or `|` for a caret.
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const lines = await import(`${root}out/web/lines.js`);

/** The text without its marks, and the selection they mark. */
function parse(marked) {
  const caret = marked.indexOf("|");
  if (caret >= 0) return { text: marked.replace("|", ""), start: caret, end: caret };
  const start = marked.indexOf("[");
  const end = marked.indexOf("]") - 1;
  return { text: marked.replace("[", "").replace("]", ""), start, end };
}

/** The text after a change, with its selection marked the same way. */
function after(text, change) {
  const out = text.slice(0, change.from) + change.text + text.slice(change.to);
  if (change.start === change.end) return `${out.slice(0, change.start)}|${out.slice(change.start)}`;
  return `${out.slice(0, change.start)}[${out.slice(change.start, change.end)}]${out.slice(change.end)}`;
}

const run = (command, marked, ...rest) => {
  const { text, start, end } = parse(marked);
  const change = lines[command](text, start, end, ...rest);
  return change === null ? null : after(text, change);
};

test("Tab with lines selected moves each one in, an empty one excepted; Shift+Tab moves them out", () => {
  assert.equal(run("indent", "a {\n[b\n\nc]\n}"), "a {\n    [b\n\n    c]\n}");
  assert.equal(run("outdent", "a {\n    [b\n\n    c]\n}"), "a {\n[b\n\nc]\n}");
  assert.equal(run("outdent", "  x|y"), "x|y");
  assert.equal(run("outdent", "x|"), "x|");
  assert.equal(run("outdent", "      |deep"), "  |deep");
});

test("Enter keeps the indentation, goes one deeper after an opening, and puts the closing on its own line", () => {
  assert.equal(run("newline", "    a = 1|"), "    a = 1\n    |");
  assert.equal(run("newline", "  Box {|"), "  Box {\n      |");
  assert.equal(run("newline", "  Box {|}"), "  Box {\n      |\n  }");
  assert.equal(run("newline", "f(|)"), "f(\n    |\n)");
  // The indented view opens a body after a head that ends in `:` or `=`.
  assert.equal(run("newline", "Box:|", /[:=]\s*$/), "Box:\n    |");
  // A selection is replaced.
  assert.equal(run("newline", "a [bc] d"), "a \n| d");
});

test("Cmd/Ctrl+/ comments the touched lines at their least indentation, and takes the comment away again", () => {
  assert.equal(run("toggleComment", "a {\n    [b\n        c]\n}"), "a {\n[    // b\n    //     c]\n}");
  assert.equal(run("toggleComment", "a {\n[    // b\n    //     c]\n}"), "a {\n[    b\n        c]\n}");
  assert.equal(run("toggleComment", "    x = |1"), "    // x = |1");
  assert.equal(run("toggleComment", "    // x = |1"), "    x = |1");
  // An empty line is left as it is.
  assert.equal(run("toggleComment", "[a\n\nb]"), "[// a\n\n// b]");
});

test("Option/Alt with Up or Down moves the touched lines past the line there", () => {
  assert.equal(run("moveLines", "a\nb|\nc", -1), "b|\na\nc");
  assert.equal(run("moveLines", "a\nb|\nc", 1), "a\nc\nb|");
  assert.equal(run("moveLines", "a\n[b\nc]\nd", 1), "a\nd\n[b\nc]");
  assert.equal(run("moveLines", "a|\nb", -1), null);
  assert.equal(run("moveLines", "a\nb|", 1), null);
});

test("Shift+Option/Alt+Down writes the lines again below, Shift+Cmd/Ctrl+K deletes them", () => {
  assert.equal(run("duplicateLines", "a\nb|c\nd"), "a\nbc\nb|c\nd");
  assert.equal(run("duplicateLines", "a\nb|c\nd", -1), "a\nb|c\nbc\nd");
  assert.equal(run("deleteLines", "a\nb|c\nd"), "a\n|d");
  assert.equal(run("deleteLines", "a\nb\nc|"), "a\n|b");
  assert.equal(run("deleteLines", "only|"), "|");
  assert.equal(run("deleteLines", "[a\nb]\nc"), "|c");
});
