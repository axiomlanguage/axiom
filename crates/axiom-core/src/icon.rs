//! SVG silhouettes from Axiom's 2D shapes. Only generated markup is emitted.
use crate::{
    analysis::{plain_path, Analysis},
    evaluate::Value,
    model::{Declaration, Token},
    render::text_of,
};
use regex::Regex;
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt::Write,
    sync::LazyLock,
};

const MAX_DIM: f64 = 1_000_000.0;
const MAX_NODES: usize = 256;
const MAX_DEPTH: usize = 24;
type Read<T> = Result<T, String>;
type Id = usize;

pub fn known(name: &str) -> bool {
    matches!(name, "Icon" | "Rect2" | "Circle2" | "Path2")
}

/// Whether a declaration is an `Icon` of docs/icons.md.
pub(crate) fn is_icon(a: &Analysis, d: &Declaration) -> bool {
    kind(a, d) == Some("Icon")
}

/// Recognize the UI union by its definition, including a file-backed copy of
/// the library. A user type merely sharing its name gets no special handling.
pub(crate) fn ui_slot(a: &Analysis, annotation: &[Token], owner: &Declaration) -> bool {
    let Some(path) = plain_path(annotation) else {
        return false;
    };
    if path.last().map(String::as_str) != Some("UiIcon") {
        return false;
    }
    let found = a.named(&path, owner);
    let [union] = found.as_slice() else {
        return false;
    };
    let Some([icon, bar, svg]) = union.value.as_deref() else {
        return false;
    };
    if icon.text != "Icon"
        || bar.text != "|"
        || svg.text != "Svg"
        || !a.named(std::slice::from_ref(&icon.text), union).is_empty()
    {
        return false;
    }
    matches!(a.named(std::slice::from_ref(&svg.text), union).as_slice(), [ty]
        if matches!(ty.value.as_deref(), Some([tag]) if crate::foreign::parts(tag) == Some(("language", "svg"))))
}

/// Follow a qualified name or pointer in its declaring scope. An unresolved
/// name stays open during checking, as elsewhere in the language.
pub(crate) fn drawing(
    a: &Analysis,
    value: &[Token],
    owner: &Declaration,
    depth: usize,
) -> Read<Option<Value>> {
    if depth > 32 {
        return Err("Icon reference is cyclic or too deep.".into());
    }
    if let [token] = value {
        if let Some(("svg", body)) = crate::foreign::parts(token) {
            if let Some(why) = crate::foreign::svg_problem(body) {
                return Err(why);
            }
            return Ok(Some(Value::SvgIcon(body.to_owned())));
        }
    }
    if let Some(path) = plain_path(value) {
        if matches!(path.as_slice(), [name] if matches!(name.as_str(), "true" | "false" | "null")) {
            return Err("UiIcon expects a drawing.".into());
        }
        let found = a.named(&path, owner);
        let [next] = found.as_slice() else {
            return Ok(None);
        };
        if is_icon(a, next) {
            return Ok(Some(Value::Icon {
                uri: next.uri.clone(),
                path: next.path.join("."),
            }));
        }
        if next.kind == "value" {
            if let Some(v) = &next.value {
                return drawing(a, v, next, depth + 1);
            }
        }
    }
    Err("UiIcon expects a geometric Icon or an explicitly tagged SVG drawing.".into())
}

fn kind<'a>(a: &Analysis, d: &'a Declaration) -> Option<&'a str> {
    let [token] = d.annotation.as_deref()? else {
        return None;
    };
    (crate::parser::instance_kind(&d.kind)
        && token.kind == "id"
        && known(&token.text)
        && a.named(std::slice::from_ref(&token.text), d).is_empty())
    .then_some(token.text.as_str())
}

fn field<'a>(a: &'a Analysis, owner: &Declaration, name: &str) -> Read<Option<&'a Declaration>> {
    let mut fields = a
        .model(&owner.uri)
        .into_iter()
        .flat_map(|m| &m.declarations)
        .filter(|d| d.kind == "value" && d.scope == owner.path && d.name == name);
    let first = fields.next();
    if fields.next().is_some() {
        return Err(format!(
            "{}.{} is declared more than once.",
            owner.name, name
        ));
    }
    Ok(first)
}

