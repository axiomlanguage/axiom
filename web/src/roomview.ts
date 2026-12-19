/**
 * Draws the room of web/src/room.ts: splits as rows and columns with a line
 * between their parts, and each group as a row of tabs over what its tab in
 * front shows (docs/sketch/67-panels.axiom). A tab is dragged with the
 * pointer, not with the drag and drop of the browser, so it works the same
 * in a web view: dropped on the middle of a group it moves there, on an edge
 * it splits the group to that side, on a row of tabs it takes that place.
 */
import { icon, labelled } from "./page.js";
import { groupsOf, pathOf, type Part, type Room, type Side, type TabId, type Group } from "./room.js";

export type Zone = Side | "middle";

export interface RoomHooks {
  label(tab: TabId): string;
  icon(tab: TabId): string;
  title(tab: TabId): string;
  gone(tab: TabId): boolean;
  /** Whether the tab is the one in front for the person: no file tab is while the playground is shown. */
  lit(group: Group, tab: TabId): boolean;
  /** A selected document that has no file path or persisted place in the folder. */
  transient(group: Group): { name: string; close(): void; focus(): void } | null;
  select(group: string, tab: TabId): void;
  close(group: string, tab: TabId): void;
  /** A tab dropped: from its group onto a zone of a group, or onto a place in its row of tabs (`index`). */
  drop(from: string, tab: TabId, to: string, zone: Zone, index?: number): void;
  /** The shares of the split at `path` changed by its line. */
  reshare(path: number[], shares: number[]): void;
  /** What group `group` shows under its tabs. */
  content(group: Group): HTMLElement;
  /** Whether what the tab shows has changes that are not saved yet. */
  dirty(tab: TabId): boolean;
  /** The tabs of a group, as a menu at `x`, `y`: the row has more than it can show. */
  more(group: Group, x: number, y: number): void;
  closeWord: string;
}

/** The zone of a group a point falls in: a quarter at each edge splits, the rest is its middle. */
export function zoneAt(box: { left: number; top: number; width: number; height: number }, x: number, y: number): Zone {
  const fx = (x - box.left) / box.width, fy = (y - box.top) / box.height;
  const edges: [Zone, number][] = [["left", fx], ["right", 1 - fx], ["top", fy], ["bottom", 1 - fy]];
  const [zone, distance] = edges.reduce((best, edge) => (edge[1] < best[1] ? edge : best));
  return distance < 0.25 ? zone : "middle";
}

interface Drawn { group: HTMLElement; strip: HTMLElement; body: HTMLElement }

export class RoomView {
  private readonly drawn = new Map<string, Drawn>();
  private shape = "";
  private room: Room | null = null;
  private readonly zone: HTMLElement;
  /** A tab being dragged, and where it would land. */
  private dragging: { from: string; tab: TabId; ghost: HTMLElement; target: { group: string; zone: Zone; index?: number } | null } | null = null;

  constructor(private readonly host: HTMLElement, private readonly hooks: RoomHooks) {
    host.classList.add("room");
    this.zone = document.createElement("div");
    this.zone.className = "room-drop";
    this.zone.hidden = true;
  }

  /** The element of group `id`, while it is drawn. */
  groupElement(id: string): HTMLElement | null { return this.drawn.get(id)?.group ?? null; }

  draw(room: Room): void {
    this.room = room;
    const shape = JSON.stringify(room.root, (key, value) => (key === "tabs" || key === "active" || key === "shares" ? undefined : value));
    const active = document.activeElement as HTMLElement | null;
    if (shape !== this.shape) {
      this.shape = shape;
      const ids = new Set(groupsOf(room.root).map(g => g.id));
      for (const [id] of this.drawn) if (!ids.has(id)) this.drawn.delete(id);
      const root = this.part(room.root, []);
      // A reused group may still have its old split share. The root fills the room.
      root.style.flex = "";
      this.host.replaceChildren(root, this.zone);
    } else {
      this.shares(room.root, this.host.firstElementChild as HTMLElement | null);
    }
    for (const group of groupsOf(room.root)) {
      const drawn = this.drawn.get(group.id)!;
      drawn.group.classList.toggle("focused", group.id === room.focused);
      this.strip(group, drawn.strip);
      const content = this.hooks.content(group);
      if (drawn.body.firstElementChild !== content || drawn.body.childElementCount !== 1) drawn.body.replaceChildren(content);
    }
    // Moving what had the focus takes it away: it goes back.
    if (active && active !== document.activeElement && active.isConnected) active.focus({ preventScroll: true });
  }

