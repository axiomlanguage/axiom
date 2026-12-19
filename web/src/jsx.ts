/**
 * A renderer: a `.jsx` file whose component a function on a type draws
 * with (`dial: Angle -> Dial ! {}`, crates/axiom-core/src/embed.rs),
 * made into a script a frame can run (web/src/embeds.ts).
 *
 * The file is a component in the way of Preact:
 *
 *     export default function Dial({ value, change }) {
 *       return <input type="range" value={value} onInput={event => change(Number(event.target.value))} />;
 *     }
 *
 * Two things are done to it here, both by reading its text and nothing more:
 * every element (`<a b={c}>d</a>`) becomes a call (`__h("a", { "b": c }, "d")`),
 * and the lines that make it a module become plain ones, because the frame
 * has no network to load a module from. It may import from `preact` and
 * `preact/hooks`, which the frame holds, and from nowhere else.
 *
 * This is a reader of elements, not of JavaScript: it knows where a text, a
 * comment and a pattern start and end so it does not take what is written in
 * them for an element, and leaves everything else as it is.
 */

/** What the reader could not make sense of, with the line it stands on. */
export class RendererError extends Error {}

const WORD = /[A-Za-z0-9_$]/;
const NAME_START = /[A-Za-z_$]/;
/** After one of these words a value starts, as after an operator. */
const BEFORE_VALUE = new Set(["return", "typeof", "case", "do", "else", "in", "of", "void", "yield", "await", "default", "delete", "new", "throw", "instanceof"]);
const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " };

const entities = (text: string) => text.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-z]+);/g, (whole, name: string) => {
  if (name.startsWith("#x")) return String.fromCodePoint(parseInt(name.slice(2), 16));
  if (name.startsWith("#")) return String.fromCodePoint(parseInt(name.slice(1), 10));
  return ENTITIES[name] ?? whole;
});

class Reader {
  private at = 0;

  constructor(private readonly text: string) {}

  private fail(message: string, at = this.at): never {
    throw new RendererError(`line ${this.text.slice(0, at).split("\n").length}: ${message}`);
  }

  /** The whole file. */
  all(): string {
    const made = this.code("");
    if (this.at < this.text.length) this.fail(`a "${this.text[this.at]}" closes nothing`);
    return made;
  }

  /**
   * Code up to the bracket that closes what was open when it was called
   * (`until`, not taken), or to the end of the text. Elements inside it are
   * made into calls.
   */
  private code(until: string): string {
    const text = this.text;
    let out = "", depth = 0;
    // Whether a value may start here: at the start, after an operator, after a word such as `return`.
    let value = true;
    while (this.at < text.length) {
      const c = text[this.at], next = text[this.at + 1];
      if (c === "/" && next === "/") {
        const end = text.indexOf("\n", this.at);
        out += text.slice(this.at, end < 0 ? text.length : end);
        this.at = end < 0 ? text.length : end;
      } else if (c === "/" && next === "*") {
        const end = text.indexOf("*/", this.at + 2);
        if (end < 0) this.fail("a comment is not closed");
        out += text.slice(this.at, end + 2);
        this.at = end + 2;
      } else if (c === "\"" || c === "'") {
        out += this.quoted(c);
        value = false;
      } else if (c === "`") {
        out += this.template();
        value = false;
      } else if (c === "/" && value) {
        out += this.pattern();
        value = false;
      } else if (c === "<" && value && (next === ">" || NAME_START.test(next ?? ""))) {
        out += this.element();
        value = false;
      } else if (WORD.test(c)) {
        const from = this.at;
        while (this.at < text.length && WORD.test(text[this.at])) this.at++;
        const word = text.slice(from, this.at);
        out += word;
        value = BEFORE_VALUE.has(word);
      } else if (/\s/.test(c)) {
        out += c;
        this.at++;
      } else {
        if (c === "(" || c === "[" || c === "{") depth++;
        else if (c === ")" || c === "]" || c === "}") {
          if (depth === 0) {
            if (c === until) return out;
            this.fail(`a "${c}" closes nothing`);
          }
          depth--;
        }
        out += c;
        this.at++;
        // After `)` and `]` stands a value that is finished; after everything else one may start.
        value = c !== ")" && c !== "]";
      }
    }
    if (until) this.fail(`a "${until}" is missing`);
    return out;
  }

