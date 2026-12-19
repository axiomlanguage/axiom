//! `axiom deltas`: the targets of one file, what lies between each and `now`,
//! and how each is split (crates/axiom-core/src/deltas.rs).
use axiom_core::{
    analysis::analyze,
    deltas::{deltas, Target},
    model::Source,
};
use std::io::{self, Write};

const USAGE: &str = "Usage: axiom deltas <file|-> [--json]";

/// One target and, indented under it, its steps, what the sum rule found and
/// its parts.
fn print(t: &Target, depth: usize, top: bool, out: &mut String) {
    let pad = "  ".repeat(depth);
    let of = if top {
        format!(" ({})", t.of)
    } else {
        String::new()
    };
    let after = if t.after.is_empty() {
        String::new()
    } else {
        format!(", after {}", t.after.join(", "))
    };
    out.push_str(&format!("{pad}{:<6} {}{of}{after}\n", t.state, t.name));
    let under = format!("{pad}         ");
    for s in &t.steps {
        if s.reached {
            out.push_str(&format!("{under}{} = {} (reached)\n", s.field, s.to));
        } else {
            let from = s.from.as_deref().unwrap_or("?");
            out.push_str(&format!("{under}{}: {from} -> {}\n", s.field, s.to));
        }
    }
    for gap in &t.gaps {
        out.push_str(&format!(
            "{under}gap: no part gives {} = {}\n",
            gap.field, gap.to
        ));
    }
    for extra in &t.surplus {
        out.push_str(&format!(
            "{under}surplus: {} sets {} = {}\n",
            extra.part, extra.field, extra.to
        ));
    }
    for said in &t.twice {
        out.push_str(&format!("{under}twice: {said}\n"));
    }
    for part in &t.parts {
        print(part, depth + 1, false, out);
    }
}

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
        let mut out = String::new();
        for t in &found.targets {
            print(t, 0, true, &mut out);
        }
        out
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
