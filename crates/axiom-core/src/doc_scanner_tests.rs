use crate::{
    analysis::analyze, bridge::dispatch, generate::generate, model::Source, syntax::doc_references,
};
use serde_json::json;

fn source(name: &str, text: &str) -> Source {
    Source {
        uri: format!("file:///workspace/{name}"),
        text: text.into(),
        group: Some("workspace".into()),
    }
}

// Extract only the snapshot operations, exactly as generate-reader.sh does.
fn check_reader(
    reader: Source,
    name: &str,
    body: &str,
    extra: impl IntoIterator<Item = Source>,
    operations: &[&str],
    expected: &str,
) {
    let mut input = String::new();
    for line in body.lines() {
        if line.starts_with("import { Terminal }")
            || line.starts_with("import { Storage }")
            || line.starts_with("import { NameLink }")
            || line.starts_with("import { WalkScope, WrittenFields }")
            || line.starts_with("import { ClauseNames, ClauseLeaf, ClauseFrame }")
        {
            input.push_str(line);
        } else if let Some(signature) = line.strip_suffix(" = {").filter(|s| {
            s.starts_with("doc")
                || s.starts_with("lookup")
                || s.starts_with("decl")
                || s.starts_with("layout")
                || s.starts_with("clause")
                || s.starts_with("body")
                || s.starts_with("domain")
        }) {
            input.push_str(signature);
        } else {
            continue;
        }
        input.push('\n');
    }
    let uri = reader.uri.clone();
    let mut sources = vec![
        reader,
        source(name, &input),
        source("host.ax", include_str!("../../../compiler/host.ax")),
    ];
    sources.extend(extra);
    let generated = generate(&analyze(sources), &uri, "rust").unwrap();
    let mut notes: Vec<_> = generated.notes.iter().map(|n| n.message.as_str()).collect();
    notes.sort_unstable();
    let mut permitted = vec![
        "open: Storage (in host.ax)".to_owned(),
        "open: Terminal (in effects.axiom)".to_owned(),
    ];
    permitted.extend(
        operations
            .iter()
            .map(|op| format!("open: {op} (in {name})")),
    );
    permitted.sort_unstable();
    assert_eq!(notes, permitted);
    assert_eq!(
        generated.text, expected,
        "Regenerate with compiler/generate-reader.sh for {uri}"
    );
}

#[test]
fn generated_number_grid_matches_its_axiom_source() {
    let grid = source(
        "number-grid.ax",
        include_str!("../../../compiler/number-grid.ax"),
    );
    let uri = grid.uri.clone();
    let generated = generate(&analyze(vec![grid]), &uri, "rust").unwrap();
    assert!(generated.notes.is_empty());
    assert_eq!(generated.text, include_str!("number_grid.rs"));
}

#[test]
fn signed_progression_intersections_match_direct_membership() {
    use crate::number_grid::{grid_first, grid_meet, grid_product, NumberGrid};
    let range = |low, stride| NumberGrid {
        edges: 3,
        low,
        high: 10,
        stride,
        origin: low,
        unit: 1,
    };
    let includes = |g: &NumberGrid, n: i64| {
        g.edges < 4 && g.low <= n && n <= g.high && (n - g.origin).rem_euclid(g.stride) == 0
    };
    // An independent oracle for small inputs. Only the test enumerates members.
    for a in (-6..=6).flat_map(|low| (1..=9).map(move |step| range(low, step))) {
        for b in (-6..=6).flat_map(|low| (1..=9).map(move |step| range(low, step))) {
            let both = grid_meet(a.clone(), b.clone());
            assert_eq!(both.unit, 1);
            let expected = |n: &i64| includes(&a, *n) && includes(&b, *n);
            assert_eq!(
                (-7..=11).find(expected),
                (both.edges < 4).then(|| grid_first(both.clone()))
            );
            for n in -7..=11 {
                assert_eq!(includes(&both, n), expected(&n), "{a:?} & {b:?} at {n}");
            }
        }
    }
    let m = i64::MAX;
    for (x, y) in [(m - 1, m - 1), (m / 2, 13), (0, m - 1)] {
        assert_eq!(
            grid_product(x, y, m) as i128,
            (x as i128 * y as i128) % m as i128
        );
    }
    let too_wide = grid_meet(range(0, m), range(0, m - 1));
    assert_eq!(too_wide.unit, 0);
}

