/**
 * Context menus (2026-12-10): a right click on the text, a file
 * or folder of the list, a tab or a part of the picture opens the commands
 * that act on it, each with its shortcut. The entries are commands of the
 * palette (web/src/commands.ts, the list in web/src/app.ts), named here in
 * the order each menu shows them; test/menu.test.mjs holds every name to a
 * command of that list.
 */

/** What a right click was on. */
export type Where = "text" | "file" | "folder" | "tab" | "picture" | "root";

/** The commands of each menu, by their names in the palette; "-" is a line between them. */
export const MENUS: Record<Where, string[]> = {
  text: ["Cut", "Copy", "Paste", "-", "Toggle comment", "Go to definition", "-", "Find", "Command palette"],
  file: ["New file", "New UI file", "-", "Rename file", "Delete file", "-", "Copy path", "Show in Finder"],
  folder: ["New file", "New UI file", "-", "Copy path"],
  tab: ["Close tab", "Close other tabs", "Close tabs to the right", "-", "Split right", "Split down", "Move to other group", "-", "Show in the files", "Copy path"],
  picture: ["Jump to the text", "Copy part"],
  // The head of the file list in the desktop app; the recent folders follow (web/src/app.ts, `wireMenus`).
  root: ["Open folder…", "Show folder in Finder"],
};

/** An entry of a menu: a command, or a line between two. */
export interface Entry { name: string; key: string; run: () => void }

/**
 * The entries of a menu from the commands, in its order: a command that is
 * not there (one that only the desktop app has) is left out, and so is a
 * line that would stand first, last or after another.
 */
export function entriesOf<T extends { name: string }>(commands: T[], names: string[]): (T | "-")[] {
  const entries: (T | "-")[] = [];
  for (const name of names) {
    if (name === "-") {
      if (entries.length && entries[entries.length - 1] !== "-") entries.push("-");
      continue;
    }
    const command = commands.find(c => c.name === name);
    if (command) entries.push(command);
  }
  while (entries[entries.length - 1] === "-") entries.pop();
  return entries;
}

/** Where a menu of `size` opened at the pointer stands: inside `room`, flipped to the left or up where it would leave it. */
export function placeMenu(x: number, y: number, size: { width: number; height: number }, room: { width: number; height: number }): { left: number; top: number } {
  const MARGIN = 4;
  let left = x, top = y;
  if (left + size.width > room.width - MARGIN) left = Math.max(MARGIN, x - size.width);
  if (top + size.height > room.height - MARGIN) top = Math.max(MARGIN, room.height - MARGIN - size.height);
  return { left, top };
}

/**
 * The part that starts on the line of `from`: from the start of that line
 * to the brace that closes the one opened on it, or to the end of the line;
 * never past `limit`.
 */
export function blockAt(text: string, from: number, limit = text.length): { start: number; end: number } {
  const lineStart = text.lastIndexOf("\n", from - 1) + 1;
  const lineEnd = text.indexOf("\n", from);
  const line = text.slice(from, lineEnd < 0 ? limit : Math.min(lineEnd, limit));
  const open = line.indexOf("{");
  let end = from + line.length;
  if (open >= 0) {
    let depth = 0;
    for (let i = from + open; i < limit; i++) {
      const c = text[i];
      if (c === '"') { const close = text.indexOf('"', i + 1); if (close < 0) break; i = close; continue; }
      if (c === "{") depth++;
      else if (c === "}" && --depth === 0) { end = i + 1; break; }
    }
  }
  return { start: lineStart, end };
}

/**
 * The text of the part a pressed part of the UI preview names
 * (`Gallery.Buttons.Save`, docs/sketch/62-events.axiom), inside the
 * instance it is drawn from (`start` to `end` of the text, its whole
 * block): each name after the first is looked for as a word after the one
 * before, and its part is `blockAt` its place. A name that is not found
 * leaves the part found so far.
 */
export function partOf(text: string, start: number, end: number, path: string): { start: number; end: number } {
  let at = { start, end };
  for (const name of path.split(".").slice(1)) {
    if (!/^[A-Za-z_][\w]*$/.test(name)) break;
    const found = new RegExp(`\\b${name}\\b`).exec(text.slice(at.start, at.end));
    if (!found) break;
    const part = blockAt(text, at.start + found.index, at.end);
    at = { start: Math.max(at.start, part.start), end: part.end };
  }
  return at;
}

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, cls: string, text = ""): HTMLElementTagNameMap[K] => {
  const made = document.createElement(tag);
  made.className = cls;
  if (text) made.textContent = text;
  return made;
};

/**
 * The menu itself: a list over the page at the pointer. Up and Down mark an
 * entry, Enter runs it, Escape, a click elsewhere, scrolling or leaving the
 * window close it. It takes no focus from the text, so Cut and Copy act on
 * the selection the right click left.
 */
