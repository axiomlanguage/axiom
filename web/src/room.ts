/**
 * The room of the editor as panels with tabs, as in VS Code
 * (docs/sketch/67-panels.axiom, 2026-12-10). What the room
 * is, without a page: a tree of splits in rows and columns, a group of tabs
 * at each end. Every function gives a new room and leaves the one it is
 * given as it was. Drawn by web/src/roomview.ts, tested in
 * test/room.test.mjs.
 */

/** A tab: a file as text (`file:<path>`) or the picture (`view:picture`). */
export type TabId = string;
export const PICTURE: TabId = "view:picture";
export const fileTab = (path: string): TabId => `file:${path}`;
export const pathOf = (tab: TabId): string | null => (tab.startsWith("file:") ? tab.slice(5) : null);

export interface Group { kind: "group"; id: string; tabs: TabId[]; active: TabId | null }
export interface Split { kind: "split"; direction: "row" | "column"; parts: Part[]; shares: number[] }
export type Part = Group | Split;
/** The tree, and the group that has the focus: the one the text is written in. */
export interface Room { root: Part; focused: string }
export type Side = "left" | "right" | "top" | "bottom";

let made = 0;
/** A name for a new group that no group of `room` has. */
function freshId(room: Room | null): string {
  const taken = new Set(room ? groupsOf(room.root).map(g => g.id) : []);
  let id: string;
  do id = `g${++made}`; while (taken.has(id));
  return id;
}

export function groupsOf(part: Part): Group[] {
  return part.kind === "group" ? [part] : part.parts.flatMap(groupsOf);
}

export function groupOf(room: Room, id: string): Group | null {
  return groupsOf(room.root).find(g => g.id === id) ?? null;
}

/** The group that holds `tab`, the focused one first when two hold it. */
export function holding(room: Room, tab: TabId): Group | null {
  const groups = groupsOf(room.root);
  return groups.find(g => g.id === room.focused && g.tabs.includes(tab)) ?? groups.find(g => g.tabs.includes(tab)) ?? null;
}

/** One group with these tabs, the first in front. */
export function single(tabs: TabId[], active: TabId | null = tabs[0] ?? null): Room {
  const id = freshId(null);
  return { root: { kind: "group", id, tabs: [...tabs], active }, focused: id };
}

/** Changes the parts of the tree with `change`, from the leaves up. */
function mapTree(part: Part, change: (part: Part) => Part): Part {
  if (part.kind === "group") return change({ ...part, tabs: [...part.tabs] });
  return change({ ...part, parts: part.parts.map(p => mapTree(p, change)), shares: [...part.shares] });
}

/**
 * The room as it is shown: a group without tabs is gone and its room goes
 * to its neighbours, a split of one part is that part, a split in a split
 * of the same direction is one split. The focus stays on a group that is.
 * While no file is open the focused group stays, empty: the playground is
 * written there.
 */
export function normalize(room: Room): Room {
  const anyFile = groupsOf(room.root).some(g => g.tabs.some(t => pathOf(t) !== null));
  const tidy = (part: Part): Part | null => {
    if (part.kind === "group") {
      if (!part.tabs.length) return anyFile || part.id !== room.focused ? null : { ...part, active: null };
      const active = part.active && part.tabs.includes(part.active) ? part.active : part.tabs[0];
      return { ...part, active };
    }
    const parts: Part[] = [], shares: number[] = [];
    part.parts.forEach((child, i) => {
      const kept = tidy(child);
      if (!kept) return;
      const share = part.shares[i] ?? 1;
      if (kept.kind === "split" && kept.direction === part.direction) {
        const sum = kept.shares.reduce((a, b) => a + b, 0) || 1;
        kept.parts.forEach((inner, j) => { parts.push(inner); shares.push(share * kept.shares[j] / sum); });
      } else {
        parts.push(kept);
        shares.push(share);
      }
    });
    if (!parts.length) return null;
    if (parts.length === 1) return parts[0];
    const sum = shares.reduce((a, b) => a + b, 0) || 1;
    return { kind: "split", direction: part.direction, parts, shares: shares.map(s => s / sum) };
  };
  const root = tidy(room.root) ?? { kind: "group", id: room.focused, tabs: [], active: null };
  const groups = groupsOf(root);
  const focused = groups.some(g => g.id === room.focused) ? room.focused : groups[0].id;
  return { root, focused };
}

