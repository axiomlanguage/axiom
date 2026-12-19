//! Embeds the editor page (built by `npm run build` into out/web) into the
//! binary. Without it the binary still builds; `axiom serve` then serves the
//! HTTP interface and a page that says how to build the editor in.
use std::{env, fs, path::PathBuf, process::Command};

const FILES: &[&str] = &[
    "index.html",
    "style.css",
    "app.js",
    "core.js",
    "notation-map.js",
    "readers.js",
    "highlight.js",
    // The guessed colours of a text in another language (MIT), see web/src/highlight.ts.
    "gpu-lexer.js",
    "gpu-lexer.LICENSE.txt",
    "files.js",
    "file-search.js",
    "defaults.js",
    "page.js",
    // Text colours computed against their surfaces, see web/src/ink.ts.
    "ink.js",
    // The picture of a text, see web/src/picture.ts.
    "picture.js",
    // A function as a workflow that can be changed by hand, see web/src/workflow.ts and web/src/canvas.ts.
    "workflow.js",
    "canvas.js",
    "flow-editor.js",
    "flow-data.js",
    "flow-graph.js",
    "flow-view.js",
    "flow-places.js",
    "flow-layout.js",
    "flow-test.js",
    "flow-value.js",
    "simulation.js",
    // A solid and its picture, see web/src/solid.ts and web/src/model.ts.
    "solid.js",
    "model.js",
    "trace.js",
    "model-embeds.js",
    // The instances as an architecture diagram, see web/src/hierarchy.ts.
    "hierarchy.js",
    // A structure of components drawn beside its text, see web/src/ui.ts.
    "ui.js",
    "arrangement.js",
    "status.js",
    // The commands on whole lines, see web/src/lines.ts.
    "lines.js",
    // Find, replace and go to line, see web/src/find.ts.
    "find.js",
    // The command palette, see web/src/commands.ts.
    "commands.js",
    "menu.js",
    // What the editor can do, written from web/features.axiom.
    "features.html",
    // The docs of a file as they read, see web/src/docs.ts.
    "docs.js",
    // A value shown where it is written, see web/src/embeds.ts; embed.html hosts one.
    "embeds.js",
    "math.js",
    "math-katex.js",
    "KaTeX.LICENSE.txt",
    "source-dependencies.js",
    "embed.html",
    // A renderer of a file, see web/src/jsx.ts; preact.js is what its frame draws it with (scripts/build-web.cjs).
    "jsx.js",
    "preact.js",
    // The view of `axiom mcp`, one page with its script in it, see web/src/mcp-view.ts.
    "mcp-view.html",
    // What agents say they do and what changed in the folder, see web/src/activity.ts.
    "activity.js",
    // What a person sets for themself, see web/src/settings.ts.
    "settings.js",
    // The rows, the caret and the selection, see web/src/view.ts.
    "view.js",
    "host-bridge.js",
    // Vim's modes and keys, see web/src/vim.ts.
    "vim.js",
    // The wiring, the ghost lines and the focus, see web/src/wires.ts.
    "wires.js",
    // The panels of the page and the tabs of the open files, see web/src/layout.ts and web/src/tabs.ts.
    "layout.js",
    "tabs.js",
    // The order of the file list by what the files declare, see web/src/standing.ts and web/src/tree.axiom (generated to tree.ts).
    "standing.js",
    // The files around the open one, see web/src/around.ts.
    "around.js",
    "tree.js",
    "panels.js",
    "tabset.js",
    // The room as panels with tabs, see web/src/room.ts and web/src/roomview.ts.
    "room.js",
    "roomview.js",
    // A whole file drawn by the language of its ending, see web/src/filedrawn.ts.
    "filedrawn.js",
    // The page described in Axiom; the page reads it when it starts.
    "editor.axiom",
    "axiom_core.wasm",
    // The fonts (OFL-1.1), see web/fonts: code and the rest of the page.
    "FiraCodeNerdFont-SemiBold.woff2",
    "FiraCodeNerdFont.LICENSE.txt",
    "JetBrainsMono-Variable.woff2",
    "JetBrainsMono.LICENSE.txt",
];

