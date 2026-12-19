// build-web.cjs copies the pinned, self-contained KaTeX ES module here at build time.
declare const katex: typeof import("katex").default;
export default katex;