#[test]
fn generated_doc_scanner_matches_its_axiom_source() {
    check_reader(
        source(
            "source-scanner.ax",
            include_str!("../../../compiler/source-scanner.ax"),
        ),
        "doc-input.ax",
        include_str!("../../../compiler/doc-input.ax"),
        [
            source(
                "doc-scanner.ax",
                include_str!("../../../compiler/doc-scanner.ax"),
            ),
            source(
                "unicode-ranges.ax",
                include_str!("../../../compiler/unicode-ranges.ax"),
            ),
            source(
                "unicode-lookup.ax",
                include_str!("../../../compiler/unicode-lookup.ax"),
            ),
            source(
                "snippet-svg.ax",
                include_str!("../../../compiler/snippet-svg.ax"),
            ),
        ],
        &[
            "docBlank",
            "docByte",
            "docMatch",
            "docNameWidth",
            "docSpace",
            "docWidth",
        ],
        include_str!("doc_scanner.rs"),
    );
}

#[test]
fn generated_domain_reader_matches_its_axiom_source() {
    check_reader(
        source(
            "domain-reader.ax",
            include_str!("../../../compiler/domain-reader.ax"),
        ),
        "domain-input.ax",
        include_str!("../../../compiler/domain-input.ax"),
        [],
        &[
            "domainKind",
            "domainBy",
            "domainTight",
            "domainCredit",
            "domainSave",
            "domainSlot",
            "domainList",
            "domainItem",
            "domainForeign",
            "domainAlias",
            "domainRange",
            "domainApply",
            "domainPair",
        ],
        include_str!("domain_reader.rs"),
    );
}

#[test]
fn generated_body_reader_matches_its_axiom_source() {
    check_reader(
        source(
            "body-reader.ax",
            include_str!("../../../compiler/body-reader.ax"),
        ),
        "body-input.ax",
        include_str!("../../../compiler/body-input.ax"),
        [
            source(
                "expression-order.ax",
                include_str!("../../../compiler/expression-order.ax"),
            ),
            source(
                "body-types.ax",
                include_str!("../../../compiler/body-types.ax"),
            ),
        ],
        &[
            "bodyKind",
            "bodyNext",
            "bodyTouch",
            "bodyBack",
            "bodyMate",
            "bodyWord",
            "bodyNumber",
            "bodyOperator",
        ],
        include_str!("body_reader.rs"),
    );
}

#[test]
fn generated_import_reader_matches_its_axiom_source() {
    check_reader(
        source(
            "import-reader.ax",
            include_str!("../../../compiler/import-reader.ax"),
        ),
        "import-input.ax",
        include_str!("../../../compiler/import-input.ax"),
        Some(source(
            "import-types.ax",
            include_str!("../../../compiler/import-types.ax"),
        )),
        &[
            "clauseKind",
            "clauseWord",
            "clauseNext",
            "clauseBack",
            "clauseClose",
            "clauseBreak",
            "clauseSame",
            "clauseSave",
            "clauseLoad",
            "clauseDecode",
            "clauseByte",
            "clauseDocument",
            "clauseDirectory",
            "clauseBegin",
            "clauseName",
            "clauseEnd",
            "clauseReset",
        ],
        include_str!("import_reader.rs"),
    );
}

#[test]
fn generated_declaration_shapes_match_their_axiom_source() {
    check_reader(
        source(
            "document-walk.ax",
            include_str!("../../../compiler/document-walk.ax"),
        ),
        "declaration-input.ax",
        include_str!("../../../compiler/declaration-input.ax"),
        [
            source(
                "declaration-types.ax",
                include_str!("../../../compiler/declaration-types.ax"),
            ),
            source(
                "declaration-shapes.ax",
                include_str!("../../../compiler/declaration-shapes.ax"),
            ),
        ],
        &[
            "declAfter",
            "declByte",
            "declWidth",
            "declFace",
            "declIs",
            "declKind",
            "declMember",
            "declNext",
            "declSelect",
            "declSkip",
            "declStep",
            "declTextSet",
            "declTouch",
            "declToken",
            "declClose",
            "declLine",
            "declUpper",
            "declTag",
            "declFrame",
            "declEnter",
            "declLeave",
            "declKnown",
            "declWrite",
            "declUse",
            "declDoc",
            "declImport",
            "declNotice",
            "declAngle",
        ],
        include_str!("declaration_shapes.rs"),
    );
}

#[test]
fn generated_layout_matches_its_axiom_source() {
    check_reader(
        source("layout.ax", include_str!("../../../compiler/layout.ax")),
        "format-input.ax",
        include_str!("../../../compiler/format-input.ax"),
        None,
        &["layoutByte", "layoutProtected", "layoutWrite"],
        include_str!("layout.rs"),
    );
}

