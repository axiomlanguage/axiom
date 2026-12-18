//! The product of a declaration. Both the CLI and the in-memory editor ask
//! this module. Target discovery is passive. Only an explicit build can run
//! a user function, in the ordinary bounded, pure evaluator.
use crate::{
    analysis::{plain_path, Analysis},
    artifact_policy::{default_kind, EntryName, ResultKind, Role},
    evaluate::{self, Outcome, Value},
    model::Declaration,
    parser::instance_kind,
    preview::Preview,
};
use serde::Serialize;

#[derive(Serialize)]
pub struct Artifact {
    pub kind: &'static str,
    pub content: String,
    pub generated: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub preview: Option<Preview>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub event_source: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub geometry: Option<crate::solid::Solids>,
}
impl Artifact {
    fn new(kind: ResultKind, content: String, generated: bool) -> Self {
        Self {
            kind: kind.as_str(),
            content,
            generated,
            preview: None,
            event_source: None,
            geometry: None,
        }
    }
    pub(crate) fn as_value(&self) -> Value {
        Value::Instance {
            ty: "Artifact".into(),
            set: None,
            name: None,
            children: vec![],
            fields: vec![
                ("kind".into(), Value::Name(self.kind.into())),
                ("content".into(), Value::Text(self.content.clone())),
            ],
        }
    }
    pub fn written(&self) -> String {
        format!("AX1 {}\n{}\n", self.kind, self.content)
    }
}

pub(crate) fn literal(value: Value) -> Artifact {
    let role = if matches!(value, Value::Instance { .. }) {
        Role::Record
    } else {
        Role::Scalar
    };
    Artifact::new(default_kind(role), value.said(), true)
}

pub(crate) fn mapped(f: &Declaration, value: Value) -> Result<Artifact, String> {
    let output = plain_path(&crate::flow::contract(f).output).unwrap_or_default();
    match output.as_slice() {
        [name] if name == "Artifact" => from_value(value),
        [name] if name == "Text" => match value {
            Value::Text(text) => Ok(Artifact::new(ResultKind::Text, text, true)),
            _ => Err(format!("{} must produce Text.", f.name)),
        },
        [name] if matches!(&value,Value::Instance{ty,..} if ty==name) => {
            if crate::solid::SHAPES.contains(&name.as_str())
                && matches!(&value, Value::Instance { set: None, .. })
            {
                let mut body = value;
                if let Value::Instance { name, .. } = &mut body {
                    *name = Some("body".into())
                }
                let written = body.said().replacen("\"body\"", "body", 1);
                Ok(Artifact::new(
                    ResultKind::Model,
                    format!("{written}\nresult: Solid = body"),
                    true,
                ))
            } else {
                let mut root = value;
                if let Value::Instance {
                    name: slot @ None, ..
                } = &mut root
                {
                    *slot = Some("View".into())
                }
                Ok(Artifact::new(ResultKind::Ui, root.said(), true))
            }
        }
        _ => Err(format!(
            "{} returned a different type than declared.",
            f.name
        )),
    }
}

pub(crate) fn from_value(value: Value) -> Result<Artifact, String> {
    let Value::Instance {
        ty,
        fields,
        children,
        ..
    } = value
    else {
        return Err("Expected an Artifact.".into());
    };
    if ty != "Artifact" || !children.is_empty() {
        return Err("Return Artifact with kind and content.".into());
    }
    let mut kind = None;
    let mut content = None;
    for (name, value) in fields {
        match (name.as_str(), value) {
            ("kind", Value::Name(k) | Value::Text(k)) if kind.is_none() => {
                kind = Some(k.parse::<ResultKind>()?)
            }
            ("content", Value::Text(s)) if content.is_none() => content = Some(s),
            _ => return Err(format!("Invalid Artifact field {name}.")),
        }
    }
    Ok(Artifact::new(
        kind.ok_or("Missing Artifact.kind.")?,
        content.ok_or("Missing Artifact.content (Text).")?,
        true,
    ))
}

