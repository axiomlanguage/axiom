//! Passive project configuration inspection. Values are never executed.
use crate::{
    analysis::Analysis,
    diagnostic_policy::{declaration_notice, DeclarationIssue},
    model::{Declaration, Finding, Reference, Token},
};
use serde::{
    ser::{SerializeMap, SerializeSeq},
    Deserialize, Serialize, Serializer,
};
use serde_json::{json, Value};

/// Serializable JSON snapshot. JSON strings preserve escaped UTF-16 code units,
/// including lone surrogates accepted by the original editor API.
pub struct ConfigurationSnapshot(Value);

#[derive(Clone, Debug, Deserialize)]
pub struct ConfigurationFinding {
    pub uri: String,
    #[serde(flatten)]
    pub finding: Finding,
}
impl ConfigurationSnapshot {
    /// Includes core findings once, plus passive profile/inspection findings.
    /// Access diagnostics directly without serializing configuration literal values.
    pub fn findings(&self) -> Vec<ConfigurationFinding> {
        serde_json::from_value(self.0["findings"].clone())
            .expect("configuration findings are constructed with the typed finding schema")
    }
}
impl Serialize for ConfigurationSnapshot {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        JsonText(&self.0).serialize(serializer)
    }
}
struct JsonText<'a>(&'a Value);
impl Serialize for JsonText<'_> {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self.0 {
            Value::Object(map) => {
                if map.len() == 1 {
                    if let Some(Value::String(raw)) = map.get("$axiomUtf16Json") {
                        let value = serde_json::value::RawValue::from_string(raw.clone())
                            .map_err(serde::ser::Error::custom)?;
                        return value.serialize(serializer);
                    }
                }
                let mut output = serializer.serialize_map(Some(map.len()))?;
                for (key, value) in map {
                    output.serialize_entry(key, &JsonText(value))?;
                }
                output.end()
            }
            Value::Array(items) => {
                let mut output = serializer.serialize_seq(Some(items.len()))?;
                for item in items {
                    output.serialize_element(&JsonText(item))?;
                }
                output.end()
            }
            value => value.serialize(serializer),
        }
    }
}

use std::collections::{BTreeMap, BTreeSet};

