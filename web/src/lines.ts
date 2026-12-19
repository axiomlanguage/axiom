/**
 * The editing commands on whole lines (2026-12-10): indent and outdent, a new line at the
 * indentation it belongs to, toggle a comment, and move, duplicate and
 * delete lines. Each takes the text and the selection and says what to
 * write where and what to select after; the page writes it through the
 * browser's editing (web/src/app.ts), so undo takes it back like typing.
 * Tested in test/lines.test.mjs.
 */

/** One level of indentation. */
export const INDENT = "    ";

/** What a command writes: the text in [from, to) becomes `text`, then [start, end) is selected. */
export type Change = { from: number; to: number; text: string; start: number; end: number };

/** The whole lines the selection [start, end) touches: from the start of the first to the end of the last (without its line break). */
export function linesOf(text: string, start: number, end: number): { from: number; to: number } {
  const from = text.lastIndexOf("\n", start - 1) + 1;
  // A selection that ends at the start of a line does not take that line.
  const last = end > start && text[end - 1] === "\n" ? end - 1 : end;
  const next = text.indexOf("\n", last);
  return { from, to: next < 0 ? text.length : next };
}

const leading = (line: string) => /^[ \t]*/.exec(line)![0];

/** Moves each touched line one level in, an empty line excepted; the selection moves with its text. */
export function indent(text: string, start: number, end: number): Change {
  const { from, to } = linesOf(text, start, end);
  const lines = text.slice(from, to).split("\n");
  const added = lines.map(line => (line.trim() ? INDENT.length : 0));
  const shift = (at: number) => {
    let offset = from, gone = 0;
    for (let i = 0; i < lines.length; i++) {
      const lineEnd = offset + lines[i].length;
      if (at <= lineEnd) return at + gone + added[i];
      gone += added[i];
      offset = lineEnd + 1;
    }
    return at + gone;
  };
  return { from, to, text: lines.map((line, i) => (added[i] ? INDENT + line : line)).join("\n"), start: shift(start), end: shift(end) };
}

/** Moves each touched line one level out, as far as it has room. */
export function outdent(text: string, start: number, end: number): Change {
  const { from, to } = linesOf(text, start, end);
  const lines = text.slice(from, to).split("\n");
  const cut = lines.map(line => (line.startsWith("\t") ? 1 : Math.min(INDENT.length, leading(line).length)));
  const written = lines.map((line, i) => line.slice(cut[i]));
  // The selection moves with its text, and never before the start of its line.
  const shift = (at: number) => {
    let offset = from, gone = 0;
    for (let i = 0; i < lines.length; i++) {
      const lineEnd = offset + lines[i].length;
      if (at <= lineEnd) return at - gone - Math.min(cut[i], at - offset);
      gone += cut[i];
      offset = lineEnd + 1;
    }
    return at - gone;
  };
  return { from, to, text: written.join("\n"), start: shift(start), end: shift(end) };
}

/**
 * A line break at the selection: the new line starts at the indentation of
 * the one it breaks, one level deeper after an opening brace, bracket or
 * parenthesis (or after `deeper`, a head that ends in `:` or `=` in the
 * indented view). Between an opening and its closing the closing goes to
 * a line of its own.
 */
export function newline(text: string, start: number, end: number, deeper: RegExp = /[{[(]\s*$/): Change {
  const lineStart = text.lastIndexOf("\n", start - 1) + 1;
  const before = text.slice(lineStart, start);
  const ind = leading(before);
  const opens = deeper.test(before);
  const inner = opens ? ind + INDENT : ind;
  const closes = opens && /^\s*[}\])]/.test(text.slice(end, (text.indexOf("\n", end) + 1 || text.length + 1) - 1));
  const written = closes ? `\n${inner}\n${ind}` : `\n${inner}`;
  const at = start + 1 + inner.length;
  return { from: start, to: end, text: written, start: at, end: at };
}

/**
 * Puts `// ` in front of each touched line that is not empty, at the least
 * indentation among them, or takes `//` and one space after it away when
 * each of them has it.
 */
export function toggleComment(text: string, start: number, end: number): Change {
  const { from, to } = linesOf(text, start, end);
  const lines = text.slice(from, to).split("\n");
  const filled = lines.filter(line => line.trim());
  if (!filled.length) return { from, to, text: text.slice(from, to), start, end };
  const commented = filled.every(line => line.trimStart().startsWith("//"));
  let written: string[];
  if (commented) {
    written = lines.map(line => line.replace(/^([ \t]*)\/\/ ?/, "$1"));
  } else {
    const least = Math.min(...filled.map(line => leading(line).length));
    written = lines.map(line => (line.trim() ? `${line.slice(0, least)}// ${line.slice(least)}` : line));
  }
  const body = written.join("\n");
  // A selection that was a caret stays at its place in its line; a selection takes the lines it touched.
  if (start === end) {
    const firstDelta = written[0].length - lines[0].length;
    const column = start - from;
    const at = from + Math.max(leading(written[0]).length, column + firstDelta);
    return { from, to, text: body, start: at, end: at };
  }
  return { from, to, text: body, start: from, end: from + body.length };
}

/** Moves the touched lines one line up (`-1`) or down (`1`), past the line there; at the first or the last line nothing changes. */
export function moveLines(text: string, start: number, end: number, way: -1 | 1): Change | null {
  const { from, to } = linesOf(text, start, end);
  const block = text.slice(from, to);
  if (way < 0) {
    if (from === 0) return null;
    const above = text.lastIndexOf("\n", from - 2) + 1;
    const line = text.slice(above, from - 1);
    return { from: above, to, text: `${block}\n${line}`, start: start - line.length - 1, end: end - line.length - 1 };
  }
  if (to === text.length) return null;
  const next = text.indexOf("\n", to + 1);
  const below = next < 0 ? text.length : next;
  const line = text.slice(to + 1, below);
  return { from, to: below, text: `${line}\n${block}`, start: start + line.length + 1, end: end + line.length + 1 };
}

/** Writes the touched lines again under them (`1`) or over them (`-1`); the selection is on the lines written below or stays on the upper ones. */
export function duplicateLines(text: string, start: number, end: number, way: -1 | 1 = 1): Change {
  const { from, to } = linesOf(text, start, end);
  const block = text.slice(from, to);
  const step = way > 0 ? block.length + 1 : 0;
  return { from: to, to, text: `\n${block}`, start: start + step, end: end + step };
}

/** Deletes the touched lines with their line break; the caret goes to the start of the line that comes up. */
export function deleteLines(text: string, start: number, end: number): Change {
  const { from, to } = linesOf(text, start, end);
  if (to < text.length) return { from, to: to + 1, text: "", start: from, end: from };
  const cut = from > 0 ? from - 1 : from;
  const at = text.lastIndexOf("\n", cut - 1) + 1;
  return { from: cut, to, text: "", start: from > 0 ? at : 0, end: from > 0 ? at : 0 };
}