fn annotated(d: &Declaration) -> Option<Vec<String>> {
    d.annotation.as_deref().and_then(plain_path)
}
fn is_product(a: &Analysis, d: &Declaration) -> bool {
    annotated(d).is_some_and(|p| p == ["Artifact"] && a.named(&p, d).is_empty())
}
/// Only public component types declared by axiom:ui can supply UI output.
pub(crate) fn ui_fields(name: &str) -> Option<&'static [String]> {
    use std::{collections::HashMap, sync::OnceLock};
    static FIELDS: OnceLock<HashMap<String, Vec<String>>> = OnceLock::new();
    FIELDS
        .get_or_init(|| {
            let uri = "axiom:///ui.axiom";
            let ui = crate::parser::parse_source(crate::model::Source {
                uri: uri.into(),
                text: crate::library::text_of(uri).unwrap_or_default().into(),
                group: None,
            });
            let mut fields: HashMap<_, Vec<_>> = ui
                .declarations
                .iter()
                .filter(|d| d.kind == "set" && d.scope.is_empty())
                .map(|d| (d.name.clone(), vec![]))
                .collect();
            for d in ui.declarations {
                if let [parent] = d.scope.as_slice() {
                    if d.kind == "value" {
                        if let Some(keys) = fields.get_mut(parent) {
                            keys.push(d.name);
                        }
                    }
                }
            }
            fields
        })
        .get(name)
        .map(Vec::as_slice)
}

pub(crate) fn ui_type(name: &str) -> bool {
    ui_fields(name).is_some()
}

pub(crate) fn entry_name(name: &str) -> bool {
    EntryName::ALL.iter().any(|entry| entry.as_str() == name)
}

fn entry(f: &Declaration) -> bool {
    f.kind == "function"
        && entry_name(&f.name)
        && plain_path(&crate::flow::contract(f).output).is_some_and(|p| matches!(p.as_slice(),[ty] if ty=="Artifact" || ty=="Text" || crate::solid::SHAPES.contains(&ty.as_str()) || ui_type(ty)))
}
pub(crate) fn builder(a: &Analysis, d: &Declaration) -> Result<Option<Declaration>, String> {
    let Some(path) = annotated(d) else {
        return Ok(None);
    };
    let types = a.named(&path, d);
    let mut files = vec![d.uri.as_str()];
    if let [ty] = types.as_slice() {
        if ty.uri != d.uri {
            files.push(&ty.uri)
        }
    }
    for file in files {
        let Some(m) = a.model(file) else { continue };
        let mut found = None;
        for f in m.declarations.iter().filter(|f| entry(f)) {
            let c = crate::flow::contract(f);
            let Some(input) = plain_path(&c.input) else {
                continue;
            };
            let matches = match (types.as_slice(), a.named(&input, f).as_slice()) {
                ([ty], [arg]) => ty.uri == arg.uri && ty.path == arg.path && ty.start == arg.start,
                ([], []) => input == path && crate::parser::is_builtin(&input[0]),
                _ => false,
            };
            if !matches
                || (!f.scope.is_empty()
                    && !(file == d.uri && d.scope.starts_with(&f.scope))
                    && !types.iter().any(|t| t.uri == file && t.scope == f.scope))
            {
                continue;
            }
            // Preserve an existing, explicitly declared Artifact destination.
            let output = plain_path(&c.output).unwrap_or_default();
            if !a.named(&output, f).is_empty() {
                continue;
            }
            if !c.says_effects || !c.effects.is_empty() || f.value.is_none() {
                return Err(format!(
                    "{} for {} requires a pure body (! {{}}).",
                    f.name, d.name
                ));
            }
            if found.is_some() {
                return Err(format!("More than one builder for {}.", d.name));
            }
            found = Some(f.clone());
        }
        if found.is_some() {
            return Ok(found);
        }
    }
    Ok(None)
}

fn worked(result: Outcome) -> Result<Value, String> {
    match result {
        Outcome::Worked(value) => Ok(value),
        Outcome::Stopped(reason) => Err(reason),
        Outcome::NotWorked => Err("This value cannot be built.".into()),
    }
}

fn role(a: &Analysis, d: &Declaration, solid: impl FnOnce() -> bool) -> Role {
    if crate::icon::is_icon(a, d) {
        return Role::Icon;
    }
    if annotated(d)
        .is_some_and(|p| p.len() == 1 && crate::solid::known(&p[0]) && a.named(&p, d).is_empty())
        && solid()
    {
        return Role::Solid;
    }
    if instance_kind(&d.kind) {
        return Role::Record;
    }
    if d.kind == "function" && d.value.is_some() {
        return Role::Routine;
    }
    if d.kind == "value" && d.value.is_some() && d.annotation.is_some() {
        return Role::Scalar;
    }
    Role::Declaration
}

