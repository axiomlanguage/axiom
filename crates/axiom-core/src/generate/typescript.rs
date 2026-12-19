//! The model as TypeScript.
//!
//! - a listed set: a union of its members as literals, and an array of them;
//! - a set of numbers: `number`, and a guard `isName` that checks the ends
//!   and the step;
//! - a record: an interface, and the values it gives its fields;
//! - a union: a union; an open type: a branded type nothing can make;
//! - an effect: an object of functions, which a function that names it is
//!   given; a contract without a body: a method of the interface `Open`,
//!   which a function that calls it is given;
//! - a body: a `switch` with one case for every member.
use super::model::*;
use super::names::{claim, fresh, is_identifier, lower_camel, one_line, upper_camel, Taken};
use super::Note;

const RESERVED: &[&str] = &[
    "break",
    "case",
    "catch",
    "class",
    "const",
    "continue",
    "debugger",
    "default",
    "delete",
    "do",
    "else",
    "enum",
    "export",
    "extends",
    "false",
    "finally",
    "for",
    "function",
    "if",
    "import",
    "in",
    "instanceof",
    "new",
    "null",
    "return",
    "super",
    "switch",
    "this",
    "throw",
    "true",
    "try",
    "typeof",
    "var",
    "void",
    "while",
    "with",
    "as",
    "implements",
    "interface",
    "let",
    "package",
    "private",
    "protected",
    "public",
    "static",
    "yield",
    "any",
    "boolean",
    "constructor",
    "declare",
    "get",
    "module",
    "require",
    "number",
    "set",
    "string",
    "symbol",
    "type",
    "from",
    "of",
    "async",
    "await",
    "undefined",
    "arguments",
    "eval",
    "never",
    "unknown",
    "object",
    "bigint",
];

/// Values the generated code itself calls.
const GLOBALS: &[&str] = &[
    "Error",
    "RangeError",
    "Math",
    "Number",
    "String",
    "TextEncoder",
];

fn escaped(name: String) -> String {
    if RESERVED.contains(&name.as_str()) {
        format!("{name}_")
    } else {
        name
    }
}

/// A type keeps its name where TypeScript takes it.
fn type_name(parts: &[String], own: bool) -> String {
    escaped(match parts {
        [one] if own && is_identifier(one) => one.clone(),
        _ => upper_camel(parts),
    })
}

fn value_name(parts: &[String], own: bool) -> String {
    let name = escaped(match parts {
        [one] if own && is_identifier(one) => one.clone(),
        _ => lower_camel(parts),
    });
    if GLOBALS.contains(&name.as_str()) {
        format!("{name}_")
    } else {
        name
    }
}

fn quoted(text: &str) -> String {
    serde_json::to_string(text).unwrap_or_else(|_| "\"\"".into())
}

fn literal(member: &Member) -> String {
    match member.kind {
        MemberKind::Name => quoted(&member.text),
        MemberKind::Number | MemberKind::Bool | MemberKind::Null => member.text.clone(),
    }
}

struct Emitter<'a> {
    model: &'a Model,
    notes: &'a mut Vec<Note>,
    taken: Taken,
    types: Vec<String>,
    effects: Vec<String>,
    constants: Vec<String>,
    functions: Vec<String>,
    open: String,
    unreachable: String,
    uses_unreachable: bool,
    /// The names of the grid type and of what makes and copies one.
    grid: [String; 3],
    out: String,
}

