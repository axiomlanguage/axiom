//! Every statement of a file as an operation, in the order of the text
//! (docs/sketch/49-operations.axiom).
//!
//! Reading a file is a flow: it brings names in, declares sets, makes
//! instances, gives fields their values, says what is now and what shall be.
//! Each statement is one operation, and it happens in the box of the
//! instance it is written in, the box of the architecture diagram
//! (hierarchy.rs). Nothing written is left out: a line that is no
//! declaration and no import is an operation of kind `text` (or the word it
//! starts with, such as `show` or `rule`) that shows what is written.
//! Passive: nothing is run.
use crate::hierarchy::Link;
use crate::model::{Declaration, DocumentModel, Token};
use crate::syntax::utf16_slice;
use std::collections::HashMap;

/// The words a statement can start with that declare nothing of their own.
const WORDS: &[&str] = &[
    "show", "rule", "open", "todo", "doc", "draft", "deny", "allow",
];

/// How much of a value an operation shows; the whole stays in the text.
const SHOWN: usize = 72;

axiom_records!(operations);

/// The operations of `model`. `ids` gives the box of every instance the
/// architecture diagram drew, `links` the fields that name one.
pub(crate) fn operations(
    model: &DocumentModel,
    ids: &HashMap<(String, usize), String>,
    links: &[Link],
) -> Vec<Operation> {
    let uri = &model.source.uri;
    let text = &model.source.text;
    let mut out = vec![];
    // What the operations cover: the rest of the file is text.
    let mut covered: Vec<(usize, usize)> = vec![];
    for (index, import) in model.imports.iter().enumerate() {
        out.push(Operation {
            id: format!("import:{index}"),
            kind: "import".into(),
            name: import
                .bindings
                .iter()
                .map(|b| b.local.clone())
                .collect::<Vec<_>>()
                .join(", "),
            detail: import.specifier.clone().unwrap_or_default(),
            start: import.start,
            end: import.end,
            inside: None,
            reads: vec![],
            flow: None,
        });
        covered.push((import.start, import.end));
    }
    let mut declarations: Vec<&Declaration> = model
        .declarations
        .iter()
        .filter(|d| &d.uri == uri)
        .collect();
    declarations.sort_by_key(|d| d.start);
    // The operation of each block, by the path its scope has.
    let mut blocks: HashMap<Vec<String>, (String, String)> = HashMap::new();
    let mut taken: HashMap<String, usize> = HashMap::new();
    for d in declarations {
        let end = model
            .regions
            .iter()
            .filter(|r| r.scope == d.path)
            .map(|r| r.end)
            .chain(
                [&d.annotation, &d.value]
                    .into_iter()
                    .flatten()
                    .filter_map(|t| t.last())
                    .map(|t| t.end),
            )
            .fold(d.end, usize::max);
        // A block ends with its brace, which its region leaves out.
        let end = match model
            .tokens
            .iter()
            .find(|t| t.start >= end && t.kind != "newline" && t.kind != "comment")
        {
            Some(t) if t.text == "}" && model.regions.iter().any(|r| r.scope == d.path) => t.end,
            _ => end,
        };
        let holder = blocks.get(&d.scope).cloned();
        let typed = written(text, d.annotation.as_deref());
        let kind = match d.kind.as_str() {
            "value" if holder.as_ref().is_some_and(|(_, k)| k == "set") => "field".to_string(),
            // `rule "…"` reads as an instance of `rule`: it says a rule.
            "instance" if WORDS.contains(&typed.as_str()) => typed.clone(),
            other => other.to_string(),
        };
        let mut id = match ids.get(&(uri.clone(), d.start)) {
            Some(box_id) if kind == "instance" => box_id.clone(),
            _ => format!("{kind}:{}", d.path.join(".")),
        };
        let seen = taken.entry(id.clone()).or_default();
        *seen += 1;
        if *seen > 1 {
            id = format!("{id}#{seen}");
        }
        let body = d
            .value
            .as_deref()
            .and_then(|v| v.iter().find(|t| t.kind != "newline"))
            .is_some_and(|t| t.text == "{");
        let detail = match kind.as_str() {
            "function" => written(text, d.annotation.as_deref()),
            "value" | "field" => {
                let typed = written(text, d.annotation.as_deref());
                let value = written(text, d.value.as_deref());
                match (typed.is_empty(), value.is_empty()) {
                    (false, false) => format!(": {typed} = {value}"),
                    (false, true) => format!(": {typed}"),
                    (true, false) => format!("= {value}"),
                    (true, true) => String::new(),
                }
            }
            _ if body => written(text, d.annotation.as_deref()),
            _ => {
                let typed = written(text, d.annotation.as_deref());
                let value = written(text, d.value.as_deref());
                [typed, value]
                    .into_iter()
                    .filter(|s| !s.is_empty())
                    .collect::<Vec<_>>()
                    .join(" = ")
            }
        };
        let reads = match d.value.as_deref() {
            Some([first, .., last]) | Some([first @ last]) => {
                let mut found: Vec<String> = vec![];
                for link in links
                    .iter()
                    .filter(|l| &l.uri == uri && l.at.start >= first.start && l.at.end <= last.end)
                {
                    if !found.contains(&link.to) {
                        found.push(link.to.clone());
                    }
                }
                found
            }
            _ => vec![],
        };
        blocks.insert(d.path.clone(), (id.clone(), kind.clone()));
        // A statement starts where its line does: `Host qa_pc` at `Host`.
        let start = head(model, d.start);
        if d.scope.is_empty() {
            covered.push((start, end));
        }
        out.push(Operation {
            id,
            flow: (kind == "function" && body).then(|| d.path.join(".")),
            kind,
            name: d.name.clone(),
            detail: cut(&detail),
            start,
            end,
            inside: holder.map(|(id, _)| id),
            reads,
        });
    }
    out.extend(lines(model, &covered));
    out.sort_by_key(|o| o.start);
    out
}