fn number(a: &Analysis, owner: &Declaration, name: &str, default: Option<f64>) -> Read<f64> {
    let err = || {
        format!(
            "{}.{} needs a finite number within ±{MAX_DIM}.",
            owner.name, name
        )
    };
    let Some(field) = field(a, owner, name)? else {
        return default.ok_or_else(err);
    };
    let number = match field.value.as_deref() {
        Some([t]) if t.kind == "number" => t.text.parse::<f64>().ok(),
        Some([sign, t]) if t.kind == "number" && matches!(sign.text.as_str(), "-" | "+") => {
            format!("{}{}", sign.text, t.text).parse::<f64>().ok()
        }
        _ => None,
    };
    number
        .filter(|n| n.is_finite() && n.abs() <= MAX_DIM)
        .ok_or_else(err)
}

fn positive(a: &Analysis, owner: &Declaration, name: &str, default: Option<f64>) -> Read<f64> {
    let n = number(a, owner, name, default)?;
    (n > 0.0)
        .then_some(n)
        .ok_or_else(|| format!("{}.{} must be greater than zero.", owner.name, name))
}

fn string(d: &Declaration) -> Option<String> {
    let [t] = d.value.as_deref()? else {
        return None;
    };
    text_of(t)
}

static PATH_TOKEN: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^[MmLlHhVvCcSsQqTtZz]|^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
        .unwrap()
});

// Normalize a path with a bounded, literal-only SVG path reader. Drawing
// commands have fixed operand counts; no URLs, styles or markup can originate here.
fn path(text: &str) -> Option<String> {
    if text.len() > 8_192 {
        return None;
    }
    let mut out = Vec::new();
    let mut rest = text.trim_matches(|c: char| c.is_ascii_whitespace());
    let mut operands = 0;
    let mut count = 0;
    let mut comma = false;
    while !rest.is_empty() {
        if let Some(next) = rest.strip_prefix(',') {
            if comma || count == 0 || operands == 0 {
                return None;
            }
            comma = true;
            rest = next.trim_start_matches(|c: char| c.is_ascii_whitespace());
            continue;
        }
        let token = PATH_TOKEN.find(rest)?.as_str();
        let c = token.as_bytes()[0] as char;
        let first = out.is_empty();
        if c.is_ascii_alphabetic() {
            if comma
                || (first && !matches!(c, 'M' | 'm'))
                || (operands != 0 && (count == 0 || count % operands != 0))
            {
                return None;
            }
            operands = match c.to_ascii_uppercase() {
                'H' | 'V' => 1,
                'M' | 'L' | 'T' => 2,
                'S' | 'Q' => 4,
                'C' => 6,
                'Z' => 0,
                _ => return None,
            };
            count = 0;
        } else {
            if first || operands == 0 {
                return None;
            }
            let n = token.parse::<f64>().ok()?;
            if !n.is_finite() || n.abs() > MAX_DIM {
                return None;
            }
            count += 1;
        }
        comma = false;
        out.push(token);
        rest = rest[token.len()..].trim_start_matches(|c: char| c.is_ascii_whitespace());
    }
    (!out.is_empty() && !comma && (operands == 0 || (count > 0 && count % operands == 0)))
        .then(|| out.join(" "))
}

struct Picture<'a> {
    a: &'a Analysis,
    defs: String,
    width: f64,
    height: f64,
    costs: Vec<(usize, usize)>,
    active: BTreeSet<(String, usize)>,
    cache: BTreeMap<(String, usize), Id>,
}

