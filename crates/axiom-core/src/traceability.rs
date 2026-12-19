//! Explicit implementation comments. No source execution or inferred obligations.
use crate::{
    analysis::Analysis,
    doc_scanner::{anchor_split, source_anchor},
    implementation_policy::{anchor_decision, anchor_file_allowed, AnchorFacts, AnchorFile},
    model::*,
    syntax::{SourceEffects, SourceInput},
};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ImplementationSource {
    pub uri: String,
    pub text: String,
    pub group: String,
}
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImplementationAnchor {
    pub start: usize,
    pub end: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target_span: Option<Span>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub specifier: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<Vec<String>>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ImplementationLink {
    pub source: ImplementationSource,
    pub anchor: ImplementationAnchor,
    pub target: Declaration,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TraceabilityAnalysis {
    pub links: Vec<ImplementationLink>,
    pub findings: BTreeMap<String, Vec<Finding>>,
}
fn utf16(s: &str) -> usize {
    crate::syntax::utf16_len(s)
}
pub fn parse_implementation_anchors(source: &ImplementationSource) -> Vec<ImplementationAnchor> {
    static SINGLE: std::sync::LazyLock<regex::Regex> =
        std::sync::LazyLock::new(|| regex::Regex::new(r"\\(['\\])").unwrap());
    if !source.text.contains("@axiom") && !source.text.contains("@nao") {
        return vec![];
    }
    let mut result = vec![];
    let mut offset = 0;
    for chunk in source.text.split_inclusive('\n') {
        let line = chunk.strip_suffix('\n').unwrap_or(chunk);
        let line = line.strip_suffix('\r').unwrap_or(line);
        let base = offset;
        offset += utf16(chunk);
        if !line.contains('@') {
            continue;
        }
        let span = source_anchor(0, line.len() as i64, &mut SourceEffects, &SourceInput(line));
        let Ok(marker) = usize::try_from(span.marker) else {
            continue;
        };
        let mut anchor = ImplementationAnchor {
            start: base + utf16(&line[..marker]),
            end: base + utf16(line),
            ..Default::default()
        };
        if let (Ok(left), Ok(right)) = (usize::try_from(span.left), usize::try_from(span.right)) {
            let content = &line[left + 1..right];
            let value = if line.as_bytes()[left] == b'"' {
                crate::analysis::canonical_json_string(&line[left..=right])
                    .and_then(|s| serde_json::from_str::<String>(&s).ok())
            } else {
                Some(SINGLE.replace_all(content, "$1").into_owned())
            };
            if let Some(target) = value {
                let start = base + utf16(&line[..left + 1]);
                anchor.target_span = Some(Span {
                    start,
                    end: start + utf16(content),
                });
                let split = anchor_split(
                    0,
                    target.len() as i64,
                    &mut SourceEffects,
                    &SourceInput(&target),
                );
                if let Ok(at) = usize::try_from(split) {
                    anchor.specifier = Some(target[..at].into());
                    anchor.path = Some(target[at + 1..].split('.').map(String::from).collect());
                }
                anchor.target = Some(target);
            }
        }
        result.push(anchor);
    }
    result
}
pub fn implementation_target_uri(
    source: &ImplementationSource,
    anchor: &ImplementationAnchor,
) -> Option<String> {
    let path = anchor.specifier.as_ref()?;
    #[cfg(target_arch = "wasm32")]
    let path = crate::wasm::native_string(path)?;
    if !anchor_file_allowed(AnchorFile {
        directory: path.split_once('/')?.0.into(),
        suffix: path.rsplit_once('.')?.1.to_ascii_lowercase(),
        clean: !path.chars().any(|c| c == '\\' || c <= '\u{1f}'),
    }) {
        return None;
    }
    let mut uri = crate::imports::parse_url(&source.uri).ok()?;
    {
        let mut parts = uri.path_segments_mut().ok()?;
        parts.pop();
        for part in path.split('/') {
            match part {
                "." => {}
                ".." => {
                    parts.pop();
                }
                _ => {
                    parts.push(part);
                }
            }
        }
    }
    Some(uri.into())
}
pub fn analyze_implementation_anchors(
    sources: Vec<ImplementationSource>,
    analysis: &Analysis,
) -> TraceabilityAnalysis {
    let mut result = TraceabilityAnalysis {
        links: vec![],
        findings: BTreeMap::new(),
    };
    for source in sources {
        let mut findings = vec![];
        for anchor in parse_implementation_anchors(&source) {
            let uri = implementation_target_uri(&source, &anchor);
            let file = uri.as_deref().and_then(|u| analysis.model(u)).filter(|d| {
                d.source.group.as_deref() == Some(source.group.as_str()) && d.document.is_none()
            });
            let draft = file.is_some_and(|d| d.draft == Some(true));
            let path = anchor.path.as_deref().unwrap_or_default();
            let definitions = match file {
                Some(d) if !draft => analysis.resolve(&Reference {
                    uri: d.source.uri.clone(),
                    group: source.group.clone(),
                    scope: vec![],
                    path: path.to_vec(),
                    start: 0,
                    end: 0,
                    role: None,
                }),
                _ => vec![],
            };
            let decision = anchor_decision(AnchorFacts {
                valid: anchor.target.is_some() && anchor.specifier.is_some() && !path.is_empty(),
                supported: uri.is_some(),
                available: file.is_some(),
                draft,
                matches: definitions.len() as i64,
                specifier: anchor.specifier.clone().unwrap_or_default(),
                path: path.join("."),
            });
            if decision.code.is_empty() {
                if let [target] = definitions.as_slice() {
                    result.links.push(ImplementationLink {
                        source: source.clone(),
                        anchor,
                        target: target.clone(),
                    });
                }
            } else {
                let span = anchor.target_span.unwrap_or(Span {
                    start: anchor.start,
                    end: anchor.end,
                });
                findings.push(Finding {
                    start: span.start,
                    end: span.end,
                    code: decision.code,
                    message: decision.message + &decision.detail,
                    severity: "warning".into(),
                });
            }
        }
        result.findings.insert(source.uri, findings);
    }
    result
}
pub fn implementation_key(declaration: &Declaration) -> String {
    serde_json::to_string(&(&declaration.uri, &declaration.path)).unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;
    fn source(text: &str) -> ImplementationSource {
        ImplementationSource {
            uri: "file:///workspace/src/api.rs".into(),
            text: text.into(),
            group: "file:///workspace".into(),
        }
    }
    #[test]
    fn comments_quotes_and_utf16() {
        let s=source("// 🦀\n// @axiom implements \"../spec.axiom#Api.save\"\nconst x = \"@axiom implements fake\";\n/* @axiom implements '../spec.axiom#Api.block' */\n * @axiom implements \"../spec.axiom#Api.doc\"\n# @axiom implements invalid\n");
        let a = parse_implementation_anchors(&s);
        assert_eq!(a.len(), 4);
        assert_eq!(a[0].target_span.as_ref().unwrap().start, 28);
        assert_eq!(a[0].path.as_ref().unwrap(), &["Api", "save"]);
        assert_eq!(a[1].path.as_ref().unwrap(), &["Api", "block"]);
        assert!(a[3].target.is_none());
        assert_eq!(
            implementation_target_uri(&s, &a[0]).as_deref(),
            Some("file:///workspace/spec.axiom")
        );
    }
    #[test]
    fn ordinary_two_slash_anchors_are_recognized() {
        for prefix in ["//", "///", "////"] {
            let anchors = parse_implementation_anchors(&source(&format!(
                "{prefix} @axiom implements \"../spec.axiom#Api\""
            )));
            assert_eq!(anchors.len(), 1, "prefix {prefix}");
            assert_eq!(
                anchors[0].path.as_deref(),
                Some(["Api".to_owned()].as_slice())
            );
        }
        assert!(
            parse_implementation_anchors(&source("/ @axiom implements \"../spec.axiom#Api\""))
                .is_empty()
        );
    }
    #[test]
    fn filenames_are_not_urls() {
        let s = source("// @axiom implements \"../spec#with?.axiom#Api\"");
        let old = parse_implementation_anchors(&source("// @nao implements \"../spec.nao#Api\""));
        assert_eq!(
            old.len(),
            1,
            "the marker from before the rename is still read"
        );
        assert_eq!(
            implementation_target_uri(&s, &old[0]).as_deref(),
            Some("file:///workspace/spec.nao")
        );
        let a = parse_implementation_anchors(&s);
        assert_eq!(
            implementation_target_uri(&s, &a[0]).as_deref(),
            Some("file:///workspace/spec%23with%3F.axiom")
        );
    }
}
