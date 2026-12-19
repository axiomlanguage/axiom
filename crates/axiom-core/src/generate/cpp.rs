//! The model as C++: one header, C++20, inside a namespace named after the
//! file.
//!
//! - a listed set: an `enum class`, with `to_text` and `from_text` when its
//!   members are names;
//! - a set of numbers: a struct around a `double` (a whole set: an
//!   `std::int64_t`) with `of`, which checks the ends and the step;
//! - a record: a struct, with the values it gives its fields;
//! - a union: a struct around an `std::variant`, a member of it an empty
//!   struct inside it;
//! - a grid: `Grid<T>`, its cells one row after the other;
//! - an open type: an empty struct; an effect: a template parameter that a
//!   function that names it is given; a contract without a body: a method
//!   of a template parameter `open`, which a function that calls it is given;
//! - a body: statements, and a `switch` with one case for every member.
//!
//! The types come in the order their fields need them; a type that holds
//! itself holds it through an `std::shared_ptr`.
use super::model::*;
use super::names::{claim, fresh, is_identifier, one_line, screaming, snake, upper_camel, Taken};
use super::Note;

const KEYWORDS: &[&str] = &[
    "alignas",
    "alignof",
    "and",
    "and_eq",
    "asm",
    "auto",
    "bitand",
    "bitor",
    "bool",
    "break",
    "case",
    "catch",
    "char",
    "char8_t",
    "char16_t",
    "char32_t",
    "class",
    "compl",
    "concept",
    "const",
    "consteval",
    "constexpr",
    "constinit",
    "const_cast",
    "continue",
    "co_await",
    "co_return",
    "co_yield",
    "decltype",
    "default",
    "delete",
    "do",
    "double",
    "dynamic_cast",
    "else",
    "enum",
    "explicit",
    "export",
    "extern",
    "false",
    "float",
    "for",
    "friend",
    "goto",
    "if",
    "inline",
    "int",
    "long",
    "mutable",
    "namespace",
    "new",
    "noexcept",
    "not",
    "not_eq",
    "nullptr",
    "operator",
    "or",
    "or_eq",
    "private",
    "protected",
    "public",
    "register",
    "reinterpret_cast",
    "requires",
    "return",
    "short",
    "signed",
    "sizeof",
    "static",
    "static_assert",
    "static_cast",
    "struct",
    "switch",
    "template",
    "this",
    "thread_local",
    "throw",
    "true",
    "try",
    "typedef",
    "typeid",
    "typename",
    "union",
    "unsigned",
    "using",
    "virtual",
    "void",
    "volatile",
    "wchar_t",
    "while",
    "xor",
    "xor_eq",
    "final",
    "override",
    "import",
    "module",
];

/// Names the generated code itself relies on.
const RESERVED: &[&str] = &[
    "std",
    "Grid",
    "AxiomListRead",
    "value",
    "of",
    "main",
    "to_text",
    "from_text",
    "number_of",
    "axiom_each",
    "each_from",
    "each_step",
    "each_to",
    "each_count",
    "each_mine",
    "each_k",
];

fn escaped(name: String) -> String {
    if KEYWORDS.contains(&name.as_str()) || RESERVED.contains(&name.as_str()) {
        format!("{name}_")
    } else {
        name
    }
}

/// A type keeps its name where it is one C++ takes for a type.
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

