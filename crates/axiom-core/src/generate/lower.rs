//! From an analysis to the model: what the declarations of one file are,
//! read from the parser's declarations and from `structure.rs`.
//!
//! Nothing is guessed. A set is listed where the checker can list it and a
//! set of numbers is said where `number_grid()` can say it; a name with nothing
//! behind it stays open; a step of a body that is no `match`, no `return`
//! and no member is kept as its text. Each of these is a note at its place.
use super::dependencies::{alternatives, Alternative};
use super::model::*;
use super::names::short;
use super::Note;
use crate::analysis::{scalar, value_path, Analysis};
use crate::body_reader::{builtin_rule, infix_rule, operand_hint, OperandHint, OperandRule};
use crate::model::{Declaration, DocumentModel, Span, Token};
use crate::number_grid::{grid_output, NumberGrid};
use crate::operators::operators;
use crate::parser::{contract_parts, instance_kind, is_builtin};
use crate::render::text_of as text_in;
use crate::structure::{self, closing, dotted, structure_of, text_of, Block, Structure, Type};
use crate::syntax::{tokenize, utf16_slice};
use std::collections::BTreeMap;

/// One declaration: its file, its path and its place.
type Key = (String, Vec<String>, usize);

fn key(d: &Declaration) -> Key {
    (d.uri.clone(), d.path.clone(), d.start)
}

fn solid(tokens: &[Token]) -> Vec<Token> {
    tokens
        .iter()
        .filter(|t| t.kind != "newline" && t.kind != "comment")
        .cloned()
        .collect()
}

fn span(tokens: &[Token]) -> Span {
    Span {
        start: tokens.first().map_or(0, |t| t.start),
        end: tokens.last().map_or(0, |t| t.end),
    }
}

/// The tokens that lie in a place of the text.
fn within(tokens: &[Token], (start, end): (usize, usize)) -> Vec<Token> {
    tokens
        .iter()
        .filter(|t| t.start >= start && t.end <= end)
        .cloned()
        .collect()
}

/// The tokens of a piece of text that was cut out of the file.
fn lex(text: &str) -> Vec<Token> {
    solid(&tokenize(text).tokens)
}

/// The file name of an address.
pub(super) fn file_name(uri: &str) -> String {
    uri.rsplit('/').next().unwrap_or(uri).to_string()
}

/// `number:{m}e{e}` as its two numbers.
fn number_key(key: &str) -> Option<(i128, i32)> {
    let (m, e) = key.strip_prefix("number:")?.split_once('e')?;
    Some((m.parse().ok()?, e.parse().ok()?))
}

fn member(key: &str, written: &str) -> Member {
    let (kind, text) = if let Some(name) = key.strip_prefix("symbol:") {
        match name {
            "true" | "false" => (MemberKind::Bool, name.to_string()),
            "null" => (MemberKind::Null, name.to_string()),
            _ => (MemberKind::Name, name.to_string()),
        }
    } else if let Some((m, e)) = number_key(key) {
        (
            MemberKind::Number,
            decimal(m, e).unwrap_or_else(|| written.to_string()),
        )
    } else {
        let text = key
            .strip_prefix("string:")
            .and_then(|quoted| serde_json::from_str::<String>(quoted).ok());
        (
            MemberKind::Name,
            text.unwrap_or_else(|| written.to_string()),
        )
    };
    Member {
        key: key.to_string(),
        kind,
        text,
    }
}

// The shared Axiom intersection returns exact scaled integers.
// Narrow only at the target boundary. Never reconstruct digits from a float.
fn numbers_of(grid: NumberGrid) -> Option<Numbers> {
    let g = grid_output(grid);
    if g.unit == 0 {
        return None;
    }
    Some(Numbers {
        places: g.unit.ilog10(),
        low: (g.edges & 1 != 0).then_some(i128::from(g.low)),
        high: (g.edges & 2 != 0).then_some(i128::from(g.high)),
        step: (g.stride != 0).then_some(i128::from(g.stride)),
        from: i128::from(g.origin),
    })
}

/// `g(x)` or `A.g(x, y)`: the name that is called and what stands in its brackets.
fn call(tokens: &[Token]) -> Option<(Vec<String>, Vec<Vec<Token>>)> {
    let (path, inner) = structure::call(tokens)?;
    let args = structure::comma_parts(inner, false)?
        .into_iter()
        .map(<[Token]>::to_vec)
        .collect();
    Some((path, args))
}

