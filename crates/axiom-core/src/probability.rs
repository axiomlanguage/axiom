//! The parser supplies scoped Dist bodies. Axiom checks the rows and coverage.
use crate::distribution_reader::{self as rules, Open, Storage};
use crate::model::{DocumentModel, Finding, Token};
use std::cell::RefCell;
use std::collections::BTreeMap;

struct Table<'a> {
    name: &'a Token,
    tokens: &'a [Token],
    marks: RefCell<BTreeMap<&'a str, [i64; 2]>>,
    issues: RefCell<Vec<Finding>>,
}

impl Storage for () {}
impl Open for Table<'_> {
    fn table_text<E: Storage>(&self, i: i64, kind: bool, _: &mut E) -> String {
        let t = &self.tokens[i as usize - 1];
        if kind {
            t.kind.clone()
        } else {
            t.text.clone()
        }
    }

    fn table_mark<E: Storage>(&self, i: i64, declared: bool, value: i64, _: &mut E) -> i64 {
        let name = &self.tokens[i as usize - 1].text;
        let mut marks = self.marks.borrow_mut();
        let pair = marks.entry(name).or_default();
        std::mem::replace(&mut pair[usize::from(!declared)], value)
    }

    fn table_issue<E: Storage>(&self, i: i64, code: String, message: String, _: &mut E) -> i64 {
        let t = if i == 0 {
            self.name
        } else {
            &self.tokens[i as usize - 1]
        };
        self.issues.borrow_mut().push(Finding {
            start: t.start,
            end: t.end,
            code,
            message,
            severity: "error".into(),
        });
        0
    }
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
        let table = Table {
            name,
            tokens: &doc.tokens[body_start..body_end],
            marks: RefCell::default(),
            issues: RefCell::default(),
        };
        let state = rules::table_rows(table.tokens.len() as i64 + 1, &mut (), &table);
        let mut covered = true;
        if state.declared != 0 {
            for missing in [false, true] {
                for (&key, &[expected, supplied]) in table.marks.borrow().iter() {
                    if (supplied == 0) == missing {
                        covered &= rules::table_coverage(
                            state.clone(),
                            key.into(),
                            expected,
                            supplied,
                            &mut (),
                            &table,
                        );
                    }
                }
            }
        }
        rules::table_total(state, covered, &mut (), &table);
        result.extend(table.issues.into_inner());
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
    fn obsolete_outcome_marks_cannot_enter_a_later_set() {
        assert_eq!(
            check("Dist draw { Outcomes = {old,old}, old: Probability = 1, Outcomes = {new} }"),
            [
                "distribution-outcomes",
                "distribution-unexpected-outcome",
                "distribution-missing-outcome"
            ]
        );
        assert_eq!(
            check("Dist draw { a: Probability = 0, Outcomes = {a}, Outcomes = {b} }"),
            ["distribution-outcomes"]
        );
    }

    #[test]
    fn decimal_units_never_round_or_wrap() {
        assert_eq!(
            rules::probability_units("0001.0000000000000000000000".into()),
            1_000_000_000_000_000_000
        );
        assert_eq!(
            rules::probability_units("0.0000000000000000010000".into()),
            1
        );
        for bad in [
            "1.1",
            "00.0000000000000000001",
            "10",
            "1e0",
            ".2",
            "",
            "1..0",
        ] {
            assert_eq!(rules::probability_units(bad.into()), -1);
        }
        assert_eq!(rules::probability_units("9".repeat(50000)), -1);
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
