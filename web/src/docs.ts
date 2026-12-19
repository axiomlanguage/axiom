/**
 * The documentation of a file, shown as it reads (docs/sketch/53-languages.axiom):
 * every `doc` text and every text written `markdown"…"`, in the order of the
 * file, each under the name of the declaration it stands in. (The core gives
 * a Markdown file as one text; the editor does not open one yet.)
 *
 * The core writes the HTML (crates/axiom-core/src/markdown.rs, docs.rs):
 * every text in it is escaped, it has no HTML of the source, nothing that
 * loads, and links only to the web, to mail or within the file. This only
 * places it, marks the part at the caret and takes the clicks.
 */
import type { Doc } from "./core.js";

export interface DocsHooks {
  /** The name of a part was clicked: the caret goes to its text. */
  reach(start: number, end: number): void;
}

const escape = (text: string) => text.replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);

/** The docs as HTML, with the part that holds `at` marked. */
export function docsHtml(docs: Doc[], at: number, file: string): string {
  if (!docs.length) {
    return `<p class="docs-empty">Nothing is documented here yet. A <code>doc "…"</code> text or a text written <code>markdown"""…"""</code> is shown here as it reads.</p>`;
  }
  return docs.map(doc => {
    const here = at >= doc.start && at <= doc.end ? " data-here" : "";
    return `<section class="docs-part" data-start="${doc.start}" data-end="${doc.end}"${here}>`
      + `<button class="docs-path" type="button">${escape(doc.path || file)}</button>`
      + `<div class="markdown">${doc.html}</div></section>`;
  }).join("");
}

export class Docs {
  private drawn = "\u0000";

  constructor(private readonly root: HTMLElement, hooks: DocsHooks) {
    root.addEventListener("click", event => {
      const target = event.target as HTMLElement;
      const link = target.closest<HTMLAnchorElement>("a[href]");
      if (link) {
        // The editor stays: a link to the web opens beside it, any other is not followed.
        event.preventDefault();
        if (/^(https?:|mailto:)/i.test(link.getAttribute("href") ?? "")) window.open(link.href, "_blank", "noopener,noreferrer");
        return;
      }
      const part = target.closest<HTMLElement>(".docs-path")?.parentElement;
      if (part?.dataset.start) hooks.reach(Number(part.dataset.start), Number(part.dataset.end));
    });
  }

  show(docs: Doc[], at: number, file: string): void {
    const html = docsHtml(docs, at, file);
    if (html === this.drawn) return;
    this.drawn = html;
    this.root.innerHTML = html;
    this.root.querySelector("[data-here]")?.scrollIntoView({ block: "nearest" });
  }
}
