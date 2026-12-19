/**
 * The tabs above the text: one per file a person opened, in the order they
 * were opened, the open file marked. A tab is closed by its cross (or a
 * middle click); a file that is gone from the folder keeps its tab, crossed
 * out, until it comes back or the tab is closed; a file that moved takes its
 * tab along. The tabs are kept in this browser for each folder.
 */
import { fileIcon } from "./files.js";
import { icon, labelled } from "./page.js";
import { close, has, mark, open, present, rename, type Tab, type Tabs } from "./tabset.js";

export type { Tab };

export const tabsKey = (root: string): string => `axiom-editor-tabs:${root}`;

const nameOf = (path: string) => path.slice(path.lastIndexOf("/") + 1);

/**
 * The tabs and the file shown. What each step does to them is said in
 * web/src/tabset.axiom and generated to web/src/tabset.ts
 * (docs/sketch/46-tree.axiom); this class keeps the state between steps.
 */
export class TabSet {
  tabs: Tab[] = [];
  /** The path of the file shown, or "" when none is (the playground). */
  current = "";

  private get state(): Tabs { return { tabs: this.tabs, current: this.current }; }
  private set state(next: Tabs) { this.tabs = next.tabs; this.current = next.current; }

  has(path: string): boolean { return has({ tabs: this.state, path }); }

  /** Shows `path`: its tab, a new one right of the shown one when it has none. */
  open(path: string): void { this.state = open({ tabs: this.state, path }); }

  /** No file is shown (the playground); the tabs stay. */
  leave(): void { this.current = ""; }

  /**
   * Closes the tab of `path`. Gives what to show next: the open file itself
   * when another tab was closed, else the tab to the right (or the left) of
   * the closed one, or null when no tab is left.
   */
  close(path: string): string | null {
    const closed = close({ tabs: this.state, path });
    this.state = closed.tabs;
    return closed.next || null;
  }

  /** A file moved: its tab takes the new path (and stays where it was). */
  rename(from: string, to: string): void { this.state = rename({ tabs: this.state, from, to }); }

  markGone(path: string, gone: boolean): void { this.state = mark({ tabs: this.state, path, gone }); }

  /** The files of the folder now: a tab whose file is not among them is gone, one whose file is back is not. */
  present(files: string[]): void { this.state = present({ tabs: this.state, files }); }

  /** The label of a tab: the file's name, with its folder when another tab has the same name. */
  label(path: string): string {
    const name = nameOf(path);
    const twins = this.tabs.filter(tab => nameOf(tab.path) === name);
    if (twins.length < 2) return name;
    const folder = path.includes("/") ? path.slice(0, path.lastIndexOf("/")) : ".";
    return `${name} · ${folder}`;
  }

  write(): string { return JSON.stringify(this.tabs.map(tab => tab.path)); }

  /** The tabs this browser kept for the folder; anything else in the store is dropped. */
  static read(raw: string | null, files: string[]): TabSet {
    const set = new TabSet();
    let kept: unknown;
    try { kept = raw ? JSON.parse(raw) : []; } catch { kept = []; }
    if (!Array.isArray(kept)) return set;
    const there = new Set(files);
    for (const path of kept) {
      if (typeof path !== "string" || !path || set.has(path)) continue;
      // A kept tab whose file is not there any more is not brought back after a reload.
      if (there.has(path)) set.tabs.push({ path, gone: false });
    }
    return set;
  }
}

/** The row of tabs over the text. */
export class TabBar {
  /** The word on the cross of a tab (`words.closeTab` of the page description). */
  closeWord = "Close";

  constructor(
    private readonly root: HTMLElement,
    private readonly select: (path: string) => void,
    private readonly close: (path: string) => void,
  ) {
    root.setAttribute("role", "tablist");
    root.addEventListener("keydown", event => {
      const tabs = [...root.querySelectorAll<HTMLElement>("[role=tab]")];
      const at = tabs.indexOf(document.activeElement as HTMLElement);
      if (at < 0) return;
      if (event.key === "ArrowRight" || event.key === "ArrowLeft") {
        tabs[(at + (event.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length].focus();
      } else if (event.key === "Delete") {
        this.close(tabs[at].dataset.path!);
      } else return;
      event.preventDefault();
    });
  }

  draw(set: TabSet): void {
    const rows = set.tabs.map(tab => {
      const item = document.createElement("div");
      item.className = "tab";
      item.setAttribute("role", "tab");
      item.tabIndex = tab.path === set.current ? 0 : -1;
      item.dataset.path = tab.path;
      item.setAttribute("aria-selected", String(tab.path === set.current));
      item.classList.toggle("gone", tab.gone);
      item.title = tab.gone ? `${tab.path} is gone from the folder` : tab.path;
      const name = document.createElement("span");
      name.className = "name";
      name.textContent = set.label(tab.path);
      const shut = document.createElement("button");
      shut.type = "button";
      shut.className = "close";
      shut.tabIndex = -1;
      shut.setAttribute("aria-label", `${this.closeWord} ${tab.path}`);
      shut.title = this.closeWord;
      labelled(shut, "close", "");
      item.append(icon(fileIcon(tab.path)), name, shut);
      item.addEventListener("click", event => {
        if ((event.target as HTMLElement).closest(".close")) this.close(tab.path);
        else this.select(tab.path);
      });
      item.addEventListener("auxclick", event => { if (event.button === 1) { event.preventDefault(); this.close(tab.path); } });
      item.addEventListener("keydown", event => {
        if (event.key === "Enter" || event.key === " ") { event.preventDefault(); this.select(tab.path); }
      });
      return item;
    });
    this.root.replaceChildren(...rows);
    this.root.hidden = rows.length === 0;
    this.root.querySelector<HTMLElement>('[aria-selected="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }
}
