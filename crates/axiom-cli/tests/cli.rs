use std::{
    fs,
    path::PathBuf,
    process::{Command, Output},
    sync::atomic::{AtomicUsize, Ordering},
};
static NEXT: AtomicUsize = AtomicUsize::new(0);
struct Workspace(PathBuf);
impl Workspace {
    fn new() -> Self {
        let p = std::env::temp_dir().join(format!(
            "axiom-cli-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&p).unwrap();
        Self(p)
    }
    fn write(&self, path: &str, text: impl AsRef<[u8]>) {
        let p = self.0.join(path);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(p, text).unwrap();
    }
    fn check_text(&self, path: &str) -> Output {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&self.0)
            .args(["check", path])
            .output()
            .unwrap()
    }
    fn check(&self, path: &str) -> Output {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&self.0)
            .args(["check", path, "--json"])
            .output()
            .unwrap()
    }
}
impl Drop for Workspace {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn report(output: &Output) -> serde_json::Value {
    serde_json::from_slice(&output.stdout).unwrap()
}
#[test]
fn short_and_long_model_names_import_each_other_without_sharing_a_namespace() {
    let w = Workspace::new();
    w.write("a.axiom", "Mode = {ready}\n");
    w.write(
        "b.axiom",
        "import {Mode} from './a.axiom'\nvalue B: Mode = ready\n",
    );
    w.write("c.ax", "import {B} from './b.axiom'\nvalue C = B\n");
    for path in ["b.axiom", "c.ax"] {
        let result = w.check(path);
        assert_eq!(
            result.status.code(),
            Some(0),
            "{}",
            String::from_utf8_lossy(&result.stdout)
        );
        let findings = report(&result);
        assert_eq!(findings["errors"], serde_json::json!([]));
        assert!(findings["findings"]
            .as_array()
            .unwrap()
            .iter()
            .all(|f| f["code"] != "missing-reference"));
    }
    w.write("isolated.axiom", "value X = B\n");
    let missing = report(&w.check("isolated.axiom"));
    assert!(missing["findings"]
        .as_array()
        .unwrap()
        .iter()
        .any(|f| f["code"] == "missing-reference"));
}
#[test]
fn axiom_verify_json_is_located_deterministic_and_supports_pseudo() {
    let w = Workspace::new();
    w.write("ok.axiom", "project Shop {}\n");
    let verify = |path: &str| {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&w.0)
            .args(["verify", path, "--json"])
            .output()
            .unwrap()
    };
    let ok = verify("ok.axiom");
    assert_eq!(ok.status.code(), Some(0));
    assert_eq!(ok.stdout, b"[]\n");
    w.write("open.axiom", "project Shop {\n  uses Missing\n}\n");
    let open = verify("open.axiom");
    assert_eq!(open.status.code(), Some(0));
    assert_eq!(open.stdout, verify("open.axiom").stdout);
    let findings: serde_json::Value = serde_json::from_slice(&open.stdout).unwrap();
    let missing = findings
        .as_array()
        .unwrap()
        .iter()
        .find(|f| f["code"] == "missing-reference")
        .unwrap();
    assert_eq!(missing["status"], "open");
    assert_eq!(missing["line"], 2);
    assert_eq!(missing["column"], 8);
    assert!(missing["file"].as_str().unwrap().ends_with("open.axiom"));
    w.write("draft.axiom", "@draft\nanything !!!\n");
    let draft = verify("draft.axiom");
    assert_eq!(draft.status.code(), Some(2));
    let findings: serde_json::Value = serde_json::from_slice(&draft.stdout).unwrap();
    assert_eq!(findings[0]["status"], "unverified");
    w.write("legacy.pseudo", "project Legacy {}\n");
    assert_eq!(w.check("legacy.pseudo").status.code(), Some(0));
    assert_eq!(report(&w.check("legacy.pseudo"))["version"], 1);
}
#[test]
fn verify_reports_unknown_syntax_instead_of_silent_success() {
    let w = Workspace::new();
    let verify = |path: &str| {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&w.0)
            .args(["verify", path, "--json"])
            .output()
            .unwrap()
    };
    for (file, text) in [
        ("unknown.axiom", "fancy expression about a system\n"),
        (
            "partial-import.axiom",
            "import {X} from \"./x.axiom\" trailing\n",
        ),
        (
            "partial-string.axiom",
            "project A {\n  name = \"unfinished\n",
        ),
        ("bad-todo.axiom", "todo \"open\" ignored_tail\n"),
        ("bad-doc.axiom", "project App {}\ndoc App ignored_tail\n"),
        // `future { hidden }` alone is a type with a type inside it since
        // 2026-12-07; three words before a block are still no form.
        (
            "nested.axiom",
            "project App {\n  future plan now { hidden }\n}\n",
        ),
        ("after-block.axiom", "project App {\n  Cat { } tail\n}\n"),
        ("valued-instance.axiom", "Cat\nCat tom = 1\n"),
        (
            "complex-reference.axiom",
            "project App {\n  uses Target[0]\n}\n",
        ),
        (
            "compound-value.axiom",
            "project App {\n  name = \"a\" + \"b\"\n}\n",
        ),
        (
            "expression.axiom",
            "project App {\n  value = mystery(123)\n}\n",
        ),
        ("function.axiom", "save(input) = unknown(input)\n"),
        ("empty-value.axiom", "project App {\n  value =\n}\n"),
        (
            "empty-typed-value.axiom",
            "project App {\n  value: Text =\n}\n",
        ),
    ] {
        w.write(file, text);
        let result = verify(file);
        assert_eq!(
            result.status.code(),
            Some(2),
            "{}",
            String::from_utf8_lossy(&result.stdout)
        );
        let findings: serde_json::Value = serde_json::from_slice(&result.stdout).unwrap();
        assert!(findings
            .as_array()
            .unwrap()
            .iter()
            .any(|f| f["status"] == "unverified"));
    }
    w.write("old.axiom", "fancy expression about a system\n");
    assert_eq!(
        report(&w.check("old.axiom"))["findings"],
        serde_json::json!([])
    );
}
#[test]
fn native_exit_codes_and_read_only() {
    let w = Workspace::new();
    let text = "Flag = {on, off}\nchoice: Flag = on\n";
    w.write("valid.axiom", text);
    let result = w.check("valid.axiom");
    assert_eq!(
        result.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&result.stdout)
    );
    assert_eq!(fs::read_to_string(w.0.join("valid.axiom")).unwrap(), text);
    w.write(
        "invalid.axiom",
        "Flag = {on, off}\nchoice: Flag = 7\nchoice: Flag = on\n",
    );
    assert_eq!(w.check("invalid.axiom").status.code(), Some(1));
    assert_eq!(w.check("missing.axiom").status.code(), Some(2));
    let usage = Command::new(env!("CARGO_BIN_EXE_axiom"))
        .arg("--json")
        .output()
        .unwrap();
    assert_eq!(usage.status.code(), Some(2));
    assert_eq!(report(&usage)["errors"][0]["code"], "usage");
}
#[test]
fn recursively_loads_imports_and_opaque_docs() {
    let w = Workspace::new();
    w.write(
        "a.axiom",
        "import {Flag} from './sub/b.axiom'\nimport Guide from './guide.mdx'\nf: Flag = on\n",
    );
    w.write("sub/b.axiom", "import {Flag} from '../c.ax'\n");
    w.write("c.ax", "Flag = {on, off}\n");
    w.write(
        "guide.mdx",
        "import arbitrary from 'network'; <Execute /> {{{",
    );
    let result = w.check("a.axiom");
    assert_eq!(result.status.code(), Some(0));
    assert_eq!(report(&result)["errors"], serde_json::json!([]));
    w.write("sub/b.axiom", [0xff]);
    let result = w.check("a.axiom");
    assert_eq!(result.status.code(), Some(2));
    assert_eq!(report(&result)["errors"][0]["code"], "encoding");
}
#[test]
fn missing_pieces_are_info_and_anchors_are_warning() {
    let w = Workspace::new();
    w.write(
        "a.axiom",
        "import {Thing} from './missing.axiom'\nx: Unknown\n",
    );
    w.write("code.rs", "// @axiom implements \"./a.axiom#Absent\"\n");
    let result = w.check(".");
    assert_eq!(result.status.code(), Some(0));
    let r = report(&result);
    assert!(r["findings"]
        .as_array()
        .unwrap()
        .iter()
        .any(|f| f["severity"] == "warning"));
    assert!(r["findings"]
        .as_array()
        .unwrap()
        .iter()
        .all(|f| f["severity"] != "error"));
}

