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

#[test]
fn module_endings_and_capabilities_agree() {
    use crate::imports::{
        extension_form, file_use, is_file_scoped, relative_import, source_endings, FileEdit::*,
        FileRead::*, ModuleForm::*,
    };
    use crate::parser::{parse_source, parse_source_strict};

    assert_eq!(source_endings().collect::<Vec<_>>(), [".axiom", ".ax"]);
    for (ext, form, format) in [
        ("axiom", ScopedSource, None),
        ("ax", ScopedSource, None),
        ("pseudo", SharedSource, None),
        ("md", MarkdownText, Some("markdown")),
        ("mdx", MdxText, Some("mdx")),
        ("jsx", RendererText, Some("jsx")),
        ("mdxx", UnrelatedFile, None),
    ] {
        for spelling in [ext.to_owned(), ext.to_ascii_uppercase()] {
            let name = format!("part.v2.{spelling}");
            assert_eq!(extension_form(&spelling), form);
            assert_eq!(relative_import(&format!("./{name}")), form != UnrelatedFile);
            let model = parse_source(source(&name, ""));
            assert_eq!(
                is_file_scoped(&model),
                form == ScopedSource && spelling == ext
            );
            if let Some(kind) = format {
                for parse in [parse_source, parse_source_strict] {
                    let doc = parse(source(
                        &name,
                        "@draft\nimport Hidden from './unknown.ax'\n}}\n",
                    ));
                    assert_eq!(doc.document.unwrap().format, kind);
                    assert!(
                        doc.imports.is_empty() && doc.findings.is_empty() && doc.draft.is_none()
                    );
                }
            }
        }
        for anchors in [false, true] {
            for plain in [false, true] {
                let use_file = file_use(form, anchors, plain);
                let expected = match form {
                    ScopedSource => (CheckBody, StoredForm),
                    SharedSource => (CheckBody, UnchangedText),
                    MarkdownText | MdxText => (OpaqueText, UnchangedText),
                    RendererText => (AnchorsAndModule, NoWrite),
                    UnrelatedFile => (
                        if anchors { AnchorsOnly } else { SkipFile },
                        if plain { UnchangedText } else { NoWrite },
                    ),
                };
                assert_eq!((use_file.reading, use_file.editing), expected);
            }
        }
    }
    for path in [
        "name.ax",
        ".ax",
        "./dir\\name.ax",
        "./a\nb.md",
        "./a.ax?x",
        "./x.jsx.bak",
    ] {
        assert!(!relative_import(path), "{path:?}");
    }
}
