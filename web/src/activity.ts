/**
 * What happens in the served folder beside this page
 * (docs/sketch/38-activity.axiom, crates/axiom-cli/src/activity.rs).
 *
 * Two things are kept apart, as the server keeps them apart. A change is
 * seen: the folder is looked at, and a file that differs from the last look
 * is a change with the lines it touched. What an agent does is said: an
 * agent names itself, the person it works for, what it is doing and where,
 * and nothing checks it. A change found on disk names the agents that said
 * they were on that file as a guess, never as a fact.
 *
 * The first part of this module holds no element: the feed, the lines that
 * are fresh, where a caret goes when the text under it is replaced, and the
 * panel as a text. The second part is the panel in the page.
 */
import { DEFAULTS } from "./defaults.js";

/** An agent, as it said itself. */
export interface Agent {
  id: string;
  name: string;
  /** The person it works for, as it said. */
  for: string;
  doing: string;
  /** The file it said it is on, and the line there. */
  on: string | null;
  line: number | null;
  since: number;
  heard: number;
}

/** One file that became another text, appeared or went. Lines count from 1, in the text the change gave. */
export interface Change {
  seq: number;
  path: string;
  kind: string;
  at: number;
  /** `disk`: found by looking. `editor`: saved by a page. `agent`: saved through the editor by an agent that named itself. */
  via: string;
  by: string[];
  version: string;
  first: number;
  last: number;
  added: number;
  removed: number;
}

/** What the server answers: its agents now, and its changes after the one asked for. */
export interface Report {
  run: number;
  now: number;
  seq: number;
  watched: boolean;
  agents: Agent[];
  changes: Change[];
}

/** What this page knows: the last report, with the changes of the reports before it. */
export type Feed = Report;

/** How many changes a page keeps. */
export const KEPT = 60;

export const EMPTY: Feed = { run: 0, now: 0, seq: 0, watched: true, agents: [], changes: [] };

/** A report laid onto what is known. A server that started again starts the feed again. */
export function merge(feed: Feed, report: Report): Feed {
  const known = report.run === feed.run ? feed.changes : [];
  const last = known.length ? known[known.length - 1].seq : 0;
  const changes = [...known, ...report.changes.filter(change => change.seq > last)].slice(-KEPT);
  return { run: report.run, now: report.now, seq: report.seq, watched: report.watched !== false, agents: report.agents, changes };
}

/** A span of time in a few signs. */
export function ago(ms: number): string {
  const seconds = Math.max(0, Math.round(ms / 1000));
  if (seconds < 5) return "now";
  if (seconds < 60) return `${seconds} s`;
  if (seconds < 3600) return `${Math.floor(seconds / 60)} min`;
  if (seconds < 86400) return `${Math.floor(seconds / 3600)} h`;
  return `${Math.floor(seconds / 86400)} d`;
}

/** How much a change touched. */
export function sizeOf(change: Change): string {
  if (change.kind !== "changed") return change.kind;
  const parts = [change.added ? `+${change.added}` : "", change.removed ? `-${change.removed}` : ""].filter(Boolean);
  return parts.join(" ") || "same lines";
}

/** Who a change is from, as far as that is known. `mine`: this page saved it. */
export function fromOf(change: Change, mine: boolean): string {
  if (change.via === "agent") return change.by.join(", ");
  if (change.via === "editor") return mine ? "you" : "a page";
  // Found on disk: the agents that said they were on the file are a guess.
  return change.by.length ? `${change.by.join(", ")}?` : "on disk";
}

/** The same, said in a sentence. */
export function fromSaid(change: Change, mine: boolean): string {
  if (change.via === "agent") return `Saved through the editor by ${change.by.join(", ")}.`;
  if (change.via === "editor") return mine ? "Saved by this page." : "Saved by another page of this editor.";
  if (change.by.length) return `Found on disk. ${change.by.join(", ")} said to be on this file; nothing checks that.`;
  return "Found on disk. Nobody said to be on this file.";
}

export interface Fresh { first: number; last: number; at: number; seq: number }

/**
 * The lines of one file that changes of the last `within` ms wrote, as they
 * stand in its newest text: a later change moves the lines under it and takes
 * away the ones it replaced. A change `skip` names moves lines and marks none
 * (what a person typed here is not news to them).
 */