#[test]
fn stored_syntax_applies_only_to_language_files() {
    let w = Workspace::new();
    w.write("main.ax", "import Intro from \"./doc.MD\"\nimport Other from \"./doc.mdx\"\nimport App from \"./app.JSX\"\n");
    w.write(
        "doc.MD",
        "# Guide\n  }}\n\n    Broken (\nimport X from \"./outside.ax\"\n",
    );
    w.write(
        "doc.mdx",
        "export const value = {\n  }\n  ~~~\n  <Component>\n  @draft\n          hello World\n",
    );
    w.write(
        "app.JSX",
        "import Box from \"./any.ax\"\n\n    {document.title}\n",
    );
    for stored in ["braces", "lines", "indent"] {
        w.write(
            "axiom.axiom",
            format!("Axiom {{\n    stored = {stored}\n}}\n"),
        );
        for command in ["check", "verify"] {
            let out = Command::new(env!("CARGO_BIN_EXE_axiom"))
                .current_dir(&w.0)
                .args([command, "main.ax", "--json"])
                .output()
                .unwrap();
            assert!(out.status.success(), "{stored} {command}: {out:?}");
            let json = report(&out);
            let findings = if command == "check" {
                assert_eq!(json["errors"], serde_json::json!([]));
                &json["findings"]
            } else {
                &json
            };
            // Only the settings value may still have an open reference.
            for item in findings.as_array().unwrap() {
                let file = item["uri"]
                    .as_str()
                    .or_else(|| item["file"].as_str())
                    .unwrap();
                assert!(file.ends_with("axiom.axiom"), "{stored} {command}: {item}");
            }
        }
    }
    // The imported file is actually opened, including in indent mode.
    w.write("doc.MD", [0xff]);
    let bad = w.check("main.ax");
    assert_eq!(bad.status.code(), Some(2));
    assert_eq!(report(&bad)["errors"][0]["code"], "encoding");
}

#[test]
fn strict_exit_keeps_each_diagnostic_status() {
    let w = Workspace::new();
    w.write("bad.ax", "}}\n");
    w.write("open.ax", "fancy expression about a system\n");
    assert_eq!(w.check(".").status.code(), Some(1));
    let verify = || {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&w.0)
            .args(["verify", ".", "--json"])
            .output()
            .unwrap()
    };
    for (file, code) in [
        ("fancy expression about a system\n", "unverified-syntax"),
        ("@draft\n", "draft-unverified"),
    ] {
        w.write("open.ax", file);
        let out = verify();
        assert_eq!(out.status.code(), Some(2), "{out:?}");
        let json = report(&out);
        let messages = json.as_array().unwrap();
        assert!(
            messages
                .iter()
                .any(|m| m["code"] == "unexpected-close" && m["status"] == "refuted"),
            "{json}"
        );
        assert!(
            messages
                .iter()
                .any(|m| m["code"] == code && m["status"] == "unverified"),
            "{json}"
        );
    }
}

#[test]
fn traversal_and_limits_are_errors() {
    let w = Workspace::new();
    w.write("a.axiom", "import {A} from '../outside.axiom'\n");
    let r = w.check("a.axiom");
    assert_eq!(r.status.code(), Some(2));
    assert_eq!(report(&r)["errors"][0]["code"], "outside-root");
    w.write("a.axiom", vec![b' '; 2 * 1024 * 1024 + 1]);
    let r = w.check("a.axiom");
    assert_eq!(r.status.code(), Some(2));
    assert_eq!(report(&r)["errors"][0]["code"], "limit");
}
#[test]
fn deterministic_unicode_positions_and_exclusions() {
    let w = Workspace::new();
    w.write("a.axiom", "@draft\n🦀 whatever\n");
    w.write("code.rs", "// 🦀\n// @axiom implements \"./a.axiom#A\"\n");
    w.write("node_modules/broken.axiom", [0xff]);
    let a = w.check(".");
    let b = w.check(".");
    assert_eq!(a.stdout, b.stdout);
    assert_eq!(a.status.code(), Some(0));
    let r = report(&a);
    let findings = r["findings"].as_array().unwrap();
    let warning = findings
        .iter()
        .find(|f| f["code"] == "unvalidated-implementation-target")
        .unwrap();
    assert_eq!(warning["start"], 28);
}
#[cfg(unix)]
#[test]
fn symlinks_and_special_imports_never_followed() {
    use std::os::unix::fs::symlink;
    let w = Workspace::new();
    w.write("real.axiom", "A = Text\n");
    symlink(w.0.join("real.axiom"), w.0.join("link.axiom")).unwrap();
    assert_eq!(w.check(".").status.code(), Some(2));
    assert_eq!(w.check("link.axiom").status.code(), Some(2));
    fs::remove_file(w.0.join("link.axiom")).unwrap();
    w.write("a.axiom", "import {A} from './dir.axiom'\n");
    fs::create_dir(w.0.join("dir.axiom")).unwrap();
    assert_eq!(w.check("a.axiom").status.code(), Some(2));
}

