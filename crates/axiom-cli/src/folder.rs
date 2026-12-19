//! The settings of a folder (crates/axiom-core/src/settings.rs), as the
//! commands that are not `check` need them: read from the text of the
//! folder's `axiom.axiom` (or `axiom.ax`), nothing else of the folder.
use axiom_core::{
    model::Source,
    parser::parse_source,
    settings::{read, Settings, FILES},
};
#[cfg(not(unix))]
use std::fs;
use std::path::Path;

/// The name a file gives its project: its first `project Name { … }` at the
/// top, as `project Axiom` in a README.axiom. `None` when it declares none.
pub fn project_named(text: &str) -> Option<String> {
    parse_source(Source {
        uri: "file:///README.axiom".into(),
        text: text.into(),
        group: None,
    })
    .declarations
    .into_iter()
    .find(|d| d.kind == "project" && d.path.len() == 1)
    .and_then(|d| d.path.into_iter().next())
}

/// The branch a folder is checked out on, from its `.git/HEAD` (or the HEAD
/// of the worktree its `.git` file names): the name after `refs/heads/`, or
/// the first seven signs of the commit when none is checked out. Nothing is
/// run; `None` when the folder is no checkout.
pub fn branch(folder: &Path) -> Option<String> {
    let small = |path: &Path| -> Option<String> {
        let text = std::fs::read_to_string(path).ok()?;
        (text.len() <= 4096).then_some(text)
    };
    let git = folder.join(".git");
    let head = if git.is_dir() {
        small(&git.join("HEAD"))?
    } else {
        let named = small(&git)?;
        let dir = named.trim().strip_prefix("gitdir:")?.trim();
        small(&folder.join(dir).join("HEAD"))?
    };
    let head = head.trim();
    match head.strip_prefix("ref: refs/heads/") {
        Some(name) if !name.is_empty() => Some(name.to_string()),
        Some(_) => None,
        None => (head.len() >= 7 && head.chars().all(|c| c.is_ascii_hexdigit()))
            .then(|| head[..7].to_string()),
    }
}

/// What a settings file says, given its text. `None` when it holds no `Axiom { }`.
pub fn said(text: &str) -> Option<Settings> {
    read(&parse_source(Source {
        uri: "file:///axiom.axiom".into(),
        text: text.into(),
        group: None,
    }))
    .map(|read| read.settings)
}

/// The settings of a folder on disk. A file that is missing, too large or
/// not text says nothing; `axiom check` is where what is wrong with it is told.
pub fn settings(folder: &Path) -> Option<Settings> {
    FILES.iter().find_map(|name| {
        let path = folder.join(name);
        #[cfg(unix)]
        let contents = {
            let (_, _, file) = crate::fmt::open_target(&path).ok()?;
            crate::fmt::text(&file).ok()?
        };
        #[cfg(not(unix))]
        let contents = {
            let metadata = fs::symlink_metadata(&path).ok()?;
            if !metadata.is_file() || metadata.len() > 2 * 1024 * 1024 {
                return None;
            }
            fs::read_to_string(path).ok()?
        };
        said(&contents)
    })
}

/// A named file uses the current project root when it is below it, just like
/// check. For an input outside that root use the file's parent instead.
pub(crate) fn root_for_source(path: &Path) -> std::path::PathBuf {
    if let Ok(cwd) = std::env::current_dir() {
        if path.is_relative() || path.starts_with(&cwd) {
            return cwd;
        }
    }
    path.parent().unwrap_or(Path::new(".")).to_path_buf()
}

/// Where a person's own settings stand: `axiom.axiom` in the folder of
/// Axiom among their settings (`$XDG_CONFIG_HOME/axiom`, else
/// `~/.config/axiom`), the folder `axiom setup` keeps its choice in.
pub fn personal_file() -> Option<std::path::PathBuf> {
    let config = std::env::var_os("XDG_CONFIG_HOME")
        .map(std::path::PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| {
            std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join(".config"))
        })?;
    Some(config.join("axiom").join(FILES[0]))
}

/// A person's own settings: the notation they read and write in
/// (docs/sketch/60-notation.axiom, point 5), in the same `Axiom { }` as a
/// folder's. `None` without the file.
pub fn personal() -> Option<Settings> {
    let path = personal_file()?;
    settings(path.parent()?)
}
