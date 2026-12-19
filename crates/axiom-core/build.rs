//! Stamps the commit this core is built from into `axiom_core::COMMIT`, so every
//! build says which Axiom it is (`axiom --version`, the editor's bar, the core's
//! `version` call that Chat and the ChatGPT workbench show). `AXIOM_COMMIT` in the
//! environment wins (a build from a tarball); otherwise `git rev-parse HEAD`, with
//! `-dirty` when the core or the workspace manifest has uncommitted changes;
//! `unknown` outside a checkout.
use std::{env, path::Path, process::Command};

fn git(args: &[&str]) -> Option<String> {
    let out = Command::new("git").args(args).output().ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn main() {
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