#[cfg(unix)]
#[test]
fn denied_import_and_directory_are_io_errors() {
    use std::os::unix::fs::PermissionsExt;
    if unsafe { libc::geteuid() } == 0 {
        return;
    }
    let w = Workspace::new();
    w.write("a.axiom", "import {A} from './denied.axiom'\n");
    w.write("denied.axiom", "A = Text\n");
    fs::set_permissions(w.0.join("denied.axiom"), fs::Permissions::from_mode(0o0)).unwrap();
    let result = w.check("a.axiom");
    fs::set_permissions(w.0.join("denied.axiom"), fs::Permissions::from_mode(0o600)).unwrap();
    assert_eq!(result.status.code(), Some(2));
    assert_eq!(report(&result)["errors"][0]["code"], "io");
    fs::create_dir(w.0.join("denied")).unwrap();
    fs::set_permissions(w.0.join("denied"), fs::Permissions::from_mode(0o0)).unwrap();
    let result = w.check(".");
    fs::set_permissions(w.0.join("denied"), fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(result.status.code(), Some(2));
}
#[cfg(unix)]
#[test]
fn invalid_unicode_argument_and_fifo_are_rejected() {
    use std::{
        ffi::{CString, OsString},
        os::unix::ffi::OsStringExt,
    };
    let w = Workspace::new();
    let result = Command::new(env!("CARGO_BIN_EXE_axiom"))
        .current_dir(&w.0)
        .args([
            OsString::from("check"),
            OsString::from_vec(vec![255]),
            OsString::from("--json"),
        ])
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(2));
    assert_eq!(report(&result)["errors"][0]["code"], "usage");
    let path = CString::new(w.0.join("fifo.axiom").as_os_str().as_encoded_bytes()).unwrap();
    assert_eq!(unsafe { libc::mkfifo(path.as_ptr(), 0o600) }, 0);
    let mut child = Command::new(env!("CARGO_BIN_EXE_axiom"))
        .current_dir(&w.0)
        .args(["check", "fifo.axiom", "--json"])
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
    loop {
        if let Some(status) = child.try_wait().unwrap() {
            assert_eq!(status.code(), Some(2));
            break;
        }
        if std::time::Instant::now() > deadline {
            child.kill().unwrap();
            panic!("checker blocked on FIFO");
        }
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
}
#[test]
fn directory_depth_and_entry_limits_fail_closed() {
    let w = Workspace::new();
    let mut dir = w.0.clone();
    for _ in 0..64 {
        dir = dir.join("d");
        fs::create_dir(&dir).unwrap();
    }
    assert!(w.check(".").status.success());
    fs::create_dir(dir.join("d")).unwrap();
    let result = w.check(".");
    assert_eq!(result.status.code(), Some(2));
    assert!(report(&result)["errors"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["code"] == "limit"));
    let w = Workspace::new();
    for i in 0..10_000 {
        w.write(&format!("{i}.txt"), "");
    }
    assert!(w.check(".").status.success());
    w.write("extra.txt", "");
    let result = w.check(".");
    assert_eq!(result.status.code(), Some(2));
    assert_eq!(report(&result)["errors"][0]["code"], "limit");
}
#[test]
fn total_read_budget_fails_closed() {
    let w = Workspace::new();
    // Opaque imports exercise read bounds without doing enormous syntax analysis.
    let mut source = String::new();
    let text = " ".repeat(2 * 1024 * 1024);
    for i in 0..33 {
        w.write(&format!("doc{i}.md"), &text);
        source.push_str(&format!("import Doc{i} from './doc{i}.md'\n"));
    }
    w.write("a.axiom", source);
    let result = w.check("a.axiom");
    assert_eq!(result.status.code(), Some(2));
    assert!(report(&result)["errors"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["code"] == "limit"));
}

#[test]
fn configuration_warnings_are_present_without_language_failure() {
    let w = Workspace::new();
    w.write("host.axiom", "config Host { name: Text = \"machine\" }\n");
    w.write("app.axiom", "import {Host} from './host.axiom'\nvalue A = B\nvalue B = A\nproject App { config repo { url = 123 }\nconfig deployments { config prod { host = Host; runtime = false } } }\nproject Other { repo = A }\n");
    w.write("draft.axiom", "@draft\nproject Draft { repo = 123 }\n");
    let output = w.check(".");
    assert_eq!(output.status.code(), Some(0));
    let report = report(&output);
    let findings = report["findings"].as_array().unwrap();
    assert!(findings.iter().any(|f| f["severity"] == "warning"));
    assert!(findings.iter().any(|f| f["code"] == "configuration-cycle"));
    assert!(!findings
        .iter()
        .any(|f| f["code"] == "unvalidated-configuration"));
    let unique: std::collections::BTreeSet<_> = findings.iter().map(|f| f.to_string()).collect();
    assert_eq!(
        unique.len(),
        findings.len(),
        "core findings must not be duplicated"
    );
}

#[cfg(unix)]
#[test]
fn symlink_parent_cancellation_is_rejected_for_targets_imports_and_anchors() {
    use std::os::unix::fs::symlink;
    let w = Workspace::new();
    fs::create_dir(w.0.join("directory")).unwrap();
    symlink(w.0.join("directory"), w.0.join("link")).unwrap();
    w.write("target.axiom", "A = Text\n");
    assert_eq!(w.check("link/../target.axiom").status.code(), Some(2));
    w.write("entry.axiom", "import {A} from './link/../target.axiom'\n");
    assert_eq!(w.check("entry.axiom").status.code(), Some(2));
    fs::remove_file(w.0.join("entry.axiom")).unwrap();
    w.write(
        "code.rs",
        "// @axiom implements \"./link/../target.axiom#A\"\n",
    );
    assert_eq!(w.check(".").status.code(), Some(2));
}

#[test]
fn parent_components_require_existing_directories() {
    let w = Workspace::new();
    fs::create_dir(w.0.join("directory")).unwrap();
    w.write("target.axiom", "A = Text\n");
    assert_eq!(w.check("directory/../target.axiom").status.code(), Some(0));
    assert_eq!(w.check("missing/../target.axiom").status.code(), Some(2));
    w.write(
        "entry.axiom",
        "import {A} from './directory/../target.axiom'\nuses A\n",
    );
    assert_eq!(
        report(&w.check("entry.axiom"))["findings"],
        serde_json::json!([])
    );
    // The existing lexical target must not be loaded through an absent component.
    w.write("target.axiom", [255]);
    w.write(
        "entry.axiom",
        "import {A} from './missing/../target.axiom'\n",
    );
    let output = w.check("entry.axiom");
    assert_eq!(output.status.code(), Some(2));
    let result = report(&output);
    let errors = result["errors"].as_array().unwrap();
    assert!(errors.iter().any(|error| error["code"] == "io"));
    assert!(
        !errors.iter().any(|error| error["code"] == "encoding"),
        "lexically normalized target must not be read"
    );
}

#[test]
fn readable_locations_use_decoded_paths_and_utf16_columns() {
    let w = Workspace::new();
    let text = "// heading\r\ndoc \"🦀 $Missing\"\r\n";
    w.write("file # ?.axiom", text);
    let output = w.check("file # ?.axiom");
    assert_eq!(output.status.code(), Some(0));
    let result = report(&output);
    let finding = result["findings"]
        .as_array()
        .unwrap()
        .iter()
        .find(|f| f["code"] == "missing-reference")
        .unwrap();
    let byte_start = text.find("Missing").unwrap();
    let start = text[..byte_start].encode_utf16().count();
    assert_eq!(finding["start"], start);
    assert_eq!(finding["end"], start + "Missing".len());
    let readable = w.check_text("file # ?.axiom");
    let stdout = String::from_utf8(readable.stdout).unwrap();
    assert!(stdout.contains("file # ?.axiom:2:10:"), "{stdout}");
    assert!(!stdout.contains("file://"), "{stdout}");
}

#[test]
fn direct_and_import_io_failures_exit_two_in_both_formats() {
    let w = Workspace::new();
    for (bytes, expected) in [
        (vec![255], "encoding"),
        (vec![b' '; 2 * 1024 * 1024 + 1], "limit"),
    ] {
        w.write("bad.axiom", bytes);
        w.write("entry.axiom", "import {A} from './bad.axiom'\n");
        for path in ["bad.axiom", "entry.axiom"] {
            let json = w.check(path);
            assert_eq!(json.status.code(), Some(2));
            assert!(report(&json)["errors"]
                .as_array()
                .unwrap()
                .iter()
                .any(|e| e["code"] == expected));
            let text = w.check_text(path);
            assert_eq!(text.status.code(), Some(2));
            assert!(!text.stderr.is_empty());
            assert!(!String::from_utf8_lossy(&text.stdout).contains("No language errors"));
        }
    }
}

#[cfg(unix)]
#[test]
fn direct_and_import_permissions_fail_in_both_formats() {
    use std::os::unix::fs::PermissionsExt;
    if unsafe { libc::geteuid() } == 0 {
        return;
    }
    let w = Workspace::new();
    w.write("denied.axiom", "A = Text\n");
    w.write("entry.axiom", "import {A} from './denied.axiom'\n");
    fs::set_permissions(w.0.join("denied.axiom"), fs::Permissions::from_mode(0o0)).unwrap();
    for path in ["denied.axiom", "entry.axiom"] {
        assert_eq!(w.check(path).status.code(), Some(2));
        assert_eq!(w.check_text(path).status.code(), Some(2));
    }
    fs::set_permissions(w.0.join("denied.axiom"), fs::Permissions::from_mode(0o600)).unwrap();
}

#[cfg(unix)]
#[test]
fn closed_output_pipes_exit_two_without_panicking() {
    use std::{os::fd::FromRawFd, process::Stdio};
    fn closed_pipe() -> Stdio {
        let mut descriptors = [0; 2];
        assert_eq!(unsafe { libc::pipe(descriptors.as_mut_ptr()) }, 0);
        unsafe {
            libc::close(descriptors[0]);
            Stdio::from_raw_fd(descriptors[1])
        }
    }
    let w = Workspace::new();
    w.write("valid.axiom", "");
    for json in [false, true] {
        let mut command = Command::new(env!("CARGO_BIN_EXE_axiom"));
        command
            .current_dir(&w.0)
            .args(["check", "valid.axiom"])
            .stdout(closed_pipe())
            .stderr(Stdio::piped());
        if json {
            command.arg("--json");
        }
        let result = command.output().unwrap();
        assert_eq!(result.status.code(), Some(2));
        assert!(!String::from_utf8_lossy(&result.stderr).contains("panicked"));
    }
    let result = Command::new(env!("CARGO_BIN_EXE_axiom"))
        .current_dir(&w.0)
        .args(["check", "missing.axiom"])
        .stderr(closed_pipe())
        .output()
        .unwrap();
    assert_eq!(result.status.code(), Some(2));
}

#[test]
fn reserved_filename_imports_and_anchors_share_file_identity() {
    let w = Workspace::new();
    let mut names = vec![
        "plus+name.axiom",
        "percent%name.axiom",
        "hash#name.axiom",
        "escaped%2Bname.axiom",
    ];
    if cfg!(unix) {
        names.push("question?name.axiom");
    }
    for name in names {
        w.write(name, "Allowed = {1}\n");
        w.write(
            "entry.axiom",
            format!("import {{Allowed}} from './{name}'\nx: Allowed = 2\n"),
        );
        let output = w.check("entry.axiom");
        assert_eq!(
            output.status.code(),
            Some(1),
            "{name}: {}",
            String::from_utf8_lossy(&output.stdout)
        );
        let findings = report(&output)["findings"].as_array().unwrap().clone();
        assert_eq!(findings.len(), 1, "{name}: {findings:?}");
        assert_eq!(findings[0]["code"], "invalid-value");
        w.write(
            "code.rs",
            format!("// @axiom implements \"./{name}#Allowed\"\n"),
        );
        let output = w.check(".");
        assert_eq!(output.status.code(), Some(1));
        assert!(
            !report(&output)["findings"]
                .as_array()
                .unwrap()
                .iter()
                .any(|f| f["code"].as_str().unwrap().contains("implementation")),
            "{name}: {}",
            String::from_utf8_lossy(&output.stdout)
        );
    }
}

fn axiom(dir: &std::path::Path, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_axiom"))
        .current_dir(dir)
        .args(args)
        .output()
        .unwrap()
}

#[test]
fn axiom_verify_reads_axiom_files_and_imports() {
    let w = Workspace::new();
    w.write(
        "model.axiom",
        "import {Api} from './api.axiom'\nproject App {\n    uses Api\n}\n",
    );
    w.write("api.axiom", "component Api {}\n");
    let out = axiom(&w.0, &["verify", ".", "--json"]);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    // `axiom verify --json` prints the array of diagnostics; empty means no finding.
    let r = report(&out);
    assert_eq!(r, serde_json::json!([]));
    let file = axiom(&w.0, &["verify", "model.axiom"]);
    assert_eq!(file.status.code(), Some(0));
    let broken = {
        w.write("broken.axiom", "project X }\n");
        axiom(&w.0, &["verify", "broken.axiom", "--json"])
    };
    // Fail-closed: the syntax error is refuted, and the unverified declaration
    // keeps the exit code at 2 rather than 1.
    assert_eq!(broken.status.code(), Some(2));
    assert!(report(&broken)
        .as_array()
        .unwrap()
        .iter()
        .any(|f| f["code"] == "unexpected-close" && f["status"] == "refuted"));
}

#[test]
fn axiom_verify_decides_sets_fields_and_contracts() {
    let w = Workspace::new();
    let sets = "Path\neffect Files\nExit = {0, 1, 2}\nKind = {a, b}\n";
    w.write(
        "ok.axiom",
        format!(
            "{sets}namespace Tools {{\n    component Cli {{\n        reads: Kind = a\n        \
             code: Exit | {{7}} = 7\n        run: Path -> Exit ! {{Files}}\n    }}\n}}\n"
        ),
    );
    let ok = axiom(&w.0, &["verify", "ok.axiom", "--json"]);
    assert_eq!(ok.status.code(), Some(0));
    assert_eq!(report(&ok), serde_json::json!([]));
    for (body, code, status, exit) in [
        ("x: Kind = c", "unverified-value", "unverified", 2),
        ("x: Path = \"a\"", "unverified-value", "unverified", 2),
        ("x: Number = other", "unverified-value", "unverified", 2),
        (
            "Broken = Exit | Missing",
            "unverified-value",
            "unverified",
            2,
        ),
        (
            "f: Kind -> Exit ! {Path}",
            "unverified-annotation",
            "unverified",
            2,
        ),
        ("x: Exit = 3", "invalid-value", "refuted", 1),
    ] {
        w.write("bad.axiom", format!("{sets}{body}\n"));
        let out = axiom(&w.0, &["verify", "bad.axiom", "--json"]);
        assert_eq!(out.status.code(), Some(exit), "{body}");
        assert!(
            report(&out)
                .as_array()
                .unwrap()
                .iter()
                .any(|f| f["code"] == code && f["status"] == status),
            "{body}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        // The ordinary check keeps its findings: nothing new is reported there.
        let check = String::from_utf8(w.check_text("bad.axiom").stdout).unwrap();
        assert!(!check.contains("unverified"), "{body}: {check}");
    }
}

#[test]
fn axiom_verify_follows_pointers_to_other_values() {
    let w = Workspace::new();
    let sets = "Space = {4, 8, 12}\nWide = {12, 20}\nColour = {paper, ink}\n";
    // A pointer is decided through the value it names, also through further
    // pointers and for a member name; `→` is the same arrow.
    w.write(
        "ok.axiom",
        format!(
            "{sets}project Page {{\n    config shape {{\n        gap: Space = 12\n        \
             pad: Space = -> shape.gap\n        deep: Space = → Page.shape.pad\n        \
             bg: Colour = paper\n        fg: Colour = -> shape.bg\n        \
             plain = -> shape.gap\n    }}\n}}\n"
        ),
    );
    let ok = axiom(&w.0, &["verify", "ok.axiom", "--json"]);
    assert_eq!(report(&ok), serde_json::json!([]));
    assert_eq!(ok.status.code(), Some(0));
    for (body, code, status, exit) in [
        // The value pointed to has to belong to the set of the pointer.
        (
            "wide: Wide = 20\nx: Space = -> wide",
            "invalid-value",
            "refuted",
            1,
        ),
        ("x: Space = -> x", "unverified-value", "unverified", 2),
        ("x: Space = -> gone", "unverified-value", "unverified", 2),
        // A set is not a value.
        ("x: Space = -> Wide", "unverified-value", "unverified", 2),
        // Without the arrow a path is not a verified value.
        (
            "gap: Space = 12\nx: Space = Shape.gap",
            "unverified-expression",
            "unverified",
            2,
        ),
    ] {
        w.write("bad.axiom", format!("{sets}{body}\n"));
        let out = axiom(&w.0, &["verify", "bad.axiom", "--json"]);
        assert!(
            report(&out)
                .as_array()
                .unwrap()
                .iter()
                .any(|f| f["code"] == code && f["status"] == status),
            "{body}: {}",
            String::from_utf8_lossy(&out.stdout)
        );
        assert_eq!(out.status.code(), Some(exit), "{body}");
    }
}

#[test]
fn ax_is_the_short_spelling_of_axiom() {
    let w = Workspace::new();
    w.write("sets.ax", "Space = {4, 8}\n");
    w.write(
        "page.ax",
        "import { Space } from \"./sets.ax\"\n\nproject Page {\n    config shape {\n        gap: Space = 8\n    }\n}\n",
    );
    for args in [
        vec!["verify", "page.ax"],
        vec!["verify", "."],
        vec!["check", "."],
        vec!["fmt", ".", "--check"],
    ] {
        let out = axiom(&w.0, &args);
        assert_eq!(
            out.status.code(),
            Some(0),
            "{args:?}: {}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }
    // The import is followed: a value outside the imported set is refused.
    w.write(
        "page.ax",
        "import { Space } from \"./sets.ax\"\n\nproject Page {\n    config shape {\n        gap: Space = 5\n    }\n}\n",
    );
    let out = axiom(&w.0, &["verify", "page.ax"]);
    assert_eq!(out.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&out.stdout).contains("invalid-value"));
}

#[test]
fn the_project_description_verifies() {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    for file in [
        "README.axiom",
        "work.axiom",
        "roadmap.axiom",
        "web/editor.axiom",
    ] {
        // The project describes and plans itself in README.axiom, work.axiom and
        // roadmap.axiom only in the private fork; the public tree has README.md.
        if file != "web/editor.axiom" && !root.join(file).exists() {
            continue;
        }
        let out = axiom(&root, &["verify", file, "--json"]);
        let findings = report(&out);
        assert_eq!(out.status.code(), Some(0), "{file}: {findings}");
        assert!(
            findings
                .as_array()
                .unwrap()
                .iter()
                .all(|f| f["status"] == "open"),
            "{file}: {findings}"
        );
    }
}

#[test]
fn axiom_fmt_formats_checks_and_skips_drafts() {
    let w = Workspace::new();
    let messy = "project App {\ncomponent Web {  \n  uses Api\n}\n\n\n}\n";
    w.write("app.axiom", messy);
    w.write("draft.axiom", "@draft\n   whatever {\n");
    let check = axiom(&w.0, &["fmt", ".", "--check"]);
    assert_eq!(check.status.code(), Some(1));
    assert_eq!(fs::read_to_string(w.0.join("app.axiom")).unwrap(), messy);
    let fmt = axiom(&w.0, &["fmt", "."]);
    assert_eq!(
        fmt.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&fmt.stderr)
    );
    assert_eq!(
        fs::read_to_string(w.0.join("app.axiom")).unwrap(),
        "project App {\n    component Web {\n        uses Api\n    }\n}\n"
    );
    assert_eq!(
        fs::read_to_string(w.0.join("draft.axiom")).unwrap(),
        "@draft\n   whatever {\n"
    );
    assert_eq!(axiom(&w.0, &["fmt", ".", "--check"]).status.code(), Some(0));
    assert_eq!(axiom(&w.0, &["fmt"]).status.code(), Some(2));
}

#[test]
fn axiom_deltas_prints_targets_their_steps_and_their_split() {
    let w = Workspace::new();
    let plan = "Built = {missing, built}\nEditor {\n    serve: Built, colours: {model, core}, find: Built\n}\nnow Editor {\n    serve = built, colours = model, find = missing\n}\ntarget Editor Shipped {\n    serve = built, colours = core, find = built\n    Editor Answers {\n        colours = core\n    }\n    Editor Extra {\n        uses Answers\n    }\n}\n";
    w.write("plan.axiom", plan);
    let out = axiom(&w.0, &["deltas", "plan.axiom"]);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(
        String::from_utf8_lossy(&out.stdout),
        "next   Shipped (Editor)\n         serve = built (reached)\n         colours: model -> core\n         find: missing -> built\n         gap: no part gives find = built\n  next   Answers\n           colours: model -> core\n  later  Extra, after Answers\n"
    );
    let json = axiom(&w.0, &["deltas", "plan.axiom", "--json"]);
    let read: serde_json::Value = serde_json::from_slice(&json.stdout).unwrap();
    assert_eq!(read["targets"][0]["parts"][1]["state"], "later");
    assert_eq!(read["targets"][0]["gaps"][0]["field"], "find");
    // The gap is a note of the check as well, and no error.
    let check = axiom(&w.0, &["check", "plan.axiom", "--json"]);
    assert_eq!(check.status.code(), Some(0));
    let report: serde_json::Value = serde_json::from_slice(&check.stdout).unwrap();
    assert_eq!(report["findings"][0]["code"], "target-gap");
    assert_eq!(report["findings"][0]["severity"], "information");
    // Nothing is written, a file without a target says so, and a wrong call is 2.
    assert_eq!(fs::read_to_string(w.0.join("plan.axiom")).unwrap(), plan);
    w.write("none.axiom", "project App {}\n");
    assert_eq!(
        String::from_utf8_lossy(&axiom(&w.0, &["deltas", "none.axiom"]).stdout),
        "No target in none.axiom.\n"
    );
    assert_eq!(axiom(&w.0, &["deltas"]).status.code(), Some(2));
    assert_eq!(
        axiom(&w.0, &["deltas", "missing.axiom"]).status.code(),
        Some(2)
    );
}

#[test]
fn axiom_render_writes_a_structure_out_through_a_destination() {
    let w = Workspace::new();
    w.write(
        "ui/words.axiom",
        "Space = {none, md}\nColumn {\n    gap: Space = none\n}\nLabel\nBadge\nDestination\nWords\n",
    );
    w.write(
        "ui/view.axiom",
        "import { Column, Label, Badge } from \"./words.axiom\"\nColumn Main {\n    gap = md\n    Label \"a < b\"\n    Badge New\n}\n",
    );
    let html = "import { Destination, Words } from \"../ui/words.axiom\"\nDestination Html {\n    Column = \"\"\"\n    <div style=\"gap: $gap\">\n      $children\n    </div>\n    \"\"\"\n    Label = '<span>$name</span>'\n    Words Space {\n        md = \"16px\"\n    }\n    Words escape {\n        \"<\" = \"&lt;\"\n    }\n}\nDestination Swift {\n    Column = \"\"\"\n    VStack(spacing: $gap) {\n        $children\n    }\n    \"\"\"\n    Label = 'Text(\"$name\")'\n    Badge = 'Text(\"$name\").font(.caption)'\n}\n";
    w.write("to/all.axiom", html);
    // The same structure through two destinations. A type without a text is
    // named, the rest is written, and the exit says that something is left out.
    let out = axiom(
        &w.0,
        &["render", "ui/view.axiom", "--to", "to/all.axiom", "Html"],
    );
    assert_eq!(
        String::from_utf8_lossy(&out.stdout),
        "<div style=\"gap: 16px\">\n  <span>a &lt; b</span>\n</div>\n"
    );
    assert_eq!(out.status.code(), Some(1));
    let said = String::from_utf8_lossy(&out.stderr).into_owned();
    assert!(
        said.contains("view.axiom:5:11: [render-missing] Html has no text for Badge."),
        "{said}"
    );
    let out = axiom(
        &w.0,
        &[
            "render",
            "ui/view.axiom",
            "Main",
            "--to",
            "to/all.axiom",
            "Swift",
        ],
    );
    assert_eq!(
        String::from_utf8_lossy(&out.stdout),
        "VStack(spacing: md) {\n    Text(\"a < b\")\n    Text(\"New\").font(.caption)\n}\n"
    );
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    // A destination that is not named when the file has two, one that does not
    // exist, and a call that is not one.
    let unnamed = axiom(&w.0, &["render", "ui/view.axiom", "--to", "to/all.axiom"]);
    assert_eq!(unnamed.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&unnamed.stderr).contains("Html, Swift"));
    assert!(unnamed.stdout.is_empty());
    assert_eq!(
        axiom(
            &w.0,
            &["render", "ui/view.axiom", "--to", "to/all.axiom", "Pdf"]
        )
        .status
        .code(),
        Some(1)
    );
    // A single imported instance has a default architecture preview.
    for name in [None, Some("Main")] {
        let mut args = vec!["render", "ui/view.axiom"];
        args.extend(name);
        let shown = axiom(&w.0, &args);
        assert_eq!(shown.status.code(), Some(0));
        assert_eq!(
            String::from_utf8_lossy(&shown.stdout),
            "AX1 architecture\nColumn \"Main\" {\n    gap = md\n    Label \"a < b\"\n    Badge \"New\"\n}\n"
        );
    }
    let missing = axiom(&w.0, &["render", "ui/view.axiom", "Absent"]);
    assert_eq!(missing.status.code(), Some(1));
    assert!(missing.stdout.is_empty());
    for wrong in [
        &["render", "--to", "to/all.axiom"][..],
        &["render", "ui/view.axiom", "--to", "axiom:nothing"],
        &["render", "ui/view.axiom", "--to", "to/missing.axiom"],
        &[
            "render",
            "ui/view.axiom",
            "--to",
            "to/all.axiom",
            "Html",
            "--json",
        ],
    ] {
        assert_eq!(axiom(&w.0, wrong).status.code(), Some(2), "{wrong:?}");
    }
    assert_eq!(fs::read_to_string(w.0.join("to/all.axiom")).unwrap(), html);
}

#[test]
fn axiom_render_writes_components_of_the_library_by_their_show_lines() {
    let w = Workspace::new();
    w.write(
        "board.axiom",
        "import { Column, Title, Button, Chip } from \"axiom:ui\"\nimport { Icons } from \"axiom:icons\"\nColumn Board {\n    Title \"Machines\"\n    Button \"Check all\" {\n        icon = Icons.plus\n        tone = accent\n    }\n    Chip reachable {\n        tone = good\n    }\n}\n",
    );
    // The library comes with the core: the file checks without it on disk.
    let check = axiom(&w.0, &["check", "board.axiom"]);
    assert_eq!(
        check.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&check.stdout)
    );
    // Without `--to` the library's `show` lines choose its Html, with its frame.
    let page = axiom(&w.0, &["render", "board.axiom"]);
    assert_eq!(
        page.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&page.stderr)
    );
    let html = String::from_utf8_lossy(&page.stdout).into_owned();
    assert!(html.starts_with("<!doctype html>"), "{html}");
    assert!(html.contains("<title>Board</title>"), "{html}");
    let (before, label) = html
        .split_once("</svg>")
        .expect("SVG before the button label");
    assert!(before.contains("mask:url(data:image/svg+xml,"), "{html}");
    assert!(
        label.trim_start().starts_with("Check all</button>"),
        "{html}"
    );
    assert!(html.contains("ax-chip ax-soft ax-tone-good"), "{html}");
    // Another destination of the library, by its name.
    let swift = axiom(&w.0, &["render", "board.axiom", "--to", "axiom:swiftui"]);
    assert_eq!(
        swift.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&swift.stderr)
    );
    let swift = String::from_utf8_lossy(&swift.stdout).into_owned();
    assert!(swift.starts_with("import SwiftUI"), "{swift}");
    assert!(swift.contains("Button(action: {  })"), "{swift}");
    assert!(swift.contains("AxiomIcon(encoded:"), "{swift}");
    assert!(swift.contains(r#"Text("Check all")"#), "{swift}");
    assert!(swift.contains(".foregroundStyle(Color.green)"), "{swift}");
}

#[test]
fn axiom_render_writes_pages_a_process_and_live_toggles_for_swiftui() {
    let w = Workspace::new();
    w.write(
        "steps.axiom",
        "import { Checkbox, Label, Pages, Page, Process, Flag } from \"axiom:ui\"\nstep: Text = \"choose\"\nskill: Flag = on\nsaid: Text = \"\"\nstatus: Text = \"waiting\"\nPages Steps {\n    selected = step\n    Page choose {\n        Checkbox \"Agent skill\" { checked = skill }\n    }\n    Page work {\n        Process Setup {\n            command = \"axiom\"\n            arguments = \"setup --skill $skill\"\n            said = said\n            status = status\n        }\n        Label \"$said\"\n    }\n}\n",
    );
    let out = axiom(&w.0, &["render", "steps.axiom", "--to", "axiom:swiftui"]);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let swift = String::from_utf8_lossy(&out.stdout).into_owned();
    // A Page is drawn while the value its Pages name says its name.
    assert!(
        swift.contains("if (shown(app.step) == \"choose\" ? true : false) {"),
        "{swift}"
    );
    assert!(
        swift.contains("if (shown(app.step) == \"work\" ? true : false) {"),
        "{swift}"
    );
    // A click on a Checkbox turns the value it shows.
    assert!(
        swift.contains("set: { _ in app.skill = (app.skill == \"on\" ? \"off\" : \"on\") }"),
        "{swift}"
    );
    // A Process writes into the values its fields name.
    assert!(
        swift.contains("AxProcess(command: \"axiom\", arguments: \"setup --skill \\(shown(app.skill))\", said: $app.said, status: $app.status)"),
        "{swift}"
    );
    assert!(swift.contains("struct AxProcess: View"), "{swift}");
}

#[test]
fn axiom_render_writes_the_steps_of_a_wizard_beside_its_pages() {
    // Steps mark the Step named as the value of the file; in SwiftUI the
    // column of glass knows which come before it, on a page `:has` does.
    let w = Workspace::new();
    w.write(
        "wizard.axiom",
        "import { Row, Steps, Step, Pages, Page, Label, Button } from \"axiom:ui\"\nstep: Text = \"One\"\nRow Wizard {\n    Steps Progress {\n        selected = step\n        title = \"setup\"\n        Step One\n        Step \"Two more\"\n    }\n    Pages Body {\n        selected = step\n        Page One {\n            Button Continue {\n                press {\n                    step = \"Two more\"\n                }\n            }\n        }\n        Page \"Two more\" {\n            Label \"Done\"\n        }\n    }\n}\n",
    );
    let check = axiom(&w.0, &["check", "wizard.axiom"]);
    assert_eq!(
        check.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&check.stdout)
    );
    let out = axiom(&w.0, &["render", "wizard.axiom", "--to", "axiom:swiftui"]);
    let swift = String::from_utf8_lossy(&out.stdout).into_owned();
    assert!(swift.contains("AxSteps(title: \"setup\") {"), "{swift}");
    assert!(
        swift.contains("AxStep(name: \"Two more\", selected: (shown(app.step) == \"Two more\" ? true : false))"),
        "{swift}"
    );
    assert!(
        swift.contains("struct AxSteps<Content: View>: View"),
        "{swift}"
    );
    // Turning the page is animated, and a page slides in.
    assert!(
        swift.contains(".animation(.smooth(duration: 0.32), value: app.step)"),
        "{swift}"
    );
    assert!(swift.contains(".transition(.asymmetric("), "{swift}");
    let page = axiom(&w.0, &["render", "wizard.axiom"]);
    let html = String::from_utf8_lossy(&page.stdout).into_owned();
    assert!(html.contains("class=\"ax-steps\""), "{html}");
    assert!(html.contains("aria-current=\"step\""), "{html}");
}