/// A piece of the file without the indentation of the block it stood in:
/// its first line starts where the piece starts, the others lose what they
/// share.
fn dedent(text: &str) -> String {
    let shared = text
        .lines()
        .skip(1)
        .filter(|l| !l.trim().is_empty())
        .map(|l| l.len() - l.trim_start().len())
        .min()
        .unwrap_or(0);
    text.lines()
        .enumerate()
        .map(|(i, l)| {
            if i == 0 {
                l
            } else {
                l.get(shared..).unwrap_or("")
            }
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// What a type expression is: a type that is used as it is, or a shape that
/// needs a name of its own in the target.
enum Lowered {
    Ref(TypeRef),
    Shape(Shape),
}

/// What a body is lowered in: the function it belongs to.
struct Body {
    owner: Declaration,
    name: String,
    output: TypeRef,
    effects: Vec<EffectId>,
}

type Env = Vec<(String, TypeRef)>;

const MAX_EXPRESSION_DEPTH: usize = 64;

pub(super) struct Lowering<'a> {
    analysis: &'a Analysis,
    uri: String,
    model: Model,
    notes: Vec<Note>,
    types: BTreeMap<Key, TypeId>,
    functions: BTreeMap<Key, FunctionId>,
    effects: BTreeMap<Key, EffectId>,
    /// Names that are used and declared nowhere: each is open once.
    undeclared: BTreeMap<String, TypeId>,
    undeclared_effects: BTreeMap<String, EffectId>,
    structures: BTreeMap<String, Structure>,
    expression_depth: usize,
    /// The declaration of this file that is read now: where a note about
    /// something in another file is put.
    anchor: Span,
}

pub(super) fn lower(analysis: &Analysis, doc: &DocumentModel) -> (Model, Vec<Note>) {
    let mut lowering = Lowering {
        analysis,
        uri: doc.source.uri.clone(),
        model: Model {
            file: file_name(&doc.source.uri),
            hash: crate::stamp::hex(&crate::stamp::sha256(doc.source.text.as_bytes())),
            ..Model::default()
        },
        notes: vec![],
        types: BTreeMap::new(),
        functions: BTreeMap::new(),
        effects: BTreeMap::new(),
        undeclared: BTreeMap::new(),
        undeclared_effects: BTreeMap::new(),
        structures: BTreeMap::new(),
        expression_depth: 0,
        anchor: Span { start: 0, end: 0 },
    };
    for d in &doc.declarations {
        lowering.anchor = Span {
            start: d.start,
            end: d.end,
        };
        lowering.declaration(d);
    }
    lowering.finish()
}

impl Lowering<'_> {
    fn doc(&self, uri: &str) -> Option<&DocumentModel> {
        self.analysis.model(uri)
    }
    /// A note at a place of `uri`; what lies in another file is noted where
    /// this file uses it.
    fn note(&mut self, uri: &str, at: Span, message: String) {
        let (at, message) = if uri == self.uri {
            (at, message)
        } else {
            (
                self.anchor.clone(),
                format!("{message} (in {})", file_name(uri)),
            )
        };
        let note = Note {
            start: at.start,
            end: at.end,
            message,
        };
        if !self.notes.contains(&note) {
            self.notes.push(note);
        }
    }
    fn note_at(&mut self, d: &Declaration, message: String) {
        self.note(
            &d.uri,
            Span {
                start: d.start,
                end: d.end,
            },
            message,
        );
    }
    fn from(&self, uri: &str) -> Option<String> {
        (uri != self.uri).then(|| file_name(uri))
    }
    fn text(&self, uri: &str, start: usize, end: usize) -> String {
        self.doc(uri)
            .map(|doc| utf16_slice(&doc.source.text, start, end))
            .unwrap_or_default()
    }
    /// The declaration a block belongs to.
    fn block_of(&self, uri: &str, path: &[String]) -> Option<&Declaration> {
        self.doc(uri)?
            .declarations
            .iter()
            .find(|p| p.path == path && !["value", "const", "function"].contains(&p.kind.as_str()))
    }
    /// Inside an instance or a function body nothing is declared that is
    /// generated on its own.
    fn inside(&self, d: &Declaration) -> bool {
        d.scope.iter().any(|s| s.starts_with('@'))
            || (1..=d.scope.len()).any(|n| {
                self.block_of(&d.uri, &d.scope[..n])
                    .is_some_and(|p| instance_kind(&p.kind))
            })
    }
    /// A declaration is a type when it is declared as one, or when it is a
    /// name given to a set: `Tone = {plain, loud}`, `Other = Tone`.
    fn is_type(&self, d: &Declaration, depth: usize) -> bool {
        if d.kind == "set" {
            return true;
        }
        if !["value", "const"].contains(&d.kind.as_str())
            || d.annotation.as_ref().is_some_and(|a| !a.is_empty())
        {
            return false;
        }
        let value = solid(d.value.as_deref().unwrap_or_default());
        if value.is_empty() || value_path(&value).is_some() {
            return false;
        }
        if let Some(path) = dotted(&value) {
            if path.len() == 1 {
                if ["true", "false", "null"].contains(&path[0].as_str()) {
                    return false;
                }
                if is_builtin(&path[0]) {
                    return true;
                }
            }
            // Names that lead only to each other end at no value: `Loop =
            // Loop` is a set nobody lists, which is left open and named.
            return depth >= 16
                || matches!(self.analysis.named(&path, d).as_slice(), [t] if self.is_type(t, depth + 1));
        }
        // A text or a number is a value; everything else says a set.
        !(scalar(&value).is_some() || matches!(value.as_slice(), [t] if t.kind == "string"))
    }
    /// The type a value is a field of: a type with a block and no `=`.
    fn field_of(&self, d: &Declaration) -> bool {
        !d.scope.is_empty()
            && self
                .block_of(&d.uri, &d.scope)
                .is_some_and(|p| p.kind == "set" && p.value.is_none())
    }

    fn declaration(&mut self, d: &Declaration) {
        if self.inside(d) {
            return;
        }
        match d.kind.as_str() {
            "set" => {
                self.type_of(d);
            }
            "effect" => {
                self.effect_of(d);
            }
            "function" => {
                self.function_of(d);
            }
            kind if instance_kind(kind) => {
                let of = text_of(&solid(d.annotation.as_deref().unwrap_or_default()));
                self.note_at(
                    d,
                    format!("not generated: {} is an instance of {of}", d.path.join(".")),
                );
            }
            "value" | "const" => {
                if self.is_type(d, 0) {
                    self.type_of(d);
                } else if !self.field_of(d) {
                    self.constant(d);
                }
            }
            _ => {}
        }
    }

    // Types.

    fn type_of(&mut self, d: &Declaration) -> TypeId {
        if let Some(id) = self.types.get(&key(d)) {
            return *id;
        }
        let id = self.model.types.len();
        self.types.insert(key(d), id);
        let name = Name::declared(&d.scope, &d.name);
        let value = solid(d.value.as_deref().unwrap_or_default());
        let written = if value.is_empty() {
            name.axiom.clone()
        } else {
            format!("{} = {}", d.name, text_of(&value))
        };
        self.model.types.push(TypeDef {
            name: name.clone(),
            written,
            at: Span {
                start: d.start,
                end: d.end,
            },
            from: self.from(&d.uri),
            shape: Shape::Open,
        });
        let shape = if value.is_empty() {
            let shape = self.record_of(d, &name);
            if shape == Shape::Open {
                self.note_at(d, format!("open: {}", name.axiom));
            }
            shape
        } else {
            match self.expression(&value, d, &name) {
                Lowered::Shape(shape) => shape,
                Lowered::Ref(TypeRef::Named(same)) if same == id => {
                    self.note_at(d, format!("open: {} names itself", name.axiom));
                    Shape::Open
                }
                Lowered::Ref(ty) => Shape::Alias(ty),
            }
        };
        self.model.types[id].shape = shape;
        id
    }

    /// The fields of a type with a block; a type without fields is open.
    fn record_of(&mut self, d: &Declaration, name: &Name) -> Shape {
        let children: Vec<Declaration> = self
            .doc(&d.uri)
            .map(|doc| {
                doc.declarations
                    .iter()
                    .filter(|c| {
                        c.scope == d.path
                            && ["value", "const"].contains(&c.kind.as_str())
                            && !self.is_type(c, 0)
                    })
                    .cloned()
                    .collect()
            })
            .unwrap_or_default();
        let mut fields: Vec<Field> = vec![];
        for c in &children {
            let annotation = solid(c.annotation.as_deref().unwrap_or_default());
            let value = solid(c.value.as_deref().unwrap_or_default());
            let at = Span {
                start: c.start,
                end: c.end,
            };
            let field = if annotation.is_empty() {
                self.inferred(&value, c, 0).map(|(ty, value)| Field {
                    name: c.name.clone(),
                    ty,
                    default: Some(value),
                    at,
                })
            } else {
                let ty = self.reference(&annotation, c, &name.with(&c.name));
                let default = if value.is_empty() {
                    None
                } else {
                    let default = self.value(&value, c, &ty, 0);
                    if default.is_none() {
                        self.note_at(
                            c,
                            format!(
                                "not generated: the value {} gives {} ({})",
                                name.axiom,
                                c.name,
                                short(&text_of(&value))
                            ),
                        );
                    }
                    default
                };
                Some(Field {
                    name: c.name.clone(),
                    ty,
                    default,
                    at,
                })
            };
            match field {
                Some(field) if fields.iter().all(|f| f.name != field.name) => fields.push(field),
                Some(_) => self.note_at(
                    c,
                    format!(
                        "not generated: {} has the field {} twice",
                        name.axiom, c.name
                    ),
                ),
                None => self.note_at(
                    c,
                    format!("not generated: the field {} of {}", c.name, name.axiom),
                ),
            }
        }
        if fields.is_empty() {
            Shape::Open
        } else {
            Shape::Record(fields)
        }
    }

    /// A type where it is used. A shape without a name of its own gets
    /// `name`: the set `{saved, failed}` in the contract of `save` is
    /// `save` + `Output`.
    fn reference(&mut self, tokens: &[Token], owner: &Declaration, name: &Name) -> TypeRef {
        match self.expression(tokens, owner, name) {
            Lowered::Ref(ty) => ty,
            Lowered::Shape(shape) => {
                let id = self.model.types.len();
                self.model.types.push(TypeDef {
                    name: name.clone(),
                    written: text_of(tokens),
                    at: span(tokens),
                    from: self.from(&owner.uri),
                    shape,
                });
                TypeRef::Named(id)
            }
        }
    }

    fn expression(&mut self, tokens: &[Token], owner: &Declaration, name: &Name) -> Lowered {
        let ts = solid(tokens);
        if ts.is_empty() {
            return Lowered::Ref(TypeRef::Unit);
        }
        let at = span(&ts);
        if let Some(path) = dotted(&ts) {
            return self.named(&path, owner, at);
        }
        if let Some(members) = self.analysis.finite_members(&ts, owner) {
            return Lowered::Shape(Shape::Members(
                members
                    .iter()
                    .map(|(key, shown)| member(key, shown))
                    .collect(),
            ));
        }
        if let Some((grid, gaps)) = self.analysis.number_grid(&ts, owner) {
            return self.numbers(grid, gaps, &ts, owner);
        }
        let Some(ty) = structure::read_type(&ts) else {
            return Lowered::Ref(TypeRef::Unit);
        };
        self.structural(&ty, &ts, owner, name)
    }

    /// One name: a builtin set, a declared type, or a name nothing declares.
    fn named(&mut self, path: &[String], owner: &Declaration, at: Span) -> Lowered {
        let said = path.join(".");
        if let [one] = path {
            if let Some(ty) = primitive(one) {
                return Lowered::Ref(ty);
            }
            if is_builtin(one) {
                self.note(
                    &owner.uri,
                    at,
                    format!("not generated: {said} without what it holds; kept open"),
                );
                return Lowered::Shape(Shape::Open);
            }
        }
        let found = self.analysis.named(path, owner);
        let why = match found.as_slice() {
            [d] if self.is_type(d, 0) => return Lowered::Ref(TypeRef::Named(self.type_of(d))),
            [d] => format!("open: {said} names a {}, not a set", d.kind),
            [] => format!("open: {said} is not declared"),
            _ => format!("open: {said} is declared more than once"),
        };
        self.note(&owner.uri, at.clone(), why);
        let id = match self.undeclared.get(&said) {
            Some(id) => *id,
            None => {
                let id = self.model.types.len();
                let (name, scope) = path.split_last().expect("a path has a name");
                self.model.types.push(TypeDef {
                    name: Name::declared(scope, name),
                    written: said.clone(),
                    at,
                    from: None,
                    shape: Shape::Open,
                });
                self.undeclared.insert(said, id);
                id
            }
        };
        Lowered::Ref(TypeRef::Named(id))
    }

    fn numbers(
        &mut self,
        bounds: NumberGrid,
        gaps: bool,
        ts: &[Token],
        owner: &Declaration,
    ) -> Lowered {
        let said = text_of(ts);
        if gaps {
            self.note(
                &owner.uri,
                span(ts),
                format!(
                    "{said}: numbers are missing between its ends, which bounds cannot say; generated as a plain number"
                ),
            );
            return Lowered::Ref(TypeRef::Number);
        }
        let Some(numbers) = numbers_of(bounds) else {
            self.note(
                &owner.uri,
                span(ts),
                format!("{said}: its ends and its step are not said exactly; generated as a plain number"),
            );
            return Lowered::Ref(TypeRef::Number);
        };
        let whole = numbers.places == 0 && numbers.step == Some(1) && numbers.from == 0;
        match (numbers.low, numbers.high, numbers.step) {
            (None, None, None) => Lowered::Ref(TypeRef::Number),
            (None, None, _) if whole => Lowered::Ref(TypeRef::Integer),
            (Some(0), None, _) if whole => Lowered::Ref(TypeRef::Natural),
            _ => Lowered::Shape(Shape::Numbers(numbers)),
        }
    }

    fn structural(&mut self, ty: &Type, ts: &[Token], owner: &Declaration, name: &Name) -> Lowered {
        let said = text_of(ts);
        let at = span(ts);
        match ty {
            Type::Record { fields, .. } if fields.iter().all(|f| f.name.is_none()) => {
                let items = fields
                    .iter()
                    .enumerate()
                    .map(|(i, f)| {
                        let part = within(ts, structure::bounds(&f.ty));
                        self.reference(&part, owner, &name.with(&format!("{}", i + 1)))
                    })
                    .collect();
                Lowered::Ref(TypeRef::Tuple(items))
            }
            Type::Record { fields, .. } => {
                let mut out: Vec<Field> = vec![];
                for (i, f) in fields.iter().enumerate() {
                    let field = f.name.clone().unwrap_or_else(|| format!("item{}", i + 1));
                    let part = within(ts, structure::bounds(&f.ty));
                    let ty = self.reference(&part, owner, &name.with(&field));
                    if out.iter().any(|known| known.name == field) {
                        self.note(
                            &owner.uri,
                            Span {
                                start: f.start,
                                end: f.end,
                            },
                            format!("not generated: {} has the field {field} twice", name.axiom),
                        );
                        continue;
                    }
                    out.push(Field {
                        name: field,
                        ty,
                        default: None,
                        at: Span {
                            start: f.start,
                            end: f.end,
                        },
                    });
                }
                Lowered::Shape(Shape::Record(out))
            }
            Type::Union { options, .. } => {
                let mut variants: Vec<Variant> = vec![];
                for (i, option) in options.iter().enumerate() {
                    let part = within(ts, structure::bounds(option));
                    // A set that is listed in place gives its members; a name stays a type.
                    let listed = match dotted(&part) {
                        Some(_) => None,
                        None => self.analysis.finite_members(&part, owner),
                    };
                    let found: Vec<Variant> = match listed {
                        Some(members) => members
                            .iter()
                            .map(|(key, shown)| Variant::Member(member(key, shown)))
                            .collect(),
                        None => vec![Variant::Type(self.reference(
                            &part,
                            owner,
                            &name.with(&format!("{}", i + 1)),
                        ))],
                    };
                    for variant in found {
                        if !variants.contains(&variant) {
                            variants.push(variant);
                        }
                    }
                }
                Lowered::Shape(Shape::Union(variants))
            }
            Type::Of { count, set, .. } => {
                self.note(
                    &owner.uri,
                    at,
                    format!("{said}: generated as a list; that it holds {count} is not checked"),
                );
                let part = within(ts, structure::bounds(set));
                Lowered::Ref(TypeRef::List(Box::new(self.reference(
                    &part,
                    owner,
                    &name.with("Item"),
                ))))
            }
            Type::Apply {
                name: applied,
                args,
                ..
            } if applied == "List" && args.len() == 1 => {
                let part = within(ts, structure::bounds(&args[0]));
                Lowered::Ref(TypeRef::List(Box::new(self.reference(
                    &part,
                    owner,
                    &name.with("Item"),
                ))))
            }
            Type::Apply {
                name: applied,
                args,
                ..
            } if applied == "Grid" && args.len() == 1 => {
                let part = within(ts, structure::bounds(&args[0]));
                Lowered::Ref(TypeRef::Grid(Box::new(self.reference(
                    &part,
                    owner,
                    &name.with("Cell"),
                ))))
            }
            Type::Name { name: path, .. } => {
                let path: Vec<String> = path.split('.').map(String::from).collect();
                self.named(&path, owner, at)
            }
            Type::Apply { .. } | Type::Set { .. } | Type::Unknown { .. } => {
                self.note(
                    &owner.uri,
                    at,
                    format!("not generated: {said} is not read as a set; kept open"),
                );
                Lowered::Shape(Shape::Open)
            }
        }
    }

    // Effects.

    fn effect_of(&mut self, d: &Declaration) -> EffectId {
        if let Some(id) = self.effects.get(&key(d)) {
            return *id;
        }
        let id = self.model.effects.len();
        self.effects.insert(key(d), id);
        let name = Name::declared(&d.scope, &d.name);
        self.note_at(d, format!("open: {}", name.axiom));
        self.model.effects.push(Effect {
            name,
            at: Span {
                start: d.start,
                end: d.end,
            },
            from: self.from(&d.uri),
        });
        id
    }

    /// The effects a contract names after `!`.
    fn effects_of(&mut self, tokens: &[Token], owner: &Declaration) -> Vec<EffectId> {
        let mut out = vec![];
        let inner: Vec<Token> = tokens
            .iter()
            .filter(|t| !["{", "}"].contains(&t.text.as_str()))
            .cloned()
            .collect();
        for item in inner.split(|t| t.text == ",") {
            let Some(path) = dotted(item) else { continue };
            let found = self.analysis.named(&path, owner);
            let id = match found.as_slice() {
                [d] if d.kind == "effect" => self.effect_of(d),
                _ => {
                    let said = path.join(".");
                    self.note(
                        &owner.uri,
                        span(item),
                        format!("open: {said} is not declared as an effect"),
                    );
                    match self.undeclared_effects.get(&said) {
                        Some(id) => *id,
                        None => {
                            let id = self.model.effects.len();
                            let (name, scope) = path.split_last().expect("a path has a name");
                            self.model.effects.push(Effect {
                                name: Name::declared(scope, name),
                                at: span(item),
                                from: None,
                            });
                            self.undeclared_effects.insert(said, id);
                            id
                        }
                    }
                }
            };
            if !out.contains(&id) {
                out.push(id);
            }
        }
        out
    }

    // Values.

    fn constant(&mut self, d: &Declaration) {
        let name = Name::declared(&d.scope, &d.name);
        let annotation = solid(d.annotation.as_deref().unwrap_or_default());
        let value = solid(d.value.as_deref().unwrap_or_default());
        if value.is_empty() {
            self.note_at(d, format!("open: {} has no value", name.axiom));
            return;
        }
        let found = if annotation.is_empty() {
            self.inferred(&value, d, 0)
        } else {
            // A set written in place is named after the value, as a type.
            let set = Name {
                own: false,
                ..name.clone()
            };
            let ty = self.reference(&annotation, d, &set);
            self.value(&value, d, &ty, 0).map(|value| (ty, value))
        };
        let Some((ty, held)) = found else {
            self.note_at(
                d,
                format!(
                    "not generated: the value of {} ({})",
                    name.axiom,
                    short(&text_of(&value))
                ),
            );
            return;
        };
        let written = if annotation.is_empty() {
            format!("{} = {}", d.name, text_of(&value))
        } else {
            format!("{}: {} = {}", d.name, text_of(&annotation), text_of(&value))
        };
        self.model.constants.push(Constant {
            name,
            written,
            at: Span {
                start: d.start,
                end: d.end,
            },
            ty,
            value: held,
        });
    }

    /// What a pointer ends in: `-> other.value` is followed, also through
    /// further pointers, to the one value it means, as the checker does it.
    fn pointed(
        &self,
        tokens: &[Token],
        owner: &Declaration,
        depth: usize,
    ) -> Option<(Vec<Token>, Declaration)> {
        let Some(path) = value_path(tokens) else {
            return Some((tokens.to_vec(), owner.clone()));
        };
        let found = self.analysis.named(&path, owner);
        let [d] = found.as_slice() else { return None };
        if d.kind == "function" || depth > 16 {
            return None;
        }
        let value = solid(d.value.as_deref()?);
        self.pointed(&value, d, depth + 1)
    }

    /// A value that is held against a type.
    fn value(
        &self,
        tokens: &[Token],
        owner: &Declaration,
        ty: &TypeRef,
        depth: usize,
    ) -> Option<Value> {
        // Defaults and constants are read before finish opens cyclic aliases.
        if depth >= MAX_EXPRESSION_DEPTH {
            return None;
        }
        let (ts, owner) = self.pointed(&solid(tokens), owner, depth)?;
        if let TypeRef::List(item) = self.model.settled(ty) {
            // A combination: `white + black`.
            let items: Option<Vec<Value>> = ts
                .split(|t| t.text == "+")
                .map(|one| self.value(one, &owner, &item, depth + 1))
                .collect();
            return items.map(Value::List);
        }
        self.scalar(&ts, ty, depth)
    }

    fn scalar(&self, ts: &[Token], ty: &TypeRef, depth: usize) -> Option<Value> {
        let settled = self.model.settled(ty);
        if settled == TypeRef::Text {
            return match ts {
                [t] => text_in(t).map(Value::Text),
                _ => None,
            };
        }
        let key = scalar(ts)?.key;
        match settled {
            TypeRef::Named(id) if matches!(self.model.types[id].shape, Shape::Union(_)) => {
                super::dependencies::union_literal(
                    &self.model,
                    id,
                    &key,
                    MAX_EXPRESSION_DEPTH.saturating_sub(depth),
                    |inner| self.atom(ts, inner, self.model.settled(inner), &key),
                )
            }
            _ => self.atom(ts, ty, settled, &key),
        }
    }

    fn atom(&self, ts: &[Token], ty: &TypeRef, settled: TypeRef, key: &str) -> Option<Value> {
        let number = |whole: bool, natural: bool| {
            let (m, e) = number_key(key)?;
            if whole && e < 0 || natural && m < 0 {
                return None;
            }
            Some(Value::Number {
                ty: ty.clone(),
                text: decimal(m, e)?,
            })
        };
        match settled {
            TypeRef::Text => match ts {
                [t] => text_in(t).map(Value::Text),
                _ => None,
            },
            TypeRef::Bool => match key {
                "symbol:true" => Some(Value::Bool(true)),
                "symbol:false" => Some(Value::Bool(false)),
                _ => None,
            },
            TypeRef::Number => number(false, false),
            TypeRef::Integer => number(true, false),
            TypeRef::Natural => number(true, true),
            TypeRef::Named(id) => match &self.model.types[id].shape {
                Shape::Members(members) => members
                    .iter()
                    .position(|m| m.key == key)
                    .map(|index| Value::Member { ty: id, index }),
                Shape::Numbers(set) => {
                    let (m, e) = number_key(key)?;
                    set.holds(m, e).then_some(())?;
                    Some(Value::Number {
                        ty: TypeRef::Named(id),
                        text: decimal(m, e)?,
                    })
                }
                _ => None,
            },
            _ => None,
        }
    }

    /// A value with no type written beside it: a number, a text, a truth
    /// value, or a name that is taken as the text it is.
    fn inferred(
        &self,
        tokens: &[Token],
        owner: &Declaration,
        depth: usize,
    ) -> Option<(TypeRef, Value)> {
        let (ts, _) = self.pointed(&solid(tokens), owner, depth)?;
        if let [t] = ts.as_slice() {
            if t.kind == "string" {
                return Some((TypeRef::Text, Value::Text(text_in(t)?)));
            }
        }
        let key = scalar(&ts)?.key;
        if let Some((m, e)) = number_key(&key) {
            return Some((
                TypeRef::Number,
                Value::Number {
                    ty: TypeRef::Number,
                    text: decimal(m, e)?,
                },
            ));
        }
        match key.strip_prefix("symbol:")? {
            "true" => Some((TypeRef::Bool, Value::Bool(true))),
            "false" => Some((TypeRef::Bool, Value::Bool(false))),
            "null" => None,
            name => Some((TypeRef::Text, Value::Text(name.to_string()))),
        }
    }

    // Functions.

    fn structure_of(&mut self, uri: &str) -> &Structure {
        if !self.structures.contains_key(uri) {
            let read = self.doc(uri).map(structure_of).unwrap_or_default();
            self.structures.insert(uri.to_string(), read);
        }
        &self.structures[uri]
    }

    fn function_of(&mut self, d: &Declaration) -> FunctionId {
        if let Some(id) = self.functions.get(&key(d)) {
            return *id;
        }
        let name = Name::declared(&d.scope, &d.name);
        let annotation = solid(d.annotation.as_deref().unwrap_or_default());
        let (params, output, effects) = match contract_parts(&annotation) {
            Some(contract) => {
                let params = self.params(contract.input, d, &name);
                let output = self.reference(contract.output, d, &name.with("Output"));
                let effects = match contract.effects {
                    Some(effects) => self.effects_of(effects, d),
                    None => {
                        self.note_at(d, format!("open: {} does not say its effects", name.axiom));
                        vec![]
                    }
                };
                (params, output, effects)
            }
            None => {
                self.note_at(
                    d,
                    format!("not generated: the contract of {} is not read", name.axiom),
                );
                (vec![], TypeRef::Unit, vec![])
            }
        };
        let id = self.model.functions.len();
        self.functions.insert(key(d), id);
        self.model.functions.push(Function {
            name: name.clone(),
            written: format!("{}: {}", d.name, text_of(&annotation)),
            at: Span {
                start: d.start,
                end: d.end,
            },
            from: self.from(&d.uri),
            params,
            output: output.clone(),
            effects: effects.clone(),
            body: None,
            needs_open: false,
        });
        let block = self
            .structure_of(&d.uri)
            .functions
            .iter()
            .find(|f| f.path == d.path && f.start == d.start)
            .and_then(|f| f.body.clone());
        match block {
            Some(block) => {
                let body = Body {
                    owner: d.clone(),
                    name: name.axiom.clone(),
                    output,
                    effects,
                };
                let step = self.body(id, &body, &block);
                self.model.functions[id].body = Some(if step.falls_through() {
                    let at = Span {
                        start: block.start,
                        end: block.end,
                    };
                    self.not_generated(
                        &d.uri,
                        at,
                        self.text(&d.uri, block.start, block.end),
                        format!("{} can finish without returning a value", body.name),
                    )
                } else {
                    step
                });
            }
            None if d.value.as_ref().is_some_and(|v| !v.is_empty()) => self.note_at(
                d,
                format!(
                    "open: {} (what stands after `=` is not a block of cases)",
                    name.axiom
                ),
            ),
            None => self.note_at(d, format!("open: {}", name.axiom)),
        }
        id
    }

    /// What a function takes: one parameter, or one for each part of a tuple.
    fn params(&mut self, input: &[Token], owner: &Declaration, name: &Name) -> Vec<Param> {
        let ts = solid(input);
        if ts.first().is_some_and(|t| t.text == "(") {
            if let Some(Type::Record { fields, .. }) = structure::read_type(&ts) {
                let mut params: Vec<Param> = vec![];
                for (i, f) in fields.iter().enumerate() {
                    let part = within(&ts, structure::bounds(&f.ty));
                    let ty = self.reference(&part, owner, &name.with(&format!("Input{}", i + 1)));
                    let wanted = f.name.clone().unwrap_or_else(|| format!("input{}", i + 1));
                    let taken = params.iter().any(|p| p.name == wanted);
                    params.push(Param {
                        name: if taken {
                            format!("input{}", i + 1)
                        } else {
                            wanted
                        },
                        ty,
                    });
                }
                return params;
            }
        }
        match self.reference(&ts, owner, &name.with("Input")) {
            TypeRef::Unit => vec![],
            ty => vec![Param {
                name: "input".into(),
                ty,
            }],
        }
    }

    /// A step that is not generated: it keeps its text, says why when it is
    /// run, and is a note at its place.
    fn not_generated(&mut self, uri: &str, at: Span, text: String, why: String) -> Step {
        let message = format!("not generated: {why}");
        self.note(uri, at, message.clone());
        Step::NotGenerated {
            text: dedent(&text),
            message,
        }
    }

    fn body(&mut self, id: FunctionId, body: &Body, block: &Block) -> Step {
        let uri = body.owner.uri.clone();
        let at = Span {
            start: block.start,
            end: block.end,
        };
        let whole = self.text(&uri, block.start, block.end);
        let params = self.model.functions[id].params.clone();
        // Only infer a short binder where the input rules out a finite
        // pattern. Named cases still take the existing dispatch path.
        let binds = match block.cases.as_slice() {
            [case] if !case.binds.is_empty() => case.binds.clone(),
            [case]
                if params.iter().any(|p| match self.model.settled(&p.ty) {
                    TypeRef::Named(id) => matches!(
                        self.model.types[id].shape,
                        Shape::Record(_) | Shape::Numbers(_)
                    ),
                    TypeRef::Unit => false,
                    _ => true,
                }) =>
            {
                structure::short_parameters(&lex(&case.label), params.len())
            }
            _ => Vec::new(),
        };
        match block.cases.as_slice() {
            [] => self.not_generated(&uri, at, whole, format!("{} has no case", body.name)),
            // `order in Order => …` names what comes in.
            [case] if !binds.is_empty() => {
                let twice = (1..binds.len()).any(|i| binds[..i].contains(&binds[i]));
                if binds.len() != params.len() || twice {
                    return self.not_generated(
                        &uri,
                        at,
                        whole,
                        format!(
                            "the case of {} names {} and the contract takes {}",
                            body.name,
                            binds.len(),
                            params.len()
                        ),
                    );
                }
                let mut env = Env::new();
                for (i, bind) in binds.iter().enumerate() {
                    self.model.functions[id].params[i].name = bind.clone();
                    env.push((bind.clone(), params[i].ty.clone()));
                }
                self.step(&case.body, case.end, body, &env)
            }
            // `small => …` routes the members of what comes in.
            _ if params.len() == 1 => {
                let subject = Expr::Name(params[0].name.clone());
                let env = vec![(params[0].name.clone(), params[0].ty.clone())];
                self.switch(subject, &params[0].ty, block, body, &env)
            }
            _ => self.not_generated(
                &uri,
                at,
                whole,
                format!("the cases of {} route more than one input", body.name),
            ),
        }
    }

    /// One step of a body. `end` is where the case ends: text after the
    /// step that the structure did not read makes the whole case unread.
    fn step(&mut self, step: &structure::Step, end: usize, body: &Body, env: &Env) -> Step {
        let uri = body.owner.uri.clone();
        match step {
            structure::Step::Match {
                subject,
                block,
                start,
                end: last,
                ..
            } => {
                let at = Span {
                    start: *start,
                    end: end.max(*last),
                };
                let text = self.text(&uri, at.start, at.end);
                if *last != end {
                    return self.not_generated(
                        &uri,
                        at,
                        text,
                        "a match that is followed by more steps".into(),
                    );
                }
                match self.value_of(&lex(subject), None, body, env) {
                    Ok((subject, ty)) => self.switch(subject, &ty, block, body, env),
                    Err(why) => self.not_generated(&uri, at, text, why),
                }
            }
            structure::Step::Return {
                text, start, end, ..
            } => match self.value_of(&lex(text), Some(&body.output), body, env) {
                Ok((value, _)) => Step::Return(value),
                Err(why) => {
                    let at = Span {
                        start: *start,
                        end: *end,
                    };
                    let text = self.text(&uri, at.start, at.end);
                    self.not_generated(&uri, at, text, why)
                }
            },
            structure::Step::Other { start, end, .. } => {
                let at = Span {
                    start: *start,
                    end: *end,
                };
                let text = self.text(&uri, at.start, at.end);
                let tokens: Vec<Token> = self
                    .doc(&uri)
                    .map(|doc| {
                        let from = doc.tokens.partition_point(|t| t.start < *start);
                        let tail = &doc.tokens[from..];
                        tail[..tail.partition_point(|t| t.end <= *end)]
                            .iter()
                            .filter(|t| t.kind != "comment")
                            .cloned()
                            .collect()
                    })
                    .unwrap_or_default();
                let ts = solid(&tokens);
                // A single expression after the case arrow returns its
                // value. A braced block still needs a return on every path.
                if structure::expression_case(&tokens) {
                    return match self.value_of(&ts, Some(&body.output), body, env) {
                        Ok((value, _)) => Step::Return(value),
                        Err(why) => self.not_generated(&uri, at, text, why),
                    };
                }
                // `{ … }` around one step is that step.
                let braced = tokens.first().is_some_and(|t| t.text == "{")
                    && closing(&tokens, 0) == Some(tokens.len() - 1);
                if braced {
                    // The step starts at its first word: the line break after `{` is not part of it.
                    let inner: Vec<Token> = tokens[1..tokens.len() - 1]
                        .iter()
                        .skip_while(|t| t.kind == "newline")
                        .cloned()
                        .collect();
                    let inner = structure::step(&inner);
                    let last = ts.len().checked_sub(2).map(|i| ts[i].end);
                    if !matches!(inner, structure::Step::Other { .. }) {
                        if let Some(last) = last {
                            return self.step(&inner, last, body, env);
                        }
                    }
                }
                // Steps one after the other: `let`, `var`, an assignment,
                // a call, `for`, `if`, `match` and `return` (docs/sketch/46-tree.axiom).
                let steps = if braced {
                    &tokens[1..tokens.len() - 1]
                } else {
                    &tokens
                };
                match self.block(steps, body, env) {
                    Ok(step) => step,
                    Err(why) => self.not_generated(&uri, at, text.clone(), why),
                }
            }
        }
    }

    /// Steps one after the other, each on its line. A name a step binds is
    /// known to the steps after it in the same block.
    fn block(&mut self, tokens: &[Token], body: &Body, env: &Env) -> Result<Step, String> {
        let mut env = env.clone();
        let lines = structure::statements(tokens);
        if lines.is_empty() {
            return Err("an empty block".into());
        }
        let mut steps = Vec::with_capacity(lines.len());
        for line in lines {
            steps.push(self.statement(line, body, &mut env)?);
        }
        Ok(if steps.len() == 1 {
            steps.pop().unwrap()
        } else {
            Step::Block(steps)
        })
    }

    fn statement(&mut self, line: &[Token], body: &Body, env: &mut Env) -> Result<Step, String> {
        let ts = solid(line);
        let said = short(&text_of(&ts));
        let first = ts.first().map(|t| t.text.as_str()).unwrap_or("");
        match first {
            "return" => Ok(Step::Return(
                self.value_of(&ts[1..], Some(&body.output.clone()), body, env)?
                    .0,
            )),
            "let" | "var" => {
                let name = ts
                    .get(1)
                    .filter(|t| t.kind == "id")
                    .ok_or_else(|| format!("{first} without a name ({said})"))?
                    .text
                    .clone();
                let equals = structure::top_level(&ts, "=")
                    .ok_or_else(|| format!("{first} {name} without a value"))?;
                let ty = if ts.get(2).is_some_and(|t| t.text == ":") {
                    let owner = body.owner.clone();
                    let named = Name::declared(&owner.scope, &owner.name).with(&name);
                    Some(self.reference(&ts[3..equals], &owner, &named))
                } else {
                    None
                };
                let (value, given) = self.value_of(&ts[equals + 1..], ty.as_ref(), body, env)?;
                let ty = ty.unwrap_or(given);
                env.push((name.clone(), ty.clone()));
                if first == "var" {
                    // A name no word is: what a var binds may be given a new value.
                    env.push((format!("var {name}"), ty.clone()));
                }
                Ok(Step::Let {
                    name,
                    ty,
                    mutable: first == "var",
                    value,
                })
            }
            "for" | "each" => {
                let round = structure::loop_parts(line, 0)
                    .filter(|r| r.next == line.len())
                    .ok_or_else(|| {
                        format!("{first} needs a name, `in`, a sequence and a block ({said})")
                    })?;
                let item = round.item.to_owned();
                let mut inner = env.clone();
                match round.over {
                    structure::Over::Range(from, to, step) => {
                        let mut integer = |t| {
                            self.value_of(&solid(t), Some(&TypeRef::Integer), body, env)
                                .map(|v| v.0)
                        };
                        let from = integer(from)?;
                        let to = integer(to)?;
                        let step = step.map(integer).transpose()?;
                        inner.push((item.clone(), TypeRef::Integer));
                        let steps = self.block(round.inside, body, &inner)?;
                        let parallel = if first == "each" {
                            independent(&item, &steps, env, &self.model)?
                        } else {
                            None
                        };
                        Ok(Step::Range {
                            item,
                            from,
                            to,
                            step,
                            body: Box::new(steps),
                            parallel,
                        })
                    }
                    structure::Over::List(tokens) => {
                        let tokens = solid(tokens);
                        if first == "each" {
                            return Err(format!(
                                "each counts whole numbers, `each {item} in a..b`, and {} is no range",
                                text_of(&tokens),
                            ));
                        }
                        let (list, ty) = self.value_of(&tokens, None, body, env)?;
                        let TypeRef::List(of) = self.model.settled(&ty) else {
                            let label = self.model.label(&ty);
                            let article = if label.starts_with(['A', 'E', 'I', 'O', 'U']) {
                                "an"
                            } else {
                                "a"
                            };
                            return Err(format!(
                                "for goes over a list, and {} is {article} {label}",
                                text_of(&tokens),
                            ));
                        };
                        inner.push((item.clone(), *of));
                        let steps = self.block(round.inside, body, &inner)?;
                        Ok(Step::For {
                            item,
                            list,
                            body: Box::new(steps),
                        })
                    }
                }
            }
            "while" => {
                let part = structure::control(line, 0)
                    .filter(|p| p.next == line.len())
                    .ok_or_else(|| format!("while without a block ({said})"))?;
                let test = part
                    .condition
                    .ok_or_else(|| format!("while without a condition ({said})"))?;
                let (condition, _) =
                    self.value_of(&solid(test), Some(&TypeRef::Bool), body, env)?;
                let steps = self.block(part.inside, body, env)?;
                Ok(Step::While {
                    condition,
                    body: Box::new(steps),
                })
            }
            "if" => {
                let (arms, _) = structure::branches(line, 0)
                    .filter(|(_, next)| *next == line.len())
                    .ok_or_else(|| format!("incomplete conditional ({said})"))?;
                let mut cases = Vec::with_capacity(arms.len());
                for arm in arms {
                    let test = arm
                        .condition
                        .map(|t| {
                            self.value_of(&solid(t), Some(&TypeRef::Bool), body, env)
                                .map(|v| v.0)
                        })
                        .transpose()?;
                    cases.push((test, self.block(arm.inside, body, env)?));
                }
                Ok(Step::If(cases))
            }
            "match" => {
                let step = structure::step(line);
                // A match that is not read as one would come back here.
                if !matches!(step, structure::Step::Match { .. }) {
                    return Err(format!(
                        "a match names the type of what it matches, `match x: T {{` ({said})"
                    ));
                }
                let last = ts.last().map_or(0, |t| t.end);
                Ok(self.step(&step, last, body, env))
            }
            _ => {
                if let [name, eq, ..] = ts.as_slice() {
                    if name.kind == "id" && eq.text == "=" {
                        let Some(ty) = var_of(env, &name.text) else {
                            return Err(format!(
                                "{} is given a value and no var binds it",
                                name.text
                            ));
                        };
                        let (value, _) = self.value_of(&ts[2..], Some(&ty), body, env)?;
                        return Ok(Step::Assign {
                            name: name.text.clone(),
                            ty,
                            value,
                        });
                    }
                }
                if let [name, open, ..] = ts.as_slice() {
                    if name.kind == "id"
                        && open.text == "("
                        && closing(&ts, 1) == Some(ts.len() - 1)
                    {
                        let (value, _) = self.value_of(&ts, None, body, env)?;
                        if matches!(value, Expr::Call { .. }) {
                            return Ok(Step::Call(value));
                        }
                    }
                }
                // `q[i, j] = value`: one cell of a grid a var holds.
                if let [name, open, ..] = ts.as_slice() {
                    if name.kind == "id" && open.text == "[" {
                        if let Some(close) = closing(&ts, 1) {
                            if ts.get(close + 1).is_some_and(|t| t.text == "=") {
                                let Some(ty) = var_of(env, &name.text) else {
                                    return Err(format!(
                                        "{} is given a value and no var binds it",
                                        name.text
                                    ));
                                };
                                let TypeRef::Grid(cell) = self.model.settled(&ty) else {
                                    return Err(format!(
                                        "{} is a {} and no grid ({said})",
                                        name.text,
                                        self.model.label(&ty)
                                    ));
                                };
                                let (column, row) = self.cell_of(&ts[2..close], body, env)?;
                                let (value, _) =
                                    self.value_of(&ts[close + 2..], Some(&cell), body, env)?;
                                return Ok(Step::Put {
                                    name: name.text.clone(),
                                    column,
                                    row,
                                    value,
                                });
                            }
                        }
                    }
                }
                Err(format!(
                    "a step that is no let, var, assignment, call, for, while, if, match or return ({said})"
                ))
            }
        }
    }

    /// A value in a body, with what is done with values: `or`, `and`,
    /// comparisons, `+` and `-`, `not`, a field, a record, a list, and below
    /// them what `expr` reads.
    fn value_of(
        &mut self,
        ts: &[Token],
        asked: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Result<(Expr, TypeRef), String> {
        if self.expression_depth >= MAX_EXPRESSION_DEPTH {
            return Err("expression nesting exceeds 64 levels".into());
        }
        self.expression_depth += 1;
        let result = self.expression_value(ts, asked, body, env);
        self.expression_depth -= 1;
        result
    }

    fn expression_value(
        &mut self,
        ts: &[Token],
        asked: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Result<(Expr, TypeRef), String> {
        let said = text_of(ts);
        if ts.is_empty() {
            return Err("a step without a value".into());
        }
        let at = structure::split_expression(ts, 0)
            .ok_or_else(|| format!("incomplete expression: {said}"))?;
        if let Some(op) = ts.get(at).and_then(structure::infix) {
            let (left, right) = (&ts[..at], &ts[at + 1..]);
            let rule = infix_rule(op);
            let hint = self.operand_type(rule, asked);
            let (l, r, mut ty) = self.sides(left, right, hint.as_ref(), body, env)?;
            let result = match rule {
                OperandRule::LogicalPair | OperandRule::ComparePair => TypeRef::Bool,
                OperandRule::AdditivePair => {
                    // What `+` and `-` work on is said in lib/operators.axiom
                    // (docs/sketch/61-operators.axiom): numbers, and `+` two
                    // lists; a text has no operator.
                    let sign = if op == Op::Plus { "+" } else { "-" };
                    let kind = if self.numeric(&ty) {
                        "number"
                    } else if matches!(self.model.settled(&ty), TypeRef::List(_)) {
                        "list"
                    } else {
                        "other"
                    };
                    if operators().means(kind, sign).is_none() {
                        let on: Vec<&str> = operators()
                            .on
                            .iter()
                            .filter(|(kind, signs)| *kind != "member" && signs.contains_key(sign))
                            .map(|(kind, _)| kind.as_str())
                            .collect();
                        return Err(format!(
                            "`{sign}` works on {} (axiom:operators), and `{said}` is {}",
                            on.join(" and "),
                            self.model.label(&ty)
                        ));
                    }
                    ty.clone()
                }
                _ => {
                    ty = self.model.settled(&ty);
                    if !whole(&ty) && ty != TypeRef::Number {
                        return Err(format!(
                            "{said}: only numbers are multiplied and divided, and this is a {}",
                            self.model.label(&ty)
                        ));
                    }
                    if rule == OperandRule::ResiduePair && !whole(&ty) {
                        return Err(format!("{said}: `%` takes two whole numbers"));
                    }
                    ty.clone()
                }
            };
            let value = Expr::Binary {
                op,
                left: Box::new(l),
                right: Box::new(r),
                ty,
            };
            if rule == OperandRule::AdditivePair {
                return Ok((value, result));
            }
            return self.fit(value, &result, asked);
        }
        if ts[0].text == "not" {
            let (inner, _) = self.value_of(&ts[1..], Some(&TypeRef::Bool), body, env)?;
            return self.fit(Expr::Not(Box::new(inner)), &TypeRef::Bool, asked);
        }
        // `-x`; a number written with its sign is a value of its own.
        if ts[0].text == "-" && ts.len() > 1 && !(ts.len() == 2 && ts[1].kind == "number") {
            let hint = self.operand_type(OperandRule::NumericInputs, asked);
            let (inner, ty) = self.value_of(&ts[1..], hint.as_ref(), body, env)?;
            let ty = self.model.settled(&ty);
            if !whole(&ty) && ty != TypeRef::Number {
                return Err(format!(
                    "{said}: a sign in front of a {}",
                    self.model.label(&ty)
                ));
            }
            return self.fit(Expr::Negate(Box::new(inner)), &ty, asked);
        }
        let last = ts.len() - 1;
        // A final pair may follow a function call, a field or another
        // selection. Keep ordinary calls and constructors on their own path.
        if matches!(ts[last].text.as_str(), ")" | "]") {
            if let Some(open) = structure::postfix(ts) {
                if ts[open].text == "(" {
                    let local = env.iter().rev().find(|(name, _)| *name == ts[0].text);
                    let read = match local {
                        Some((_, ty)) => {
                            open > 1 || matches!(self.model.settled(ty), TypeRef::List(_))
                        }
                        None => dotted(&ts[..open]).is_none(),
                    };
                    if read {
                        let (list, ty) = self.value_of(&ts[..open], None, body, env)?;
                        let TypeRef::List(item) = self.model.settled(&ty) else {
                            return Err(format!("{said}: a list was expected"));
                        };
                        let (i, _) =
                            self.value_of(&ts[open + 1..last], Some(&TypeRef::Integer), body, env)?;
                        return self.fit(
                            Expr::Sequence {
                                bytes: false,
                                list: Box::new(list),
                                index: Some(Box::new(i)),
                            },
                            &item,
                            asked,
                        );
                    }
                } else {
                    let (grid, ty) = self.value_of(&ts[..open], None, body, env)?;
                    let TypeRef::Grid(cell) = self.model.settled(&ty) else {
                        return Err(format!(
                            "{said}: {} is a {} and no grid",
                            text_of(&ts[..open]),
                            self.model.label(&ty)
                        ));
                    };
                    let (column, row) = self.cell_of(&ts[open + 1..last], body, env)?;
                    let value = Expr::At {
                        grid: Box::new(grid),
                        column: Box::new(column),
                        row: Box::new(row),
                    };
                    return self.fit(value, &cell, asked);
                }
            }
        }
        if ts[0].text == "(" && closing(ts, 0) == Some(last) {
            return self.value_of(&ts[1..last], asked, body, env);
        }
        if ts[0].text == "[" && closing(ts, 0) == Some(last) {
            let item = match asked.map(|a| self.model.settled(a)) {
                Some(TypeRef::List(item)) => Some(*item),
                _ => None,
            };
            let mut items = vec![];
            let mut of = item.clone();
            for part in structure::comma_parts(&ts[1..last], true)
                .ok_or_else(|| format!("{said}: a list has a missing item"))?
            {
                let (value, ty) = self.value_of(part, of.as_ref(), body, env)?;
                of.get_or_insert(ty);
                items.push(value);
            }
            let Some(of) = of else {
                return Err(format!("{said}: a list with no item and no type asked for"));
            };
            let ty = TypeRef::List(Box::new(of.clone()));
            return self.fit(Expr::List { items, element: of }, &ty, asked);
        }
        // `Placed(path: p, parent: q)`: a record with its fields.
        if let Some((path, args)) = call(ts) {
            if let Some(TypeRef::Named(id)) = self.known(&path, &body.owner) {
                if let Shape::Record(fields) = self.model.types[id].shape.clone() {
                    let mut seen = vec![false; fields.len()];
                    let mut values = Vec::with_capacity(fields.len());
                    for arg in args {
                        let (Some(name), Some(colon)) = (arg.first(), arg.get(1)) else {
                            return Err(format!("{said}: a field without its name"));
                        };
                        let Some(index) = fields
                            .iter()
                            .position(|f| f.name == name.text)
                            .filter(|_| colon.text == ":")
                        else {
                            return Err(format!(
                                "{said}: {} is no field of {}",
                                name.text, self.model.types[id].name.axiom
                            ));
                        };
                        if seen[index] {
                            return Err(format!("{said}: {} is given twice", name.text));
                        }
                        let (value, _) =
                            self.value_of(&arg[2..], Some(&fields[index].ty), body, env)?;
                        seen[index] = true;
                        values.push((index, value));
                    }
                    for (i, field) in fields.iter().enumerate() {
                        if !seen[i] {
                            let Some(default) = &field.default else {
                                return Err(format!("{said}: {} is not given", field.name));
                            };
                            values.push((i, Expr::Value(default.clone())));
                        }
                    }
                    // Keep the canonical layout for inert fields.
                    if !values.iter().any(|(_, v)| v.has_call()) {
                        values.sort_unstable_by_key(|(i, _)| *i);
                    }
                    let value = Expr::Record {
                        ty: id,
                        fields: values,
                    };
                    return self.fit(value, &TypeRef::Named(id), asked);
                }
            }
        }
        // `entry.path`: a field of a record.
        if ts.len() >= 3 && ts[last - 1].text == "." && ts[last].kind == "id" {
            if let Ok((inner, ty)) = self.value_of(&ts[..last - 1], None, body, env) {
                if let TypeRef::Named(id) = self.model.settled(&ty) {
                    if let Shape::Record(fields) = &self.model.types[id].shape {
                        let Some(index) = fields.iter().position(|f| f.name == ts[last].text)
                        else {
                            return Err(format!(
                                "{said}: {} is no field of {}",
                                ts[last].text, self.model.types[id].name.axiom
                            ));
                        };
                        let ty = fields[index].ty.clone();
                        let value = Expr::Field {
                            value: Box::new(inner),
                            ty: id,
                            index,
                        };
                        return self.fit(value, &ty, asked);
                    }
                }
            }
        }
        // A number, a text or `true` alone, where nothing asks for a type.
        if asked.is_none() {
            let literal = match ts {
                [sign, n] if sign.text == "-" && n.kind == "number" => Some(n),
                [t] => Some(t),
                _ => None,
            };
            if let Some(t) = literal {
                let ty = match t.kind.as_str() {
                    // `var count = 0` counts in whole numbers.
                    "number" if whole_literal(std::slice::from_ref(t)) => Some(TypeRef::Integer),
                    "number" => Some(TypeRef::Number),
                    "string" => Some(TypeRef::Text),
                    _ if ["true", "false"].contains(&t.text.as_str()) => Some(TypeRef::Bool),
                    _ => None,
                };
                if let Some(ty) = ty {
                    if let Some(value) = self.scalar(ts, &ty, self.expression_depth) {
                        return Ok((Expr::Value(value), ty));
                    }
                }
            }
        }
        self.expr(ts, asked, body, env)
    }

    /// A function the language has: `None` when `name` is none of them.
    fn builtin(
        &mut self,
        name: &str,
        args: &[Vec<Token>],
        asked: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Option<Result<(Expr, TypeRef), String>> {
        if matches!(name, "count" | "byteAt") {
            return Some((|| {
                let (arg, offset) = match (name, args) {
                    ("count", [arg]) => (arg, None),
                    ("byteAt", [arg, offset]) => (arg, Some(offset)),
                    _ => return Err(format!("wrong number of arguments for {name}")),
                };
                let (list, ty) = self.value_of(arg, None, body, env)?;
                let bytes = match self.model.settled(&ty) {
                    TypeRef::Text => true,
                    TypeRef::List(_) if offset.is_none() => false,
                    _ if offset.is_some() => {
                        return Err("byteAt expects text and a whole index".into())
                    }
                    _ => return Err("count expects a list or text".into()),
                };
                let index = offset
                    .map(|pos| {
                        self.value_of(pos, Some(&TypeRef::Integer), body, env)
                            .map(|(i, _)| Box::new(i))
                    })
                    .transpose()?;
                self.fit(
                    Expr::Sequence {
                        bytes,
                        list: Box::new(list),
                        index,
                    },
                    &TypeRef::Integer,
                    asked,
                )
            })());
        }
        if name == "grid" {
            return Some(self.new_grid(args, asked, body, env));
        }
        if !name.bytes().all(|c| c.is_ascii_lowercase()) {
            return None;
        }
        let builtin = Builtin::ALL
            .into_iter()
            .find(|b| b.as_str().eq_ignore_ascii_case(name))?;
        let count = crate::body_reader::call_arity(builtin) as usize;
        if args.len() != count {
            let what = match count {
                1 => "one value",
                _ => "two values",
            };
            return Some(Err(format!(
                "{name} takes {what} and is given {}",
                args.len()
            )));
        }
        Some((|| {
            let rule = builtin_rule(builtin);
            let hint = self.operand_type(rule, asked);
            let (given, actual) = if let [left, right] = args {
                let (l, r, ty) = self.sides(left, right, hint.as_ref(), body, env)?;
                (vec![l, r], ty)
            } else {
                let (value, ty) = self.value_of(&args[0], hint.as_ref(), body, env)?;
                (vec![value], ty)
            };
            let mut ty = self.model.settled(&actual);
            if rule == OperandRule::GridInput {
                if !matches!(ty, TypeRef::Grid(_)) {
                    return Err(format!(
                        "{name} takes a grid and is given a {}",
                        self.model.label(&actual)
                    ));
                }
                ty = TypeRef::Integer;
            } else if !whole(&ty) && ty != TypeRef::Number {
                return Err(format!(
                    "{name} takes numbers and is given a {}",
                    self.model.label(&ty)
                ));
            }
            let made = Expr::Builtin {
                builtin,
                args: given,
                whole: whole(&ty),
            };
            self.fit(made, &ty, asked)
        })())
    }

    /// `grid(width, height, value)`: every cell holds `value`.
    fn new_grid(
        &mut self,
        args: &[Vec<Token>],
        asked: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Result<(Expr, TypeRef), String> {
        let [width, height, value] = args else {
            return Err(format!(
                "grid takes a width, a height and the value of every cell, and is given {}",
                args.len()
            ));
        };
        let cell = match asked.map(|a| self.model.settled(a)) {
            Some(TypeRef::Grid(cell)) => Some(*cell),
            _ => None,
        };
        let (width, _) = self.value_of(width, Some(&TypeRef::Integer), body, env)?;
        let (height, _) = self.value_of(height, Some(&TypeRef::Integer), body, env)?;
        let (value, cell) = self.value_of(value, cell.as_ref(), body, env)?;
        let made = Expr::Grid {
            width: Box::new(width),
            height: Box::new(height),
            value: Box::new(value),
            cell: cell.clone(),
        };
        self.fit(made, &TypeRef::Grid(Box::new(cell)), asked)
    }

    fn operand_type(&self, rule: OperandRule, asked: Option<&TypeRef>) -> Option<TypeRef> {
        use OperandHint::*;
        let wanted = match asked.map(|a| self.model.settled(a)) {
            None => InferInput,
            Some(TypeRef::Integer) => IntegerInput,
            Some(TypeRef::Natural) => NaturalInput,
            Some(TypeRef::Number) => NumberInput,
            Some(_) => DeclaredInput,
        };
        match operand_hint(rule, wanted) {
            InferInput => None,
            DeclaredInput => asked.cloned(),
            BoolInput => Some(TypeRef::Bool),
            IntegerInput => Some(TypeRef::Integer),
            NaturalInput => Some(TypeRef::Natural),
            NumberInput => Some(TypeRef::Number),
        }
    }

    /// Whether a value of `ty` is a number: a builtin one or a set of numbers.
    fn numeric(&self, ty: &TypeRef) -> bool {
        match self.model.settled(ty) {
            TypeRef::Number | TypeRef::Integer | TypeRef::Natural => true,
            TypeRef::Named(id) => matches!(self.model.types[id].shape, Shape::Numbers(_)),
            _ => false,
        }
    }

    /// Without a requested type the first known side constrains the other.
    fn sides(
        &mut self,
        left: &[Token],
        right: &[Token],
        hint: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Result<(Expr, Expr, TypeRef), String> {
        if let Some(target) = hint {
            let (l, ty) = self.value_of(left, Some(target), body, env)?;
            let (r, _) = self.value_of(right, Some(&ty), body, env)?;
            return Ok((l, r, ty));
        }
        // `2 * i`: a whole number written out takes the type of the other side.
        let right_first = whole_literal(left) && !whole_literal(right);
        let (first, second) = if right_first {
            (right, left)
        } else {
            (left, right)
        };
        let order = |a: Expr, b: Expr| if right_first { (b, a) } else { (a, b) };
        let (a, aty) = match self.value_of(first, None, body, env) {
            Ok(found) => found,
            // A member alone takes the type of the other side.
            Err(why) => {
                let (b, bty) = self.value_of(second, None, body, env).map_err(|_| why)?;
                let (a, _) = self.value_of(first, Some(&bty), body, env)?;
                let (l, r) = order(a, b);
                return Ok((l, r, bty));
            }
        };
        match self.value_of(second, Some(&aty), body, env) {
            Ok((b, _)) => {
                let (l, r) = order(a, b);
                Ok((l, r, aty))
            }
            Err(why) if whole(&self.model.settled(&aty)) => {
                let (b, bty) = self
                    .value_of(second, None, body, env)
                    .map_err(|_| why.clone())?;
                if self.model.settled(&bty) != TypeRef::Number {
                    return Err(why);
                }
                let (l, r) = order(
                    Expr::Cast {
                        integer: false,
                        value: Box::new(a),
                    },
                    b,
                );
                Ok((l, r, TypeRef::Number))
            }
            Err(why) => Err(why),
        }
    }

    /// `i, j` between the brackets of a cell: a column and a row.
    fn cell_of(&mut self, ts: &[Token], body: &Body, env: &Env) -> Result<(Expr, Expr), String> {
        let parts = structure::comma_parts(ts, false).ok_or("a missing cell index")?;
        let [column, row] = parts.as_slice() else {
            return Err(format!(
                "a cell is named by a column and a row, `p[i, j]`, and this names {}",
                parts.len()
            ));
        };
        let (column, _) = self.value_of(column, Some(&TypeRef::Integer), body, env)?;
        let (row, _) = self.value_of(row, Some(&TypeRef::Integer), body, env)?;
        Ok((column, row))
    }

    /// A `match`, or the cases of a function, over a type whose members can
    /// be listed: one arm for each, and an open arm for each that has no case.
    fn switch(
        &mut self,
        subject: Expr,
        subject_ty: &TypeRef,
        block: &Block,
        body: &Body,
        env: &Env,
    ) -> Step {
        let uri = body.owner.uri.clone();
        let at = Span {
            start: block.start,
            end: block.end,
        };
        let reject = |this: &mut Self, why| {
            let text = this.text(&uri, at.start, at.end);
            this.not_generated(&uri, at.clone(), text, why)
        };
        let said = self.model.label(subject_ty);
        let Some((id, options)) = self.model.alternatives(&self.model.settled(subject_ty)) else {
            return reject(
                self,
                format!("the members of {said} cannot be listed, so its cases are not read"),
            );
        };
        let mut select = alternatives(&self.model, &options, true);
        let mut steps = vec![None; options.len()];
        for case in &block.cases {
            let wanted = if let Some(label) = &case.member {
                scalar(&lex(label)).map(|s| Alternative::Member(s.key))
            } else if let ([_], Some(Type::Name { name, .. })) =
                (case.binds.as_slice(), &case.within)
            {
                let path: Vec<_> = name.split('.').map(String::from).collect();
                self.known(&path, &body.owner)
                    .map(|t| Alternative::Payload(self.model.settled(&t)))
            } else {
                None
            };
            let label = &case.label;
            let index = match wanted.map_or(-1, &mut select) {
                -2 => return reject(self, format!("`{label}` has two cases")),
                -1 => {
                    return reject(
                        self,
                        format!("the case `{label}` names no member of {said}"),
                    )
                }
                i => i as usize,
            };
            let mut bound;
            let scope = if let Variant::Type(ty) = &options[index] {
                bound = env.clone();
                bound.push((case.binds[0].clone(), ty.clone()));
                &bound
            } else {
                env
            };
            steps[index] = Some((
                case.binds.first().cloned(),
                self.step(&case.body, case.end, body, scope),
            ));
        }
        let mut arms = Vec::with_capacity(options.len());
        for (index, (option, step)) in options.into_iter().zip(steps).enumerate() {
            let (bind, body) = step.unwrap_or_else(|| {
                let missing = match &option {
                    Variant::Member(m) => m.text.clone(),
                    Variant::Type(ty) => self.model.label(ty),
                };
                let message = format!("open: {} has no case for {missing}", body.name);
                self.note(&uri, at.clone(), message.clone());
                (
                    None,
                    Step::NotGenerated {
                        text: String::new(),
                        message,
                    },
                )
            });
            let pattern = match option {
                Variant::Member(_) => Pattern::Member(index),
                Variant::Type(_) => Pattern::Type {
                    variant: index,
                    bind,
                },
            };
            arms.push(Arm { pattern, body });
        }
        Step::Switch {
            subject,
            ty: id,
            arms,
        }
    }

    /// A type that is named and already read: nothing new is made for it.
    fn known(&self, path: &[String], owner: &Declaration) -> Option<TypeRef> {
        if let [one] = path {
            if let Some(ty) = primitive(one) {
                return Some(ty);
            }
        }
        match self.analysis.named(path, owner).as_slice() {
            [d] => self.types.get(&key(d)).map(|id| TypeRef::Named(*id)),
            [] => self
                .undeclared
                .get(&path.join("."))
                .map(|id| TypeRef::Named(*id)),
            _ => None,
        }
    }

    /// A value in a body: a call, a name the body binds, or a member of what
    /// is asked for. An error says why it is none of them.
    fn expr(
        &mut self,
        ts: &[Token],
        asked: Option<&TypeRef>,
        body: &Body,
        env: &Env,
    ) -> Result<(Expr, TypeRef), String> {
        let said = text_of(ts);
        if ts.is_empty() {
            return Err("a step without a value".into());
        }
        if let Some((path, args)) = call(ts) {
            let name = path.join(".");
            let found = self.analysis.named(&path, &body.owner);
            // `floor(x)`, `sqrt(x)`, `grid(w, h, v)` and the others: built
            // in, unless a function of that name is declared.
            if found.is_empty() {
                if let Some(made) = self.builtin(&name, &args, asked, body, env) {
                    return made;
                }
            }
            let d = match found.as_slice() {
                [d] if d.kind == "function" => d.clone(),
                _ => return Err(format!("{name} is no function that is reached from here")),
            };
            let id = self.function_of(&d);
            let called = self.model.functions[id].clone();
            if args.len() != called.params.len() {
                return Err(format!(
                    "{name} takes {} and is given {}",
                    called.params.len(),
                    args.len()
                ));
            }
            if let Some(missing) = called.effects.iter().find(|e| !body.effects.contains(e)) {
                return Err(format!(
                    "{name} needs {}, which {} does not say after `!`",
                    self.model.effects[*missing].name.axiom, body.name
                ));
            }
            let mut given = vec![];
            for (arg, param) in args.iter().zip(&called.params) {
                given.push(self.value_of(arg, Some(&param.ty), body, env)?.0);
            }
            let value = Expr::Call {
                function: id,
                args: given,
            };
            return self.fit(value, &called.output, asked);
        }
        if let [t] = ts {
            if t.kind == "id" {
                if let Some((_, ty)) = env.iter().rev().find(|(name, _)| name == &t.text) {
                    return self.fit(Expr::Name(t.text.clone()), ty, asked);
                }
            }
        }
        let Some(asked) = asked else {
            return Err(format!("{said} is not bound and no call"));
        };
        match self.scalar(ts, asked, self.expression_depth) {
            Some(value) => Ok((Expr::Value(value), asked.clone())),
            None => Err(format!(
                "{said} is not bound and no member of {}",
                self.model.label(asked)
            )),
        }
    }

    /// A value of one type where another is asked for: the same type, an
    /// option of the union that is asked for, or a set whose members are all
    /// among the ones that are asked for.
    fn fit(
        &self,
        value: Expr,
        ty: &TypeRef,
        asked: Option<&TypeRef>,
    ) -> Result<(Expr, TypeRef), String> {
        let Some(asked) = asked else {
            return Ok((value, ty.clone()));
        };
        let (from, to) = (self.model.settled(ty), self.model.settled(asked));
        use crate::dependency_plan::{fit_kind, FitKind::*, ScalarKind::*};
        let kind = |ty: &TypeRef| match ty {
            TypeRef::Natural => NaturalKind,
            TypeRef::Integer => IntegerKind,
            TypeRef::Number => NumberKind,
            TypeRef::Named(_) => ChoiceKind,
            _ => OtherKind,
        };
        let converted = match fit_kind(kind(&from), kind(&to), from == to) {
            KeepValue => Some(value),
            cast @ (AsNumber | AsInteger) => Some(Expr::Cast {
                integer: cast == AsInteger,
                value: Box::new(value),
            }),
            NoFit => None,
            TryUnion => self.inject_union(value, from, &to),
        };
        converted.map(|expr| (expr, asked.clone())).ok_or_else(|| {
            format!(
                "{} is given where {} is asked for",
                self.model.label(ty),
                self.model.label(asked)
            )
        })
    }

    fn inject_union(&self, value: Expr, from: TypeRef, to: &TypeRef) -> Option<Expr> {
        let (to, options) = self.model.alternatives(to)?;
        let mut select = alternatives(&self.model, &options, false);
        let value = Box::new(value);
        if let Ok(variant) = usize::try_from(select(Alternative::Payload(from.clone()))) {
            return Some(Expr::Wrap { value, to, variant });
        }
        let (from, given) = self.model.alternatives(&from)?;
        let destinations = given
            .iter()
            .map(|v| usize::try_from(select(Alternative::resolved(&self.model, v))).ok())
            .collect::<Option<_>>()?;
        Some(Expr::Widen {
            value,
            from,
            to,
            destinations,
        })
    }

    fn finish(mut self) -> (Model, Vec<Note>) {
        for id in super::dependencies::open_aliases(&self.model.types) {
            let def = &mut self.model.types[id];
            def.shape = Shape::Open;
            let message = format!("open: {} names itself", def.name.axiom);
            // What another file declares is noted at the start of this one.
            let at = match def.from {
                Some(_) => Span { start: 0, end: 0 },
                None => def.at.clone(),
            };
            let uri = self.uri.clone();
            self.note(&uri, at, message);
        }
        // A nested parallel loop would wait for processes that never arrive.
        self.model.runs_each = super::dependencies::call_requirements(&mut self.model.functions);
        let mut inner = vec![];
        for f in &self.model.functions {
            let Some(body) = &f.body else { continue };
            body.each_step(&mut |s| {
                if let Step::Range {
                    item,
                    parallel: Some(_),
                    body: rounds,
                    ..
                } = s
                {
                    for c in rounds.calls() {
                        if self.model.runs_each[c] {
                            let at = match f.from {
                                Some(_) => Span { start: 0, end: 0 },
                                None => f.at.clone(),
                            };
                            inner.push((
                                at,
                                format!(
                                    "the rounds of `each {item}` in {} call {}, which runs an `each` of its own; call it outside the rounds",
                                    f.name.axiom, self.model.functions[c].name.axiom
                                ),
                            ));
                        }
                    }
                }
            });
        }
        let uri = self.uri.clone();
        for (at, message) in inner {
            self.note(&uri, at, message);
        }
        (self.model, self.notes)
    }
}

/// The type of a name a `var` binds, where the last binding of the name is one.
fn var_of(env: &Env, name: &str) -> Option<TypeRef> {
    let at = env.iter().rposition(|(n, _)| n == name)?;
    let marked = format!("var {name}");
    env.get(at + 1)
        .filter(|(n, _)| *n == marked)
        .map(|(_, ty)| ty.clone())
}

/// A whole number written out: `2`, not `2.5` or `1e3`.
fn whole_literal(ts: &[Token]) -> bool {
    matches!(ts, [t] if t.kind == "number" && t.text.chars().all(|c| c.is_ascii_digit()))
}

fn primitive(name: &str) -> Option<TypeRef> {
    use crate::domain_reader::BuiltinSet::*;
    match crate::parser::builtin_family(name)? {
        TextSet => Some(TypeRef::Text),
        BoolSet => Some(TypeRef::Bool),
        NumberSet => Some(TypeRef::Number),
        IntegerSet => Some(TypeRef::Integer),
        NaturalSet => Some(TypeRef::Natural),
        UnitSet => Some(TypeRef::Unit),
        _ => None,
    }
}

/// Whether the type holds whole numbers only.
fn whole(ty: &TypeRef) -> bool {
    matches!(ty, TypeRef::Integer | TypeRef::Natural)
}

// Parity of integer index expressions. A symbol denotes one invariant
// binding, or the current round. Unknown inputs cannot cancel each other.
fn parity(expr: &Expr, names: &BTreeMap<String, i64>) -> i64 {
    use crate::round_access::combine_parity;
    match expr {
        Expr::Name(n) => names.get(n).copied().unwrap_or(-1),
        Expr::Value(Value::Number { text, .. }) => {
            text.parse::<i64>().map_or(-1, |i| i.rem_euclid(2))
        }
        Expr::Negate(x) => parity(x, names),
        Expr::Binary {
            op: Op::Addition | Op::Subtraction,
            left,
            right,
            ..
        } => combine_parity(parity(left, names), parity(right, names)),
        Expr::Binary {
            op: Op::Remainder,
            left,
            right,
            ..
        } if matches!(&**right, Expr::Value(Value::Number { text, .. }) if text == "2") => {
            parity(left, names)
        }
        _ => -1,
    }
}

fn independent(
    item: &str,
    body: &Step,
    env: &Env,
    model: &Model,
) -> Result<Option<Parallel>, String> {
    use crate::round_access::{
        combine_parity, schedule, schedule_issue, Access, RoundOutput, Schedule::*, Touch::*,
    };
    let mut names = BTreeMap::new();
    for (i, (n, _)) in env.iter().enumerate() {
        if var_of(env, n).is_none() {
            names.insert(n.clone(), 4 * (i as i64 + 1));
        }
    }
    names.insert(item.to_owned(), 2);
    let mut private = body.binds();
    private.sort();
    let mut serial = private.windows(2).any(|w| w[0] == w[1])
        || private
            .iter()
            .any(|n| n == item || env.iter().any(|(outer, _)| outer == n));
    let at = |e: &Expr, name: &str| matches!(e, Expr::Name(n) if n == name);
    let cell = |action, column: &Expr, row: &Expr, names: &BTreeMap<String, i64>| Access {
        action,
        column: at(column, item),
        row: at(row, item),
        colour: combine_parity(parity(column, names), parity(row, names)),
    };
    let plain = |action| Access {
        action,
        column: false,
        row: false,
        colour: -1,
    };
    let mut writes = Vec::new();
    let mut index = BTreeMap::new();
    let mut record = |name: &String, access| {
        if private.binary_search(name).is_ok() {
            return;
        }
        let id = index.entry(name.clone()).or_insert_with(|| {
            writes.push((name.clone(), Vec::new(), 0));
            writes.len() - 1
        });
        writes[*id].1.push(access);
    };
    let mut issue = None;
    body.each_step(&mut |step| {
        if issue.is_some() {
            return;
        }
        match step {
            Step::Return(_) => {
                issue = Some(format!("`return` cannot leave the rounds of `each {item}`"))
            }
            Step::Range {
                parallel: Some(_),
                item: inner,
                ..
            } => {
                issue = Some(format!(
                    "`each {inner}` stands inside `each {item}`; make the inner one a `for`"
                ))
            }
            Step::Range {
                item,
                from,
                step: Some(step),
                ..
            } if parity(step, &names) == 0 => {
                names.insert(item.clone(), parity(from, &names));
            }
            Step::Put {
                name, column, row, ..
            } => record(name, cell(WriteCell, column, row, &names)),
            Step::Assign { name, value, .. } => {
                let action = match value {
                    Expr::Builtin { builtin, args, .. }
                        if args.len() == 2 && at(&args[0], name) =>
                    {
                        match builtin {
                            Builtin::Max => FoldMax,
                            Builtin::Min => FoldMin,
                            _ => ReplaceValue,
                        }
                    }
                    _ => ReplaceValue,
                };
                record(name, plain(action));
            }
            _ => {}
        }
    });
    if let Some(message) = issue {
        return Err(message);
    }
    // Every direct use accounts for one name in the same traversal.
    // Extra occurrences expose a fold or a whole shared grid.
    body.visit(&|_| true, &mut |expr| {
        let (base, access) = match expr {
            Expr::Name(_) => (expr, None),
            Expr::At { grid, column, row } => (&**grid, Some(cell(ReadCell, column, row, &names))),
            Expr::Builtin {
                builtin: Builtin::Width | Builtin::Height,
                args,
                ..
            } => (&args[0], Some(plain(Dimension))),
            _ => return,
        };
        if let Expr::Name(n) = base {
            if let Some(&id) = index.get(n) {
                if let Some(a) = access {
                    writes[id].1.push(a);
                } else {
                    writes[id].2 += 1;
                }
            }
        }
    });
    let mut plan = Parallel::default();
    for (name, accesses, mentions) in writes {
        let decision = schedule(accesses, mentions);
        match decision {
            Serial => serial = true,
            ByRow | ByColumn | TakeMin | TakeMax => {
                let ty = var_of(env, &name).ok_or_else(|| format!("no outer variable {name}"))?;
                plan.push(RoundOutput {
                    name,
                    mode: decision,
                    floating: model.settled(&ty) == TypeRef::Number,
                });
            }
            _ => return Err(schedule_issue(decision, item.to_owned(), name)),
        }
    }
    Ok((!serial).then_some(plan))
}
