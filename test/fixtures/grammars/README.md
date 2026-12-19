# Embedded grammar regression fixtures

These are test-only copies of the Markdown/HTML TextMate grammars shipped in
code-server 4.135.0 (VS Code 1.135.0). No network, stub grammar or editor install is
needed to reproduce the doc-boundary regression. Fixtures are excluded from the VSIX.

- `markdown.json`: `extensions/markdown-basics/syntaxes/markdown.tmLanguage.json`;
  https://github.com/microsoft/vscode-markdown-tm-grammar/commit/0812fc4b190efc17bfed0d5b4ff918eff8e4e377
  — Microsoft, MIT; see `LICENSE-markdown.txt`.
- `html.json`: `extensions/html/syntaxes/html.tmLanguage.json`;
  https://github.com/textmate/html.tmbundle/commit/0c3d5ee54de3a993f747f54186b73a4d2d3c44a2
- `html-derivative.json`: `extensions/html/syntaxes/html-derivative.tmLanguage.json`;
  https://github.com/textmate/html.tmbundle/commit/390c8870273a2ae80244dae6db6ba064a802f407

The HTML bundle's permission notice (from its README.mdown) applies to the HTML fixtures:

> Permission to copy, use, modify, sell and distribute this
> software is granted. This software is provided "as is" without
> express or implied warranty, and with no claim as to its
> suitability for any purpose.

Each grammar retains its upstream provenance metadata. Other fenced-code language
grammars are not loaded by this fixture; the regression tests target Markdown/HTML,
doc boundaries and explicit Pseudocode references only.