export function freshLines(changes: Change[], path: string, now: number, within: number, skip: (change: Change) => boolean = () => false): Fresh[] {
  let ranges: Fresh[] = [];
  for (const change of changes) {
    if (change.path !== path) continue;
    // A file that is new or gone has no lines that changed.
    if (change.kind !== "changed") { ranges = []; continue; }
    const moved = change.added - change.removed, end = change.first + change.removed - 1;
    ranges = ranges.flatMap(range => (range.last < change.first ? [range]
      : range.first > end ? [{ ...range, first: range.first + moved, last: range.last + moved }]
      : []));
    if (change.added > 0 && !skip(change)) ranges.push({ first: change.first, last: change.last, at: change.at, seq: change.seq });
  }
  return ranges.filter(range => now - range.at <= within);
}

/** The files changes of the last `within` ms touched, each with what its last change was. */
export function freshFiles(changes: Change[], now: number, within: number, skip: (change: Change) => boolean = () => false): Map<string, string> {
  const files = new Map<string, string>();
  for (const change of changes) {
    if (change.kind === "gone") files.delete(change.path);
    else if (now - change.at <= within && !skip(change)) files.set(change.path, change.kind);
  }
  return files;
}

/** The lines of two texts that differ, as one block: where it starts, and how many lines it is in each. */
export function block(old: string[], next: string[]): { start: number; removed: number; added: number } {
  let start = 0;
  while (start < old.length && start < next.length && old[start] === next[start]) start++;
  let end = 0;
  while (end < old.length - start && end < next.length - start && old[old.length - 1 - end] === next[next.length - 1 - end]) end++;
  return { start, removed: old.length - start - end, added: next.length - start - end };
}

/**
 * Where the caret goes when the text under it is replaced: on its line when
 * the change is below it, with its line when the change is above it, and at
 * the start of the change when its own line was replaced. Lines count from 0.
 */
export function caretAfter(old: string[], next: string[], line: number): number {
  const { start, removed, added } = block(old, next);
  if (line < start) return line;
  if (line >= start + removed) return line + added - removed;
  return Math.min(start + Math.max(added - 1, 0), Math.max(next.length - 1, 0), line);
}

