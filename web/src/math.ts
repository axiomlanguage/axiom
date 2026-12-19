import katex from "./math-katex.js";

type MathPreview = { markup: string; error?: never } | { markup?: never; error: string };

const maxInput = 4096;
const maxOutput = 64 * 1024;
const cache = new Map<string, MathPreview>();

/** Typeset a single formula as MathML. Source never grants HTML or network privileges. */
export function renderMath(source: string): MathPreview {
  if (!source.trim()) return { error: "Enter a LaTeX formula." };
  if (source.length > maxInput) return { error: "LaTeX formula is too long to preview." };
  const cached = cache.get(source);
  if (cached) return cached;
  let result: MathPreview;
  try {
    const markup = katex.renderToString(source, {
      output: "mathml", displayMode: true, trust: false, throwOnError: true,
      strict: "error", maxExpand: 256, maxSize: 12,
    });
    result = markup.length <= maxOutput ? { markup } : { error: "LaTeX preview is too large." };
  } catch (error) {
    // KaTeX errors may contain source. The embed escapes this message before showing it.
    result = { error: error instanceof katex.ParseError
      ? error.message.replace(/^KaTeX parse error: /, "").slice(0, 180)
      : "This LaTeX formula could not be rendered." };
  }
  if (cache.size === 48) cache.delete(cache.keys().next().value!);
  cache.set(source, result);
  return result;
}
