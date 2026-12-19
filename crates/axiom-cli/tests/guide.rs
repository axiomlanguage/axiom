use std::collections::BTreeSet;
use std::process::{Command, Output};

fn run(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_axiom"))
        .arg("guide")
        .args(args)
        .output()
        .unwrap()
}

fn guide(args: &[&str]) -> String {
    let output = run(args);
    assert!(output.status.success(), "{args:?}: {:?}", output.stderr);
    assert!(output.stderr.is_empty());
    String::from_utf8(output.stdout).unwrap()
}

#[test]
fn offline_guides_have_both_skills_and_the_model_is_source() {
    assert_eq!(guide(&[]), guide(&["overview"]));
    assert_eq!(guide(&["axiom"]), guide(&[]));
    assert!(guide(&[]).starts_with("# Axiom authoring"));
    let method = include_str!("../../../skills/problem-model/SKILL.md");
    assert_eq!(
        guide(&["problem-model"]),
        method.split_once("\n---\n").unwrap().1.trim_start()
    );
    assert_eq!(
        guide(&["model"]),
        include_str!("../../../skills/axiom/references/model.md")
    );
    assert_eq!(
        guide(&["problem-model.axiom"]),
        include_str!("../../../skills/problem-model/model.axiom")
    );
    let list = guide(&["--list"]);
    let parts: BTreeSet<_> = list.lines().collect();
    assert_eq!(parts.len(), list.lines().count());
    for name in [
        "overview",
        "model",
        "syntax",
        "modeling",
        "algorithms",
        "support",
        "workflow",
        "problem-model",
        "problem-model.axiom",
        "assets/algorithms/save.axiom",
    ] {
        assert!(parts.contains(name), "{name}");
    }
    for args in [
        &["missing"][..],
        &["model", "extra"],
        &["../README.md"],
        &[""],
    ] {
        let error = run(args);
        assert_eq!(error.status.code(), Some(2));
        assert!(error.stdout.is_empty());
        assert!(!error.stderr.is_empty());
    }
}

#[cfg(unix)]
#[test]
fn both_mcp_forms_advertise_and_deliver_the_offline_parts() {
    use axiom_cli::mcp::{answer, Form};
    use serde_json::{json, Value};
    let list = guide(&["--list"]);
    let mut names: Vec<_> = list.lines().collect();
    names.push("axiom");
    for form in [Form::Opened, Form::Alone] {
        let ask = |method: &str, params: Value| {
            let response = answer(
                &json!({"jsonrpc":"2.0","id":1,"method":method,"params":params}),
                form,
            )
            .unwrap();
            assert!(response.get("error").is_none(), "{response}");
            response["result"].clone()
        };
        let tools = ask("tools/list", json!({}));
        let tool = tools["tools"]
            .as_array()
            .unwrap()
            .iter()
            .find(|t| t["name"] == "axiom_guide")
            .unwrap();
        assert_eq!(
            tool["inputSchema"]["properties"]["part"]["enum"],
            json!(names)
        );
        let call = |arguments: Value| {
            ask(
                "tools/call",
                json!({"name":"axiom_guide","arguments":arguments}),
            )
        };
        assert_eq!(call(json!({})), call(json!({"part":"overview"})));
        for name in &names {
            let result = call(json!({"part":name}));
            let text = result["content"][0]["text"].as_str().unwrap();
            let original = guide(&[name]);
            assert!(!original.is_empty());
            if name.starts_with("assets/") || name.ends_with(".axiom") {
                assert_eq!(text, original);
            } else {
                assert!(text.ends_with(&original), "{name}");
            }
        }
        for args in [
            json!({"part":false}),
            json!({"part":null}),
            json!({"part":"unknown"}),
            json!({"path":"file"}),
            json!([]),
        ] {
            assert_eq!(call(args)["isError"], true);
        }
    }
}