export class ContextMenu {
  private readonly root = el("div", "context-menu");
  private items: { entry: Entry; button: HTMLButtonElement }[] = [];
  private at = -1;
  private closed: (() => void) | null = null;

  constructor() {
    this.root.setAttribute("role", "menu");
    this.root.hidden = true;
    document.body.append(this.root);
    // Pressing an entry keeps the focus where it was.
    this.root.addEventListener("pointerdown", event => event.preventDefault());
    const close = () => this.close();
    document.addEventListener("pointerdown", event => { if (!this.root.contains(event.target as Node)) close(); }, true);
    window.addEventListener("blur", close);
    window.addEventListener("resize", close);
    document.addEventListener("scroll", close, true);
    document.addEventListener("keydown", event => this.key(event), true);
  }

  get open(): boolean { return !this.root.hidden; }

  /** Opens the menu at `x`, `y` of the window with these entries; `closed` runs when it goes without one run. */
  show(x: number, y: number, entries: (Entry | "-")[], closed?: () => void): void {
    this.close();
    if (!entries.some(entry => entry !== "-")) return;
    this.items = [];
    this.root.replaceChildren(...entries.map(entry => {
      if (entry === "-") return el("hr", "context-line");
      const button = el("button", "context-item");
      button.type = "button";
      button.tabIndex = -1;
      button.setAttribute("role", "menuitem");
      button.append(el("span", "context-name", entry.name));
      if (entry.key) button.append(el("kbd", "context-key", entry.key));
      button.addEventListener("click", () => this.run(entry));
      button.addEventListener("pointermove", () => this.mark(this.items.findIndex(item => item.button === button)));
      this.items.push({ entry, button });
      return button;
    }));
    this.at = -1;
    this.closed = closed ?? null;
    this.root.hidden = false;
    const { left, top } = placeMenu(x, y, { width: this.root.offsetWidth, height: this.root.offsetHeight }, { width: innerWidth, height: innerHeight });
    this.root.style.left = `${left}px`;
    this.root.style.top = `${top}px`;
  }

  close(): void {
    if (this.root.hidden) return;
    this.root.hidden = true;
    const closed = this.closed;
    this.closed = null;
    closed?.();
  }

  private run(entry: Entry): void {
    this.closed = null;
    this.close();
    entry.run();
  }

  private mark(at: number): void {
    this.at = at;
    this.items.forEach((item, i) => item.button.classList.toggle("marked", i === at));
  }

  private key(event: KeyboardEvent): void {
    if (this.root.hidden) return;
    const n = this.items.length;
    if (event.key === "ArrowDown") this.mark((this.at + 1) % n);
    else if (event.key === "ArrowUp") this.mark((this.at - 1 + n) % n);
    else if (event.key === "Enter" && this.at >= 0) this.run(this.items[this.at].entry);
    else if (event.key === "Escape") this.close();
    else if (event.key === "Tab") this.close();
    else return;
    event.preventDefault();
    event.stopPropagation();
  }
}

/**
 * A question over the page, for a step that cannot be taken back from the
 * editor: `value` asks for a text (a new name), else it only asks yes or no.
 * Resolves with the text, `""` for yes, or null for no.
 */
export function ask(question: string, yes: string, options: { value?: string; danger?: boolean; select?: [number, number] } = {}): Promise<string | null> {
  return new Promise(resolve => {
    const back = document.activeElement as HTMLElement | null;
    const shade = el("div", "ask");
    const form = el("form", "ask-box");
    form.setAttribute("role", "dialog");
    form.setAttribute("aria-modal", "true");
    const said = el("p", "ask-text", question);
    form.append(said);
    let field: HTMLInputElement | null = null;
    if (options.value !== undefined) {
      field = el("input", "ask-field");
      field.value = options.value;
      field.spellcheck = false;
      field.setAttribute("aria-label", question);
      form.append(field);
    }
    const actions = el("div", "ask-actions");
    const no = el("button", "ask-no", "Cancel");
    no.type = "button";
    const ok = el("button", `ask-yes${options.danger ? " danger" : ""}`, yes);
    ok.type = "submit";
    actions.append(no, ok);
    form.append(actions);
    shade.append(form);
    document.body.append(shade);
    const done = (answer: string | null) => {
      shade.remove();
      back?.focus();
      resolve(answer);
    };
    form.addEventListener("submit", event => { event.preventDefault(); done(field ? field.value.trim() || null : ""); });
    no.addEventListener("click", () => done(null));
    shade.addEventListener("pointerdown", event => { if (event.target === shade) done(null); });
    form.addEventListener("keydown", event => { if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); done(null); } });
    if (field) {
      field.focus();
      const [from, to] = options.select ?? [0, field.value.length];
      field.setSelectionRange(from, to);
    } else (options.danger ? no : ok).focus();
  });
}
