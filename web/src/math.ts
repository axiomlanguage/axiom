import { domainSeparator, formulaSign } from "./notation-map.js";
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

export interface FormulaPart { start: number; end: number; gap: boolean }

/** Source spans partition the line, including indentation, quotes and trailing spaces.
 * A mapping head and its body are separate items. Keep operators in quoted text
 * and nested expressions intact. No source is evaluated by this projection. */
export function formulaParts(line: string): FormulaPart[] {
  const parts: FormulaPart[] = [];
  let start = 0, depth = 0;
  function split(end: number) {
    if (end <= start) return;
    const value = line.slice(start, end);
    const a = start + value.length - value.trimStart().length;
    const b = Math.max(a, start + value.trimEnd().length);
    if (start < a) parts.push({ start, end: a, gap: true });
    if (a < b) parts.push({ start: a, end: b, gap: false });
    if (b < end) parts.push({ start: b, end, gap: true });
    start = end;
  }
  for (const m of line.matchAll(/"(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?|\$(?:\\.|[^$\\])*\$|\/\/.*|==|!=|<=|>=|=>|[=()[\]]/gu)) {
    const token = m[0], at = m.index!;
    if (token.startsWith("//") || token.startsWith("$")) { split(at); split(at + token.length); }
    else if (token === "(" || token === "[") depth++;
    else if (token === ")" || token === "]") depth = Math.max(0, depth - 1);
    else if (!depth && (token === "=" || token === "=>")) split(at + token.length);
  }
  split(line.length);
  return parts;
}

const escapeFormula = (s: string) => s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");

/** Native MathML for Axiom tokens, the same restricted KaTeX as embeds for
 * explicit LaTeX. Whitespace in words is never interpreted as multiplication. */
export function formulaMarkup(raw: string): string {
  const text = raw.trim();
  if (!text || text.length > maxInput) return escapeFormula(raw);
  if (text.startsWith("//")) return '<span class="formula-comment">' + escapeFormula(text) + '</span>';
  const color = /^(?:"(#[a-f\d]{3,8})"|'(#[a-f\d]{3,8})'|(#[a-f\d]{3,8}))$/i.exec(text);
  const hex = color && (color[1] || color[2] || color[3]);
  if (hex && [4, 5, 7, 9].includes(hex.length))
    return '<span class="formula-chip" data-hex="' + hex + '"></span><span class="formula-hex">' + hex + '</span>';
  const latex = /^\$([\s\S]+)\$$/.exec(text) ?? /^(?:latex|tex)\s*"((?:[^"\\]|\\.)*)"$/i.exec(text);
  if (latex) return renderMath(latex[1]).markup ?? escapeFormula(text);
  const tokens: string[] = text.match(/"(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?|[\p{L}_][\p{L}\p{M}\p{N}_]*|\d+(?:\.\d+)?|->|=>|<=|>=|!=|==|\.\.|\{\}|\S/gu) ?? [];
  if (tokens.length > 128) return escapeFormula(text);
  const pieces: string[] = [];
  // Leave nested type calls and case patterns alone.
  const domain = tokens.findIndex((v, i) => v === "(" && tokens[i-1] === ":");
  const arrow = tokens.indexOf("->");
  const product = domain >= 0 && arrow > domain && tokens[arrow-1] === ")" &&
    tokens.slice(domain+1, arrow-1).includes(",") &&
    tokens.slice(domain+1, arrow-1).every(x => x === "," || /^[\p{L}_][\p{L}\p{N}_]*$/u.test(x));
  const atom = (s: string) => {
    const sym = formulaSign(s);
    if (s === ":") return '<mo lspace="0.10em" rspace="0.25em">:</mo>';
    if (sym !== s) return /^[ℕℚℝℤ]$/u.test(sym) ? '<mi class="formula-type">' + sym + '</mi>' : '<mo>' + sym + '</mo>';
    if (/^["']/.test(s)) return '<mtext>' + escapeFormula(s) + '</mtext>';
    if (/^\d/.test(s)) return '<mn>' + s + '</mn>';
    if (/^[\p{L}_]/u.test(s)) return '<mi class="' + (/^\p{Lu}/u.test(s) ? "formula-type" : "formula-name") + '">' + escapeFormula(s) + '</mi>';
    if (s === "{}" && tokens.includes("!")) return '<mi>∅</mi>';
    if (s === "!") return '<mo lspace="0.3em" rspace="0.2em">!</mo>';
    return '<mo>' + escapeFormula(s) + '</mo>';
  };
  // Group balanced parentheses before constructing a fraction or exponent.
  const groups: number[] = [];
  for (let i = 0; i < tokens.length; i++) {
    if (product && (i === domain || i === arrow - 1)) continue;
    const t = domainSeparator(product && i > domain && i < arrow, tokens[i]);
    if (t === "(") { groups.push(pieces.length); pieces.push(atom(t)); continue; }
    if (t === ")" && groups.length) {
      const start = groups.pop()!;
      pieces.push('<mrow>' + pieces.splice(start).join("") + atom(t) + '</mrow>');
    } else pieces.push(atom(t));
    if (t === "/" || t === "^" || pieces.length < 3) continue;
    const op = pieces.at(-2);
    if (op !== "<mo>/</mo>" && op !== "<mo>^</mo>") continue;
    const [a, , b] = pieces.splice(-3);
    const strip = (x: string) => x.replace(/^<mrow><mo>\(<\/mo>(.*)<mo>\)<\/mo><\/mrow>$/, "<mrow>$1</mrow>");
    pieces.push(op === "<mo>/</mo>" ? "<mfrac>" + strip(a) + strip(b) + "</mfrac>" : "<msup>" + a + b + "</msup>");
  }
  return '<math display="block"><mrow>' + pieces.join("") + '</mrow></math>';
}
