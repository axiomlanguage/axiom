/**
 * Vim's modes on the textarea of a pane: a small part of Vim, enough to move
 * and change text without leaving the keys. Every change goes through the
 * browser's own editing commands, so its undo holds them.
 *
 * Normal: h j k l, w b e, 0 ^ $, gg G, counts; i a I A o O; x s r; d c y with
 * a motion or doubled (dd cc yy), D C Y S; p P; >> <<; u and Ctrl-r; v V.
 * Visual: the motions, then d x y c, > <. Escape leaves a mode.
 */
export type VimMode = "normal" | "insert" | "visual";

const INDENT = "    ";
const kind = (c: string | undefined): number => (c === undefined || c === "\n" ? 3 : /\s/.test(c) ? 0 : /[A-Za-z0-9_]/.test(c) ? 1 : 2);

export class Vim {
  mode: VimMode = "normal";
  private count = "";
  private pending = "";
  private goal = -1;
  private anchor = 0;
  private head = 0;
  private linewise = false;
  private register = "";
  private registerLines = false;

  constructor(private readonly input: HTMLTextAreaElement, private readonly modeChanged: () => void) {}

  private get text(): string { return this.input.value; }
  /** The texts before each change, and before each change taken back. */
  private done: string[] = [];
  private undone: string[] = [];
  private stepped = false;
  private lineStart(o: number): number { return this.text.lastIndexOf("\n", o - 1) + 1; }
  private lineEnd(o: number): number { const end = this.text.indexOf("\n", o); return end < 0 ? this.text.length : end; }
  /** In normal mode the caret stands on a character: never past the last one of its line. */
  private clamp(o: number): number {
    o = Math.min(Math.max(o, 0), this.text.length);
    const start = this.lineStart(o), end = this.lineEnd(o);
    return end > start ? Math.min(o, end - 1) : start;
  }

  /** The offset the block caret stands on. */
  caret(): number {
    return this.mode === "visual" ? Math.min(this.head, this.text.length) : this.clamp(this.input.selectionStart);
  }

  private setMode(mode: VimMode): void {
    if (mode === this.mode) return;
    this.mode = mode;
    this.pending = this.count = "";
    this.modeChanged();
  }

  /** Leaves insert or visual mode for normal mode. */
  escape(): void {
    if (this.mode === "insert") {
      const at = this.input.selectionStart;
      this.place(at > this.lineStart(at) ? at - 1 : at);
    } else if (this.mode === "visual") this.place(this.head);
    this.setMode("normal");
  }

  private place(o: number): void {
    const at = this.mode === "insert" ? Math.min(Math.max(o, 0), this.text.length) : this.clamp(o);
    this.input.setSelectionRange(at, at);
  }

  private showVisual(): void {
    let from = Math.min(this.anchor, this.head), to = Math.max(this.anchor, this.head) + 1;
    if (this.linewise) { from = this.lineStart(from); to = Math.min(this.lineEnd(to - 1) + 1, this.text.length); }
    this.input.setSelectionRange(from, Math.min(to, this.text.length), this.head < this.anchor ? "backward" : "forward");
  }

  /** Replaces text[from, to) through the browser's editing, so undo knows it. */
  private edit(from: number, to: number, text: string): void {
    this.input.setSelectionRange(from, to);
    if (text) document.execCommand("insertText", false, text);
    else if (to > from) document.execCommand("delete");
  }

  /**
   * One change back or forward. The browser undoes a typed word letter by
   * letter; a change here is what one command wrote, with what was typed
   * after it, so the browser's steps are taken until the text of before is back.
   */
  private step(way: "undo" | "redo"): void {
    const [from, to] = way === "undo" ? [this.done, this.undone] : [this.undone, this.done];
    const target = from.pop();
    const before = this.text;
    this.stepped = true;
    if (target === undefined) document.execCommand(way);
    else for (let i = 0; i < 2000 && this.text !== target; i++) {
      const was = this.text;
      document.execCommand(way);
      if (this.text === was) break;
    }
    if (this.text !== before) to.push(before);
    this.place(this.input.selectionStart);
  }

