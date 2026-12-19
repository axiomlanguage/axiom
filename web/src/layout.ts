/**
 * The panels of the page and how a person arranged them: the file list on
 * the left, the activity under it, the findings under the text. Each one is
 * resized by dragging its edge (or with the arrow keys on the edge) and
 * collapsed and opened by its head; what was chosen is kept in this browser
 * and comes back after a reload. The picture keeps its own divider.
 */

import { bounds, clamp as clampSize, type Bounds, type Part } from "./panels.js";

export type { Part };

export interface PartState {
  /** Pixels across the edge that is dragged; null keeps the size the page description gives. */
  size: number | null;
  /** Null keeps what the page description says (only the file list has a say there). */
  collapsed: boolean | null;
}

export type Layout = Record<Part, PartState>;

export const LAYOUT_KEY = "axiom-editor-layout";
export const PARTS: Part[] = ["sidebar", "activity", "findings"];

/**
 * The smallest and largest size of each part, in pixels; the largest is also
 * kept under a share of the room it is in. Said in web/src/panels.axiom and
 * generated to web/src/panels.ts (docs/sketch/46-tree.axiom).
 */
export const BOUNDS = Object.fromEntries(PARTS.map(part => [part, bounds(part)])) as Record<Part, Bounds>;

export const fresh = (): Layout => ({
  sidebar: { size: null, collapsed: null },
  activity: { size: null, collapsed: null },
  findings: { size: null, collapsed: null },
});

/** A size kept within the bounds of its part and the room it is in (web/src/panels.axiom). */
export const clamp = (part: Part, size: number, room: number): number => clampSize({ part, size, room });

/** What this browser kept, read so that nothing it holds can break the page. */
export function readLayout(raw: string | null): Layout {
  const layout = fresh();
  let kept: unknown;
  try { kept = raw ? JSON.parse(raw) : null; } catch { return layout; }
  if (!kept || typeof kept !== "object") return layout;
  for (const part of PARTS) {
    const said = (kept as Record<string, unknown>)[part];
    if (!said || typeof said !== "object") continue;
    const { size, collapsed } = said as { size?: unknown; collapsed?: unknown };
    if (typeof size === "number" && Number.isFinite(size) && size > 0) layout[part].size = Math.round(size);
    if (typeof collapsed === "boolean") layout[part].collapsed = collapsed;
  }
  return layout;
}

export const writeLayout = (layout: Layout): string => JSON.stringify(layout);

/**
 * An edge between two panels. Dragging it gives the part `size(pointer)`
 * pixels; the arrow keys step by 24 (`grow` says which arrow makes the part
 * larger); a double click collapses the part.
 */
export function wireSash(edge: HTMLElement, options: {
  axis: "x" | "y";
  /** The size of the part for a pointer at this coordinate along the axis. */
  sizeAt: (at: number) => number;
  current: () => number;
  set: (size: number) => void;
  grow: "ArrowRight" | "ArrowLeft" | "ArrowUp" | "ArrowDown";
  collapse: () => void;
}): void {
  const shrink = { ArrowRight: "ArrowLeft", ArrowLeft: "ArrowRight", ArrowUp: "ArrowDown", ArrowDown: "ArrowUp" }[options.grow];
  edge.addEventListener("pointerdown", event => {
    if (event.button !== 0) return;
    event.preventDefault();
    edge.setPointerCapture(event.pointerId);
    document.body.classList.add("dragging", options.axis === "x" ? "dragging-x" : "dragging-y");
    const move = (e: PointerEvent) => options.set(options.sizeAt(options.axis === "x" ? e.clientX : e.clientY));
    const stop = () => {
      edge.removeEventListener("pointermove", move);
      edge.removeEventListener("pointerup", stop);
      edge.removeEventListener("pointercancel", stop);
      document.body.classList.remove("dragging", "dragging-x", "dragging-y");
    };
    edge.addEventListener("pointermove", move);
    edge.addEventListener("pointerup", stop);
    edge.addEventListener("pointercancel", stop);
  });
  edge.addEventListener("dblclick", () => options.collapse());
  edge.addEventListener("keydown", event => {
    if (event.key === options.grow) options.set(options.current() + 24);
    else if (event.key === shrink) options.set(options.current() - 24);
    else if (event.key === "Enter") options.collapse();
    else return;
    event.preventDefault();
  });
}