/// Where the statement of a name begins: behind the line break, the brace
/// or the comma before it.
fn head(model: &DocumentModel, at: usize) -> usize {
    model
        .tokens
        .iter()
        .take_while(|t| t.end <= at)
        .filter(|t| t.kind != "comment")
        .fold(at, |start, t| {
            if t.kind == "newline" || ["{", ",", ";"].contains(&t.text.as_str()) {
                at
            } else {
                start.min(t.start)
            }
        })
}

/// The statements at the top of the file that no operation covers, one per
/// line: `show Host = Boxes`, `rule "…"`, `@draft`.
fn lines(model: &DocumentModel, covered: &[(usize, usize)]) -> Vec<Operation> {
    let free: Vec<&Token> = model
        .tokens
        .iter()
        .filter(|t| t.kind != "comment")
        .filter(|t| !covered.iter().any(|(a, b)| *a <= t.start && t.end <= *b))
        .collect();
    let mut out = vec![];
    let mut line: Vec<&Token> = vec![];
    let mut depth = 0i32;
    let mut flush = |line: &mut Vec<&Token>| {
        if let (Some(first), Some(last)) = (line.first(), line.last()) {
            let word = first.text.trim_start_matches('@');
            let kind = if WORDS.contains(&word) { word } else { "text" };
            let rest = &line[if kind == "text" { 0 } else { 1 }..];
            out.push(Operation {
                id: format!("{kind}@{}", first.start),
                kind: kind.into(),
                name: if kind == "text" {
                    String::new()
                } else {
                    first.text.clone()
                },
                detail: cut(&written(
                    &model.source.text,
                    Some(&rest.iter().map(|t| (*t).clone()).collect::<Vec<_>>()),
                )),
                start: first.start,
                end: last.end,
                inside: None,
                reads: vec![],
                flow: None,
            });
        }
        line.clear();
    };
    for t in free {
        if t.kind == "newline" {
            if depth <= 0 {
                flush(&mut line);
            }
            continue;
        }
        match t.text.as_str() {
            "{" | "(" | "[" => depth += 1,
            "}" | ")" | "]" => depth -= 1,
            _ => {}
        }
        line.push(t);
    }
    flush(&mut line);
    out
}