function withGroup(room: Room, id: string, change: (group: Group) => Group): Room {
  return { ...room, root: mapTree(room.root, part => (part.kind === "group" && part.id === id ? change(part) : part)) };
}

/** Shows `tab` in group `id`: in front, after the tab in front when it is new there. */
export function open(room: Room, id: string, tab: TabId): Room {
  return withGroup(room, id, group => {
    if (group.tabs.includes(tab)) return { ...group, active: tab };
    const at = group.active ? group.tabs.indexOf(group.active) + 1 : group.tabs.length;
    return { ...group, tabs: [...group.tabs.slice(0, at), tab, ...group.tabs.slice(at)], active: tab };
  });
}

/** Adds `tab` to group `id` after the tab in front, without bringing it to the front (a group without tabs shows it). */
export function add(room: Room, id: string, tab: TabId): Room {
  return withGroup(room, id, group => {
    if (group.tabs.includes(tab)) return group;
    const at = group.active ? group.tabs.indexOf(group.active) + 1 : group.tabs.length;
    return { ...group, tabs: [...group.tabs.slice(0, at), tab, ...group.tabs.slice(at)], active: group.active ?? tab };
  });
}

/** Puts `tab` in front of its group, which takes the focus when it is a file. */
export function select(room: Room, id: string, tab: TabId): Room {
  const next = withGroup(room, id, group => (group.tabs.includes(tab) ? { ...group, active: tab } : group));
  return pathOf(tab) !== null ? { ...next, focused: id } : next;
}

/** Closes `tab` in group `id`; the tab beside it comes to the front, and an empty group is gone. */
export function close(room: Room, id: string, tab: TabId): Room {
  return normalize(withGroup(room, id, group => {
    const at = group.tabs.indexOf(tab);
    if (at < 0) return group;
    const tabs = group.tabs.filter(t => t !== tab);
    const active = group.active === tab ? tabs[Math.min(at, tabs.length - 1)] ?? null : group.active;
    return { ...group, tabs, active };
  }));
}

/** Closes `tab` in every group. */
export function closeEverywhere(room: Room, tab: TabId): Room {
  return groupsOf(room.root).filter(g => g.tabs.includes(tab)).reduce((r, g) => close(r, g.id, tab), room);
}

/**
 * Moves `tab` from group `from` into group `to`, before its tab at `index`
 * (at the end without one), in front there and, for a file, with the focus.
 * A file already in `to` is not there twice.
 */
export function move(room: Room, from: string, tab: TabId, to: string, index?: number): Room {
  if (from === to) {
    return withGroup(room, to, group => {
      const rest = group.tabs.filter(t => t !== tab);
      const before = index === undefined ? rest.length : Math.max(0, Math.min(rest.length, index - (group.tabs.indexOf(tab) < index ? 1 : 0)));
      return { ...group, tabs: [...rest.slice(0, before), tab, ...rest.slice(before)], active: tab };
    });
  }
  let next = withGroup(room, to, group => {
    const rest = group.tabs.filter(t => t !== tab);
    const before = index === undefined ? rest.length : Math.max(0, Math.min(rest.length, index));
    return { ...group, tabs: [...rest.slice(0, before), tab, ...rest.slice(before)], active: tab };
  });
  if (pathOf(tab) !== null) next = { ...next, focused: to };
  return close(next, from, tab);
}

/**
 * Splits group `id` to `side` with a new group that shows `tab`, taken out
 * of group `from` when one is given (a drag), else added (Split right of the
 * file in front, which then stands in both). The new group has the focus
 * when it shows a file. Splitting a group with its only tab out of itself
 * changes nothing.
 */
export function split(room: Room, id: string, side: Side, tab: TabId, from?: string): Room {
  const target = groupOf(room, id);
  if (!target) return room;
  if (from === id && target.tabs.length === 1) return room;
  const fresh: Group = { kind: "group", id: freshId(room), tabs: [tab], active: tab };
  const direction = side === "left" || side === "right" ? "row" : "column";
  const first = side === "left" || side === "top";
  let next: Room = { ...room, root: mapTree(room.root, part => {
    if (part.kind !== "group" || part.id !== id) return part;
    return { kind: "split", direction, parts: first ? [fresh, part] : [part, fresh], shares: [0.5, 0.5] };
  }) };
  if (from !== undefined) next = close(next, from, tab);
  if (pathOf(tab) !== null) next = { ...next, focused: fresh.id };
  return normalize(next);
}