#[test]
fn axiom_render_writes_a_window_of_one_size_and_its_type_for_swiftui() {
    let w = Workspace::new();
    w.write(
        "look.axiom",
        "import { Window, Title, Label, Button, Switch, Flag } from \"axiom:ui\"\non: Flag = on\nshown: Flag = on\nWindow Look {\n    scheme = dark\n    fill = \"#0b0c0f\"\n    width = 700\n    height = 500\n    open = shown\n    Title \"Install Axiom.\" { size = xl }\n    Label \"~/.local/bin\" {\n        family = mono\n        size = sm\n    }\n    Switch \"Agent skill\" {\n        checked = on\n        label = off\n    }\n    Button Install {\n        size = lg\n        press {\n            shown = off\n        }\n    }\n}\n",
    );
    let check = axiom(&w.0, &["check", "look.axiom"]);
    assert_eq!(
        check.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&check.stdout)
    );
    let out = axiom(&w.0, &["render", "look.axiom", "--to", "axiom:swiftui"]);
    assert_eq!(
        out.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let swift = String::from_utf8_lossy(&out.stdout).into_owned();
    assert!(
        swift.contains("AxWindow(scheme: .dark, fill: \"#0b0c0f\", width: 700, height: 500, open: (shown(app.shown) == \"off\" ? false : true)) {"),
        "{swift}"
    );
    // A Window closes when `open` turns off, and the app ends with its
    // last window.
    assert!(
        swift.contains(r#"Button(action: { app.shown = "off" })"#),
        "{swift}"
    );
    assert!(swift.contains(r#"Text("Install")"#), "{swift}");
    assert!(swift.contains("NSApp.terminate(nil)"), "{swift}");
    assert!(swift.contains(".tracking(-1.4)"), "{swift}");
    assert!(
        swift.contains(".font(.system(size: 11, weight: .regular, design: .monospaced))"),
        "{swift}"
    );
    assert!(swift.contains(".labelsHidden()"), "{swift}");
    assert!(
        swift.contains(".axButton(variant: .solid, tone: Color.primary, size: 15)"),
        "{swift}"
    );
    // The same structure as a page: the window is its ground.
    let page = axiom(&w.0, &["render", "look.axiom"]);
    let html = String::from_utf8_lossy(&page.stdout).into_owned();
    assert!(html.contains("ax-window ax-scheme-dark"), "{html}");
    assert!(html.contains("aria-hidden=\"false\""), "{html}");
    assert!(html.contains("ax-family-mono"), "{html}");
    assert!(html.contains("ax-named-off"), "{html}");
}

#[test]
fn axiom_view_translates_between_surfaces_without_writing() {
    let w = Workspace::new();
    let messy = "// top\nproject App {\ncomponent Web {\n  uses Api\n}\n\n\n}\n";
    w.write("app.axiom", messy);
    let lines = axiom(&w.0, &["view", "app.axiom", "--as", "lines"]);
    assert_eq!(
        lines.status.code(),
        Some(0),
        "{}",
        String::from_utf8_lossy(&lines.stderr)
    );
    let stream = String::from_utf8(lines.stdout).unwrap();
    assert_eq!(
        stream,
        "// top\nproject App\n\nat App\ncomponent Web\n\nat App.Web\nuses Api\n"
    );
    assert_eq!(fs::read_to_string(w.0.join("app.axiom")).unwrap(), messy);
    w.write("app.lines", &stream);
    let back = axiom(&w.0, &["view", "app.lines", "--from", "lines"]);
    let fmt = axiom(&w.0, &["fmt", "app.axiom"]);
    assert_eq!(fmt.status.code(), Some(0));
    assert_eq!(back.stdout, fs::read(w.0.join("app.axiom")).unwrap());
    w.write("bad.lines", "a\nat b\n");
    let bad = axiom(&w.0, &["view", "bad.lines", "--from", "lines"]);
    assert_eq!(bad.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&bad.stderr).contains("bad.lines:2:1: error [cursor-target]"));
    assert_eq!(
        axiom(&w.0, &["view", "app.axiom", "--as", "unknown"])
            .status
            .code(),
        Some(2)
    );
    assert_eq!(
        axiom(&w.0, &["view", "missing.axiom"]).status.code(),
        Some(2)
    );
    // The old name prints the same and says the new one on standard error.
    let old = axiom(&w.0, &["show", "app.lines", "--from", "lines"]);
    assert_eq!(old.status.code(), Some(0));
    assert_eq!(old.stdout, fs::read(w.0.join("app.axiom")).unwrap());
    assert!(String::from_utf8_lossy(&old.stderr).contains("`axiom show` is now `axiom view`"));
}

/// Starts `axiom serve` on a free port and returns the process and its address.
#[cfg(unix)]
fn serve(dir: &std::path::Path, extra: &[&str]) -> (std::process::Child, String) {
    use std::io::BufRead;
    let mut child = Command::new(env!("CARGO_BIN_EXE_axiom"))
        .arg("serve")
        .arg(dir)
        .args(["--port", "0"])
        .args(extra)
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .spawn()
        .unwrap();
    let mut line = String::new();
    // Keep the pipe open for the second startup line on builds without the editor.
    std::io::BufReader::new(child.stdout.as_mut().unwrap())
        .read_line(&mut line)
        .unwrap();
    let address = line
        .split("http://")
        .nth(1)
        .and_then(|rest| rest.split('/').next())
        .unwrap_or_else(|| panic!("no address in {line:?}"))
        .to_string();
    (child, address)
}

/// One HTTP request; returns the status and the body.
#[cfg(unix)]
fn http(address: &str, method: &str, target: &str, headers: &[&str], body: &str) -> (u16, String) {
    use std::io::{Read, Write};
    let mut stream = std::net::TcpStream::connect(address).unwrap();
    let mut request = format!(
        "{method} {target} HTTP/1.1\r\nhost: {address}\r\ncontent-length: {}\r\n",
        body.len()
    );
    for header in headers {
        request.push_str(header);
        request.push_str("\r\n");
    }
    request.push_str("\r\n");
    request.push_str(body);
    stream.write_all(request.as_bytes()).unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).unwrap();
    let status = response[9..12].parse().unwrap();
    let body = response
        .split_once("\r\n\r\n")
        .map(|(_, b)| b.to_string())
        .unwrap_or_default();
    (status, body)
}

#[cfg(unix)]
#[test]
fn axiom_serve_lists_reads_and_writes_only_valid_text_below_its_folder() {
    let w = Workspace::new();
    w.write("app.axiom", "project App {\n    uses Api\n}\n");
    w.write("sub/notes.ax", "doc \"x\"\n");
    w.write("outside.bin", "not listed\n");
    w.write("src/main.rs", "fn main() {}\n");
    w.write("build/gen.cpp", "int x;\n");
    std::os::unix::fs::symlink(w.0.join("app.axiom"), w.0.join("sub/link.axiom")).unwrap();
    let (mut child, address) = serve(&w.0, &[]);
    let result = std::panic::catch_unwind(|| {
        let (status, body) = http(&address, "GET", "/api/files", &[], "");
        assert_eq!(status, 200);
        let files: serde_json::Value = serde_json::from_str(&body).unwrap();
        assert_eq!(
            files["files"],
            serde_json::json!(["app.axiom", "sub/notes.ax"])
        );
        // A file of code is listed apart, read, and written as it is written.
        assert_eq!(files["code"], serde_json::json!(["src/main.rs"]));
        let (status, body) = http(&address, "GET", "/api/file?path=src/main.rs", &[], "");
        assert_eq!(status, 200);
        let code: serde_json::Value = serde_json::from_str(&body).unwrap();
        assert_eq!(code["text"], "fn main() {}\n");
        let body = serde_json::json!({ "text": "fn main() {\n  println!(\"{\");\n}", "version": code["version"] })
            .to_string();
        let editor = ["x-axiom-editor: 1"];
        let (status, _) = http(
            &address,
            "PUT",
            "/api/file?path=src/main.rs",
            &editor,
            &body,
        );
        assert_eq!(status, 200);
        assert_eq!(
            fs::read_to_string(w.0.join("src/main.rs")).unwrap(),
            "fn main() {\n  println!(\"{\");\n}"
        );
        let (status, body) = http(&address, "GET", "/api/file?path=app.axiom", &[], "");
        assert_eq!(status, 200);
        let file: serde_json::Value = serde_json::from_str(&body).unwrap();
        let version = file["version"].as_str().unwrap().to_string();
        for (target, expected) in [
            ("/api/file?path=sub/link.axiom", 403),
            ("/api/file?path=../x.axiom", 400),
            ("/api/file?path=outside.bin", 400),
            ("/api/file?path=missing.axiom", 404),
        ] {
            assert_eq!(
                http(&address, "GET", target, &[], "").0,
                expected,
                "{target}"
            );
        }
        let write = |text: &str, version: &str, headers: &[&str]| {
            let body = serde_json::json!({ "text": text, "version": version }).to_string();
            http(&address, "PUT", "/api/file?path=app.axiom", headers, &body)
        };
        let editor = ["x-axiom-editor: 1"];
        // A text that does not read is never written.
        assert_eq!(write("project App {\n", &version, &editor).0, 422);
        // A write needs the editor header and the version it was based on.
        assert_eq!(write("project App {}\n", &version, &[]).0, 403);
        assert_eq!(write("project App {}\n", "stale", &editor).0, 409);
        assert_eq!(
            write(
                "project App {}\n",
                &version,
                &["x-axiom-editor: 1", "origin: http://evil.example"]
            )
            .0,
            403
        );
        let original = fs::read_to_string(w.0.join("app.axiom")).unwrap();
        assert_eq!(original, "project App {\n    uses Api\n}\n");
        // A valid text is written in its stored form.
        let (status, _) = write("project App {\nuses Api\nuses Web\n}", &version, &editor);
        assert_eq!(status, 200);
        assert_eq!(
            fs::read_to_string(w.0.join("app.axiom")).unwrap(),
            "project App {\n    uses Api\n    uses Web\n}\n"
        );
        // Unknown host names are refused, so a renamed page cannot reach the server.
        let mut stream = std::net::TcpStream::connect(&address).unwrap();
        use std::io::{Read, Write};
        stream
            .write_all(b"GET /api/files HTTP/1.1\r\nhost: evil.example\r\n\r\n")
            .unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        assert!(response.starts_with("HTTP/1.1 403"), "{response}");
        assert_eq!(http(&address, "GET", "/healthz", &[], "").0, 200);
    });
    child.kill().unwrap();
    child.wait().unwrap();
    result.unwrap();
}
const FOLDER_SETTINGS: &str = r#"Surface = {braces, lines}
Language = {en, de}
Case = {PascalCase, camelCase, snake_case, UPPER_CASE}

Axiom {
    surface: Surface = lines
    language: Language = de
    files: Text = "^[a-z][a-z0-9-]*\\.(axiom|ax)$"
    names {
        set: Case = PascalCase
        function: Case = camelCase
    }
}
"#;
/// What `check` found in a file beyond what is only noted: the code and the severity of each finding.
fn found(report: &serde_json::Value, file: &str) -> Vec<String> {
    report["findings"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|f| {
            f["uri"].as_str().is_some_and(|p| p.ends_with(file)) && f["severity"] != "information"
        })
        .map(|f| {
            format!(
                "{} {}",
                f["code"].as_str().unwrap(),
                f["severity"].as_str().unwrap()
            )
        })
        .collect()
}
#[test]
fn a_folder_is_held_to_its_settings() {
    let w = Workspace::new();
    w.write("axiom.axiom", FOLDER_SETTINGS);
    w.write(
        "shop.axiom",
        "// Der Laden nimmt eine Bestellung an und gibt sie der Küche.\nOrder\nsave: Order -> {saved, invalid}\n",
    );
    w.write(
        "OrderDesk.axiom",
        "// The desk takes an order and gives it to the kitchen.\norder\nSave: order -> {saved, invalid}\n",
    );
    let result = w.check(".");
    let said = report(&result);
    assert_eq!(result.status.code(), Some(1), "{said}");
    assert_eq!(found(&said, "axiom.axiom"), Vec::<String>::new());
    assert_eq!(found(&said, "shop.axiom"), Vec::<String>::new());
    assert_eq!(
        found(&said, "OrderDesk.axiom"),
        [
            "file-name error",
            "language warning",
            "name-case error",
            "name-case error",
        ]
    );
    // One file is held to the settings of the folder it is checked from.
    let one = w.check("OrderDesk.axiom");
    assert_eq!(one.status.code(), Some(1));
    assert_eq!(found(&report(&one), "OrderDesk.axiom").len(), 4);
    assert_eq!(w.check("shop.axiom").status.code(), Some(0));
    // A setting that is not one is said where it stands; the rest still holds.
    w.write(
        "axiom.axiom",
        "Axiom {\n    surface = tabs\n    colour = red\n    files = \"^[a-z]+\\\\.axiom$\"\n}\n",
    );
    let said = report(&w.check("."));
    assert_eq!(
        found(&said, "axiom.axiom"),
        ["settings-value error", "settings-unknown warning"]
    );
    assert_eq!(found(&said, "OrderDesk.axiom"), ["file-name error"]);
    // Without settings nothing of this is asked.
    fs::remove_file(w.0.join("axiom.axiom")).unwrap();
    let free = w.check(".");
    assert_eq!(free.status.code(), Some(0), "{}", report(&free));
}
#[test]
fn view_prints_in_the_form_the_folder_gives_its_files() {
    let w = Workspace::new();
    w.write("shop.axiom", "module Shop {\n    Order\n}\n");
    let show = |args: &[&str]| {
        let output = Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&w.0)
            .arg("view")
            .args(args)
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(0));
        String::from_utf8(output.stdout).unwrap()
    };
    let braces = show(&["shop.axiom"]);
    let lines = show(&["shop.axiom", "--as", "lines"]);
    assert_ne!(braces, lines);
    w.write("axiom.axiom", FOLDER_SETTINGS);
    assert_eq!(show(&["shop.axiom"]), lines);
    assert_eq!(show(&["shop.axiom", "--as", "braces"]), braces);
}