pub(crate) fn standard(a: &Analysis, d: &Declaration) -> Result<Artifact, String> {
    let mut kind = role(a, d, || {
        crate::solid::solids(a, &d.uri)
            .solids
            .iter()
            .any(|s| s.start == d.start)
    });
    if kind == Role::Declaration && !crate::docs::docs(a, &d.uri).is_empty() {
        kind = Role::Documentation;
    }
    let kind = default_kind(kind);
    let text = match kind {
        ResultKind::Image => crate::icon::svg(a, &d.uri, Some(&d.name))?,
        ResultKind::Text => worked(evaluate::work_out(a, d))?.said(),
        ResultKind::Architecture => worked(evaluate::instance_now(a, d, &[], &[]))?.said(),
        _ => a
            .model(&d.uri)
            .ok_or("Missing source.")?
            .source
            .text
            .clone(),
    };
    Ok(Artifact::new(kind, text, false))
}

// A UI payload has its own scope. Resolve the components it actually uses
// against the built-in UI declarations. Never add names to the caller.
fn interface(uri: &str, text: &str) -> Result<(Preview, String), String> {
    let source = |text: String| crate::model::Source {
        uri: uri.into(),
        text,
        group: None,
    };
    let parts = crate::parser::parse_source(source(text.into()));
    let mut code = text.to_owned();
    if !parts
        .imports
        .iter()
        .any(|i| i.specifier.as_deref() == Some("axiom:ui"))
    {
        let mut components = std::collections::BTreeSet::new();
        for d in parts.declarations.iter().filter(|d| instance_kind(&d.kind)) {
            if let Some(path) = annotated(d) {
                if path.len() == 1
                    && ui_type(&path[0])
                    && !parts.declarations.iter().any(|t| t.path == path)
                {
                    components.insert(path[0].clone());
                }
            }
        }
        if !components.is_empty() {
            code = format!(
                "import {{ {} }} from \"axiom:ui\"\n{text}",
                components.into_iter().collect::<Vec<_>>().join(", ")
            );
        }
    }
    let analysis = crate::analysis::analyze(vec![source(code.clone())]);
    if let Some(f) = analysis
        .findings
        .get(uri)
        .into_iter()
        .flatten()
        .find(|f| f.severity == "error")
    {
        return Err(f.message.clone());
    }
    let preview = crate::preview::preview(&analysis, uri, 0);
    if preview
        .embed
        .as_ref()
        .is_none_or(|e| e.through.as_deref() != Some("Html") || e.shown.is_none())
    {
        return Err("The UI artifact contains no drawable component.".into());
    }
    Ok((preview, code))
}

pub fn build(a: &Analysis, d: &Declaration) -> Result<Artifact, String> {
    let mut product = produce(a, d)?;
    if product.generated && product.kind == "ui" {
        let (preview, source) = interface(&d.uri, &product.content)?;
        product.preview = Some(preview);
        product.event_source = Some(source);
    }
    if product.kind == "model" {
        let geometry = if product.generated {
            let source = crate::model::Source {
                uri: d.uri.clone(),
                text: product.content.clone(),
                group: None,
            };
            crate::solid::solids(&crate::analysis::analyze(vec![source]), &d.uri)
        } else {
            crate::solid::solids(a, &d.uri)
        };
        if geometry.solids.is_empty() {
            return Err("The model artifact contains no solid.".into());
        }
        if product.generated && !geometry.solids.iter().any(|s| s.tree.is_some()) {
            return Err(geometry
                .solids
                .iter()
                .flat_map(|s| &s.notes)
                .next()
                .cloned()
                .unwrap_or_else(|| "The model has no drawable geometry.".into()));
        }
        product.geometry = Some(geometry);
    }
    Ok(product)
}

fn produce(a: &Analysis, d: &Declaration) -> Result<Artifact, String> {
    if a.model(&d.uri).is_some_and(|m| m.draft == Some(true)) {
        return Err("Finish the draft before building.".into());
    }
    if is_product(a, d) {
        return from_value(worked(if instance_kind(&d.kind) {
            evaluate::instance_now(a, d, &[], &[])
        } else {
            evaluate::work_out(a, d)
        })?);
    }
    if let Some(f) = builder(a, d)? {
        return mapped(&f, worked(evaluate::shown_by(a, &f, d).0)?);
    }
    if let Some(embed) = crate::embed::drawn(a, d) {
        let Some(body) = embed.shown.clone() else {
            return Err(if embed.notes.is_empty() {
                "No output for this object.".into()
            } else {
                embed.notes.join("\n")
            });
        };
        if embed.worked_out && embed.through.as_deref().is_some_and(entry_name) {
            if let Some((k, payload)) = body.strip_prefix("AX1 ").and_then(|s| s.split_once('\n')) {
                return Ok(Artifact::new(k.parse()?, payload.into(), true));
            }
        }
        if embed.through.as_deref() == Some("Html") {
            let mut product = Artifact::new(ResultKind::Ui, body, false);
            product.preview = Some(Preview {
                roots: vec![crate::preview::root_of(d)],
                chosen: Some(0),
                embed: Some(embed),
            });
            return Ok(product);
        }
        return Ok(Artifact::new(ResultKind::Text, body, false));
    }
    standard(a, d)
}

