/**
 * A whole file drawn by the language it is written in, known by its ending
 * (docs/sketch/71-files-by-ending.axiom, 2026-12-11). The languages are those of axiom:languages
 * (lib/languages.axiom): a drawing in SVG is shown as a picture, Markdown as
 * the page it writes. Without a word in the file. Tested in
 * test/filedrawn.test.mjs.
 */

/** A language of axiom:languages that draws a whole file, and the way of the picture that shows it. */
export interface FileDrawing { language: "Svg" | "Markdown"; way: "svg" | "docs" }

/** The endings of the languages that draw a whole file: the tag of the language (`language"svg"`), and the endings its files are known by. */
const ENDINGS: Record<string, FileDrawing> = {
  svg: { language: "Svg", way: "svg" },
  md: { language: "Markdown", way: "docs" },
  markdown: { language: "Markdown", way: "docs" },
};

/** How a file is drawn by its ending, or null when no language draws it whole. */
export function drawingOf(path: string): FileDrawing | null {
  const name = path.split("/").pop() ?? "";
  const dot = name.lastIndexOf(".");
  if (dot <= 0) return null;
  return ENDINGS[name.slice(dot + 1).toLowerCase()] ?? null;
}

/**
 * A text in SVG as the address of a picture. The page shows it only through
 * an `<img>`: a picture there runs no script, loads nothing and links nowhere,
 * whatever the file holds; it is never put into the page as markup.
 */
export function svgAddress(text: string): string {
  const bytes = new TextEncoder().encode(text);
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return `data:image/svg+xml;base64,${btoa(binary)}`;
}