#[test]
fn generated_resolution_matches_its_axiom_source() {
    check_reader(
        source(
            "resolution.ax",
            include_str!("../../../compiler/resolution.ax"),
        ),
        "resolution-input.ax",
        include_str!("../../../compiler/resolution-input.ax"),
        Some(source(
            "resolution-types.ax",
            include_str!("../../../compiler/resolution-types.ax"),
        )),
        &[
            "lookupBinding",
            "lookupCount",
            "lookupNext",
            "lookupOwner",
            "lookupParent",
            "lookupRank",
        ],
        include_str!("resolution.rs"),
    );
}

#[test]
fn editor_references_preserve_paths_and_utf16_ranges() {
    let text = concat!(
        "😀 $𐐀_Name.β².🍂 \\$Escaped $Math$ $$ $Formula $$\n",
        "[$Visible](outer(inner\\) $Hidden)) <!-- $Comment --> ",
        "<sCrIpT>$Hidden</SCRIPT> <pre>$Hidden</pre> ",
        "<Style>$Hidden</STYLE> <CODE>$Hidden</code>",
        "<code_block attr='>$Hidden'>$After</code_block>\n",
        "~~~lang\n$Hidden\n~~~~\u{feff}\n",
        "`` $Hidden ` $Hidden `` $Text ` $Final",
    );
    let actual = dispatch(json!({"op": "docReferences", "text": text, "base": 37})).unwrap();
    let expected: Vec<_> = ["𐐀_Name.β²", "Visible", "After", "Text", "Final"]
        .into_iter()
        .map(|name| {
            let at = text.find(&format!("${name}")).unwrap() + 1;
            let start = 37 + text[..at].encode_utf16().count();
            json!({
                "start": start, "end": start + name.encode_utf16().count(),
                "path": name.split('.').collect::<Vec<_>>()
            })
        })
        .collect();
    assert_eq!(actual, json!(expected));
}

#[test]
fn unfinished_tokens_and_unrepresentable_offsets_do_not_escape_the_input() {
    for suffix in [
        "$",
        "$$",
        "<",
        "</",
        "<code",
        "<!--",
        "](",
        "\\",
        "\u{1f41d}",
    ] {
        let refs = doc_references(&format!("$First. {suffix}"), 0);
        assert_eq!(refs.len(), 1, "{suffix}");
        assert_eq!((refs[0].start, refs[0].end), (1, 6));
    }
    assert!(doc_references("$A", usize::MAX).is_empty());
}

#[test]
fn a_backslash_has_the_rules_of_its_own_context() {
    use crate::doc_scanner::EscapeMode::*;
    use crate::syntax::unescape;

    let raw = r#"a\n\"\'\\\q🐝"#;
    assert_eq!(unescape(raw, SingleValue).unwrap(), "a\n\\\"'\\\\q🐝");
    assert_eq!(unescape(raw, SinglePath).unwrap(), r#"a\n"'\\q🐝"#);
    assert_eq!(unescape(raw, SingleAnchor).unwrap(), r#"a\n\"'\\q🐝"#);
    assert_eq!(unescape(raw, FolderWord).unwrap(), r#"a\n"\'\\q🐝"#);
    assert_eq!(unescape(raw, SingleConfig), None);
    assert_eq!(unescape("a\\n\\'", SingleConfig).unwrap(), "a\n'");
    assert_eq!(unescape("a\\", SingleConfig), None);
    assert_eq!(unescape("a\\", SingleValue).unwrap(), "a\\");
}

#[test]
#[cfg(not(target_arch = "wasm32"))]
fn all_utf16_units_remain_distinct_and_invalid_escapes_have_no_prefix() {
    use crate::analysis::canonical_json_string as canonical;

    for unit in 0..=0xffff {
        let input = format!("\"\\u{unit:04X}\"");
        let expected = match char::from_u32(unit) {
            Some(c) => serde_json::to_string(&c).unwrap(),
            None => format!("\"\\u{unit:04x}\""),
        };
        assert_eq!(canonical(&input).unwrap(), expected);
    }
    for bad in [
        r"\q",
        r"\u",
        r"\uD8",
        r"\u123",
        r"\uD800\uFFFX",
        "\\",
        "\t",
        "\"",
    ] {
        assert!(canonical(&format!("\"left🐝{bad}\"")).is_none());
    }
    assert_eq!(
        canonical(r#""\uD800\uD83D\uDC1D\uDC00""#).unwrap(),
        r#""\ud800🐝\udc00""#
    );
}