/// The names one function uses for what it is given beside its input.
struct Locals {
    effects: String,
    open: String,
    matched: String,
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
        .map(|c| claim(&mut taken, &c.name, &c.at, &value_name, notes))
        .collect();
    let functions: Vec<String> = model
        .functions
        .iter()
        .map(|f| claim(&mut taken, &f.name, &f.at, &value_name, notes))
        .collect();
    let open = taken.numbered("Open");
    let unreachable = taken.numbered("unreachable");
    let grid = [
        taken.numbered("Grid"),
        taken.numbered("gridOf"),
        taken.numbered("gridCopy"),
    ];
    let mut emitter = Emitter {
        model,
        notes,
        taken,
        types,
        effects,
        constants,
        functions,
        open,
        unreachable,
        uses_unreachable: false,
        grid,
        out: String::new(),
    };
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
            self.line(depth, format!("// {}", line.trim_end()).trim_end());
        }
    }
    fn imported(from: &Option<String>) -> String {
        from.as_ref()
            .map_or(String::new(), |file| format!(" (from {file})"))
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
        if model.uses_grids() {
            let [grid, of, copy] = &self.grid;
            let source =
                crate::body_reader::grid_projection(crate::body_reader::ListTarget::ScriptList)
                    .concat();
            self.out.push_str(
                &source
                    .replace("Grid<", &format!("{grid}<"))
                    .replace("gridOf<", &format!("{of}<"))
                    .replace("gridCopy<", &format!("{copy}<")),
            );
        }
        for id in 0..model.types.len() {
            self.line(0, "");
            self.type_def(id);
        }
        for (id, effect) in model.effects.iter().enumerate() {
            self.line(0, "");
            self.comment(
                0,
                &format!(
                    "open: {}{}. A function that names it after `!` is given it: the functions it does this with.",
                    effect.name.axiom,
                    Self::imported(&effect.from)
                ),
            );
            let name = self.effects[id].clone();
            self.line(
                0,
                &format!(
                    "export type {name} = {{ readonly [name: string]: (...args: never[]) => unknown }};"
                ),
            );
        }
        for (id, constant) in model.constants.iter().enumerate() {
            self.line(0, "");
            self.comment(0, &one_line(&constant.written));
            let line = format!(
                "export const {}: {} = {};",
                self.constants[id],
                self.ty(&constant.ty),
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
                "The contracts that have no body: a function that calls one is given them.",
            );
            let open = self.open.clone();
            self.line(0, &format!("export interface {open} {{"));
            for id in contracts {
                let function = &model.functions[id];
                self.comment(
                    1,
                    &format!(
                        "open: {}{}",
                        one_line(&function.written),
                        Self::imported(&function.from)
                    ),
                );
                let locals = self.locals(function);
                let signature = self.signature(id, &locals, false);
                self.line(1, &format!("{}{signature};", self.functions[id]));
            }
            self.line(0, "}");
        }
        for (id, function) in model.functions.iter().enumerate() {
            if function.body.is_some() {
                self.line(0, "");
                self.function(id);
            }
        }
        if self.uses_unreachable {
            let unreachable = self.unreachable.clone();
            self.line(0, "");
            self.line(
                0,
                &format!("function {unreachable}(value: never): never {{"),
            );
            self.line(
                1,
                "throw new Error(`a value that is no member of its set: ${String(value)}`);",
            );
            self.line(0, "}");
        }
        if model.selects_list() {
            self.out.push_str(&crate::body_reader::selection_runtime(
                crate::body_reader::ListTarget::ScriptList,
            ));
        }
    }

    fn ty(&self, ty: &TypeRef) -> String {
        match ty {
            TypeRef::Named(id) => self.types[*id].clone(),
            TypeRef::Text => "string".into(),
            TypeRef::Bool => "boolean".into(),
            TypeRef::Number | TypeRef::Integer | TypeRef::Natural => "number".into(),
            TypeRef::Unit => "undefined".into(),
            TypeRef::List(item) => format!("{}[]", self.ty(item)),
            TypeRef::Grid(item) => format!("{}<{}>", self.grid[0], self.ty(item)),
            TypeRef::Tuple(items) => format!(
                "[{}]",
                items
                    .iter()
                    .map(|i| self.ty(i))
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        }
    }

    fn value(&self, value: &Value) -> String {
        match value {
            Value::Member { ty, index } => match &self.model.types[*ty].shape {
                Shape::Members(members) => literal(&members[*index]),
                _ => "undefined".into(),
            },
            Value::Variant { ty, index, inner } => match (&self.model.types[*ty].shape, inner) {
                (_, Some(inner)) => self.value(inner),
                (Shape::Union(variants), None) => match &variants[*index] {
                    Variant::Member(member) => literal(member),
                    Variant::Type(_) => "undefined".into(),
                },
                _ => "undefined".into(),
            },
            Value::Number { text, .. } => text.clone(),
            Value::Text(text) => quoted(text),
            Value::Bool(value) => value.to_string(),
            Value::List(items) => format!(
                "[{}]",
                items
                    .iter()
                    .map(|i| self.value(i))
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        }
    }

    fn type_def(&mut self, id: TypeId) {
        let model = self.model;
        let def = &model.types[id];
        let name = self.types[id].clone();
        let from = Self::imported(&def.from);
        match &def.shape {
            Shape::Members(members) => {
                self.comment(0, &format!("{}{from}", one_line(&def.written)));
                let literals: Vec<String> = members.iter().map(literal).collect();
                let union = if literals.is_empty() {
                    "never".to_string()
                } else {
                    literals.join(" | ")
                };
                self.line(0, &format!("export type {name} = {union};"));
                let list = self
                    .taken
                    .numbered(&escaped(lower_camel(&[name.clone(), "Members".into()])));
                self.line(
                    0,
                    &format!(
                        "export const {list}: readonly {name}[] = [{}];",
                        literals.join(", ")
                    ),
                );
            }
            Shape::Numbers(numbers) => {
                self.comment(0, &format!("{}{from}", one_line(&def.written)));
                self.line(0, &format!("export type {name} = number;"));
                let guard = self
                    .taken
                    .numbered(&lower_camel(&["is".into(), name.clone()]));
                self.line(
                    0,
                    &format!("export function {guard}(n: number): n is {name} {{"),
                );
                let whole = numbers.whole();
                let check = numbers.predicate(crate::number_grid::GridDialect::ScriptPredicate);
                let mut inside = vec![if whole && check.is_some() {
                    "Number.isSafeInteger(n)".to_string()
                } else if whole {
                    "Number.isInteger(n)".to_string()
                } else {
                    "Number.isFinite(n)".to_string()
                }];
                let mut outside = vec![format!("!{}", inside[0])];
                if let Some(low) = numbers.low {
                    inside.push(format!("n >= {}", numbers.decimal(low)));
                    outside.push(format!("n < {}", numbers.decimal(low)));
                }
                if let Some(high) = numbers.high {
                    inside.push(format!("n <= {}", numbers.decimal(high)));
                    outside.push(format!("n > {}", numbers.decimal(high)));
                }
                if let Some(check) = check {
                    self.line(1, &format!("if ({}) return false;", outside.join(" || ")));
                    self.line(1, &format!("return {check};"));
                } else {
                    self.line(1, &format!("return {};", inside.join(" && ")));
                }
                self.line(0, "}");
            }
            Shape::Record(fields) => {
                self.comment(0, &format!("{}{from}", one_line(&def.written)));
                self.line(0, &format!("export interface {name} {{"));
                let key = |field: &Field| {
                    if is_identifier(&field.name) {
                        field.name.clone()
                    } else {
                        quoted(&field.name)
                    }
                };
                for field in fields {
                    let line = format!("{}: {};", key(field), self.ty(&field.ty));
                    self.line(1, &line);
                }
                self.line(0, "}");
                let given: Vec<&Field> = fields.iter().filter(|f| f.default.is_some()).collect();
                if !given.is_empty() {
                    let defaults = self
                        .taken
                        .numbered(&escaped(lower_camel(&[name.clone(), "Defaults".into()])));
                    let ty = if given.len() == fields.len() {
                        name.clone()
                    } else {
                        let kept: Vec<String> = given
                            .iter()
                            .map(|f| format!("{}: {}", key(f), self.ty(&f.ty)))
                            .collect();
                        format!("{{ {} }}", kept.join("; "))
                    };
                    let values: Vec<String> = given
                        .iter()
                        .map(|f| {
                            let value = f.default.as_ref().map(|v| self.value(v));
                            format!("{}: {}", key(f), value.unwrap_or_default())
                        })
                        .collect();
                    self.comment(
                        0,
                        &format!("The values {} gives its fields.", def.name.axiom),
                    );
                    self.line(
                        0,
                        &format!(
                            "export const {defaults}: {ty} = {{ {} }};",
                            values.join(", ")
                        ),
                    );
                }
            }
            Shape::Union(variants) => {
                self.comment(0, &format!("{}{from}", one_line(&def.written)));
                let options: Vec<String> = variants
                    .iter()
                    .map(|v| match v {
                        Variant::Member(member) => literal(member),
                        Variant::Type(ty) => self.ty(ty),
                    })
                    .collect();
                self.line(0, &format!("export type {name} = {};", options.join(" | ")));
            }
            Shape::Alias(ty) => {
                self.comment(0, &format!("{}{from}", one_line(&def.written)));
                let line = format!("export type {name} = {};", self.ty(ty));
                self.line(0, &line);
            }
            Shape::Open => {
                self.comment(
                    0,
                    &format!(
                        "open: {}{from}. Nothing says what is behind it, so nothing here can make one.",
                        one_line(&def.written)
                    ),
                );
                self.line(
                    0,
                    &format!(
                        "export type {name} = {{ readonly __open: {} }};",
                        quoted(&def.name.axiom)
                    ),
                );
            }
        }
    }

    /// A name a body binds, as a name TypeScript takes and nothing else has.
    fn local(&self, name: &str) -> String {
        let name = value_name(&[name.to_string()], true);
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
            matched: fresh("matched", &|name| bound.iter().any(|b| b.starts_with(name))),
        }
    }

    /// `(input: Order, effects: { Bank: Bank }, open: Open): Result`.
    fn signature(&self, id: FunctionId, locals: &Locals, open: bool) -> String {
        let function = &self.model.functions[id];
        let mut params: Vec<String> = function
            .params
            .iter()
            .map(|p| format!("{}: {}", self.local(&p.name), self.ty(&p.ty)))
            .collect();
        if !function.effects.is_empty() {
            let given: Vec<String> = function
                .effects
                .iter()
                .map(|e| format!("{0}: {0}", self.effects[*e]))
                .collect();
            params.push(format!("{}: {{ {} }}", locals.effects, given.join("; ")));
        }
        if open {
            params.push(format!("{}: {}", locals.open, self.open));
        }
        let output = match &function.output {
            TypeRef::Unit => "void".to_string(),
            ty => self.ty(ty),
        };
        format!("({}): {output}", params.join(", "))
    }

    fn function(&mut self, id: FunctionId) {
        let model = self.model;
        let function = &model.functions[id];
        let Some(body) = &function.body else { return };
        self.comment(
            0,
            &format!(
                "{}{}",
                one_line(&function.written),
                Self::imported(&function.from)
            ),
        );
        let locals = self.locals(function);
        let signature = self.signature(id, &locals, function.needs_open);
        self.line(
            0,
            &format!("export function {}{signature} {{", self.functions[id]),
        );
        self.step(body, 1, 1, &locals, function);
        self.line(0, "}");
    }

    fn step(&mut self, step: &Step, depth: usize, nesting: usize, locals: &Locals, of: &Function) {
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
                self.line(depth, &format!("throw new Error({});", quoted(message)));
            }
            Step::Block(steps) => {
                for step in steps {
                    self.step(step, depth, nesting, locals, of);
                }
            }
            Step::Let {
                name,
                ty,
                mutable,
                value,
            } => {
                let keyword = if *mutable { "let" } else { "const" };
                let line = format!(
                    "{keyword} {}: {} = {};",
                    self.local(name),
                    self.ty(ty),
                    self.owned(value, ty, locals)
                );
                self.line(depth, &line);
            }
            Step::Assign { name, ty, value } => {
                let line = format!("{} = {};", self.local(name), self.owned(value, ty, locals));
                self.line(depth, &line);
            }
            Step::Put {
                name,
                column,
                row,
                value,
            } => {
                let grid = self.local(name);
                let line = format!(
                    "{grid}.cells[$cell({grid}, {}, {})] = {};",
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
                let item = self.local(item);
                let by = match step {
                    Some(step) => format!("{item} += {}", self.expr(step, locals)),
                    None => format!("{item}++"),
                };
                let line = format!(
                    "for (let {item} = {}; {item} <= {}; {by}) {{",
                    self.expr(from, locals),
                    self.expr(to, locals)
                );
                self.line(depth, &line);
                self.step(body, depth + 1, nesting, locals, of);
                self.line(depth, "}");
            }
            Step::While { condition, body } => {
                self.line(
                    depth,
                    &format!("while ({}) {{", self.expr(condition, locals)),
                );
                self.step(body, depth + 1, nesting, locals, of);
                self.line(depth, "}");
            }
            Step::For { item, list, body } => {
                let line = format!(
                    "for (const {} of {}) {{",
                    self.local(item),
                    self.expr(list, locals)
                );
                self.line(depth, &line);
                self.step(body, depth + 1, nesting, locals, of);
                self.line(depth, "}");
            }
            Step::If {
                condition,
                then,
                otherwise,
            } => {
                self.line(depth, &format!("if ({}) {{", self.expr(condition, locals)));
                self.step(then, depth + 1, nesting, locals, of);
                if let Some(otherwise) = otherwise {
                    self.line(depth, "} else {");
                    self.step(otherwise, depth + 1, nesting, locals, of);
                }
                self.line(depth, "}");
            }
            Step::Switch { subject, ty, arms } => {
                let subject = match subject {
                    Expr::Name(name) => self.local(name),
                    other => {
                        let held = format!("{}{nesting}", locals.matched);
                        let value = self.expr(other, locals);
                        self.line(depth, &format!("const {held} = {value};"));
                        held
                    }
                };
                let variants: Vec<Variant> = match &model.types[*ty].shape {
                    Shape::Members(members) => {
                        members.iter().cloned().map(Variant::Member).collect()
                    }
                    Shape::Union(variants) => variants.clone(),
                    _ => vec![],
                };
                self.line(depth, &format!("switch ({subject}) {{"));
                let mut typed: Vec<&Arm> = vec![];
                for arm in arms {
                    match &arm.pattern {
                        Pattern::Member(index) => {
                            let Some(Variant::Member(member)) = variants.get(*index) else {
                                continue;
                            };
                            self.line(depth + 1, &format!("case {}: {{", literal(member)));
                            self.step(&arm.body, depth + 2, nesting + 1, locals, of);
                            self.line(depth + 1, "}");
                        }
                        Pattern::Type { .. } => typed.push(arm),
                    }
                }
                match typed.as_slice() {
                    [] => {
                        self.uses_unreachable = true;
                        self.line(depth + 1, "default:");
                        self.line(
                            depth + 2,
                            &format!("return {}({subject});", self.unreachable),
                        );
                    }
                    // What is no listed member is the one option that is a type.
                    [arm] => {
                        self.line(depth + 1, "default: {");
                        if let Pattern::Type {
                            bind: Some(bind), ..
                        } = &arm.pattern
                        {
                            if arm.body.uses(bind) {
                                self.line(
                                    depth + 2,
                                    &format!("const {} = {subject};", self.local(bind)),
                                );
                            }
                        }
                        self.step(&arm.body, depth + 2, nesting + 1, locals, of);
                        self.line(depth + 1, "}");
                    }
                    _ => {
                        let message = format!(
                            "not generated: TypeScript cannot tell the options of {} apart in {}",
                            model.types[*ty].name.axiom, of.name.axiom
                        );
                        self.notes.push(Note {
                            start: of.at.start,
                            end: of.at.end,
                            message: message.clone(),
                        });
                        self.line(depth + 1, "default:");
                        self.line(
                            depth + 2,
                            &format!("throw new Error({});", quoted(&message)),
                        );
                    }
                }
                self.line(depth, "}");
            }
        }
    }

    fn elements(&self, items: &[Expr], element: &TypeRef, locals: &Locals) -> String {
        items
            .iter()
            .map(|i| self.owned(i, element, locals))
            .collect::<Vec<_>>()
            .join(", ")
    }

    /// A value given to a name of its own: a grid another name holds is
    /// copied, since a grid is written into in place.
    fn owned(&self, expr: &Expr, ty: &TypeRef, locals: &Locals) -> String {
        let text = self.expr(expr, locals);
        let held = matches!(
            expr,
            Expr::Name(_) | Expr::Field { .. } | Expr::Sequence { .. }
        );
        if held && matches!(self.model.settled(ty), TypeRef::Grid(_)) {
            format!("{}({text})", self.grid[2])
        } else {
            text
        }
    }

    fn expr(&self, expr: &Expr, locals: &Locals) -> String {
        match expr {
            Expr::Name(name) => self.local(name),
            Expr::Value(value) => self.value(value),
            Expr::Field { value, ty, index } => {
                let name = match &self.model.types[*ty].shape {
                    Shape::Record(fields) => fields[*index].name.clone(),
                    _ => String::new(),
                };
                let inner = self.expr(value, locals);
                if is_identifier(&name) {
                    format!("{inner}.{name}")
                } else {
                    format!("{inner}[{}]", quoted(&name))
                }
            }
            Expr::Record { ty, fields } => {
                let Shape::Record(declared) = &self.model.types[*ty].shape else {
                    return "undefined".into();
                };
                let given: Vec<String> = declared
                    .iter()
                    .zip(fields)
                    .map(|(field, value)| {
                        let key = if is_identifier(&field.name) {
                            field.name.clone()
                        } else {
                            quoted(&field.name)
                        };
                        format!("{key}: {}", self.owned(value, &field.ty, locals))
                    })
                    .collect();
                format!("{{ {} }}", given.join(", "))
            }
            Expr::List { items, element } => format!("[{}]", self.elements(items, element, locals)),
            Expr::Not(value) => format!("!({})", self.expr(value, locals)),
            Expr::Negate(value) => format!("-({})", self.expr(value, locals)),
            Expr::AsNumber(value) => self.expr(value, locals),
            Expr::Builtin {
                builtin,
                args,
                whole,
            } => super::numeric(
                crate::body_reader::MathTarget::ScriptMath,
                *builtin,
                *whole,
                args.iter().map(|a| self.expr(a, locals)),
            ),
            Expr::Grid {
                width,
                height,
                value,
                ..
            } => format!(
                "{}({}, {}, {})",
                self.grid[1],
                self.expr(width, locals),
                self.expr(height, locals),
                self.expr(value, locals)
            ),
            Expr::Sequence { bytes, list, index } => super::sequence(
                crate::body_reader::ListTarget::ScriptList,
                *bytes,
                self.expr(list, locals),
                index.as_ref().map(|i| self.expr(i, locals)),
            ),
            Expr::At { grid, column, row } => format!(
                "$read({}, {}, {})",
                self.expr(grid, locals),
                self.expr(column, locals),
                self.expr(row, locals)
            ),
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
                if *op == Op::Plus && matches!(self.model.settled(ty), TypeRef::List(_)) {
                    // A list written out is spread where it stands.
                    let spread = |e: &Expr| match e {
                        Expr::List { items, element } => self.elements(items, element, locals),
                        _ => format!("...{}", self.expr(e, locals)),
                    };
                    return format!("[{}, {}]", spread(left), spread(right));
                }
                if *op == Op::Remainder {
                    use crate::body_reader::{remainder_prefix, RemainderTarget::*};
                    let prefix = remainder_prefix(ScriptWord);
                    return format!("{prefix}{l}, {r})");
                }
                let sign = crate::body_reader::infix_text(*op, true);
                format!("{l} {sign} {r}")
            }
            // A smaller set is already one of the larger in TypeScript.
            Expr::Wrap { value, .. } | Expr::Widen { value, .. } => self.expr(value, locals),
            Expr::Call { function, args } => {
                let called = &self.model.functions[*function];
                let mut given: Vec<String> = args
                    .iter()
                    .zip(&called.params)
                    .map(|(a, p)| self.owned(a, &p.ty, locals))
                    .collect();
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
        }
    }
}
