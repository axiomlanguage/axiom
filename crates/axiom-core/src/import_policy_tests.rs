use crate::{analysis::analyze, generate::generate, model::Source};

fn source(name: &str, text: &str) -> Source {
    Source {
        uri: format!("file:///workspace/{name}"),
        text: text.into(),
        group: Some("workspace".into()),
    }
}

fn generated_policy(file: &str, input: &str, output: &str) {
    let policy = source(file, input);
    let uri = policy.uri.clone();
    let generated = generate(&analyze(vec![policy]), &uri, "rust").unwrap();
    assert!(generated.notes.is_empty(), "{:?}", generated.notes);
    assert_eq!(
        generated.text, output,
        "Regenerate with axiom gen <path-to>/{file} --to rust"
    );
}

#[test]
fn generated_implementation_policy_matches_its_axiom_source() {
    generated_policy(
        "implementation-policy.axiom",
        include_str!("../../../src/implementation-policy.axiom"),
        include_str!("implementation_policy.rs"),
    );
}

#[test]
fn generated_import_policy_matches_its_axiom_source() {
    generated_policy(
        "import-policy.ax",
        include_str!("../../../compiler/import-policy.ax"),
        include_str!("import_policy.rs"),
    );
}

#[test]
fn generated_diagnostic_policy_matches_its_axiom_source() {
    generated_policy(
        "diagnostic-policy.ax",
        include_str!("../../../compiler/diagnostic-policy.ax"),
        include_str!("diagnostic_policy.rs"),
    );
}

#[test]
fn import_problems_precede_collisions_and_keep_their_own_spans() {
    let text = concat!(
        "// 🐝\n",
        "import { Lost as Alias } from './known.ax'\n",
        "import { Other as Alias } from './missing.ax'\n",
        "import { Secret as Local } from './draft.ax'\n",
        "Local\n",
    );
    let a = analyze(vec![
        source("app.ax", text),
        source("known.ax", "Known\n"),
        source("draft.ax", "@draft\nSecret\n"),
    ]);
    let app = &a.documents[0];
    let findings = a.import_findings(app);
    let expected = [
        (
            "missing-import-name",
            "Lost",
            "Missing imported name: Lost in ./known.ax",
        ),
        (
            "missing-import",
            "./missing.ax",
            "Import file is unavailable in this workspace: ./missing.ax",
        ),
        (
            "unvalidated-import",
            "./draft.ax",
            "Imported Axiom file is in @draft mode; its names cannot be checked: ./draft.ax",
        ),
        (
            "ambiguous-import",
            "Alias",
            "Ambiguous import binding: Alias; use a distinct alias.",
        ),
        (
            "ambiguous-import",
            "Alias",
            "Ambiguous import binding: Alias; use a distinct alias.",
        ),
        (
            "ambiguous-import",
            "Local",
            "Ambiguous import binding: Local; use a distinct alias.",
        ),
    ];
    assert_eq!(findings.len(), expected.len());
    let units: Vec<_> = text.encode_utf16().collect();
    for (f, (code, name, message)) in findings.iter().zip(expected) {
        assert_eq!(f.code, code);
        assert_eq!(
            &units[f.start..f.end],
            name.encode_utf16().collect::<Vec<_>>()
        );
        assert_eq!(f.message, message);
        assert_eq!(f.severity, "information");
    }
    assert!(findings[3].start < findings[4].start);
}

#[test]
fn group_visibility_and_document_forms_control_export_diagnostics() {
    let mut private = source("private.ax", "Hidden\n");
    private.group = Some("other".into());
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import { Hidden } from './private.ax'\n",
                "import { Missing } from './guide.md'\n",
                "import Whole from './known.ax'\n",
                "import Guide from './guide.md'\n",
                "import { Known as Visible } from './known.ax'\n",
                "import * as Read from './known.ax'\n",
            ),
        ),
        private,
        source("guide.md", "# Guide\n"),
        source("known.ax", "Known\n"),
    ]);
    let app = &a.documents[0];
    let findings = a.import_findings(app);
    assert_eq!(
        findings.iter().map(|f| f.code.as_str()).collect::<Vec<_>>(),
        [
            "missing-import",
            "document-import-form",
            "document-import-form"
        ]
    );
    for (index, f) in findings.iter().enumerate().skip(1) {
        let import = &app.imports[index];
        assert_eq!((f.start, f.end), (import.start, import.end));
    }
}
