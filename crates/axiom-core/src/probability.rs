//! Semantic validation for explicit finite Axiom distributions.

use crate::model::{DocumentModel, Finding, Token};
use std::collections::{BTreeMap, BTreeSet};

const ONE: u64 = 1_000_000_000_000_000_000;

/// Fixed-point conversion is exact; neither the range nor the sum is rounded.
fn weight(raw: &str) -> Option<u64> {
    let (whole, fraction) = raw.split_once('.').unwrap_or((raw, ""));
    if whole.is_empty()
        || !whole.bytes().all(|b| b.is_ascii_digit())
        || !fraction.bytes().all(|b| b.is_ascii_digit())
    {
        return None;
    }
    let whole = whole.trim_start_matches('0');
    let fraction = fraction.trim_end_matches('0');
    let scaled = match (whole, fraction.is_empty()) {
        ("1", true) => ONE,
        ("", true) => 0,
        ("", false) if fraction.len() <= 18 => {
            fraction.parse::<u64>().ok()? * 10_u64.pow(18 - fraction.len() as u32)
        }
        _ => return None,
    };
    Some(scaled)
}

fn error(token: &Token, code: &str, message: impl Into<String>) -> Finding {
    Finding {
        start: token.start,
        end: token.end,
        code: code.into(),
        message: message.into(),
        severity: "error".into(),
    }
}

fn identifier(token: &Token) -> bool {
    token.kind == "id" && !matches!(token.text.as_str(), "true" | "false" | "null")
}

fn set_names(row: &[&Token]) -> Option<BTreeSet<String>> {
    let [name, eq, open, content @ .., close] = row else {
        return None;
    };
    if name.text != "Outcomes"
        || eq.text != "="
        || open.text != "{"
        || close.text != "}"
        || content.is_empty()
    {
        return None;
    }
    let mut names = BTreeSet::new();
    for item in content.split(|t| t.text == ",") {
        let [token] = item else { return None };
        if !identifier(token) || !names.insert(token.text.clone()) {
            return None;
        }
    }
    Some(names)
}

fn row_tokens(tokens: &[Token]) -> Vec<Vec<&Token>> {
    let mut rows = Vec::new();
    let mut row = Vec::new();
    let mut depth = 0_usize;
    for t in tokens {
        if depth == 0 && (t.kind == "newline" || matches!(t.text.as_str(), ";" | ",")) {
            if !row.is_empty() {
                rows.push(std::mem::take(&mut row));
            }
        } else if t.kind != "newline" {
            match t.text.as_str() {
                "{" | "(" | "[" => depth += 1,
                "}" | ")" | "]" => depth = depth.saturating_sub(1),
                _ => {}
            }
            row.push(t);
        }
    }
    if !row.is_empty() {
        rows.push(row);
    }
    rows
}

