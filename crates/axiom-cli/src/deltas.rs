//! `axiom deltas`: the targets of one file, what lies between each and `now`,
//! and how each is split (crates/axiom-core/src/deltas.rs).
use axiom_core::{analysis::analyze, deltas::deltas, model::Source};
use std::io::{self, Write};

const USAGE: &str = "Usage: axiom deltas <file|-> [--json]";

pub fn run(args: &[String]) -> u8 {
    use crate::{
        argument,
        commands::{file_plan, FileMode},
    };
    let plan = file_plan(args.to_vec(), FileMode::DeltaMode);
    let Some(file) = argument(args, plan.file) else {
        return usage();
    };
    let json = plan.json;
    let text = match crate::view::read(file) {
        Ok(text) => text,
        Err(e) => {
            eprintln!("{file}: {e}");
            return 2;
        }
    };
    // One file is read by itself: a type that is imported is not followed.
    let uri = "file:///deltas/input.axiom";
    let analysis = analyze(vec![Source {
        uri: uri.into(),
        text,
        group: None,
    }]);
    let found = deltas(&analysis, uri);
    let printed = if json {
        match serde_json::to_string(&found) {
            Ok(text) => text + "\n",
            Err(e) => {
                eprintln!("{file}: {e}");
                return 2;
            }
        }
    } else if found.targets.is_empty() {
        format!("No target in {file}.\n")
    } else {
        found.display()
    };
    let mut stdout = io::stdout().lock();
    if write!(stdout, "{printed}")
        .and_then(|()| stdout.flush())
        .is_err()
    {
        return 2;
    }
    0
}

fn usage() -> u8 {
    eprintln!("{USAGE}");
    2
}