  private quoted(mark: string): string {
    const from = this.at;
    this.at++;
    while (this.at < this.text.length && this.text[this.at] !== mark) {
      if (this.text[this.at] === "\n") this.fail("a text is not closed", from);
      this.at += this.text[this.at] === "\\" ? 2 : 1;
    }
    if (this.at >= this.text.length) this.fail("a text is not closed", from);
    this.at++;
    return this.text.slice(from, this.at);
  }

  private template(): string {
    const from = this.at;
    let out = "`";
    this.at++;
    while (this.at < this.text.length && this.text[this.at] !== "`") {
      const c = this.text[this.at];
      if (c === "\\") {
        out += this.text.slice(this.at, this.at + 2);
        this.at += 2;
      } else if (c === "$" && this.text[this.at + 1] === "{") {
        this.at += 2;
        out += `\${${this.code("}")}}`;
        this.at++;
      } else {
        out += c;
        this.at++;
      }
    }
    if (this.at >= this.text.length) this.fail("a text is not closed", from);
    this.at++;
    return `${out}\``;
  }

  /** A pattern between two `/`, with what follows it. */
  private pattern(): string {
    const from = this.at;
    let set = false;
    this.at++;
    while (this.at < this.text.length) {
      const c = this.text[this.at];
      if (c === "\n") this.fail("a pattern is not closed", from);
      if (c === "\\") this.at++;
      else if (c === "[") set = true;
      else if (c === "]") set = false;
      else if (c === "/" && !set) break;
      this.at++;
    }
    if (this.at >= this.text.length) this.fail("a pattern is not closed", from);
    this.at++;
    while (this.at < this.text.length && /[a-z]/.test(this.text[this.at])) this.at++;
    return this.text.slice(from, this.at);
  }

  private space(): void {
    while (this.at < this.text.length && /\s/.test(this.text[this.at])) this.at++;
  }

  /** `{…}` inside an element: the code between the brackets, or nothing when it holds only a comment. */
  private braces(): string {
    this.at++;
    const made = this.code("}");
    this.at++;
    return made.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, "").trim() === "" ? "" : made.trim();
  }

  /** One element, from its `<` to the end of its closing tag, as a call. */
  private element(): string {
    const text = this.text, from = this.at;
    this.at++;
    let name = "";
    while (this.at < text.length && /[\w$.:-]/.test(text[this.at])) name += text[this.at++];
    // A name in small letters is an element of the page; any other is a component of the file.
    const tag = name === "" ? "__F" : /^[a-z]/.test(name) && !name.includes(".") ? JSON.stringify(name) : name;
    const said: string[] = [];
    let closed = false;
    for (;;) {
      this.space();
      const c = text[this.at];
      if (c === undefined) this.fail(`<${name}> is not closed`, from);
      if (c === ">") { this.at++; break; }
      if (c === "/" && text[this.at + 1] === ">") { this.at += 2; closed = true; break; }
      if (name === "") this.fail("<> takes nothing");
      if (c === "{") {
        const spread = this.braces();
        if (!spread.startsWith("...")) this.fail("between the names of an element, { } can only spread: {...props}");
        said.push(spread);
        continue;
      }
      let key = "";
      while (this.at < text.length && /[\w$:-]/.test(text[this.at])) key += text[this.at++];
      if (key === "") this.fail(`"${c}" cannot stand in <${name}>`);
      this.space();
      if (text[this.at] !== "=") { said.push(`${JSON.stringify(key)}: true`); continue; }
      this.at++;
      this.space();
      const mark = text[this.at];
      if (mark === "\"" || mark === "'") {
        const end = text.indexOf(mark, this.at + 1);
        if (end < 0) this.fail("a text is not closed");
        said.push(`${JSON.stringify(key)}: ${JSON.stringify(entities(text.slice(this.at + 1, end)))}`);
        this.at = end + 1;
      } else if (mark === "{") {
        const made = this.braces();
        if (made === "") this.fail(`${key}={} says nothing`);
        said.push(`${JSON.stringify(key)}: ${made}`);
      } else if (mark === "<") {
        said.push(`${JSON.stringify(key)}: ${this.element()}`);
      } else this.fail(`after ${key}= a text in quotes or { } is expected`);
    }
    const parts = [tag, said.length ? `{ ${said.join(", ")} }` : "null"];
    if (!closed) {
      for (;;) {
        if (this.at >= text.length) this.fail(`<${name}> is not closed`, from);
        const c = text[this.at];
        if (c === "<" && text[this.at + 1] === "/") {
          const end = text.indexOf(">", this.at);
          const closing = end < 0 ? "" : text.slice(this.at + 2, end).trim();
          if (end < 0 || closing !== name) this.fail(`</${name}> is expected, to close the <${name}> of line ${text.slice(0, from).split("\n").length}`);
          this.at = end + 1;
          break;
        }
        if (c === "<") parts.push(this.element());
        else if (c === "{") {
          const made = this.braces();
          if (made !== "") parts.push(made);
        } else {
          const start = this.at;
          while (this.at < text.length && text[this.at] !== "<" && text[this.at] !== "{") this.at++;
          const words = written(text.slice(start, this.at));
          if (words !== "") parts.push(JSON.stringify(entities(words)));
        }
      }
    }
    return `__h(${parts.join(", ")})`;
  }
}

