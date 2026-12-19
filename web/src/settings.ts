/**
 * What a person sets for themself: kept in this browser, not in the folder.
 * The description of the page (web/editor.axiom) says how the page looks for
 * everyone; these say how one person writes in it.
 */
export type CaretShape = "bar" | "block" | "underline";

export interface Settings {
  /** The caret while text is typed. With Vim, the normal mode always has the block. */
  caret: CaretShape;
  blink: boolean;
  /** Vim's modes and keys in the text. */
  vim: boolean;
  /** One colour per member of a routed set, on every place it is written. */
  wiring: boolean;
  /** Align assignments visually without changing the source. */
  grid: boolean;
  formulas: boolean;
  formulaPreview: "roof" | "bubble" | "plain";
  /** What is open as lines that are not in the text yet; Tab writes one. */
  ghosts: boolean;
  /** Resting the pointer on a name shows its value (app.ts, `hovered`; embeds.ts). */
  embeds: boolean;
  /** The whole line of a finding or an open state is tinted. */
  lines: boolean;
  /** 0 off, 1 folds what is around the part at the caret, 2 shows that part alone. */
  focus: number;
  /** The notation the text is shown and typed in: `folder` (project default), `signs` or `en`. */
  notation: "folder" | "signs" | "en";
  /** Own words for signs, as `signs { }` of a settings file writes them: `"->" = "nach"`, one a line. They hold in the notation above, not in `folder`. */
  words: string;
  /** The notation or the words were chosen in this browser: `axiom serve` no longer gives the person's own. */
  notationHere: boolean;
}

export const SETTINGS: Settings = { caret: "bar", blink: true, vim: false, wiring: true, grid: false, formulas: false, formulaPreview: "roof", ghosts: true, embeds: true, lines: true, focus: 0, notation: "folder", words: "", notationHere: false };

const KEY = "axiom-editor-settings";

/** The kept settings over the built-in ones; a value of the wrong kind keeps the built-in one. */
export function loadSettings(): Settings {
  const result: Settings = { ...SETTINGS };
  try {
    const kept = JSON.parse(localStorage.getItem(KEY) ?? "{}") as Record<string, unknown>;
    for (const [name, value] of Object.entries(SETTINGS)) {
      if (typeof kept[name] === typeof value) (result as unknown as Record<string, unknown>)[name] = kept[name];
    }
  } catch { /* storage is optional, and what it holds may not read */ }
  if (!["bar", "block", "underline"].includes(result.caret)) result.caret = SETTINGS.caret;
  result.focus = [0, 1, 2].includes(result.focus) ? result.focus : 0;
  if (!["folder", "signs", "en"].includes(result.notation)) result.notation = SETTINGS.notation;
  if (!["roof", "bubble", "plain"].includes(result.formulaPreview)) result.formulaPreview = SETTINGS.formulaPreview;
  return result;
}

export function saveSettings(settings: Settings): void {
  try { localStorage.setItem(KEY, JSON.stringify(settings)); } catch { /* storage is optional */ }
}
