use axiom_core::{
    analysis::{analyze, Analysis},
    artifact,
    model::Source,
    preview,
};
const URI: &str = "file:///one.axiom";
fn program(text: &str) -> Analysis {
    analyze(vec![Source {
        uri: URI.into(),
        text: text.into(),
        group: None,
    }])
}
fn output(a: &Analysis, name: &str) -> String {
    preview::render_shown(a, URI, Some(name)).unwrap().text
}
#[test]
fn primitive_calls_need_no_import() {
    let a=program("size: Number = 11\nx: Artifact = size.build()\ny: Artifact = size.render()\nz: Artifact = build(size)\n");
    assert!(a.findings[URI].is_empty(), "{:?}", a.findings[URI]);
    for name in ["x", "y", "z", "size"] {
        assert_eq!(output(&a, name), "AX1 text\n11\n");
    }
}
#[test]
fn typed_builder_is_called_by_both_spellings() {
    let a=program("Boxed { width: Number }\nBoxed item { width = 31 }\nrender: Boxed -> Artifact ! {} = { d in Boxed => { return Artifact { kind = text, content = \"width $d.width\" } } }\nmade: Artifact = item.build()\n");
    assert!(a.findings[URI].is_empty(), "{:?}", a.findings[URI]);
    assert_eq!(output(&a, "item"), "AX1 text\nwidth 31\n");
    assert_eq!(output(&a, "made"), output(&a, "item"));
}
#[test]
fn every_declaration_can_be_addressed() {
    let a=program("Point { x: Number }\nPoint here { x = 3 }\ninc: Number -> Number ! {} = { n in Number => n + 1 }\n");
    assert!(output(&a, "here").starts_with("AX1 architecture\n"));
    assert!(output(&a, "Point").starts_with("AX1 structure\n"));
    assert!(output(&a, "inc").starts_with("AX1 workflow\n"));
    assert!(artifact::at(&a, URI, 999999).is_err());
}
#[test]
fn invalid_and_ambiguous_results_fail_closed() {
    let source = "Ticket { id: Number }\nTicket one { id = 4 }\n";
    let valid="build: Ticket -> Artifact ! {} = { t in Ticket => { return Artifact { kind = text, content = \"ok\" } } }\n";
    for method in [
        valid.replace("text", "nonsense"),
        valid.replace("! {}", "! {Files}"),
        format!("{valid}{}", valid.replace("build", "render")),
    ] {
        let a = program(&format!("{source}{method}"));
        assert!(
            preview::render_shown(&a, URI, Some("one")).is_err(),
            "{method}"
        );
    }
}
#[test]
fn unknown_receivers_are_still_reported() {
    let a = program("x: Artifact = missing.build()\n");
    assert!(a.findings[URI]
        .iter()
        .any(|f| f.code == "missing-reference"));
}

#[test]
fn direct_results_need_no_import_or_envelope() {
    for (source, kind, detail) in [
        (include_str!("../../../examples/render/dial.axiom"), "model","radius = 28"),
        (include_str!("../../../examples/render/reading.axiom"), "ui","Level: 42%"),
        ("Reading { n: Number }\nReading sample { n = 17 }\nrender: Reading -> Text ! {} = { r in Reading => \"N: $r.n\" }","text","N: 17")
    ] {
        let a=program(source);
        assert!(a.findings[URI].is_empty(),"{:?}",a.findings[URI]);
        let targets=artifact::targets(&a,URI);
        assert_eq!(targets.len(),1);
        let product=artifact::at(&a,URI,targets[0].at).unwrap();
        assert_eq!(product.kind,kind);
        assert!(product.content.contains(detail),"{}",product.content);
        if kind=="model"{assert!(product.geometry.unwrap().solids.iter().any(|s|s.tree.is_some()))}
        if kind == "ui" {
            let html = product.preview.unwrap().embed.unwrap().shown.unwrap();
            assert!(html.contains(detail));
            assert!(html.contains("progressbar") && html.contains("aria-valuenow=\"42\""));
        }
    }
}

fn build_sample(source: &str) -> Result<artifact::Artifact, String> {
    let a = program(source);
    let at = source.find("sample").unwrap();
    artifact::at(&a, URI, at)
}

