//! Match host path components against the generated Axiom tables.
use crate::commands;
use axiom_core::imports::{extension_form, file_use, FileEdit, FileRead, FileUse};
use std::{ffi::OsStr, path::Path, sync::LazyLock};

pub static BUDGET: LazyLock<commands::WorkspaceBudget> =
    LazyLock::new(|| commands::workspace_budget(0));
static TRACE: LazyLock<Vec<String>> = LazyLock::new(|| commands::trace_endings(0));
static EDITOR: LazyLock<Vec<String>> = LazyLock::new(|| commands::editor_endings(0));
static NAMES: LazyLock<Vec<String>> = LazyLock::new(|| commands::editor_names(0));
static SKIPPED: LazyLock<Vec<String>> = LazyLock::new(|| commands::skipped_names(0));

pub fn excluded(name: &OsStr) -> bool {
    SKIPPED.iter().any(|item| name == OsStr::new(item))
}

pub fn policy(path: &Path) -> FileUse {
    let ext = path
        .extension()
        .and_then(OsStr::to_str)
        .unwrap_or("")
        .to_ascii_lowercase();
    let plain = EDITOR.contains(&ext)
        || path
            .file_name()
            .is_some_and(|name| NAMES.iter().any(|item| name == OsStr::new(item)));
    file_use(extension_form(&ext), TRACE.contains(&ext), plain)
}

pub fn language(path: &Path) -> bool {
    policy(path).reading == FileRead::CheckBody
}

pub fn formattable(path: &Path) -> bool {
    policy(path).editing == FileEdit::StoredForm
}

pub fn valid_name(path: &str, mention: bool) -> bool {
    // Bound the scan and any allocations before passing a component to
    // generated code. Check the raw spelling before Path can normalize it.
    if path.len() > BUDGET.path_bytes as usize || path.contains(['\0', '\\']) {
        return false;
    }
    let mut parts = path.split('/');
    commands::fits_path(path.len() as i64, parts.clone().count() as i64, mention)
        && parts.all(|part| {
            commands::permitted_part(
                part.to_owned(),
                mention,
                excluded(OsStr::new(part)),
                part.chars().any(char::is_control),
            )
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use FileEdit::*;
    use FileRead::*;

    #[test]
    fn checks_and_edits_are_independent() {
        for (name, read, edit) in [
            ("name.Ax", CheckBody, StoredForm),
            ("x.PSEUDO", CheckBody, UnchangedText),
            ("name.Mdx", OpaqueText, UnchangedText),
            ("X.Jsx", AnchorsAndModule, NoWrite),
            ("lib.CPP", AnchorsOnly, UnchangedText),
            ("lib.fsx", AnchorsOnly, NoWrite),
            ("lib.lean", SkipFile, UnchangedText),
            ("Makefile", SkipFile, UnchangedText),
            ("makefile", SkipFile, NoWrite),
            (".ax", SkipFile, NoWrite),
        ] {
            let grant = policy(Path::new(name));
            assert_eq!((grant.reading, grant.editing), (read, edit), "{name}");
        }
    }

    #[test]
    fn activity_does_not_grant_access() {
        for path in [
            "", "/root.ax", "dir/", "a//b", "./x", "a/../b", "a\\b", "x\0",
        ] {
            assert!(
                !valid_name(path, true) && !valid_name(path, false),
                "{path:?}"
            );
        }
        for path in [
            ".env",
            "dir/.secret",
            "a/node_modules/x",
            "target/x",
            "out/a",
        ] {
            assert!(valid_name(path, true) && !valid_name(path, false), "{path}");
        }
        assert!(!valid_name("a/\u{85}", true));
        for (mention, limit) in [(true, 512), (false, 4096)] {
            let name = "ü".repeat(limit / 2);
            assert!(valid_name(&name, mention));
            assert!(!valid_name(&(name + "x"), mention));
            let path = "a/".repeat(63) + "x";
            assert!(valid_name(&path, mention));
            assert!(!valid_name(&(path + "/x"), mention));
        }
    }
}