#[derive(Serialize)]
pub struct Target {
    pub name: String,
    pub at: usize,
}
// Only top-level declarations of one document participate. Within
// that scope lookup depends on the group and path, never the offset.
// Cache visibility, not the builder's result or its diagnostics.
fn selected<'a>(a: &'a Analysis, uri: &str) -> Vec<&'a Declaration> {
    use crate::artifact_policy::{target_order, Candidate};
    use std::{
        cell::OnceCell,
        collections::{HashMap, HashSet},
    };
    let Some(m) = a.model(uri) else { return vec![] };
    let mut visible = HashMap::new();
    let solids = OnceCell::new();
    let mut inputs = Vec::new();
    for (i, d) in m.declarations.iter().enumerate() {
        if !d.scope.is_empty() || d.kind == "import" {
            continue;
        }
        let pinned = if let Some(path) = annotated(d) {
            if path == ["Destination"] || path == ["Visualiser"] {
                continue;
            }
            *visible.entry((d.group.as_str(), path)).or_insert_with(|| {
                is_product(a, d)
                    || !matches!(builder(a, d), Ok(None))
                    || !crate::embed::ways_of(a, d).is_empty()
            })
        } else {
            false
        };
        let kind = if pinned {
            Role::Declaration
        } else {
            role(a, d, || {
                solids
                    .get_or_init(|| {
                        crate::solid::solids(a, uri)
                            .solids
                            .into_iter()
                            .map(|s| s.start)
                            .collect::<HashSet<_>>()
                    })
                    .contains(&d.start)
            })
        };
        inputs.push(Candidate {
            position: i as i64,
            kind,
            pinned,
            entry: !pinned && entry(d),
        });
    }
    target_order(inputs)
        .into_iter()
        .map(|i| &m.declarations[i as usize])
        .collect()
}

pub fn targets(a: &Analysis, uri: &str) -> Vec<Target> {
    selected(a, uri)
        .into_iter()
        .map(|d| Target {
            name: d.name.clone(),
            at: d.start,
        })
        .collect()
}

pub fn at(a: &Analysis, uri: &str, start: usize) -> Result<Artifact, String> {
    let m = a.model(uri).ok_or("Unknown file.")?;
    if let Some(d) = m
        .declarations
        .iter()
        .find(|d| d.start == start && d.scope.is_empty() && d.kind != "import")
    {
        build(a, d)
    } else if start == 0 && selected(a, uri).is_empty() {
        let role = if crate::docs::of(m).is_empty() {
            Role::Declaration
        } else {
            Role::Documentation
        };
        Ok(Artifact::new(
            default_kind(role),
            m.source.text.clone(),
            false,
        ))
    } else {
        Err("Unknown build target.".into())
    }
}

pub(crate) fn for_cli(
    a: &Analysis,
    uri: &str,
    view: Option<&str>,
) -> Option<Result<Artifact, String>> {
    let m = a.model(uri)?;
    let target = if let Some(name) = view {
        let mut matches = m.declarations.iter().filter(|d| d.path.join(".") == name);
        let one = matches.next()?;
        if matches.next().is_some() {
            return Some(Err(format!("Ambiguous target {name}.")));
        }
        one
    } else {
        let list = selected(a, uri);
        match list.as_slice() {
            [one] => *one,
            _ => {
                let mut products = m
                    .declarations
                    .iter()
                    .filter(|d| d.scope.is_empty() && is_product(a, d));
                let product = products.next()?;
                if products.next().is_some() {
                    return Some(Err("Name the artifact to render.".into()));
                }
                return Some(build(a, product));
            }
        }
    };
    // Preserve byte-for-byte output for existing destinations.
    if !is_product(a, target)
        && matches!(builder(a, target), Ok(None))
        && crate::embed::drawn(a, target).is_some()
    {
        return None;
    }
    Some(build(a, target))
}
