/**
 * How the text and the picture stand to each other
 * (docs/sketch/54-arrangement.axiom): beside each other, the picture below
 * with a line to drag, or one at a time in tabs. Said in web/editor.axiom
 * (`views.arrangement`),
 * switched by the buttons of the picture's bar, kept per browser. The look
 * of each is web/style.axiom (`body[data-arrangement]`); this file holds
 * what is decided without a page, tested in test/arrangement.test.mjs.
 */
export const ARRANGEMENTS = ["beside", "below", "tabs"] as const;
export type Arrangement = typeof ARRANGEMENTS[number];
/** Which of the two is in front, when they stand one at a time. */
export type Side = "text" | "picture";

/**
 * The two arrangements there were before 2026-12-10 and what they are now
 *:
 * stacked was below without the line, toggle was tabs without the tabs.
 * A browser that kept one of them starts in the one it became.
 */
const BECAME: Record<string, Arrangement> = { stacked: "below", toggle: "tabs" };

export function arrangementOf(text: unknown): Arrangement | null {
  if (typeof text !== "string") return null;
  return (ARRANGEMENTS as readonly string[]).includes(text) ? text as Arrangement : BECAME[text] ?? null;
}

/** The arrangement the page starts in: what this browser kept, else what the description says, else beside. */
export function startingArrangement(kept: unknown, described: unknown): Arrangement {
  return arrangementOf(kept) ?? arrangementOf(described) ?? "beside";
}

/** Whether the line between the text and the picture is there, and which way it is dragged. */
export function dividerOf(arrangement: Arrangement): "vertical" | "horizontal" | null {
  return arrangement === "beside" ? "vertical" : arrangement === "below" ? "horizontal" : null;
}

/**
 * How much more room an arrow key gives the picture, in pixels: the picture
 * stands right of the line (beside) or under it (below), so the key that
 * moves the line towards the text gives it more.
 */
export function stepOf(arrangement: Arrangement, key: string): number {
  const along = dividerOf(arrangement);
  if (along === "vertical") return key === "ArrowLeft" ? 24 : key === "ArrowRight" ? -24 : 0;
  if (along === "horizontal") return key === "ArrowUp" ? 24 : key === "ArrowDown" ? -24 : 0;
  return 0;
}

/** The room the picture gets, kept between its least and what leaves the text its least. */
export function clampedRoom(wanted: number, room: number, least: number, leaveText: number): number {
  return Math.round(Math.max(least, Math.min(wanted, room - leaveText)));
}

/**
 * Which side is in front after the Picture button: in tabs, showing the
 * picture brings it to the front and hiding it leaves the text; the other
 * arrangements have no front.
 */
export function sideAfterPicture(arrangement: Arrangement, shown: boolean, side: Side): Side {
  if (arrangement !== "tabs") return side;
  return shown ? "picture" : "text";
}
