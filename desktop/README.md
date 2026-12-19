# Axiom Dev (desktop)

The Axiom editor as a desktop app: one window with the page of `axiom serve` on
one folder of this machine. The desktop shell uses Tauri 2. The plan and what is still open is `namespace DesktopApp` in
[work.axiom](../work.axiom).

Only the dev build exists: **Axiom Dev**, `dev.axlang.axiom.dev`. A release
named Axiom gets its own id and installs next to it. The window is titled
**Axiom** (2026-12-06); the folder is named in the
file list, not in the title.

## What it is

- The page is out/web as `axiom-cli` embeds it (`crates/axiom-cli/build.rs`); the
  file side (`GET api/files`, `GET api/file?path=`, `PUT api/file` with
  `{text, version}` and `409` when the file changed) is `axiom_cli::serve::Folder`,
  the code `axiom serve` runs. `src-tauri/src/main.rs` answers both through the
  scheme `axiom://localhost/`, so nothing listens on a port and the origin
  stays the same between starts (local storage keeps the playground and the view).
- No UI library, no Tauri plugin, no IPC command, no auto-update, no store.
  The folder dialog is `NSOpenPanel` of the app itself (`objc2-app-kit`, which
  Tauri already builds), not a plugin.

## Use

```sh
"Axiom Dev.app/Contents/MacOS/axiom-desktop" ~/notes          # this folder
"Axiom Dev.app/Contents/MacOS/axiom-desktop" '#play=cHJvamVjdCBBIHsKfQo'
open -a "Axiom Dev" --args ~/notes
```

Without a folder it opens the last one; without any, the page opens the
playground. It asks nothing at the start: the open dialog during the launch
was a modal panel behind other windows, and while it was open the app did
not quit (2026-12-10). Another folder is opened while the app runs: the name
of the folder over the files (or "Open folder…" without one), Cmd+O or the
palette show the open dialog of the app (a panel of its own, `NSOpenPanel`),
and the recent folders. The last folder is kept in
`~/Library/Application Support/dev.axlang.axiom.dev/last-folder`, the recent
ones beside it in `recent-folders`.

The development bundle identifier changed. Existing installations keep
their data in the previous app directory. Reopen the project folder on
the first launch of this build to populate its recent list.

`desktop/quit-test.sh <binary>` starts the app without a folder and with
one, asks it to quit as `osascript … quit` and Cmd+Q do, and fails when it
is still running after five seconds; it puts the kept folders back after.

## Build

Needs Rust, Node and macOS (the dev build is for the owner's MacBook Pro M4). Build
the page first, then the app; keep the Cargo target under
`~/agent-work/.cache/`, never `/tmp`.

```sh
npm ci && npm run build                    # in the repository: out/web
cd desktop
npm ci
CARGO_TARGET_DIR=~/agent-work/.cache/axiom-desktop-target npx tauri build --bundles app
```

The app lands in `$CARGO_TARGET_DIR/release/bundle/macos/Axiom Dev.app`. It is
not signed; signing is a later step with its own approval.
Tests: `cargo test` in `desktop/src-tauri`.

The icon is [icon.svg](icon.svg): the mark of
[assets/logo/axiom-mark.svg](../assets/logo/axiom-mark.svg) in `#f2f2f2` on a
black superellipse that fills the macOS icon grid (824 of 1024 px), so macOS
puts no grey plate behind it (2026-12-06). When the mark changes, copy its paths into icon.svg and run
`npx tauri icon icon.svg -o src-tauri/icons` (keep `32x32.png`, `128x128.png`,
`128x128@2x.png`, `icon.icns`).

## Built

2026-12-06, MacBook Pro M4, main at a65f19e, by the session that
keeps the logo, directly on the Mac in the local desktop session:
`npm ci && npm run build`, then `npx tauri build --bundles app` with 4 jobs
at low priority, target under `~/agent-work/.cache/axiom-desktop-target`
(the first build took 1 min 18 s of compiling). `cargo test` in
`desktop/src-tauri`: 3 passed. The bundle is 13.6 MiB, signed ad hoc by the
linker only, and was copied to `/Applications/Axiom Dev.app`.

Started once with `open -g "/Applications/Axiom Dev.app" --args <this
repository>`: the window `axiom-self — Axiom Dev` showed the file tree, a file
in the Nested view and the finding line. Looked at as a picture of the window
only; nothing was clicked or typed, so saving, the folder dialog and
`#play=` are not checked on the Mac. The app came to the front although it
was started with `-g`: Tauri activates the app at launch ignoring other apps.
Since then it is built with `activate_ignoring_other_apps(false)` and
activates at launch only when no other app is active.

2026-12-06, again on macOS, main at 547a981, over SSH from a development host.
Rebuilt to check `open -g` using `npm run build` with the rustup toolchain (the Homebrew
Rust has no wasm32 target), `npx tauri build --bundles app` with 4 jobs at
nice 10 in the same target (21 s), installed to `/Applications/Axiom Dev.app`
(the previous bundle kept in `~/agent-work/.cache/axiom-desktop-tmp`).
Started with `open -g -a "/Applications/Axiom Dev.app" --args <this
repository>`: the app in front was Claude before and 6 s after the start
(`lsappinfo front`), and the window `axiom-self — Axiom Dev` (1280 by 820)
was on screen behind it (CGWindowList). No picture was taken; saving, the
folder dialog and `#play=` are still not checked on the Mac.

2026-12-07, on macOS, main at 9ebe96a: the page with the wiring, ghost lines, focus, settings, Vim, the
stamp fold and the new picture. `npm run build:web`, then `npx tauri build
--bundles app` with 4 jobs at nice 10 in the same target (1 min 07 s; bundle
13.9 MiB), `cargo test --locked` in `desktop/src-tauri`: 3 passed. Installed
to `/Applications/Axiom Dev.app` (the previous bundle kept in
`~/agent-work/.cache/axiom-desktop-tmp/AxiomDev-before-9ebe96a.app`).
Started with `open -g -a "/Applications/Axiom Dev.app" --args <this
repository>`: the app in front stayed the same and the window `Axiom` (1280
by 820) was there. That the app runs the new page is known from two things:
the binary holds the new modules, and at that start the page wrote
`axiom-editor-settings` into the app's local storage, a key only the page
since 2b539d7 writes. The same page was loaded in WebKit without a window
from `axiom serve` on this folder: no script error, 99 rows, 4 ghost lines,
80 wired names in `examples/routes.axiom`. A picture of the app's own window
taken while it was behind other windows is empty grey; whether WebKit paints
a window that was never in front was not settled, and nobody looked at the
window in front. Nothing was clicked or typed in the app, so saving, the
folder dialog and `#play=` are still not checked on the Mac. The app was
quit again after the check.

2026-12-07, again on macOS, main at e6525d7: the page with combinations and the file list whose icons say what
a file is for. `npx tauri build --bundles app` with 4 jobs at nice 10 in the
same target (bundle 14 MiB), `cargo test --locked` in `desktop/src-tauri`:
3 passed. An instance of the app that had been running since 13:41 was quit
(the screen was locked), the new bundle installed to
`/Applications/Axiom Dev.app` (the previous one kept in
`~/agent-work/.cache/axiom-desktop-tmp/AxiomDev-before-e6525d7.app`) and
started with `open -g -a "/Applications/Axiom Dev.app" --args <this
repository>`; it was left running. That it carries the new page is known
from the binary only (it holds `folderOpen` and `byName`); nobody looked at
its window, and nothing was clicked or typed in it.
