/** The Axiom editor: one file, shown nested (braces) and as a stream (lines). */
import { EMPTY, Panel, caretAfter, closest, freshFiles, freshLines, merge, movedTo, newFiles, type Change, type Feed, type Fresh, type Report } from "./activity.js";
import { lineIndex } from "./notation-map.js";
import { FlowEditor } from "./flow-editor.js";
import { flowWays } from "./flow-data.js";
import { mountLive, type LiveSession } from "./live.js";
import { keepPlayground } from "./live-policy.js";
import { createHostBridge } from "./host-bridge.js";
import { coreVersion, checkAll, valueAt, drawnAt, signsOf, type Sign, docsOf, draftView, hierarchyOf, type Hierarchy, type Held, type PartWays, type PreviewRoot, type Way, waysOf, iconSvg, previewOf, pressOf, renderShownOf, loadCore, routesOf, solidsOf, sourceImports, stampOf, standsIn, translate, through, notationsFrom, type Finding, type Shown, type Surface } from "./core.js";
import { Frames, beside, frameDocument, paint as paintColours, renderDocument, rowHtml, shapeOf, themeOf, written, type Embed, type Span } from "./embeds.js";
import { OpenImports, isLibrary, sourceUri, type ImportedSource } from "./source-dependencies.js";
import { scriptOf } from "./jsx.js";
import { LAYOUT_KEY, clamp, readLayout, writeLayout, wireSash, type Part } from "./layout.js";
import { TabBar, TabSet, tabsKey } from "./tabs.js";
import { FileList, fileIcon } from "./files.js";
import { FileSearch, readFile as readImported } from "./file-search.js";
import { Diagram, type Hooks as ArchHooks } from "./hierarchy.js";
import { UiPreview, withSheets } from "./ui.js";
import { Docs } from "./docs.js";
import { FileOrder } from "./standing.js";
import { documentOf, type Section } from "./around.js";
import { classOf, setInk, setPalette, fileAt, overlaid, shift, shiftSpans, stepFrom, type FileLink, type Foreign, type Mark, type Marked, type InlineLabel, type Name, type Step } from "./highlight.js";
import { Trace } from "./trace.js";
import { Model } from "./model.js";
import { ModelEmbeds } from "./model-embeds.js";
import { applyLook, DEFAULTS, labelled, PAGE_FILE, readPage, refusal, type Page } from "./page.js";
import { shortStatus } from "./status.js";
import { matchCommands, type Command } from "./commands.js";
import { ContextMenu, MENUS, ask as askPerson, blockAt, entriesOf, partOf, type Where } from "./menu.js";
import { lineOffset, matchAt, matchesOf, nextMatch, replaceAll } from "./find.js";
import { deleteLines, duplicateLines, indent, moveLines, newline, outdent, toggleComment, type Change as Edit } from "./lines.js";
import { draw, fieldEnd, flowsOf, holding, nest, tree, type Flows } from "./picture.js";
import { loadSettings, saveSettings, type Settings } from "./settings.js";
import { View, type Row } from "./view.js";
import { Vim } from "./vim.js";
import { startingArrangement, type Arrangement, type Side } from "./arrangement.js";
import * as Rooms from "./room.js";
import { drawingOf, svgAddress } from "./filedrawn.js";
import { RoomView, type Zone } from "./roomview.js";
import { choiceAt, crumb, focusOf, ghostAt, ghostLines, ghostsOf, memberOf, members, wires, type GhostLine } from "./wires.js";
import { parameterAt, solidAt, type Solids } from "./solid.js";

type Mode = Surface | "both";
/** The kinds of status; `locked` is a file the page shows and does not write. */
type StatusKind = "ok" | "busy" | "error" | "info" | "locked";
const STATUS_ICONS: Record<StatusKind, string> = { ok: "ok", busy: "saving", error: "problem", info: "ok", locked: "locked" };
/** The icon of each kind of finding, in the list below the text. */
const SEVERITY_ICONS: Record<string, string> = { error: "problem", warning: "caution", information: "hint" };
/** The kind of a finding as the page draws it: error, warning or information. */
const severityOf = (f: Finding) => (f.severity === "error" || f.severity === "warning" ? f.severity : "information");
/** The icon of each view, in the switch and on the title of its pane. */
const VIEW_ICONS: Record<Mode, string> = { braces: "nested", indent: "indented", lines: "stream", both: "both" };
/** The icon of each arrangement of text and picture, in the settings. */
const ARRANGEMENT_ICONS: Record<Arrangement, string> = { beside: "beside", below: "below", tabs: "tabs" };
/** The views that are another form of the nested text. */
type Beside = Exclude<Surface, "braces">;
const isBeside = (name: unknown): name is Beside => name === "indent" || name === "lines";

interface Pane {
  surface: Surface;
  root: HTMLElement;
  input: HTMLTextAreaElement;
  /** The rows that show the text, with the caret and the selection (view.ts). */
  view: View;
  vim: Vim;
  /** The lines that are not in the text yet: the cases still missing (wires.ts). */
  ghostLines: GhostLine[];
  /** The focus that is drawn: its level and the part the caret is in. */
  focusKey: string;
  cadKey: string;
  list: HTMLElement;
  badge: HTMLElement;
  /** Where each line of the stored text is in this pane's text. */
  map: (Shown | null)[];
  findings: Finding[];
  /** Where the states of the text go: wired, open, and the state of each part (core.ts, routeMarks). */
  routes: Finding[];
  /** The member whose route is lit: the one at the caret. */
  here: string;
  /** The declarations of the text, for the picture (picture.ts). */
  outline: Finding[];
  /** The text in this pane reads and has no error: it matches what is saved. */
  valid: boolean;
  /** What every word of `marksText` is, as the core says it; shown shifted onto newer text until it reads again. */
  marks: Mark[];
  marksText: string;
  palette: Map<number, string>;
  previews: InlineLabel[];
  /** The parts of `marksText` in a language the core does not colour: their colours are guessed (highlight.ts). */
  languages: Foreign[];
  /** The declarations the names of `marksText` point at, and the card and cables of the one pointed at (trace.ts). */
  names: Name[];
  /** The paths the imports of `marksText` name, and the files they read: Cmd/Ctrl and a click open one (trace.ts). */
  files: FileLink[];
  trace: Trace;
  /** The findings of each line, for the message on hover. */
  notes: Map<number, Finding[]>;
  /** What the text asks to be shown, with the place of each value in `text`: this pane's text when it was last read. */
  embeds: { text: string; items: PaneEmbed[] };
  /** The frames of the embeds a destination writes out (embeds.ts). */
  frames: Frames;
  /** The documents of the frames of the rows, last drawn: a hover adds its own beside them. */
  documents: Map<string, string>;
  /** Where the pointer rests while a value is shown, and in which text: drawn anew, the same text shows it again. */
  hoverAt: { offset: number; box: DOMRect; text: string } | null;
  /** The hover wrote a value: it is shown again after the text is drawn anew. */
  rehover: { offset: number; box: DOMRect; text: string } | null;
  /** When the hover last wrote: the caret it moves may scroll the view, and the value stays all the same. */
  wroteAt: number;
}

/** The value shown on hover in a pane, and its fields: `value` is where each stands in the pane's text. */
interface PaneEmbed { embed: Embed; key: string; value: Span | null }

const element = <T extends HTMLElement>(selector: string): T => {
  const found = document.querySelector<T>(selector);
  if (!found) throw new Error(`Missing ${selector}`);
  return found;
};

let notifyHostState: () => void = () => {};
/** A check that waits for typing to rest (see `typed`): how long the last took, and the one waiting. */
const SLOW = 50, QUIET = 180;
let checkTook = 0;
let pendingEdit: { p: Pane; timer: number } | null = null;
/** The text the findings, routes and outline of a pane stand for, once moved along without a check. */
const spansText = new WeakMap<Pane, string>();
const state = {
  /** The playground is open: a text of the person's own that belongs to no file. */
  play: false,
  path: "",
  version: "",
  /** The last valid stored text. */
  stored: "",
  /** The stored text the server has. */
  saved: "",
  /** The stored text as the file gave it when it was opened: until it differs, the person has written nothing. */
  opened: "",
  readOnly: false,
  /** The open file is a draft: edited and saved as written, neither translated nor formatted. */
  draft: false,
  /** The open file is code in another language: edited and saved as written, never read as Axiom (serve.rs `is_code`). */
  code: false,
  conflict: false,
  mode: "braces" as Mode,
  active: "braces" as Surface,
  /** The other form of the text that follows the nested one: the one last chosen, and the one beside it. */
  beside: "lines" as Beside,
  saveTimer: 0,
  saving: Promise.resolve(),
};

const status = element<HTMLElement>("#status");
const fileName = element<HTMLElement>("#file-name");
const filter = element<HTMLInputElement>("#filter");
const search = new FileSearch(readImported, path => !state.play && path === state.path ? state.stored : order.text(path));
const list = new FileList(element<HTMLElement>("#files"), async (path, query) => {
  if (state.play || path !== state.path) await open(path);
  else if (roomPark.contains(workbench)) setSide("text");
  if (!query || state.play || path !== state.path) return;
  // The displayed form can differ from the text read from disk.
  const p = document.body.classList.contains("no-stream") ? panes.braces : panes[state.mode === "both" ? state.active : state.mode];
  const hit = query.match(p.input.value);
  if (hit) reveal(p, hit.start, hit.end);
}, search);

/** What happens in the folder beside this page: what agents say they do, and the files that changed (activity.ts). */
let feed: Feed = EMPTY;
/** The versions this page wrote itself: a change that gave one of them is the person's own. */
const own = new Set<string>();
const mine = (change: Change) => change.via === "editor" && own.has(change.version);
/** Per file, the last change the person has written over: the lines of the changes up to it are not news any more. */
const seenUpTo = new Map<string, number>();
/** The lines of the open file someone else wrote a moment ago, for the stored text they are lines of. */
let lit: { path: string; stored: string; lines: Fresh[] } = { path: "", stored: "", lines: [] };
let litKey = "";

/** The page as it is described: by the served folder's web/editor.axiom, else by the copy the binary carries. */
let described: Page = DEFAULTS;
/** The page in use: `described`, or what the open text describes while it is a valid page description. */
let page: Page = DEFAULTS;

/** What others do in the open file, in the lines of one pane: the lines written a moment ago, and what agents say there. */
function besideIn(p: Pane): { fresh: Set<number>; said: Map<number, string[]> } {
  const fresh = new Set<number>(), said = new Map<number, string[]>();
  if (state.play || !p.valid) return { fresh, said };
  // A line of the stored text, counted from 1, as a line of this pane. A text that is not translated is shown as it is.
  const plain = state.draft || (state.readOnly && !readable(state.path));
  const lineOf = (line: number) => (plain ? (p.surface === panes.braces.surface ? line - 1 : undefined) : p.map[line - 1]?.line);
  if (lit.path === state.path && lit.stored === state.stored) {
    for (const range of lit.lines) {
      for (let line = range.first; line <= range.last; line++) {
        const at = lineOf(line);
        if (at !== undefined) fresh.add(at);
      }
    }
  }
  for (const agent of feed.agents) {
    if (agent.on !== state.path || !agent.line) continue;
    const at = lineOf(agent.line);
    if (at !== undefined) said.set(at, [...(said.get(at) ?? []), agent.doing ? `${agent.name}: ${agent.doing}` : agent.name]);
  }
  return { fresh, said };
}

/** Works out which lines of the open file are fresh; true when that, or what agents say in it, is not what is drawn. */
function light(): boolean {
  const changes = feed.changes.filter(change => change.path === state.path);
  const newest = changes[changes.length - 1];
  const upTo = seenUpTo.get(state.path) ?? 0;
  // The lines of a change are lines of the text on disk: they are shown while this page holds that text.
  const known = !state.play && newest !== undefined && newest.version === state.version && state.stored === state.saved;
  const lines = known ? freshLines(feed.changes, state.path, feed.now, page.activity.freshLines * 1000, change => mine(change) || change.seq <= upTo) : [];
  lit = { path: state.path, stored: state.stored, lines };
  const key = JSON.stringify([state.path, lines.map(range => [range.first, range.last]),
    feed.agents.filter(agent => agent.on === state.path).map(agent => [agent.name, agent.doing, agent.line])]);
  const changed = key !== litKey;
  litKey = key;
  return changed;
}

/** Draws everything that comes from the description: the look, the words, the file list. */
function usePage(next: Page): void {
  page = next;
  applyLook(page);
  const { words, views, sidebar } = page;
  const filesToggle = element<HTMLElement>("#files-toggle");
  labelled(filesToggle, "files", "");
  filesToggle.setAttribute("aria-label", words.files);
  filesToggle.title = `${words.files} (${shortcut(page.keys.toggleFiles)})`;
  const copy = element<HTMLElement>("#copy-link");
  labelled(copy, "link", "");
  copy.setAttribute("aria-label", words.copyLink);
  copy.title = `${words.copyLink}: a link that carries the playground text`;
  labelled(settingsButton, "settings", "");
  settingsButton.setAttribute("aria-label", words.settings);
  settingsButton.title = `${words.settings} (${shortcut(page.keys.settings)})`;
  labelled(newFileButton, "newFile", "");
  newFileButton.setAttribute("aria-label", words.newFile);
  newFileButton.title = `${words.newFile} (${shortcut("n")})`;
  labelled(pictureToggle, "picture", "");
  pictureToggle.setAttribute("aria-label", words.picture);
  pictureToggle.title = `${words.picture}: views of this file (${shortcut(page.keys.picture)})`;
  labelled(element<HTMLElement>("#reload"), "reload", "Reload");
  labelled(element<HTMLElement>("label.filter"), "search", "");
  element<HTMLElement>("nav").setAttribute("aria-label", words.files);
  showFileName();
  for (const p of Object.values(panes)) labelled(p.root.querySelector(".title .name")!, VIEW_ICONS[p.surface], views[p.surface]);
  for (const head of document.querySelectorAll<HTMLElement>(".findings-head")) headWords(head, words.findings);
  headWords(element<HTMLElement>("#activity-head"), words.activity);
  tabBar.closeWord = words.closeTab;
  tabBar.draw(tabSet);
  setStatus(status.dataset.text ?? "", (status.className || "info") as StatusKind, status.dataset.short || undefined);
  filter.hidden = sidebar.filter !== "on";
  filter.parentElement!.hidden = filter.hidden;
  filter.placeholder = sidebar.filterHint;
  list.setOptions(sidebar);
  useSettings();
}

/**
 * The status bar (2026-12-11): the
 * problems of the open file, the caret, the language, the branch; the state
 * of the file (`#status`) stands at its end. Drawn at the next frame after
 * anything it says changed.
 */
let branchName = "";
let statusBarFrame = 0;
const LANGUAGES: Record<string, string> = {
  axiom: "Axiom", ax: "Axiom", pseudo: "Axiom", ts: "TypeScript", tsx: "TypeScript", js: "JavaScript", mjs: "JavaScript",
  cjs: "JavaScript", jsx: "JSX", rs: "Rust", c: "C", h: "C", cpp: "C++", hpp: "C++", cc: "C++", go: "Go", swift: "Swift", css: "CSS",
  html: "HTML", json: "JSON", toml: "TOML", yaml: "YAML", yml: "YAML", nix: "Nix", sh: "Shell", lean: "Lean", tex: "LaTeX",
  md: "Markdown", markdown: "Markdown", mdx: "MDX", svg: "SVG", txt: "Text", py: "Python",
};
function languageOf(path: string): string {
  if (state.play || !path) return "Axiom";
  const name = path.split("/").pop() ?? path, dot = name.lastIndexOf(".");
  if (dot <= 0) return state.code ? "Text" : "Axiom";
  const ending = name.slice(dot + 1).toLowerCase();
  return LANGUAGES[ending] ?? ending.toUpperCase();
}
function statusBarSoon(): void {
  if (statusBarFrame) return;
  statusBarFrame = requestAnimationFrame(() => { statusBarFrame = 0; drawStatusBar(); });
}
function drawStatusBar(): void {
  const p = panes[state.active];
  const errors = p.findings.filter(f => f.severity === "error").length;
  const warnings = p.findings.filter(f => f.severity === "warning").length;
  const others = p.findings.length - errors - warnings;
  const problems = element<HTMLButtonElement>("#problems");
  const parts: Node[] = [];
  const count = (name: string, n: number, kind: string, word: string) => {
    const item = document.createElement("span");
    item.className = `tally ${kind}`;
    labelled(item, name, String(n));
    item.setAttribute("aria-label", `${n} ${word}${n === 1 ? "" : "s"}`);
    parts.push(item);
  };
  count("problem", errors, "error", "error");
  count("caution", warnings, "warning", "warning");
  if (others) count("hint", others, "info", "note");
  problems.replaceChildren(...parts);
  problems.title = `Problems: ${errors} error${errors === 1 ? "" : "s"}, ${warnings} warning${warnings === 1 ? "" : "s"}${others ? `, ${others} note${others === 1 ? "" : "s"}` : ""}. A press opens the findings.`;
  const starts = lineStarts(p.input.value), from = p.input.selectionStart, to = p.input.selectionEnd;
  const [line, column] = position(starts, p.input.selectionDirection === "backward" ? from : to);
  const chosen = Math.abs(to - from);
  element<HTMLElement>("#caret").textContent = `Ln ${line + 1}, Col ${column + 1}${chosen ? ` (${chosen} selected)` : ""}`;
  element<HTMLElement>("#language").textContent = languageOf(state.path);
  roomView.marks();
  const branch = element<HTMLElement>("#branch");
  branch.hidden = !branchName;
  if (branchName) { labelled(branch, "branch", branchName); branch.title = `Checked out on ${branchName}`; }
}
/** The findings of the open file, shown: their part opens and the first is focused. */
function showProblems(): void {
  setCollapsed("findings", false);
  panes[state.active].root.querySelector<HTMLElement>(".findings button")?.focus();
}

/** A shortcut as this machine writes it. */
const MAC = /Mac|iPhone|iPad/.test(navigator.platform);
const shortcut = (key: string) => `${MAC ? "⌘" : "Ctrl+"}${key.toUpperCase()}`;

/**
 * Where the open file stands, under its tab: a step for each folder, which
 * shows it in the files, and the file's name (2026-12-11).
 */
const crumbs = element<HTMLElement>(".workbench .crumbs");
function showCrumbs(): void {
  const path = state.play ? "" : state.path;
  crumbs.hidden = !path;
  if (!path) { crumbs.replaceChildren(); return; }
  const parts = path.split("/"), steps: Node[] = [];
  parts.forEach((part, i) => {
    if (i) {
      const between = document.createElement("span");
      between.className = "between";
      between.textContent = "›";
      between.setAttribute("aria-hidden", "true");
      steps.push(between);
    }
    if (i === parts.length - 1) {
      const name = document.createElement("span");
      name.className = "crumb-file";
      name.textContent = part;
      steps.push(name);
      return;
    }
    const folder = parts.slice(0, i + 1).join("/");
    const step = document.createElement("button");
    step.type = "button";
    step.className = "crumb";
    step.textContent = part;
    step.title = `Show ${folder} in the files`;
    step.addEventListener("click", () => { setFilesHidden(false); list.reveal(folder, true); });
    steps.push(step);
  });
  crumbs.replaceChildren(...steps);
  crumbs.title = path;
}

/** The open file in the bar: its folder quiet, its name plain; the playground by its word. */
function showFileName(): void {
  showCrumbs();
  notifyHostState();
  // While a file is open its tab names it; the bar names it only in the playground or without tabs (web/style.axiom).
  document.body.classList.toggle("playing", state.play && !shownLive);
  const path = state.play ? "" : state.path;
  const cut = path.lastIndexOf("/") + 1;
  const folder = document.createElement("span");
  folder.className = "folder";
  folder.textContent = path.slice(0, cut);
  const name = document.createElement("span");
  name.className = "name";
  name.textContent = shownLive ? liveName() : state.play ? page.words.playground : path.slice(cut) || "Axiom";
  fileName.replaceChildren(folder, name);
  fileName.title = shownLive ? liveName() : path;
}

/** Follows the open text while it is a valid description of the page; otherwise the described page stays. */
function followPage(text: string, keep: boolean): void {
  const next = readPage(text);
  if (!next && refusal) setStatus(`The page keeps its look: ${refusal}.`, "error");
  if (next && keep) described = next;
  const wanted = next ?? described;
  if (wanted !== page) usePage(wanted);
}
const pictureToggle = element<HTMLButtonElement>("#picture-toggle");
const boxes = element<HTMLElement>(".picture .boxes");

/** The picture is shown: as a panel to the right of the text. */
let pictureShown = false;
/** How the text and the picture stand (web/src/arrangement.ts), and which is in front when one stands at a time. */
let arrangement: Arrangement = "beside";

/** The decisions of the stored text, kept until it changes: the picture is drawn on every move of the caret. */
let pictured: { text: string; flows: Flows } = { text: "\u0000", flows: { flows: new Map(), choices: new Map() } };

/** What the picture shows: the text as boxes, one function as a workflow that can be changed by hand, a solid, the instances as an architecture diagram, or the structure of components drawn (docs/sketch/47-components.axiom). */
type PictureKind = "boxes" | "flow" | "model" | "hierarchy" | "ui" | "docs" | "file";
const PICTURE_KINDS: PictureKind[] = ["boxes", "flow", "model", "hierarchy", "ui", "docs", "file"];
const pictureKindOf = (name: string | null | undefined): PictureKind => PICTURE_KINDS.find(kind => kind === name) ?? PICTURE_KINDS[0];
let pictureKind: PictureKind = PICTURE_KINDS[0];

const fileRoot = document.createElement("div");
fileRoot.className = "file-flow";
let fileFlow: Diagram | null = null;
const canvas = new FlowEditor(element<HTMLElement>(".picture .canvas"), {
  file: { root: fileRoot, draw: () => drawFileFlow() },
  text: () => panes.braces.input.value,
  change: patch => {
    if (state.readOnly) return;
    // The stored form is what is changed: it has to be on the page.
    if (!nestedShown()) setMode("braces");
    const input = panes.braces.input;
    input.setSelectionRange(patch.start, patch.end);
    input.focus({ preventScroll: true });
    if (patch.text === "") document.execCommand("delete"); else document.execCommand("insertText", false, patch.text);
    drawPicture();
  },
  reveal: (start, end) => {
    if (!nestedShown()) setMode("braces");
    reveal(panes.braces, start, end);
    drawPicture();
  },
  locked: () => state.readOnly,
  name: () => uri(),
  kept: key => { try { return localStorage.getItem(key); } catch { return null; } },
  keep: (key, value) => {
    try { if (value === null) localStorage.removeItem(key); else localStorage.setItem(key, value); } catch { /* storage is optional */ }
  },
});

function drawCanvas(): void {
  const input = panes.braces.input;
  const active = panes[state.active];
  const caret = nestedShown() ? input.selectionStart : storedPlace(active, active.input.selectionStart, input.value);
  canvas.show(caret ?? -1, besideOpen(), heldSettings(input.value));
}

/** Inline SVGs are cached by source, not caret position. */
let iconPreviews = { uri: "", text: "", byName: new Map<string, {url?: string; error?: string}>() };
function iconPreview(file: string, text: string, name: string) {
  if (iconPreviews.uri !== file || iconPreviews.text !== text) {
    iconPreviews = {uri: file, text, byName: new Map()};
  }
  const old = iconPreviews.byName.get(name);
  if (old) return old;
  if (iconPreviews.byName.size >= 16) return {error: "This file exceeds the inline icon preview limit."};
  let result: {url?: string; error?: string};
  try {
    result = {url: "data:image/svg+xml," + encodeURIComponent(iconSvg(file, text, name))};
  } catch (error) {
    result = {error: String(error).replace(/^Error: Axiom core: /, "")};
  }
  iconPreviews.byName.set(name, result);
  return result;
}

/** The solids of the stored text, kept until it changes. */
let shaped: { text: string; found: Solids } = { text: "\u0000", found: { solids: [], sources: [] } };

/** The solids of the text, drawn (web/src/model.ts). A click on a face selects the text of its shape. */
const revealSolid = (start: number, end: number) => {
  if (!nestedShown()) setMode("braces", false);
  reveal(panes.braces, start, end);
};
const model = new Model(element<HTMLElement>(".picture .model"), { reveal: revealSolid });
const modelEmbeds = new ModelEmbeds(revealSolid, (text, field, written) => {
  const p = panes.braces;
  if (state.readOnly || p.input.value !== text) return;
  // The hover stays where it is, with the new size.
  p.rehover = p.hoverAt;
  p.wroteAt = performance.now();
  insert(p, written, field.value_start, field.value_end);
}, text => solidsOf(uri(), text));

function shapesFor(stored: string): Solids {
  if (stored !== shaped.text) {
    let found: Solids = { solids: [], sources: [] };
    try { found = solidsOf(uri(), stored); } catch { /* a text that does not read has no solid to show */ }
    shaped = { text: stored, found };
  }
  return shaped.found;
}

function drawModel(): void {
  const input = panes.braces.input;
  model.show(shapesFor(input.value), nestedShown() ? input.selectionStart : -1);
}

/**
 * The architecture diagram (web/src/hierarchy.ts): the instances of the open
 * file and of every file the page reads beside it, kept until one of them
 * changes. A box of the open file selects its text; a box of another file
 * is chosen in the diagram, and its file is opened from the strip under it.
 */
