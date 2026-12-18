//! Embeds the editor page (built by `npm run build` into out/web) into the
//! binary. Without it the binary still builds; `axiom serve` then serves the
//! HTTP interface and a page that says how to build the editor in.
use std::{env, fs, path::PathBuf, process::Command};

#[rustfmt::skip]
#[allow(clippy::all)]
#[path = "src/build_plan.rs"]
mod build_plan;

fn main() {
    compiler();
    println!("cargo:rerun-if-env-changed=AXIOM_WEB_DIR");
    let manifest = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let dir = env::var_os("AXIOM_WEB_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| manifest.join("../../out/web"));
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    let files = build_plan::editor_assets(0);
    for file in &files {
        println!("cargo:rerun-if-changed={}", dir.join(file).display());
    }
    let mut code = String::from("pub(crate) const ASSETS: &[(&str, &[u8])] = &[\n");
    if files.iter().all(|file| dir.join(file).is_file()) {
        for file in &files {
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
    for input in [
        "src/commands.axiom",
        "src/build.spec.axiom",
        "src/build_plan.rs",
    ] {
        println!("cargo:rerun-if-changed={input}");
    }
    println!("cargo:rerun-if-env-changed=AXIOMC");
    println!("cargo:rustc-check-cfg=cfg(axiom_driver)");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let os = env::var("CARGO_CFG_TARGET_OS").unwrap();
    let arch = env::var("CARGO_CFG_TARGET_ARCH").unwrap();
    let driver = build_plan::driver_plan(
        os,
        arch.clone(),
        env::var("CARGO_CFG_TARGET_POINTER_WIDTH").unwrap(),
        env::var("CARGO_CFG_TARGET_ENDIAN").unwrap(),
    );
    let tool = env::var_os("AXIOMC");
    let root = if tool.is_some() {
        "../../compiler"
    } else {
        "."
    };
    let steps = build_plan::build_steps(driver.clone(), root.to_owned());
    if let Some(tool) = tool {
        let tool = fs::canonicalize(tool).expect("AXIOMC must point to an Axiom compiler");
        println!("cargo:rerun-if-changed={}", tool.display());
        for step in steps {
            let result = Command::new(&tool)
                .args(step.arguments)
                .output()
                .expect("running AXIOMC");
            assert!(
                result.status.success(),
                "AXIOMC failed for {}: {}{}",
                step.output,
                String::from_utf8_lossy(&result.stderr),
                String::from_utf8_lossy(&result.stdout)
            );
            fs::write(out.join(step.output), result.stdout).unwrap();
        }
    } else {
        let mut bootstrap = Command::new("node");
        bootstrap.arg("../../scripts/build-cli.mjs").arg(&out);
        for step in steps {
            bootstrap
                .arg(step.output)
                .arg(step.arguments.len().to_string())
                .args(step.arguments);
        }
        let result = bootstrap
            .status()
            .expect("install Node.js or set AXIOMC to a trusted native compiler");
        assert!(result.success(), "Axiom CLI bootstrap failed");
    }
    assert!(
        fs::read(out.join("build_plan.rs")).unwrap() == include_bytes!("src/build_plan.rs"),
        "stale CLI build plan: regenerate src/build_plan.rs from src/build.spec.axiom"
    );
    fs::write(
        out.join("policy.rs"),
        "#[allow(clippy::all)] pub mod commands;\n",
    )
    .unwrap();
    if !driver.target.is_empty() {
        println!("cargo:rustc-cfg=axiom_driver");
        if driver.separate_object {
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