pub(crate) fn findings(doc: &DocumentModel) -> Vec<Finding> {
    if doc.draft == Some(true) {
        return vec![];
    }
    let distributions: Vec<_> = doc.declarations.iter().filter(|decl| {
        decl.kind == "instance"
            && matches!(decl.annotation.as_deref(), Some([name]) if name.kind == "id" && name.text == "Dist")
    }).collect();
    if distributions.is_empty() {
        return vec![];
    }
    // Scope regions contain the exact body spans assigned by the parser.
    let body_by_start: BTreeMap<_, _> = doc.regions.iter().map(|r| (r.start, r)).collect();
    let mut result = Vec::new();
    for decl in distributions {
        let name_index = doc.tokens.partition_point(|t| t.start < decl.start);
        let Some(name) = doc.tokens.get(name_index) else {
            continue;
        };
        let Some(open) = doc.tokens[name_index + 1..]
            .iter()
            .find(|t| t.kind != "newline")
        else {
            continue;
        };
        if open.text != "{" {
            // The previously recognized bare type/instance remains usable.
            continue;
        }
        let Some(region) = body_by_start
            .get(&open.end)
            .filter(|r| r.scope == decl.path)
        else {
            continue;
        };
        let end = region.end;
        let body_start = doc.tokens.partition_point(|t| t.start < open.end);
        let body_end = doc.tokens.partition_point(|t| t.start < end);
        let start = result.len();
        let mut declared_outcomes = None;
        let mut weights = BTreeMap::new();
        let mut total = 0;
        for row in row_tokens(&doc.tokens[body_start..body_end]) {
            let outcome = row[0];
            if outcome.text == "Outcomes" {
                match (declared_outcomes.as_ref(), set_names(&row)) {
                    (None, Some(names)) => declared_outcomes = Some(names),
                    _ => result.push(error(
                        outcome,
                        "distribution-outcomes",
                        "Expected one nonempty Outcomes set of unique identifiers.",
                    )),
                }
                continue;
            }
            let [outcome, colon, kind, eq, value] = row.as_slice() else {
                result.push(error(
                    outcome,
                    "distribution-entry",
                    "Expected an outcome entry: name: Probability = decimal.",
                ));
                continue;
            };
            if !identifier(outcome)
                || colon.text != ":"
                || kind.text != "Probability"
                || kind.kind != "id"
                || eq.text != "="
            {
                result.push(error(
                    outcome,
                    "distribution-entry",
                    "Expected an outcome entry: name: Probability = decimal.",
                ));
                continue;
            }
            if weights.insert(outcome.text.as_str(), *outcome).is_some() {
                result.push(error(
                    outcome,
                    "distribution-duplicate",
                    format!("Outcome {} is listed more than once.", outcome.text),
                ));
                continue;
            }
            if let Some(units) = (value.kind == "number")
                .then(|| weight(&value.text))
                .flatten()
            {
                total = (total + units).min(ONE + 1);
            } else {
                result.push(error(value, "distribution-probability",
                    "Use a decimal from 0 to 1 with at most 18 fractional digits (trailing zeros don't count)."));
            }
        }
        if let Some(expected) = declared_outcomes {
            for (outcome, token) in &weights {
                if !expected.contains(*outcome) {
                    result.push(error(
                        token,
                        "distribution-unexpected-outcome",
                        format!("Outcome {outcome} is not in Outcomes."),
                    ));
                }
            }
            for outcome in expected
                .iter()
                .filter(|n| !weights.contains_key(n.as_str()))
            {
                result.push(error(
                    name,
                    "distribution-missing-outcome",
                    format!("Outcomes lists {outcome} without a probability."),
                ));
            }
        }
        if result.len() == start && total != ONE {
            result.push(error(
                name,
                "distribution-total",
                "Probabilities must sum to exactly 1.",
            ));
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{model::Source, parser::parse_source_strict};

    fn check(source: &str) -> Vec<String> {
        let doc = parse_source_strict(Source {
            uri: "file:///probability.axiom".into(),
            group: None,
            text: source.into(),
        });
        let parser_findings: Vec<_> = doc.findings.iter().map(|f| f.code.as_str()).collect();
        assert!(parser_findings.is_empty(), "{parser_findings:?}");
        findings(&doc).into_iter().map(|f| f.code).collect()
    }

    #[test]
    fn exact_sum_and_complete_outcomes() {
        assert_eq!(
            check(
                "Dist draw {
    Outcomes = {
        one, two, three, four
    }
    one: Probability = 0.1
    two: Probability = 0.2
    three: Probability = 0.700000000000000000000
    four: Probability = 0
}"
            ),
            Vec::<String>::new()
        );
        assert!(check(
            "namespace Dice {
    Dist roll {
        a: Probability = 0.000000000000000001
        b: Probability = 0.999999999999999999
    }
}"
        )
        .is_empty());
    }

    #[test]
    fn documented_example_passes_the_strict_checker() {
        let uri = "file:///distribution-example.axiom";
        let doc = parse_source_strict(Source {
            uri: uri.into(),
            group: None,
            text: "Probability = Number & 0..1\nDist dieRoll {\n    Outcomes = {hit, miss}\n    hit: Probability = 0.25\n    miss: Probability = 0.75\n}\n".into(),
        });
        let analysis = crate::analysis::analyze_documents_strict(vec![doc]);
        assert!(
            analysis.findings[uri].is_empty(),
            "{:?}",
            analysis.findings[uri]
        );
    }

    #[test]
    fn rejects_close_but_not_exact_sum() {
        assert_eq!(
            check(
                "Dist roll {
    a: Probability = 0.000000000000000001
    b: Probability = 1
}"
            ),
            ["distribution-total"]
        );
        assert_eq!(check("Dist roll {}"), ["distribution-total"]);
    }

    #[test]
    fn rejects_duplicate_missing_and_unexpected_outcomes() {
        assert_eq!(
            check(
                "Dist roll {
    Outcomes = {a, b}
    a: Probability = 0.5
    a: Probability = 0.5
    c: Probability = 0.5
}"
            ),
            [
                "distribution-duplicate",
                "distribution-unexpected-outcome",
                "distribution-missing-outcome"
            ]
        );
    }

    #[test]
    fn rejects_invalid_weights_without_misleading_total() {
        assert_eq!(
            check(
                "Dist roll {
    a: Probability = 1.01
    b: Probability = 0.0000000000000000001
    c: Probability = 1e-1
}"
            ),
            [
                "distribution-probability",
                "distribution-probability",
                "distribution-probability"
            ]
        );
    }

    #[test]
    fn does_not_interpret_plain_instances_or_fields_of_other_types() {
        assert!(check(
            "Dist placeholder
Color palette {
    red: Probability = 0.2
}"
        )
        .is_empty());
    }
}