/** The group after `id` in the order they stand (the first after the last), or null when it is alone. */
export function nextGroup(room: Room, id: string): Group | null {
  const groups = groupsOf(room.root);
  if (groups.length < 2) return null;
  const at = groups.findIndex(g => g.id === id);
  return groups[(at + 1) % groups.length];
}

/** Shares the room of the split at `path` (indexes from the root) anew. */
export function reshare(room: Room, path: number[], shares: number[]): Room {
  const at = (part: Part, rest: number[]): Part => {
    if (part.kind !== "split") return part;
    if (!rest.length) {
      if (shares.length !== part.parts.length) return part;
      const sum = shares.reduce((a, b) => a + Math.max(0, b), 0) || 1;
      return { ...part, shares: shares.map(s => Math.max(0, s) / sum) };
    }
    const [i, ...more] = rest;
    return { ...part, parts: part.parts.map((p, j) => (j === i ? at(p, more) : p)) };
  };
  return { ...room, root: at(room.root, path) };
}

/**
 * The room a folder starts in when none is kept: the files in one group,
 * and the picture beside it, below it or as a tab of the same group, as the
 * arrangement says (docs/sketch/54-arrangement.axiom), when it is shown.
 */
export function startingRoom(files: TabId[], current: TabId | null, picture: boolean, arrangement: "beside" | "below" | "tabs"): Room {
  const room = single(files, current ?? files[0] ?? null);
  return picture ? placePicture(room, arrangement) : room;
}

/** Puts the picture where the arrangement says, beside the focused group; where it is, it comes to the front. */
export function placePicture(room: Room, arrangement: "beside" | "below" | "tabs"): Room {
  const there = holding(room, PICTURE);
  if (there) return select(room, there.id, PICTURE);
  const focused = groupOf(room, room.focused);
  // As a tab beside the files; without a file it stands beside the playground.
  if (arrangement === "tabs" && focused?.tabs.some(t => pathOf(t) !== null)) return open(room, room.focused, PICTURE);
  return split(room, room.focused, arrangement === "below" ? "bottom" : "right", PICTURE);
}

/** The room as it is kept: JSON. */
export function writeRoom(room: Room): string {
  return JSON.stringify(room);
}

/**
 * A kept room as it can be read, with only the tabs `keep` lets stay, or
 * null when it does not read. A group appears once; shares are numbers.
 */
export function readRoom(raw: string | null, keep: (tab: TabId) => boolean): Room | null {
  if (!raw) return null;
  let data: unknown;
  try { data = JSON.parse(raw); } catch { return null; }
  const seen = new Set<string>();
  const part = (value: unknown): Part | null => {
    if (!value || typeof value !== "object") return null;
    const v = value as Record<string, unknown>;
    if (v.kind === "group" && typeof v.id === "string" && !seen.has(v.id) && Array.isArray(v.tabs)) {
      seen.add(v.id);
      const tabs = [...new Set(v.tabs.filter((t): t is string => typeof t === "string" && (t === PICTURE || t.startsWith("file:")) && keep(t)))];
      const active = typeof v.active === "string" && tabs.includes(v.active) ? v.active : tabs[0] ?? null;
      return { kind: "group", id: v.id, tabs, active };
    }
    if (v.kind === "split" && (v.direction === "row" || v.direction === "column") && Array.isArray(v.parts) && Array.isArray(v.shares)) {
      const parts: Part[] = [], shares: number[] = [];
      v.parts.forEach((p, i) => {
        const read = part(p);
        if (!read) return;
        parts.push(read);
        const share = (v.shares as unknown[])[i];
        shares.push(typeof share === "number" && Number.isFinite(share) && share > 0 ? share : 1);
      });
      return parts.length ? { kind: "split", direction: v.direction, parts, shares } : null;
    }
    return null;
  };
  const record = data as Record<string, unknown>;
  const root = part(record?.root);
  if (!root) return null;
  const focused = typeof record.focused === "string" ? record.focused : "";
  const room = normalize({ root, focused });
  return groupsOf(room.root).some(g => g.tabs.length) ? room : null;
}