  private yank(from: number, to: number, lines: boolean): void {
    this.register = this.text.slice(from, to);
    this.registerLines = lines;
    void navigator.clipboard?.writeText(this.register).catch(() => { /* the register still holds it */ });
  }

  /** Where a motion leads from `o`; `inclusive` says its last character belongs to an operator's range. */
  private motion(key: string, o: number, count: number): { to: number; inclusive?: boolean; lines?: boolean } | null {
    const text = this.text;
    let to = o;
    switch (key) {
      case "h": case "ArrowLeft": return { to: Math.max(this.lineStart(o), o - count) };
      case "l": case "ArrowRight": case " ": return { to: Math.min(this.lineEnd(o), o + count) };
      case "j": case "k": case "ArrowDown": case "ArrowUp": {
        const col = this.goal >= 0 ? this.goal : o - this.lineStart(o);
        const down = key === "j" || key === "ArrowDown";
        for (let n = 0; n < count; n++) {
          if (down) { const end = this.lineEnd(to); if (end >= text.length) break; to = end + 1; }
          else { const start = this.lineStart(to); if (start === 0) break; to = this.lineStart(start - 1); }
        }
        to = this.lineStart(to);
        const moved = { to: Math.min(to + col, this.lineEnd(to)), lines: true };
        this.goal = col;
        return moved;
      }
      case "0": case "Home": return { to: this.lineStart(o) };
      case "^": { to = this.lineStart(o); while (text[to] === " " || text[to] === "\t") to++; return { to }; }
      case "$": case "End": return { to: this.lineEnd(o), inclusive: false };
      case "w":
        for (let n = 0; n < count; n++) {
          const k = kind(text[to]);
          if (k === 3) to = Math.min(to + 1, text.length);
          else { while (kind(text[to]) === k) to++; }
          while (kind(text[to]) === 0) to++;
        }
        return { to };
      case "b":
        for (let n = 0; n < count; n++) {
          if (to > 0) to--;
          while (to > 0 && (kind(text[to]) === 0 || kind(text[to]) === 3)) to--;
          const k = kind(text[to]);
          while (to > 0 && kind(text[to - 1]) === k) to--;
        }
        return { to };
      case "e":
        for (let n = 0; n < count; n++) {
          if (to < text.length) to++;
          while (to < text.length && (kind(text[to]) === 0 || kind(text[to]) === 3)) to++;
          const k = kind(text[to]);
          while (to + 1 < text.length && kind(text[to + 1]) === k) to++;
        }
        return { to, inclusive: true };
      case "G": {
        if (this.count) { to = 0; for (let n = 1; n < count && to < text.length; n++) to = this.lineEnd(to) + 1; return { to: Math.min(to, text.length), lines: true }; }
        return { to: this.lineStart(text.length), lines: true };
      }
      case "gg": return { to: 0, lines: true };
      default: return null;
    }
  }

  /** The lines from the one of `a` through the one of `b`, with the line break after them (or before, at the end of the text). */
  private lines(a: number, b: number): [number, number] {
    const from = this.lineStart(Math.min(a, b)), end = this.lineEnd(Math.max(a, b));
    return end < this.text.length ? [from, end + 1] : [from > 0 ? from - 1 : 0, end];
  }

  private operate(op: string, from: number, to: number, lines: boolean): void {
    if (lines) {
      const [a, b] = this.lines(from, Math.max(to - 1, from));
      const start = this.lineStart(Math.min(from, to)), end = this.lineEnd(Math.max(to - 1, from));
      this.yank(start, end, true);
      if (op === "d") { this.edit(a, b, ""); this.place(this.lineStart(Math.min(a + (a < start ? 1 : 0), this.text.length))); }
      else if (op === "c") {
        const indent = /^[ \t]*/.exec(this.text.slice(start, end))![0];
        this.edit(start, end, indent);
        if (!indent) this.input.setSelectionRange(start, start);
        this.setMode("insert");
      } else this.place(start);
      return;
    }
    this.yank(from, to, false);
    if (op === "d") { this.edit(from, to, ""); this.place(from); }
    else if (op === "c") { this.edit(from, to, ""); this.input.setSelectionRange(from, from); this.setMode("insert"); }
    else this.place(from);
  }