fn location(d: &Declaration) -> Value {
    json!({"uri":d.uri,"path":d.path,"start":d.start,"end":d.end})
}
fn key(v: &Value) -> String {
    json!([v["uri"], v["path"], v["start"]]).to_string()
}
fn text_of(ts: Option<&Vec<Token>>) -> String {
    ts.map(|ts| {
        ts.iter()
            .map(|t| t.text.as_str())
            .collect::<Vec<_>>()
            .join(" ")
    })
    .unwrap_or_default()
}
struct Inspector<'a> {
    analysis: &'a Analysis,
    entries: BTreeMap<String, Value>,
    pending: Vec<Declaration>,
    included: BTreeSet<String>,
    findings: Vec<Value>,
}
impl Inspector<'_> {
    fn add(&mut self, mut loc: Value, code: &str, message: String, severity: &str) {
        if self
            .findings
            .iter()
            .any(|f| f["uri"] == loc["uri"] && f["start"] == loc["start"] && f["code"] == code)
        {
            return;
        }
        loc["code"] = json!(code);
        loc["message"] = json!(message);
        loc["severity"] = json!(severity);
        self.findings.push(loc);
    }
    fn open(&mut self, d: &Declaration, reason: &str) -> Value {
        self.add(
            location(d),
            "open-configuration",
            format!("Configuration is not evaluated: {reason}."),
            "information",
        );
        json!({"kind":"open","reason":reason,"text":text_of(d.value.as_ref())})
    }
    fn members(&self, d: &Declaration) -> Vec<Declaration> {
        self.analysis
            .documents
            .iter()
            .flat_map(|m| &m.declarations)
            .filter(|c| c.uri == d.uri && c.scope == d.path)
            .cloned()
            .collect()
    }
    fn peers(&self, d: &Declaration) -> usize {
        self.analysis
            .documents
            .iter()
            .flat_map(|m| &m.declarations)
            .filter(|c| c.uri == d.uri && c.scope == d.scope && c.name == d.name)
            .count()
    }
    fn read(&mut self, d: &Declaration) -> Value {
        let id = key(&location(d));
        if let Some(e) = self.entries.get(&id) {
            return e.clone();
        }
        self.included.insert(d.uri.clone());
        let mut e = json!({"name":d.name,"source":location(d),"value":{"kind":"open","reason":"unassigned","text":""}});
        if d.annotation.is_some() {
            e["constraint"] = json!(text_of(d.annotation.as_ref()));
        }
        self.entries.insert(id.clone(), e.clone());
        e["value"] = self.read_value(d);
        self.entries.insert(id, e.clone());
        e
    }
    fn read_value(&mut self, d: &Declaration) -> Value {
        if self.peers(d) != 1 {
            return self.open(d, "ambiguous declaration; no definition was selected");
        }
        let model = self
            .analysis
            .documents
            .iter()
            .find(|m| m.source.uri == d.uri)
            .expect("declaration document");
        if d.kind == "config" {
            if !model.regions.iter().any(|r| r.scope == d.path) {
                return self.open(d, "configuration block has no body");
            }
            let children = self
                .members(d)
                .iter()
                .map(|c| self.read(c))
                .collect::<Vec<_>>();
            return json!({"kind":"object","entries":children});
        }
        if !["value", "const"].contains(&d.kind.as_str()) {
            return self.open(
                d,
                &format!("{} is not a static configuration value", d.kind),
            );
        }
        let Some(ts) = d.value.as_ref().filter(|v| !v.is_empty()) else {
            return self.open(d, "unassigned value");
        };
        if model
            .findings
            .iter()
            .any(|f| f.start >= ts[0].start && f.start < ts.last().unwrap().end)
        {
            return self.open(d, "incomplete or malformed value");
        }
        if ts.len() == 1 && ts[0].kind == "string" {
            if let Some(s) = string_literal(&ts[0].text) {
                return json!({"kind":"literal","value":s});
            }
            return self.open(d, "unsupported string literal");
        }
        // A text written in a language (`svg"…"`, `markdown"…"`) is a text
        // like one in plain quotes, with the language it is written in. A
        // pattern and a language are sets of texts, and a JSON text is read
        // by its own rules: those stay outside the configuration.
        if let [t] = ts.as_slice() {
            if let Some((tag, body)) = crate::foreign::parts(t) {
                if !["regex", "language", "json"].contains(&tag) {
                    return json!({"kind":"literal","value":body,"language":tag});
                }
            }
        }
        if ts.len() == 1 && ["true", "false", "null"].contains(&ts[0].text.as_str()) {
            return json!({"kind":"literal","value":serde_json::from_str::<Value>(&ts[0].text).unwrap()});
        }
        if (ts.len() == 1 && ts[0].kind == "number")
            || (ts.len() == 2
                && ["-", "+"].contains(&ts[0].text.as_str())
                && ts[1].kind == "number")
        {
            return json!({"kind":"number","text":ts.iter().map(|t|t.text.as_str()).collect::<String>()});
        }
        if ts.len() == 1
            && ts[0].kind == "id"
            && d.annotation
                .as_ref()
                .and_then(|a| self.analysis.finite_values(a, d))
                .is_some_and(|v| v.contains(&ts[0].text))
        {
            return json!({"kind":"state","name":ts[0].text});
        }
        // One combination of `N of Set` is one state of it, named in the order of the set.
        if let Some(bag) = d.annotation.as_ref().and_then(|a| self.analysis.bag(a, d)) {
            if let Some(combination) = bag.exact(ts) {
                return json!({"kind":"state","name":bag.name(&combination)});
            }
        }
        // A pointer (`-> Shape.gap`) and a bare path name another value alike.
        let ts = match ts.split_first() {
            Some((arrow, rest)) if ["→", "->"].contains(&arrow.text.as_str()) => rest,
            _ => ts.as_slice(),
        };
        if ts.len() % 2 == 1
            && ts.iter().enumerate().all(|(i, t)| {
                if i % 2 == 1 {
                    t.text == "."
                } else {
                    t.kind == "id"
                }
            })
        {
            let path = ts
                .iter()
                .step_by(2)
                .map(|t| t.text.clone())
                .collect::<Vec<_>>();
            let reference = Reference {
                uri: d.uri.clone(),
                group: d.group.clone(),
                scope: d.scope.clone(),
                path: path.clone(),
                start: ts[0].start,
                end: ts.last().unwrap().end,
                role: None,
            };
            let targets = self.analysis.resolve(&reference);
            let unvalidated = self.analysis.findings.get(&d.uri).is_some_and(|fs| {
                fs.iter()
                    .any(|f| f.code == "unvalidated-reference" && f.start == ts[0].start)
            });
            let status = if targets.len() > 1 {
                "ambiguous"
            } else if targets.len() == 1 {
                "resolved"
            } else if unvalidated {
                "unvalidated"
            } else {
                "missing"
            };
            for t in &targets {
                if !self
                    .pending
                    .iter()
                    .any(|p| key(&location(p)) == key(&location(t)))
                {
                    self.pending.push(t.clone());
                }
            }
            return json!({"kind":"reference","path":path,"status":status,"targets":targets.iter().map(location).collect::<Vec<_>>()});
        }
        self.open(d, "expression is outside the static configuration subset")
    }
    fn follow(&mut self, e: &Value, seen: &mut BTreeSet<String>) -> Option<Value> {
        let id = key(&e["source"]);
        if seen.len() >= 128 || seen.contains(&id) {
            self.add(
                e["source"].clone(),
                "configuration-cycle",
                "Configuration alias cycle or depth limit; value remains unknown.".into(),
                "information",
            );
            return None;
        }
        if e["value"]["kind"] != "reference" {
            return (e["value"]["kind"] != "open").then(|| e.clone());
        }
        if e["value"]["status"] != "resolved" {
            return None;
        }
        let next = self.entries.get(&key(&e["value"]["targets"][0])).cloned()?;
        seen.insert(id);
        self.follow(&next, seen)
    }
    fn object(&mut self, e: &Value, label: &str) -> Vec<Value> {
        let Some(resolved) = self.follow(e, &mut BTreeSet::new()) else {
            return vec![];
        };
        if resolved["value"]["kind"] == "object" {
            return resolved["value"]["entries"].as_array().unwrap().clone();
        }
        self.add(
            e["source"].clone(),
            "project-configuration-shape",
            format!("{label} must refer to a config block."),
            "warning",
        );
        vec![]
    }
    fn text(&mut self, e: &Value, label: &str, allow_state: bool) {
        let Some(resolved) = self.follow(e, &mut BTreeSet::new()) else {
            return;
        };
        let v = &resolved["value"];
        if (v["kind"] == "literal"
            && (v["value"].is_string() || v["value"].get("$axiomUtf16Json").is_some()))
            || (allow_state && v["kind"] == "state")
        {
            return;
        }
        self.add(
            e["source"].clone(),
            "project-configuration-type",
            format!(
                "{label} must be text{}.",
                if allow_state {
                    " or a declared finite state"
                } else {
                    ""
                }
            ),
            "warning",
        );
    }
}
fn string_literal(raw: &str) -> Option<Value> {
    if raw.starts_with("\"\"\"") || raw.starts_with("'''") {
        return None;
    }
    if raw.starts_with('"') {
        let canonical = crate::analysis::canonical_json_string(raw)?;
        return Some(match serde_json::from_str::<String>(&canonical) {
            Ok(text) => json!(text),
            Err(_) => json!({"$axiomUtf16Json": canonical}),
        });
    }
    let inner = raw.strip_prefix('\'')?.strip_suffix('\'')?;
    let mut chars = inner.chars();
    let mut out = String::new();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        out.push(match chars.next()? {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            '\\' => '\\',
            '\'' => '\'',
            _ => return None,
        });
    }
    Some(json!(out))
}
// @axiom implements "../../../docs/project-configuration.spec.axiom#ProjectConfiguration.Reader"
pub fn inspect_project_configuration(
    analysis: &Analysis,
    source_uri: Option<&str>,
) -> ConfigurationSnapshot {
    let mut s = Inspector {
        analysis,
        entries: BTreeMap::new(),
        pending: vec![],
        included: BTreeSet::new(),
        findings: vec![],
    };
    let mut projects = vec![];
    for d in analysis.documents.iter().flat_map(|m| &m.declarations) {
        if d.kind != "project" || source_uri.is_some_and(|u| u != d.uri) {
            continue;
        }
        s.included.insert(d.uri.clone());
        let configs = if s.peers(d) != 1 {
            let notice = declaration_notice(DeclarationIssue::RepeatedProject);
            s.add(location(d), &notice.code, notice.lead, "information");
            vec![]
        } else {
            s.members(d)
                .iter()
                .filter(|c| {
                    c.kind == "config" || ["repo", "deployments"].contains(&c.name.as_str())
                })
                .map(|c| s.read(c))
                .collect()
        };
        projects.push(json!({"name":d.name,"source":location(d),"configuration":configs}));
    }
    let mut definitions = vec![];
    let mut i = 0;
    while i < s.pending.len() {
        let d = s.pending[i].clone();
        i += 1;
        if s.entries.contains_key(&key(&location(&d))) {
            continue;
        }
        if s.entries.len() >= 10000 {
            s.add(
                location(&d),
                "configuration-limit",
                "Configuration inspection reached its 10000-entry limit.".into(),
                "information",
            );
            continue;
        }
        definitions.push(s.read(&d));
    }
    for p in &projects {
        for e in p["configuration"].as_array().unwrap() {
            if e["name"] == "repo" {
                for f in s.object(e, "repo") {
                    if f["name"] == "url" {
                        s.text(&f, "repo.url", false);
                    }
                }
            }
            if e["name"] == "deployments" {
                for deployment in s.object(e, "deployments") {
                    for f in s.object(
                        &deployment,
                        &format!("deployment {}", deployment["name"].as_str().unwrap()),
                    ) {
                        if f["name"] == "host" {
                            s.object(&f, "deployment host");
                        }
                        if f["name"] == "runtime" {
                            s.text(&f, "deployment runtime", true);
                        }
                    }
                }
            }
        }
    }
    if let Some(uri) = source_uri {
        s.included.insert(uri.to_owned());
    }
    for model in &analysis.documents {
        let uri = &model.source.uri;
        if source_uri.is_some() && !s.included.contains(uri) {
            continue;
        }
        if let Some(fs) = analysis.findings.get(uri) {
            for f in fs {
                let mut v = serde_json::to_value(f).unwrap();
                v["uri"] = json!(uri);
                v["path"] = json!([]);
                s.findings.push(v);
            }
        }
    }
    for model in &analysis.documents {
        if model.draft == Some(true) && source_uri.is_none_or(|u| u == model.source.uri) {
            s.add(
                json!({"uri":model.source.uri,"path":[],"start":0,"end":6}),
                "unvalidated-configuration",
                "This file uses @draft; no project configuration was inspected.".into(),
                "information",
            );
        }
    }
    ConfigurationSnapshot(
        json!({"format":"axiom-project-configuration/v1","purpose":"inspection-only","projects":projects,"definitions":definitions,"findings":s.findings}),
    )
}