  private part(part: Part, path: number[]): HTMLElement {
    if (part.kind === "group") {
      let drawn = this.drawn.get(part.id);
      if (!drawn) {
        const group = document.createElement("section");
        group.className = "room-group";
        group.dataset.group = part.id;
        const strip = document.createElement("div");
        strip.className = "tabs room-tabs";
        strip.setAttribute("role", "tablist");
        // The button for the tabs that do not fit shows only while some do not.
        new ResizeObserver(() => RoomView.overflow(strip)).observe(strip);
        const body = document.createElement("div");
        body.className = "room-body";
        group.append(strip, body);
        drawn = { group, strip, body };
        this.drawn.set(part.id, drawn);
      }
      return drawn.group;
    }
    const split = document.createElement("div");
    split.className = "room-split";
    split.dataset.direction = part.direction;
    part.parts.forEach((child, i) => {
      if (i > 0) split.append(this.sash(part.direction, path, i));
      const element = this.part(child, [...path, i]);
      element.style.flex = `${part.shares[i]} 1 0`;
      split.append(element);
    });
    return split;
  }

  /** Puts the shares of the tree on what is drawn, when only they changed. */
  private shares(part: Part, element: HTMLElement | null): void {
    if (!element || part.kind !== "split") return;
    const children = [...element.children].filter(child => !child.classList.contains("room-sash")) as HTMLElement[];
    part.parts.forEach((child, i) => {
      if (!children[i]) return;
      children[i].style.flex = `${part.shares[i]} 1 0`;
      this.shares(child, children[i]);
    });
  }

  /** The line between part `i - 1` and part `i` of the split at `path`: dragged, or moved with the arrow keys; a double click shares evenly. */
  private sash(direction: "row" | "column", path: number[], i: number): HTMLElement {
    const sash = document.createElement("div");
    sash.className = "room-sash";
    sash.dataset.direction = direction;
    sash.tabIndex = 0;
    sash.setAttribute("role", "separator");
    sash.setAttribute("aria-orientation", direction === "row" ? "vertical" : "horizontal");
    sash.setAttribute("aria-label", "Share of the room");
    const along = (box: DOMRect) => (direction === "row" ? box.width : box.height);
    const start = (box: DOMRect) => (direction === "row" ? box.left : box.top);
    const sharesNow = (): number[] | null => {
      const split = this.splitAt(path);
      return split ? [...split.shares] : null;
    };
    const set = (before: number) => {
      const shares = sharesNow();
      if (!shares) return;
      const pair = shares[i - 1] + shares[i], least = pair * 0.08;
      const left = Math.max(least, Math.min(pair - least, before));
      shares[i - 1] = left;
      shares[i] = pair - left;
      this.hooks.reshare(path, shares);
    };
    sash.addEventListener("pointerdown", event => {
      const prev = sash.previousElementSibling as HTMLElement, next = sash.nextElementSibling as HTMLElement;
      if (!prev || !next) return;
      event.preventDefault();
      sash.setPointerCapture(event.pointerId);
      sash.classList.add("dragging");
      const from = start(prev.getBoundingClientRect()), room = along(prev.getBoundingClientRect()) + along(next.getBoundingClientRect());
      const move = (e: PointerEvent) => {
        const shares = sharesNow();
        if (!shares || room <= 0) return;
        const pair = shares[i - 1] + shares[i];
        set(pair * (((direction === "row" ? e.clientX : e.clientY) - from) / room));
      };
      const stop = () => {
        sash.classList.remove("dragging");
        sash.removeEventListener("pointermove", move);
        sash.removeEventListener("pointerup", stop);
        sash.removeEventListener("pointercancel", stop);
      };
      sash.addEventListener("pointermove", move);
      sash.addEventListener("pointerup", stop);
      sash.addEventListener("pointercancel", stop);
    });
    sash.addEventListener("dblclick", () => {
      const shares = sharesNow();
      if (!shares) return;
      const half = (shares[i - 1] + shares[i]) / 2;
      set(half);
    });
    sash.addEventListener("keydown", event => {
      const shares = sharesNow();
      if (!shares) return;
      const back = direction === "row" ? "ArrowLeft" : "ArrowUp", on = direction === "row" ? "ArrowRight" : "ArrowDown";
      if (event.key !== back && event.key !== on) return;
      event.preventDefault();
      const step = (shares[i - 1] + shares[i]) * 0.04;
      set(shares[i - 1] + (event.key === on ? step : -step));
    });
    return sash;
  }