/**
 * The text between two elements as it is shown: a line break and the space
 * around it is no text, and the lines that are left are joined by one space.
 */
function written(text: string): string {
  if (!text.includes("\n")) return text;
  const lines = text.split("\n");
  return lines
    .map((line, i) => (i === 0 ? line.trimEnd() : i === lines.length - 1 ? line.trimStart() : line.trim()))
    .filter(line => line !== "")
    .join(" ");
}

/** Every element of a text as a call of `__h`; `<>` is `__F`. */
export function calls(source: string): string {
  return new Reader(source).all();
}

/** What a renderer may import from, and the name the frame holds it under. */
const HELD: Record<string, string> = { "preact": "preact", "preact/hooks": "preactHooks" };

/**
 * The script of a renderer: its elements as calls, its imports as plain
 * names, and what it exports first of all as `__shown`. It is the body of a
 * function: the frame calls it and draws what it gives back.
 */
export function scriptOf(source: string): string {
  let code = calls(source);
  const line = (at: number) => code.slice(0, at).split("\n").length;
  code = code.replace(/^([ \t]*)import\s+(?:([^"'\n]+?)\s+from\s+)?(["'])([^"'\n]+)\3[ \t]*;?/gm, (_whole, indent: string, clause: string | undefined, _mark: string, from: string, at: number) => {
    const held = HELD[from];
    if (!held) throw new RendererError(`line ${line(at)}: a renderer runs alone in its frame and can import only from "preact" and "preact/hooks", not from "${from}"`);
    if (clause === undefined) return indent;
    const names = /^\{([^}]*)\}$/.exec(clause.trim()), whole_ = /^\*\s+as\s+([\w$]+)$/.exec(clause.trim());
    if (whole_) return `${indent}const ${whole_[1]} = ${held};`;
    if (!names) throw new RendererError(`line ${line(at)}: "${from}" gives names, not one thing: import { h } from "${from}"`);
    const list = names[1].split(",").map(name => name.trim()).filter(Boolean).map(name => name.replace(/\s+as\s+/, ": "));
    return `${indent}const { ${list.join(", ")} } = ${held};`;
  });
  let found = false;
  code = code.replace(/^([ \t]*)export\s+default\s+/m, (_whole, indent: string) => { found = true; return `${indent}__shown = `; });
  if (!found) throw new RendererError("the file gives no component: write `export default function Name({ value, change }) { … }`");
  code = code.replace(/^([ \t]*)export\s+(?=(?:const|let|var|function|class|async)\b)/gm, "$1");
  return `let __shown;\n${code}\nreturn __shown;`;
}
