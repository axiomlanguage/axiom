/**
 * The view of `axiom_show` (crates/axiom-cli/src/mcp.rs): an Axiom text drawn
 * in colour with what the checker found, inside a program that talks to a
 * model (Claude, ChatGPT, an editor).
 *
 * It is one page without a network: web/mcp-view.html with this script
 * written into it (scripts/build-web.cjs), handed to the host as the resource
 * `ui://axiom/view.html`. The host puts it into a frame and talks to it with
 * messages (MCP Apps, revision 2026-01-26): it says which tool was called
 * with what, and what the tool answered. The checker runs in the server, not
 * here: the answer carries the colours and the findings, and this only draws
 * them. A text that came without colours (the host kept them back, or the
 * model is still writing) is coloured by its signs alone.
 *
 * It imports nothing, because the page has nowhere to load a module from.
 */

/** A coloured range of UTF-16 offsets: start, end (exclusive), kind. */
export type Mark = [number, number, string];

export interface Finding {
  line: number;
  column: number;
  start: number;
  end: number;
  severity: string;
  code: string;
  message: string;
}

export interface Declared { path: string; kind: string; line: number }

/** What is drawn. */
export interface Shown {
  title: string;
  text: string;
  draft: boolean;
  /** Missing while only the text is known. */
  marks?: Mark[];
  findings?: Finding[];
  outline: Declared[];
}

/** Where a person can open a text in the editor: the public playground. */
export const PLAYGROUND = "https://axlang.dev/play/";
/** The longest text a link carries, in UTF-16 units: an address is not a file. */
export const LINKED = 24_000;