  /** Whether the row of tabs holds more than it shows: then its button for all of them stands at its end. */
  private static overflow(strip: HTMLElement): void {
    const more = strip.querySelector<HTMLElement>(".tab-more");
    if (!more) return;
    more.hidden = true;
    more.hidden = strip.scrollWidth <= strip.clientWidth + 1;
  }

  /** Marks the tabs whose file has changes not yet saved, without drawing the rows again. */
  marks(): void {
    for (const item of this.host.querySelectorAll<HTMLElement>(".room-tabs .tab[data-tab]")) {
      item.classList.toggle("dirty", this.hooks.dirty(item.dataset.tab as TabId));
    }
  }

  private splitAt(path: number[]): { shares: number[] } | null {
    let part: Part | undefined = this.room?.root;
    for (const i of path) part = part && part.kind === "split" ? part.parts[i] : undefined;
    return part && part.kind === "split" ? part : null;
  }

  /** The row of tabs of a group, in the markup of the tabs over the text (web/src/tabs.ts). */
  private strip(group: Group, strip: HTMLElement): void {
    const items = group.tabs.map(tab => {
      const item = document.createElement("div");
      item.className = "tab";
      item.setAttribute("role", "tab");
      const lit = this.hooks.lit(group, tab);
      item.tabIndex = lit ? 0 : -1;
      item.dataset.tab = tab;
      const path = pathOf(tab);
      if (path !== null) item.dataset.path = path;
      item.dataset.group = group.id;
      item.setAttribute("aria-selected", String(lit));
      item.classList.toggle("gone", this.hooks.gone(tab));
      item.classList.toggle("dirty", this.hooks.dirty(tab));
      item.title = this.hooks.title(tab);
      const name = document.createElement("span");
      name.className = "name";
      name.textContent = this.hooks.label(tab);
      const shut = document.createElement("button");
      shut.type = "button";
      shut.className = "close";
      shut.tabIndex = -1;
      shut.setAttribute("aria-label", `${this.hooks.closeWord} ${this.hooks.label(tab)}`);
      shut.title = this.hooks.closeWord;
      labelled(shut, "close", "");
      // A dot where the cross is while the file has changes not yet saved; pointing at it shows the cross.
      const unsaved = document.createElement("span");
      unsaved.className = "unsaved";
      unsaved.setAttribute("aria-hidden", "true");
      unsaved.title = "Not saved yet";
      item.append(icon(this.hooks.icon(tab)), name, unsaved, shut);
      let dragged = false;
      item.addEventListener("pointerdown", event => {
        if (event.button !== 0 || (event.target as HTMLElement).closest(".close")) return;
        dragged = false;
        const x0 = event.clientX, y0 = event.clientY;
        item.setPointerCapture(event.pointerId);
        const move = (e: PointerEvent) => {
          if (!this.dragging && Math.hypot(e.clientX - x0, e.clientY - y0) < 5) return;
          if (!this.dragging) { dragged = true; this.startDrag(group.id, tab, item); }
          this.dragTo(e.clientX, e.clientY);
        };
        const stop = (e: PointerEvent) => {
          item.removeEventListener("pointermove", move);
          item.removeEventListener("pointerup", stop);
          item.removeEventListener("pointercancel", stop);
          if (this.dragging) this.endDrag(e.type === "pointerup");
        };
        item.addEventListener("pointermove", move);
        item.addEventListener("pointerup", stop);
        item.addEventListener("pointercancel", stop);
      });
      item.addEventListener("click", event => {
        if (dragged) { dragged = false; return; }
        if ((event.target as HTMLElement).closest(".close")) this.hooks.close(group.id, tab);
        else this.hooks.select(group.id, tab);
      });
      item.addEventListener("auxclick", event => { if (event.button === 1) { event.preventDefault(); this.hooks.close(group.id, tab); } });
      item.addEventListener("keydown", event => {
        if (event.key === "Enter" || event.key === " ") { event.preventDefault(); this.hooks.select(group.id, tab); }
        else if (event.key === "Delete") { event.preventDefault(); this.hooks.close(group.id, tab); }
        else if (event.key === "ArrowRight" || event.key === "ArrowLeft") {
          event.preventDefault();
          const tabs = [...strip.querySelectorAll<HTMLElement>("[role=tab]")], at = tabs.indexOf(item);
          tabs[(at + (event.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length]?.focus();
        }
      });
      return item;
    });
    const transient = this.hooks.transient(group);
    if (transient) {
      const item = document.createElement("div");
      item.className = "tab";
      item.setAttribute("role", "tab");
      item.setAttribute("aria-selected", "true");
      item.tabIndex = 0;
      const name = document.createElement("span");
      name.className = "name";
      name.textContent = transient.name;
      const close = document.createElement("button");
      close.type = "button";
      close.className = "close";
      close.tabIndex = -1;
      close.setAttribute("aria-label", "Leave live document");
      labelled(close, "close", "");
      item.append(icon("axiomFile"), name, close);
      item.onclick = e => (e.target as Element).closest(".close") ? transient.close() : transient.focus();
      item.onkeydown = e => {
        if (e.key === "Delete") transient.close();
        else if (e.key === "Enter" || e.key === " ") transient.focus();
        else if (e.key === "ArrowLeft") items.at(-2)?.focus();
        else if (e.key === "ArrowRight") items[0]?.focus();
        else return;
        e.preventDefault();
      };
      items.push(item);
    }
    const more = document.createElement("button");
    more.type = "button";
    more.className = "tab-more";
    more.textContent = "»";
    more.title = "All tabs of this group";
    more.setAttribute("aria-label", "All tabs of this group");
    more.addEventListener("click", () => {
      const box = more.getBoundingClientRect();
      this.hooks.more(group, box.right, box.bottom);
    });
    strip.replaceChildren(...items, more);
    RoomView.overflow(strip);
    strip.querySelector<HTMLElement>('[aria-selected="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }

  private startDrag(from: string, tab: TabId, item: HTMLElement): void {
    const ghost = document.createElement("div");
    ghost.className = "room-ghost";
    ghost.textContent = this.hooks.label(tab);
    document.body.append(ghost);
    document.body.classList.add("room-dragging");
    item.classList.add("dragged");
    this.dragging = { from, tab, ghost, target: null };
  }

  /** Where the dragged tab would land at `x`, `y`: a place in a row of tabs, or a zone of a group. */
  private dragTo(x: number, y: number): void {
    const drag = this.dragging;
    if (!drag) return;
    drag.ghost.style.transform = `translate(${x + 12}px, ${y + 8}px)`;
    const under = document.elementFromPoint(x, y);
    const groupElement = under?.closest<HTMLElement>(".room-group");
    const id = groupElement?.dataset.group;
    const drawn = id ? this.drawn.get(id) : undefined;
    if (!id || !drawn) { drag.target = null; this.zone.hidden = true; return; }
    const hostBox = this.host.getBoundingClientRect();
    const stripBox = drawn.strip.getBoundingClientRect();
    if (y <= stripBox.bottom) {
      // On a row of tabs: before the tab whose middle is right of the pointer.
      const tabs = [...drawn.strip.querySelectorAll<HTMLElement>("[role=tab]")];
      let index = tabs.findIndex(tab => { const box = tab.getBoundingClientRect(); return x < box.left + box.width / 2; });
      if (index < 0) index = tabs.length;
      drag.target = { group: id, zone: "middle", index };
      const at = tabs[index]?.getBoundingClientRect().left ?? (tabs.length ? tabs[tabs.length - 1].getBoundingClientRect().right : stripBox.left);
      Object.assign(this.zone.style, { left: `${at - hostBox.left - 1}px`, top: `${stripBox.top - hostBox.top}px`, width: "2px", height: `${stripBox.height}px` });
      this.zone.dataset.zone = "place";
      this.zone.hidden = false;
      return;
    }
    const body = drawn.body.getBoundingClientRect();
    const zone = zoneAt(body, x, y);
    drag.target = { group: id, zone };
    const half = { left: [0, 0, 0.5, 1], right: [0.5, 0, 0.5, 1], top: [0, 0, 1, 0.5], bottom: [0, 0.5, 1, 0.5], middle: [0, 0, 1, 1] }[zone];
    Object.assign(this.zone.style, {
      left: `${body.left - hostBox.left + half[0] * body.width}px`,
      top: `${body.top - hostBox.top + half[1] * body.height}px`,
      width: `${half[2] * body.width}px`,
      height: `${half[3] * body.height}px`,
    });
    this.zone.dataset.zone = zone;
    this.zone.hidden = false;
  }

  private endDrag(dropped: boolean): void {
    const drag = this.dragging;
    if (!drag) return;
    this.dragging = null;
    drag.ghost.remove();
    this.zone.hidden = true;
    document.body.classList.remove("room-dragging");
    this.host.querySelector(".tab.dragged")?.classList.remove("dragged");
    if (dropped && drag.target) this.hooks.drop(drag.from, drag.tab, drag.target.group, drag.target.zone, drag.target.index);
  }
}