fn reference(id: Id) -> String {
    format!(r##"<use href="#ax-s{id}"/>"##)
}

impl Picture<'_> {
    fn make(&mut self, content: &str, operands: &[Id]) -> Read<Id> {
        if self.costs.len() >= MAX_NODES {
            return Err("Icon exceeds 256 shape nodes.".into());
        }
        let (cost, depth) = operands.iter().fold((1, 0), |(cost, depth), &id| {
            (cost + self.costs[id].0, depth.max(self.costs[id].1 + 1))
        });
        if cost > 2048 || depth > 32 {
            return Err("Icon composition exceeds its rendering budget.".into());
        }
        let id = self.costs.len();
        self.costs.push((cost, depth));
        writeln!(self.defs, r#"<g id="ax-s{id}">{content}</g>"#).unwrap();
        Ok(id)
    }

    fn boolean(&mut self, op: &str, a: Id, b: Id) -> Read<Id> {
        if a == b && !matches!(op, "\\" | "∖") {
            return Ok(a);
        }
        match op {
            "|" | "∪" => self.make(&format!("{}{}", reference(a), reference(b)), &[a, b]),
            "&" | "∩" | "\\" | "∖" => {
                let id = self.costs.len();
                let (width, height) = (self.width, self.height);
                let subtract = matches!(op, "\\" | "∖");
                let field = if subtract {
                    format!(r#"<rect width="{width}" height="{height}" fill="white"/>"#)
                } else {
                    String::new()
                };
                let paint = if subtract { "black" } else { "white" };
                writeln!(self.defs, r##"<mask id="ax-m{id}" maskUnits="userSpaceOnUse" x="0" y="0" width="{width}" height="{height}">{field}<use href="#ax-s{b}" fill="{paint}"/></mask>"##).unwrap();
                self.make(
                    &format!(r##"<g mask="url(#ax-m{id})">{}</g>"##, reference(a)),
                    &[a, b],
                )
            }
            _ => Err(format!("Unknown shape operator {op}.")),
        }
    }

    fn declaration(&mut self, d: &Declaration, depth: usize) -> Read<Id> {
        if depth > MAX_DEPTH {
            return Err("Icon composition is nested too deeply.".into());
        }
        let key = (d.uri.clone(), d.start);
        if let Some(&id) = self.cache.get(&key) {
            return Ok(id);
        }
        if !self.active.insert(key.clone()) {
            return Err(format!("Shape cycle at {}.", d.name));
        }
        let out = self.read_shape(d, depth);
        self.active.remove(&key);
        if let Ok(id) = out {
            self.cache.insert(key, id);
        }
        out
    }

    fn read_shape(&mut self, d: &Declaration, depth: usize) -> Read<Id> {
        let a = self.a;
        let n = |name| number(a, d, name, Some(0.0));
        let p = |name| positive(a, d, name, None);
        let markup = match kind(a, d) {
            Some("Rect2") => {
                let (x, y, w, h, r) = (n("x")?, n("y")?, p("width")?, p("height")?, n("radius")?);
                if r < 0.0 || r > w.min(h) / 2.0 {
                    return Err(format!("{}.radius is outside the rectangle.", d.name));
                }
                format!(r#"<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/>"#)
            }
            Some("Circle2") => {
                let (x, y, r) = (n("x")?, n("y")?, p("radius")?);
                format!(r#"<circle cx="{x}" cy="{y}" r="{r}"/>"#)
            }
            Some("Path2") => {
                let value = field(a, d, "d")?
                    .and_then(string)
                    .and_then(|s| path(&s))
                    .ok_or_else(|| {
                        format!(
                            "{}.d needs a supported SVG path literal (M/L/H/V/C/S/Q/T/Z).",
                            d.name
                        )
                    })?;
                format!(r#"<path d="{value}"/>"#)
            }
            _ if d.kind == "value" => {
                let value = d
                    .value
                    .as_deref()
                    .ok_or_else(|| format!("{} has no shape value.", d.name))?;
                return self.expression(value, d, depth + 1);
            }
            _ => return Err(format!("{} is not a 2D shape.", d.name)),
        };
        self.make(&markup, &[])
    }

    fn expression(&mut self, tokens: &[Token], owner: &Declaration, depth: usize) -> Read<Id> {
        if tokens.len() > 768 {
            return Err("Shape expression is too long.".into());
        }
        let mut e = Expression {
            tokens,
            i: 0,
            owner,
        };
        let result = e.join(self, depth)?;
        if e.i != tokens.len() {
            return Err(format!("Unexpected shape token {}.", e.text()));
        }
        Ok(result)
    }
}

struct Expression<'a> {
    tokens: &'a [Token],
    i: usize,
    owner: &'a Declaration,
}
impl Expression<'_> {
    fn text(&self) -> &str {
        self.tokens.get(self.i).map_or("", |t| t.text.as_str())
    }
    fn atom(&mut self, p: &mut Picture<'_>, depth: usize) -> Read<Id> {
        if depth > MAX_DEPTH {
            return Err("Icon composition is nested too deeply.".into());
        }
        if self.text() == "(" {
            self.i += 1;
            let id = self.join(p, depth + 1)?;
            if self.text() != ")" {
                return Err("Expected ')' in icon expression.".into());
            }
            self.i += 1;
            return Ok(id);
        }
        let from = self.i;
        let is_id = |i| self.tokens.get(i).is_some_and(|t: &Token| t.kind == "id");
        if !is_id(self.i) {
            return Err("Expected a named 2D shape.".into());
        }
        self.i += 1;
        while self.text() == "." && is_id(self.i + 1) {
            self.i += 2;
        }
        let name = plain_path(&self.tokens[from..self.i]).ok_or("Expected a shape name.")?;
        let found = p.a.named(&name, self.owner);
        let [d] = found.as_slice() else {
            return Err(format!("Expected one shape named {}.", name.join(".")));
        };
        p.declaration(d, depth + 1)
    }
    fn intersection(&mut self, p: &mut Picture<'_>, depth: usize) -> Read<Id> {
        let mut left = self.atom(p, depth)?;
        while matches!(self.text(), "&" | "∩" | "\\" | "∖") {
            let op = self.tokens[self.i].text.as_str();
            self.i += 1;
            let right = self.atom(p, depth)?;
            left = p.boolean(op, left, right)?;
        }
        Ok(left)
    }
    fn join(&mut self, p: &mut Picture<'_>, depth: usize) -> Read<Id> {
        let mut left = self.intersection(p, depth)?;
        while matches!(self.text(), "|" | "∪") {
            let op = self.tokens[self.i].text.as_str();
            self.i += 1;
            let right = self.intersection(p, depth)?;
            left = p.boolean(op, left, right)?;
        }
        Ok(left)
    }
}

/// Export one standalone SVG. IDs are local to the document: use an image
/// element rather than injecting several independent exports into one DOM.
pub fn svg(a: &Analysis, uri: &str, name: Option<&str>) -> Read<String> {
    let model = a
        .model(uri)
        .ok_or("The icon file is not in the analysis.")?;
    if model.draft == Some(true) {
        return Err("An @draft file cannot export an icon.".into());
    }
    if a.findings
        .get(uri)
        .into_iter()
        .flatten()
        .any(|f| f.severity == "error")
    {
        return Err("Fix the Axiom errors before exporting the icon.".into());
    }
    let icons: Vec<_> = model
        .declarations
        .iter()
        .filter(|d| kind(a, d) == Some("Icon") && name.is_none_or(|n| d.path.join(".") == n))
        .collect();
    let [icon] = icons.as_slice() else {
        return Err("Select exactly one Icon by its name (for example toolbar.add).".into());
    };
    let (width, height) = (
        positive(a, icon, "width", Some(24.0))?,
        positive(a, icon, "height", Some(24.0))?,
    );
    let fill = match field(a, icon, "fill")? {
        None => "currentColor".into(),
        Some(d) => string(d).ok_or("Icon.fill must be a text color.")?,
    };
    if !(fill == "currentColor"
        || matches!(fill.len(), 4 | 7)
            && fill.starts_with('#')
            && fill.as_bytes()[1..].iter().all(u8::is_ascii_hexdigit))
    {
        return Err("Icon.fill must be currentColor, #RGB or #RRGGBB.".into());
    }
    let shape = field(a, icon, "shape")?.ok_or("Icon needs a shape field.")?;
    let mut p = Picture {
        a,
        width,
        height,
        defs: String::new(),
        costs: Vec::new(),
        active: BTreeSet::new(),
        cache: BTreeMap::new(),
    };
    let root = p.declaration(shape, 0)?;
    Ok(format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}">
<defs>
{}</defs>
<g fill="{fill}" fill-rule="nonzero">{}</g>
</svg>
"#,
        p.defs,
        reference(root)
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{analysis::analyze, model::Source};
    fn export(text: &str, name: Option<&str>) -> Read<String> {
        let uri = "file:///icons.axiom";
        svg(
            &analyze(vec![Source {
                uri: uri.into(),
                text: text.into(),
                group: None,
            }]),
            uri,
            name,
        )
    }
    #[test]
    fn set_operations_keep_curves_and_export_mask_references() {
        let s = export("Icon mark {\n    shape = (frame & disk) \\ hole | tick\n    Rect2 frame { width = 24, height = 24 }\n    Circle2 disk { x = 12, y = 12, radius = 11 }\n    Rect2 hole { x = 9, y = 9, width = 6, height = 6 }\n    Path2 tick { d = \"M 5 5 L 6 5 L 5 6 Z\" }\n}\n", None).unwrap();
        assert_eq!(s.matches("<mask ").count(), 2);
        assert!(s.contains("fill=\"black\"") && s.contains("fill=\"white\""));
        assert!(s.contains("<circle cx=\"12\" cy=\"12\" r=\"11\"/>"));
        assert!(s.contains("<path d=\"M 5 5 L 6 5 L 5 6 Z\"/>"));
    }

    #[test]
    fn rejects_cycle_malformed_paths_and_nonliteral_svg_markup() {
        assert!(export("Icon mark { shape = mark.shape }\n", None)
            .unwrap_err()
            .contains("cycle"));
        assert!(export(
            "Icon mark {\n    shape = p\n    Path2 p { d = 'M 0 0 L 1 Z' }\n}\n",
            None
        )
        .is_err());
        assert!(export(
            "Icon mark {\n    shape = p\n    Path2 p { d = 'M 0 0 <script>' }\n}\n",
            None
        )
        .is_err());
        assert!(export("Icon mark { shape = missing }\n", None).is_err());
    }
}