  private shift(from: number, to: number, out: boolean): void {
    const start = this.lineStart(from), end = this.lineEnd(Math.max(to - 1, from));
    const lines = this.text.slice(start, end).split("\n").map(line => (out ? line.replace(/^( {1,4}|\t)/, "") : line.trim() ? INDENT + line : line));
    this.edit(start, end, lines.join("\n"));
    let first = start;
    while (this.text[first] === " " || this.text[first] === "\t") first++;
    this.place(first);
  }

  private paste(before: boolean, count: number): void {
    if (!this.register) return;
    const at = this.caret(), text = this.register.repeat(count);
    if (this.registerLines) {
      if (before) { const start = this.lineStart(at); this.edit(start, start, text + "\n"); this.place(start); }
      else { const end = this.lineEnd(at); this.edit(end, end, "\n" + text); this.place(end + 1); }
      const line = this.input.selectionStart;
      let first = this.lineStart(line);
      while (this.text[first] === " " || this.text[first] === "\t") first++;
      this.place(first);
    } else {
      const to = before || this.lineEnd(at) === this.lineStart(at) ? at : at + 1;
      this.edit(to, to, text);
      this.place(to + text.length - 1);
    }
  }

  /** Takes a key; true when Vim used it, so the page must not. */
  key(event: KeyboardEvent): boolean {
    const before = this.text, mode = this.mode;
    this.stepped = false;
    const used = this.take(event);
    // A change begins where a command writes, or where typing begins.
    if (!this.stepped && mode !== "insert" && (this.text !== before || this.mode === "insert")) { this.done.push(before); this.undone = []; }
    return used;
  }