const escaped = (text: string) => text.replace(/[&<>"]/g, c => (c === "&" ? "&amp;" : c === "<" ? "&lt;" : c === ">" ? "&gt;" : "&quot;"));

const WORDS = new Set([
  "project", "module", "component", "service", "namespace", "function", "type", "effect", "config", "const", "value", "doc", "uses",
  "requires", "provides", "connect", "return", "match", "if", "else", "with", "todo", "import", "from", "as", "let", "var", "in", "of",
  "pass", "for", "each", "while", "by", "at", "target", "now",
]);

/**
 * The colours of a text by its signs alone: comments, texts in quotes,
 * numbers, the words of the language, the names with a capital letter.
 * Nothing is resolved, so a name is not known to be a type; it is what a
 * text looks like until the checker has said what it is.
 */
export function lexed(text: string): Mark[] {
  const marks: Mark[] = [];
  let at = 0;
  while (at < text.length) {
    const c = text[at];
    if (c === "/" && text[at + 1] === "/") {
      const end = text.indexOf("\n", at);
      marks.push([at, end < 0 ? text.length : end, "comment"]);
      at = end < 0 ? text.length : end;
    } else if (c === "/" && text[at + 1] === "*") {
      const end = text.indexOf("*/", at + 2);
      marks.push([at, end < 0 ? text.length : end + 2, "comment"]);
      at = end < 0 ? text.length : end + 2;
    } else if (c === "\"") {
      let end = at + 1;
      while (end < text.length && text[end] !== "\"" && text[end] !== "\n") end += text[end] === "\\" ? 2 : 1;
      end = Math.min(text.length, end + 1);
      marks.push([at, end, "string"]);
      at = end;
    } else if (c === "@" && /[A-Za-z]/.test(text[at + 1] ?? "")) {
      let end = at + 1;
      while (end < text.length && /[\w-]/.test(text[end])) end++;
      marks.push([at, end, "decorator"]);
      at = end;
    } else if (/[0-9]/.test(c)) {
      let end = at + 1;
      // `0..11` is two numbers and a sign between them.
      while (end < text.length && (/[0-9_]/.test(text[end]) || (text[end] === "." && /[0-9]/.test(text[end + 1] ?? "")))) end++;
      marks.push([at, end, "number"]);
      at = end;
    } else if (/[A-Za-z_]/.test(c)) {
      let end = at + 1;
      while (end < text.length && /[\w]/.test(text[end])) end++;
      const word = text.slice(at, end);
      if (WORDS.has(word)) marks.push([at, end, "keyword"]);
      else if (/^[A-Z]/.test(word)) marks.push([at, end, "set"]);
      at = end;
    } else if ("=->|&\\:!<+*→".includes(c)) {
      let end = at + 1;
      while (end < text.length && "=->|&\\:!<+*".includes(text[end])) end++;
      marks.push([at, end, "operator"]);
      at = end;
    } else at++;
  }
  return marks;
}

const WEIGHT: Record<string, number> = { error: 3, warning: 2, information: 1 };
const weight = (severity: string) => WEIGHT[severity] ?? 1;
/** The class a finding is drawn with. */
const tone = (severity: string) => (severity === "error" || severity === "warning" ? severity : "info");

/**
 * The lines of a text as HTML: one row a line, with its number, its colours,
 * and what was found under the words it was found at.
 */
export function painted(text: string, marks: Mark[], findings: Finding[]): string {
  const rows: string[] = [];
  let from = 0, mark = 0, line = 1;
  // A finding without a width still has to be seen.
  const found = findings.map(f => ({ ...f, end: Math.max(f.end, f.start + 1) }));
  for (;;) {
    const broken = text.indexOf("\n", from);
    const to = broken < 0 ? text.length : broken;
    const cuts = new Set([from, to]);
    while (mark < marks.length && marks[mark][1] <= from) mark++;
    for (let i = mark; i < marks.length && marks[i][0] < to; i++) {
      cuts.add(Math.max(from, marks[i][0]));
      cuts.add(Math.min(to, marks[i][1]));
    }
    const here = found.filter(f => f.start < to + 1 && f.end > from);
    for (const f of here) {
      cuts.add(Math.min(to, Math.max(from, f.start)));
      cuts.add(Math.min(to, Math.max(from, f.end)));
    }
    const points = [...cuts].sort((a, b) => a - b);
    let html = "", walk = mark;
    for (let i = 0; i + 1 < points.length; i++) {
      const a = points[i], b = points[i + 1];
      while (walk < marks.length && marks[walk][1] <= a) walk++;
      const kind = walk < marks.length && marks[walk][0] <= a ? marks[walk][2] : "";
      const over = here.filter(f => f.start < b && f.end > a).sort((x, y) => weight(y.severity) - weight(x.severity))[0];
      const classes = [kind ? `c-${kind}` : "", over ? `found ${tone(over.severity)}` : ""].filter(Boolean).join(" ");
      const piece = escaped(text.slice(a, b));
      html += classes ? `<span class="${classes}"${over ? ` title="${escaped(over.message)}"` : ""}>${piece}</span>` : piece;
    }
    // A finding at the end of a line, where no word is left to carry it.
    const after = here.filter(f => f.start >= to).sort((x, y) => weight(y.severity) - weight(x.severity))[0];
    if (after) html += `<span class="found ${tone(after.severity)}" title="${escaped(after.message)}"> </span>`;
    const worst = here.sort((x, y) => weight(y.severity) - weight(x.severity))[0];
    rows.push(`<div class="row${worst ? ` has ${tone(worst.severity)}` : ""}" id="l${line}"><span class="no">${line}</span><span class="code">${html || " "}</span></div>`);
    if (broken < 0) break;
    from = broken + 1;
    line++;
    // A text that ends with a line break has no further line.
    if (from === text.length) break;
  }
  return rows.join("");
}

/** What is said in a few words about the state of a text. */
export function stateOf(shown: Shown): { text: string; tone: string } {
  if (shown.draft) return { text: "draft: not checked", tone: "info" };
  if (!shown.findings) return { text: "not checked yet", tone: "info" };
  const errors = shown.findings.filter(f => f.severity === "error").length;
  const rest = shown.findings.length - errors;
  if (errors) return { text: `${errors} ${errors === 1 ? "error" : "errors"}${rest ? `, ${rest} more` : ""}`, tone: "error" };
  if (rest) return { text: `${rest} ${rest === 1 ? "finding" : "findings"}`, tone: shown.findings.some(f => f.severity === "warning") ? "warning" : "info" };
  return { text: "no findings", tone: "ok" };
}

/** The address that opens a text in the playground, or nothing when the text is too long for an address. */
export function linkOf(text: string): string | undefined {
  if (text.length > LINKED) return undefined;
  const bytes = new TextEncoder().encode(text);
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return `${PLAYGROUND}#play=${btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")}`;
}

/** The whole view as HTML. */
export function pageOf(shown: Shown): string {
  const state = stateOf(shown);
  const link = linkOf(shown.text);
  const findings = shown.findings ?? [];
  const head = `<header><span class="title">${escaped(shown.title || "Axiom")}</span><span class="state ${state.tone}">${escaped(state.text)}</span>`
    + (link ? `<a class="open" href="${escaped(link)}" target="_blank" rel="noopener noreferrer">Open in the playground</a>` : "")
    + "</header>";
  const outline = shown.outline.length
    ? `<nav>${shown.outline.map(d => `<a href="#l${d.line}" data-line="${d.line}"><span class="kind">${escaped(d.kind)}</span> ${escaped(d.path)}</a>`).join("")}</nav>`
    : "";
  const list = findings.length
    ? `<ol class="findings">${findings.map(f => `<li class="${tone(f.severity)}"><a href="#l${f.line}" data-line="${f.line}"><span class="where">${f.line}:${f.column}</span> <span class="what">${escaped(f.severity)}</span> ${escaped(f.message)} <span class="code-name">${escaped(f.code)}</span></a></li>`).join("")}</ol>`
    : "";
  return `${head}${outline}<div class="text">${painted(shown.text, shown.marks ?? lexed(shown.text), findings)}</div>${list}`;
}

/** What a tool call and its answer say there is to draw; nothing while no text is known. */
export function shownOf(input: unknown, result: unknown): Shown | undefined {
  const record = (value: unknown): Record<string, unknown> => (value && typeof value === "object" ? value as Record<string, unknown> : {});
  const args = record(input), answer = record(result);
  const view = record(record(answer._meta)["axiom/view"]), read = record(answer.structuredContent);
  const text = typeof view.text === "string" ? view.text : typeof args.text === "string" ? args.text : undefined;
  if (text === undefined) return undefined;
  // The colours belong to the text they were made for.
  const whole = typeof view.text === "string";
  const findings = Array.isArray(view.findings) ? view.findings : Array.isArray(read.findings) ? read.findings : undefined;
  const title = [view.title, read.title, args.title].find(t => typeof t === "string" && t !== "");
  return {
    title: typeof title === "string" ? title : "",
    text,
    draft: view.draft === true || read.draft === true,
    marks: whole && Array.isArray(view.marks) ? view.marks as Mark[] : undefined,
    findings: findings as Finding[] | undefined,
    outline: whole && Array.isArray(view.outline) ? view.outline as Declared[] : [],
  };
}

interface Message { jsonrpc?: string; id?: number | string; method?: string; params?: Record<string, unknown>; result?: unknown; error?: unknown }

/** What ChatGPT hands a page beside the messages; read only where it is there. */
interface Held {
  toolInput?: unknown;
  toolOutput?: unknown;
  toolResponseMetadata?: unknown;
  theme?: string;
  openExternal?: (to: { href: string }) => void;
}

function start(): void {
  const root = document.documentElement, stage = document.getElementById("stage") as HTMLElement;
  const host = window.parent as Window;
  const held = () => (window as unknown as { openai?: Held }).openai;
  let input: unknown, result: unknown, opened = false, next = 1, last = 0;
  const waiting = new Map<number, (message: Message) => void>();
  const post = (message: Message) => host.postMessage({ jsonrpc: "2.0", ...message }, "*");
  const request = (method: string, params: Record<string, unknown>) => new Promise<Message>(resolve => {
    const id = next++;
    waiting.set(id, resolve);
    post({ id, method, params });
  });

  const size = () => {
    const height = Math.max(1, Math.ceil(root.getBoundingClientRect().height));
    if (height === last) return;
    last = height;
    if (opened) post({ method: "ui/notifications/size-changed", params: { width: Math.ceil(root.getBoundingClientRect().width), height } });
  };

  const draw = () => {
    const there = held();
    const shown = shownOf(input ?? there?.toolInput, result ?? (there?.toolOutput === undefined && there?.toolResponseMetadata === undefined ? undefined : { structuredContent: there?.toolOutput, _meta: there?.toolResponseMetadata }));
    stage.innerHTML = shown ? pageOf(shown) : "<p class=\"wait\">Waiting for the text.</p>";
    size();
  };

  /** What the host says about itself: its theme, its colours, how high the view may be. */
  const context = (said: unknown) => {
    const c = (said && typeof said === "object" ? said : {}) as { theme?: string; styles?: { variables?: Record<string, string> }; containerDimensions?: { maxHeight?: number } };
    if (c.theme === "light" || c.theme === "dark") root.dataset.theme = c.theme;
    for (const [name, value] of Object.entries(c.styles?.variables ?? {})) {
      if (name.startsWith("--") && typeof value === "string") root.style.setProperty(name, value);
    }
    const most = c.containerDimensions?.maxHeight;
    if (typeof most === "number" && most > 200) root.style.setProperty("--most", `${Math.floor(most - 140)}px`);
  };

  addEventListener("message", event => {
    if (event.source !== host) return;
    const message = event.data as Message | null;
    if (!message || message.jsonrpc !== "2.0") return;
    if (message.method === undefined) {
      const answer = typeof message.id === "number" ? waiting.get(message.id) : undefined;
      if (answer) {
        waiting.delete(message.id as number);
        answer(message);
      }
      return;
    }
    switch (message.method) {
      case "ui/notifications/tool-input":
      case "ui/notifications/tool-input-partial":
        input = message.params?.arguments;
        // A new call: the answer of the one before says nothing about it.
        result = undefined;
        draw();
        break;
      case "ui/notifications/tool-result":
        result = message.params;
        draw();
        break;
      case "ui/notifications/host-context-changed":
        context(message.params);
        size();
        break;
      case "ui/resource-teardown":
      case "ping":
        if (message.id !== undefined) post({ id: message.id, result: {} });
        break;
      default:
        if (message.id !== undefined) post({ id: message.id, error: { code: -32601, message: `${message.method} is not answered here` } });
    }
  });

  // A link is opened by the host: the frame itself may open nothing.
  stage.addEventListener("click", event => {
    const link = (event.target as Element | null)?.closest?.("a");
    if (!link) return;
    const line = link.getAttribute("data-line");
    if (line) {
      event.preventDefault();
      document.getElementById(`l${line}`)?.scrollIntoView({ block: "center" });
      return;
    }
    const url = link.getAttribute("href") ?? "";
    if (opened) {
      event.preventDefault();
      void request("ui/open-link", { url });
    } else if (held()?.openExternal) {
      event.preventDefault();
      held()?.openExternal?.({ href: url });
    }
  });

  addEventListener("openai:set_globals", () => {
    const theme = held()?.theme;
    if (theme === "light" || theme === "dark") root.dataset.theme = theme;
    draw();
  });
  new ResizeObserver(size).observe(root);

  draw();
  void request("ui/initialize", {
    protocolVersion: "2026-01-26",
    appInfo: { name: "axiom-view", version: "1" },
    clientInfo: { name: "axiom-view", version: "1" },
    appCapabilities: { availableDisplayModes: ["inline"] },
  }).then(answer => {
    const said = (answer.result && typeof answer.result === "object" ? answer.result : {}) as { hostContext?: unknown };
    context(said.hostContext);
    opened = true;
    post({ method: "ui/notifications/initialized", params: {} });
    last = 0;
    size();
  });
}

if (typeof document !== "undefined" && document.getElementById("stage")) start();
