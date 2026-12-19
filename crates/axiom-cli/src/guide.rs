//! Read only files built into the command. Setup, the CLI and both MCP transports
//! share this inventory. No part name is resolved against the filesystem.
use std::io::{self, Write};

/// The skill for knowing which model one works in, as it is in skills/problem-model of
/// the commit this binary is built from (docs/sketch/79-where-one-is.axiom): the
/// Markdown, and its decisions as one Axiom file (2026-12-11).
pub(crate) const PROBLEM_MODEL: &[(&str, &str)] = &[
    (
        "SKILL.md",
        include_str!("../../../skills/problem-model/SKILL.md"),
    ),
    (
        "model.axiom",
        include_str!("../../../skills/problem-model/model.axiom"),
    ),
];

/// The authoring skill, as it is in skills/axiom of the commit this binary is built from.
pub(crate) const SKILL: &[(&str, &str)] = &[
    ("SKILL.md", include_str!("../../../skills/axiom/SKILL.md")),
    (
        "references/algorithms.md",
        include_str!("../../../skills/axiom/references/algorithms.md"),
    ),
    (
        "references/modeling.md",
        include_str!("../../../skills/axiom/references/modeling.md"),
    ),
    (
        "references/model.md",
        include_str!("../../../skills/axiom/references/model.md"),
    ),
    (
        "references/support.md",
        include_str!("../../../skills/axiom/references/support.md"),
    ),
    (
        "references/syntax.md",
        include_str!("../../../skills/axiom/references/syntax.md"),
    ),
    (
        "references/workflow.md",
        include_str!("../../../skills/axiom/references/workflow.md"),
    ),
    (
        "assets/algorithms/README.md",
        include_str!("../../../skills/axiom/assets/algorithms/README.md"),
    ),
    (
        "assets/algorithms/activity.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/activity.axiom"),
    ),
    (
        "assets/algorithms/clamp.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/clamp.axiom"),
    ),
    (
        "assets/algorithms/persist.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/persist.axiom"),
    ),
    (
        "assets/algorithms/save.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/save.axiom"),
    ),
    (
        "assets/algorithms/sum.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/sum.axiom"),
    ),
    (
        "assets/algorithms/tea.axiom",
        include_str!("../../../skills/axiom/assets/algorithms/tea.axiom"),
    ),
    (
        "assets/mini-project/contract.spec.axiom",
        include_str!("../../../skills/axiom/assets/mini-project/contract.spec.axiom"),
    ),
    (
        "assets/mini-project/delivery.plan.axiom",
        include_str!("../../../skills/axiom/assets/mini-project/delivery.plan.axiom"),
    ),
    (
        "assets/mini-project/rationale.md",
        include_str!("../../../skills/axiom/assets/mini-project/rationale.md"),
    ),
    (
        "assets/mini-project/save.ts",
        include_str!("../../../skills/axiom/assets/mini-project/save.ts"),
    ),
];

/// Keep the original part names for older MCP clients. Use the links in
/// the authoring guide as names for examples, so they also work offline.
pub(crate) fn parts() -> impl Iterator<Item = (&'static str, &'static str)> {
    let authoring = SKILL.iter().map(|&(file, text)| {
        let part = match file {
            "SKILL.md" => "overview",
            _ => file
                .strip_prefix("references/")
                .and_then(|name| name.strip_suffix(".md"))
                .unwrap_or(file),
        };
        (part, text)
    });
    let method = PROBLEM_MODEL.iter().map(|&(file, text)| {
        let part = match file {
            "SKILL.md" => "problem-model",
            "model.axiom" => "problem-model.axiom",
            _ => file,
        };
        (part, text)
    });
    authoring.chain(method)
}

fn names() -> String {
    parts().map(|(name, _)| name).collect::<Vec<_>>().join(", ")
}

fn read(part: &str) -> Result<&'static str, String> {
    let part = crate::commands::guide_name(part.to_owned());
    let (_, text) = parts()
        .find(|(name, _)| *name == part.as_str())
        .ok_or_else(|| format!("There is no part `{part}`. The parts: {}.", names()))?;
    // Strip skill metadata only. Examples and the model stay byte-for-byte intact.
    Ok(text
        .strip_prefix("---\n")
        .and_then(|rest| rest.split_once("\n---\n"))
        .map_or(text, |(_, body)| body.trim_start()))
}

#[cfg(unix)]
pub(crate) fn for_mcp(args: &serde_json::Value) -> Result<String, String> {
    let object = args
        .as_object()
        .ok_or("Expected an object with an optional part.")?;
    if object.keys().any(|key| key != "part") {
        return Err("Only part is accepted by axiom_guide.".into());
    }
    let part = match object.get("part") {
        None => "overview",
        Some(value) => value.as_str().ok_or("The part must be a string.")?,
    };
    let body = read(part)?;
    if part.starts_with("assets/") || part.ends_with(".axiom") {
        return Ok(body.to_owned());
    }
    Ok(format!(
        "(Read references/<name>.md with axiom_guide using part <name>. For examples use \
         a listed file path, for example assets/mini-project/contract.spec.axiom for \
         the mini-project folder. For the companion skill use problem-model and for its \
         model.axiom use problem-model.axiom. Use axiom_check, axiom_show and axiom_format \
         on supplied text.)\n\n{body}"
    ))
}

pub fn run(args: &[String]) -> u8 {
    use crate::commands::{guide_plan, GuideAction};
    let plan = guide_plan(args.to_vec());
    let result = match plan.action {
        GuideAction::ListParts => {
            let mut out = io::stdout().lock();
            for (name, _) in parts() {
                if writeln!(out, "{name}").is_err() {
                    return 2;
                }
            }
            return 0;
        }
        GuideAction::ShowPart => read(&plan.part),
        GuideAction::BadGuide => Err("Usage: axiom guide [part|--list]".into()),
    };
    match result {
        Ok(text) if io::stdout().lock().write_all(text.as_bytes()).is_ok() => 0,
        Ok(_) => 2,
        Err(error) => {
            eprintln!("{error}");
            2
        }
    }
}