#[cfg(unix)]
#[test]
fn stored_indent_is_opt_in_and_spelling_points_to_original_words() {
    let w = Workspace::new();
    let input = "Shop {\n    // 🧪 Palette texxt\n    total: Natural = 1\n}\n";
    let actual = "Shop:\n    // 🧪 Palette texxt\n    total: Natural = 1\n";
    let config = "Axiom {\n    stored = indent\n    spelling = on\n    words = {Shop}\n}\n";
    w.write("shop.axiom", input);
    w.write("axiom.axiom", config);
    w.write("axiom.en.words", "palette\ntotal\n");
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_axiom"))
            .current_dir(&w.0)
            .args(args)
            .output()
            .unwrap()
    };
    let dry_run = run(&["fmt", ".", "--from", "braces", "--check"]);
    assert_eq!(dry_run.status.code(), Some(1), "{dry_run:?}");
    assert_eq!(fs::read_to_string(w.0.join("shop.axiom")).unwrap(), input);
    let migration = run(&["fmt", ".", "--from", "braces"]);
    assert!(migration.status.success(), "{migration:?}");
    assert_eq!(fs::read_to_string(w.0.join("shop.axiom")).unwrap(), actual);
    assert_eq!(fs::read_to_string(w.0.join("axiom.axiom")).unwrap(), config);
    let check = w.check(".");
    assert!(check.status.success(), "{check:?}");
    let findings = report(&check);
    let spelling: Vec<_> = findings["findings"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|f| f["code"] == "spelling")
        .collect();
    assert_eq!(spelling.len(), 1, "{findings}");
    let start = actual.split_once("texxt").unwrap().0.encode_utf16().count();
    assert_eq!(spelling[0]["start"].as_u64(), Some(start as u64));
    assert_eq!(spelling[0]["end"].as_u64(), Some((start + 5) as u64));
    let back = run(&["view", "shop.axiom", "--as", "braces"]);
    assert!(back.status.success(), "{back:?}");
    assert_eq!(back.stdout, input.as_bytes());
    assert!(run(&["fmt", ".", "--check"]).status.success());
    w.write("axiom.axiom", "Axiom {\n    stored = lines\n}\n");
    let next = run(&["fmt", ".", "--from", "indent"]);
    assert!(next.status.success(), "{next:?}");
    assert!(fs::read_to_string(w.0.join("shop.axiom"))
        .unwrap()
        .contains("at Shop\n"));
    assert!(w.check(".").status.success());
    let back = run(&["view", "shop.axiom", "--as", "braces"]);
    assert_eq!(back.stdout, input.as_bytes(), "{back:?}");
}
#[test]
fn loads_each_grouped_child_for_single_file_verification() {
    let w = Workspace::new();
    w.write(
        "app.axiom",
        r#"from "./ui/" import {
    "button.axiom": { Button },
    "icons.axiom": { Icon as Glyph },
}
button: Button = primary
glyph: Glyph = "check"
"#,
    );
    w.write("ui/button.axiom", "Button = {primary, secondary}\n");
    w.write("ui/icons.axiom", "Icon = {check, cross}\n");
    let result = w.check("app.axiom");
    assert_eq!(result.status.code(), Some(0));
    assert_eq!(report(&result)["findings"], serde_json::json!([]));
    w.write("ui/icons.axiom", "Icon = {circle}\n");
    let result = w.check("app.axiom");
    assert_eq!(result.status.code(), Some(1));
    assert_eq!(report(&result)["findings"][0]["code"], "invalid-value");
}
#[test]
fn recursive_postfix_group_resolves_each_leaf_in_flat_scope() {
    let w = Workspace::new();
    w.write(
        "app.axiom",
        r#"import {
    Button as Control, Label from "buttons.axiom"
    {
        Search from "search.axiom"
        { Close from "close.axiom" } from "system/"
    } from "icons/"
} from "./ui/"
button: Control = "primary"
label: Label = "small"
search: Search = "outline"
close: Close = "outline"
"#,
    );
    w.write("ui/buttons.axiom", "Button = {primary}\nLabel = {small}\n");
    w.write("ui/icons/search.axiom", "Search = {outline}\n");
    w.write("ui/icons/system/close.axiom", "Close = {outline}\n");
    let result = w.check("app.axiom");
    assert_eq!(report(&result)["findings"], serde_json::json!([]));
    w.write("ui/icons/system/close.axiom", "Close = {filled}\n");
    let result = w.check("app.axiom");
    assert_eq!(result.status.code(), Some(1));
    assert_eq!(report(&result)["findings"][0]["code"], "invalid-value");
}
#[test]
fn a_folder_of_a_files_name_goes_on_with_it_and_is_read_with_it() {
    let w = Workspace::new();
    w.write(
        "types.axiom",
        "Site\nMachine\nHost\nCluster {\n    server: Host\n}\n",
    );
    w.write(
        "infra.axiom",
        "import {Site} from './types.axiom'\nSite infra\n",
    );
    w.write(
        "infra/lab.axiom",
        "import {Site} from '../types.axiom'\nSite lab\n",
    );
    w.write(
        "infra/lab/pc.axiom",
        "import {Machine} from '../../types.axiom'\nMachine pc\n",
    );
    w.write(
        "infra/lab/pc/node-a.axiom",
        "import {Host} from '../../../types.axiom'\nHost node_a\n",
    );
    w.write(
        "cluster.axiom",
        "import {Cluster} from './types.axiom'\nimport {infra} from './infra.axiom'\nimport {lab} from './infra/lab.axiom'\nCluster a {\n    server = infra.lab.pc.node_a\n}\nCluster b {\n    server = lab.pc.node_a\n}\nCluster c {\n    server = lab.pc\n}\n",
    );
    // A file check reads the folders of the files it reads, as a directory check does.
    for target in ["cluster.axiom", "."] {
        let r = report(&w.check(target));
        let findings = r["findings"].as_array().unwrap();
        assert_eq!(findings.len(), 1, "{target}: {findings:?}");
        assert_eq!(findings[0]["code"], "invalid-value");
    }
}

