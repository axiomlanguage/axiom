//! The model as Rust.
//!
//! - a listed set: an `enum` with `ALL`, `as_str` and `FromStr` (members
//!   that are numbers: `value` and `TryFrom<f64>`);
//! - a set of numbers: a newtype with `TryFrom` that checks the ends and
//!   the step;
//! - a record: a `struct`, with `Default` when every field has a value;
//! - a union: an `enum` with one variant for each option;
//! - an open type: an empty `struct`; an effect: an empty `trait`, which a
//!   function that names it is given something of; a contract without a
//!   body: a method of the trait `Open`, which a function that calls it is
//!   given;
//! - a body: a `match` with one arm for every member.
use super::model::*;
use super::names::{claim, fresh, is_identifier, one_line, screaming, snake, upper_camel, Taken};
use super::Note;

const KEYWORDS: &[&str] = &[
    "as", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern", "false", "fn",
    "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref",
    "return", "self", "static", "struct", "super", "trait", "true", "type", "unsafe", "use",
    "where", "while", "async", "await", "abstract", "become", "box", "do", "final", "macro",
    "override", "priv", "typeof", "unsized", "virtual", "yield", "try", "gen", "union",
];

/// Names the generated code itself relies on.
const RESERVED_TYPES: &[&str] = &["Self", "Vec", "Box", "String", "Ok", "Err", "Some", "None"];

fn escaped(name: String) -> String {
    if KEYWORDS.contains(&name.as_str()) || RESERVED_TYPES.contains(&name.as_str()) {
        format!("{name}_")
    } else {
        name
    }
}

/// A type keeps its name where it is one Rust takes for a type.
fn type_name(parts: &[String], own: bool) -> String {
    escaped(match parts {
        [one]
            if own
                && is_identifier(one)
                && !one.contains('_')
                && one.chars().next().is_some_and(char::is_uppercase) =>
        {
            one.clone()
        }
        _ => upper_camel(parts),
    })
}

fn function_name(parts: &[String], _own: bool) -> String {
    escaped(snake(parts))
}

fn constant_name(parts: &[String], _own: bool) -> String {
    escaped(screaming(parts))
}

fn quoted(text: &str) -> String {
    format!("{text:?}")
}

/// A text inside a macro that reads `{` as the start of a value.
fn in_format(text: &str) -> String {
    let quoted = quoted(text);
    quoted.replace('{', "{{").replace('}', "}}")
}

/// The same without the quotes around it: a piece of a longer text.
fn part_of_format(text: &str) -> String {
    let quoted = in_format(text);
    quoted[1..quoted.len() - 1].to_string()
}

/// A number with a point, as a 64-bit float is written.
fn float(text: &str) -> String {
    if text.contains('.') {
        text.to_string()
    } else {
        format!("{text}.0")
    }
}

fn member_name(member: &Member) -> String {
    match member.kind {
        MemberKind::Name => upper_camel(std::slice::from_ref(&member.text)),
        MemberKind::Number => {
            let digits = member.text.trim_start_matches('-').replace('.', "_");
            if member.text.starts_with('-') {
                format!("Neg{digits}")
            } else {
                format!("N{digits}")
            }
        }
        MemberKind::Bool | MemberKind::Null => upper_camel(std::slice::from_ref(&member.text)),
    }
}

struct Emitter<'a> {
    model: &'a Model,
    notes: &'a mut Vec<Note>,
    taken: Taken,
    types: Vec<String>,
    /// The variants of every listed set and union, in its order.
    variants: Vec<Vec<String>>,
    /// The fields of every record, in its order.
    fields: Vec<Vec<String>>,
    effects: Vec<String>,
    constants: Vec<String>,
    functions: Vec<String>,
    open: String,
    /// The type parameters of a function: what does the effects, and what
    /// holds the open contracts.
    doer: String,
    holder: String,
    /// The name of the grid type.
    grid: String,
    out: String,
}

struct Locals {
    effects: String,
    open: String,
}

pub(super) fn emit(model: &Model, notes: &mut Vec<Note>) -> String {
    let mut taken = Taken::default();
    let types: Vec<String> = model
        .types
        .iter()
        .map(|t| claim(&mut taken, &t.name, &t.at, &type_name, notes))
        .collect();
    let effects: Vec<String> = model
        .effects
        .iter()
        .map(|e| claim(&mut taken, &e.name, &e.at, &type_name, notes))
        .collect();
    let constants: Vec<String> = model
        .constants
        .iter()
        .map(|c| claim(&mut taken, &c.name, &c.at, &constant_name, notes))
        .collect();
    let functions: Vec<String> = model
        .functions
        .iter()
        .map(|f| claim(&mut taken, &f.name, &f.at, &function_name, notes))
        .collect();
    let open = taken.numbered("Open");
    let doer = taken.numbered("E");
    let holder = taken.numbered("O");
    let grid = taken.numbered("Grid");
    let mut emitter = Emitter {
        model,
        notes,
        taken,
        types,
        variants: vec![],
        fields: vec![],
        effects,
        constants,
        functions,
        open,
        doer,
        holder,
        grid,
        out: String::new(),
    };
    emitter.name_parts();
    emitter.file();
    emitter.out
}