/// The tokens as they are written, on one line.
fn written(text: &str, tokens: Option<&[Token]>) -> String {
    let tokens: Vec<&Token> = tokens
        .unwrap_or_default()
        .iter()
        .filter(|t| t.kind != "newline" && t.kind != "comment")
        .collect();
    let (Some(first), Some(last)) = (tokens.first(), tokens.last()) else {
        return String::new();
    };
    utf16_slice(text, first.start, last.end)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn cut(text: &str) -> String {
    if text.chars().count() <= SHOWN {
        return text.to_string();
    }
    let mut short: String = text.chars().take(SHOWN - 1).collect();
    short.push('…');
    short
}

#[cfg(test)]
mod tests {
    use crate::analysis::analyze;
    use crate::hierarchy::hierarchy;
    use crate::model::Source;

    fn source(path: &str, text: &str) -> Source {
        Source {
            uri: format!("file:///m/{path}"),
            text: text.into(),
            group: None,
        }
    }

    fn row(o: &super::Operation) -> (String, String, String, Option<String>) {
        (
            o.kind.clone(),
            o.name.clone(),
            o.detail.clone(),
            o.inside.clone(),
        )
    }

    #[test]
    fn every_statement_is_an_operation_in_the_box_it_is_written_in() {
        let types = "Network\nHost {\n    hostname: Text\n    networks: List(Network)\n}\nDestination\nDestination Boxes {\n    Host = '<b>$name</b>'\n}\nshow Host = Boxes\nrule \"a host has a name\"\n";
        let hosts = "import { Host, Network } from \"./types.axiom\"\n\nNetwork tailnet\nHost qa_pc {\n    hostname = \"qa-pc\"\n    networks = [tailnet]\n}\n";
        let a = analyze(vec![
            source("types.axiom", types),
            source("hosts.axiom", hosts),
        ]);
        let ops = hierarchy(&a, "file:///m/hosts.axiom").operations;
        let rows: Vec<_> = ops.iter().map(row).collect();
        let s = |x: &str| x.to_string();
        assert_eq!(
            rows,
            vec![
                (s("import"), s("Host, Network"), s("./types.axiom"), None),
                (s("instance"), s("tailnet"), s("Network"), None),
                (s("instance"), s("qa_pc"), s("Host"), None),
                (
                    s("value"),
                    s("hostname"),
                    s("= \"qa-pc\""),
                    Some(s("qa_pc"))
                ),
                (
                    s("value"),
                    s("networks"),
                    s("= [tailnet]"),
                    Some(s("qa_pc"))
                ),
            ]
        );
        // The instance and its box are one; the value reads the box it names.
        assert_eq!(ops[2].id, "qa_pc");
        assert_eq!(ops[4].reads, ["tailnet"]);
        // A file of sets: a set holds its fields, and what declares nothing
        // is kept as it is written.
        let ops = hierarchy(&a, "file:///m/types.axiom").operations;
        let kinds: Vec<_> = ops
            .iter()
            .map(|o| (o.kind.as_str(), o.name.as_str()))
            .collect();
        assert_eq!(
            kinds,
            [
                ("set", "Network"),
                ("set", "Host"),
                ("field", "hostname"),
                ("field", "networks"),
                ("set", "Destination"),
                ("instance", "Boxes"),
                ("value", "Host"),
                ("show", "show"),
                ("rule", "a host has a name"),
            ]
        );
        assert_eq!(ops[2].inside.as_deref(), Some("set:Host"));
        assert_eq!(ops[2].detail, ": Text");
        assert_eq!(ops[7].detail, "Host = Boxes");
    }

    #[test]
    fn a_function_with_a_body_is_an_operation_with_its_workflow() {
        let text = "Order = {small, large}\nship: Order -> {sent} ! {}\nhandle: Order -> {sent} ! {} = {\n    order in Order => ship(order)\n}\nnow Order {\n}\n";
        let a = analyze(vec![source("a.axiom", text)]);
        let ops = hierarchy(&a, "file:///m/a.axiom").operations;
        let found: Vec<_> = ops
            .iter()
            .map(|o| (o.kind.as_str(), o.name.as_str(), o.flow.as_deref()))
            .collect();
        // `Order = {small, large}` is a value whose value is a set.
        assert_eq!(found[0], ("value", "Order", None));
        assert_eq!(found[1], ("function", "ship", None));
        assert_eq!(found[2], ("function", "handle", Some("handle")));
        assert_eq!(ops[2].detail, "Order -> {sent} ! {}");
        // The body is the workflow's, not more operations of the file.
        assert!(ops.iter().all(|o| o.kind != "text"), "{ops:?}");
        assert!(ops.iter().any(|o| o.kind == "now"), "{ops:?}");
    }

    #[test]
    fn an_empty_file_has_no_operations() {
        let a = analyze(vec![source("a.axiom", "// only a comment\n")]);
        assert!(hierarchy(&a, "file:///m/a.axiom").operations.is_empty());
    }
}