#[test]
fn direct_constructors_preserve_labels_fields_and_geometry() {
    let base = include_str!("../../../examples/render/reading.axiom");
    let short = r#"Progress("Output", r.amount)"#;
    for prefix in ["", "import { Progress } from \"axiom:ui\"\n"] {
        let page = format!("{prefix}{base}");
        let braced =
            build_sample(&page.replace(short, r#"Progress "Output" { value = r.amount }"#))
                .unwrap();
        for call in [short, r#"Progress("Output", value: r.amount)"#] {
            let product = build_sample(&page.replace(short, call)).unwrap();
            assert_eq!(product.content, braced.content);
            assert_eq!(product.event_source, braced.event_source);
            let html = product.preview.unwrap().embed.unwrap().shown.unwrap();
            assert!(
                html.contains("Output") && html.contains("aria-valuenow=\"42\""),
                "{html}"
            );
        }
    }
    let dial = include_str!("../../../examples/render/dial.axiom").replace("wheel", "sample");
    let reference = build_sample(&dial.replace(
        "Cylinder(d.radius, 6)",
        "Cylinder { radius = d.radius, high = 6 }",
    ))
    .unwrap();
    for call in [
        "Cylinder(d.radius, 6)",
        "Cylinder(high: 6, radius: d.radius)",
    ] {
        let result = build_sample(&dial.replace("Cylinder(d.radius, 6)", call)).unwrap();
        let geometry = result.geometry.unwrap();
        let body = &geometry.solids[0];
        assert!(body.tree.is_some());
        assert_eq!(
            body.tree,
            reference.geometry.as_ref().unwrap().solids[0].tree
        );
    }
}

#[test]
fn invalid_direct_arguments_never_produce_a_preview() {
    let page = include_str!("../../../examples/render/reading.axiom");
    for args in [
        "1, tone: accent",
        "value: 1, 2",
        "value: 1, value: 2",
        "value:",
        "unknown: 1",
        "1, 2, 3, 4",
        "101",
        "true",
    ] {
        let source = page.replace("r.amount)", &format!("{args})"));
        assert!(build_sample(&source).is_err(), "{args}");
    }
    let dial = include_str!("../../../examples/render/dial.axiom").replace("wheel", "sample");
    for args in ["1", "0, 2", "true, 2", "1, 2, 3, 4, 5, 6, 7, 8, 9"] {
        assert!(
            build_sample(&dial.replace("d.radius, 6", args)).is_err(),
            "{args}"
        );
    }
}

#[test]
fn declared_functions_win_over_implicit_components() {
    let source = r#"Reading { amount: Number }
Reading sample { amount = 42 }
Progress: Number -> Label ! {} = { n => Label "Local $n" }
render: Reading -> Column ! {} = { r => Column { Progress(r.amount) } }
"#;
    let page = build_sample(source).unwrap();
    assert!(page.content.contains("Local 42"), "{}", page.content);
    assert!(!page.content.contains("Progress"));
}

#[test]
fn target_selection_keeps_diagnostics_and_first_representatives() {
    let targets = |text| {
        let a = program(text);
        artifact::targets(&a, URI)
            .into_iter()
            .map(|t| t.name)
            .collect::<Vec<_>>()
    };
    assert_eq!(targets("A\nB\n"), ["B"]);
    assert_eq!(
        targets("A\nx: Integer = 1\ny: Integer = 2\nB\n"),
        ["x", "y"]
    );
    let source = "Ticket { id: Integer }\nTicket one { id = 1 }\nTicket two { id = 2 }\nCard { n: Integer }\nCard a { n = 3 }\nCard b { n = 4 }\n";
    assert_eq!(targets(source), ["one"]);
    let invalid = format!("{source}build: Ticket -> Text ! {{Files}} = {{ t => \"blocked\" }}\n");
    assert_eq!(targets(&invalid), ["one", "two", "a"]);
    let a = program(&invalid);
    for target in artifact::targets(&a, URI).into_iter().take(2) {
        assert!(artifact::at(&a, URI, target.at)
            .err()
            .unwrap()
            .contains("pure body"));
    }
}
