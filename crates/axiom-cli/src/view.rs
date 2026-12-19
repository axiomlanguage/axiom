//! `axiom view`: read a file in one surface and print it in another. The old
//! name `axiom show` still answers and says the new one (docs/sketch/43-show.axiom, point 6).
use axiom_core::surface::{parse, print, Surface, SurfaceError};
use axiom_core::syntax::{translate, Notation};
use std::io::{self, Read, Write};

const USAGE: &str = "Usage: axiom view <file|-> [--as braces|indent|lines] [--from braces|indent|lines] [--notation signs|en|mine|folder] [--from-notation signs|en|mine|folder]";

/// A notation by the name `view` takes: one the core ships, `mine` (the
/// person's own, crates/axiom-cli/src/folder.rs `personal`) or `folder` (the
/// one the files of the folder at `root` are stored in).
fn notation(name: &str, root: &std::path::Path) -> Option<Notation> {
    match name {
        "mine" => Some(
            crate::folder::personal()
                .map(|s| s.notation())
                .unwrap_or_default(),
        ),
        "folder" => Some(
            crate::folder::settings(root)
                .map(|s| s.notation())
                .unwrap_or_default(),
        ),
        name => Notation::named(name),
    }
}

/// Line and column (both from 1, column in UTF-16 units) of a UTF-16 offset.
pub(crate) fn position(text: &str, offset: usize) -> (usize, usize) {
    let (mut line, mut column, mut at) = (1, 1, 0);
    for c in text.chars() {
        if at >= offset {
            break;
        }
        at += c.len_utf16();
        if c == '\n' {
            line += 1;
            column = 1;
        } else {
            column += c.len_utf16();
        }
    }
    (line, column)
}

pub fn read(path: &str) -> io::Result<String> {
    if path == "-" {
        let mut text = String::new();
        io::stdin()
            .take(2 * 1024 * 1024 + 1)
            .read_to_string(&mut text)?;
        if text.len() > 2 * 1024 * 1024 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "input exceeds 2 MiB",
            ));
        }
        return Ok(text);
    }
    read_file(path)
}

#[cfg(unix)]
fn read_file(path: &str) -> io::Result<String> {
    let (_, _, file) = crate::fmt::open_target(std::path::Path::new(path))?;
    crate::fmt::text(&file)
}
#[cfg(not(unix))]
fn read_file(path: &str) -> io::Result<String> {
    std::fs::read_to_string(path)
}

pub fn run(args: &[String]) -> u8 {
    use crate::{
        argument,
        commands::{file_plan, FileMode},
    };
    let plan = file_plan(args.to_vec(), FileMode::ViewMode);
    let Some(file) = argument(args, plan.file) else {
        return usage();
    };
    let from = argument(args, plan.from_form).and_then(Surface::from_name);
    let to = argument(args, plan.to_form).and_then(Surface::from_name);
    let shown = argument(args, plan.shown);
    let written = argument(args, plan.written);
    let to = to.unwrap_or_else(|| {
        std::env::current_dir()
            .ok()
            .and_then(|folder| crate::folder::settings(&folder))
            .and_then(|settings| settings.surface)
            .and_then(|name| Surface::from_name(&name))
            .unwrap_or(Surface::Braces)
    });
    let text = match read(file) {
        Ok(text) => text,
        Err(e) => {
            eprintln!("{file}: {e}");
            return 2;
        }
    };
    let from = from.unwrap_or_else(|| {
        let path = std::path::Path::new(file);
        if file == "-"
            || path
                .file_name()
                .and_then(|n| n.to_str())
                .is_some_and(axiom_core::settings::is_settings)
        {
            return Surface::Braces;
        }
        let root = crate::folder::root_for_source(path);
        crate::folder::settings(&root)
            .and_then(|s| s.stored)
            .and_then(|s| Surface::from_name(&s))
            .unwrap_or(Surface::Braces)
    });
    // The signs as the text is written, and as it is to be shown: by default
    // the folder's notation, which a file is stored in, and itself.
    let root = if file == "-" {
        std::env::current_dir().unwrap_or_default()
    } else {
        crate::folder::root_for_source(std::path::Path::new(file))
    };
    let settings_file = std::path::Path::new(file)
        .file_name()
        .and_then(|n| n.to_str())
        .is_some_and(axiom_core::settings::is_settings);
    let default = if file == "-" || settings_file {
        "signs"
    } else {
        "folder"
    };
    let text = if shown.is_some() || written.is_some() {
        let written_name = written.unwrap_or(default);
        let shown_name = shown.unwrap_or(written_name);
        let (Some(written), Some(shown)) =
            (notation(written_name, &root), notation(shown_name, &root))
        else {
            eprintln!(
                "a notation is signs, mine, folder or one of the core's: {}",
                axiom_core::operators::operators()
                    .notation_names()
                    .join(", ")
            );
            return 2;
        };
        translate(&text, &written, &shown)
    } else {
        text
    };
    match parse(from, &text) {
        Ok(parsed) => {
            let mut stdout = io::stdout().lock();
            if write!(stdout, "{}", print(to, &parsed.tree))
                .and_then(|()| stdout.flush())
                .is_err()
            {
                return 2;
            }
            0
        }
        Err(error) => {
            report(file, &text, &error);
            1
        }
    }
}

fn report(file: &str, text: &str, error: &SurfaceError) {
    let (line, column) = position(text, error.start);
    eprintln!(
        "{file}:{line}:{column}: error [{}] {}",
        error.code, error.message
    );
}

fn usage() -> u8 {
    eprintln!("{USAGE}");
    2
}