let diagrammed: { key: string; found: ReturnType<typeof hierarchyOf> } = { key: "\u0000", found: { around: [], parts: [], links: [], cut: false, operations: [] } };
const archHooks: ArchHooks = {
  pick: part => {
    if (part.uri !== uri()) return;
    if (!nestedShown()) setMode("braces", false);
    reveal(panes.braces, part.start, part.start);
  },
  open: part => {
    if (part.uri === uri()) { reveal(panes.braces, part.start, part.start); return; }
    const path = decodeURIComponent(new URL(part.uri).pathname).replace(/^\//, "");
    const text = besideOpen().find(source => source.uri === part.uri)?.text;
    void openAt(path, text === undefined ? null : text.slice(0, part.start).split("\n").length);
  },
  kept: key => { try { return localStorage.getItem(key); } catch { return null; } },
  keep: (key, value) => {
    try { if (value === null) localStorage.removeItem(key); else localStorage.setItem(key, value); } catch { /* storage is optional */ }
  },
  // A face is drawn as an embed is (docs/sketch/45-hierarchy.axiom, point 7):
  // what a destination wrote, or the component of a .jsx file, in a frame.
  face: part => {
    const embed = part.face;
    if (!embed) return null;
    const theme = themeOf(document.documentElement);
    if (embed.renderer) {
      const from = decodeURIComponent(new URL(embed.renderer_from ?? part.uri).pathname).replace(/^\//, "");
      const drawn = rendererOf(embed.renderer, from);
      return drawn && "script" in drawn ? renderDocument(embed, drawn.script, drawn.held, theme) : null;
    }
    const shape = shapeOf(embed);
    if (shape.kind === "frame") return frameDocument(embed, shape.html, theme);
    if (shape.kind === "text") return frameDocument(embed, `<div>${escapeHtml(shape.text)}</div>`, theme);
    return null;
  },
};
const diagram = new Diagram(element<HTMLElement>(".picture .hierarchy"), archHooks);

/** The boxes of the open file and the folder beside it, read again when a text changes. */
function diagrammedNow(): Hierarchy {
  const stored = panes.braces.input.value, beside = besideOpen();
  const key = [uri(), stored, ...beside.map(source => `${source.uri}\u0001${source.text}`)].join("\u0000");
  if (key !== diagrammed.key) {
    let found = diagrammed.found;
    try { found = hierarchyOf(uri(), stored, beside); } catch { found = { around: [], parts: [], links: [], cut: false, operations: [] }; }
    diagrammed = { key, found };
  }
  return diagrammed.found;
}

function drawHierarchy(): void {
  const found = diagrammedNow(), input = panes.braces.input;
  diagram.show(found, nestedShown() ? { uri: uri(), at: input.selectionStart } : null);
}

function drawFileFlow(): void {
  fileFlow ??= new Diagram(fileRoot, {
    ...archHooks,
    reach: (start, end) => {
      canvas.stay();
      if (!nestedShown()) setMode("braces", false);
      reveal(panes.braces, start, end);
    },
    workflow: path => canvas.openFlow(path),
  }, { operations: true });
  const found = diagrammedNow(), input = panes.braces.input;
  fileFlow.show(found, nestedShown() ? { uri: uri(), at: input.selectionStart } : null);
}

/**
 * The UI preview (web/src/ui.ts): the instance at the top of the open file
 * that holds the caret, drawn by what draws its type through the
 * core, with the files the page reads beside it. Asked again when the text,
 * the files beside it or the instance at the caret change.
 */
let previewed: { key: string; found: ReturnType<typeof previewOf>; frames: Frame[] } = { key: "\u0000", found: { roots: [], chosen: null, embed: null }, frames: [] };
/** A part at the top of the file and the page its way draws: one frame of the canvas (web/src/ui.ts). */
type Frame = { root: PreviewRoot; embed: ReturnType<typeof previewOf>["embed"] };
const uiPreview = new UiPreview(element<HTMLElement>(".picture .ui"), {
  pick: root => {
    if (!nestedShown()) setMode("braces", false);
    reveal(panes.braces, root.start, root.start);
    drawPicture();
  },
  kept: key => { try { return localStorage.getItem(key); } catch { return null; } },
  keep: (key, value) => {
    try { if (value === null) localStorage.removeItem(key); else localStorage.setItem(key, value); } catch { /* storage is optional */ }
  },
  dress: html => state.play ? html : withSheets(html, state.path, sheetOf),
  event: (at, event, given) => press(at, event, given),
  menu: (x, y, path, root) => uiMenu(x, y, path, root),
});

/**
 * What the structure of the preview holds after the events pressed in it
 * (docs/sketch/62-events.axiom): the values of the file as they are now, for
 * the file they were pressed in. A value goes back to what the file writes
 * when the line that declares it changes. Nothing is written into the file.
 */
let pressed: { uri: string; state: Held[]; lines: Map<string, string> } = { uri: "", state: [], lines: new Map() };

/** The line that declares each value at the top of a text: `count: Number = 0`. */
function declaredLines(text: string): Map<string, string> {
  const lines = new Map<string, string>();
  for (const line of text.split("\n")) {
    const found = /^([A-Za-z_][\w]*)\s*(?::[^=]*)?=/.exec(line);
    if (found) lines.set(found[1], line);
  }
  return lines;
}

/** The values the preview draws with: those pressed, for this file, whose line is as it was. */
function heldState(text: string): Held[] {
  if (pressed.uri !== uri()) return [];
  const now = declaredLines(text);
  return pressed.state.filter(held => now.get(held.name) === pressed.lines.get(held.name));
}

function press(at: string, event: string, given?: string): void {
  const text = panes.braces.input.value;
  const found = pressOf(uri(), text, besideOpen(), at, event, heldState(text), given);
  if ("error" in found) {
    setStatus(found.error, "error");
    return;
  }
  pressed = { uri: uri(), state: found.state, lines: declaredLines(text) };
  drawUi();
}

/**
 * The style sheets a drawn page links to, read from the folder: the frame
 * has no network. A sheet `x.css` beside which the folder has `x.axiom` is
 * written from that file at every change, as `axiom render x.axiom` writes
 * it (docs/sketch/52-css.axiom): the look written in Axiom is seen as it is
 * written, without writing the CSS file first. A text read is kept until the
 * folder says the file changed (`poll`); null is a file that cannot be read.
 */
const sheets = new Map<string, string | null>();
const askingSheets = new Set<string>();
const writtenSheets = new Map<string, { text: string; css: string | undefined }>();

function sheetOf(path: string): string | undefined {
  const source = path.replace(/\.css$/i, ".axiom");
  const written = source !== path && (files.includes(source) || state.path === source);
  const from = written ? source : path;
  if (!written && !files.includes(path)) return undefined;
  const text = state.path === from ? panes.braces.input.value : sheets.get(from);
  if (text === undefined) { readSheet(from); return undefined; }
  if (text === null) return undefined;
  if (!written) return text;
  const kept = writtenSheets.get(from);
  if (kept?.text === text) return kept.css;
  let css: string | undefined;
  try {
    const made = renderShownOf(new URL(from.split("/").map(encodeURIComponent).join("/"), "file:///").href, text);
    css = "error" in made ? undefined : made.text;
  } catch { css = undefined; }
  writtenSheets.set(from, { text, css });
  return css;
}

function readSheet(path: string): void {
  if (askingSheets.has(path)) return;
  askingSheets.add(path);
  void readImported(path).catch(() => undefined).then(text => {
    askingSheets.delete(path);
    sheets.set(path, text ?? null);
    if (pictureKind === "ui") drawUi();
  });
}

function drawUi(): void {
  const input = panes.braces.input, stored = input.value, beside = besideOpen();
  const at = nestedShown() ? input.selectionStart : 0;
  // The instance at the caret decides what is drawn (the first that ends at or after it): the key holds which one, not the caret itself.
  const roots = previewed.found.roots;
  const holder = roots.findIndex(root => at <= root.end);
  const held = heldState(stored);
  const key = [uri(), stored, String(holder), JSON.stringify(held), drawnWay, String(partAt(at)), ...beside.map(source => `${source.uri}\u0001${source.text}`)].join("\u0000");
  if (key !== previewed.key) {
    let found = previewed.found, frames: Frame[] = [];
    const settings = heldSettings(stored), way = drawnWay || undefined;
    try { found = previewOf(uri(), stored, beside, at, held, way, settings); } catch { found = { roots: [], chosen: null, embed: null }; }
    // Every other part at the top is a frame of the canvas too, beside the one at the caret (2026-12-10).
    // A way gives only the part at the caret: every part and its ways come from `waysOf`, each drawn by the way of the picture or its own first.
    const chosen = found.chosen === null ? null : found.roots[found.chosen] ?? null;
    let parts: PartWays[] = [];
    try { parts = waysOf(uri(), stored, beside, settings); } catch { /* the part at the caret is drawn alone */ }
    frames = parts.flatMap(({ part, ways }): Frame[] => {
      if (!part) return [];
      if (chosen && part.start === chosen.start) return [{ root: chosen, embed: found.embed }];
      const drawn = ways.find(w => w.name === way && w.by !== "editor") ?? ways.find(w => w.by !== "editor");
      if (!drawn) return [];
      try {
        const other = previewOf(uri(), stored, beside, part.start, held, drawn.name, settings);
        return [{ root: other.roots[other.chosen ?? 0] ?? part, embed: other.embed }];
      } catch { return []; }
    });
    if (chosen && !frames.some(f => f.root === chosen)) frames.push({ root: chosen, embed: found.embed });
    previewed = { key, found, frames };
  }
  const scheme = getComputedStyle(document.documentElement).colorScheme.includes("light") ? "light" : "dark";
  uiPreview.show(previewed.found, scheme, previewed.frames);
}

/**
 * The documentation of the open file as it reads (web/src/docs.ts): its
 * `doc` texts and its texts in Markdown, written out as HTML by the core;
 * a Markdown file whole (docs/sketch/53-languages.axiom).
 */
let documented: { key: string; found: ReturnType<typeof docsOf> } = { key: "\u0000", found: [] };
const docsView = new Docs(element<HTMLElement>(".picture .docs"), {
  reach: (start, end) => {
    if (!nestedShown()) setMode("braces", false);
    reveal(panes.braces, start, end);
  },
});
function drawDocs(): void {
  const input = panes.braces.input, stored = input.value, key = `${uri()}\u0000${stored}`;
  if (key !== documented.key) {
    let found = documented.found;
    try { found = docsOf(uri(), stored); } catch { found = []; }
    documented = { key, found };
  }
  const name = state.path.split("/").pop() ?? state.path;
  docsView.show(documented.found, nestedShown() ? input.selectionStart : -1, name);
}

/**
 * A file in SVG drawn whole, as a picture (docs/sketch/71-files-by-ending.axiom):
 * through an `<img>`, so nothing in it runs, loads or links.
 */
const fileView = element<HTMLElement>(".picture .file");
function drawFile(): void {
  const text = panes.braces.input.value, key = `${state.path}\u0000${text}`;
  if (fileView.dataset.key === key) return;
  fileView.dataset.key = key;
  if (!drawingOf(state.path)) { fileView.replaceChildren(nothingDrawn(state.path)); return; }
  const picture = document.createElement("img");
  picture.className = "file-picture";
  picture.alt = state.path.split("/").pop() ?? state.path;
  picture.addEventListener("error", () => {
    const said = document.createElement("p");
    said.className = "docs-empty";
    said.textContent = "This SVG does not draw: the text is not a picture a browser can read.";
    picture.replaceWith(said);
  });
  picture.src = svgAddress(text);
  fileView.replaceChildren(picture);
}

/**
 * What the picture says for a file it draws nothing of, instead of an empty
 * surface: what would appear here, and how to get it (2026-12-11).
 */
function nothingDrawn(path: string): HTMLElement {
  const said = document.createElement("div");
  said.className = "nothing-drawn";
  const name = path.split("/").pop() ?? path, dot = name.lastIndexOf(".");
  const head = document.createElement("p");
  head.className = "nothing-head";
  head.textContent = dot > 0 ? `Nothing to draw for a .${name.slice(dot + 1)} file.` : `Nothing to draw for ${name}.`;
  const how = document.createElement("p");
  how.textContent = "The picture draws an Axiom file as boxes, a workflow, its architecture, its docs or a UI; an SVG file as the image it is; a Markdown file as its page.";
  said.append(head, how);
  if (folderFiles.includes(UI_EXAMPLE)) {
    const example = document.createElement("button");
    example.type = "button";
    example.textContent = "Open the UI example";
    example.title = UI_EXAMPLE;
    example.addEventListener("click", () => { void openExample(); });
    said.append(example);
  }
  return said;
}

function cadFocus(p: Pane) {
  if (p.surface !== "braces") return {};
  const inModel = pictureShown && pictureKind === "model";
  const embeds = settings.embeds && p.embeds.text === p.input.value
    ? p.embeds.items.filter(item => item.embed.through === null && item.embed.value === null) : [];
  if (!inModel && !embeds.length) return {};
  const part = solidAt(shapesFor(p.input.value), p.input.selectionStart);
  if (!part || (!inModel && !embeds.some(item => item.embed.start === part.start))) return {};
  return { part, field: parameterAt(part, p.input.selectionStart) };
}

/**
 * The tabs of the picture are the ways that draw the part at the caret
 * (docs/sketch/63-ways.axiom): each destination and function that draws its
 * type, then the views of the editor that take it (lib/views.axiom). The way
 * a person chose stays chosen while the parts they go to have it.
 */
let chosenWay = "";
/** The way the picture draws with now, when it is a destination or a function: the UI preview draws with it. */
let drawnWay = "";
let partWays: { key: string; found: PartWays[] } = { key: "\u0000", found: [] };
const VIEW_KINDS: Record<string, PictureKind> = { boxes: "boxes", workflow: "flow", model: "model", architecture: "hierarchy", docs: "docs", svg: "file" };

/** The parts of the open text with their ways, read again when the text changes. */
function waysNow(): PartWays[] {
  // A file in a language that draws it whole: its one way (web/src/filedrawn.ts).
  const whole = state.code ? drawingOf(state.path) : null;
  if (whole) return [{ part: null, ways: [{ name: whole.way, by: "editor" }] }];
  const stored = panes.braces.input.value, beside = besideOpen();
  const key = [uri(), stored, ...beside.map(source => `${source.uri}\u0001${source.text}`)].join("\u0000");
  if (key !== partWays.key) {
    let found: PartWays[] = [];
    try { found = waysOf(uri(), stored, beside, heldSettings(stored)); } catch { found = []; }
    partWays = { key, found };
  }
  return partWays.found;
}

/** Which part the caret at `at` is in: the first that ends at or after it, else the last. */
function partAt(at: number): number {
  const found = waysNow();
  const index = found.findIndex(entry => entry.part && at <= entry.part.end);
  return index < 0 ? found.length - 1 : index;
}

/** The ways of the part at the caret, and the one drawn: the chosen one when it has it, else its first. */
function waysAtCaret(): { ways: Way[]; way: Way | null } {
  // Code in another language that no language draws whole: no view, the picture says so.
  if (state.code && !drawingOf(state.path)) return { ways: [], way: null };
  const at = nestedShown() ? panes.braces.input.selectionStart : 0;
  const ways = flowWays(waysNow()[partAt(at)]?.ways, state.code);
  return { ways, way: ways.find(way => way.name === chosenWay) ?? ways[0] ?? null };
}

/** The words of the views of the editor where their name is not enough. */
const EDITOR_WAYS: Record<string, string> = { svg: "Image", workflow: "Flow" };
/** A way as its tab says it: a view of the editor with a capital, a destination or a function as it is written. */
const wayLabel = (way: Way): string => (way.by === "editor" ? EDITOR_WAYS[way.name] ?? way.name.charAt(0).toUpperCase() + way.name.slice(1) : way.name);

/**
 * The parts a way that is not the editor's draws, and the one at the caret:
 * the picker beside the views (2026-12-11).
 */
function componentPicker(way: Way): HTMLElement | null {
  const found = waysNow(), here = found[partAt(nestedShown() ? panes.braces.input.selectionStart : 0)];
  const parts = found.filter(entry => entry.part && entry.ways.some(w => w.name === way.name));
  if (!parts.length) return null;
  const label = document.createElement("label");
  label.className = "component";
  label.append("Component");
  const pick = document.createElement("select");
  pick.setAttribute("aria-label", "Component");
  for (const [i, entry] of parts.entries()) {
    const option = document.createElement("option");
    option.value = String(i);
    option.textContent = entry.part!.name;
    option.selected = entry === here;
    pick.append(option);
  }
  pick.addEventListener("change", () => {
    const part = parts[Number(pick.value)]?.part;
    if (!part) return;
    const p = panes.braces;
    p.input.setSelectionRange(part.start, part.start);
    moved(p);
    showWays();
    drawPicture();
  });
  label.append(pick);
  return label;
}

/** The tabs for the ways at the caret; the picture draws with the one that is pressed. */
function showWays(): void {
  const { ways, way } = waysAtCaret();
  const kinds = element<HTMLElement>(".kinds");
  const drawn = way && way.by !== "editor";
  const parts = drawn ? waysNow().map(entry => entry.part?.name ?? "").join(",") + "@" + partAt(nestedShown() ? panes.braces.input.selectionStart : 0) : "";
  const said = ways.map(w => `${w.by}:${w.name}`).join(",") + "|" + (way?.name ?? "") + "|" + parts;
  if (kinds.dataset.ways !== said) {
    kinds.dataset.ways = said;
    // The views there are for the part at the caret, in one segment; beside them, for a view that draws a component, which one.
    const segment = document.createElement("div");
    segment.className = "ways";
    segment.setAttribute("role", "group");
    segment.setAttribute("aria-label", "View");
    segment.append(...ways.map(w => {
      const button = document.createElement("button");
      button.type = "button";
      button.dataset.way = w.name;
      button.dataset.by = w.by;
      button.textContent = wayLabel(w);
      button.title = w.by === "editor" ? "Drawn by the editor" : `Drawn by the ${w.by} ${w.name}`;
      button.setAttribute("aria-pressed", String(w.name === way?.name));
      button.addEventListener("click", () => chooseWay(w.name));
      return button;
    }));
    const picker = drawn && way ? componentPicker(way) : null;
    kinds.replaceChildren(segment, ...(picker ? [picker] : []));
  }
  const kind: PictureKind = way ? (way.by === "editor" ? VIEW_KINDS[way.name] ?? "boxes" : "ui") : state.code ? "file" : "boxes";
  kinds.hidden = !ways.length;
  drawnWay = way && way.by !== "editor" ? way.name : "";
  if (kind !== pictureKind) {
    pictureKind = kind;
    document.body.dataset.picture = kind;
  }
}

/** The files of the served folder, as the list last said. */
let folderFiles: string[] = [];
let folderDirectories: string[] = [];
const UI_EXAMPLE = "examples/ui/counter.axiom";

/** Opens the UI example with the caret in its part and the tab Html pressed. */
async function openExample(): Promise<void> {
  await open(UI_EXAMPLE);
  chooseWay("Html");
  const p = panes.braces, at = p.input.value.indexOf("Column Counter");
  p.input.focus();
  if (at >= 0) p.input.setSelectionRange(at + 7, at + 7);
  moved(p);
  showWays();
  drawPicture();
}

function chooseWay(name: string): void {
  chosenWay = name;
  try { localStorage.setItem("axiom-editor-way", name); } catch { /* storage is optional */ }
  showWays();
  render(panes.braces);
  if (state.active !== "braces") drawPicture();
}

/** How the text and the picture stand: where the picture's tab goes in the room (web/src/room.ts). */
function setArrangement(next: Arrangement, keep = true): void {
  arrangement = next;
  document.body.dataset.arrangement = next;
  if (document.body.classList.contains("settings-shown")) drawSettings();
  if (keep) { try { localStorage.setItem("axiom-editor-arrangement", next); } catch { /* storage is optional */ } }
  // The picture goes where the arrangement says (docs/sketch/67-panels.axiom, point 4).
  if (keep && Rooms.holding(room, Rooms.PICTURE)) {
    room = Rooms.placePicture(Rooms.closeEverywhere(room, Rooms.PICTURE), next);
    applyRoom();
  }
  requestAnimationFrame(() => drawPicture());
}

/**
 * Which of the text and the picture is in front of the group that holds the
 * picture with files (the tabs Text and Picture in the bar, shown only then).
 */
function setSide(next: Side): void {
  const group = Rooms.holding(room, Rooms.PICTURE);
  if (!group) return;
  if (next === "picture") room = Rooms.select(room, group.id, Rooms.PICTURE);
  else {
    const file = group.tabs.find(tab => tab === lastCurrent) ?? group.tabs.find(tab => Rooms.pathOf(tab) !== null);
    if (!file) return;
    room = Rooms.select(room, group.id, file);
    const path = Rooms.pathOf(file)!;
    if (path !== state.path || state.play) { applyRoom(); void open(path); return; }
  }
  applyRoom();
}

/** Draws the picture of the text in the active pane, with the box and the case at its caret lit. */
function drawPicture(): void {
  // While a check waits for typing to rest, the picture waits with it: it is drawn from the checked text.
  if (!pictureShown || pendingEdit) return;
  showWays();
  if (pictureKind === "flow") { drawCanvas(); return; }
  if (pictureKind === "model") { drawModel(); return; }
  if (pictureKind === "hierarchy") { drawHierarchy(); return; }
  if (pictureKind === "ui") { drawUi(); return; }
  if (pictureKind === "docs") { drawDocs(); return; }
  if (pictureKind === "file") { drawFile(); return; }
  const p = panes[state.active];
  const text = p.input.value;
  const root = nest(p.outline, text.length);
  const focused = document.activeElement === p.input;
  const here = focused ? holding(root, p.input.selectionStart) : null;
  // The cases are read from the nested form, whichever view is shown; their places are exact only there.
  const stored = panes.braces.input.value, exact = p.surface === "braces";
  if (stored !== pictured.text) {
    let flows: Flows = { flows: new Map(), choices: new Map() };
    try { flows = flowsOf(routesOf(uri(), stored), stored); } catch { /* a text that does not read has no decisions to show */ }
    pictured = { text: stored, flows };
  }
  const names = members(p.routes, text);
  draw(boxes, root, {
    surface: p.surface,
    flows: pictured.flows,
    about: node => {
      if (["project", "namespace", "component", "config"].includes(node.kind)) return "";
      // A set or an effect has nothing behind its name: its kind says what it is.
      if (node.kind === "set" || node.kind === "effect") return node.kind;
      // An instance says which type it is one of: the words before its name.
      // A target and the state that is say so before their type; `now Editor` alone is named `now`.
      const before = text.slice(text.lastIndexOf("\n", node.start - 1) + 1, node.start).trim();
      if (node.kind === "instance" || (before && (node.kind === "target" || node.kind === "now"))) return before;
      // A field a target states shows its step: what it is now and what it shall be.
      if (node.note && node.kind === "value") return node.note;
      const from = node.start + node.name.length, end = text.indexOf("\n", from);
      const line = text.slice(from, end < 0 ? text.length : end);
      // A comma ends a field like a line break: a value stops at the one outside every bracket and text.
      return (node.kind === "value" ? line.slice(0, fieldEnd(line)) : line).replace(/\s*!\s*\{\s*\}/, "").replace(/\s*=?\s*\{?\s*$/, "").replace(/^\s*:\s*/, "").replace(/->/g, "→").trim();
    },
    colour: name => names.get(name),
    lit: memberOf(p.here),
    here,
    caret: exact && focused ? p.input.selectionStart : -1,
    pick: (node, at) => {
      const to = exact && at >= 0 ? at : node.start;
      reveal(p, to, to);
      drawPicture();
    },
  });
}

/** Shows the picture where the arrangement says, or closes its tab (docs/sketch/67-panels.axiom). */
function setPicture(shown: boolean): void {
  room = shown ? Rooms.placePicture(room, arrangement) : Rooms.closeEverywhere(room, Rooms.PICTURE);
  applyRoom();
}

/** The picture is seen or not: its tab is in front of a group, or it is not. */
function pictureSeen(shown: boolean): void {
  pictureShown = shown;
  document.body.classList.toggle("picture-shown", shown);
  pictureToggle.setAttribute("aria-pressed", String(shown));
  try { localStorage.setItem("axiom-editor-picture", shown ? "on" : "off"); } catch { /* storage is optional */ }
  if (!shown) return;
  if (pictureKind === "model") render(panes.braces);
  if (pictureKind !== "model" || state.active !== "braces") requestAnimationFrame(() => drawPicture());
}

function pane(surface: Surface): Pane {
  const root = element<HTMLElement>(`.pane[data-surface="${surface}"]`);
  const input = root.querySelector("textarea")!;
  const made: Pane = {
    surface,
    root,
    input,
    view: new View(root.querySelector<HTMLElement>(".editor")!, input, {
      ghost: id => { const ghost = made.ghostLines[id]; if (ghost) completeGhost(made, ghost); },
      other: (path, line, col, y) => { void openInPlace(made, path, line, col, y); },
      head: path => toggleAround(path),
      moved: () => moved(made),
      hover: (offset, box) => hovered(made, offset, box),
      sign: path => toggleSign(made, path),
    }),
    vim: new Vim(input, () => showCaret(made)),
    ghostLines: [],
    focusKey: "",
    cadKey: "",
    list: root.querySelector(".findings")!,
    badge: root.querySelector(".badge")!,
    map: [],
    findings: [],
    routes: [],
    here: "",
    outline: [],
    valid: true,
    marks: [],
    marksText: "",
    palette: new Map(),
    previews: [],
    languages: [],
    names: [],
    files: [],
    trace: new Trace(root.querySelector<HTMLElement>(".view")!, root.querySelector<HTMLElement>(".frames")!, {
      go: step => takeStep(made, step),
      cleared: () => hideHover(made),
    }),
    notes: new Map(),
    embeds: { text: "", items: [] },
    documents: new Map(),
    hoverAt: null,
    rehover: null,
    wroteAt: 0,
    frames: new Frames(root.querySelector<HTMLElement>(".view")!, root.querySelector<HTMLElement>(".frames")!, {
      set: (key, value) => setEmbed(made, key, value),
      resized: () => made.view.draw(),
    }),
  };
  // What a hover showed goes with the place it was shown at.
  // Scrolled, the pointer leaves the name and the value goes. Rows drawn anew where
  // they were move nothing, and a view or text that grew or shrank (the findings
  // below it went, the value itself came in) moves its text with the value, which
  // stands among the text; so does a value that was just written, whose caret
  // came into view.
  const scroller = root.querySelector<HTMLElement>(".view")!;
  const sizes = () => [scroller.scrollTop, scroller.scrollLeft, scroller.clientHeight, scroller.clientWidth, scroller.scrollHeight, scroller.scrollWidth];
  let scrolled = sizes();
  scroller.addEventListener("scroll", () => {
    const now = sizes();
    const moved = now[0] !== scrolled[0] || now[1] !== scrolled[1], resized = now.slice(2).some((size, i) => size !== scrolled[i + 2]);
    scrolled = now;
    if (moved && made.surface === state.active) notifyHostState();
    if (moved && !resized && performance.now() - made.wroteAt > WROTE) hideHover(made);
  });
  const views = root.querySelector<HTMLElement>(".view")!;
  views.addEventListener("click", event => {
    const control = event.target instanceof Element ? event.target.closest<HTMLElement>("[data-set]") : null;
    const key = control?.closest<HTMLElement>("[data-embed]")?.dataset.embed;
    if (control && key !== undefined) setEmbed(made, key, control.dataset.set);
  });
  // A slider or a field of a number (embeds.ts): while it is moved or typed in,
  // only the row follows; the text is written when the value is chosen, and
  // only a value its set holds. The rows are drawn anew with every change of
  // the text, so nothing may write while a slider is held.
  const numberOf = (event: Event) => {
    const control = event.target instanceof HTMLInputElement && event.target.matches("[data-number]") ? event.target : null;
    const row = control?.closest<HTMLElement>("[data-embed]"), key = row?.dataset.embed;
    const item = key === undefined ? undefined : made.embeds.items.find(i => i.key === key);
    return control && row && item ? { control, row, item, key: key! } : null;
  };
  views.addEventListener("input", event => {
    const at = numberOf(event);
    if (!at) return;
    for (const twin of at.row.querySelectorAll<HTMLInputElement>("[data-number]")) if (twin !== at.control) twin.value = at.control.value;
    const fits = written(at.item.embed, at.control.value) !== null;
    for (const twin of at.row.querySelectorAll<HTMLInputElement>("[data-number]")) twin.toggleAttribute("aria-invalid", !fits);
  });
  views.addEventListener("change", event => {
    const at = numberOf(event);
    if (at) setEmbed(made, at.key, at.control.value);
  });
  views.addEventListener("keydown", event => {
    // Enter chooses what is typed; the key is not one of the text.
    const at = numberOf(event);
    if (!at) return;
    event.stopPropagation();
    if (event.key === "Enter") { event.preventDefault(); setEmbed(made, at.key, at.control.value); }
    if (event.key === "Escape") { event.preventDefault(); made.input.focus({ preventScroll: true }); }
  });
  return made;
}
const panes: Record<Surface, Pane> = { braces: pane("braces"), indent: pane("indent"), lines: pane("lines") };
const hostBridge = createHostBridge(() => {
  const p = panes[state.active], starts = lineStarts(p.input.value);
  const point = (offset: number) => {
    const [line, column] = position(starts, offset);
    return { line: line + 1, column: column + 1 };
  };
  const from = p.input.selectionStart, to = p.input.selectionEnd;
  const at = p.input.selectionDirection === "backward" ? from : to;
  const start = point(from), end = point(to);
  const relative = !state.play && state.path.length <= 512 &&
    !state.path.startsWith("/") && !state.path.includes(":") &&
    !state.path.includes("\\") && !state.path.split("/").includes("..") ? state.path : "";
  return {
    kind: "editor", file: relative || null,
    title: relative.split("/").at(-1) || "Playground",
    mode: state.mode, cursor: point(at),
    selection: from === to ? null : { start, end, lines: end.line - start.line + 1 },
    visibleRange: p.view.visibleRange(), dirty: !state.play && (!p.valid || state.stored !== state.saved),
    findingsAtCursor: p.findings.filter(f => f.start <= at && at <= f.end).slice(0, 10)
      .map(f => ({ severity: severityOf(f), ...point(f.start) })),
    extra: { surface: p.surface, readOnly: state.readOnly },
  };
}, document.querySelector<HTMLMetaElement>('meta[name="axiom-host-origins"]')?.content ?? "", window, document.referrer);
notifyHostState = () => { hostBridge.notify(); statusBarSoon(); };

/**
 * The pane that follows what is written in this one. The nested text is
 * always kept, because the picture and the file are made of it; of the other
 * forms only the one last chosen follows, and one that was hidden is shown
 * afresh when it is chosen (`setMode`).
 */
const other = (surface: Surface): Surface => (surface === "braces" ? state.beside : "braces");
/** Whether the nested text is on the page. */
const nestedShown = (): boolean => state.mode === "braces" || state.mode === "both";

function lineStarts(text: string): number[] {
  const starts = [0];
  for (let i = 0; i < text.length; i++) if (text.charCodeAt(i) === 10) starts.push(i + 1);
  return starts;
}

/** Line and column of a UTF-16 offset. */
function position(starts: number[], offset: number): [number, number] {
  const line = lineIndex(starts, offset);
  return [line, offset - starts[line]];
}

/** What the stored text asks to be shown (embeds.ts), from the last time it was read. */
let asked: { stored: string; marked: Marked } = { stored: "", marked: { marks: [], names: [], languages: [], files: [] } };

/**
 * The renderers the open file draws with (a function on a type whose result is
 * a component imported from a `.jsx` file, `dial: Angle -> Dial ! {}`), by their path below the folder: the text of each as the
 * server gave it and the script made of it (jsx.ts), or why there is none.
 * An entry without a result is being fetched.
 */
interface Renderer { text: string; script: string | null; error: string }
const renderers = new Map<string, Renderer | null>();
/** Preact as a text a frame can hold (preact.js, written by scripts/build-web.cjs); fetched with the first renderer. */
let preactText: Promise<string> | null = null;

function made(text: string): Renderer {
  try { return { text, script: scriptOf(text), error: "" }; }
  catch (error) { return { text, script: null, error: error instanceof Error ? error.message : String(error) }; }
}

/** Fetches a renderer; `again` is the text the page holds of it, and says nothing changed when it gets that text once more. */
async function fetchRenderer(path: string, again?: string): Promise<boolean> {
  let got: Renderer;
  try {
    const response = await fetch(`api/renderer?path=${encodeURIComponent(path)}`);
    const body = await response.json() as { text?: string; error?: string };
    if (response.ok && body.text !== undefined) {
      if (body.text === again) return false;
      preactText ??= fetch("preact.js").then(held => (held.ok ? held.text() : Promise.reject(new Error("preact.js is not part of this page"))));
      await preactText;
      got = made(body.text);
    } else got = { text: "", script: null, error: response.status === 404 ? "there is no such file" : body.error ?? response.statusText };
  } catch (error) {
    preactText = null;
    got = { text: "", script: null, error: error instanceof Error ? error.message : String(error) };
  }
  if (again !== undefined && got.text === "" && renderers.get(path)?.text === "" && renderers.get(path)?.error === got.error) return false;
  renderers.set(path, got);
  return true;
}

/** What draws an embed that names a renderer: its script and Preact, or why it cannot be drawn. Null while it is fetched. */
function rendererOf(file: string, from = state.path): { script: string; held: string } | { error: string } | null {
  if (state.play) return { error: `${file} is a file of a folder, and the playground has none.` };
  const path = beside(from, file);
  if (path === null) return { error: `${file} is not below the folder.` };
  const known = renderers.get(path);
  if (known === undefined) {
    renderers.set(path, null);
    void fetchRenderer(path).then(recheck);
    return null;
  }
  if (known === null) return null;
  if (known.script === null) return { error: `${file}: ${known.error}` };
  return heldPreact === null ? null : { script: known.script, held: heldPreact };
}
let heldPreact: string | null = null;

/** The renderers the page holds, as files read beside the open one: their imports are then not missing. */
function besideOpen(): { uri: string; text: string }[] {
  if (state.play) return [];
  const found: ImportedSource[] = imported.sources(state.path);
  for (const [path, renderer] of renderers) {
    if (renderer && renderer.text !== "") found.push({ uri: new URL(path.split("/").map(encodeURIComponent).join("/"), "file:///").href, text: renderer.text });
  }
  return found;
}

const imported = new OpenImports(sourceImports, readImported, path => !state.play && state.path === path, () => {
  if (!state.readOnly && !state.draft) edited(panes[state.active], true);
  else recheck();
}, 120, () => files);

/** The order of the file list by what its files declare (docs/sketch/44-stands-in.axiom, point 5). */
const order = new FileOrder(readImported, standsIn, nesting => { list.setNesting(nesting); aroundChanged(); }, () => aroundChanged());

/*
 * The files around the open one (docs/sketch/51-around.axiom): the other files
 * of its instance above and below it, as ghost text. Which files are folded by
 * hand is kept in this browser.
 */
const FOLDS_KEY = "axiom-editor-folds";
const folds = new Map<string, boolean>();
try {
  const kept = JSON.parse(stored(FOLDS_KEY) ?? "{}") as Record<string, unknown>;
  for (const [path, open] of Object.entries(kept)) if (typeof open === "boolean") folds.set(path, open);
} catch { /* a broken entry is no fold */ }
/** Counts every change of what the document of a file is made of: the order, a text read, a fold. */
let aroundRevision = 0;
let aroundCache: { key: string; rows: { before: Row[]; after: Row[]; depth: number } | null } = { key: "", rows: null };

/** The rows above and below the open file's own, and how far the file stands in; null without a document. */
function aroundRows(): { before: Row[]; after: Row[]; depth: number } | null {
  if (state.play || !state.path) return null;
  const key = `${state.path}\n${aroundRevision}\n${files.length}`;
  if (aroundCache.key === key) return aroundCache.rows;
  const sections = documentOf(state.path, files, order.nesting, path => order.text(path), folds);
  aroundCache = { key, rows: sections && rowsAround(sections) };
  return aroundCache.rows;
}

function rowsAround(sections: Section[]): { before: Row[]; after: Row[]; depth: number } {
  const before: Row[] = [], after: Row[] = [];
  let depth = 0;
  for (const section of sections) {
    const into = section.role === "after" ? after : before;
    const current = section.role === "current";
    if (current) depth = section.depth;
    const sign = section.folds ? `<span class="twist">${section.open ? "▾" : "▸"}</span> ` : current ? `<span class="twist">●</span> ` : `<span class="twist">▾</span> `;
    const name = `${escapeHtml(section.path)}${section.kind === "folder" ? "/" : ""}`;
    const html = `${sign}<span class="path">${name}</span>${!section.open && section.kind === "file" ? ` <span class="more">…</span>` : ""}`;
    (current ? before : into).push({ kind: "head", path: section.path, html, depth: section.depth, open: section.open, folds: section.folds, current });
    for (const line of section.lines) into.push({ kind: "other", path: section.path, line: line.no, html: escapeHtml(line.text), depth: section.depth });
  }
  return { before, after, depth };
}

/** The document changed: every pane draws it again, and the line named by `keep` (the open file's, by default) stays where it was. */
function aroundChanged(keep?: string): void {
  aroundRevision++;
  if (state.play || !state.path) return;
  const at = keep ?? state.path;
  const kept = Object.values(panes).map(p => p.view.headY(at));
  for (const p of Object.values(panes)) render(p);
  Object.values(panes).forEach((p, i) => {
    const y = kept[i];
    if (y !== null) p.view.keepHead(at, y);
    else if (p.view.top === 0) p.view.toCurrent();
  });
}

/** A click on the line that names a file of the document: folds or unfolds it. */
function toggleAround(path: string): void {
  const sections = documentOf(state.path, files, order.nesting, () => undefined, folds);
  const section = sections?.find(s => s.path === path);
  if (!section?.folds) return;
  folds.set(path, !section.open);
  try { localStorage.setItem(FOLDS_KEY, JSON.stringify(Object.fromEntries(folds))); } catch { /* storage is optional */ }
  aroundChanged(path);
}

/** A click on a line of another file of the document: that file is opened with the caret there, and the line stays where it was seen. */
async function openInPlace(p: Pane, path: string, line: number, col: number, y: number): Promise<void> {
  if (path !== state.path || state.play) await open(path, false);
  if (path !== state.path) return;
  const plain = state.draft || (state.readOnly && !readable(state.path));
  const shown = plain ? { line, storedIndent: 0, shownIndent: 0 } : p.map[line];
  if (!shown) return;
  const text = p.input.value, starts = lineStarts(text);
  const end = starts[shown.line + 1] !== undefined ? starts[shown.line + 1] - 1 : text.length;
  const start = Math.min(Math.max((starts[shown.line] ?? 0) + col - shown.storedIndent + shown.shownIndent, starts[shown.line] ?? 0), end);
  p.input.focus({ preventScroll: true });
  p.input.setSelectionRange(start, start);
  moved(p);
  p.view.keepAt(shown.line, y);
  p.view.draw();
}

/** The text the open file was last checked with, for reading its imports again. */
let checkedText = "";

function refreshImports(path: string, text: string, force = false): void {
  checkedText = text;
  imported.follow(path, text, force);
}

/** A renderer arrived or changed: the open text is checked and drawn again. */
function recheck(changed = true): void {
  if (!changed) return;
  void (preactText ?? Promise.resolve(null)).then(held => { heldPreact = held; }, () => { heldPreact = null; }).then(() => {
    const p = panes[state.active];
    if (state.readOnly || !p.valid) for (const pane of Object.values(panes)) render(pane);
    else edited(p);
  });
}

/** The files may have been written while the page was not looked at: each renderer is read once more. */
function rereadRenderers(): void {
  for (const [path, renderer] of renderers) {
    if (renderer) void fetchRenderer(path, renderer.text).then(recheck);
  }
}

/** The names a settings file has at the root of a folder (crates/axiom-core/src/settings.rs). */
const SETTINGS_FILES = ["axiom.axiom", "axiom.ax"];
/** The settings file of the served folder as the page last read it, if there is one. */
let folderSettings: { path: string; text: string } | null = null;

/** Reads the settings file of the folder again; the open text is checked again when it says something else. */
async function readSettings(listed: string[]): Promise<void> {
  const path = SETTINGS_FILES.find(name => listed.includes(name));
  let next: typeof folderSettings = null;
  if (path) {
    try {
      const response = await fetch(`api/file?path=${encodeURIComponent(path)}`);
      const body = await response.json() as { text?: string };
      if (response.ok && typeof body.text === "string") next = { path, text: body.text };
    } catch { /* a folder without settings that read is held to nothing */ }
  }
  const changed = next?.path !== folderSettings?.path || next?.text !== folderSettings?.text;
  folderSettings = next;
  if (changed && !state.play && state.path && !SETTINGS_FILES.includes(state.path)) recheck();
}

/** The settings the open file is held to: the folder's, and for the settings file itself the text that is open. */
function heldSettings(stored: string): { uri: string; text: string } | undefined {
  if (state.play) return undefined;
  if (SETTINGS_FILES.includes(state.path)) {
    folderSettings = { path: state.path, text: stored };
    return { uri: uri(), text: stored };
  }
  return folderSettings ? { uri: `file:///${folderSettings.path}`, text: folderSettings.text } : undefined;
}

/** Where a place of a pane's text is in the stored text, or `null` where it is not in it. */
function storedPlace(p: Pane, offset: number, stored: string): number | null {
  const plain = state.draft || (state.readOnly && !readable(state.path));
  if (plain) return p.input.value === stored ? offset : null;
  const [line, column] = position(lineStarts(p.input.value), offset);
  const from = p.map.findIndex(shown => shown?.line === line);
  const shown = p.map[from];
  if (!shown) return null;
  // A sign shown as a word (the person's notation) is where the stored text has the sign.
  const surface = through(shown.moves, column, true);
  if (surface < shown.shownIndent) return null;
  return (lineStarts(stored)[from] ?? 0) + surface - shown.shownIndent + shown.storedIndent;
}

const HOVER = "hover";
const isHover = (key: string): boolean => key === HOVER || key.startsWith(`${HOVER}/`);

/**
 * How a value is drawn, in the hover and under the line its sign opened:
 * by a component of a `.jsx` file or a document of its own in a frame
 * (added to `documents` under `key`), an icon of axiom:ui as its picture, or
 * its row with the controls its type gives (a member, a slider, a field).
 */
function valueBody(p: Pane, embed: Embed, key: string, value: Span | null, stored: string, documents: Map<string, string>): { body: string; embed: Embed } {
  const theme = themeOf(document.documentElement);
  if (embed.renderer) {
    const drawn = rendererOf(embed.renderer);
    if (drawn && "script" in drawn) documents.set(key, renderDocument(embed, drawn.script, drawn.held, theme));
    else embed = { ...embed, renderer: null, through: null, notes: drawn ? [...embed.notes, drawn.error] : embed.notes };
  }
  const shape = shapeOf(embed);
  if (shape.kind === "frame") documents.set(key, frameDocument(embed, shape.html, theme));
  if (embed.type === "Icon" && embed.through === null) {
    const icon = iconPreview(uri(), stored, embed.path);
    return {
      embed,
      body: icon.url
        ? `<div class="icon-embed"><img src="${escapeHtml(icon.url)}" alt="${escapeHtml(embed.name)}" width="72" height="72"><a href="${escapeHtml(icon.url)}" download="icon.svg">Download SVG</a></div>`
        : `<span class="icon-error">${escapeHtml(icon.error ?? "Could not preview this icon.")}</span>`,
    };
  }
  return { embed, body: `<span class="embed-member" data-embed="${key}">${rowHtml(embed, key, !value && !embed.fields?.length, p.frames.height(key))}</span>` };
}

/**
 * The values something draws (docs/sketch/68-drawn-at-the-set.axiom, 2026-12-10, 2026-12-11). The check finds them and
 * works nothing out; a press on the sign at the line opens the drawing under
 * it with the hover's controls, which write the text, and a second closes it.
 */
let signed: { stored: string; signs: Sign[] } = { stored: "\u0000", signs: [] };
/** The values whose drawing is open, by file. */
const openSigns = new Map<string, Set<string>>();
/** The drawings worked out for one text, by the path of the value: a new text works them out again. */
let openDrawn: { stored: string; drawn: Map<string, Embed | null> } = { stored: "\u0000", drawn: new Map() };
const OPEN = "open:";

function openHere(): Set<string> {
  let here = openSigns.get(uri());
  if (!here) openSigns.set(uri(), here = new Set());
  return here;
}

function toggleSign(p: Pane, path: string): void {
  const here = openHere();
  if (here.has(path)) here.delete(path); else here.add(path);
  render(p);
}

/** The row under the line of `sign` with its drawing, and what it can write added to `items`; none when it does not draw. */
function openRow(p: Pane, sign: Sign, text: string, documents: Map<string, string>, items: PaneEmbed[]): Row | null {
  if (openDrawn.stored !== text) openDrawn = { stored: text, drawn: new Map() };
  if (!openDrawn.drawn.has(sign.path)) {
    let found: Embed | null = null;
    try { found = drawnAt(uri(), text, sign.at.start, besideOpen(), heldSettings(text)); } catch { found = null; }
    openDrawn.drawn.set(sign.path, found);
  }
  const found = openDrawn.drawn.get(sign.path);
  if (!found) return null;
  const key = OPEN + sign.path;
  const value = state.readOnly ? null : paneSpan(p, found.value_at, text);
  items.push({ embed: found, key, value });
  for (const field of found.fields ?? []) items.push({ embed: field, key: `${key}/${field.name}`, value: state.readOnly ? null : paneSpan(p, field.value_at, text) });
  const { body, embed } = valueBody(p, found, key, value, text, documents);
  const by = embed.through ? `<div class="hover-name"><span class="hover-by">drawn by ${escapeHtml(embed.through)}</span></div>` : "";
  return { kind: "embed", key, html: `<div class="opened-value">${by}${body}</div>` };
}

/** The value under the pointer, shown below its name, goes; `keep` keeps where the pointer rests. */
function hideHover(p: Pane, keep = false, frames = true): void {
  if (!keep) p.hoverAt = null;
  const shown = p.root.querySelectorAll(".hover-value");
  // The drawings a sign opened stay; only the hover's go.
  p.embeds = { text: p.embeds.text, items: p.embeds.items.filter(item => !isHover(item.key)) };
  if (!shown.length) return;
  for (const one of shown) one.remove();
  modelEmbeds.show(p.root, p.input.value, undefined, new Map(), p.input.selectionStart, true);
  if (frames) p.frames.show(p.documents);
}

/** A span of the stored text where it stands in the pane, when the pane holds the very text there. */
function paneSpan(p: Pane, at: Span | null, stored: string): Span | null {
  if (!at) return null;
  const shown = p.input.value;
  const [span] = shown === stored ? [at] : place([at as Finding], stored, p.map, shown);
  return shown.slice(span.start, span.end) === stored.slice(at.start, at.end) ? { start: span.start, end: span.end } : null;
}

/**
 * The pointer rests on a place of a pane: the value of the name there is
 * shown below it, drawn as its type says (docs/sketch/56-hover.axiom, 2026-12-10). Its
 * controls write the value where the text holds it: a member, a slider, a
 * field, a swatch, a component of a `.jsx` file.
 */
function hovered(p: Pane, offset: number, box: DOMRect | null): void {
  // The frame of a value shown before stays while the same value is drawn again
  // (a dial being turned keeps its pointer); `documents` says which frames are left.
  hideHover(p, false, false);
  p.frames.show(drawHover(p, offset, box) ?? p.documents);
}

/** Draws the value at `offset` beside its name, and says the documents of the frames then shown, or null if none is. */
function drawHover(p: Pane, offset: number, box: DOMRect | null): Map<string, string> | null {
  if (offset < 0 || !box || !settings.embeds || !p.valid || p.embeds.text !== p.input.value) return null;
  const stored = asked.stored, at = storedPlace(p, offset, stored);
  if (at === null) return null;
  let embed: Embed | null = null;
  try { embed = valueAt(uri(), stored, at, besideOpen()); } catch { return null; }
  if (!embed) return null;
  p.hoverAt = { offset, box, text: p.input.value };
  // What the hover can write: the value and the fields the instance writes itself.
  const value = state.readOnly ? null : paneSpan(p, embed.value_at, stored);
  const items: PaneEmbed[] = [{ embed, key: HOVER, value }];
  for (const field of embed.fields ?? []) items.push({ embed: field, key: `${HOVER}/${field.name}`, value: state.readOnly ? null : paneSpan(p, field.value_at, stored) });
  p.embeds = { text: p.input.value, items: [...p.embeds.items, ...items] };
  const documents = new Map(p.documents);
  // A solid is drawn as a model with its sizes.
  const shapes = p.surface === "braces" && embed.through === null && embed.value === null ? shapesFor(p.input.value) : undefined;
  const solid = shapes?.solids.find(one => one.path === embed!.path);
  let body: string;
  if (solid) body = `<span class="embed-cad" data-embed="cad:${HOVER}"><div class="cad-embed-slot"></div></span>`;
  else ({ body, embed } = valueBody(p, embed, HOVER, value, stored, documents));
  const view = p.root.querySelector<HTMLElement>(".view")!, room = view.getBoundingClientRect();
  const popup = document.createElement("div");
  const by = embed.through ? ` <span class="hover-by">drawn by ${escapeHtml(embed.through)}</span>` : "";
  // Where the card of the name is up (web/src/trace.ts), the value is a part of it.
  const card = p.root.querySelector<HTMLElement>(".trace-card:not([hidden])");
  if (card) {
    popup.className = "hover-value in-card";
    popup.innerHTML = `${by ? `<div class="hover-name">${by}</div>` : ""}${body}`;
    card.append(popup);
    p.trace.reposition();
  } else {
    popup.className = "hover-value";
    const type = embed.type ? `<span class="hover-type">: ${escapeHtml(embed.type)}</span>` : "";
    popup.innerHTML = `<div class="hover-name">${escapeHtml(embed.name)}${type}${by}</div>${body}`;
    popup.style.top = `${box.bottom - room.top + view.scrollTop + 2}px`;
    popup.style.left = `${Math.max(0, box.left - room.left + view.scrollLeft)}px`;
    // Before the layer of the frames: a frame it holds is drawn over it.
    view.insertBefore(popup, view.querySelector(".frames"));
  }
  paintColours(popup);
  if (solid) modelEmbeds.show(p.root, p.input.value, shapes, new Map([[`cad:${HOVER}`, solid]]), p.input.selectionStart, !value && state.readOnly);
  return documents;
}

/**
 * Typing never waits for the check (2026-12-10).
 * Checking a text that imports axiom:ui takes the core about 150 ms in the
 * page. While a check takes longer than `SLOW`, a keystroke draws the text
 * at once, with the colours and findings of the last check moved along
 * (highlight.ts `shift`), and the check runs when typing has rested for
 * `QUIET`; the picture waits for it. Whatever reads the checked text first
 * (saving, leaving the pane, another view) has the check run before.
 * (`SLOW`, `QUIET` and the check that waits stand at the top of this file;
 * `shiftSpans` is in highlight.ts.)
 */
function typed(p: Pane): void {
  if (pendingEdit && pendingEdit.p !== p) flushEdit();
  if (!pendingEdit && checkTook < SLOW) { edited(p); return; }
  window.clearTimeout(pendingEdit?.timer);
  pendingEdit = { p, timer: window.setTimeout(flushEdit, QUIET) };
  const before = spansText.get(p) ?? p.marksText, after = p.input.value;
  p.findings = shiftSpans(p.findings, before, after);
  p.routes = shiftSpans(p.routes, before, after);
  p.outline = shiftSpans(p.outline, before, after);
  spansText.set(p, after);
  render(p);
}

/** Runs the check that waits for typing to rest, now. */
function flushEdit(): void {
  if (!pendingEdit) return;
  const { p, timer } = pendingEdit;
  window.clearTimeout(timer);
  pendingEdit = null;
  spansText.delete(p);
  edited(p);
}


/** For how long after the hover wrote a scroll of the view is the caret's, not the reader's. */
const WROTE = 500;

/** `checkAll` for the stored text of the page, keeping what it asks to be shown. */
function checked(stored: string): ReturnType<typeof checkAll> {
  if (!state.play) refreshImports(state.path, stored);
  const began = performance.now();
  const held = heldSettings(stored);
  const beside = besideOpen();
  const parents = !state.play && (stored.includes("..") || beside.some(s => s.text.includes("..")));
  const result = checkAll(uri(), stored, beside, held, parents ? folderDirectories : undefined);
  // The values something draws, from the same analysis: nothing is worked out until a sign is pressed.
  try { signed = { stored, signs: signsOf(uri(), stored, besideOpen(), held) }; } catch { signed = { stored, signs: [] }; }
  checkTook = performance.now() - began;
  asked = { stored, marked: result.marked };
  return result;
}

/** The same for a draft, which is read as if it had no `@draft` line. */
function drafted(text: string): ReturnType<typeof draftView> {
  const result = draftView(uri(), text, besideOpen());
  asked = { stored: text, marked: result.marked };
  return result;
}

/**
 * What every word of the stored text is, as it stands in a pane. The stream
 * holds the same words on other lines: each mark is found by its line and its
 * column, and kept only where the pane holds the very word the core read.
 */
function coloursIn(p: Pane): void {
  const shown = p.input.value, { stored, marked } = asked;
  p.marksText = shown;
  const { palette, members } = setPalette(marked, stored);
  p.palette = palette;
  const coloured = marked.marks.map(m => members.has(m.from) ? { ...m, memberInk: members.get(m.from) } : m);
  const previews = marked.previews ?? [];
  p.previews = previews;
  if (shown !== stored && previews.length) {
    const spans = place(previews, stored, p.map, shown);
    p.previews = spans.filter((s, i) => shown.slice(s.start, s.end) === stored.slice(previews[i].start, previews[i].end));
  }
  // A file that is no Axiom (a document it imports) is one text in its own language.
  const own = !state.path || state.play || /\.(axiom|ax)$/i.test(state.path) ? [] : [{ from: 0, to: shown.length, language: state.path.split(".").pop() }];
  if (shown === stored) { p.marks = coloured; p.names = marked.names; p.files = marked.files; p.languages = [...marked.languages, ...own]; return; }
  // The path of an import is followed in the stream where it stands whole; the import around it is the line it is on.
  const paths = place(marked.files.map(f => ({ start: f.start, end: f.end })) as Finding[], stored, p.map, shown);
  p.files = marked.files.flatMap((f, i) => {
    const { start, end } = paths[i];
    if (end <= start || shown.slice(start, end) !== stored.slice(f.start, f.end)) return [];
    const from = shown.lastIndexOf("\n", start) + 1, to = shown.indexOf("\n", end);
    return [{ ...f, start, end, from, to: to < 0 ? shown.length : to }];
  });
  // In a stream a part keeps its guess only where it stands whole.
  const parts = place(marked.languages.map(f => ({ start: f.from, end: f.to })) as Finding[], stored, p.map, shown);
  p.languages = [...marked.languages.flatMap((f, i) => {
    const { start, end } = parts[i];
    return end > start && shown.slice(start, end) === stored.slice(f.from, f.to) ? [{ ...f, from: start, to: end }] : [];
  }), ...own];
  const placed = place(marked.marks.map(mark => ({ start: mark.from, end: mark.to })) as Finding[], stored, p.map, shown);
  const marks: Mark[] = [];
  coloured.forEach((mark, i) => {
    const { start, end } = placed[i];
    // A sign shown as a word (the person's notation) keeps the colour of the sign.
    const same = shown.slice(start, end) === stored.slice(mark.from, mark.to)
      || (/^[^\w\s"]+$/.test(stored.slice(mark.from, mark.to)) && /^[A-Za-z]+$/.test(shown.slice(start, end)));
    if (end > start && same) marks.push({ ...mark, from: start, to: end });
  });
  marks.sort((a, b) => a.from - b.from);
  p.marks = marks.filter((mark, i) => i === 0 || mark.from >= marks[i - 1].to);
  const starts = place(marked.names.map(name => ({ start: name.start, end: name.end })) as Finding[], stored, p.map, shown);
  const ends = place(marked.names.map(name => ({ start: name.to, end: name.to })) as Finding[], stored, p.map, shown);
  // The words of a `doc` are not followed into the stream: its card goes without them.
  p.names = marked.names.map((name, i) => ({ ...name, start: starts[i].start, end: starts[i].end, to: Math.max(ends[i].start, starts[i].end), doc: undefined }));
}

/** An embed says a new value: it is written where the value stands, as one change of the text that an undo takes back. */
function setEmbed(p: Pane, key: string, value: unknown): boolean {
  const item = p.embeds.items.find(i => i.key === key);
  if (!item?.value || state.readOnly || p.embeds.text !== p.input.value) return false;
  const text = written(item.embed, value);
  if (text === null) return false;
  if (p.input.value.slice(item.value.start, item.value.end) === text) return true;
  // The hover stays where it is, with the new value.
  p.rehover = p.hoverAt;
  p.wroteAt = performance.now();
  // The place first, then the focus: the focus brings the caret into the view, and it is the new one that should be seen.
  p.input.setSelectionRange(item.value.start, item.value.end);
  p.input.focus({ preventScroll: true });
  document.execCommand("insertText", false, text);
  return true;
}

/** Moves findings on the stored text to their place in a surface text. */
function place<T extends Span>(findings: T[], stored: string, map: (Shown | null)[], shown: string): T[] {
  const storedStarts = lineStarts(stored), shownStarts = lineStarts(shown);
  const at = (offset: number): number => {
    let [line, column] = position(storedStarts, offset);
    while (line > 0 && !map[line]) { line--; column = 0; }
    const target = map[line];
    if (!target) return 0;
    const start = shownStarts[target.line] ?? shown.length;
    const end = shownStarts[target.line + 1] !== undefined ? shownStarts[target.line + 1] - 1 : shown.length;
    return Math.min(end, start + through(target.moves, Math.max(0, column - target.storedIndent) + target.shownIndent));
  };
  return findings.map(finding => {
    const start = at(finding.start);
    const end = Math.max(at(finding.end), start);
    return { ...finding, start, end };
  });
}

const escapeHtml = (text: string) => text.replace(/[&<>]/g, c => (c === "&" ? "&amp;" : c === "<" ? "&lt;" : "&gt;"));


/** What a person set for themself (settings.ts). */
const settings: Settings = loadSettings();
// Personal and folder notations are views. Store operators as signs.
notationsFrom(() => (SETTINGS_FILES.includes(state.path) ? { shown: "folder" } : { shown: ownNotation(), folder: heldSettings(state.stored) }));
/** The notation and the own words the panes show now: a change shows them again. */
let shownNotation = settings.notation, shownWords = settings.words;

/** Where a person's own words would stand as a file: as `axiom view --notation mine` reads them. */
const OWN_URI = "file:///~/.config/axiom/axiom.axiom";

/** The person's notation with their own words, as the settings file that says them. */
function ownText(notation: string, words: string): string {
  const lines = words.split("\n").map(line => line.trim()).filter(Boolean).map(line => `        ${line}`);
  return `Axiom {\n    notation = ${notation}\n    signs {\n${lines.join("\n")}\n    }\n}\n`;
}

/** The notation the panes are in: a name, or the settings file of the person's own words. */
function ownNotation(): string | { uri: string; text: string } {
  if (settings.notation === "folder" || !settings.words.trim()) return settings.notation;
  return { uri: OWN_URI, text: ownText(settings.notation, settings.words) };
}

/** What is wrong in the own words, said as `check` says it of a settings file. */
function ownWordsWrong(): string | null {
  if (!settings.words.trim()) return null;
  const text = ownText(settings.notation === "folder" ? "signs" : settings.notation, settings.words);
  const wrong = checkAll(OWN_URI, text, [], { uri: OWN_URI, text }).findings.find(finding => finding.severity === "error" || finding.code.startsWith("settings"));
  return wrong ? wrong.message : null;
}

/**
 * Served by `axiom serve`, a browser where no notation was chosen takes
 * the person's from their own settings (`api/notation`,
 * ~/.config/axiom/axiom.axiom), once; chosen here (`notationHere`), the
 * browser's holds.
 */
let ownAsked = false;
async function takeOwnNotation(): Promise<void> {
  if (ownAsked || settings.notationHere) return;
  ownAsked = true;
  try {
    const response = await fetch("api/notation");
    if (!response.ok) return;
    const own = await response.json() as { notation?: string | null; signs?: Record<string, string[]> };
    const quote = (text: string) => JSON.stringify(text);
    const words = Object.entries(own.signs ?? {})
      .map(([sign, list]) => `${quote(sign)} = ${list.length === 1 ? quote(list[0]) : `{${list.map(quote).join(", ")}}`}`)
      .join("\n");
    const notation = own.notation === "en" || own.notation === "signs" ? own.notation : words ? "signs" : null;
    if (!notation) return;
    settings.notation = notation;
    settings.words = words;
    useSettings();
  } catch { /* without the person's settings the browser's hold */ }
}

/**
 * Draws the rows of a pane: the text with its colours, the wiring over them
 * (one colour per member of a routed set, on every place it is written), the
 * findings and open states as tinted lines, the ghost lines of what is still
 * missing, and the folds of the focus.
 */
function render(p: Pane): void {
  if (p.surface === state.active) notifyHostState();
  const text = p.input.value;
  const lexed = text === p.marksText
    ? overlaid(p.marks, text, p.languages, () => { if (p.input.value === p.marksText) render(p); })
    : shift(p.marks, p.marksText, text);
  const starts = lineStarts(text);
  const lineOf = (offset: number) => lineIndex(starts, offset);
  const hereName = memberOf(p.here);
  const cad = cadFocus(p);
  p.cadKey = `${cad.part?.start ?? ""}:${cad.field?.start ?? ""}`;
  const wired = settings.wiring ? wires(text, members(p.routes, text)) : [];
  // A name says the declaration it is or points at; the text of an import's path says which import it is (trace.ts).
  const files = text === p.marksText ? p.files : [];
  const byLine = new Map<number, InlineLabel[]>();
  for (const preview of text === p.marksText && p.valid && settings.embeds ? p.previews : []) {
    const line = lineOf(preview.start);
    if (line === lineOf(preview.end)) {
      const list = byLine.get(line) ?? [];
      list.push(preview);
      byLine.set(line, list);
    }
  }
  const attrOf = (mark: Mark) => {
    const ink = mark.memberInk ?? (mark.name !== undefined ? p.palette.get(mark.name)
      : mark.kind === "set" ? setInk(text.slice(mark.from, mark.to)) : undefined);
    const style = ink ? ` data-set-ink="${ink}"` : "";
    if (mark.name !== undefined) return ` data-n="${mark.name}" data-at="${mark.from}"${style}`;
    if (style) return style;
    const file = mark.kind === "string" ? files.findIndex(f => mark.from <= f.start && f.end <= mark.to) : -1;
    return file < 0 ? "" : ` data-f="${file}"`;
  };
  // One list of coloured ranges: the wiring over the colours of the core. A name that is or points at a declaration says which (trace.ts).
  const paints: { from: number; to: number; cls: string; attr?: string }[] = wired.map(w => ({ from: w.from, to: w.to, cls: `w w${w.index}${w.name === hereName ? " lit" : ""}` }));
  let over = 0;
  for (const mark of lexed) {
    let from = mark.from;
    while (over < wired.length && wired[over].to <= from) over++;
    for (let k = over; k < wired.length && wired[k].from < mark.to; k++) {
      if (wired[k].from > from) paints.push({ from, to: wired[k].from, cls: classOf(mark), attr: attrOf(mark) });
      from = Math.max(from, wired[k].to);
    }
    if (from < mark.to) paints.push({ from, to: mark.to, cls: classOf(mark), attr: attrOf(mark) });
  }
  paints.sort((a, b) => a.from - b.from);
  let next = 0;
  /** text[from, to) as HTML, coloured; called with increasing `from`. */
  const paintBase = (from: number, to: number): string => {
    if (from >= to) return "";
    while (next < paints.length && paints[next].to <= from) next++;
    let html = "", at = from;
    for (let i = next; i < paints.length && paints[i].from < to; i++) {
      const s = Math.max(paints[i].from, at), e = Math.min(paints[i].to, to);
      if (e <= s) continue;
      if (s > at) html += escapeHtml(text.slice(at, s));
      html += `<span class="${paints[i].cls}"${paints[i].attr ?? ""}>${escapeHtml(text.slice(s, e))}</span>`;
      at = e;
    }
    return html + escapeHtml(text.slice(at, to));
  };
  const paint = (from: number, to: number): string => {
    const ranges = [
      { span: cad.part, cls: "cad-part" },
      { span: cad.field, cls: "cad-field" },
    ];
    let html = "", at = from;
    for (const { span, cls } of ranges) {
      if (!span || span.end <= at || span.start >= to) continue;
      const start = Math.max(at, span.start), end = Math.min(to, span.end);
      html += paintBase(at, start) + `<span class="${cls}">${paintBase(start, end)}</span>`;
      at = end;
    }
    return html + paintBase(at, to);
  };
  const findings = [...p.findings].sort((a, b) => a.start - b.start);
  const overlaps = (r: Finding) => findings.some(f => f.start < Math.max(r.end, r.start + 1) && r.start < Math.max(f.end, f.start + 1));
  // Of a route only what is open or unclear is marked; what is wired shows in its colour.
  const marked = p.routes.filter(r => r.code === "route" && r.severity !== "wired" && !overlaps(r));
  const drawn = [...findings, ...marked].sort((a, b) => a.start - b.start);
  const notes = new Map<number, Finding[]>();
  for (const f of findings) notes.set(lineOf(f.start), [...(notes.get(lineOf(f.start)) ?? []), f]);
  const lines = text.split("\n");
  const ghosts = settings.ghosts && !state.readOnly ? ghostsOf(p.routes) : [];
  const choices = new Map(ghosts.filter(g => g.kind === "choice" && g.open).map(g => [lineOf(g.start), g]));
  const routeNotes = new Map<number, Finding[]>();
  const openLines = new Set<number>();
  for (const r of p.routes) {
    if (r.code === "ghost") continue;
    const line = lineOf(r.start);
    if (r.severity === "open" || r.severity === "state-open") openLines.add(line);
    // A value that is still open says so as a ghost after it; otherwise the note of the route does.
    if (r.message && !choices.has(line)) routeNotes.set(line, [...(routeNotes.get(line) ?? []), r]);
  }
  p.ghostLines = ghosts.length ? ghostLines(lines, starts, ghosts) : [];
  const ghostAfter = new Map<number, number[]>();
  p.ghostLines.forEach((g, id) => ghostAfter.set(g.after, [...(ghostAfter.get(g.after) ?? []), id]));
  // The focus: the parts beside the one at the caret fold to a line each, or leave the view.
  const focus = focusOf(tree(p.outline, text.length), p.input.selectionStart, settings.focus, lineOf);
  const caretLine = lineOf(p.input.selectionStart);
  p.focusKey = `${settings.focus}:${focus.part?.path ?? ""}:${caretLine === 0}`;
  // The stamp of the file is one short line until the caret is on it. It names the stored form, whichever view this is.
  const stamp = lines[0].startsWith("@approved") && caretLine !== 0 ? stampOf(panes.braces.input.value) : null;
  const foldAt = new Map(focus.folds.map(f => [f.from, f]));
  // With a member at the caret, the focus leaves only its path sharp.
  const names = members(p.routes, text);
  const chain = settings.focus > 0 && hereName && names.has(hereName) ? new Set(wired.filter(w => w.name === hereName).map(w => lineOf(w.from))) : null;
  // What its lines stand in stays sharp too: the line that opens each block around them.
  const path = chain && new Set(chain);
  const indentOf = (line: string) => line.length - line.trimStart().length;
  for (const on of chain ?? []) {
    let indent = indentOf(lines[on]);
    for (let i = on - 1; i >= 0 && indent > 0; i--) {
      if (lines[i].trim() && indentOf(lines[i]) < indent) { path!.add(i); indent = indentOf(lines[i]); }
    }
  }
  const fresh = p.embeds.text === text && !state.readOnly;
  const beside = besideIn(p);
  const documents = new Map<string, string>();
  // The values something draws: a sign at their line, their drawing under it while it is open.
  const signAt = new Map<number, Sign>();
  if (p.surface === "braces" && p.embeds.text === text && signed.stored === text && settings.embeds) {
    for (const sign of signed.signs) if (!signAt.has(lineOf(sign.at.start))) signAt.set(lineOf(sign.at.start), sign);
  }
  const openNow = openHere(), openItems: PaneEmbed[] = [];
  const rows: Row[] = [];
  if (focus.only && focus.part) rows.push({ kind: "crumb", html: `${escapeHtml(crumb(focus.part.path))} <span class="more">&gt;</span>` });
  // The files of its instance around the open file (around.ts); not while a part is shown alone.
  const around = focus.only ? null : aroundRows();
  if (around) rows.push(...around.before);
  p.root.style.setProperty("--own", String(around?.depth ?? 0));
  let offset = 0, skipTo = -1;
  lines.forEach((line, index) => {
    const lineStart = offset, lineEnd = offset + line.length;
    offset = lineEnd + 1;
    if (focus.only && (index < focus.only[0] || index > focus.only[1])) return;
    // Of a folded part the lines of the chain stay: the wire is followed through it.
    const folded = index <= skipTo;
    if (folded && !chain?.has(index)) return;
    if (index === 0 && stamp && stamp.end > 0) {
      const says = { changed: "changed since", unverified: "text as stamped, signature not checked", unreadable: "names no hash", none: "", draft: "" }[stamp.state];
      const claims = [stamp.by && `by ${stamp.by}`, stamp.at, stamp.commit].filter(Boolean).map(c => escapeHtml(c!)).join(" · ");
      rows.push({ kind: "fold", line: 0, html: `<span class="path">approved</span> ${claims} <span class="state ${stamp.state}">${says}</span>` });
      return;
    }
    const fold = folded ? undefined : foldAt.get(index);
    if (fold) {
      skipTo = fold.to;
      const indent = /^\s*/.exec(line)![0];
      rows.push({ kind: "fold", line: index, html: `${indent}<span class="path">${escapeHtml(crumb(fold.path))}</span>${fold.state ? ` <span class="state ${fold.state}">${fold.state}</span>` : ""} <span class="count">${fold.to - fold.from + 1} lines</span>` });
      return;
    }
    let html = "", cursor = lineStart;
    for (const f of drawn) {
      const s = Math.max(f.start, lineStart), e = Math.min(Math.max(f.end, f.start + 1), lineEnd);
      if (e <= cursor || s >= lineEnd || s < cursor) continue;
      html += paint(cursor, s);
      html += `<mark class="${f.code === "route" ? `route ${f.severity}` : `finding ${severityOf(f)}`}">${paint(s, e)}</mark>`;
      cursor = e;
    }
    html += paint(cursor, lineEnd);
    const here = notes.get(index);
    const worst = here && (here.find(f => f.severity === "error") ?? here.find(f => f.severity === "warning") ?? here[0]);
    let cls = worst ? severityOf(worst) : openLines.has(index) ? "open" : "";
    if (cls && !settings.lines) cls += " thin";
    if (path && !path.has(index)) cls += " off";
    if (beside.fresh.has(index)) cls += " fresh";
    if (cad.part && lineEnd >= cad.part.start && lineStart <= cad.part.to) cls += " cad-line";
    let note = "";
    const labels = byLine.get(index);
    if (labels) {
      cls += " composed-label";
      // Outside .text, so caret, selection and copy always use source offsets.
      for (const label of labels) {
        if (label.text === null) continue;
        const detail = label.references.map(r => r.detail).join(" · ");
        note += `<span class="inline-result"><bdi>${escapeHtml(label.text)}</bdi><span class="inline-conversion">${escapeHtml(detail)}</span></span>`;
      }
    }
    for (const r of routeNotes.get(index) ?? []) note += `<span class="note route ${r.severity}">  ${escapeHtml(r.message)}</span>`;
    for (const said of beside.said.get(index) ?? []) note += `<span class="note agent">  &lt; ${escapeHtml(said)}</span>`;
    const choice = choices.get(index);
    if (choice) note += `<span class="note ghost"> = ${choice.names.map(n => `<span class="w w${names.get(n) ?? 0}">${escapeHtml(n)}</span>`).join(" | ")}</span><span class="hint">tab</span>`;
    const sign = signAt.get(index);
    const signRow = sign && { path: sign.path, open: openNow.has(sign.path), title: `${sign.name} is drawn by ${sign.by}: ${openNow.has(sign.path) ? "close" : "open"} the drawing under the line` };
    rows.push({ kind: "line", line: index, html, cls, note, title: (here ?? []).map(f => `${severityOf(f)} [${f.code}]: ${f.message}`).join("\n"), sign: signRow || undefined });
    if (!folded) (ghostAfter.get(index) ?? []).forEach((id, n) => {
      const g = p.ghostLines[id];
      rows.push({ kind: "ghost", id, html: `${" ".repeat(g.indent)}<span class="w w${names.get(g.name) ?? 0}">${escapeHtml(g.name)}</span> =&gt; `, hint: n === 0 ? "tab" : "", off: !!path && g.name !== hereName });
    });
    if (sign && !folded && openNow.has(sign.path)) {
      const opened = openRow(p, sign, text, documents, openItems);
      if (opened) rows.push(opened);
    }
  });
  if (around) rows.push(...around.after);
  // The column of the numbers is as wide as the longest of them.
  p.root.style.setProperty("--digits", String(Math.max(2, String(lines.length).length)));
  p.view.setRows(rows, text, starts, settings.grid && !state.code);
  // Drawn again for the text the hover wrote, once that text is read, or for
  // the same text (a renderer that came in): then it is shown again.
  const rehover = fresh ? p.rehover ?? (p.hoverAt?.text === text ? p.hoverAt : null) : null;
  if (fresh) p.rehover = null;
  const sourceRows = p.root.querySelector<HTMLElement>(".rows")!;
  paintColours(sourceRows);
  sourceRows.querySelectorAll<HTMLElement>("[data-set-ink]").forEach(word => {
    word.style.color = word.dataset.setInk!;
  });
  p.documents = documents;
  if (p.embeds.text === text) p.embeds = { text, items: openItems };
  hideHover(p, true, !rehover);
  if (!rehover) p.frames.show(documents);
  // The names can be followed only while the marks are those of this very text.
  p.trace.set({ marks: lexed, names: text === p.marksText ? p.names : [], files }, text);
  // A value the hover wrote: the hover stays, with the new value.
  if (rehover && fresh) hovered(p, rehover.offset, rehover.box);
  p.notes = notes;
  p.list.replaceChildren(...findings.map(f => finding(p, f, position(starts, f.start))));
  p.root.classList.toggle("no-findings", findings.length === 0);
  const count = p.root.querySelector<HTMLElement>(".findings-head .count");
  if (count) count.textContent = findings.length ? String(findings.length) : "";
  statusBarSoon();
  const { words } = page;
  // The badge says only what is not as it should be: a text that is read only says so in the bar.
  const stale = !state.readOnly && !p.valid;
  if (stale) labelled(p.badge, "problem", state.play ? "has errors" : words.notSynced); else p.badge.replaceChildren();
  p.badge.className = stale ? "badge stale" : "badge";
  p.badge.hidden = !stale;
  if (p.surface === state.active) drawPicture();
}

/** The caret or the selection of a pane moved: the member at the caret lights its route, the focus follows. */
function moved(p: Pane): void {
  if (p.surface === state.active) notifyHostState();
  const at = p.input.selectionStart;
  const hit = p.routes.find(r => r.code === "route" && r.key && r.start <= at && at <= r.end);
  const text = p.input.value, starts = lineStarts(text);
  // The member at the caret: of a route, or what a function gives (a word the wiring colours).
  const wire = hit ? undefined : wires(text, members(p.routes, text)).find(w => w.from <= at && at <= w.to);
  const key = hit?.key ?? (wire ? `:${wire.name}` : "");
  const focus = settings.focus ? focusOf(tree(p.outline, text.length), at, settings.focus, offset => position(starts, offset)[0]) : null;
  const focusKey = `${settings.focus}:${focus?.part?.path ?? ""}:${position(starts, at)[0] === 0}`;
  const cad = cadFocus(p);
  const cadKey = `${cad.part?.start ?? ""}:${cad.field?.start ?? ""}`;
  if (key !== p.here || focusKey !== p.focusKey || cadKey !== p.cadKey) { p.here = key; render(p); } else drawPicture();
}

/** The shape of the caret: the person's own while text is typed, the block in Vim's other modes. */
function showCaret(p: Pane): void {
  const typing = !settings.vim || p.vim.mode === "insert";
  p.view.shape = typing ? settings.caret : "block";
  p.view.blink = settings.blink;
  p.view.caretAt = typing ? null : () => p.vim.caret();
  p.view.draw();
  if (p.surface === state.active) showVimMode();
}

/** Writes text at the selection through the browser's editing, so its undo holds it. */
function insert(p: Pane, text: string, from = p.input.selectionStart, to = p.input.selectionEnd): void {
  p.input.focus();
  p.input.setSelectionRange(from, to);
  document.execCommand("insertText", false, text);
}

/**
 * Tab on what is open. With the caret at the end of a line inside a body
 * that misses cases, the next missing case is written (`given`: the ghost
 * line that was clicked). On a value of a set, Tab writes its first member
 * and, pressed again, the next one. False when there is nothing to complete.
 */
function completeGhost(p: Pane, given?: GhostLine): boolean {
  if (!settings.ghosts || state.readOnly) return false;
  const text = p.input.value, starts = lineStarts(text);
  const from = p.input.selectionStart, to = p.input.selectionEnd;
  const endOf = (line: number) => (starts[line + 1] !== undefined ? starts[line + 1] - 1 : text.length);
  let pick = given;
  if (!pick) {
    const [line] = position(starts, to);
    const end = endOf(line), written = text.slice(starts[line], end);
    if (text.slice(to, end).trim() !== "") return false;
    const choice = choiceAt(ghostsOf(p.routes), starts, line);
    if (choice?.names.length) {
      const content = starts[line] + written.trimEnd().length;
      if (choice.open && from === to) {
        insert(p, ` = ${choice.names[0]}`, content, end);
        p.input.setSelectionRange(content + 3, content + 3 + choice.names[0].length);
        return true;
      }
      const chosen = choice.names.indexOf(text.slice(from, to));
      if (!choice.open && chosen >= 0 && to === content) {
        const name = choice.names[(chosen + 1) % choice.names.length];
        insert(p, name, from, to);
        p.input.setSelectionRange(from, from + name.length);
        return true;
      }
    }
    if (from !== to) return false;
    pick = ghostAt(p.ghostLines, line) ?? undefined;
    if (!pick) return false;
    if (written.trim() === "") {
      // An empty line in the body takes the case.
      insert(p, `${" ".repeat(pick.indent)}${pick.name} => `, starts[line], end);
      return true;
    }
  }
  const end = endOf(pick.after);
  insert(p, `\n${" ".repeat(pick.indent)}${pick.name} => `, end, end);
  return true;
}

/**
 * One row of the list below the text: the kind as an icon, the message
 * (wrapped), the code as a badge and the place as a link that puts the caret there.
 */
function finding(p: Pane, f: Finding, [line, column]: [number, number]): HTMLLIElement {
  const kind = severityOf(f);
  const item = document.createElement("li");
  item.className = `finding ${kind}`;
  const button = document.createElement("button");
  button.type = "button";
  button.title = `${f.code}: go to line ${line + 1}, column ${column + 1}`;
  const mark = document.createElement("span");
  mark.className = "kind";
  labelled(mark, SEVERITY_ICONS[kind], "");
  mark.setAttribute("aria-label", kind);
  const message = document.createElement("span");
  message.className = "message";
  message.textContent = f.message;
  const code = document.createElement("span");
  code.className = "code";
  code.textContent = f.code;
  const place = document.createElement("span");
  place.className = "place";
  place.textContent = `${line + 1}:${column + 1}`;
  button.append(mark, message, code, place);
  button.addEventListener("click", () => reveal(p, f.start, Math.max(f.end, f.start)));
  item.append(button);
  return item;
}

/** Selects [start, end) in a pane and brings its line into the middle. */
function reveal(p: Pane, start: number, end: number): void {
  p.input.focus({ preventScroll: true });
  p.input.setSelectionRange(start, end);
  // The focus may fold the line away until the caret is on it.
  moved(p);
  p.view.reveal(position(lineStarts(p.input.value), start)[0]);
  p.view.draw();
}

/** The word the bar shows for a long status that does not start with one of its own. */
const STATUS_WORDS: Record<StatusKind, string> = { ok: "Done", busy: "Working…", error: "Problem", info: "Note", locked: "Read only" };

/**
 * Says the state of the file in the bar: a word or two (web/src/status.ts),
 * `short` when the text does not start with a short one; the whole text is
 * the tooltip and is what a screen reader hears.
 */
function setStatus(text: string, kind: StatusKind = "info", short?: string): void {
  notifyHostState();
  status.dataset.text = text;
  status.dataset.short = short ?? "";
  status.className = kind;
  if (!text) { status.replaceChildren(); status.title = ""; return; }
  const word = shortStatus(text, short ?? STATUS_WORDS[kind]);
  labelled(status, STATUS_ICONS[kind], word);
  status.querySelector(".label")?.setAttribute("aria-hidden", "true");
  const whole = document.createElement("span");
  whole.className = "whole";
  whole.textContent = text;
  status.append(whole);
  status.title = word === text.trim().replace(/[.;:]$/, "") ? "" : text;
}

/** Shows the stored text in a pane. */
function show(p: Pane, text: string, map: (Shown | null)[], findings: Finding[], routes: Finding[] = [], outline: Finding[] = []): void {
  if (p.input.value !== text) p.input.value = text;
  p.map = map;
  p.findings = findings;
  p.routes = routes;
  p.outline = outline;
  p.embeds = { text: p.input.value, items: [] };
  coloursIn(p);
  p.valid = true;
  render(p);
}

/** Called on every change in a pane. */
function edited(p: Pane, reread = false): void {
  if (state.readOnly) return;
  if (state.code && !state.play) { editedCode(p); return; }
  const target = panes[other(p.surface)];
  const result = translate(p.surface, p.input.value, target.surface);
  if ("error" in result && result.error.code === "draft" && p.surface === "braces" && !state.play) {
    editedDraft(p, result.error);
    return;
  }
  if (!("error" in result) && state.draft) {
    // The @draft line is gone: the file is read, checked and shown in both views again.
    state.draft = false;
    document.body.classList.remove("no-stream");
  }
  if ("error" in result) {
    p.findings = [result.error];
    p.valid = false;
    render(p);
    const [line, column] = position(lineStarts(p.input.value), result.error.start);
    const where = `${result.error.message} (line ${line + 1}, column ${column + 1})`;
    if (state.play) {
      // The text as typed is kept, so a reload shows it again with its error.
      if (p.surface === "braces") keepPlay(p.input.value);
      setStatus(`${shownLive ? "Live" : "Playground"}: ${where}.`, "error");
    } else {
      setStatus(`Not saved: ${where}. The last valid state is kept.`, "error");
    }
    return;
  }
  const { findings, routes, outline } = checked(result.stored);
  const errors = findings.filter(f => f.severity === "error");
  p.map = result.map;
  p.findings = place(findings, result.stored, result.map, p.input.value);
  p.routes = place(routes, result.stored, result.map, p.input.value);
  p.outline = place(outline, result.stored, result.map, p.input.value);
  p.embeds = { text: p.input.value, items: [] };
  coloursIn(p);
  if (state.play) {
    // No file to protect: both views follow every text that reads, errors included.
    p.valid = errors.length === 0;
    state.stored = result.stored;
    show(target, result.target, result.targetMap, place(findings, result.stored, result.targetMap, result.target), place(routes, result.stored, result.targetMap, result.target), place(outline, result.stored, result.targetMap, result.target));
    target.valid = p.valid;
    render(target);
    render(p);
    keepPlay(result.stored);
    followPage(errors.length ? "" : result.stored, false);
    if (errors.length) setStatus(`${shownLive ? "Live" : "Playground"}: ${errors.length} error${errors.length > 1 ? "s" : ""}.`, "error");
    else if (shownLive) setStatus("Checked", "ok");
    else setStatus("Playground: checked. Nothing is saved to a file.", "ok");
    return;
  }
  if (errors.length) {
    p.valid = false;
    render(p);
    setStatus(`Not saved: ${errors.length} error${errors.length > 1 ? "s" : ""}. The last valid state is kept.`, "error");
    return;
  }
  p.valid = true;
  state.stored = result.stored;
  // The other view first: the picture, drawn with this pane, reads the nested text.
  show(target, result.target, result.targetMap, place(findings, result.stored, result.targetMap, result.target), place(routes, result.stored, result.targetMap, result.target), place(outline, result.stored, result.targetMap, result.target));
  render(p);
  if (state.path === PAGE_FILE) followPage(result.stored, true);
  stillsFollow(state.path, state.stored);
  if (!reread) scheduleSave();
}

/** No marks of the core for a file in another language: its colours are guessed from its ending (`coloursIn`). */
const UNMARKED: Marked = { marks: [], names: [], languages: [], files: [] };

/** Code in another language is saved as it is written: nothing of it is read, checked or translated. */
function editedCode(p: Pane): void {
  asked = { stored: p.input.value, marked: UNMARKED };
  show(p, p.input.value, [], []);
  state.stored = p.input.value;
  scheduleSave();
}

/** A draft is saved as it is written; only its routes and outline are shown. */
function editedDraft(p: Pane, notice: Finding): void {
  if (!state.draft) {
    state.draft = true;
    document.body.classList.add("no-stream");
  }
  const draft = drafted(p.input.value);
  p.findings = [draftNotice(notice)];
  p.routes = draft.routes;
  p.outline = draft.outline;
  p.map = [];
  p.embeds = { text: p.input.value, items: [] };
  coloursIn(p);
  p.valid = true;
  render(p);
  state.stored = p.input.value;
  scheduleSave();
}

/** The @draft notice is information, not an error: a draft is saved as written. */
const draftNotice = (f: Finding): Finding => ({
  ...f,
  severity: "information",
  message: "Draft: saved as written. It is not translated or formatted, and it may use syntax the language does not have yet.",
});

const uri = () => sourceUri(state.play ? "playground.axiom" : state.path);

const PLAY_KEY = "axiom-editor-play";
/** A link carries the text itself up to this many characters; a longer text stays in this browser only. */
const PLAY_LINK_LIMIT = 24_000;

function encodePlay(text: string): string {
  let binary = "";
  for (const byte of new TextEncoder().encode(text)) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/**
 * Where this server answers a file by its path (`/docs/a.axiom`), or null
 * where a file is named after `#`. `axiom serve` says so in the page it sends;
 * the desktop app and a page on a plain host do not.
 */
const ROUTES: string | null = document.querySelector<HTMLMetaElement>('meta[name="axiom-routes"]')?.content ?? null;

/** The file the address names: its path where the server routes by path, else what follows `#`. Empty when it names none. */
function addressedFile(): string {
  try {
    if (ROUTES !== null && location.pathname.startsWith(ROUTES)) {
      const path = decodeURIComponent(location.pathname.slice(ROUTES.length));
      if (path && path !== "index.html") return path;
    }
    const hash = location.hash.slice(1);
    return hash === "play" || hash.startsWith("play=") ? "" : decodeURIComponent(hash);
  } catch {
    return ""; // not a path
  }
}

/** The address of a file: its path where the server routes by path, and what else the address says (the view) kept. */
function fileAddress(path: string): string {
  if (ROUTES === null) return `#${encodeURIComponent(path)}`;
  return ROUTES + path.split("/").map(encodeURIComponent).join("/") + location.search;
}

/** The view the address asks for (`?view=indent`), or null. */
function addressedView(): Mode | null {
  const view = new URLSearchParams(location.search).get("view");
  return view === "braces" || view === "indent" || view === "lines" || view === "both" ? view : null;
}

/** Says the chosen view in the address, so a link shows what its sender saw. */
function keepView(mode: Mode): void {
  const address = new URL(location.href);
  address.searchParams.set("view", mode);
  history.replaceState(null, "", address);
}

/** The text of a `#play=` link, or null when it is not base64url of UTF-8. */
function decodePlay(code: string): string | null {
  try {
    const binary = atob(code.replace(/-/g, "+").replace(/_/g, "/"));
    return new TextDecoder("utf-8", { fatal: true }).decode(Uint8Array.from(binary, c => c.charCodeAt(0)));
  } catch {
    return null;
  }
}

/** Keeps the playground text in this browser and in the address, so a reload and a shared link show it. */
function keepPlay(text: string): void {
  if (!keepPlayground(shownLive)) return;
  try { localStorage.setItem(PLAY_KEY, text); } catch { /* storage is optional */ }
  const code = text && text.length <= PLAY_LINK_LIMIT ? `=${encodePlay(text)}` : "";
  // With a base in the page a bare `#…` would name the root without the view: say both.
  history.replaceState(null, "", `${ROUTES === null ? "" : ROUTES + location.search}#play${code}`);
}

/** The shared view is a transient document in the same source pane. The Yjs
 * replica survives navigation. Only a selected view can draw or send edits. */
let live: LiveSession | undefined;
let shownLive = "";
let previousFile = "", previousPlay: string | undefined;
let previousMode: Mode = "braces";
const liveName = () => "live-" + shownLive.slice(0, 8) + ".axiom";

function wireLive(): void {
  const host = window.axiomLiveHost;
  live = mountLive({
    input: panes.braces.input,
    get shown() { return shownLive; },
    get file() { return state.path; },
    get generation() { return opening; },
    get shareable() { return state.active === "braces" && !state.code; },
    get mode() { return document.body.dataset.picture === "model" ? "cad" : "ui"; },
    show: (id, text) => openPlay(text, id),
    async restore() {
      if (previousFile && tabSet.has(previousFile)) await open(previousFile);
      if (shownLive) await openPlay(previousPlay);
    },
    redraw() { if (shownLive) typed(panes.braces); },
    reveal(at) { panes.braces.view.reveal(position(lineStarts(panes.braces.input.value), at)[0]); },
    error(message) { setStatus(message, "error"); },
  }, host?.actions ?? element<HTMLElement>("#live-actions"), host);
  document.dispatchEvent(new Event("axiom-file-ready"));
}

function leaveLiveView(): void {
  if (!shownLive) return;
  flushEdit();
  shownLive = "";
  live?.switchView();
  setMode(previousMode, false, false);
}

/** Opens the playground with `text`, or with the text this browser kept. */
async function openPlay(text?: string, documentId = ""): Promise<void> {
  const ticket = ++opening;
  await flushSave();
  if (ticket !== opening) return;
  if (documentId) {
    if (unsaved() || state.conflict) {
      setStatus("Save the open file before returning to the live document.", "error");
      return;
    }
    previousFile = state.path;
    previousPlay = state.play ? panes.braces.input.value : undefined;
    previousMode = state.mode;
    setMode("braces", false, false);
    shownLive = documentId;
  } else leaveLiveView();
  tabSet.leave();
  if (text === undefined) {
    try { text = localStorage.getItem(PLAY_KEY) ?? ""; } catch { text = ""; }
  }
  state.play = true;
  state.path = "";
  drawTabs();
  state.version = "";
  state.conflict = false;
  state.readOnly = false;
  state.draft = false;
  state.code = false;
  element<HTMLButtonElement>("#grid-toggle").hidden = state.code;
  element<HTMLButtonElement>("#flow-toggle").hidden = false;
  state.stored = state.saved = "";
  element<HTMLButtonElement>("#reload").hidden = true;
  element<HTMLButtonElement>("#copy-link").hidden = !!shownLive;
  showFileName();
  list.setCurrent("");
  document.body.classList.remove("no-stream");
  if (page !== described) usePage(described);
  for (const p of Object.values(panes)) {
    p.input.readOnly = false;
    p.input.value = "";
    p.map = [];
    p.findings = [];
    p.routes = [];
    p.outline = [];
    p.valid = true;
  }
  panes.braces.input.value = text;
  edited(panes.braces);
  if (shownLive) {
    panes.braces.input.setSelectionRange(0, 0);
    panes.braces.view.toCurrent();
    live?.switchView();
  }
  if (!shownLive && !text) setStatus("Playground: paste or type Axiom. It is checked as you type; nothing is saved to a file.", "info");
  panes[state.active].input.focus();
}

async function copyLink(): Promise<void> {
  const link = location.href;
  const whole = location.hash.startsWith("#play=");
  try {
    await navigator.clipboard.writeText(link);
    setStatus(whole ? "Link copied: it carries the text." : "Link copied. The text is too long for a link; it stays in this browser.", "ok");
  } catch {
    setStatus(whole ? "The link in the address bar carries the text." : "The text is too long for a link; it stays in this browser.", "info");
  }
}

function scheduleSave(): void {
  window.clearTimeout(state.saveTimer);
  if (state.play) return;
  if (state.stored === state.saved || state.conflict) {
    if (!state.conflict) setStatus(page.words.saved, "ok");
    return;
  }
  setStatus(page.words.saving, "busy");
  state.saveTimer = window.setTimeout(() => { state.saving = state.saving.then(save); }, 250);
}

async function save(): Promise<void> {
  const text = state.stored, path = state.path;
  if (state.play || text === state.saved || state.conflict || path !== state.path) return;
  const response = await fetch(`api/file?path=${encodeURIComponent(path)}`, {
    method: "PUT",
    headers: { "content-type": "application/json", "x-axiom-editor": "1" },
    body: JSON.stringify({ text, version: state.version }),
  });
  const body = await response.json().catch(() => ({})) as { version?: string; error?: string };
  if (state.play || path !== state.path) return;
  if (response.ok && body.version) {
    state.version = body.version;
    state.saved = text;
    if (state.code) list.changed([path]);
    own.add(body.version);
    // What the person wrote over is not news to them any more.
    seenUpTo.set(path, feed.seq);
    void poll();
    // A text with an error typed since keeps its message; only the saved state is reported.
    if (state.stored !== state.saved) scheduleSave();
    else if (Object.values(panes).every(p => p.valid)) setStatus(page.words.saved, "ok");
  } else if (response.status === 409) {
    state.conflict = true;
    setStatus("The file changed on disk. Nothing was saved; reload it to continue.", "error");
    element<HTMLButtonElement>("#reload").hidden = false;
  } else {
    setStatus(`Not saved: ${body.error ?? response.statusText}`, "error");
  }
}

/** Puts the caret of `to` on the line that shows what the caret of `from` is on. */
function followCaret(from: Pane, to: Pane): void {
  const [line] = position(lineStarts(from.input.value), from.input.selectionStart);
  const stored = from.map.findIndex(s => s?.line === line);
  const target = stored >= 0 ? to.map[stored] : null;
  if (!target) return;
  const offset = (lineStarts(to.input.value)[target.line] ?? 0) + target.shownIndent;
  to.input.setSelectionRange(offset, offset);
  moved(to);
  to.view.reveal(target.line);
}

/** Marks the pane typed in: side by side, only its findings are shown (web/style.axiom). */
function markActive(): void {
  for (const p of Object.values(panes)) p.root.classList.toggle("active", p.surface === state.active);
}

function setMode(mode: Mode, focus = true, keep = true): void {
  if (shownLive && mode !== "braces") return;
  flushEdit();
  const previous = panes[state.active];
  if (isBeside(mode) && mode !== state.beside) {
    // This form did not follow while another one did: show it the text as it is now.
    state.beside = mode;
    reset(panes[mode]);
  }
  state.mode = mode;
  document.body.dataset.mode = mode;
  document.body.dataset.beside = state.beside;
  if (document.body.classList.contains("settings-shown")) drawSettings();
  if (mode !== "both" && mode !== state.active) {
    // Leaving a pane: if its text is valid, show the normal form of it.
    const next = panes[mode];
    followCaret(previous, next);
    state.active = mode;
    if (previous.valid) reset(previous);
  }
  markActive();
  for (const p of Object.values(panes)) render(p);
  if (focus) panes[state.active].input.focus();
  // Only a view someone chose is kept: the one the page or the folder starts with can still change.
  if (keep) {
    try { localStorage.setItem("axiom-editor-mode", mode); localStorage.setItem("axiom-editor-beside", state.beside); } catch { /* storage is optional */ }
    keepView(mode);
  }
}

/** Shows a pane the normal text of the last valid state. */
function reset(p: Pane): void {
  if (state.readOnly || state.code) return;
  const result = translate("braces", state.stored, p.surface, true);
  if ("error" in result) return;
  const { findings, routes, outline } = checked(result.stored);
  show(p, result.target, result.targetMap, place(findings, result.stored, result.targetMap, result.target), place(routes, result.stored, result.targetMap, result.target), place(outline, result.stored, result.targetMap, result.target));
}

function toggle(): void {
  if (state.mode === "both") {
    const next = other(state.active);
    followCaret(panes[state.active], panes[next]);
    state.active = next;
    markActive();
    panes[next].input.focus();
  } else {
    setMode(other(state.mode));
  }
}

/** Files the server says are read only here, with what it says of them: a folder on a read-only mount, such as a
 * synced clone of a repository (serve.rs `READ_ONLY_NOTE`). They are shown like the standard library: read, not written. */
const readOnlyNotes = new Map<string, string>();

/** A file that is read only and still read as Axiom: of the standard library, or one the server keeps read only. */
const readable = (path: string): boolean => isLibrary(path) || readOnlyNotes.has(path);

function noteReadOnly(path: string, note: string | undefined): void {
  if (note) readOnlyNotes.set(path, note);
  else readOnlyNotes.delete(path);
}

/** Counts the files asked to be opened: only the last one asked for is shown. */
let opening = 0;

async function open(path: string, top = true): Promise<void> {
  const ticket = ++opening;
  await flushSave();
  const response = await fetch(`api/file?path=${encodeURIComponent(path)}`);
  const body = await response.json() as { text?: string; version?: string; error?: string; readOnly?: string };
  if (ticket !== opening) return;
  if (!response.ok || body.text === undefined || !body.version) {
    setStatus(`Cannot open ${path}: ${body.error ?? response.statusText}`, "error", "Cannot open");
    return;
  }
  // The files it imports are read before it is checked, so the first check already sees them.
  if (!codeFiles.includes(path)) await imported.open(path, body.text);
  if (ticket !== opening) return;
  noteReadOnly(path, body.readOnly);
  gone = "";
  showFile(path, body.text, body.version);
  // A file opened shows its own lines first; what it stands in is above, a scroll away.
  if (top) for (const p of Object.values(panes)) p.view.toCurrent();
}

/** Of a few new files, the one that is the open file moved into it and changed (activity.ts `closest`). */
async function movedAndChanged(fresh: string[]): Promise<string | null> {
  if (!fresh.length || fresh.length > 16) return null;
  const read = await Promise.all(fresh.map(async path => ({ path, text: await readImported(path).catch(() => undefined) ?? "" })));
  return closest(state.saved, read);
}

/** The open file, when it was found gone from the folder and has not come back. */
let gone = "";

/** Whether the person has written nothing of their own into the open file. */
const untouched = (): boolean =>
  (state.stored === state.saved || state.stored === state.opened) && Object.values(panes).every(p => p.valid);

/** Shows a file as the server gave it. */
function showFile(path: string, text: string, version: string): void {
  leaveLiveView();
  // Going from one thing to a file is a step the back button undoes; the first file and a followed link are not.
  const step = ROUTES !== null && (state.play || state.path !== "") && addressedFile() !== path;
  state.play = false;
  element<HTMLButtonElement>("#copy-link").hidden = true;
  state.path = path;
  state.version = version;
  state.conflict = false;
  tabSet.open(path);
  drawTabs();
  element<HTMLButtonElement>("#reload").hidden = true;
  showFileName();
  if (step) history.pushState(null, "", fileAddress(path));
  else history.replaceState(null, "", fileAddress(path));
  list.setCurrent(path);
  state.code = codeFiles.includes(path);
  element<HTMLButtonElement>("#grid-toggle").hidden = state.code;
  element<HTMLButtonElement>("#flow-toggle").hidden = state.code;
  if (state.code) {
    // Code in another language: one plain view, saved as it is written.
    state.readOnly = false;
    state.draft = true;
    state.stored = state.saved = state.opened = text;
    document.body.classList.add("no-stream");
    followPage("", true);
    light();
    for (const p of Object.values(panes)) p.input.readOnly = false;
    asked = { stored: text, marked: UNMARKED };
    show(panes.braces, text, [], []);
    show(panes.indent, "", [], []);
    show(panes.lines, "", [], []);
    setStatus("Code: saved as it is written; it is not read, checked or formatted as Axiom.", "info");
    return;
  }
  const result = translate("braces", text, "lines", true);
  // A file that is not translated has no stream: only the nested view is shown.
  document.body.classList.toggle("no-stream", "error" in result);
  followPage(path === PAGE_FILE && !("error" in result) ? result.stored : "", true);
  if ("error" in result) {
    // A draft is edited as it is written; any other text that does not read stays read only.
    const isDraft = result.error.code === "draft";
    state.readOnly = !isDraft;
    state.draft = isDraft;
    state.stored = state.saved = state.opened = text;
    light();
    for (const p of Object.values(panes)) p.input.readOnly = !isDraft;
    const draft = drafted(text);
    show(panes.braces, text, [], [isDraft ? draftNotice(result.error) : result.error], draft.routes, draft.outline);
    show(panes.indent, "", [], []);
    show(panes.lines, "", [], []);
    setStatus(isDraft ? "Draft: edited and saved as written." : `Read only: ${result.error.message}`, isDraft ? "info" : "locked");
    return;
  }
  // A file of the standard library is read here, not written: it comes with the core. So is a file the server
  // says is read only here (a synced clone of a repository): it is changed with a commit there.
  const library = isLibrary(path);
  const lockedNote = library ? undefined : readOnlyNotes.get(path);
  const locked = library || lockedNote !== undefined;
  state.readOnly = locked;
  state.draft = false;
  for (const p of Object.values(panes)) p.input.readOnly = locked;
  state.stored = result.stored;
  state.saved = text;
  state.opened = state.stored;
  light();
  const { findings, routes, outline } = checked(result.stored);
  const braces = translate("braces", result.stored, "braces", true);
  const at = (items: Finding[], map: (Shown | null)[], shown: string) => place(items, result.stored, map, shown);
  if (!("error" in braces)) show(panes.braces, braces.target, braces.targetMap, at(findings, braces.targetMap, braces.target), at(routes, braces.targetMap, braces.target), at(outline, braces.targetMap, braces.target));
  show(panes.lines, result.target, result.targetMap, at(findings, result.targetMap, result.target), at(routes, result.targetMap, result.target), at(outline, result.targetMap, result.target));
  const indent = translate("braces", result.stored, "indent", true);
  if (!("error" in indent)) show(panes.indent, indent.target, indent.targetMap, at(findings, indent.targetMap, indent.target), at(routes, indent.targetMap, indent.target), at(outline, indent.targetMap, indent.target));
  if (library) setStatus(`Read only: the standard library, imported as axiom:${path.slice(7).replace(/\.axiom$/, "")}, comes with the core.`, "locked");
  else if (lockedNote) setStatus(`Read only: ${lockedNote}.`, "locked");
  else setStatus(text === result.stored ? page.words.saved : "Opened; the file is not formatted yet and is saved formatted on the first edit.", "ok");
}

/** The open file with another text: every caret, and what is in view, stays where it is in the text. */
function showAgain(text: string, version: string): void {
  const held = Object.values(panes).map(p => {
    const old = p.input.value;
    return { p, lines: old.split("\n"), at: position(lineStarts(old), p.input.selectionStart), top: p.view.top };
  });
  showFile(state.path, text, version);
  for (const { p, lines, at: [line, column], top } of held) {
    const next = p.input.value.split("\n");
    const to = caretAfter(lines, next, line);
    const offset = (lineStarts(p.input.value)[to] ?? 0) + Math.min(column, (next[to] ?? "").length);
    p.input.setSelectionRange(offset, offset);
    moved(p);
    p.view.top = top + (to - line) * p.view.lineHeight();
    p.view.settle();
  }
}

/**
 * The open file became another text on disk. The page takes it when the
 * person has written nothing of their own into the file, and keeps their
 * text and says so when they have: nothing is merged.
 */
async function followDisk(): Promise<void> {
  const path = state.path;
  await state.saving;
  if (state.play || path !== state.path || state.conflict) return;
  const response = await fetch(`api/file?path=${encodeURIComponent(path)}`);
  const body = await response.json().catch(() => ({})) as { text?: string; version?: string };
  if (state.play || path !== state.path || state.conflict) return;
  if (response.status === 404) {
    gone = path;
    tabSet.markGone(path, true);
    drawTabs();
    setStatus(`${path} is gone from the folder. The text here is the last one read.`, "error", "File gone");
    return;
  }
  if (response.ok && gone === path && body.version === state.version) {
    gone = "";
    tabSet.markGone(path, false);
    drawTabs();
    setStatus(`${path} is back in the folder, with the text shown here.`, "ok", "File back");
    return;
  }
  if (!response.ok || body.text === undefined || !body.version || body.version === state.version || own.has(body.version)) return;
  if (!untouched()) {
    state.conflict = true;
    window.clearTimeout(state.saveTimer);
    setStatus("The file changed on disk while you were writing. Nothing is saved over it; reload takes the text on disk.", "error", "Changed on disk");
    element<HTMLButtonElement>("#reload").hidden = false;
    return;
  }
  // Its imports may have changed with it: they are read before it is checked again.
  if (!codeFiles.includes(path)) await imported.open(path, body.text);
  if (state.play || path !== state.path || state.conflict) return;
  gone = "";
  showAgain(body.text, body.version);
  const changes = feed.changes.filter(change => change.path === path && change.version === body.version);
  const change = changes[changes.length - 1];
  const lines = change === undefined ? "" : change.last > change.first ? ` (lines ${change.first} to ${change.last})` : ` (line ${change.first})`;
  const names = change === undefined ? "" : change.by.join(", ");
  // Who it is from is said as far as it is known: a file found changed on disk names nobody for certain.
  const saved = change !== undefined && change.via !== "disk";
  const lead = !saved ? "Changed on disk" : change.via === "agent" ? `${names} saved this file` : "Another page saved this file";
  const guess = !saved && names ? ` ${names} said to be on this file.` : "";
  setStatus(`${lead}${lines}; the text here follows.${guess}`, "ok", saved ? "Saved elsewhere" : "Changed on disk");
}

/** Opens a file at a line of its stored text, counted from 1. */
async function openAt(path: string, line: number | null): Promise<void> {
  if (!files.includes(path) && !codeFiles.includes(path)) return;
  if (path !== state.path || state.play) await open(path);
  if (!line || path !== state.path) return;
  const plain = state.draft || (state.readOnly && !readable(state.path));
  const p = plain ? panes.braces : panes[state.active];
  const at = plain ? line - 1 : p.map[line - 1]?.line;
  const start = at === undefined ? undefined : lineStarts(p.input.value)[at];
  if (start !== undefined) reveal(p, start, start);
}

const panel = new Panel(element<HTMLElement>("#activity"), (path, line) => { void openAt(path, line); });
let polling = false;

async function ask(after: number): Promise<Report | null> {
  try {
    const response = await fetch(`api/activity?after=${after}`);
    if (!response.ok) return null;
    const body = await response.json() as Report;
    return Array.isArray(body.changes) && Array.isArray(body.agents) ? body : null;
  } catch {
    return null;
  }
}

/** Asks what happened in the folder since the last answer, and shows it: in the panel, in the file list and in the open file. */
async function poll(): Promise<void> {
  if (polling || document.visibilityState !== "visible") return;
  polling = true;
  try {
    let report = await ask(feed.seq);
    // A server that started again counts from the start again.
    if (report && report.run !== feed.run && feed.seq > 0) report = await ask(0);
    if (!report) { panel.hide(); return; }
    const known = report.run === feed.run ? feed.seq : 0;
    feed = merge(feed, report);
    const added = feed.changes.filter(change => change.seq > known);
    if (added.some(change => sheets.has(change.path))) {
      for (const change of added) sheets.delete(change.path);
      if (pictureKind === "ui") drawUi();
    }
    if (added.some(change => change.kind !== "changed")) files = await listFiles();
    else if (added.some(change => SETTINGS_FILES.includes(change.path) && !mine(change))) await readSettings(files);
    if (added.length) void order.update(files, added.map(change => change.path));
    list.setMarks(freshFiles(feed.changes, feed.now, page.activity.freshFiles * 1000, mine));
    if (page.activity.visible === "on") panel.show(feed, mine, path => files.includes(path), page.activity);
    else panel.hide();
    // The open file moved (to another name or folder): the editor follows it when nothing of the person's is in it.
    // A file written in its new place a moment before the old one went counts too.
    const recent = feed.changes.filter(change => change.seq > known || change.at >= feed.now - 60_000);
    const isGone = !state.play && added.some(change => change.path === state.path && change.kind === "gone");
    const moved = isGone ? movedTo(state.path, state.version, recent, files) ?? await movedAndChanged(newFiles(state.path, recent, files)) : null;
    if (moved !== null && untouched() && !state.conflict) {
      const from = state.path;
      tabSet.rename(from, moved);
      await open(moved);
      if (state.path === moved) setStatus(`${from} moved to ${moved}; the editor follows it.`, "ok", "File moved");
    }
    if (!state.play && added.some(change => change.path === state.path && (change.version !== state.version || gone === state.path) && !mine(change))) await followDisk();
    if (added.length) list.changed(added.map(change => change.path));
    if (!state.play && added.some(change => imported.covers(state.path, change.path))) {
      refreshImports(state.path, checkedText || state.stored, true);
    }
    if (light()) for (const p of Object.values(panes)) render(p);
  } finally {
    polling = false;
  }
}

/** Whether the folder was asked once for the view it opens in. */
let surfaceTaken = false;

async function listFiles(): Promise<string[]> {
  const response = await fetch("api/files");
  const body = await response.json() as { root?: string; project?: string | null; branch?: string | null; files?: string[]; code?: string[]; library?: string[]; surface?: string | null; system?: string[]; error?: string };
  if (!response.ok || !body.files) throw new Error(body.error ?? response.statusText);
  // The folder says in which form its files are shown (`surface` in its
  // axiom.axiom): the view the page opens in, until someone chooses one here.
  if (!surfaceTaken) {
    surfaceTaken = true;
    let kept: string | null = null;
    try { kept = addressedView() ?? localStorage.getItem("axiom-editor-mode"); } catch { /* storage is optional */ }
    if (!kept && (body.surface === "braces" || isBeside(body.surface)) && body.surface !== state.mode) setMode(body.surface, false, false);
  }
  const root = element<HTMLElement>("#root-name");
  // The desktop app without a folder: its name's place opens one (`wireMenus`).
  // The project by the name its README.axiom gives it, else the folder's; the branch quiet beside it, the whole path in the tooltip.
  labelled(root, "folder", body.project || (body.root ?? "").replace(/\/+$/, "").split("/").pop() || (DESKTOP ? "Open folder…" : ""));
  branchName = body.branch ?? "";
  statusBarSoon();
  if (body.branch) {
    const branch = document.createElement("span");
    branch.className = "branch";
    branch.textContent = body.branch;
    root.append(branch);
  }
  root.title = [body.root ?? "", body.branch ? `on ${body.branch}` : ""].filter(Boolean).join(", ");
  // The code in other languages is listed with the files of the folder; the standard library after them, as the folder `axiom:`, read only.
  codeFiles = body.code ?? [];
  const shown = [...body.files, ...codeFiles, ...(body.library ?? [])];
  folderFiles = body.files;
  // A listed file establishes its parent even before the file is open.
  folderDirectories = [...new Set([...folderFiles, ...codeFiles]
    .filter(path => path.includes("/")).map(path => sourceUri(path.slice(0, path.lastIndexOf("/")))))];
  list.setSystem(body.system ?? []);
  list.setFiles(shown);
  if (!tabsFolder) {
    tabsFolder = tabsKey(body.root ?? "");
    tabSet = TabSet.read(stored(tabsFolder), shown);
    // The room is kept for each folder; a folder seen for the first time starts as the arrangement says.
    roomKey = `axiom-editor-room:${body.root ?? ""}`;
    const paths = new Set(tabSet.tabs.map(tab => tab.path));
    room = Rooms.readRoom(stored(roomKey), tab => tab === Rooms.PICTURE || paths.has(Rooms.pathOf(tab) ?? ""))
      ?? Rooms.startingRoom(tabSet.tabs.map(tab => Rooms.fileTab(tab.path)), tabSet.current ? Rooms.fileTab(tabSet.current) : null, pictureShown, arrangement);
  }
  tabSet.present(shown);
  drawTabs();
  await readSettings(body.files);
  await takeOwnNotation();
  return body.files;
}

function wire(p: Pane): void {
  p.input.addEventListener("input", () => typed(p));
  p.input.addEventListener("focus", () => { state.active = p.surface; markActive(); showCaret(p); });
  p.input.addEventListener("blur", () => { flushEdit(); if (state.mode === "both" && p.valid) reset(p); });
  p.input.addEventListener("keydown", event => {
    if (settings.vim && p.vim.key(event)) { event.preventDefault(); return; }
    if (event.key === "Tab" && !event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey) {
      event.preventDefault();
      if (settings.vim && p.vim.mode !== "insert") return;
      const { value, selectionStart: start, selectionEnd: end } = p.input;
      // Lines selected move in together; otherwise a ghost line is written, or one level.
      if (value.slice(start, end).includes("\n")) apply(p, indent(value, start, end));
      else if (!completeGhost(p)) insert(p, "    ");
      return;
    }
    const change = lineCommand(p, event);
    if (change === undefined) return;
    event.preventDefault();
    if (change && !state.readOnly && !(settings.vim && p.vim.mode !== "insert")) apply(p, change);
  });
  showCaret(p);
}

/**
 * The commands on whole lines (web/src/lines.ts) a key asks for: Shift+Tab,
 * Enter, Cmd/Ctrl+/, Option/Alt with Up or Down, the same with Shift, and
 * Shift+Cmd/Ctrl+K. Undefined for a key that is none of them; null for one
 * that changes nothing here (the first line moved up).
 */
function lineCommand(p: Pane, event: KeyboardEvent): Edit | null | undefined {
  if (event.isComposing) return undefined;
  const { value, selectionStart: start, selectionEnd: end } = p.input;
  const primary = MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
  const plain = !event.metaKey && !event.ctrlKey && !event.altKey;
  if (event.key === "Tab" && event.shiftKey && plain) return outdent(value, start, end);
  if (event.key === "Enter" && plain && !event.shiftKey) return newline(value, start, end, p.surface === "indent" ? /([{[(]|[:=])\s*$/ : undefined);
  if (event.key === "/" && primary && !event.altKey && !event.shiftKey) return toggleComment(value, start, end);
  if ((event.key === "ArrowUp" || event.key === "ArrowDown") && event.altKey && !event.metaKey && !event.ctrlKey) {
    const way = event.key === "ArrowUp" ? -1 : 1;
    return event.shiftKey ? duplicateLines(value, start, end, way) : moveLines(value, start, end, way);
  }
  if (event.key.toLowerCase() === "k" && primary && event.shiftKey && !event.altKey) return deleteLines(value, start, end);
  return undefined;
}

/** Writes a change through the browser's editing, so undo takes it back, and selects what it says. */
function apply(p: Pane, change: Edit): void {
  if (change.text === "") {
    p.input.focus();
    p.input.setSelectionRange(change.from, change.to);
    document.execCommand("delete");
  } else {
    insert(p, change.text, change.from, change.to);
  }
  p.input.setSelectionRange(change.start, change.end);
  moved(p);
}

/**
 * The bar over the text for find, replace and go to line (web/src/find.ts):
 * Cmd/Ctrl+F finds, Option/Alt+Cmd/Ctrl+F also replaces, Ctrl+G goes to a
 * line. It works on the text in front; Escape closes it and gives the text
 * the focus back with the match selected.
 */
type FindMode = "find" | "replace" | "line";
const findBar = element<HTMLElement>(".find-bar");
const findQuery = element<HTMLInputElement>(".find-bar .find-query");
const findCount = element<HTMLElement>(".find-bar .find-count");
const findReplace = element<HTMLInputElement>(".find-bar .find-replace");
let findText = "";

function openFind(mode: FindMode): void {
  const p = panes[state.active];
  if (mode === "replace" && state.readOnly) mode = "find";
  if (mode !== "line" && findBar.dataset.mode === "line") findQuery.value = findText;
  findBar.dataset.mode = mode;
  findBar.hidden = false;
  findQuery.placeholder = mode === "line" ? `Line, or line:column (1–${p.input.value.split("\n").length})` : "Find";
  const { value, selectionStart: start, selectionEnd: end } = p.input;
  if (mode === "line") findQuery.value = "";
  else if (start !== end && !value.slice(start, end).includes("\n")) findQuery.value = value.slice(start, end);
  findQuery.focus();
  findQuery.select();
  countFinds();
}

function closeFind(back = true): void {
  if (findBar.hidden) return;
  if (findBar.dataset.mode !== "line") findText = findQuery.value;
  findBar.hidden = true;
  if (back) { const p = panes[state.active]; p.input.focus(); p.view.draw(true); }
}

/** "3 of 12", "No match", or for go to line the lines there are. */
function countFinds(): void {
  const p = panes[state.active];
  if (findBar.dataset.mode === "line") { findCount.textContent = ""; return; }
  const matches = matchesOf(p.input.value, findQuery.value);
  const at = matchAt(matches, p.input.selectionStart, p.input.selectionEnd);
  findCount.textContent = !findQuery.value ? "" : !matches.length ? "No match" : at ? `${at} of ${matches.length}` : `${matches.length}`;
  findBar.classList.toggle("none", Boolean(findQuery.value) && !matches.length);
}

/** Selects the next match (or the one before) and brings it into view; `from` the caret's start when typing. */
function findNext(way: 1 | -1, typing = false): void {
  const p = panes[state.active];
  const matches = matchesOf(p.input.value, findQuery.value);
  const start = p.input.selectionStart;
  const index = nextMatch(matches, start, typing ? -1 : p.input.selectionEnd, way);
  if (index >= 0) select(p, matches[index][0], matches[index][1]);
  countFinds();
}

function select(p: Pane, start: number, end: number): void {
  p.input.setSelectionRange(start, end);
  // The line comes to the middle of the view only when it is not in it.
  const line = p.input.value.slice(0, start).split("\n").length - 1, seen = p.view.visibleRange();
  if (!seen || line + 1 < seen.startLine || line + 1 > seen.endLine) p.view.reveal(line);
  p.view.settle();
  moved(p);
}

function replaceFound(all: boolean): void {
  const p = panes[state.active];
  if (state.readOnly) return;
  const { value } = p.input;
  const matches = matchesOf(value, findQuery.value);
  if (!matches.length) { countFinds(); return; }
  const by = findReplace.value;
  if (all) {
    // One edit from the first match to the last, so one undo takes them all back.
    const from = matches[0][0], to = matches[matches.length - 1][1];
    const written = replaceAll(value.slice(from, to), matchesOf(value.slice(from, to), findQuery.value), by);
    insert(p, written, from, to);
    findQuery.focus();
    select(p, from, from + written.length);
    findCount.textContent = `${matches.length} replaced`;
    return;
  }
  const at = matchAt(matches, p.input.selectionStart, p.input.selectionEnd);
  if (!at) { findNext(1); return; }
  const [s, e] = matches[at - 1];
  insert(p, by, s, e);
  findQuery.focus();
  p.input.setSelectionRange(s + by.length, s + by.length);
  findNext(1, true);
}

function goToLine(): void {
  const p = panes[state.active];
  const at = lineOffset(p.input.value, findQuery.value);
  if (at === null) { findCount.textContent = "Not a line"; return; }
  closeFind(false);
  p.input.focus();
  select(p, at, at);
  p.view.draw(true);
}

function wireFind(): void {
  findQuery.addEventListener("input", () => { if (findBar.dataset.mode !== "line") findNext(1, true); });
  findQuery.addEventListener("keydown", event => {
    if (event.key === "Enter") {
      event.preventDefault();
      if (findBar.dataset.mode === "line") goToLine();
      else findNext(event.shiftKey ? -1 : 1);
    } else if (event.key === "Escape") { event.preventDefault(); closeFind(); }
  });
  findReplace.addEventListener("keydown", event => {
    if (event.key === "Enter") { event.preventDefault(); replaceFound(event.metaKey || event.ctrlKey); }
    else if (event.key === "Escape") { event.preventDefault(); closeFind(); }
  });
  element<HTMLButtonElement>(".find-bar .find-next").addEventListener("click", () => findNext(1));
  element<HTMLButtonElement>(".find-bar .find-prev").addEventListener("click", () => findNext(-1));
  element<HTMLButtonElement>(".find-bar .replace-one").addEventListener("click", () => replaceFound(false));
  element<HTMLButtonElement>(".find-bar .replace-all").addEventListener("click", () => replaceFound(true));
  element<HTMLButtonElement>(".find-bar .find-close").addEventListener("click", () => closeFind());
  document.addEventListener("keydown", event => {
    const primary = MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
    let mode: FindMode | null = null;
    if (primary && event.code === "KeyF" && !event.shiftKey) mode = event.altKey ? "replace" : "find";
    else if (event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey && event.code === "KeyG") mode = "line";
    else if (primary && event.code === "KeyH" && !MAC && !event.shiftKey && !event.altKey) mode = "replace";
    if (!mode) return;
    event.preventDefault();
    openFind(mode);
  });
}

/**
 * A new file (the button over the files, Cmd/Ctrl+N, the palette): a name
 * and what it starts with, empty or a UI that the picture draws at once in
 * its tab Html (2026-12-10).
 * The server makes it with `POST api/file` and replaces nothing.
 */
const newFileButton = element<HTMLButtonElement>("#new-file");
const newFileForm = element<HTMLFormElement>(".new-file");
const newFileName = element<HTMLInputElement>(".new-file .new-file-name");
const newFileKind = element<HTMLSelectElement>(".new-file .new-file-kind");

/** What a new UI file starts with: a part of axiom:ui with a state and a button, as examples/ui/counter.axiom. */
const UI_START = `// A UI of your own. While the caret is in Page, the picture draws it in its
// tab Html; a press on Add changes count there (docs/sketch/62-events.axiom).
import { Column, Title, Label, Button, plus } from "axiom:ui"

count: Number = 0

Column Page {
    gap = md
    padding = md
    Title "Hello"
    Label "Pressed $count times"
    Button Add {
        icon = plus
        tone = accent
        press {
            count = count + 1
        }
    }
}
`;

/** The form for a new file; `folder` (from the context menu of the files) is written in front of its name. */
function showNewFile(kind: "empty" | "ui", folder = ""): void {
  setFilesHidden(false);
  newFileKind.value = kind;
  newFileForm.hidden = false;
  const prefix = folder ? `${folder}/` : "";
  if (!newFileName.value || folder) newFileName.value = prefix + (kind === "ui" ? "ui.axiom" : "");
  newFileName.focus();
  if (folder) newFileName.setSelectionRange(prefix.length, newFileName.value.length);
  else newFileName.select();
}

/** The folder a new file from the context menu goes into: the folder right-clicked, or the one of the file. */
function aimedFolder(): string {
  if (!aimed.path) return "";
  if (aimed.folder) return aimed.path;
  return aimed.path.includes("/") ? aimed.path.slice(0, aimed.path.lastIndexOf("/")) : "";
}

function hideNewFile(back = true): void {
  newFileForm.hidden = true;
  newFileName.value = "";
  if (back) panes[state.active].input.focus();
}

async function makeNewFile(): Promise<void> {
  let path = newFileName.value.trim().replace(/^\/+/, "");
  if (!path) return;
  // A name without an ending is a file of the language; one with an ending keeps it, and the server says whether it takes it (code, serve.rs `is_code`).
  if (!/\.[^/.]+$/.test(path)) path += ".axiom";
  const ui = newFileKind.value === "ui";
  const response = await fetch(`api/file?path=${encodeURIComponent(path)}`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-axiom-editor": "1" },
    body: JSON.stringify({ text: ui ? UI_START : "" }),
  });
  if (!response.ok) {
    const body = await response.json().catch(() => ({})) as { error?: string };
    setStatus(`${path} could not be made: ${body.error ?? response.statusText}.`, "error", response.status === 409 ? "Already there" : "Not made");
    newFileName.focus();
    return;
  }
  hideNewFile(false);
  await listFiles();
  await open(path);
  if (!ui) { panes[state.active].input.focus(); return; }
  // The caret in Page, the picture shown with its tab Html.
  setPicture(true);
  chooseWay("Html");
  const p = panes.braces, at = p.input.value.indexOf("Column Page");
  if (state.mode !== "braces" && state.mode !== "both") setMode("braces");
  p.input.focus();
  if (at >= 0) p.input.setSelectionRange(at + 7, at + 7);
  moved(p);
  showWays();
  drawPicture();
}

function wireNewFile(): void {
  newFileButton.addEventListener("click", () => (newFileForm.hidden ? showNewFile("empty") : hideNewFile()));
  newFileForm.addEventListener("submit", event => { event.preventDefault(); void makeNewFile(); });
  newFileName.addEventListener("keydown", event => { if (event.key === "Escape") { event.preventDefault(); hideNewFile(); } });
  newFileKind.addEventListener("keydown", event => {
    if (event.key === "Enter") { event.preventDefault(); void makeNewFile(); }
    else if (event.key === "Escape") { event.preventDefault(); hideNewFile(); }
  });
}

/** Closes the open file's tab (Cmd/Ctrl+W), or the tab right-clicked; in the playground there is none. */
function closeOpenTab(): void {
  if (shownLive) { live?.leave(); return; }
  // The tab in its group: a file standing in another group too stays there.
  const aim = aimedTab();
  if (aim) void closeIn(aim.group.id, aim.tab);
}

/**
 * What a context menu was opened on (web/src/menu.ts): a file, a folder or
 * a tab by its path, a part of the picture by its place in the text of a
 * view. Its commands act on it; from the palette, with nothing aimed at,
 * they act on the open file and the caret.
 */
let aimed: { path?: string; folder?: boolean; at?: number; group?: string; tab?: string; part?: { surface: Surface; start: number; end: number } } = {};
/** The desktop app answers the page through its own scheme (desktop/src-tauri/src/main.rs). */
const DESKTOP = location.protocol === "axiom:";

/** The folder the desktop app is open on and those opened before, most recent first (`GET api/folders`, desktop/src-tauri/src/main.rs). */
let folders: { current: string | null; recent: { path: string; name: string }[] } = { current: null, recent: [] };

async function readFolders(): Promise<void> {
  if (!DESKTOP) return;
  try {
    const response = await fetch("api/folders");
    if (response.ok) folders = await response.json() as typeof folders;
  } catch { /* the list is only a help */ }
}

/**
 * Opens another folder in the desktop app while it runs (2026-12-10): one of the recent ones, else the folder dialog,
 * where a new folder can be made. What is typed is saved first; the page
 * then starts over on the new folder, with its own tabs.
 */
async function openFolder(recent?: number): Promise<void> {
  if (live?.busy) {
    setStatus("Wait for the live changes to sync before opening another folder.", "error");
    return;
  }
  await flushSave();
  const response = await fetch(`api/open-folder${recent === undefined ? "" : `?recent=${recent}`}`, { method: "POST", headers: { "x-axiom-editor": "1" } });
  const body = await response.json().catch(() => ({})) as { opened?: boolean; error?: string };
  if (!response.ok) { setStatus(`The folder could not be opened: ${body.error ?? response.statusText}.`, "error", "Not opened"); return; }
  if (body.opened) location.replace(`${location.protocol}//${location.host}/`);
}

/**
 * In the desktop app the bar is the title bar too (2026-12-11): the window's buttons stand in it, a press on an
 * empty place of it moves the window and a double press zooms it, as the
 * title bar did (`POST api/window/drag`, `api/window/zoom`,
 * desktop/src-tauri/src/main.rs). Its buttons and fields stay what they are.
 */
function wireWindowBar(): void {
  const bar = element<HTMLElement>("header");
  const own = (target: EventTarget | null) =>
    target instanceof Element && target.closest("button, input, select, textarea, a, [role=button], [role=group]") !== null;
  const ask = (what: "drag" | "zoom") => { void fetch(`api/window/${what}`, { method: "POST", headers: { "x-axiom-editor": "1" } }).catch(() => undefined); };
  bar.addEventListener("mousedown", event => {
    if (event.button !== 0 || own(event.target)) return;
    event.preventDefault();
    if (event.detail === 2) ask("zoom"); else ask("drag");
  });
}

/** The commands that open a folder opened before, the open one left out. */
function recentFolderCommands(): Command[] {
  return folders.recent.flatMap((folder, index) => {
    if (folder.path === folders.current) return [];
    const parent = folder.path.replace(/\/+$/, "").split("/").slice(-2, -1)[0];
    return [{ name: `Open recent: ${folder.name}${parent ? ` (${parent})` : ""}`, feature: "Open a folder", key: "", run: () => { void openFolder(index); } }];
  });
}

/** The path the file commands act on: the one aimed at, else the open file. */
const aimedPath = (): string => aimed.path ?? (state.play ? "" : state.path);

async function copyText(text: string, what: string): Promise<void> {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    // A page without the clipboard's interface copies through a field of its own.
    const field = document.createElement("textarea");
    field.value = text;
    document.body.append(field);
    field.select();
    document.execCommand("copy");
    field.remove();
    panes[state.active].input.focus();
  }
  setStatus(`${what} copied.`, "ok", "Copied");
}

/** Cut, Copy and Paste of the menu on the text in front: what the keys do, through the browser's editing. */
function clip(how: "cut" | "copy" | "paste"): void {
  const p = panes[state.active];
  p.input.focus();
  if (how !== "paste") { if (how === "copy" || !state.readOnly) document.execCommand(how); return; }
  if (state.readOnly) return;
  const { selectionStart: from, selectionEnd: to } = p.input;
  navigator.clipboard.readText().then(text => {
    if (text) insert(p, text, from, to);
  }, () => setStatus(`This page may not read the clipboard: paste with ${keyOf("Cmd/Ctrl+V")}.`, "info", "Use the keys"));
}

/**
 * Goes one step back along where the value at the caret comes from, as
 * Cmd/Ctrl+click on it does (web/src/trace.ts, highlight.ts `stepFrom`): to
 * the declaration of a name, to the import a name of another file comes in
 * by and from there into that file, and from the path of an import to its file.
 */
function goToDefinition(): void {
  const p = panes[state.active], at = aimed.at ?? p.input.selectionStart;
  flushEdit();
  const current = p.input.value === p.marksText;
  const file = current ? fileAt(p.files, at) : undefined;
  if (file) { takeStep(p, { uri: file.uri, to: "file" }); return; }
  const mark = current ? p.marks.find(m => m.name !== undefined && m.from <= at && at <= m.to) : undefined;
  const step = mark ? stepFrom({ marks: p.marks, names: p.names, files: p.files }, mark.from) : null;
  if (!step) { setStatus("No name that points at a declaration stands at the caret.", "info", "No declaration"); return; }
  takeStep(p, step);
}

/** The places a person came from by following names: Go back returns to the last one. */
const followed: { path: string; surface: Surface; start: number; end: number }[] = [];

/** Takes a step of the graph of where values come from, and keeps the place it left for Go back. */
function takeStep(p: Pane, step: Step): void {
  if (step.uri === undefined || step.uri === uri()) {
    if (step.start === undefined) return;
    remember(p);
    reveal(p, step.start, step.end ?? step.start);
    return;
  }
  const path = decodeURIComponent(new URL(step.uri).pathname).replace(/^\//, "");
  if (!files.includes(path) && !codeFiles.includes(path)) {
    setStatus(`${path} is not a file of this folder: the editor cannot open it.`, "info", "Not in the folder");
    return;
  }
  remember(p);
  const text = step.start === undefined ? undefined : besideOpen().find(source => source.uri === step.uri)?.text;
  void openAt(path, text === undefined ? null : text.slice(0, step.start).split("\n").length);
}

function remember(p: Pane): void {
  if (state.play || !state.path) return;
  followed.push({ path: state.path, surface: p.surface, start: p.input.selectionStart, end: p.input.selectionEnd });
  if (followed.length > 100) followed.shift();
}

/** Returns to the place the last followed step left. */
async function goBack(): Promise<void> {
  const last = followed.pop();
  if (!last) { setStatus("No step to go back to: Cmd/Ctrl and a click on a name follow it.", "info", "Nothing back"); return; }
  if (last.path !== state.path || state.play) await open(last.path);
  if (last.path !== state.path) return;
  const p = panes[last.surface] ?? panes[state.active];
  const length = p.input.value.length;
  reveal(p, Math.min(last.start, length), Math.min(last.end, length));
}

/** Asks for a new name and renames the file aimed at through the folder (`POST api/rename`); its tab and the editor follow. */
async function renameFile(): Promise<void> {
  const from = aimedPath();
  if (!from || isLibrary(from)) return;
  const slash = from.lastIndexOf("/") + 1, dot = from.lastIndexOf(".");
  const to = await askPerson(`Rename ${from} to:`, "Rename", { value: from, select: [slash, dot > slash ? dot : from.length] });
  if (!to || to === from) return;
  await flushSave();
  const response = await fetch(`api/rename?path=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`, { method: "POST", headers: { "x-axiom-editor": "1" } });
  if (!response.ok) {
    const body = await response.json().catch(() => ({})) as { error?: string };
    setStatus(`${from} was not renamed: ${body.error ?? response.statusText}.`, "error", response.status === 409 ? "Already there" : "Not renamed");
    return;
  }
  if (tabSet.has(from)) { tabSet.rename(from, to); drawTabs(); }
  await listFiles();
  if (state.path === from && !state.play) await open(to);
  setStatus(`${from} is now ${to}.`, "ok", "Renamed");
}

/** Asks first, then deletes the file aimed at through the folder (`DELETE api/file`); its tab closes. */
async function deleteFile(): Promise<void> {
  const path = aimedPath();
  if (!path || isLibrary(path)) return;
  const yes = await askPerson(`Delete ${path}? The editor cannot bring it back.`, "Delete", { danger: true });
  if (yes === null) return;
  await flushSave();
  const response = await fetch(`api/file?path=${encodeURIComponent(path)}`, { method: "DELETE", headers: { "x-axiom-editor": "1" } });
  if (!response.ok) {
    const body = await response.json().catch(() => ({})) as { error?: string };
    setStatus(`${path} was not deleted: ${body.error ?? response.statusText}.`, "error", "Not deleted");
    return;
  }
  if (tabSet.has(path)) await closeTab(path);
  else if (state.path === path && !state.play) await openPlay();
  await listFiles();
  setStatus(`${path} is deleted.`, "ok", "Deleted");
}

/** The desktop app shows the file aimed at in the Finder (`POST api/reveal`, desktop/src-tauri/src/main.rs). */
async function showInFinder(): Promise<void> {
  const path = aimedPath();
  if (!path || isLibrary(path)) return;
  const response = await fetch(`api/reveal?path=${encodeURIComponent(path)}`, { method: "POST", headers: { "x-axiom-editor": "1" } });
  if (!response.ok) setStatus(`The Finder could not show ${path}.`, "error", "Not shown");
}

/** Closes every tab but the one aimed at (or the open one), or those right of it. */
async function closeOtherTabs(right: boolean): Promise<void> {
  // The other tabs of the group the tab stands in (docs/sketch/67-panels.axiom).
  const aim = aimedTab();
  if (!aim) return;
  const at = aim.group.tabs.indexOf(aim.tab);
  const closing = aim.group.tabs.filter((_, i) => right ? i > at : i !== at);
  const path = Rooms.pathOf(aim.tab);
  if (path !== null && state.path !== path && closing.includes(Rooms.fileTab(state.path))) await open(path);
  for (const other of closing) await closeIn(aim.group.id, other);
}

/** The part of the picture aimed at: its text in its view. */
function aimedPart(): { p: Pane; start: number; end: number } | null {
  const part = aimed.part;
  return part ? { p: panes[part.surface], start: part.start, end: part.end } : null;
}

/** Shows the tab after (`1`) or before (`-1`) the open one, round at the ends (Ctrl+Tab, Shift+Ctrl+Tab). */
function stepTab(way: 1 | -1): void {
  const { tabs } = tabSet;
  if (!tabs.length) return;
  const at = tabs.findIndex(tab => tab.path === tabSet.current);
  const next = at < 0 ? tabs[0] : tabs[(at + way + tabs.length) % tabs.length];
  void selectTab(next.path);
}

/** A command on whole lines for the palette: on the text in front, not while it is read only. */
const onLines = (make: (text: string, start: number, end: number) => Edit | null) => (): void => {
  const p = panes[state.active];
  if (state.readOnly) return;
  const change = make(p.input.value, p.input.selectionStart, p.input.selectionEnd);
  if (change) apply(p, change);
};

/**
 * Every command of the editor for the palette (web/src/commands.ts), each
 * with the entry of web/features.axiom it is part of; the keys the page
 * description sets are read from it.
 */
function commands(showFilter: () => void): Command[] {
  const { keys } = page, mod = (key: string) => `Cmd/Ctrl+${key.toUpperCase()}`;
  return [
    { name: "Find", feature: "Find and replace", key: "Cmd/Ctrl+F", run: () => openFind("find") },
    { name: "Replace", feature: "Find and replace", key: "Option/Alt+Cmd/Ctrl+F", run: () => openFind("replace") },
    { name: "Go to line", feature: "Go to line", key: "Ctrl+G", run: () => openFind("line") },
    { name: "Toggle comment", feature: "Toggle comment", key: "Cmd/Ctrl+/", run: onLines(toggleComment) },
    { name: "Indent lines", feature: "Shift+Tab", key: "Tab", run: onLines(indent) },
    { name: "Outdent lines", feature: "Shift+Tab", key: "Shift+Tab", run: onLines(outdent) },
    { name: "Move line up", feature: "Move a line", key: "Option/Alt+Up", run: onLines((text, start, end) => moveLines(text, start, end, -1)) },
    { name: "Move line down", feature: "Move a line", key: "Option/Alt+Down", run: onLines((text, start, end) => moveLines(text, start, end, 1)) },
    { name: "Duplicate line", feature: "Duplicate a line", key: "Shift+Option/Alt+Down", run: onLines((text, start, end) => duplicateLines(text, start, end, 1)) },
    { name: "Delete line", feature: "Delete a line", key: "Shift+Cmd/Ctrl+K", run: onLines(deleteLines) },
    { name: "Cut", feature: "Cut, copy, paste", key: "Cmd/Ctrl+X", run: () => clip("cut") },
    { name: "Copy", feature: "Cut, copy, paste", key: "Cmd/Ctrl+C", run: () => clip("copy") },
    { name: "Paste", feature: "Cut, copy, paste", key: "Cmd/Ctrl+V", run: () => clip("paste") },
    { name: "Go to definition", feature: "Go to definition", key: "Cmd/Ctrl+click", run: goToDefinition },
    { name: "Go back", feature: "Go to definition", key: "Ctrl+-", run: () => { void goBack(); } },
    { name: "Command palette", feature: "Command palette", key: "Shift+Cmd/Ctrl+P", run: () => openPalette(showFilter), palette: false },
    { name: "New file", feature: "New file", key: "Cmd/Ctrl+N", run: () => showNewFile("empty", aimedFolder()) },
    { name: "New UI file", feature: "New file", key: "", run: () => showNewFile("ui", aimedFolder()) },
    { name: "Open the UI example", feature: "UI", key: "", run: () => { void openExample(); } },
    { name: "Rename file", feature: "Rename, delete", key: "", run: () => { void renameFile(); } },
    { name: "Delete file", feature: "Rename, delete", key: "", run: () => { void deleteFile(); } },
    { name: "Copy path", feature: "Copy path", key: "", run: () => { const path = aimedPath(); if (path) void copyText(path, path); } },
    { name: "Show in the files", feature: "Show in the files", key: "", run: () => {
      const path = aimedPath();
      if (!path) return;
      setFilesHidden(false);
      list.reveal(path);
    } },
    ...(DESKTOP ? [{ name: "Show in Finder", feature: "Show in Finder", key: "", run: () => { void showInFinder(); } }] : []),
    ...(DESKTOP ? [
      { name: "Open folder…", feature: "Open a folder", key: "Cmd/Ctrl+O", run: () => { void openFolder(); } },
      { name: "Show folder in Finder", feature: "Open a folder", key: "", run: () => { void fetch("api/reveal", { method: "POST", headers: { "x-axiom-editor": "1" } }); } },
      ...recentFolderCommands(),
    ] : []),
    { name: "Close tab", feature: "Close the tab", key: "Cmd/Ctrl+W", run: closeOpenTab },
    { name: "Close other tabs", feature: "Close the tab", key: "", run: () => { void closeOtherTabs(false); } },
    { name: "Close tabs to the right", feature: "Close the tab", key: "", run: () => { void closeOtherTabs(true); } },
    { name: "Split right", feature: "Panels", key: "Cmd/Ctrl+\\", run: () => splitTab("right") },
    { name: "Split down", feature: "Panels", key: "", run: () => splitTab("bottom") },
    { name: "Move to other group", feature: "Panels", key: "", run: moveToOtherGroup },
    { name: "Jump to the text", feature: "Context menus", key: "", palette: false, run: () => {
      const part = aimedPart();
      if (!part) return;
      if (part.p.surface === "braces" && !nestedShown()) setMode("braces", false);
      reveal(part.p, part.start, part.end);
    } },
    { name: "Copy part", feature: "Context menus", key: "", palette: false, run: () => {
      const part = aimedPart();
      if (part) void copyText(part.p.input.value.slice(part.start, part.end), "The part's text");
    } },
    { name: "Next tab", feature: "Next and previous tab", key: "Ctrl+Tab", run: () => stepTab(1) },
    { name: "Previous tab", feature: "Next and previous tab", key: "Shift+Ctrl+Tab", run: () => stepTab(-1) },
    { name: "Show or hide the files", feature: "Files", key: mod(keys.toggleFiles), run: () => setFilesHidden(!document.body.classList.contains("files-hidden")) },
    { name: "Filter files", feature: "Filter", key: mod(keys.filter), run: showFilter },
    { name: "Show or hide the picture", feature: "Picture", key: mod(keys.picture), run: () => setPicture(!pictureShown) },
    { name: "Next form: Nested, Indented, Stream", feature: "Nested, Indented, Stream", key: mod(keys.switchView), run: toggle },
    { name: "Focus: off, 1, 2", feature: "Focus", key: mod(keys.focus), run: cycleFocus },
    { name: "Settings", feature: "Settings", key: mod(keys.settings), run: () => setSettingsShown(true) },
    { name: "What the editor can do", feature: "What the editor can do", key: "", run: () => { void setFeaturesShown(true); } },
    { name: "Open the playground", feature: "Playground", key: "", run: () => { void openPlay(); } },
  ];
}

/** A shortcut as written in web/features.axiom, as this machine writes it. */
const keyOf = (key: string) => (MAC ? key.replace(/Cmd\/Ctrl/g, "Cmd").replace(/Option\/Alt/g, "Option") : key.replace(/Cmd\/Ctrl/g, "Ctrl").replace(/Option\/Alt/g, "Alt"));

const palette = element<HTMLElement>(".palette");
const paletteQuery = element<HTMLInputElement>(".palette .palette-query");
const paletteList = element<HTMLElement>(".palette .palette-list");
let paletteAll: Command[] = [], paletteShown: Command[] = [], paletteAt = 0;

/** Shift+Cmd/Ctrl+P: every command with its shortcut, found by typing; Enter runs the one marked. */
function openPalette(showFilter: () => void): void {
  aimed = {};
  paletteAll = commands(showFilter).filter(command => command.palette !== false);
  palette.hidden = false;
  paletteQuery.value = "";
  drawPalette();
  paletteQuery.focus();
}

function closePalette(back = true): void {
  if (palette.hidden) return;
  palette.hidden = true;
  if (back) panes[state.active].input.focus();
}

function drawPalette(): void {
  paletteShown = matchCommands(paletteAll, paletteQuery.value);
  paletteAt = Math.min(paletteAt, Math.max(paletteShown.length - 1, 0));
  paletteList.replaceChildren(...paletteShown.map((command, index) => {
    const item = document.createElement("li");
    item.setAttribute("role", "option");
    item.setAttribute("aria-selected", String(index === paletteAt));
    const name = document.createElement("span");
    name.textContent = command.name;
    item.append(name);
    if (command.key) {
      const key = document.createElement("kbd");
      key.textContent = keyOf(command.key);
      item.append(key);
    }
    item.addEventListener("mousedown", event => { event.preventDefault(); runPalette(index); });
    return item;
  }));
  if (!paletteShown.length) {
    const none = document.createElement("li");
    none.className = "none";
    none.textContent = "No command";
    paletteList.append(none);
  }
  paletteList.children[paletteAt]?.scrollIntoView({ block: "nearest" });
}

function runPalette(index: number): void {
  const command = paletteShown[index];
  if (!command) return;
  closePalette();
  command.run();
}

function wirePalette(): void {
  paletteQuery.addEventListener("input", () => { paletteAt = 0; drawPalette(); });
  paletteQuery.addEventListener("keydown", event => {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const count = paletteShown.length;
      if (count) paletteAt = (paletteAt + (event.key === "ArrowDown" ? 1 : count - 1)) % count;
      drawPalette();
    } else if (event.key === "Enter") { event.preventDefault(); runPalette(paletteAt); }
    else if (event.key === "Escape") { event.preventDefault(); closePalette(); }
  });
  paletteQuery.addEventListener("blur", () => closePalette(false));
  document.addEventListener("keydown", event => {
    const primary = MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey;
    if (primary && event.code === "KeyW" && !event.shiftKey && !event.altKey) { event.preventDefault(); closeOpenTab(); }
    else if (event.key === "Tab" && event.ctrlKey && !event.metaKey && !event.altKey) { event.preventDefault(); stepTab(event.shiftKey ? -1 : 1); }
    // Back along the names followed, as in VS Code.
    else if (event.key === "-" && event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey) { event.preventDefault(); void goBack(); }
  });
}

/**
 * The context menus (web/src/menu.ts). A right click on the text, a file
 * or folder of the list, a tab, a part of the picture (Boxes, Docs, the
 * roots and the page of Html) opens the commands of the palette that act on
 * it. In the desktop app the menu of the web view (Reload, Inspect) is
 * never shown; fields keep theirs, for their own cut and paste.
 */
const contextMenu = new ContextMenu();
function wireMenus(showFilter: () => void): void {
  const openMenu = (where: Where, x: number, y: number, target: typeof aimed) => {
    aimed = target;
    const all = commands(showFilter);
    const names = where === "root" ? [...MENUS.root, "-", ...recentFolderCommands().map(command => command.name)] : MENUS[where];
    contextMenu.show(x, y, entriesOf(all, names).map(entry => entry === "-" ? entry : { ...entry, key: entry.key && keyOf(entry.key) }), () => { aimed = {}; });
  };
  const at = (event: MouseEvent, target: Element) => {
    // A menu asked from the keyboard opens at what it is for.
    if (event.clientX || event.clientY) return [event.clientX, event.clientY];
    const box = target.getBoundingClientRect();
    return [box.left + 8, box.top + Math.min(box.height, 24)];
  };
  document.addEventListener("contextmenu", event => {
    const target = event.target instanceof Element ? event.target : null;
    const found = target ? menuFor(target) : null;
    if (!found) {
      if (DESKTOP && !target?.closest("input, textarea, [contenteditable]")) event.preventDefault();
      return;
    }
    event.preventDefault();
    const [x, y] = at(event, target!);
    openMenu(found.where, x, y, found.aimed);
  });
  // In the desktop app the name of the folder over the files opens its menu: another folder, a recent one, the Finder.
  const rootName = element<HTMLElement>("#root-name");
  if (DESKTOP) {
    document.body.classList.add("desktop");
    wireWindowBar();
    rootName.setAttribute("role", "button");
    rootName.tabIndex = 0;
    rootName.setAttribute("aria-haspopup", "menu");
    const openRoot = () => {
      const box = rootName.getBoundingClientRect();
      void readFolders().then(() => openMenu("root", box.left, box.bottom + 2, {}));
    };
    rootName.addEventListener("click", openRoot);
    rootName.addEventListener("keydown", event => { if (event.key === "Enter" || event.key === " ") { event.preventDefault(); openRoot(); } });
    void readFolders();
  }
  uiMenu = (x, y, path, root) => {
    const text = panes.braces.input.value, whole = blockAt(text, root.start);
    const part = path ? partOf(text, whole.start, whole.end, path) : whole;
    openMenu("picture", x, y, { part: { surface: "braces", start: part.start, end: part.end } });
  };
}

/** What a right click on `target` opens: the menu, and what it acts on. */
function menuFor(target: Element): { where: Where; aimed: typeof aimed } | null {
  const pane = target.closest<HTMLElement>(".pane");
  if (pane && target.closest(".editor")) {
    const p = Object.values(panes).find(candidate => candidate.root === pane);
    if (p && p.surface !== state.active) p.input.focus();
    // A name under the pointer is the one Go to definition follows (its colour says where it starts, web/src/highlight.ts).
    const name = target.closest<HTMLElement>("[data-n][data-at]");
    return { where: "text", aimed: name ? { at: Number(name.dataset.at) } : {} };
  }
  const file = target.closest<HTMLElement>("#files button.file[data-path]");
  if (file) return isLibrary(file.dataset.path!) ? null : { where: "file", aimed: { path: file.dataset.path } };
  const folder = target.closest<HTMLElement>("#files button.folder[data-key]");
  // The row System is no folder of the disk: it has no menu.
  if (folder) return isLibrary(folder.dataset.key!) || folder.classList.contains("system") ? null : { where: "folder", aimed: { path: folder.dataset.key, folder: true } };
  if (DESKTOP && target.closest("#root-name")) return { where: "root", aimed: {} };
  const tab = target.closest<HTMLElement>(".tabs [role=tab][data-path], .tabs [role=tab][data-tab]");
  if (tab) return { where: "tab", aimed: { path: tab.dataset.path, group: tab.dataset.group, tab: tab.dataset.tab } };
  const part = target.closest<HTMLElement>(".picture [data-start][data-end]");
  if (part) {
    const surface = (part.dataset.surface as Surface | undefined) ?? "braces";
    let start = Number(part.dataset.start), end = Number(part.dataset.end);
    // A root of the UI preview and a box name their part where its name stands: in the nested form the part is its whole block.
    if (surface === "braces" && (part.classList.contains("ui-root") || part.classList.contains("box"))) ({ start, end } = blockAt(panes.braces.input.value, start));
    return { where: "picture", aimed: { part: { surface, start, end } } };
  }
  return null;
}
/** Set by `wireMenus`: the menu of a part of the page Html draws (web/src/ui.ts). */
let uiMenu: (x: number, y: number, path: string | null, root: PreviewRoot) => void = () => {};

/** Vim's mode, in the bar, while Vim is on. */
const vimMode = element<HTMLElement>("#vim-mode");
function showVimMode(): void {
  vimMode.hidden = !settings.vim;
  vimMode.textContent = panes[state.active].vim.mode;
  vimMode.dataset.mode = panes[state.active].vim.mode;
}

const focusButton = element<HTMLButtonElement>("#focus-toggle");
const settingsButton = element<HTMLButtonElement>("#settings-toggle");
const settingsPage = element<HTMLElement>(".settings");
const featuresPage = element<HTMLElement>(".features-page");

/** Applies the settings to both panes and keeps them. */
function useSettings(): void {
  if (settings.notation !== shownNotation || settings.words !== shownWords) {
    // Keep the active profile until every pane can switch without losing an edit.
    const open = state.path && !state.draft && !state.code;
    let problem = "";
    if (open && !state.readOnly && (pendingEdit || Object.values(panes).some(p => !p.valid))) {
      problem = "Finish or undo the current edit before changing notation.";
    } else if (open) {
      for (const p of Object.values(panes)) {
        const next = translate("braces", state.stored, p.surface, true);
        if ("error" in next) { problem = next.error.message; break; }
      }
    }
    if (problem) {
      settings.notation = shownNotation;
      settings.words = shownWords;
      setStatus(problem, "error");
      drawSettings();
      return;
    }
    shownNotation = settings.notation;
    shownWords = settings.words;
    if (open) {
      if (state.readOnly) showAgain(state.stored, state.version);
      else for (const p of Object.values(panes)) reset(p);
    }
  }
  saveSettings(settings);
  // The focus is in the bar only while it is on: its level, and a press turns it off.
  focusButton.hidden = settings.focus === 0;
  labelled(focusButton, "focus", `${page.words.focus} ${settings.focus}`);
  focusButton.title = `${page.words.focus} ${settings.focus}: ${["", "the parts around the caret fold to their path", "only the part at the caret"][settings.focus]}. Press to turn it off; ${shortcut(page.keys.focus)} steps through off, 1 and 2.`;
  for (const p of Object.values(panes)) {
    if (!settings.vim && p.vim.mode !== "normal") p.vim.escape();
    showCaret(p);
    render(p);
  }
  showVimMode();
  drawSettings();
}

/** One row of the settings: a name, what it does, and its control. */
type Choice = { name: string; about: string } & (
  | { key: "caret"; options: [Settings["caret"], string][] }
  | { key: "focus"; options: [number, string][] }
  | { key: "notation"; options: [Settings["notation"], string][] }
  | { key: "view"; options: [Mode, string][] }
  | { key: "arrangement"; options: [Arrangement, string][] }
  | { key: "words"; text: string }
  | { key: "blink" | "vim" | "wiring" | "ghosts" | "embeds" | "lines" });
const CHOICES: Choice[] = [
  { key: "caret", name: "Caret", about: "Its shape while you type.", options: [["bar", "Bar"], ["block", "Block"], ["underline", "Underline"]] },
  { key: "blink", name: "Blink", about: "The caret blinks." },
  { key: "vim", name: "Vim", about: "Normal, insert and visual mode; the block caret outside insert." },
  { key: "wiring", name: "Wiring", about: "One colour per member of a set, wherever it is written." },
  { key: "ghosts", name: "Ghost lines", about: "What is open shows as a line that is not there yet; Tab writes it." },
  { key: "embeds", name: "Values on hover", about: "Resting the pointer on a name shows its value, drawn as its type says, where it can be changed." },
  { key: "lines", name: "Whole lines", about: "A finding or an open state tints its whole line." },
  { key: "focus", name: "Focus", about: "1 folds the parts around the caret to their path, 2 shows its part alone.", options: [[0, "Off"], [1, "1"], [2, "2"]] },
  { key: "view", name: "Blocks", about: "How the text is shown, like the notation: nested in braces, indented, as one stream, or nested and indented side by side. The file is saved nested.", options: [["braces", "Nested"], ["indent", "Indented"], ["lines", "Stream"], ["both", "Side by side"]] },
  { key: "arrangement", name: "Arrangement", about: `Where the picture stands: beside the text or below it, a line between them to drag, or one at a time in tabs, Text and Picture in the bar (${shortcut(DEFAULTS.keys.picture)} turns between them).`, options: [["beside", "Beside"], ["below", "Below"], ["tabs", "Tabs"]] },
  { key: "notation", name: "Notation", about: "Choose how you read and type operators. Files use the same signs in every view.", options: [["folder", "Folder default"], ["signs", "Signs"], ["en", "Words"]] },
  { key: "words", name: "Own words", about: "Choose one word per sign, one per line. Use Signs or Words to apply these choices.", text: "\"->\" = \"nach\"\n\"|\" = \"oder\"" },
];

function drawSettings(): void {
  const rows = CHOICES.map(choice => {
    const row = document.createElement("div");
    row.className = "setting";
    const text = document.createElement("div");
    const name = document.createElement("span");
    name.className = "name";
    name.textContent = choice.name;
    const about = document.createElement("span");
    about.className = "about";
    about.textContent = choice.about;
    text.append(name, about);
    row.append(text);
    if ("text" in choice) {
      const field = document.createElement("textarea");
      field.className = "words";
      field.rows = 3;
      field.spellcheck = false;
      field.placeholder = choice.text;
      field.value = settings.words;
      field.setAttribute("aria-label", choice.name);
      field.addEventListener("change", () => { settings.words = field.value; settings.notationHere = true; useSettings(); });
      const wrong = ownWordsWrong();
      if (wrong) about.textContent = `${choice.about} Not read: ${wrong}`;
      about.classList.toggle("wrong", Boolean(wrong));
      row.append(field);
    } else if ("options" in choice) {
      const group = document.createElement("div");
      group.className = "options";
      group.setAttribute("role", "radiogroup");
      group.setAttribute("aria-label", choice.name);
      for (const [value, word] of choice.options) {
        const button = document.createElement("button");
        button.type = "button";
        button.setAttribute("role", "radio");
        const now = choice.key === "view" ? state.mode : choice.key === "arrangement" ? arrangement : settings[choice.key];
        button.setAttribute("aria-checked", String(now === value));
        // The ways the text and the picture stand are icons, their word the label.
        const icon = choice.key === "view" ? VIEW_ICONS[value as Mode] : choice.key === "arrangement" ? ARRANGEMENT_ICONS[value as Arrangement] : undefined;
        if (icon) {
          labelled(button, icon, "");
          button.classList.add("icon");
          button.setAttribute("aria-label", word);
          button.title = word;
        } else button.textContent = word;
        button.addEventListener("click", () => {
          if (choice.key === "view") { setMode(value as Mode); return; }
          if (choice.key === "arrangement") { setArrangement(value as Arrangement); return; }
          (settings as unknown as Record<string, unknown>)[choice.key] = value;
          if (choice.key === "notation") settings.notationHere = true;
          useSettings();
        });
        group.append(button);
      }
      row.append(group);
    } else {
      const toggle = document.createElement("button");
      toggle.type = "button";
      toggle.className = "toggle";
      toggle.setAttribute("role", "switch");
      toggle.setAttribute("aria-checked", String(settings[choice.key]));
      toggle.setAttribute("aria-label", choice.name);
      toggle.addEventListener("click", () => { settings[choice.key] = !settings[choice.key]; useSettings(); });
      row.append(toggle);
    }
    return row;
  });
  const title = document.createElement("h2");
  title.textContent = page.words.settings;
  const note = document.createElement("p");
  note.className = "about";
  note.textContent = "Kept in this browser. How the page looks for everyone is in web/editor.axiom.";
  settingsPage.replaceChildren(title, ...rows, note);
}

/**
 * Shows what the editor can do and how far each part is built in place of
 * the views: web/features.html, written by `axiom render` from
 * web/features.axiom and served with the page, read the first time.
 */
async function setFeaturesShown(shown: boolean, back = true): Promise<void> {
  if (shown) setSettingsShown(false, false);
  document.body.classList.toggle("features-shown", shown);
  if (!shown) { if (back) panes[state.active].input.focus(); return; }
  if (featuresPage.childElementCount) return;
  try {
    const response = await fetch("features.html");
    if (!response.ok) throw new Error(`${response.status} ${response.statusText}`);
    // The page's own file, written from web/features.axiom with every text escaped.
    featuresPage.innerHTML = await response.text();
  } catch (error) {
    featuresPage.textContent = `What the editor can do could not be read: ${String(error)}`;
  }
}

function setSettingsShown(shown: boolean, back = true): void {
  if (shown) void setFeaturesShown(false, false);
  // Drawn when shown: the view and the arrangement may have changed while they were not.
  if (shown) drawSettings();
  document.body.classList.toggle("settings-shown", shown);
  settingsButton.setAttribute("aria-pressed", String(shown));
  if (!shown && back) panes[state.active].input.focus();
}

/** The next level of the focus: off, 1, 2. */
function cycleFocus(): void {
  settings.focus = (settings.focus + 1) % 3;
  useSettings();
  panes[state.active].input.focus();
}

async function main(): Promise<void> {
  setStatus("Loading the core…", "busy");
  await loadCore("axiom_core.wasm");
  showVersion();
  for (const p of Object.values(panes)) wire(p);
  element<HTMLButtonElement>("#reload").addEventListener("click", () => { void open(state.path); });
  element<HTMLButtonElement>("#copy-link").addEventListener("click", () => { void copyLink(); });
  const grid = element<HTMLButtonElement>("#grid-toggle");
  grid.title = "Align assignment columns without editing the source";
  grid.setAttribute("aria-pressed", String(settings.grid));
  grid.addEventListener("click", () => {
    settings.grid = !settings.grid;
    grid.setAttribute("aria-pressed", String(settings.grid));
    saveSettings(settings);
    for (const pane of Object.values(panes)) render(pane);
  });
  element<HTMLButtonElement>("#flow-toggle").addEventListener("click", () => {
    canvas.overview();
    if (!pictureShown) setPicture(true);
    chooseWay("workflow");
    drawPicture();
  });
  pictureToggle.addEventListener("click", () => setPicture(!pictureShown));
  for (const button of document.querySelectorAll<HTMLButtonElement>(".sides button")) {
    button.addEventListener("click", () => setSide(button.dataset.side === "picture" ? "picture" : "text"));
  }
  focusButton.addEventListener("click", () => { settings.focus = 0; useSettings(); panes[state.active].input.focus(); });
  settingsButton.addEventListener("click", () => setSettingsShown(!document.body.classList.contains("settings-shown")));
  element<HTMLButtonElement>("#problems").addEventListener("click", showProblems);
  wireFind();
  wirePalette();
  wireNewFile();
  wireMenus(() => showFilter());
  new ResizeObserver(() => drawPicture()).observe(boxes);
  wireShell();
  // A link opened in a page that is already there: follow it.
  // One after the other: back and forward can tell both listeners of one step.
  let following: Promise<void> = Promise.resolve();
  const followAddress = (): void => { following = following.then(() => follow(files)).catch(error => setStatus(String(error), "error")); };
  window.addEventListener("hashchange", followAddress);
  window.addEventListener("popstate", followAddress);
  element<HTMLButtonElement>("#files-toggle").addEventListener("click", () => setFilesHidden(!document.body.classList.contains("files-hidden")));
  const showFilter = () => {
    setFilesHidden(false);
    if (!filter.hidden) { filter.focus(); filter.select(); }
  };
  document.addEventListener("keydown", event => {
    if (!(event.ctrlKey || event.metaKey) || event.altKey) return;
    const key = event.key.toLowerCase(), { keys } = page;
    if (event.shiftKey && key === "p") openPalette(showFilter);
    else if (key === "n" && !event.shiftKey) showNewFile("empty");
    else if (key === "o" && !event.shiftKey && DESKTOP) void openFolder();
    else if (key === keys.switchView) toggle();
    else if (key === keys.toggleFiles) setFilesHidden(!document.body.classList.contains("files-hidden"));
    else if (key === keys.filter) showFilter();
    else if (key === keys.picture) setPicture(!pictureShown);
    else if (key === keys.focus) cycleFocus();
    else if (key === keys.settings) setSettingsShown(!document.body.classList.contains("settings-shown"));
    else if (event.key === "\\" && !event.shiftKey) splitTab("right");
    else return;
    event.preventDefault();
  });
  list.wire(filter, () => panes[state.active].input.focus());
  described = await describedPage();
  usePage(described);
  if (described.sidebar.visible !== "on") document.body.classList.add("files-hidden");
  applyLayout();
  let mode: Mode = described.views.start as Mode;
  try { mode = (localStorage.getItem("axiom-editor-mode") as Mode | null) ?? mode; } catch { /* storage is optional */ }
  try { const beside = localStorage.getItem("axiom-editor-beside"); if (isBeside(beside)) state.beside = beside; } catch { /* storage is optional */ }
  // A link that names a view shows it, whatever this browser kept.
  mode = addressedView() ?? mode;
  setMode(["braces", "indent", "lines", "both"].includes(mode) ? mode : "braces", false, false);
  let picture = described.views.picture;
  try { picture = localStorage.getItem("axiom-editor-picture") ?? picture; } catch { /* storage is optional */ }
  document.body.dataset.picture = pictureKind;
  try { chosenWay = localStorage.getItem("axiom-editor-way") ?? ""; } catch { /* storage is optional */ }
  // A way kept by the picture's kinds before the tabs were ways (2026-12-10).
  if (!chosenWay) {
    let kind: string | null = null;
    try { kind = localStorage.getItem("axiom-editor-picture-kind"); } catch { /* storage is optional */ }
    const kept = pictureKindOf(kind);
    chosenWay = kept === "ui" ? "Html" : Object.keys(VIEW_KINDS).find(name => VIEW_KINDS[name] === kept) ?? "";
  }
  let keptArrangement: string | null = null;
  try { keptArrangement = localStorage.getItem("axiom-editor-arrangement"); } catch { /* storage is optional */ }
  setArrangement(startingArrangement(keptArrangement, described.views.arrangement), false);
  setPicture(picture === "on");
  files = await listFiles();
  void order.update(files);
  await follow(files);
  wireLive();
  // What happens beside the page is asked for while the page is seen, as often as the description says.
  const again = () => { void poll().finally(() => window.setTimeout(again, page.activity.asks * 1000)); };
  document.addEventListener("visibilitychange", () => { void poll(); });
  window.addEventListener("focus", rereadRenderers);
  again();
}

/** What this browser keeps; nothing when it keeps nothing. */
function stored(key: string): string | null {
  try { return localStorage.getItem(key); } catch { return null; }
}

/** Saves now what waits to be saved, so leaving a file loses nothing typed. */
function flushSave(): Promise<void> {
  flushEdit();
  window.clearTimeout(state.saveTimer);
  if (!state.play && state.path && !state.conflict && state.stored !== state.saved) state.saving = state.saving.then(save);
  return state.saving;
}

/** The tabs of the open files, and the folder they are kept for. */
let tabSet = new TabSet();
let tabsFolder = "";
const tabBar = new TabBar(element<HTMLElement>(".tabs"), path => { void selectTab(path); }, path => { void closeTab(path); });

/**
 * The room as panels with tabs (docs/sketch/67-panels.axiom, 2026-12-10). The text is one editor:
 * it stands in the focused group, where the open file is in front; another
 * group with a file in front shows that file's text still, and a click on it
 * brings the editor there. The picture is a tab of its own.
 */
let room: Rooms.Room = Rooms.single([]);
let roomKey = "";
/** The tab of the open file when the room was last brought in line with the tabs. */
let lastCurrent: Rooms.TabId | null = null;
const workbench = element<HTMLElement>(".workbench");
const pictureElement = element<HTMLElement>(".picture");
const roomHost = document.createElement("div");
const roomPark = document.createElement("div");
roomPark.className = "room-park";
element<HTMLElement>('main > .sash[data-sash="sidebar"]').after(roomHost, roomPark);
roomPark.append(workbench, element<HTMLElement>(".divider"), pictureElement);
const stills = new Map<string, { element: HTMLElement; path: string | null }>();
const stillTexts = new Map<string, string>();

/** What a group with a file in front that is not the open one shows: the file's text, still; a click brings the editor there. */
function still(group: Rooms.Group): HTMLElement {
  const path = group.active ? Rooms.pathOf(group.active) : null;
  let held = stills.get(group.id);
  if (!held) {
    const made = document.createElement("div");
    made.className = "room-still";
    made.tabIndex = 0;
    made.append(document.createElement("pre"));
    made.addEventListener("click", () => {
      const now = Rooms.groupOf(room, group.id);
      if (now?.active) selectIn(group.id, now.active);
    });
    held = { element: made, path: null };
    stills.set(group.id, held);
  }
  const pre = held.element.firstElementChild as HTMLElement;
  held.path = path;
  held.element.title = path ? `${path}: click to write in it` : "";
  const known = path === null ? "" : path === state.path ? state.stored : stillTexts.get(path);
  pre.textContent = known ?? "…";
  if (path !== null && known === undefined) {
    void fetch(`api/file?path=${encodeURIComponent(path)}`).then(r => r.json()).then((body: { text?: string; content?: string }) => {
      const text = body.text ?? body.content ?? "";
      stillTexts.set(path, text);
      for (const other of stills.values()) if (other.path === path) (other.element.firstElementChild as HTMLElement).textContent = text;
    }).catch(() => { /* the still says … */ });
  }
  return held.element;
}

/** The still texts of `path` follow what is written in it. */
function stillsFollow(path: string, text: string): void {
  stillTexts.set(path, text);
  for (const held of stills.values()) if (held.path === path) (held.element.firstElementChild as HTMLElement).textContent = text;
}

const roomView = new RoomView(roomHost, {
  label: tab => (tab === Rooms.PICTURE ? "Picture" : tabSet.label(Rooms.pathOf(tab)!)),
  icon: tab => (tab === Rooms.PICTURE ? "picture" : fileIcon(Rooms.pathOf(tab)!)),
  title: tab => {
    const path = Rooms.pathOf(tab);
    if (path === null) return "The picture of the part at the caret";
    return tabSet.tabs.find(t => t.path === path)?.gone ? `${path} is gone from the folder` : path;
  },
  gone: tab => Boolean(tabSet.tabs.find(t => t.path === Rooms.pathOf(tab))?.gone),
  transient: group => shownLive && group.id === room.focused && group.active !== Rooms.PICTURE
    ? { name: liveName(), close: () => live?.leave(), focus: () => panes.braces.input.focus() } : null,
  lit: (group, tab) => group.active === tab && !(state.play && group.id === room.focused && Rooms.pathOf(tab) !== null),
  select: (id, tab) => selectIn(id, tab),
  close: (id, tab) => { void closeIn(id, tab); },
  drop: (from, tab, to, zone, index) => dropTab(from, tab, to, zone, index),
  reshare: (path, shares) => { room = Rooms.reshare(room, path, shares); roomView.draw(room); keepRoom(); },
  content: group => {
    if (group.active === Rooms.PICTURE) return pictureElement;
    if (group.id === room.focused) return workbench;
    return still(group);
  },
  // Only the open file is edited, so only its tab can have changes not yet saved.
  dirty: tab => Rooms.pathOf(tab) === state.path && unsaved(),
  more: (group, x, y) => {
    contextMenu.show(x, y, group.tabs.map(tab => ({
      name: `${group.active === tab ? "• " : ""}${tab === Rooms.PICTURE ? "Picture" : tabSet.label(Rooms.pathOf(tab)!)}`,
      key: "",
      run: () => selectIn(group.id, tab),
    })));
  },
  get closeWord() { return tabBar.closeWord; },
});

/** Whether the open file has changes that are not saved yet. */
function unsaved(): boolean {
  const p = panes[state.active];
  return !state.play && !state.readOnly && (!p.valid || state.stored !== state.saved);
}

function keepRoom(): void {
  if (!roomKey) return;
  try { localStorage.setItem(roomKey, Rooms.writeRoom(room)); } catch { /* storage is optional */ }
}

/** Brings the room in line with the tabs: a file closed is gone from it, a file opened is in the focused group, the open file is in front. */
function syncRoom(): void {
  const paths = new Set(tabSet.tabs.map(tab => tab.path));
  for (const group of Rooms.groupsOf(room.root)) {
    for (const tab of group.tabs) {
      const path = Rooms.pathOf(tab);
      if (path !== null && !paths.has(path)) room = Rooms.close(room, group.id, tab);
    }
  }
  for (const tab of tabSet.tabs) {
    const id = Rooms.fileTab(tab.path);
    if (!Rooms.holding(room, id)) room = Rooms.add(room, room.focused, id);
  }
  const current = !state.play && tabSet.current ? Rooms.fileTab(tabSet.current) : null;
  if (current && current !== lastCurrent) {
    const group = Rooms.holding(room, current);
    if (group) room = Rooms.select(room, group.id, current);
  }
  lastCurrent = current;
}

/** Draws the room and keeps it; the picture is seen when its tab is in front somewhere. */
function applyRoom(): void {
  room = Rooms.normalize(room);
  roomView.draw(room);
  // The editor and the picture wait out of sight while no group shows them.
  if (!roomHost.contains(workbench)) roomPark.append(workbench);
  if (!roomHost.contains(pictureElement)) roomPark.append(pictureElement);
  keepRoom();
  const pictureGroup = Rooms.holding(room, Rooms.PICTURE);
  const seen = pictureGroup?.active === Rooms.PICTURE;
  // The tabs Text and Picture stand in the bar while the picture shares its group with files.
  document.body.dataset.sides = pictureGroup && pictureGroup.tabs.some(tab => Rooms.pathOf(tab) !== null) ? "on" : "off";
  for (const button of document.querySelectorAll<HTMLButtonElement>(".sides button")) {
    button.setAttribute("aria-pressed", String((button.dataset.side === "picture") === seen));
  }
  if (seen !== pictureShown) pictureSeen(seen);
}

/** A tab of a group chosen: the picture comes to the front there; a file brings the editor to its group and opens. */
function selectIn(id: string, tab: Rooms.TabId): void {
  room = Rooms.select(room, id, tab);
  const path = Rooms.pathOf(tab);
  applyRoom();
  if (path === null) return;
  if (path !== state.path || state.play) void selectTab(path);
  else panes[state.active].input.focus();
}

/** A tab dropped on a group: on its middle or its row of tabs it moves there, on an edge it splits the group. */
function dropTab(from: string, tab: Rooms.TabId, to: string, zone: Zone, index?: number): void {
  room = zone === "middle" ? Rooms.move(room, from, tab, to, index) : Rooms.split(room, to, zone, tab, from);
  const path = Rooms.pathOf(tab);
  applyRoom();
  if (path !== null && (path !== state.path || state.play)) void selectTab(path);
}

/** The tab a command acts on: the one whose menu is open, else the one in front of the focused group. */
function aimedTab(): { group: Rooms.Group; tab: Rooms.TabId } | null {
  const path = aimed.path ?? (state.play ? "" : state.path);
  const tab = aimed.tab ?? (path ? Rooms.fileTab(path) : Rooms.groupOf(room, room.focused)?.active ?? null);
  if (!tab) return null;
  const group = (aimed.group ? Rooms.groupOf(room, aimed.group) : null) ?? Rooms.holding(room, tab);
  return group && group.tabs.includes(tab) ? { group, tab } : null;
}

/** Split right, Split down: the tab shown in a new group beside its own, a file then in both. */
function splitTab(side: "right" | "bottom"): void {
  const aim = aimedTab();
  if (!aim) return;
  room = Rooms.split(room, aim.group.id, side, aim.tab, aim.tab === Rooms.PICTURE ? aim.group.id : undefined);
  const path = Rooms.pathOf(aim.tab);
  applyRoom();
  if (path !== null && (path !== state.path || state.play)) void selectTab(path);
}

/** Move to the other group: into the next group, or into a new one to the right when there is one group. */
function moveToOtherGroup(): void {
  const aim = aimedTab();
  if (!aim) return;
  const next = Rooms.nextGroup(room, aim.group.id);
  room = next ? Rooms.move(room, aim.group.id, aim.tab, next.id) : Rooms.split(room, aim.group.id, "right", aim.tab, aim.group.id);
  const path = Rooms.pathOf(aim.tab);
  applyRoom();
  if (path !== null && (path !== state.path || state.play)) void selectTab(path);
}

function drawTabs(): void {
  syncRoom();
  applyRoom();
  if (!tabsFolder) return;
  try { localStorage.setItem(tabsFolder, tabSet.write()); } catch { /* storage is optional */ }
}

async function selectTab(path: string): Promise<void> {
  if (path === state.path && !state.play) return;
  if (tabSet.tabs.find(tab => tab.path === path)?.gone) {
    setStatus(`${path} is gone from the folder; close its tab, or it opens again when the file comes back.`, "error", "File gone");
    return;
  }
  await open(path);
}

/** Closes the tab of a file: in the focused group when it is there, else where it is. */
async function closeTab(path: string): Promise<void> {
  const group = Rooms.holding(room, Rooms.fileTab(path));
  if (group) await closeIn(group.id, Rooms.fileTab(path));
  else { tabSet.close(path); drawTabs(); }
}

/**
 * Closes a tab of a group. A file shown in no other group leaves the tabs;
 * when the text was showing it, the text shows the file in front of its
 * group, else of another, else the playground.
 */
async function closeIn(id: string, tab: Rooms.TabId): Promise<void> {
  const shown = id === room.focused && Rooms.groupOf(room, id)?.active === tab && !state.play;
  room = Rooms.close(room, id, tab);
  const path = Rooms.pathOf(tab);
  if (path === null) { applyRoom(); return; }
  if (!Rooms.holding(room, tab)) tabSet.close(path);
  if (!shown) { drawTabs(); return; }
  const groups = Rooms.groupsOf(room.root);
  const next = [Rooms.groupOf(room, room.focused), ...groups].find(group => group?.active && Rooms.pathOf(group.active) !== null);
  if (next?.active) {
    room = Rooms.select(room, next.id, next.active);
    lastCurrent = null;
    drawTabs();
    await open(Rooms.pathOf(next.active)!);
  } else {
    drawTabs();
    await openPlay();
  }
}

/** How the panels are arranged, as this browser keeps it (layout.ts). */
const layout = readLayout(stored(LAYOUT_KEY));

function keepLayout(): void {
  try { localStorage.setItem(LAYOUT_KEY, writeLayout(layout)); } catch { /* storage is optional */ }
}

/** Puts the kept sizes and collapsed states on the page. */
function applyLayout(): void {
  const body = document.body, { sidebar, activity, findings } = layout;
  const main = element<HTMLElement>("main");
  if (sidebar.size !== null) main.style.setProperty("--sidebar", `${sidebar.size}px`);
  else main.style.removeProperty("--sidebar");
  if (sidebar.collapsed !== null) body.classList.toggle("files-hidden", sidebar.collapsed);
  for (const [part, state] of [["activity", activity], ["findings", findings]] as const) {
    if (state.size !== null) body.style.setProperty(`--${part}`, `${state.size}px`);
    else body.style.removeProperty(`--${part}`);
    body.classList.toggle(`${part}-sized`, state.size !== null);
    body.classList.toggle(`${part}-collapsed`, state.collapsed === true);
  }
  element<HTMLElement>("#activity-head").setAttribute("aria-expanded", String(activity.collapsed !== true));
  for (const head of document.querySelectorAll<HTMLElement>(".findings-head")) head.setAttribute("aria-expanded", String(findings.collapsed !== true));
}

function setSize(part: Part, size: number, room: number): void {
  layout[part].size = clamp(part, size, room);
  applyLayout();
  keepLayout();
}

function setCollapsed(part: Part, collapsed: boolean): void {
  layout[part].collapsed = collapsed;
  applyLayout();
  keepLayout();
}

function setFilesHidden(hidden: boolean): void {
  document.body.classList.toggle("files-hidden", hidden);
  setCollapsed("sidebar", hidden);
}

/** The head of a panel: its chevron and its word, keeping the count after them. */
function headWords(head: HTMLElement, text: string): void {
  const count = head.querySelector(".count");
  labelled(head, "chevron", text);
  if (count) head.append(count);
}

/** The edges and heads of the panels: drag an edge to resize, click a head (or double-click an edge) to collapse. */
function wireShell(): void {
  const main = element<HTMLElement>("main"), nav = element<HTMLElement>("nav");
  const box = (el: Element) => el.getBoundingClientRect();
  wireSash(element<HTMLElement>('.sash[data-sash="sidebar"]'), {
    axis: "x", grow: "ArrowRight",
    sizeAt: x => x - box(nav).left,
    current: () => box(nav).width,
    set: size => setSize("sidebar", size, box(main).width),
    collapse: () => setFilesHidden(true),
  });
  const part = element<HTMLElement>("#activity-part"), activity = element<HTMLElement>("#activity");
  const head = element<HTMLElement>("#activity-head");
  wireSash(element<HTMLElement>('.sash[data-sash="activity"]'), {
    axis: "y", grow: "ArrowUp",
    sizeAt: y => box(nav).bottom - y - head.offsetHeight,
    current: () => box(activity).height,
    set: size => setSize("activity", size, box(nav).height),
    collapse: () => setCollapsed("activity", true),
  });
  head.addEventListener("click", () => setCollapsed("activity", layout.activity.collapsed !== true));
  // The activity panel shows and hides itself (activity.ts); its head and edge go with it.
  const follow = () => { part.hidden = activity.hidden; };
  new MutationObserver(follow).observe(activity, { attributes: true, attributeFilter: ["hidden"] });
  follow();
  for (const p of Object.values(panes)) {
    const findingsHead = p.root.querySelector<HTMLElement>(".findings-head")!;
    wireSash(p.root.querySelector<HTMLElement>('.sash[data-sash="findings"]')!, {
      axis: "y", grow: "ArrowUp",
      sizeAt: y => box(p.root).bottom - y - findingsHead.offsetHeight,
      current: () => box(p.list).height,
      set: size => setSize("findings", size, box(p.root).height),
      collapse: () => setCollapsed("findings", true),
    });
    findingsHead.addEventListener("click", () => setCollapsed("findings", layout.findings.collapsed !== true));
  }
}

let files: string[] = [];
/** The files of code in other languages the folder holds (`api/files` `code`): shown and written as they are. */
let codeFiles: string[] = [];

/** The description of the page: the served folder's own file when it reads, else the copy the binary carries. */
async function describedPage(): Promise<Page> {
  const sources: (() => Promise<string | undefined>)[] = [
    async () => ((await (await fetch(`api/file?path=${encodeURIComponent(PAGE_FILE)}`)).json()) as { text?: string }).text,
    async () => { const response = await fetch("editor.axiom"); return response.ok ? response.text() : undefined; },
  ];
  for (const source of sources) {
    try {
      const text = await source();
      const read = text === undefined ? null : readPage(text);
      if (read) return read;
    } catch { /* the next source, then the built-in defaults */ }
  }
  return DEFAULTS;
}

/** Opens what the address names: the playground (`#play`, `#play=<text>`) or a file; the playground when there is no file. */
async function follow(files: string[]): Promise<void> {
  const hash = location.hash.slice(1);
  if (hash === "play" || hash.startsWith("play=")) {
    const text = hash.startsWith("play=") ? decodePlay(hash.slice(5)) : undefined;
    if (text === null) {
      await openPlay();
      setStatus("The link does not carry a readable text (base64url of UTF-8 is expected).", "error", "Unreadable link");
    } else if (shownLive || !state.play || (text !== undefined && text !== state.stored && text !== panes.braces.input.value)) {
      await openPlay(text);
    }
    return;
  }
  const wanted = addressedFile();
  const first = files.includes(wanted) || codeFiles.includes(wanted) ? wanted : files[0];
  if (!first) await openPlay();
  else if (first !== state.path || state.play) await open(first);
  if (wanted && first !== wanted) setStatus(`${wanted} is not in this folder${first ? `; this is ${first}` : ""}.`, "error", "Not in this folder");
}

main().catch(error => setStatus(String(error), "error"));

/** "Axiom 0.6.0 · 1a2b3c4" in the bar, from the core this page loaded: every host of the page (axiom serve, the
 * desktop app, the ChatGPT workbench, Chat's frame) shows the Axiom it really runs. The full commit is its tooltip. */
function showVersion(): void {
  const label = element<HTMLElement>("#axiom-version");
  const known = coreVersion();
  if (!known) return;
  label.textContent = `Axiom ${known.label}`;
  label.title = `Axiom ${known.version}, commit ${known.commit}`;
  label.hidden = false;
}