fn main() {
    compiler();
    println!("cargo:rerun-if-env-changed=AXIOM_WEB_DIR");
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let dir = env::var_os("AXIOM_WEB_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| manifest.join("../../out/web"));
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    for file in FILES {
        println!("cargo:rerun-if-changed={}", dir.join(file).display());
    }
    let mut code = String::from("pub(crate) const ASSETS: &[(&str, &[u8])] = &[\n");
    if FILES.iter().all(|file| dir.join(file).is_file()) {
        for file in FILES {
            let target = out.join(file);
            fs::copy(dir.join(file), &target).unwrap();
            code.push_str(&format!(
                "    ({file:?}, include_bytes!({:?})),\n",
                target.display().to_string()
            ));
        }
    }
    code.push_str("];\n");
    fs::write(out.join("assets.rs"), code).unwrap();
}

/// The CLI owns one build of the current Axiom compiler. All outputs
/// are local to this Cargo target, including the command policy.
fn compiler() {
    println!("cargo:rerun-if-changed=../../compiler");
    println!("cargo:rerun-if-changed=../../scripts/build-cli.mjs");
    println!("cargo:rerun-if-changed=src/commands.axiom");
    println!("cargo:rerun-if-env-changed=AXIOMC");
    println!("cargo:rustc-check-cfg=cfg(axiom_driver)");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    let arch = env::var("CARGO_CFG_TARGET_ARCH").unwrap();
    let platform = match (os.as_str(), arch.as_str()) {
        ("linux", "x86_64") => "x86_64-linux",
        ("linux", "aarch64") => "aarch64-linux",
        ("macos", "x86_64") => "x86_64-macos",
        ("macos", "aarch64") => "arm64-macos",
        _ => "",
    };
    let hosted = !platform.is_empty()
        && env::var("CARGO_CFG_TARGET_POINTER_WIDTH").unwrap() == "64"
        && env::var("CARGO_CFG_TARGET_ENDIAN").unwrap() == "little";
    let target = if hosted { platform } else { "" };
    if let Some(tool) = env::var_os("AXIOMC") {
        // An explicit, current native compiler can build without Node.
        let tool = fs::canonicalize(tool).expect("AXIOMC must point to an Axiom compiler");
        println!("cargo:rerun-if-changed={}", tool.display());
        let emit = |name: &str, args: &[&str]| {
            let result = Command::new(&tool)
                .args(args)
                .output()
                .expect("running AXIOMC");
            assert!(
                result.status.success(),
                "AXIOMC failed for {name}: {}{}",
                String::from_utf8_lossy(&result.stderr),
                String::from_utf8_lossy(&result.stdout)
            );
            fs::write(out.join(name), result.stdout).unwrap();
        };
        emit(
            "commands.rs",
            &["gen", "src/commands.axiom", "--to", "rust"],
        );
        if hosted {
            emit(
                "driver.s",
                &[
                    "driver",
                    "--target",
                    target,
                    "--project",
                    "../../compiler",
                    "statements.ax",
                ],
            );
        }
    } else {
        let result = Command::new("node")
            .arg("../../scripts/build-cli.mjs")
            .arg(&out)
            .arg(target)
            .status()
            .expect("install Node.js or set AXIOMC to a trusted native compiler");
        assert!(result.success(), "Axiom CLI bootstrap failed");
    }
    fs::write(
        out.join("policy.rs"),
        "#[allow(clippy::all)] pub mod commands;\n",
    )
    .unwrap();
    if hosted {
        println!("cargo:rustc-cfg=axiom_driver");
        if os == "macos" {
            // LLVM splits the host into Mach-O subsections at symbols.
            // Keep short branches inside the compiler's own assembly unit.
            println!("cargo:rerun-if-env-changed=CC");
            let object = out.join("driver.o");
            let status = Command::new(env::var_os("CC").unwrap_or_else(|| "cc".into()))
                .arg(format!("--target={arch}-apple-darwin"))
                .arg("-c")
                .arg(out.join("driver.s"))
                .arg("-o")
                .arg(&object)
                .status()
                .expect("assembling the Axiom process entry");
            assert!(status.success(), "Axiom assembly failed");
            println!("cargo:rustc-link-arg-bin=axiom={}", object.display());
        }
    }
}