/// A text as a C++ string literal.
fn quoted(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            // `??` followed by some characters is a trigraph in old modes.
            '?' => out.push_str("\\?"),
            c if (c as u32) < 0x20 || c as u32 == 0x7f => {
                out.push_str(&format!("\\{:03o}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// A number with a point, as a double is written.
fn float(text: &str) -> String {
    if text.contains('.') {
        text.to_string()
    } else {
        format!("{text}.0")
    }
}

fn member_name(member: &Member) -> String {
    match member.kind {
        MemberKind::Number => {
            let digits = member.text.trim_start_matches('-').replace('.', "_");
            if member.text.starts_with('-') {
                format!("Neg{digits}")
            } else {
                format!("N{digits}")
            }
        }
        _ => upper_camel(std::slice::from_ref(&member.text)),
    }
}

struct Emitter<'a> {
    model: &'a Model,
    notes: &'a mut Vec<Note>,
    taken: Taken,
    space: String,
    types: Vec<String>,
    /// The variants of every listed set and union, in its order.
    variants: Vec<Vec<String>>,
    /// The fields of every record, in its order.
    fields: Vec<Vec<String>>,
    effects: Vec<String>,
    constants: Vec<String>,
    functions: Vec<String>,
    /// The template parameters of a function: what does the effects, and
    /// what holds the open contracts.
    doer: String,
    holder: String,
    out: String,
}

struct Locals {
    effects: String,
    open: String,
    matched: String,
}

pub(super) fn emit(model: &Model, notes: &mut Vec<Note>) -> String {
    let mut taken = Taken::default();
    for word in RESERVED {
        taken.take(word);
    }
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
    let doer = taken.numbered("Effects");
    let holder = taken.numbered("Open");
    let stem = model
        .file
        .rsplit('/')
        .next()
        .unwrap_or(&model.file)
        .split('.')
        .next()
        .unwrap_or("axiom");
    let space = escaped(snake(&[stem.to_string()]));
    let space = if space.is_empty() || !is_identifier(&space) {
        "axiom_file".to_string()
    } else {
        space
    };
    let mut emitter = Emitter {
        model,
        notes,
        taken,
        space,
        types,
        variants: vec![],
        fields: vec![],
        effects,
        constants,
        functions,
        doer,
        holder,
        out: String::new(),
    };
    emitter.name_parts();
    emitter.file();
    emitter.out
}

impl Emitter<'_> {
    fn line(&mut self, depth: usize, text: &str) {
        if !text.is_empty() {
            self.out.push_str(&"  ".repeat(depth));
            self.out.push_str(text);
        }
        self.out.push('\n');
    }
    fn comment(&mut self, depth: usize, text: &str) {
        for line in text.lines() {
            let mut line = format!("// {}", line.trim_end()).trim_end().to_string();
            // A backslash at the end would carry the comment into the next line.
            if line.ends_with('\\') {
                line.push('.');
            }
            self.line(depth, &line);
        }
    }
    fn imported(from: &Option<String>) -> String {
        from.as_ref()
            .map_or(String::new(), |file| format!(" (from {file})"))
    }

    fn name_parts(&mut self) {
        let model = self.model;
        for (id, def) in model.types.iter().enumerate() {
            let wanted: Vec<String> = match &def.shape {
                Shape::Members(members) => members.iter().map(member_name).collect(),
                Shape::Union(variants) => variants
                    .iter()
                    .enumerate()
                    .map(|(i, v)| match v {
                        Variant::Member(member) => member_name(member),
                        Variant::Type(_) => format!("Option{}", i + 1),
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

    // A type that holds itself holds it through a pointer.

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
    fn field_boxed(&self, owner: TypeId, index: usize) -> bool {
        match &self.model.types[owner].shape {
            Shape::Record(fields) => self.boxed(owner, &fields[index].ty),
            _ => false,
        }
    }

    /// Every type a type needs complete before it: through a list or a grid
    /// as well, and not through a pointer.
    fn needs(&self, id: TypeId) -> Vec<TypeId> {
        fn all(ty: &TypeRef, out: &mut Vec<TypeId>) {
            match ty {
                TypeRef::Named(id) => out.push(*id),
                TypeRef::List(item) | TypeRef::Grid(item) => all(item, out),
                TypeRef::Tuple(items) => items.iter().for_each(|i| all(i, out)),
                _ => {}
            }
        }
        let mut out = vec![];
        match &self.model.types[id].shape {
            Shape::Record(fields) => {
                for f in fields {
                    if !self.boxed(id, &f.ty) {
                        all(&f.ty, &mut out);
                    }
                }
            }
            Shape::Union(variants) => {
                for v in variants {
                    if let Variant::Type(ty) = v {
                        if !self.boxed(id, ty) {
                            all(ty, &mut out);
                        }
                    }
                }
            }
            Shape::Alias(ty) => all(ty, &mut out),
            _ => {}
        }
        out
    }
    /// The types in an order in which each comes after what it needs.
    fn order(&self) -> Vec<TypeId> {
        let n = self.model.types.len();
        let mut state = vec![0u8; n];
        let mut out = vec![];
        fn visit(e: &Emitter, id: TypeId, state: &mut Vec<u8>, out: &mut Vec<TypeId>) {
            if state[id] != 0 {
                return;
            }
            state[id] = 1;
            for next in e.needs(id) {
                visit(e, next, state, out);
            }
            state[id] = 2;
            out.push(id);
        }
        for id in 0..n {
            visit(self, id, &mut state, &mut out);
        }
        out
    }

    fn whole_set(&self, id: TypeId) -> bool {
        matches!(&self.model.types[id].shape, Shape::Numbers(n) if n.whole())
    }

    fn ty(&self, ty: &TypeRef) -> String {
        match ty {
            TypeRef::Named(id) => self.types[*id].clone(),
            TypeRef::Text => "std::string".into(),
            TypeRef::Bool => "bool".into(),
            TypeRef::Number => "double".into(),
            TypeRef::Integer | TypeRef::Natural => "std::int64_t".into(),
            TypeRef::Unit => "std::monostate".into(),
            TypeRef::List(item) => format!("std::vector<{}>", self.ty(item)),
            TypeRef::Grid(item) => format!("Grid<{}>", self.ty(item)),
            TypeRef::Tuple(items) => format!(
                "std::tuple<{}>",
                items
                    .iter()
                    .map(|i| self.ty(i))
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        }
    }
    fn held(&self, owner: TypeId, ty: &TypeRef) -> String {
        if self.boxed(owner, ty) {
            format!("std::shared_ptr<const {}>", self.ty(ty))
        } else {
            self.ty(ty)
        }
    }
    /// Whether a value of the type is passed as it is, and not by reference.
    fn small(&self, ty: &TypeRef) -> bool {
        match self.model.settled(ty) {
            TypeRef::Bool | TypeRef::Number | TypeRef::Integer | TypeRef::Natural => true,
            TypeRef::Named(id) => matches!(
                self.model.types[id].shape,
                Shape::Members(_) | Shape::Numbers(_)
            ),
            _ => false,
        }
    }
    fn param_ty(&self, ty: &TypeRef) -> String {
        if self.small(ty) {
            self.ty(ty)
        } else {
            format!("const {}&", self.ty(ty))
        }
    }

    /// The value of the member at `index` of the type `ty`.
    fn member_value(&self, ty: TypeId, index: usize) -> String {
        let name = &self.types[ty];
        let variant = &self.variants[ty][index];
        match &self.model.types[ty].shape {
            Shape::Union(_) => format!("{name}{{{name}::{variant}{{}}}}"),
            _ => format!("{name}::{variant}"),
        }
    }

    fn value(&self, value: &Value) -> String {
        match value {
            Value::Member { ty, index } => self.member_value(*ty, *index),
            Value::Variant { ty, index, inner } => match inner {
                None => self.member_value(*ty, *index),
                Some(inner) => {
                    let inner = self.value(inner);
                    self.wrapped(*ty, *index, inner)
                }
            },
            Value::Number { ty, text } => match self.model.settled(ty) {
                TypeRef::Named(id) => {
                    let text = if self.whole_set(id) {
                        text.clone()
                    } else {
                        float(text)
                    };
                    format!("{}::of({text})", self.types[id])
                }
                TypeRef::Integer | TypeRef::Natural => text.clone(),
                _ => float(text),
            },
            Value::Text(text) if text.contains('\0') => {
                format!("std::string({}, {})", quoted(text), text.len())
            }
            Value::Text(text) => format!("std::string({})", quoted(text)),
            Value::Bool(value) => value.to_string(),
            Value::List(items) => {
                let items: Vec<String> = items.iter().map(|i| self.value(i)).collect();
                if items.is_empty() {
                    "{}".into()
                } else {
                    format!("std::vector{{{}}}", items.join(", "))
                }
            }
        }
    }
    /// A value given as the option `index` of the union `ty`.
    fn wrapped(&self, ty: TypeId, index: usize, inner: String) -> String {
        let name = &self.types[ty];
        if self.variant_boxed(ty, index) {
            let Shape::Union(variants) = &self.model.types[ty].shape else {
                return inner;
            };
            let Variant::Type(of) = &variants[index] else {
                return inner;
            };
            format!("{name}{{std::make_shared<const {}>({inner})}}", self.ty(of))
        } else {
            format!("{name}{{{inner}}}")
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
        self.line(0, "#pragma once");
        self.line(0, "");
        for header in [
            "algorithm",
            "cmath",
            "cstdint",
            "cstdlib",
            "memory",
            "stdexcept",
            "string",
            "string_view",
            "tuple",
            "type_traits",
            "utility",
            "variant",
            "vector",
        ] {
            self.line(0, &format!("#include <{header}>"));
        }
        if model.uses_each() {
            self.comment(
                0,
                "With AXIOM_MPI the rounds of an `each` are split among the processes of MPI_COMM_WORLD; the caller starts MPI.",
            );
            self.line(0, "#if defined(AXIOM_MPI)");
            self.line(0, "#include <mpi.h>");
            self.line(0, "#endif");
        }
        self.line(0, "");
        let space = self.space.clone();
        self.line(0, &format!("namespace {space} {{"));
        if model.selects_list() {
            self.out.push_str(&crate::body_reader::selection_runtime(
                crate::body_reader::ListTarget::CppList,
            ));
        }
        if model.uses_grids() {
            self.out.extend(crate::body_reader::grid_projection(
                crate::body_reader::ListTarget::CppList,
            ));
        }
        if model.uses_each() {
            self.each_helpers(model.uses_grids());
        }
        // Declared first, so a type can hold one that comes later through a pointer.
        let declared: Vec<String> = (0..model.types.len())
            .filter_map(|id| match &model.types[id].shape {
                Shape::Members(_) => Some(format!("enum class {};", self.types[id])),
                Shape::Alias(_) => None,
                _ => Some(format!("struct {};", self.types[id])),
            })
            .collect();
        if !declared.is_empty() {
            self.line(0, "");
            for line in declared {
                self.line(0, &line);
            }
        }
        for id in self.order() {
            self.line(0, "");
            self.type_def(id);
        }
        for (id, effect) in model.effects.iter().enumerate() {
            self.line(0, "");
            self.comment(
                0,
                &format!(
                    "open: effect {}{}. A function that names it after `!` is given something that does it, as its template parameter {}.",
                    effect.name.axiom,
                    Self::imported(&effect.from),
                    self.doer
                ),
            );
            let _ = &self.effects[id];
        }
        for (id, constant) in model.constants.iter().enumerate() {
            self.line(0, "");
            self.comment(0, &format!("`{}`", one_line(&constant.written)));
            let line = format!(
                "inline const {} {} = {};",
                self.ty(&constant.ty),
                self.constants[id],
                self.value(&constant.value)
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
                &format!(
                    "The contracts that have no body: a function that calls one is given something with these methods, as its template parameter {}.",
                    self.holder
                ),
            );
            for id in contracts {
                let function = &model.functions[id];
                let locals = self.locals(function);
                let signature = self.signature(id, &locals, false);
                self.comment(
                    0,
                    &format!(
                        "open: `{}`{}: {signature}",
                        one_line(&function.written),
                        Self::imported(&function.from)
                    ),
                );
            }
        }
        let bodies: Vec<usize> = (0..model.functions.len())
            .filter(|id| model.functions[*id].body.is_some())
            .collect();
        // Declared first, so a function can call one that comes later.
        if bodies.len() > 1 {
            self.line(0, "");
            for id in &bodies {
                let locals = self.locals(&model.functions[*id]);
                let signature = self.signature(*id, &locals, false);
                self.line(0, &format!("{signature};"));
            }
        }
        for id in bodies {
            let function = &model.functions[id];
            let Some(body) = &function.body else { continue };
            self.line(0, "");
            self.comment(
                0,
                &format!(
                    "`{}`{}",
                    one_line(&function.written),
                    Self::imported(&function.from)
                ),
            );
            let locals = self.locals(function);
            let signature = self.signature(id, &locals, true);
            self.line(0, &format!("{signature} {{"));
            self.step(body, 1, 1, &locals, true);
            self.line(0, "}");
        }
        self.line(0, "");
        self.line(0, &format!("}}  // namespace {space}"));
    }

    fn type_def(&mut self, id: TypeId) {
        let model = self.model;
        let def = &model.types[id];
        let name = self.types[id].clone();
        let from = Self::imported(&def.from);
        let written = one_line(&def.written);
        match &def.shape {
            Shape::Members(members) => {
                self.comment(0, &format!("`{written}`{from}"));
                let variants = self.variants[id].clone();
                self.line(0, &format!("enum class {name} {{"));
                for variant in &variants {
                    self.line(1, &format!("{variant},"));
                }
                self.line(0, "};");
                if !variants.is_empty() && members.iter().all(|m| m.kind == MemberKind::Name) {
                    self.line(0, "");
                    self.line(0, &format!("inline const char* to_text({name} value) {{"));
                    self.line(1, "switch (value) {");
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(
                            2,
                            &format!("case {name}::{variant}: return {};", quoted(&member.text)),
                        );
                    }
                    self.line(1, "}");
                    self.line(1, "return \"\";");
                    self.line(0, "}");
                    self.line(0, "");
                    self.comment(
                        0,
                        &format!("Whether `text` is a member of {name}; then `out` is it."),
                    );
                    self.line(
                        0,
                        &format!("inline bool from_text(std::string_view text, {name}& out) {{"),
                    );
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(
                            1,
                            &format!(
                                "if (text == {}) {{ out = {name}::{variant}; return true; }}",
                                quoted(&member.text)
                            ),
                        );
                    }
                    self.line(1, "return false;");
                    self.line(0, "}");
                }
                if !variants.is_empty() && members.iter().all(|m| m.kind == MemberKind::Number) {
                    self.line(0, "");
                    self.line(0, &format!("inline double number_of({name} value) {{"));
                    self.line(1, "switch (value) {");
                    for (member, variant) in members.iter().zip(&variants) {
                        self.line(
                            2,
                            &format!("case {name}::{variant}: return {};", float(&member.text)),
                        );
                    }
                    self.line(1, "}");
                    self.line(1, "return 0.0;");
                    self.line(0, "}");
                }
            }
            Shape::Numbers(numbers) => {
                self.comment(0, &format!("`{written}`{from}"));
                let inner = if numbers.whole() {
                    "std::int64_t"
                } else {
                    "double"
                };
                self.line(0, &format!("struct {name} {{"));
                self.line(1, &format!("{inner} value;"));
                self.line(0, "");
                self.comment(
                    1,
                    "The number as one of the set: an std::invalid_argument when it is not one.",
                );
                self.line(1, &format!("static {name} of({inner} n) {{"));
                let set = written.split_once(" = ").map_or(written.as_str(), |w| w.1);
                let message = quoted(&format!(" is not in {name}: {set}"));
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
                    outside.push("!std::isfinite(n)".to_string());
                }
                if let Some(low) = numbers.low {
                    outside.push(format!("n < {}", bound(low)));
                }
                if let Some(high) = numbers.high {
                    outside.push(format!("n > {}", bound(high)));
                }
                if let Some(check) =
                    numbers.predicate(crate::number_grid::GridDialect::CppPredicate)
                {
                    outside.push(format!("!({check})"));
                }
                if !outside.is_empty() {
                    self.line(2, &format!("if ({}) {{", outside.join(" || ")));
                    self.line(
                        3,
                        &format!("throw std::invalid_argument(std::to_string(n) + {message});"),
                    );
                    self.line(2, "}");
                }
                self.line(2, &format!("return {name}{{n}};"));
                self.line(1, "}");
                self.line(
                    1,
                    &format!("friend auto operator<=>(const {name}&, const {name}&) = default;"),
                );
                self.line(0, "};");
            }
            Shape::Record(fields) => {
                self.comment(0, &format!("`{written}`{from}"));
                self.line(0, &format!("struct {name} {{"));
                let names = self.fields[id].clone();
                for (field, field_name) in fields.iter().zip(&names) {
                    let ty = self.held(id, &field.ty);
                    let line = match &field.default {
                        Some(default) => {
                            let value = self.value(default);
                            let value = if self.boxed(id, &field.ty) {
                                format!("std::make_shared<const {}>({value})", self.ty(&field.ty))
                            } else {
                                value
                            };
                            format!("{ty} {field_name} = {value};")
                        }
                        None => format!("{ty} {field_name}{{}};"),
                    };
                    self.line(1, &line);
                }
                self.line(0, "");
                self.line(
                    1,
                    &format!("friend bool operator==(const {name}&, const {name}&) = default;"),
                );
                self.line(0, "};");
            }
            Shape::Union(variants) => {
                self.comment(0, &format!("`{written}`{from}"));
                self.line(0, &format!("struct {name} {{"));
                let names = self.variants[id].clone();
                let mut options = vec![];
                for (index, (variant, variant_name)) in variants.iter().zip(&names).enumerate() {
                    match variant {
                        Variant::Member(member) => {
                            self.comment(1, &format!("The member `{}`.", member.text));
                            self.line(
                                1,
                                &format!(
                                    "struct {variant_name} {{ friend bool operator==(const {variant_name}&, const {variant_name}&) = default; }};"
                                ),
                            );
                            options.push(variant_name.clone());
                        }
                        Variant::Type(ty) => {
                            let held = if self.variant_boxed(id, index) {
                                format!("std::shared_ptr<const {}>", self.ty(ty))
                            } else {
                                self.ty(ty)
                            };
                            options.push(held);
                        }
                    }
                }
                self.line(1, &format!("std::variant<{}> value;", options.join(", ")));
                self.line(0, "");
                self.line(
                    1,
                    &format!("friend bool operator==(const {name}&, const {name}&) = default;"),
                );
                self.line(0, "};");
            }
            Shape::Alias(ty) => {
                self.comment(0, &format!("`{written}`{from}"));
                let line = format!("using {name} = {};", self.ty(ty));
                self.line(0, &line);
            }
            Shape::Open => {
                self.comment(
                    0,
                    &format!("open: `{written}`{from}. Nothing says what is behind it."),
                );
                self.line(
                    0,
                    &format!(
                        "struct {name} {{ friend bool operator==(const {name}&, const {name}&) = default; }};"
                    ),
                );
            }
        }
    }

    /// A name a body binds, as a name C++ takes and nothing else has.
    /// What the rounds of an `each` need: the block of rounds a process
    /// takes, and the exchange of the cells they wrote.
    fn each_helpers(&mut self, grids: bool) {
        self.line(0, "");
        self.line(0, "namespace axiom_each {");
        self.line(0, "");
        self.comment(
            0,
            "The rounds of an `each` a process takes, first included and last not: one block per process, in their order.",
        );
        self.line(0, "struct Rounds {");
        self.line(1, "std::int64_t first = 0;");
        self.line(1, "std::int64_t last = 0;");
        self.line(0, "};");
        self.line(0, "");
        self.line(0, "inline Rounds rounds_of(std::int64_t count) {");
        self.line(0, "#if defined(AXIOM_MPI)");
        self.line(1, "int rank = 0;");
        self.line(1, "int size = 1;");
        self.line(1, "MPI_Comm_rank(MPI_COMM_WORLD, &rank);");
        self.line(1, "MPI_Comm_size(MPI_COMM_WORLD, &size);");
        self.line(
            1,
            "return Rounds{count * rank / size, count * (rank + 1) / size};",
        );
        self.line(0, "#else");
        self.line(1, "return Rounds{0, count};");
        self.line(0, "#endif");
        self.line(0, "}");
        if !grids {
            self.line(0, "");
            self.line(0, "}  // namespace axiom_each");
            return;
        }
        self.line(0, "");
        self.comment(
            0,
            "After the rounds of an `each`: every process hands the lines its rounds wrote (rows, or columns when by_row is false) to all others, so each holds the whole grid again.",
        );
        self.line(0, "template <typename T>");
        self.line(
            0,
            "void share([[maybe_unused]] Grid<T>& g, [[maybe_unused]] bool by_row, [[maybe_unused]] std::int64_t from, [[maybe_unused]] std::int64_t step, [[maybe_unused]] std::int64_t count) {",
        );
        self.line(0, "#if defined(AXIOM_MPI)");
        self.line(1, "using Cell = typename Grid<T>::Cell;");
        self.line(
            1,
            "static_assert(std::is_trivially_copyable_v<Cell>, \"a grid shared over MPI holds plain values\");",
        );
        self.line(1, "int rank = 0;");
        self.line(1, "int size = 1;");
        self.line(1, "MPI_Comm_rank(MPI_COMM_WORLD, &rank);");
        self.line(1, "MPI_Comm_size(MPI_COMM_WORLD, &size);");
        self.line(
            1,
            "const std::int64_t across = by_row ? g.width : g.height;",
        );
        self.line(
            1,
            "const auto cell = [&](std::int64_t k, std::int64_t c) -> Cell& {",
        );
        self.line(2, "const std::int64_t line = from + k * step;");
        self.line(
            2,
            "return g.cells[static_cast<std::size_t>(by_row ? line * g.width + c : c * g.width + line)];",
        );
        self.line(1, "};");
        self.line(1, "std::vector<int> bytes(static_cast<std::size_t>(size));");
        self.line(
            1,
            "std::vector<int> starts(static_cast<std::size_t>(size));",
        );
        self.line(1, "int total = 0;");
        self.line(1, "for (int r = 0; r < size; ++r) {");
        self.line(
            2,
            "const std::int64_t lines = count * (r + 1) / size - count * r / size;",
        );
        self.line(
            2,
            "bytes[static_cast<std::size_t>(r)] = static_cast<int>(lines * across * static_cast<std::int64_t>(sizeof(Cell)));",
        );
        self.line(2, "starts[static_cast<std::size_t>(r)] = total;");
        self.line(2, "total += bytes[static_cast<std::size_t>(r)];");
        self.line(1, "}");
        self.line(1, "const Rounds mine = rounds_of(count);");
        self.line(1, "std::vector<Cell> sent;");
        self.line(
            1,
            "sent.reserve(static_cast<std::size_t>((mine.last - mine.first) * across));",
        );
        self.line(1, "for (std::int64_t k = mine.first; k < mine.last; ++k) {");
        self.line(2, "for (std::int64_t c = 0; c < across; ++c) {");
        self.line(3, "sent.push_back(cell(k, c));");
        self.line(2, "}");
        self.line(1, "}");
        self.line(
            1,
            "std::vector<Cell> all(static_cast<std::size_t>(total) / sizeof(Cell));",
        );
        self.line(
            1,
            "MPI_Allgatherv(sent.data(), bytes[static_cast<std::size_t>(rank)], MPI_BYTE, all.data(), bytes.data(), starts.data(), MPI_BYTE, MPI_COMM_WORLD);",
        );
        self.line(1, "std::size_t at = 0;");
        self.line(1, "for (std::int64_t k = 0; k < count; ++k) {");
        self.line(2, "for (std::int64_t c = 0; c < across; ++c) {");
        self.line(3, "cell(k, c) = all[at++];");
        self.line(2, "}");
        self.line(1, "}");
        self.line(0, "#endif");
        self.line(0, "}");
        self.line(0, "");
        self.line(0, "}  // namespace axiom_each");
    }

    /// `each item in from..to by step`: the block of rounds this process
    /// takes, at once with OpenMP, and with MPI the cells and folded names
    /// handed to the other processes afterwards.
    #[allow(clippy::too_many_arguments)]
    fn each(
        &mut self,
        item: &str,
        from: &Expr,
        to: &Expr,
        step: Option<&Expr>,
        body: &Step,
        parallel: &Parallel,
        depth: usize,
        nesting: usize,
        locals: &Locals,
    ) {
        let step = step.map_or("1".to_string(), |s| self.expr(s, locals));
        self.line(depth, "{");
        let inner = depth + 1;
        self.line(
            inner,
            &format!(
                "const std::int64_t each_from = {};",
                self.expr(from, locals)
            ),
        );
        self.line(inner, &format!("const std::int64_t each_step = {step};"));
        self.line(
            inner,
            &format!("const std::int64_t each_to = {};", self.expr(to, locals)),
        );
        self.line(
            inner,
            "const std::int64_t each_count = each_to >= each_from ? (each_to - each_from) / each_step + 1 : 0;",
        );
        self.line(
            inner,
            "const axiom_each::Rounds each_mine = axiom_each::rounds_of(each_count);",
        );
        let mut pragma = "#pragma omp parallel for schedule(static)".to_string();
        for r in &parallel.reductions {
            let with = if r.with == Builtin::Max { "max" } else { "min" };
            pragma.push_str(&format!(" reduction({with}: {})", self.local(&r.name)));
        }
        self.line(0, "#if defined(_OPENMP)");
        self.line(0, &pragma);
        self.line(0, "#endif");
        self.line(
            inner,
            "for (std::int64_t each_k = each_mine.first; each_k < each_mine.last; ++each_k) {",
        );
        self.line(
            inner + 1,
            &format!(
                "const std::int64_t {} = each_from + each_k * each_step;",
                self.local(item)
            ),
        );
        self.step(body, inner + 1, nesting, locals, false);
        self.line(inner, "}");
        if !parallel.shared.is_empty() || !parallel.reductions.is_empty() {
            self.line(0, "#if defined(AXIOM_MPI)");
            for s in &parallel.shared {
                self.line(
                    inner,
                    &format!(
                        "axiom_each::share({}, {}, each_from, each_step, each_count);",
                        self.local(&s.name),
                        s.by_row
                    ),
                );
            }
            for r in &parallel.reductions {
                let with = if r.with == Builtin::Max {
                    "MPI_MAX"
                } else {
                    "MPI_MIN"
                };
                let kind = if matches!(self.model.settled(&r.ty), TypeRef::Number) {
                    "MPI_DOUBLE"
                } else {
                    "MPI_INT64_T"
                };
                self.line(
                    inner,
                    &format!(
                        "MPI_Allreduce(MPI_IN_PLACE, &{}, 1, {kind}, {with}, MPI_COMM_WORLD);",
                        self.local(&r.name)
                    ),
                );
            }
            self.line(0, "#endif");
        }
        self.line(depth, "}");
    }

    fn local(&self, name: &str) -> String {
        let name = function_name(&[name.to_string()], true);
        if self.taken.has(&name) || name == self.space {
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
            matched: fresh("matched", &|name| bound.iter().any(|b| b.starts_with(name))),
        }
    }

    /// `template <typename Effects, typename Open> Result handle(Order order, Effects& effects, const Open& open)`.
    /// `defining`: a parameter the body does not read is marked as such.
    fn signature(&self, id: FunctionId, locals: &Locals, defining: bool) -> String {
        let function = &self.model.functions[id];
        let reads = |name: &str| function.body.as_ref().is_none_or(|b| b.uses(name));
        let mut generics = vec![];
        let mut params = vec![];
        for param in &function.params {
            let mark = if defining && !reads(&param.name) {
                "[[maybe_unused]] "
            } else {
                ""
            };
            params.push(format!(
                "{mark}{} {}",
                self.param_ty(&param.ty),
                self.local(&param.name)
            ));
        }
        if !function.effects.is_empty() {
            generics.push(format!("typename {}", self.doer));
            let handed = function.body.is_none() || self.model.hands_on_effects(function);
            let mark = if defining && !handed {
                "[[maybe_unused]] "
            } else {
                ""
            };
            params.push(format!("{mark}{}& {}", self.doer, locals.effects));
        }
        if function.body.is_some() && function.needs_open {
            generics.push(format!("typename {}", self.holder));
            params.push(format!("const {}& {}", self.holder, locals.open));
        }
        let template = if generics.is_empty() {
            String::new()
        } else {
            format!("template <{}>\n", generics.join(", "))
        };
        let output = match &function.output {
            TypeRef::Unit => "void".to_string(),
            ty => self.ty(ty),
        };
        let inline = if generics.is_empty() { "inline " } else { "" };
        format!(
            "{template}{inline}{output} {}({})",
            self.functions[id],
            params.join(", ")
        )
    }

    /// `tail`: the step ends the function.
    fn step(&mut self, step: &Step, depth: usize, nesting: usize, locals: &Locals, tail: bool) {
        let model = self.model;
        match step {
            Step::Call(value) => {
                let value = self.expr(value, locals);
                self.line(depth, &format!("{value};"));
            }
            Step::Return(value) => {
                let value = self.expr(value, locals);
                self.line(depth, &format!("return {value};"));
            }
            Step::NotGenerated { text, message } => {
                self.comment(depth, text);
                self.line(
                    depth,
                    &format!("throw std::logic_error({});", quoted(message)),
                );
            }
            Step::Block(steps) => {
                for (i, step) in steps.iter().enumerate() {
                    self.step(step, depth, nesting, locals, tail && i + 1 == steps.len());
                }
            }
            Step::Let {
                name,
                ty,
                mutable,
                value,
            } => {
                let constant = if *mutable { "" } else { "const " };
                let line = format!(
                    "{constant}{} {} = {};",
                    self.ty(ty),
                    self.local(name),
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
            Step::For { item, list, body } => {
                let line = format!(
                    "for (const auto& {} : {}) {{",
                    self.local(item),
                    self.expr(list, locals)
                );
                self.line(depth, &line);
                self.step(body, depth + 1, nesting, locals, false);
                self.line(depth, "}");
            }
            Step::Range {
                item,
                from,
                to,
                step,
                body,
                parallel,
            } => {
                if let Some(parallel) = parallel {
                    self.each(
                        item,
                        from,
                        to,
                        step.as_ref(),
                        body,
                        parallel,
                        depth,
                        nesting,
                        locals,
                    );
                    return;
                }
                let item = self.local(item);
                let by = match step {
                    Some(step) => format!("{item} += {}", self.expr(step, locals)),
                    None => format!("++{item}"),
                };
                let line = format!(
                    "for (std::int64_t {item} = {}; {item} <= {}; {by}) {{",
                    self.expr(from, locals),
                    self.expr(to, locals)
                );
                self.line(depth, &line);
                self.step(body, depth + 1, nesting, locals, false);
                self.line(depth, "}");
            }
            Step::While { condition, body } => {
                self.line(
                    depth,
                    &format!("while ({}) {{", self.expr(condition, locals)),
                );
                self.step(body, depth + 1, nesting, locals, false);
                self.line(depth, "}");
            }
            Step::If {
                condition,
                then,
                otherwise,
            } => {
                self.line(depth, &format!("if ({}) {{", self.expr(condition, locals)));
                self.step(then, depth + 1, nesting, locals, false);
                if let Some(otherwise) = otherwise {
                    self.line(depth, "} else {");
                    self.step(otherwise, depth + 1, nesting, locals, false);
                }
                self.line(depth, "}");
            }
            Step::Switch { subject, ty, arms } => {
                let union = matches!(model.types[*ty].shape, Shape::Union(_));
                let held = format!("{}{nesting}", locals.matched);
                let value = self.expr(subject, locals);
                self.line(depth, "{");
                self.line(depth + 1, &format!("const auto& {held} = {value};"));
                let on = if union {
                    format!("{held}.value.index()")
                } else {
                    held.clone()
                };
                self.line(depth + 1, &format!("switch ({on}) {{"));
                let name = self.types[*ty].clone();
                for arm in arms {
                    match &arm.pattern {
                        Pattern::Member(index) => {
                            let label = if union {
                                index.to_string()
                            } else {
                                format!("{name}::{}", self.variants[*ty][*index])
                            };
                            self.line(depth + 2, &format!("case {label}: {{"));
                        }
                        Pattern::Type { variant, bind } => {
                            self.line(depth + 2, &format!("case {variant}: {{"));
                            if let Some(bind) = bind.as_ref().filter(|b| arm.body.uses(b)) {
                                let got = format!("std::get<{variant}>({held}.value)");
                                let got = if self.variant_boxed(*ty, *variant) {
                                    format!("*{got}")
                                } else {
                                    got
                                };
                                self.line(
                                    depth + 3,
                                    &format!("const auto& {} = {got};", self.local(bind)),
                                );
                            }
                        }
                    }
                    self.step(&arm.body, depth + 3, nesting + 1, locals, tail);
                    self.line(depth + 3, "break;");
                    self.line(depth + 2, "}");
                }
                self.line(depth + 1, "}");
                self.line(depth, "}");
                if tail {
                    self.line(
                        depth,
                        &format!(
                            "throw std::logic_error({});",
                            quoted(&format!("a value that is no member of {name}"))
                        ),
                    );
                }
            }
        }
    }

    /// Where a name or a field of it is kept, to be read without a copy.
    fn place(&self, expr: &Expr) -> Option<String> {
        match expr {
            Expr::Name(name) => Some(self.local(name)),
            Expr::Field { value, ty, index } if !self.field_boxed(*ty, *index) => Some(format!(
                "{}.{}",
                self.place(value)?,
                self.fields[*ty][*index]
            )),
            _ => None,
        }
    }

    fn expr(&self, expr: &Expr, locals: &Locals) -> String {
        match expr {
            Expr::Name(name) => self.local(name),
            Expr::Value(value) => self.value(value),
            Expr::Field { value, ty, index } => {
                let inner = match self.place(value) {
                    Some(place) => place,
                    None => format!("({})", self.expr(value, locals)),
                };
                let field = format!("{inner}.{}", self.fields[*ty][*index]);
                if self.field_boxed(*ty, *index) {
                    format!("(*{field})")
                } else {
                    field
                }
            }
            Expr::Record { ty, fields } => {
                let given: Vec<String> = fields
                    .iter()
                    .enumerate()
                    .map(|(i, value)| {
                        let value = self.expr(value, locals);
                        if self.field_boxed(*ty, i) {
                            let Shape::Record(declared) = &self.model.types[*ty].shape else {
                                return value;
                            };
                            format!(
                                "std::make_shared<const {}>({value})",
                                self.ty(&declared[i].ty)
                            )
                        } else {
                            value
                        }
                    })
                    .collect();
                format!("{}{{{}}}", self.types[*ty], given.join(", "))
            }
            Expr::List { items, .. } => {
                if items.is_empty() {
                    return "{}".into();
                }
                format!(
                    "std::vector{{{}}}",
                    items
                        .iter()
                        .map(|i| self.expr(i, locals))
                        .collect::<Vec<_>>()
                        .join(", ")
                )
            }
            Expr::Not(value) => format!("!({})", self.expr(value, locals)),
            Expr::Negate(value) => format!("-({})", self.expr(value, locals)),
            Expr::AsNumber(value) => format!("static_cast<double>({})", self.expr(value, locals)),
            Expr::Builtin {
                builtin,
                args,
                whole,
            } => super::numeric(
                crate::body_reader::MathTarget::CppMath,
                *builtin,
                *whole,
                args.iter().map(|a| self.expr(a, locals)),
            ),
            Expr::Grid {
                width,
                height,
                value,
                cell,
            } => format!(
                "Grid<{}>({}, {}, {})",
                self.ty(cell),
                self.expr(width, locals),
                self.expr(height, locals),
                self.expr(value, locals)
            ),
            Expr::Sequence { bytes, list, index } => super::sequence(
                crate::body_reader::ListTarget::CppList,
                *bytes,
                self.expr(list, locals),
                index.as_ref().map(|i| self.expr(i, locals)),
            ),
            Expr::At { grid, column, row } => {
                let grid = match self.place(grid) {
                    Some(place) => place,
                    None => format!("({})", self.expr(grid, locals)),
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
                    // `a && b || c` is read as Axiom reads it, and the compiler asks for brackets.
                    let and_in_or = *op == Op::OrElse
                        && matches!(
                            e,
                            Expr::Binary {
                                op: Op::AndAlso,
                                ..
                            }
                        );
                    if e.bracketed(*op, right) || and_in_or {
                        format!("({text})")
                    } else {
                        text
                    }
                };
                let (l, r) = (side(left, false), side(right, true));
                if *op == Op::Plus {
                    if let TypeRef::List(_) = self.model.settled(ty) {
                        return format!(
                            "[&] {{ auto joined = {l}; const auto& tail = {r}; joined.insert(joined.end(), tail.begin(), tail.end()); return joined; }}()"
                        );
                    }
                }
                if *op == Op::Remainder {
                    use crate::body_reader::{remainder_prefix, RemainderTarget::*};
                    let prefix = remainder_prefix(CppWord);
                    return format!("{prefix}{l}, {r}}})");
                }
                let sign = crate::body_reader::infix_text(*op, false);
                format!("{l} {sign} {r}")
            }
            Expr::Call { function, args } => {
                let called = &self.model.functions[*function];
                let mut given: Vec<String> = args.iter().map(|a| self.expr(a, locals)).collect();
                if !called.effects.is_empty() {
                    given.push(locals.effects.clone());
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
                self.wrapped(*to, *variant, inner)
            }
            Expr::Widen {
                value,
                from,
                to,
                pairs,
            } => {
                let from_union = matches!(self.model.types[*from].shape, Shape::Union(_));
                let to_union = matches!(self.model.types[*to].shape, Shape::Union(_));
                let holds = |ty: TypeId, index: usize| match &self.model.types[ty].shape {
                    Shape::Union(variants) => matches!(variants[index], Variant::Type(_)),
                    _ => false,
                };
                let from_name = &self.types[*from];
                let to_name = &self.types[*to];
                let mut arms = vec![];
                for (a, b) in pairs {
                    let label = if from_union {
                        a.to_string()
                    } else {
                        format!("{from_name}::{}", self.variants[*from][*a])
                    };
                    let given = if holds(*from, *a) {
                        let got = format!("std::get<{a}>(given.value)");
                        let got = if self.variant_boxed(*from, *a) {
                            format!("*{got}")
                        } else {
                            got
                        };
                        self.wrapped(*to, *b, got)
                    } else if to_union {
                        format!("{to_name}{{{to_name}::{}{{}}}}", self.variants[*to][*b])
                    } else {
                        format!("{to_name}::{}", self.variants[*to][*b])
                    };
                    arms.push(format!("case {label}: return {given};"));
                }
                let on = if from_union {
                    "given.value.index()"
                } else {
                    "given"
                };
                format!(
                    "[&](const {from_name}& given) -> {to_name} {{ switch ({on}) {{ {} }} throw std::logic_error(\"a value that is no member of {from_name}\"); }}({})",
                    arms.join(" "),
                    self.expr(value, locals)
                )
            }
        }
    }
}