const escape = (text: string) => text.replace(/[&<>"]/g, c => (c === "&" ? "&amp;" : c === "<" ? "&lt;" : c === ">" ? "&gt;" : "&quot;"));

/** The words of the panel, as the page description gives them (web/editor.axiom, `activity`). */
export type Words = Pick<typeof DEFAULTS.activity, "agents" | "changes" | "nobody" | "nothing" | "unnamed" | "tooMany" | "earlier">;

/** How many changes the panel shows. */
const SHOWN = 12;

const where = (path: string, line: number | null) => `${path.slice(path.lastIndexOf("/") + 1)}${line ? `:${line}` : ""}`;

/**
 * The panel as a text: the agents under the person each works for, then the
 * newest changes. A row that names a file the editor shows (`shown`) is a
 * button that opens it; an agent may be on a file it does not show.
 */
export function panelHtml(feed: Feed, mine: (change: Change) => boolean, shown: (path: string) => boolean = () => true, words: Words = DEFAULTS.activity): string {
  const owners = new Map<string, Agent[]>();
  for (const agent of feed.agents) owners.set(agent.for, [...(owners.get(agent.for) ?? []), agent]);
  let html = `<h2>${escape(words.agents)}<span class="count">${feed.agents.length || ""}</span></h2>`;
  if (!feed.agents.length) html += `<p class="none">${escape(words.nobody)}</p>`;
  for (const [owner, agents] of [...owners].sort(([a], [b]) => (a === "" ? 1 : b === "" ? -1 : a.localeCompare(b)))) {
    html += `<h3>${escape(owner || words.unnamed)}</h3>`;
    for (const agent of agents) {
      const heard = ago(feed.now - agent.heard);
      const title = `${agent.name} said this ${heard === "now" ? "just now" : `${heard} ago`}. Nothing checks what an agent says.`;
      const body = `<span class="who">${escape(agent.name)}</span><span class="when">${heard}</span>`
        + (agent.doing ? `<span class="doing">${escape(agent.doing)}</span>` : "")
        + (agent.on ? `<span class="where">${escape(where(agent.on, agent.line))}</span>` : "");
      html += agent.on && shown(agent.on)
        ? `<button type="button" class="agent" data-path="${escape(agent.on)}" data-line="${agent.line ?? ""}" title="${escape(`${title}\n${agent.on}`)}">${body}</button>`
        : `<div class="agent" title="${escape(agent.on ? `${title}\n${agent.on}` : title)}">${body}</div>`;
    }
  }
  html += `<h2>${escape(words.changes)}</h2>`;
  if (!feed.watched) html += `<p class="none">${escape(words.tooMany)}</p>`;
  if (!feed.changes.length) html += `<p class="none">${escape(words.nothing)}</p>`;
  const newest = [...feed.changes].reverse();
  for (const change of newest.slice(0, SHOWN)) {
    const own = mine(change);
    const lines = change.kind === "changed" ? (change.last > change.first ? `lines ${change.first} to ${change.last}` : `line ${change.first}`) : change.kind;
    const title = `${change.path}\n${lines}, ${sizeOf(change)}\n${fromSaid(change, own)}`;
    const body = `<span class="path">${escape(where(change.path, null))}</span><span class="when">${ago(feed.now - change.at)}</span>`
      + `<span class="size">${escape(sizeOf(change))}</span><span class="from ${escape(change.via)}">${escape(fromOf(change, own))}</span>`;
    html += change.kind === "gone"
      ? `<div class="change gone" title="${escape(title)}">${body}</div>`
      : `<button type="button" class="change" data-path="${escape(change.path)}" data-line="${change.kind === "changed" ? change.first : ""}" title="${escape(title)}">${body}</button>`;
  }
  if (newest.length > SHOWN) html += `<p class="none">${newest.length - SHOWN} ${escape(words.earlier)}</p>`;
  return html;
}

/** The panel in the page: it draws what `panelHtml` gives and opens what a row names. */
export class Panel {
  private drawn = "";

  constructor(private readonly root: HTMLElement, open: (path: string, line: number | null) => void) {
    root.addEventListener("click", event => {
      const row = (event.target as Element | null)?.closest<HTMLElement>("button[data-path]");
      if (row) open(row.dataset.path!, Number(row.dataset.line) || null);
    });
  }

  show(feed: Feed, mine: (change: Change) => boolean, shown: (path: string) => boolean, words: Words): void {
    this.root.hidden = false;
    const html = panelHtml(feed, mine, shown, words);
    // The same text is not drawn again: a row under the pointer stays what it is.
    if (html === this.drawn) return;
    this.drawn = html;
    this.root.innerHTML = html;
  }

  hide(): void {
    this.root.hidden = true;
  }
}

/** The new files of some changes that are in the file list, other than `path`. */
export function newFiles(path: string, changes: Change[], files: string[]): string[] {
  return [...new Set(changes.filter(change => change.kind === "new" && change.path !== path && files.includes(change.path)).map(change => change.path))];
}

/**
 * Where the open file went when it is gone from the folder, as far as the
 * changes say: the one new file with its very text (a move), else the one new
 * file with its name (a move into another folder that also changed a line).
 * Null when that is not one file; `closest` can then look at the texts.
 */
export function movedTo(path: string, version: string, changes: Change[], files: string[]): string | null {
  if (!changes.some(change => change.path === path && change.kind === "gone")) return null;
  const fresh = newFiles(path, changes, files);
  const one = (found: string[]) => (found.length === 1 ? found[0] : null);
  const name = (file: string) => file.slice(file.lastIndexOf("/") + 1);
  const same = fresh.filter(file => changes.some(change => change.path === file && change.kind === "new" && change.version === version));
  if (same.length) return one(same);
  return one(fresh.filter(file => name(file) === name(path)));
}

/** How much of two texts is the same lines, from 0 to 1: the lines they share over the lines of the longer one. Blank lines do not count. */
export function likeness(a: string, b: string): number {
  const lines = (text: string) => text.split("\n").map(line => line.trim()).filter(Boolean);
  const left = lines(a), right = lines(b);
  if (!left.length || !right.length) return 0;
  const counts = new Map<string, number>();
  for (const line of left) counts.set(line, (counts.get(line) ?? 0) + 1);
  let shared = 0;
  for (const line of right) {
    const n = counts.get(line) ?? 0;
    if (n > 0) { shared++; counts.set(line, n - 1); }
  }
  return shared / Math.max(left.length, right.length);
}

/**
 * The new file that is the open one moved and changed: the one that shares at
 * least half its lines with it, clearly more than any other. Null otherwise.
 */
export function closest(text: string, candidates: { path: string; text: string }[]): string | null {
  const ranked = candidates.map(c => ({ path: c.path, score: likeness(text, c.text) })).sort((a, b) => b.score - a.score);
  const [best, next] = ranked;
  if (!best || best.score < 0.5) return null;
  return next && next.score > best.score - 0.2 ? null : best.path;
}
