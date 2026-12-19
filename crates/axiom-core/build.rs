//! Expose the source revision to the CLI, editor and core consumers.
//! Archive builds can supply AXIOM_COMMIT. In a checkout, use HEAD and
//! append -dirty for changes to the core or workspace manifest.
//! Without either source, report unknown.
use std::{env, path::Path, process::Command};

fn git(args: &[&str]) -> Option<String> {
    let out = Command::new("git").args(args).output().ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

// Keep the public borrowed slice while using the same ordered vocabulary
// as the Axiom declaration reader. This projection has no host effects.
#[rustfmt::skip]
#[allow(clippy::all)]
#[path = "src/declaration_shapes.rs"]
mod grammar;

fn main() {
    println!("cargo:rerun-if-changed=src/declaration_shapes.rs");
    let words = grammar::builtin_words(0);
    let names: Vec<_> = words.split_ascii_whitespace().collect();
    let dir = env::var_os("OUT_DIR").unwrap();
    std::fs::write(
        Path::new(&dir).join("builtin_names.rs"),
        format!("&{names:?}"),
    )
    .unwrap();
    println!("cargo:rerun-if-env-changed=AXIOM_COMMIT");
    let commit = env::var("AXIOM_COMMIT")
        .ok()
        .filter(|c| !c.trim().is_empty())
        .or_else(|| {
            let head = git(&["rev-parse", "HEAD"])?;
            if let Some(dir) = git(&["rev-parse", "--absolute-git-dir"]) {
                let dir = Path::new(&dir);
                println!("cargo:rerun-if-changed={}", dir.join("HEAD").display());
                println!("cargo:rerun-if-changed={}", dir.join("index").display());
                if let Some(name) = git(&["symbolic-ref", "-q", "HEAD"]) {
                    println!("cargo:rerun-if-changed={}", dir.join(name).display());
                }
            }
            let dirty = git(&[
                "status",
                "--porcelain",
                "--",
                ".",
                "../../Cargo.toml",
                "../../Cargo.lock",
            ])
            .is_some_and(|s| !s.is_empty());
            Some(if dirty { format!("{head}-dirty") } else { head })
        })
        .unwrap_or_else(|| "unknown".into());
    println!("cargo:rustc-env=AXIOM_COMMIT={commit}");
}