impl Emitter<'_> {
    fn line(&mut self, depth: usize, text: &str) {
        if !text.is_empty() {
            self.out.push_str(&"    ".repeat(depth));
            self.out.push_str(text);
        }
        self.out.push('\n');
    }
    fn comment(&mut self, depth: usize, mark: &str, text: &str) {
        for line in text.lines() {
            self.line(depth, format!("{mark} {}", line.trim_end()).trim_end());
        }
    }
    fn imported(from: &Option<String>) -> String {
        from.as_ref()
            .map_or(String::new(), |file| format!(" (from {file})"))
    }

    /// The variants and fields of every type; two that come out the same
    /// are numbered, with a note.
    fn name_parts(&mut self) {
        let model = self.model;
        for (id, def) in model.types.iter().enumerate() {
            let wanted: Vec<String> = match &def.shape {
                Shape::Members(members) => members.iter().map(member_name).collect(),
                Shape::Union(variants) => variants
                    .iter()
                    .map(|v| match v {
                        Variant::Member(member) => member_name(member),
                        Variant::Type(ty) => self.variant_of(ty),
                    })
                    .collect(),
                _ => vec![],
            };
            let variants = self.distinct(id, wanted, "member");
            self.variants.push(variants);
            let wanted: Vec<String> = match &def.shape {
                Shape::Record(fields) => fields
                    .iter()
                    .map(|f| function_name(std::slice::from_ref(&f.name), true))
                    .collect(),
                _ => vec![],
            };
            let fields = self.distinct(id, wanted, "field");
            self.fields.push(fields);
        }
    }
    fn distinct(&mut self, id: TypeId, wanted: Vec<String>, what: &str) -> Vec<String> {
        let def = &self.model.types[id];
        let mut taken = Taken::default();
        let mut out = vec![];
        for name in wanted {
            let name = escaped(name);
            let given = taken.numbered(&name);
            if given != name {
                self.notes.push(Note {
                    start: def.at.start,
                    end: def.at.end,
                    message: format!(
                        "name collision: a {what} of {} is generated as {given}, {name} is taken",
                        def.name.axiom
                    ),
                });
            }
            out.push(given);
        }
        out
    }
    /// The variant of a union that holds a type.
    fn variant_of(&self, ty: &TypeRef) -> String {
        match ty {
            TypeRef::Named(id) => self.types[*id].clone(),
            TypeRef::Text => "Text".into(),
            TypeRef::Bool => "Bool".into(),
            TypeRef::Number => "Number".into(),
            TypeRef::Integer => "Integer".into(),
            TypeRef::Natural => "Natural".into(),
            TypeRef::Unit => "Unit".into(),
            TypeRef::List(_) => "List".into(),
            TypeRef::Grid(_) => "Grid".into(),
            TypeRef::Tuple(_) => "Tuple".into(),
        }
    }

    // A type that holds itself needs a box: `Tree { left: Tree | {null} }`.

    fn held_in(ty: &TypeRef, out: &mut Vec<TypeId>) {
        match ty {
            TypeRef::Named(id) => out.push(*id),
            TypeRef::Tuple(items) => items.iter().for_each(|i| Self::held_in(i, out)),
            _ => {}
        }
    }
    fn holds(&self, id: TypeId) -> Vec<TypeId> {
        let mut out = vec![];
        match &self.model.types[id].shape {
            Shape::Record(fields) => fields.iter().for_each(|f| Self::held_in(&f.ty, &mut out)),
            Shape::Union(variants) => variants.iter().for_each(|v| {
                if let Variant::Type(ty) = v {
                    Self::held_in(ty, &mut out);
                }
            }),
            Shape::Alias(ty) => Self::held_in(ty, &mut out),
            _ => {}
        }
        out
    }
    fn reaches(&self, from: TypeId, to: TypeId) -> bool {
        let mut seen = vec![false; self.model.types.len()];
        let mut stack = vec![from];
        while let Some(id) = stack.pop() {
            if id == to {
                return true;
            }
            if !std::mem::replace(&mut seen[id], true) {
                stack.extend(self.holds(id));
            }
        }
        false
    }
    /// Whether `ty`, held inside `owner`, leads back to `owner`.
    fn boxed(&self, owner: TypeId, ty: &TypeRef) -> bool {
        let mut held = vec![];
        Self::held_in(ty, &mut held);
        held.iter().any(|id| self.reaches(*id, owner))
    }
    fn variant_boxed(&self, owner: TypeId, index: usize) -> bool {
        match &self.model.types[owner].shape {
            Shape::Union(variants) => {
                matches!(&variants[index], Variant::Type(ty) if self.boxed(owner, ty))
            }
            _ => false,
        }
    }

    fn ty(&self, ty: &TypeRef) -> String {
        match ty {
            TypeRef::Named(id) => self.types[*id].clone(),
            TypeRef::Text => "String".into(),
            TypeRef::Bool => "bool".into(),
            TypeRef::Number => "f64".into(),
            TypeRef::Integer => "i64".into(),
            TypeRef::Natural => "u64".into(),
            TypeRef::Unit => "()".into(),
            TypeRef::List(item) => format!("Vec<{}>", self.ty(item)),
            TypeRef::Grid(item) => format!("{}<{}>", self.grid, self.ty(item)),
            TypeRef::Tuple(items) => match items.as_slice() {
                [one] => format!("({},)", self.ty(one)),
                _ => format!(
                    "({})",
                    items
                        .iter()
                        .map(|i| self.ty(i))
                        .collect::<Vec<_>>()
                        .join(", ")
                ),
            },
        }
    }
    fn held(&self, owner: TypeId, ty: &TypeRef) -> String {
        if self.boxed(owner, ty) {
            format!("Box<{}>", self.ty(ty))
        } else {
            self.ty(ty)
        }
    }
    /// The type of a constant: a text and a list are borrowed.
    fn constant_ty(&self, ty: &TypeRef) -> String {
        match self.model.settled(ty) {
            TypeRef::Text => "&str".into(),
            TypeRef::List(item) => format!("&[{}]", self.constant_ty(&item)),
            _ => self.ty(ty),
        }
    }

    /// A value as an expression; in a constant a text and a list are borrowed.
    fn value(&self, value: &Value, constant: bool) -> String {
        match value {
            Value::Member { ty, index } => {
                format!("{}::{}", self.types[*ty], self.variants[*ty][*index])
            }
            Value::Variant { ty, index, inner } => {
                let variant = format!("{}::{}", self.types[*ty], self.variants[*ty][*index]);
                match inner {
                    None => variant,
                    Some(inner) if self.variant_boxed(*ty, *index) => {
                        format!("{variant}(Box::new({}))", self.value(inner, constant))
                    }
                    Some(inner) => format!("{variant}({})", self.value(inner, constant)),
                }
            }
            Value::Number { ty, text } => match self.model.settled(ty) {
                TypeRef::Named(id) => match &self.model.types[id].shape {
                    Shape::Numbers(numbers) if numbers.whole() => {
                        format!("{}({text})", self.types[id])
                    }
                    _ => format!("{}({})", self.types[id], float(text)),
                },
                TypeRef::Integer | TypeRef::Natural => text.clone(),
                _ => float(text),
            },
            Value::Text(text) if constant => quoted(text),
            Value::Text(text) => format!("String::from({})", quoted(text)),
            Value::Bool(value) => value.to_string(),
            Value::List(items) => {
                let items: Vec<String> = items.iter().map(|i| self.value(i, constant)).collect();
                if constant {
                    format!("&[{}]", items.join(", "))
                } else {
                    format!("vec![{}]", items.join(", "))
                }
            }
        }
    }
    /// Whether a value can stand in a `const`: a text inside a union is an
    /// owned `String` there, and a box is made when the program runs.
    fn constant(&self, value: &Value, inside: bool) -> bool {
        match value {
            Value::Member { .. } | Value::Number { .. } | Value::Bool(_) => true,
            Value::Text(_) => !inside,
            Value::List(items) => !inside && items.iter().all(|i| self.constant(i, inside)),
            Value::Variant { ty, index, inner } => {
                !self.variant_boxed(*ty, *index)
                    && inner.as_ref().is_none_or(|i| self.constant(i, true))
            }
        }
    }

    fn file(&mut self) {
        let model = self.model;
        self.line(
            0,
            &format!(
                "// Generated by `axiom gen` from {} (sha256:{}). Do not edit: change the Axiom file and generate again.",
                model.file, model.hash
            ),
        );
        self.line(0, "#![allow(dead_code, unused_parens)]");
        if model.uses_grids() {
            let source =
                crate::body_reader::grid_projection(crate::body_reader::ListTarget::RustList)
                    .concat();
            self.out
                .push_str(&source.replace("Grid<", &format!("{}<", self.grid)));
        }
        for id in 0..model.types.len() {
            self.line(0, "");
            self.type_def(id);
        }
        for (id, effect) in model.effects.iter().enumerate() {
            self.line(0, "");
            self.comment(
                0,
                "///",
                &format!(
                    "open: `{}`{}. A function that names it after `!` is given something that does it.",
                    effect.name.axiom,
                    Self::imported(&effect.from)
                ),
            );
            let name = self.effects[id].clone();
            self.line(0, &format!("pub trait {name} {{}}"));
        }
        for (id, constant) in model.constants.iter().enumerate() {
            self.line(0, "");
            if !self.constant(&constant.value, false) {
                let message = format!(
                    "not generated in Rust: the value of {} is no constant",
                    constant.name.axiom
                );
                self.comment(
                    0,
                    "//",
                    &format!("{message}: {}", one_line(&constant.written)),
                );
                self.notes.push(Note {
                    start: constant.at.start,
                    end: constant.at.end,
                    message,
                });
                continue;
            }
            self.comment(0, "///", &format!("`{}`", one_line(&constant.written)));
            let line = format!(
                "pub const {}: {} = {};",
                self.constants[id],
                self.constant_ty(&constant.ty),
                self.value(&constant.value, true)
            );
            self.line(0, &line);
        }
        let contracts: Vec<usize> = (0..model.functions.len())
            .filter(|id| model.functions[*id].body.is_none())
            .collect();
        if !contracts.is_empty() {
            self.line(0, "");
            self.comment(
                0,
                "///",
                "The contracts that have no body: a function that calls one is given them.",
            );
            let open = self.open.clone();
            self.line(0, &format!("pub trait {open} {{"));
            for id in contracts {
                let function = &model.functions[id];
                self.comment(
                    1,
                    "///",
                    &format!(
                        "open: `{}`{}",
                        one_line(&function.written),
                        Self::imported(&function.from)
                    ),
                );
                let locals = self.locals(function);
                let signature = self.signature(id, &locals);
                self.line(1, &format!("{signature};"));
            }
            self.line(0, "}");
        }
        for (id, function) in model.functions.iter().enumerate() {
            let Some(body) = &function.body else { continue };
            self.line(0, "");
            self.comment(
                0,
                "///",
                &format!(
                    "`{}`{}",
                    one_line(&function.written),
                    Self::imported(&function.from)
                ),
            );
            let locals = self.locals(function);
            let signature = self.signature(id, &locals);
            self.line(0, &format!("pub {signature} {{"));
            self.step(body, 1, &locals);
            self.line(0, "}");
        }
    }

    fn type_def(&mut self, id: TypeId) {
        let model = self.model;
        let def = &model.types[id];
        let name = self.types[id].clone();
        let from = Self::imported(&def.from);
        let written = one_line(&def.written);
        match &def.shape {
            Shape::Members(members) => {
                self.comment(0, "///", &format!("`{written}`{from}"));
                self.line(0, "#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]");
                let variants = self.variants[id].clone();
                if variants.is_empty() {
                    self.line(0, &format!("pub enum {name} {{}}"));
                    return;
                }
                self.line(0, &format!("pub enum {name} {{"));
                for variant in &variants {
                    self.line(1, &format!("{variant},"));
                }
                self.line(0, "}");
                self.line(0, "");
                self.line(0, &format!("impl {name} {{"));
                self.comment(1, "///", "Every member, in the order of the set.");
                let all: Vec<String> = variants.iter().map(|v| format!("{name}::{v}")).collect();
                self.line(
                    1,
                    &format!(
                        "pub const ALL: [{name}; {}] = [{}];",
                        all.len(),
                        all.join(", ")
                    ),
                );
                let names = members.iter().all(|m| m.kind == MemberKind::Name);
                let numbers = members.iter().all(|m| m.kind == MemberKind::Number);
                if names {
                    self.line(0, "");
                    self.line(1, "pub fn as_str(self) -> &'static str {");
                    self.line(2, "match self {");
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(
                            3,
                            &format!("{name}::{variant} => {},", quoted(&member.text)),
                        );
                    }
                    self.line(2, "}");
                    self.line(1, "}");
                }
                if numbers {
                    self.line(0, "");
                    self.line(1, "pub fn value(self) -> f64 {");
                    self.line(2, "match self {");
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(3, &format!("{name}::{variant} => {},", float(&member.text)));
                    }
                    self.line(2, "}");
                    self.line(1, "}");
                }
                self.line(0, "}");
                if names {
                    self.line(0, "");
                    self.line(0, &format!("impl std::str::FromStr for {name} {{"));
                    self.line(1, "type Err = String;");
                    self.line(0, "");
                    self.line(
                        1,
                        "fn from_str(text: &str) -> std::result::Result<Self, Self::Err> {",
                    );
                    self.line(2, "match text {");
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(
                            3,
                            &format!("{} => Ok({name}::{variant}),", quoted(&member.text)),
                        );
                    }
                    self.line(
                        3,
                        &format!("other => Err(format!(\"{{other}} is no member of {name}\")),"),
                    );
                    self.line(2, "}");
                    self.line(1, "}");
                    self.line(0, "}");
                }
                if numbers {
                    self.line(0, "");
                    self.line(0, &format!("impl std::convert::TryFrom<f64> for {name} {{"));
                    self.line(1, "type Error = String;");
                    self.line(0, "");
                    self.line(
                        1,
                        "fn try_from(n: f64) -> std::result::Result<Self, Self::Error> {",
                    );
                    self.line(2, &format!("{name}::ALL"));
                    self.line(3, ".into_iter()");
                    self.line(3, ".find(|member| member.value() == n)");
                    self.line(
                        3,
                        &format!(".ok_or_else(|| format!(\"{{n}} is no member of {name}\"))"),
                    );
                    self.line(1, "}");
                    self.line(0, "}");
                }
            }
            Shape::Numbers(numbers) => {
                self.comment(0, "///", &format!("`{written}`{from}"));
                self.line(0, "#[derive(Debug, Clone, Copy, PartialEq, PartialOrd)]");
                let inner = if numbers.whole() { "i64" } else { "f64" };
                self.line(0, &format!("pub struct {name}({inner});"));
                self.line(0, "");
                self.line(0, &format!("impl {name} {{"));
                self.line(1, &format!("pub fn get(self) -> {inner} {{"));
                self.line(2, "self.0");
                self.line(1, "}");
                self.line(0, "}");
                self.line(0, "");
                self.line(
                    0,
                    &format!("impl std::convert::TryFrom<{inner}> for {name} {{"),
                );
                self.line(1, "type Error = String;");
                self.line(0, "");
                self.line(
                    1,
                    &format!(
                        "fn try_from(n: {inner}) -> std::result::Result<Self, Self::Error> {{"
                    ),
                );
                // The set as it is written, without the name in front of it.
                let set = written.split_once(" = ").map_or(written.as_str(), |w| w.1);
                self.line(
                    2,
                    &format!(
                        "let outside = || format!(\"{{n}} is not in {name}: {}\");",
                        part_of_format(set)
                    ),
                );
                let bound = |units: i128| {
                    let text = numbers.decimal(units);
                    if numbers.whole() {
                        text
                    } else {
                        float(&text)
                    }
                };
                let mut outside = vec![];
                if !numbers.whole() {
                    outside.push("!n.is_finite()".to_string());
                }
                if let Some(low) = numbers.low {
                    outside.push(format!("n < {}", bound(low)));
                }
                if let Some(high) = numbers.high {
                    outside.push(format!("n > {}", bound(high)));
                }
                if !outside.is_empty() {
                    self.line(2, &format!("if {} {{", outside.join(" || ")));
                    self.line(3, "return Err(outside());");
                    self.line(2, "}");
                }
                if let Some(check) =
                    numbers.predicate(crate::number_grid::GridDialect::RustPredicate)
                {
                    self.line(2, &format!("if !({check}) {{"));
                    self.line(3, "return Err(outside());");
                    self.line(2, "}");
                }
                self.line(2, &format!("Ok({name}(n))"));
                self.line(1, "}");
                self.line(0, "}");
            }
            Shape::Record(fields) => {
                self.comment(0, "///", &format!("`{written}`{from}"));
                self.line(0, "#[derive(Debug, Clone, PartialEq)]");
                self.line(0, &format!("pub struct {name} {{"));
                let names = self.fields[id].clone();
                for (field, field_name) in fields.iter().zip(&names) {
                    let line = format!("pub {field_name}: {},", self.held(id, &field.ty));
                    self.line(1, &line);
                }
                self.line(0, "}");
                let given = fields.iter().filter(|f| f.default.is_some()).count();
                if given == fields.len() {
                    self.line(0, "");
                    self.line(0, &format!("impl std::default::Default for {name} {{"));
                    self.line(1, "fn default() -> Self {");
                    self.line(2, "Self {");
                    for (field, field_name) in fields.iter().zip(&names) {
                        let Some(default) = &field.default else {
                            continue;
                        };
                        let value = self.value(default, false);
                        let value = if self.boxed(id, &field.ty) {
                            format!("Box::new({value})")
                        } else {
                            value
                        };
                        self.line(3, &format!("{field_name}: {value},"));
                    }
                    self.line(2, "}");
                    self.line(1, "}");
                    self.line(0, "}");
                } else if given > 0 {
                    self.line(0, "");
                    self.line(0, &format!("impl {name} {{"));
                    let mut first = true;
                    for (field, field_name) in fields.iter().zip(&names) {
                        let Some(default) = &field.default else {
                            continue;
                        };
                        if !std::mem::replace(&mut first, false) {
                            self.line(0, "");
                        }
                        self.comment(
                            1,
                            "///",
                            &format!("The value `{}` gives `{}`.", def.name.axiom, field.name),
                        );
                        let line = format!(
                            "pub fn default_{}() -> {} {{",
                            field_name.trim_end_matches('_'),
                            self.ty(&field.ty)
                        );
                        self.line(1, &line);
                        let value = self.value(default, false);
                        self.line(2, &value);
                        self.line(1, "}");
                    }
                    self.line(0, "}");
                }
            }
            Shape::Union(variants) => {
                self.comment(0, "///", &format!("`{written}`{from}"));
                self.line(0, "#[derive(Debug, Clone, PartialEq)]");
                self.line(0, &format!("pub enum {name} {{"));
                let names = self.variants[id].clone();
                for (variant, variant_name) in variants.iter().zip(&names) {
                    let line = match variant {
                        Variant::Member(_) => format!("{variant_name},"),
                        Variant::Type(ty) => format!("{variant_name}({}),", self.held(id, ty)),
                    };
                    self.line(1, &line);
                }
                self.line(0, "}");
            }
            Shape::Alias(ty) => {
                self.comment(0, "///", &format!("`{written}`{from}"));
                let line = format!("pub type {name} = {};", self.ty(ty));
                self.line(0, &line);
            }
            Shape::Open => {
                self.comment(
                    0,
                    "///",
                    &format!("open: `{written}`{from}. Nothing says what is behind it."),
                );
                self.line(0, "#[derive(Debug, Clone, PartialEq)]");
                self.line(0, &format!("pub struct {name};"));
            }
        }
    }

    /// A name a body binds, as a name Rust takes and nothing else has.
    fn local(&self, name: &str) -> String {
        let name = function_name(&[name.to_string()], true);
        if self.taken.has(&name) {
            format!("{name}_")
        } else {
            name
        }
    }

    fn locals(&self, function: &Function) -> Locals {
        let mut bound: Vec<String> = function
            .params
            .iter()
            .map(|p| self.local(&p.name))
            .collect();
        if let Some(body) = &function.body {
            bound.extend(body.binds().iter().map(|b| self.local(b)));
        }
        let free = |base: &str| fresh(base, &|name| bound.iter().any(|b| b == name));
        Locals {
            effects: free("effects"),
            open: free("open"),
        }
    }

    /// `fn handle<E: Bank, O: Open>(order: Order, effects: &mut E, open: &O) -> Result`.
    /// A contract without a body is a method; a parameter a body does not
    /// read starts with `_`.
    fn signature(&self, id: FunctionId, locals: &Locals) -> String {
        let function = &self.model.functions[id];
        let reads = |name: &str| function.body.as_ref().is_none_or(|b| b.uses(name));
        let mut generics = vec![];
        let mut params = vec![];
        if function.body.is_none() {
            params.push("&self".to_string());
        }
        for param in &function.params {
            let mark = if reads(&param.name) { "" } else { "_" };
            params.push(format!(
                "{mark}{}: {}",
                self.local(&param.name),
                self.ty(&param.ty)
            ));
        }
        if !function.effects.is_empty() {
            let bounds: Vec<String> = function
                .effects
                .iter()
                .map(|e| self.effects[*e].clone())
                .collect();
            generics.push(format!("{}: {}", self.doer, bounds.join(" + ")));
            let handed = function.body.is_none() || self.model.hands_on_effects(function);
            let mark = if handed { "" } else { "_" };
            params.push(format!("{mark}{}: &mut {}", locals.effects, self.doer));
        }
        if function.body.is_some() && function.needs_open {
            generics.push(format!("{}: {}", self.holder, self.open));
            params.push(format!("{}: &{}", locals.open, self.holder));
        }
        let generics = if generics.is_empty() {
            String::new()
        } else {
            format!("<{}>", generics.join(", "))
        };
        let output = match &function.output {
            TypeRef::Unit => String::new(),
            ty => format!(" -> {}", self.ty(ty)),
        };
        format!(
            "fn {}{generics}({}){output}",
            self.functions[id],
            params.join(", ")
        )
    }

    fn step(&mut self, step: &Step, depth: usize, locals: &Locals) {
        self.step_at(step, depth, locals, true);
    }

    /// `tail`: the step ends the function, so what it gives is the value of
    /// the block; elsewhere a value is given with `return`.
    fn step_at(&mut self, step: &Step, depth: usize, locals: &Locals, tail: bool) {
        match step {
            Step::Call(value) => {
                let value = self.expr(value, locals);
                self.line(depth, &format!("let _ = {value};"));
            }
            Step::Return(value) => {
                let value = self.expr(value, locals);
                if tail {
                    self.line(depth, &value);
                } else {
                    self.line(depth, &format!("return {value};"));
                }
            }
            Step::Block(steps) => {
                for (i, step) in steps.iter().enumerate() {
                    self.step_at(step, depth, locals, tail && i + 1 == steps.len());
                }
            }
            Step::Let {
                name,
                ty,
                mutable,
                value,
            } => {
                let mark = if *mutable { "mut " } else { "" };
                let line = format!(
                    "let {mark}{}: {} = {};",
                    self.local(name),
                    self.ty(ty),
                    self.expr(value, locals)
                );
                self.line(depth, &line);
            }
            Step::Assign { name, value, .. } => {
                let line = format!("{} = {};", self.local(name), self.expr(value, locals));
                self.line(depth, &line);
            }
            Step::Put {
                name,
                column,
                row,
                value,
            } => {
                let line = format!(
                    "{}.put({}, {}, {});",
                    self.local(name),
                    self.expr(column, locals),
                    self.expr(row, locals),
                    self.expr(value, locals)
                );
                self.line(depth, &line);
            }
            Step::Range {
                item,
                from,
                to,
                step,
                body,
                // `each`: the rounds run one after the other here.
                ..
            } => {
                let range = format!("({}..={})", self.expr(from, locals), self.expr(to, locals));
                let range = match step {
                    Some(step) => {
                        format!("{range}.step_by(({}) as usize)", self.expr(step, locals))
                    }
                    None => range,
                };
                self.line(depth, &format!("for {} in {range} {{", self.local(item)));
                self.step_at(body, depth + 1, locals, false);
                self.line(depth, "}");
            }
            Step::While { condition, body } => {
                self.line(depth, &format!("while {} {{", self.expr(condition, locals)));
                self.step_at(body, depth + 1, locals, false);
                self.line(depth, "}");
            }
            Step::For { item, list, body } => {
                let line = format!("for {} in {} {{", self.local(item), self.expr(list, locals));
                self.line(depth, &line);
                self.step_at(body, depth + 1, locals, false);
                self.line(depth, "}");
            }
            Step::If {
                condition,
                then,
                otherwise,
            } => {
                self.line(depth, &format!("if {} {{", self.expr(condition, locals)));
                self.step_at(then, depth + 1, locals, false);
                if let Some(otherwise) = otherwise {
                    self.line(depth, "} else {");
                    self.step_at(otherwise, depth + 1, locals, false);
                }
                self.line(depth, "}");
            }
            Step::NotGenerated { text, message } => {
                self.comment(depth, "//", text);
                self.line(depth, &format!("todo!({})", in_format(message)));
            }
            Step::Switch { subject, ty, arms } => {
                let subject = self.expr(subject, locals);
                let name = self.types[*ty].clone();
                self.line(depth, &format!("match {subject} {{"));
                for arm in arms {
                    let mut unboxed = None;
                    let pattern = match &arm.pattern {
                        Pattern::Member(index) => format!("{name}::{}", self.variants[*ty][*index]),
                        Pattern::Type { variant, bind } => {
                            let read = bind.as_ref().filter(|b| arm.body.uses(b));
                            let held = match read {
                                Some(bind) => {
                                    let local = self.local(bind);
                                    if self.variant_boxed(*ty, *variant) {
                                        unboxed = Some(local.clone());
                                    }
                                    local
                                }
                                None => "_".to_string(),
                            };
                            format!("{name}::{}({held})", self.variants[*ty][*variant])
                        }
                    };
                    self.line(depth + 1, &format!("{pattern} => {{"));
                    if let Some(local) = unboxed {
                        self.line(depth + 2, &format!("let {local} = *{local};"));
                    }
                    self.step_at(&arm.body, depth + 2, locals, tail);
                    self.line(depth + 1, "}");
                }
                self.line(depth, "}");
            }
        }
    }

    /// Where a name or a field of it is kept: `entry.folder_name`, cloned once
    /// when it is read.
    fn place(&self, expr: &Expr) -> Option<String> {
        match expr {
            Expr::Name(name) => Some(self.local(name)),
            Expr::Field { value, ty, index } => Some(format!(
                "{}.{}",
                self.place(value)?,
                self.fields[*ty][*index]
            )),
            _ => None,
        }
    }

    // Borrow the receiver through nested selections. Clone only a
    // selected value that has to leave the expression.
    fn receiver(&self, expr: &Expr, locals: &Locals) -> String {
        if let Expr::Sequence { bytes, list, index } = expr {
            return super::sequence(
                crate::body_reader::ListTarget::RustList,
                *bytes,
                self.receiver(list, locals),
                index.as_ref().map(|i| self.expr(i, locals)),
            );
        }
        self.place(expr).unwrap_or_else(|| self.expr(expr, locals))
    }

    fn expr(&self, expr: &Expr, locals: &Locals) -> String {
        match expr {
            Expr::Name(name) => format!("{}.clone()", self.local(name)),
            Expr::Value(value) => self.value(value, false),
            Expr::Field { value, ty, index } => match self.place(expr) {
                Some(place) => format!("{place}.clone()"),
                None => format!(
                    "({}).{}.clone()",
                    self.expr(value, locals),
                    self.fields[*ty][*index]
                ),
            },
            Expr::Record { ty, fields } => {
                let given: Vec<String> = self.fields[*ty]
                    .iter()
                    .zip(fields)
                    .map(|(name, value)| format!("{name}: {}", self.expr(value, locals)))
                    .collect();
                format!("{} {{ {} }}", self.types[*ty], given.join(", "))
            }
            Expr::List { items, .. } => format!(
                "vec![{}]",
                items
                    .iter()
                    .map(|i| self.expr(i, locals))
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
            Expr::Not(value) => format!("!({})", self.expr(value, locals)),
            Expr::Builtin {
                builtin,
                args,
                whole,
            } => super::numeric(
                crate::body_reader::MathTarget::RustMath,
                *builtin,
                *whole,
                args.iter().map(|a| match builtin {
                    Builtin::Width | Builtin::Height => self.receiver(a, locals),
                    _ => self.expr(a, locals),
                }),
            ),
            Expr::Negate(value) => format!("-({})", self.expr(value, locals)),
            Expr::AsNumber(value) => format!("(({}) as f64)", self.expr(value, locals)),
            Expr::Grid {
                width,
                height,
                value,
                ..
            } => format!(
                "{}::new({}, {}, {})",
                self.grid,
                self.expr(width, locals),
                self.expr(height, locals),
                self.expr(value, locals)
            ),
            Expr::Sequence { index, bytes, .. } => {
                let value = self.receiver(expr, locals);
                if index.is_some() && !bytes {
                    format!("{value}.clone()")
                } else {
                    value
                }
            }
            Expr::At { grid, column, row } => {
                let grid = match self.place(grid) {
                    Some(place) => place,
                    None => format!("({})", self.receiver(grid, locals)),
                };
                format!(
                    "{grid}.at({}, {})",
                    self.expr(column, locals),
                    self.expr(row, locals)
                )
            }
            Expr::Binary {
                op,
                left,
                right,
                ty,
            } => {
                let side = |e: &Expr, right: bool| {
                    let text = self.expr(e, locals);
                    if e.bracketed(*op, right) {
                        format!("({text})")
                    } else {
                        text
                    }
                };
                let (l, r) = (side(left, false), side(right, true));
                if *op == Op::Plus {
                    match self.model.settled(ty) {
                        TypeRef::List(_) => return format!("[{l}, {r}].concat()"),
                        TypeRef::Text => return format!("format!(\"{{}}{{}}\", {l}, {r})"),
                        _ => {}
                    }
                }
                if *op == Op::Remainder {
                    use crate::body_reader::{remainder_prefix, RemainderTarget::*};
                    let prefix = remainder_prefix(if self.model.settled(ty) == TypeRef::Natural {
                        RustCount
                    } else {
                        RustWord
                    });
                    return format!("{prefix}{l}, {r})");
                }
                let sign = crate::body_reader::infix_text(*op, false);
                format!("{l} {sign} {r}")
            }
            Expr::Call { function, args } => {
                let called = &self.model.functions[*function];
                let mut given: Vec<String> = args.iter().map(|a| self.expr(a, locals)).collect();
                if !called.effects.is_empty() {
                    given.push(format!("&mut *{}", locals.effects));
                }
                let name = &self.functions[*function];
                if called.body.is_none() {
                    return format!("{}.{name}({})", locals.open, given.join(", "));
                }
                if called.needs_open {
                    given.push(locals.open.clone());
                }
                format!("{name}({})", given.join(", "))
            }
            Expr::Wrap { value, to, variant } => {
                let inner = self.expr(value, locals);
                let inner = if self.variant_boxed(*to, *variant) {
                    format!("Box::new({inner})")
                } else {
                    inner
                };
                format!(
                    "{}::{}({inner})",
                    self.types[*to], self.variants[*to][*variant]
                )
            }
            Expr::Widen {
                value,
                from,
                to,
                pairs,
            } => {
                let holds = |ty: TypeId, index: usize| match &self.model.types[ty].shape {
                    Shape::Union(variants) => matches!(variants[index], Variant::Type(_)),
                    _ => false,
                };
                let arms: Vec<String> = pairs
                    .iter()
                    .map(|(a, b)| {
                        let (given, asked) = (
                            format!("{}::{}", self.types[*from], self.variants[*from][*a]),
                            format!("{}::{}", self.types[*to], self.variants[*to][*b]),
                        );
                        if !holds(*from, *a) {
                            return format!("{given} => {asked}");
                        }
                        let held =
                            match (self.variant_boxed(*from, *a), self.variant_boxed(*to, *b)) {
                                (true, false) => "*held",
                                (false, true) => "Box::new(held)",
                                _ => "held",
                            };
                        format!("{given}(held) => {asked}({held})")
                    })
                    .collect();
                format!(
                    "match {} {{ {} }}",
                    self.expr(value, locals),
                    arms.join(", ")
                )
            }
        }
    }
}