  private take(event: KeyboardEvent): boolean {
    const escape = event.key === "Escape" || (event.ctrlKey && event.key === "[");
    if (this.mode === "insert") {
      if (!escape) return false;
      this.escape();
      return true;
    }
    if (escape) {
      if (this.mode === "visual") this.escape();
      this.pending = this.count = "";
      return true;
    }
    if (event.ctrlKey && event.key === "r") { this.step("redo"); return true; }
    if (event.metaKey || event.ctrlKey || event.altKey) return false;
    let key = event.key;
    // A named key that is no motion is the page's or the browser's; the keys that would change the text do nothing here.
    if (key.length > 1 && !/^(Arrow(Left|Right|Up|Down)|Home|End)$/.test(key)) return key === "Enter" || key === "Backspace" || key === "Delete";
    if (key !== "j" && key !== "k" && key !== "ArrowDown" && key !== "ArrowUp") this.goal = -1;

    // A character that r waits for.
    if (this.pending === "r") {
      this.pending = "";
      if (key.length === 1) { const at = this.caret(); if (at < this.lineEnd(at)) { this.edit(at, at + 1, key); this.place(at); } }
      return true;
    }
    if (/^[0-9]$/.test(key) && (key !== "0" || this.count)) { this.count += key; return true; }
    const count = Math.max(1, Number(this.count) || 1);
    if (key === "g") {
      if (this.pending.endsWith("g")) { key = "gg"; this.pending = this.pending.slice(0, -1); }
      else { this.pending += "g"; return true; }
    }
    const visual = this.mode === "visual";
    const at = visual ? this.head : this.caret();
    const op = !visual && /^[dcy<>]$/.test(this.pending) ? this.pending : "";

    if (visual) {
      const moved = this.motion(key, this.head, count);
      if (moved) { this.head = Math.min(moved.to, Math.max(0, this.text.length - (this.text.length ? 1 : 0))); this.showVisual(); this.count = ""; return true; }
      const from = this.input.selectionStart, to = this.input.selectionEnd;
      if ("dxyc".includes(key) && key.length === 1) { this.mode = "normal"; this.operate(key === "x" ? "d" : key, from, to, this.linewise); if (this.mode === "normal") this.modeChanged(); }
      else if (key === ">" || key === "<") { this.mode = "normal"; this.shift(from, to, key === "<"); this.modeChanged(); }
      else if (key === "v" || key === "V") { if ((key === "V") === this.linewise) this.escape(); else { this.linewise = key === "V"; this.showVisual(); } }
      else if (key === "o") { [this.anchor, this.head] = [this.head, this.anchor]; this.showVisual(); }
      this.count = "";
      return true;
    }

    if (op) {
      this.pending = "";
      if (key === op) {
        this.count = "";
        // Doubled: whole lines, `count` of them.
        let last = at;
        for (let n = 1; n < count; n++) last = Math.min(this.lineEnd(last) + 1, this.text.length);
        if (op === ">" || op === "<") this.shift(at, this.lineEnd(last), op === "<");
        else this.operate(op, this.lineStart(at), this.lineEnd(last) + 1, true);
        return true;
      }
      // cw changes to the end of the word, as ce does.
      const moved = this.motion(op === "c" && key === "w" && kind(this.text[at]) !== 0 ? "e" : key, at, count);
      this.count = "";
      if (!moved) return true;
      if (op === ">" || op === "<") { this.shift(Math.min(at, moved.to), Math.max(at, moved.to) + 1, op === "<"); return true; }
      if (moved.lines) this.operate(op, Math.min(at, moved.to), Math.max(at, moved.to) + 1, true);
      else this.operate(op, Math.min(at, moved.to), Math.max(at, moved.to) + (moved.inclusive ? 1 : 0), false);
      return true;
    }

    const moved = this.motion(key, at, count);
    if (moved) { this.place(moved.to); this.count = ""; return true; }
    this.count = "";
    switch (key) {
      case "i": this.input.setSelectionRange(at, at); this.setMode("insert"); break;
      case "a": { const to = Math.min(at + 1, this.lineEnd(at)); this.input.setSelectionRange(to, to); this.setMode("insert"); break; }
      case "I": { const to = this.motion("^", at, 1)!.to; this.input.setSelectionRange(to, to); this.setMode("insert"); break; }
      case "A": { const to = this.lineEnd(at); this.input.setSelectionRange(to, to); this.setMode("insert"); break; }
      case "o": case "O": {
        const start = this.lineStart(at), indent = /^[ \t]*/.exec(this.text.slice(start, this.lineEnd(at)))![0];
        if (key === "o") { const end = this.lineEnd(at); this.edit(end, end, "\n" + indent); }
        else { this.edit(start, start, indent + "\n"); this.input.setSelectionRange(start + indent.length, start + indent.length); }
        this.setMode("insert");
        break;
      }
      case "x": { const to = Math.min(at + count, this.lineEnd(at)); if (to > at) this.operate("d", at, to, false); break; }
      case "s": { const to = Math.min(at + count, this.lineEnd(at)); this.operate("c", at, to, false); break; }
      case "D": this.operate("d", at, this.lineEnd(at), false); break;
      case "C": this.operate("c", at, this.lineEnd(at), false); break;
      case "Y": this.operate("y", this.lineStart(at), this.lineEnd(at) + 1, true); break;
      case "S": this.operate("c", this.lineStart(at), this.lineEnd(at) + 1, true); break;
      case "p": this.paste(false, count); break;
      case "P": this.paste(true, count); break;
      case "u": this.step("undo"); break;
      case "r": this.pending = "r"; break;
      case "d": case "c": case "y": case ">": case "<": this.pending = key; this.count = String(count > 1 ? count : ""); break;
      case "v": case "V": this.anchor = this.head = at; this.linewise = key === "V"; this.setMode("visual"); this.showVisual(); break;
      default: break;
    }
    return true;
  }
}
