# ChatGPT uses the desktop editor build

Desktop, `axiom serve`, and the ChatGPT workbench use one editor, built from
`web/` on `main`. Do not recreate the page inside the Site or maintain a
separate editor branch. The Site deployment repository is distribution only.

For a coordinated release, use one clean canonical checkout, build the editor
with `npm run build`, then record `git rev-parse HEAD` into
`out/web/source-commit.txt`. Install the pinned host tooling with `(cd deploy/chatgpt && npm ci)` and
run `node deploy/chatgpt/build-editor.mjs out/web "$SITE/built" "$SITE/runtime/cad.example" "$SITE/runtime/ui.example"`
from the canonical repository root. The host output includes the exact
editor commit, its styles, fonts and compiler. The Site MCP exposes that
commit's editor HTML as a private resource and compiler chunks through a widget-only tool. Build the
desktop application from the same checkout. Do not release a hand-edited UI
or silently combine different renderer and compiler builds.

The ChatGPT host adapter emulates the folder API for scratch files. No desktop
directory is shared, no source is sent off-device while editing, and the
user must explicitly choose “Use in chat” to share it with the model. The
native window, folder picker, desktop filesystem, and graphics availability
remain host-specific. The GLSL sandbox is a separate experiment, not a
second editor.
