//! `axiom gen`: one file as source code of another programming language
//! (crates/axiom-core/src/generate.rs).
//!
//! The code goes to standard output and every place that was left open or
//! not generated to standard error, as `file:line:column: note: message`,
//! with one last line that counts them. `--json` prints `{language, text,
//! notes}` instead. No file is written. Exit 0 = generated (also with
//! notes), 1 = nothing generated because of the file (a `@draft`, a text
//! that does not read), 2 = usage or input error. The file is read with what
//! it imports by the caller (main.rs), which owns the reading of files.
use axiom_core::{
    analysis::Analysis,
    generate::{generate_named, languages},
};
use std::io::{self, Write};

pub const USAGE: &str =
    "Usage: axiom gen <file> --to typescript|rust|cpp [--json]\n       axiom gen <file> [instance] --to nix [--json]\n       axiom gen --list";

pub struct Request {
    pub file: String,
    pub language: String,
    /// The instance `nix` writes, a dotted path inside the file.
    pub instance: Option<String>,
    pub json: bool,
}

pub enum Asked {
    /// `--list`: the languages.
    List,
    File(Request),
}

/// What the arguments ask for; `None` when they do not read.
pub fn parse(args: &[String]) -> Option<Asked> {
    use crate::commands::{gen_plan, Generation};
    let plan = gen_plan(args.to_vec());
    match plan.task {
        Generation::InvalidRequest => None,
        Generation::ListTargets => Some(Asked::List),
        Generation::GenerateFile => Some(Asked::File(Request {
            file: plan.file,
            language: plan.language,
            instance: plan.named.then_some(plan.instance),
            json: plan.json,
        })),
    }
}

pub fn list() -> u8 {
    let mut stdout = io::stdout().lock();
    for language in languages() {
        if writeln!(stdout, "{language}").is_err() {
            return 2;
        }
    }
    u8::from(stdout.flush().is_err()) * 2
}

/// The last line: how much was left open.
pub fn summary(notes: usize) -> String {
    match notes {
        0 => "generated, nothing left open".into(),
        1 => "generated, 1 place left open".into(),
        n => format!("generated, {n} places left open"),
    }
}

/// Generates `uri` of the analysis and writes the result. `path` is how the
/// file is named in a message, `locate` gives the line and column of a place.
pub fn write(
    analysis: &Analysis,
    uri: &str,
    request: &Request,
    path: &str,
    locate: &dyn Fn(usize) -> (usize, usize),
) -> u8 {
    let mut stdout = io::stdout().lock();
    let generated = match generate_named(
        analysis,
        uri,
        &request.language,
        request.instance.as_deref(),
    ) {
        Ok(generated) => generated,
        Err(message) => {
            if request.json {
                let answer = serde_json::json!({ "error": message });
                if writeln!(stdout, "{answer}")
                    .and_then(|()| stdout.flush())
                    .is_err()
                {
                    return 2;
                }
                return 1;
            }
            // The errors that stop it, each at its place, as `axiom check` names them.
            for finding in analysis.findings.get(uri).into_iter().flatten() {
                if finding.severity == "error" {
                    let (line, column) = locate(finding.start);
                    eprintln!(
                        "{path}:{line}:{column}: error [{}] {}",
                        finding.code, finding.message
                    );
                }
            }
            eprintln!("{message}");
            return 1;
        }
    };
    if request.json {
        let Ok(text) = serde_json::to_string(&generated) else {
            return 2;
        };
        if writeln!(stdout, "{text}")
            .and_then(|()| stdout.flush())
            .is_err()
        {
            return 2;
        }
        return 0;
    }
    if write!(stdout, "{}", generated.text)
        .and_then(|()| stdout.flush())
        .is_err()
    {
        return 2;
    }
    for note in &generated.notes {
        let (line, column) = locate(note.start);
        eprintln!("{path}:{line}:{column}: note: {}", note.message);
    }
    eprintln!("{}", summary(generated.notes.len()));
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(words: &[&str]) -> Vec<String> {
        words.iter().map(|w| w.to_string()).collect()
    }

    #[test]
    fn the_arguments_name_one_file_and_one_known_language() {
        assert!(matches!(parse(&args(&["--list"])), Some(Asked::List)));
        let Some(Asked::File(request)) = parse(&args(&["a.axiom", "--json", "--to", "rust"]))
        else {
            panic!()
        };
        assert_eq!(
            (
                request.file.as_str(),
                request.language.as_str(),
                request.json
            ),
            ("a.axiom", "rust", true)
        );
        for not in [
            &["a.axiom"][..],
            &["--to", "rust"],
            &["a.axiom", "--to"],
            &["a.axiom", "--to", "swift"],
            &["a.axiom", "b.axiom", "--to", "rust"],
            &["a.axiom", "--to", "rust", "--to", "rust"],
            &["a.axiom", "--to", "rust", "--out", "x"],
            &["a.axiom", "x", "y", "--to", "nix"],
            &["--list", "a.axiom"],
        ] {
            assert!(parse(&args(not)).is_none(), "{not:?}");
        }
        let Some(Asked::File(request)) = parse(&args(&["h.axiom", "node_a.nixos", "--to", "nix"]))
        else {
            panic!()
        };
        assert_eq!(request.instance.as_deref(), Some("node_a.nixos"));
    }

    #[test]
    fn the_last_line_counts_what_was_left_open() {
        assert_eq!(summary(0), "generated, nothing left open");
        assert_eq!(summary(1), "generated, 1 place left open");
        assert_eq!(summary(3), "generated, 3 places left open");
    }
}