#[test]
fn a_file_check_reads_what_the_file_stands_in() {
    let w = Workspace::new();
    w.write(
        "types.axiom",
        "Zone\nSite {\n    in Zone\n}\nHost {\n    in Site\n}\n",
    );
    w.write(
        "infra.axiom",
        "import {Zone} from './types.axiom'\nZone infra\n",
    );
    w.write(
        "infra/lab.axiom",
        "import {Site} from '../types.axiom'\nSite lab\n",
    );
    w.write(
        "infra/lab/node-a.axiom",
        "import {Host} from '../../types.axiom'\nHost node_a\n",
    );
    w.write(
        "lone.axiom",
        "import {Site} from './types.axiom'\nSite lone {\n    Site inner\n}\n",
    );
    // From the deepest file up and from the middle one, what each stands in
    // is read, so nothing is open; a Site in a Site is an error.
    for target in ["infra/lab/node-a.axiom", "infra/lab.axiom", "."] {
        let r = report(&w.check(target));
        let codes: Vec<_> = r["findings"]
            .as_array()
            .unwrap()
            .iter()
            .map(|f| f["code"].as_str().unwrap().to_string())
            .collect();
        let expected: &[&str] = if target == "." {
            &["open-nesting", "invalid-nesting"]
        } else {
            &[]
        };
        assert_eq!(codes, expected, "{target}");
    }
}
