//! One walk of a checked body. Axiom supplies statement syntax.
//! Axiom schedules match arms and function declarations. The adapter
//! supplies allocated names, escaped literals and the indexed bodies.
use super::{
    dependencies::{Layout, ResolvedModel},
    model::*,
    names::{one_line, Locals},
    Emitter,
};
use crate::body_reader::{
    binary_text, branch_header, group_side, lazy_operator, numeric_text, range_header,
    sequence_text, while_header, ListTarget, MathTarget,
};
use crate::name_policy::{
    assignment_line, binding_line, capture_operand, cell_line, invoke_function, list_loop_line,
    ordered_scope, result_line, sequence_operands, NameTarget,
};

/// Read declaration names and storage decisions once per conversion.
/// Axiom chooses how to construct the result and transfer a payload.
pub(super) struct Choices<'a> {
    pub target: NameTarget,
    pub model: &'a ResolvedModel,
    pub layout: Option<&'a Layout<'a>>,
    pub types: &'a [String],
    pub tags: &'a [Vec<String>],
    pub fields: &'a [Vec<String>],
    pub functions: &'a [String],
    pub grid: &'a str,
}

impl Choices<'_> {
    fn key(&self, id: TypeId, index: usize) -> (String, bool) {
        if self.target != NameTarget::ScriptNames {
            return (self.fields[id][index].clone(), false);
        }
        let Shape::Record(fields) = &self.model.types[id].shape else {
            unreachable!()
        };
        let name = &fields[index].name;
        if super::names::is_identifier(name) {
            (name.clone(), false)
        } else {
            (self.target.quoted(name), true)
        }
    }

    fn access(&self, owner: String, id: TypeId, index: usize) -> String {
        let (key, quoted) = self.key(id, index);
        let indirect = self.layout.is_some_and(|layout| layout.indirect(id, index));
        crate::name_policy::access_field(self.target, owner, key, quoted, indirect)
    }

    /// Visit each checked value once, including nested lists and payloads.
    pub fn value(&self, value: &Value, borrowed: bool) -> String {
        use crate::name_policy::{list_literal, number_literal, text_literal};
        match value {
            Value::Member { ty, index }
            | Value::Variant {
                ty,
                index,
                inner: None,
            } => self.construct(*ty, *index, String::new()),
            Value::Variant {
                ty,
                index,
                inner: Some(inner),
            } => self.construct(*ty, *index, self.value(inner, borrowed)),
            Value::Number { ty, text } => {
                let (name, whole) = match self.model.terminal(ty) {
                    TypeRef::Named(id) => (
                        self.types[id].clone(),
                        matches!(&self.model.types[id].shape, Shape::Numbers(n) if crate::number_grid::grid_whole(n.clone())),
                    ),
                    ty => (
                        String::new(),
                        matches!(ty, TypeRef::Integer | TypeRef::Natural),
                    ),
                };
                number_literal(self.target, name, text.clone(), whole, text.contains('.'))
            }
            Value::Text(text) => {
                let size = if self.target == NameTarget::CppNames && text.contains('\0') {
                    text.len().to_string()
                } else {
                    String::new()
                };
                text_literal(self.target, self.target.quoted(text), size, borrowed, false)
            }
            Value::Bool(flag) => flag.to_string(),
            Value::List(items) => {
                let parts: Vec<_> = items.iter().map(|v| self.value(v, borrowed)).collect();
                list_literal(self.target, parts.join(", "), borrowed)
            }
        }
    }

    fn site(&self, id: TypeId, index: usize) -> crate::name_policy::VariantSite {
        use crate::name_policy::{CaseKind::*, VariantSite};
        let shape = &self.model.types[id].shape;
        let mut held_type = String::new();
        let kind = match shape {
            Shape::Union(options) => match &options[index] {
                Variant::Member(_) => MemberCase,
                Variant::Type(ty) if self.layout.is_some_and(|l| l.indirect(id, index)) => {
                    if self.target == NameTarget::CppNames {
                        held_type = CPP_TYPES.render(ty, "Grid", &|i| &self.types[i]);
                    }
                    BoxedCase
                }
                Variant::Type(_) => DirectCase,
            },
            _ => MemberCase,
        };
        VariantSite {
            owner: self.types[id].clone(),
            tag: self.tags[id][index].clone(),
            ordinal: index.to_string(),
            tagged: self.tagged(id),
            kind,
            held_type,
        }
    }

    fn tagged(&self, id: TypeId) -> bool {
        matches!(self.model.types[id].shape, Shape::Union(_))
    }

    pub fn construct(&self, id: TypeId, index: usize, value: String) -> String {
        if self.target == NameTarget::ScriptNames {
            return super::typescript::member_literal(self.model, id, index).unwrap_or(value);
        }
        crate::name_policy::variant_value(self.target, self.site(id, index), value)
    }

    pub fn widen(&self, from: TypeId, to: TypeId, destinations: &[usize], value: String) -> String {
        use crate::name_policy::{widen_arm, widen_expression};
        let arms: Vec<_> = destinations
            .iter()
            .enumerate()
            .map(|(i, &j)| widen_arm(self.target, self.site(from, i), self.site(to, j)))
            .collect();
        let separator = if self.target == NameTarget::RustNames {
            ", "
        } else {
            " "
        };
        widen_expression(
            self.target,
            self.types[from].clone(),
            self.types[to].clone(),
            self.tagged(from),
            value,
            arms.join(separator),
        )
    }
}

#[derive(Clone, Copy)]
pub(super) struct Site<'a> {
    pub depth: usize,
    pub nesting: usize,
    pub locals: &'a Locals,
    pub function: &'a Function,
    pub tail: bool,
}

impl<'a> Site<'a> {
    pub fn body(function: &'a Function, locals: &'a Locals) -> Self {
        Self {
            depth: 1,
            nesting: 1,
            locals,
            function,
            tail: true,
        }
    }

    pub fn arm(self, indent: usize) -> Self {
        Self {
            depth: self.depth + indent,
            nesting: self.nesting + 1,
            ..self
        }
    }

    pub fn nested(self, indent: usize) -> Self {
        Self {
            depth: self.depth + indent,
            tail: false,
            ..self
        }
    }
}

pub(super) struct Rounds<'a> {
    pub item: &'a str,
    pub from: &'a Expr,
    pub to: &'a Expr,
    pub step: Option<&'a Expr>,
    pub body: &'a Step,
}

// Keep the scope around the expression itself. In particular, evaluating
// a nested call in a skipped branch must never run its prelude.
#[derive(Default)]
pub(super) struct Operands {
    ordered: bool,
    bindings: String,
    next: usize,
}

impl Operands {
    pub fn new<'a>(
        target: NameTarget,
        args: impl IntoIterator<Item = &'a Expr>,
        lazy: bool,
    ) -> Self {
        let mut computed = 0;
        let mut calls = false;
        if target == NameTarget::CppNames && !lazy {
            for arg in args {
                if arg.computed() {
                    computed += 1;
                    if !calls {
                        calls = arg.has_call();
                    }
                }
            }
        }
        Self {
            ordered: sequence_operands(target, calls, computed, lazy),
            ..Self::default()
        }
    }

    pub fn take(&mut self, input: &Expr, value: String) -> String {
        if !self.ordered || !input.computed() {
            return value;
        }
        let name = format!("axiomArg{}", self.next);
        self.next += 1;
        self.bindings
            .push_str(&capture_operand(name.clone(), value));
        self.bindings.push(' ');
        name
    }

    pub fn finish(self, body: String) -> String {
        if self.ordered {
            ordered_scope(self.bindings, body, false)
        } else {
            body
        }
    }
}

impl Function {
    fn path(&self) -> crate::name_policy::CallPath {
        crate::name_policy::call_path(self.body.is_some(), self.needs_open)
    }
}

fn imported(from: &Option<String>) -> String {
    from.as_ref()
        .map_or(String::new(), |file| format!(" (from {file})"))
}

impl Emitter<'_> {
    fn choices(&self) -> Choices<'_> {
        Choices {
            target: self.target,
            model: self.model,
            functions: &self.names.functions,
            fields: &self.parts.fields,
            grid: if self.target == NameTarget::ScriptNames {
                &self.helpers.make_grid
            } else {
                self.grid_name()
            },
            types: &self.names.types,
            tags: &self.parts.variants,
            layout: self.layout.as_ref(),
        }
    }

    pub(super) fn line(&mut self, depth: usize, text: &str) {
        let out = &mut self.out;
        if !text.is_empty() {
            let indent = if self.target == NameTarget::RustNames {
                "    "
            } else {
                "  "
            };
            for _ in 0..depth {
                out.push_str(indent);
            }
            out.push_str(text);
        }
        out.push('\n');
    }

    pub(super) fn comment(&mut self, depth: usize, text: &str, doc: bool) {
        let mark = if doc && self.target == NameTarget::RustNames {
            "///"
        } else {
            "//"
        };
        for line in text.lines() {
            if self.target == NameTarget::CppNames {
                self.line(depth, &super::cpp::comment_line(line));
            } else {
                self.line(depth, format!("{mark} {}", line.trim_end()).trim_end());
            }
        }
    }

    pub(super) fn definition(
        &mut self,
        id: TypeId,
        companion: String,
        unions: Option<&super::dependencies::Unions>,
    ) {
        let def = &self.model.types[id];
        self.line(0, "");
        let note = crate::name_policy::type_note(
            self.target,
            one_line(&def.written),
            imported(&def.from),
            matches!(def.shape, Shape::Open),
        );
        self.comment(0, &note, true);
        let names = self.choices();
        let output = super::definitions::Definition {
            target: self.target,
            id,
            def,
            name: names.types[id].clone(),
            fields: names.fields.get(id).map_or(&[], Vec::as_slice),
            tags: names.tags.get(id).map_or(&[], Vec::as_slice),
            layout: names.layout,
            companion,
            ty: &|ty| self.ty(ty),
            value: &|v| names.value(v, false),
        }
        .render(unions);
        self.out.extend(output);
    }

    fn declaration(&mut self, depth: usize, row: crate::name_policy::DeclarationLine) {
        if !row.note.is_empty() {
            self.comment(depth, &row.note, true);
        }
        if !row.code.is_empty() {
            self.line(depth, &row.code);
        }
    }

    pub(super) fn items(&mut self, model: &ResolvedModel) {
        use crate::name_policy::{self as policy, FunctionPass::*};
        let target = self.target;
        for (id, effect) in model.effects.iter().enumerate() {
            self.line(0, "");
            self.declaration(
                0,
                policy::effect_line(
                    target,
                    effect.name.axiom.clone(),
                    imported(&effect.from),
                    self.names.effects[id].clone(),
                    self.helpers.effects.clone(),
                ),
            );
        }
        for (id, constant) in model.constants.iter().enumerate() {
            self.line(0, "");
            let Some(ty) = self.constant_type(constant) else {
                continue;
            };
            self.comment(
                0,
                &policy::source_note(target, one_line(&constant.written), String::new()),
                true,
            );
            let line = policy::constant_line(
                target,
                self.names.constants[id].clone(),
                ty,
                self.choices().value(&constant.value, true),
            );
            self.line(0, &line);
        }
        let functions = &model.functions;
        let defined = functions.iter().map(|f| f.body.is_some()).collect();
        let groups = policy::function_groups(
            target,
            defined,
            self.helpers.contract.clone(),
            self.helpers.host.clone(),
        );
        for group in groups {
            let depth = usize::from(group.indent);
            if !group.separate {
                self.line(0, "");
            }
            self.declaration(0, group.header);
            for position in group.positions {
                let id = position as usize;
                let function = &functions[id];
                if group.separate {
                    self.line(0, "");
                }
                let locals = self.locals(function);
                let signature = self.signature(model, id, &locals, group.phase == FunctionBodies);
                let row = policy::function_line(
                    target,
                    group.phase,
                    one_line(&function.written),
                    imported(&function.from),
                    signature,
                );
                self.declaration(depth, row);
                if let (FunctionBodies, Some(body)) = (group.phase, &function.body) {
                    self.step(body, Site::body(function, &locals));
                    self.line(0, "}");
                }
            }
            if depth != 0 {
                self.line(0, "}");
            }
        }
    }

    fn switch(&mut self, subject: &Expr, ty: TypeId, arms: &[Arm], site: Site<'_>) {
        use crate::name_policy::{
            self as policy, CaseInput, CaseKind::*, MatchAction::*, MatchNames, MatchSite,
        };
        let names = self.choices();
        let plan = policy::match_plan(
            self.target,
            self.expr(subject, site.locals),
            format!("{}{}", site.locals.implicit.matched, site.nesting),
            MatchSite {
                owner: names.types[ty].clone(),
                named: matches!(subject, Expr::Name { .. }),
                tagged: names.tagged(ty),
                tail: site.tail,
            },
        );
        let inputs = arms
            .iter()
            .map(|arm| {
                let index = arm.pattern.index();
                let (kind, tag) = if self.target == NameTarget::ScriptNames {
                    match super::typescript::member_literal(self.model, ty, index) {
                        Some(text) => (MemberCase, text),
                        None => (DirectCase, String::new()),
                    }
                } else {
                    let variant = names.site(ty, index);
                    (variant.kind, policy::match_tag(self.target, variant))
                };
                let local = match &arm.pattern {
                    Pattern::Type {
                        bind: Some(name), ..
                    } if arm.body.uses(name) => site.locals.name(name),
                    _ => String::new(),
                };
                CaseInput {
                    kind,
                    tag,
                    local,
                    resumes: arm.body.falls_through(),
                }
            })
            .collect();
        let labels = MatchNames {
            owner: self.model.types[ty].name.axiom.clone(),
            caller: site.function.name.axiom.clone(),
            exhaustive: self.helpers.unreachable.clone(),
        };
        for event in policy::match_events(self.target, plan, inputs, labels) {
            let indent = event.depth as usize;
            let depth = site.depth + indent;
            match event.action {
                VisitArm => self.step(&arms[event.index as usize].body, site.arm(indent)),
                ReportAmbiguity => {
                    let line = policy::missing_step(self.target, self.target.quoted(&event.text));
                    self.notes.push(super::Note {
                        start: site.function.at.start,
                        end: site.function.at.end,
                        message: event.text,
                    });
                    self.line(depth, &line);
                }
                WriteLine | CallExhaustive => {
                    self.uses_unreachable |= event.action == CallExhaustive;
                    self.line(depth, &event.text);
                }
            }
        }
    }

    fn not_generated(&mut self, depth: usize, text: &str, message: &str) {
        self.comment(depth, text, false);
        let quote = if self.target == NameTarget::RustNames {
            super::rust::in_format(message)
        } else {
            self.target.quoted(message)
        };
        self.line(depth, &crate::name_policy::missing_step(self.target, quote));
    }

    // Keep a storage path borrowed while selecting from it. A boxed
    // C++ field is a value and ends the direct path.
    fn place(&self, expr: &Expr, locals: &Locals) -> Option<String> {
        let names = self.choices();
        match expr {
            Expr::Name { name, .. } => Some(locals.name(name)),
            Expr::Field {
                value, ty, index, ..
            } => {
                let indirect = names.layout?.indirect(*ty, *index);
                if indirect && self.target == NameTarget::CppNames {
                    return None;
                }
                Some(names.access(self.place(value, locals)?, *ty, *index))
            }
            _ => None,
        }
    }

    fn receiver(&self, expr: &Expr, locals: &Locals) -> String {
        if self.target != NameTarget::RustNames {
            return self.expr(expr, locals);
        }
        if let Expr::Sequence {
            bytes, list, index, ..
        } = expr
        {
            return sequence_text(
                ListTarget::RustList,
                *bytes,
                self.receiver(list, locals),
                index.is_some(),
                index
                    .as_ref()
                    .map(|i| self.expr(i, locals))
                    .unwrap_or_default(),
            );
        }
        self.place(expr, locals)
            .unwrap_or_else(|| self.expr(expr, locals))
    }

    fn elements(&self, items: &[Expr], element: &TypeRef, locals: &Locals) -> String {
        items
            .iter()
            .map(|i| self.owned(i, element, locals))
            .collect::<Vec<_>>()
            .join(", ")
    }

    fn list_side(&self, side: &Expr, locals: &Locals) -> String {
        let (text, literal) = match (self.target, side) {
            (NameTarget::ScriptNames, Expr::List { items, element }) => {
                (self.elements(items, element, locals), true)
            }
            _ => (self.expr(side, locals), false),
        };
        crate::name_policy::spread_input(self.target, text, literal)
    }

    fn record(&self, ty: TypeId, fields: &[(usize, Expr)], locals: &Locals) -> String {
        let names = self.choices();
        let Shape::Record(declared) = &names.model.types[ty].shape else {
            unreachable!()
        };
        let reordered = fields.iter().enumerate().any(|(slot, (i, _))| slot != *i);
        let mut order = Operands::new(self.target, fields.iter().map(|(_, v)| v), !reordered);
        let mut given = vec![String::new(); fields.len()];
        for (position, (i, value)) in fields.iter().enumerate() {
            let indirect = names.layout.is_some_and(|l| l.indirect(ty, *i));
            let kind = if indirect && self.target == NameTarget::CppNames {
                self.ty(&declared[*i].ty)
            } else {
                String::new()
            };
            let text = order.take(value, self.owned(value, &declared[*i].ty, locals));
            let slot = if self.target == NameTarget::CppNames {
                *i
            } else {
                position
            };
            given[slot] = crate::name_policy::record_argument(
                self.target,
                names.key(ty, *i).0,
                kind,
                text,
                indirect,
            );
        }
        order.finish(crate::name_policy::record_expression(
            self.target,
            names.types[ty].clone(),
            given.join(", "),
        ))
    }

    pub(super) fn expr(&self, expr: &Expr, locals: &Locals) -> String {
        use crate::name_policy::{self as policy, NameTarget::*};
        let target = self.target;
        let names = self.choices();
        let emit = |e: &Expr| self.expr(e, locals);
        match expr {
            Expr::Name { name, copy } => {
                policy::read_result(target, locals.name(name), *copy, false)
            }
            Expr::Value(value) => names.value(value, false),
            Expr::Field {
                value,
                ty,
                index,
                copy,
            } => {
                let base = if target == ScriptNames {
                    emit(value)
                } else {
                    self.place(value, locals)
                        .unwrap_or_else(|| format!("({})", emit(value)))
                };
                policy::read_result(target, names.access(base, *ty, *index), *copy, false)
            }
            Expr::Record { ty, fields } => self.record(*ty, fields, locals),
            Expr::List { items, element } => {
                let kind = if target == CppNames {
                    self.ty(element)
                } else {
                    String::new()
                };
                policy::list_expression(target, kind, self.elements(items, element, locals))
            }
            Expr::Not(value) => format!("!({})", emit(value)),
            Expr::Negate(value) => format!("-({})", emit(value)),
            Expr::Cast { integer, value } => policy::numeric_cast(target, *integer, emit(value)),
            Expr::Builtin {
                builtin,
                args,
                whole,
            } => {
                let mut order = Operands::new(target, args, false);
                let result = numeric_text(
                    target.math_target(),
                    *builtin,
                    *whole,
                    args.iter()
                        .map(|a| {
                            let text = match builtin {
                                Builtin::Width | Builtin::Height => self.receiver(a, locals),
                                _ => emit(a),
                            };
                            order.take(a, text)
                        })
                        .collect(),
                );
                order.finish(result)
            }
            Expr::Grid {
                width,
                height,
                value,
                cell,
            } => {
                let mut order = Operands::new(
                    target,
                    [width.as_ref(), height.as_ref(), value.as_ref()],
                    false,
                );
                let make = policy::grid_expression(
                    target,
                    names.grid.into(),
                    self.ty(cell),
                    order.take(width, emit(width)),
                    order.take(height, emit(height)),
                    order.take(value, emit(value)),
                );
                order.finish(make)
            }
            Expr::Sequence {
                bytes,
                list,
                index,
                copy,
            } => {
                let read = sequence_text(
                    target.list_target(),
                    *bytes,
                    self.receiver(list, locals),
                    index.is_some(),
                    index.as_deref().map(emit).unwrap_or_default(),
                );
                policy::read_result(target, read, *copy, index.is_some() && !bytes)
            }
            Expr::At { grid, column, row } => {
                let mut order = Operands::new(target, [column.as_ref(), row.as_ref()], false);
                let base = if target == ScriptNames {
                    emit(grid)
                } else {
                    self.place(grid, locals).unwrap_or_else(|| {
                        order.take(grid, format!("({})", self.receiver(grid, locals)))
                    })
                };
                let x = order.take(column, emit(column));
                let y = order.take(row, emit(row));
                order.finish(policy::cell_expression(target, base, x, y))
            }
            Expr::Binary {
                op,
                left,
                right,
                ty,
            } => {
                if *op == Op::Plus {
                    match names.model.terminal(ty) {
                        TypeRef::List(_) => {
                            return policy::list_sum(
                                target,
                                self.list_side(left, locals),
                                self.list_side(right, locals),
                            )
                        }
                        TypeRef::Text if target == RustNames => {
                            return format!(
                                "::std::format!(\"{{}}{{}}\", {}, {})",
                                self.receiver(left, locals),
                                self.receiver(right, locals)
                            )
                        }
                        _ => {}
                    }
                }
                self.binary(names.model, *op, left, right, ty, locals)
            }
            Expr::Call { function, args } => self.call(
                &names.model.functions[*function],
                &names.functions[*function],
                args,
                locals,
            ),
            Expr::Wrap { value, .. } | Expr::Widen { value, .. } if target == ScriptNames => {
                emit(value)
            }
            Expr::Wrap { value, to, variant } => names.construct(*to, *variant, emit(value)),
            Expr::Widen {
                value,
                from,
                to,
                destinations,
            } => names.widen(*from, *to, destinations, emit(value)),
        }
    }

    fn owned(&self, value: &Expr, ty: &TypeRef, locals: &Locals) -> String {
        let text = self.expr(value, locals);
        if self.target == NameTarget::ScriptNames
            && matches!(
                value,
                Expr::Name { .. } | Expr::Field { .. } | Expr::Sequence { .. }
            )
            && matches!(self.model.terminal(ty), TypeRef::Grid(_))
        {
            format!("{}({text})", self.helpers.copy_grid)
        } else {
            text
        }
    }

    fn loop_name(&self, item: &str, body: &Step, locals: &Locals) -> String {
        let used = self.target != NameTarget::RustNames || body.uses(item);
        crate::name_policy::binding_word(self.target, locals.name(item), used)
    }

    pub(super) fn serial(&mut self, rounds: Rounds<'_>, site: Site<'_>) {
        let line = range_header(
            self.target.list_target(),
            self.loop_name(rounds.item, rounds.body, site.locals),
            self.expr(rounds.from, site.locals),
            self.expr(rounds.to, site.locals),
            rounds
                .step
                .map(|e| self.expr(e, site.locals))
                .unwrap_or_default(),
        );
        self.loop_body(&line, rounds.body, site);
    }

    fn loop_body(&mut self, header: &str, body: &Step, site: Site<'_>) {
        self.line(site.depth, header);
        self.step(body, site.nested(1));
        self.line(site.depth, "}");
    }

    fn locals(&self, function: &Function) -> Locals {
        Locals::new(
            function,
            self.target,
            &self.names.taken,
            self.space.as_deref(),
            &self.names.functions,
        )
    }

    fn signature(
        &self,
        model: &ResolvedModel,
        id: FunctionId,
        locals: &Locals,
        defining: bool,
    ) -> String {
        use crate::name_policy::{
            effect_bound, effect_separator, parameter_text, signature_text, Signature,
        };
        let target = self.target;
        let names = &self.names;
        let f = &model.functions[id];
        let body = f
            .body
            .as_ref()
            .filter(|_| defining && target != NameTarget::ScriptNames);
        let inputs: Vec<_> = f
            .params
            .iter()
            .map(|p| {
                let small = target != NameTarget::CppNames
                    || match model.terminal(&p.ty) {
                        TypeRef::Bool | TypeRef::Number | TypeRef::Integer | TypeRef::Natural => {
                            true
                        }
                        TypeRef::Named(i) => {
                            matches!(model.types[i].shape, Shape::Members(_) | Shape::Numbers(_))
                        }
                        _ => false,
                    };
                parameter_text(
                    target,
                    locals.name(&p.name),
                    self.ty(&p.ty),
                    small,
                    body.is_none_or(|b| b.uses(&p.name)),
                )
            })
            .collect();
        let effects: Vec<_> = f
            .effects
            .iter()
            .map(|i| effect_bound(target, names.effects[*i].clone()))
            .collect();
        signature_text(
            target,
            f.path(),
            Signature {
                name: names.functions[id].clone(),
                inputs: inputs.join(", "),
                output: if f.output == TypeRef::Unit {
                    String::new()
                } else {
                    self.ty(&f.output)
                },
                effects: effects.join(&effect_separator(target)),
                passes_effects: effects.is_empty() || body.is_none() || model.hands_on_effects(f),
                effect_name: locals.implicit.effects.clone(),
                host_name: locals.implicit.open.clone(),
                effect_type: self.helpers.effects.clone(),
                host_type: self.helpers.host.clone(),
                contract_type: self.helpers.contract.clone(),
            },
        )
    }

    fn call(&self, called: &Function, name: &str, args: &[Expr], locals: &Locals) -> String {
        let mut order = Operands::new(self.target, args, false);
        let given: Vec<_> = args
            .iter()
            .zip(&called.params)
            .map(|(arg, p)| order.take(arg, self.owned(arg, &p.ty, locals)))
            .collect();
        let effects = if called.effects.is_empty() {
            String::new()
        } else {
            locals.implicit.effects.clone()
        };
        order.finish(invoke_function(
            self.target,
            called.path(),
            name.to_owned(),
            given.join(", "),
            effects,
            locals.implicit.open.clone(),
        ))
    }

    fn binary(
        &self,
        model: &ResolvedModel,
        op: Op,
        left: &Expr,
        right: &Expr,
        ty: &TypeRef,
        locals: &Locals,
    ) -> String {
        let language = self.target.math_target();
        let mut order = Operands::new(self.target, [left, right], lazy_operator(op));
        let mut side = |e: &Expr, right: bool| {
            let text = self.expr(e, locals);
            let grouped = matches!(e, Expr::Binary { op: inner, .. } if group_side(language, *inner, op, right));
            order.take(e, if grouped { format!("({text})") } else { text })
        };
        let natural = op == Op::Remainder && model.terminal(ty) == TypeRef::Natural;
        let value = binary_text(language, op, natural, side(left, false), side(right, true));
        order.finish(value)
    }

    pub(super) fn step(&mut self, step: &Step, site: Site<'_>) {
        let Site {
            depth,
            locals,
            tail,
            ..
        } = site;
        let target = self.target;
        let line = match step {
            Step::Call(value) | Step::Return(value) => result_line(
                target,
                matches!(step, Step::Call(_)),
                tail,
                self.expr(value, locals),
            ),
            Step::Let {
                name,
                ty,
                mutable,
                value,
            } => binding_line(
                target,
                *mutable,
                locals.name(name),
                self.ty(ty),
                self.owned(value, ty, locals),
            ),
            Step::Assign {
                name,
                ty: ty @ TypeRef::List(_),
                value:
                    Expr::Binary {
                        op: Op::Plus,
                        left,
                        right,
                        ..
                    },
            } if target == NameTarget::RustNames
                && matches!(left.as_ref(), Expr::Name {name:n,..} if n == name) =>
            {
                let (suffix, single) = match right.as_ref() {
                    Expr::List { items, element } if items.len() == 1 => {
                        (self.owned(&items[0], element, locals), true)
                    }
                    _ => (self.owned(right, ty, locals), false),
                };
                crate::name_policy::append_line(locals.name(name), suffix, single)
            }
            Step::Assign { name, ty, value } => {
                assignment_line(locals.name(name), self.owned(value, ty, locals))
            }
            Step::Put {
                name,
                column,
                row,
                value,
            } => {
                let mut order = Operands::new(target, [column, row, value], false);
                let line = cell_line(
                    target,
                    locals.name(name),
                    order.take(column, self.expr(column, locals)),
                    order.take(row, self.expr(row, locals)),
                    order.take(value, self.expr(value, locals)),
                );
                ordered_scope(order.bindings, line, true)
            }
            Step::NotGenerated { text, message } => {
                return self.not_generated(depth, text, message)
            }
            Step::Switch { subject, ty, arms } => return self.switch(subject, *ty, arms, site),
            Step::Block(steps) => {
                for (i, step) in steps.iter().enumerate() {
                    self.step(
                        step,
                        Site {
                            tail: tail && i + 1 == steps.len(),
                            ..site
                        },
                    );
                }
                return;
            }
            Step::Range {
                item,
                from,
                to,
                step,
                body,
                parallel,
            } => {
                let rounds = Rounds {
                    item,
                    from,
                    to,
                    step: step.as_ref(),
                    body,
                };
                return match parallel {
                    Some(plan) if target == NameTarget::CppNames => self.each(rounds, plan, site),
                    _ => self.serial(rounds, site),
                };
            }
            Step::For { item, list, body } => {
                let header = list_loop_line(
                    target,
                    self.loop_name(item, body, locals),
                    self.expr(list, locals),
                );
                return self.loop_body(&header, body, site);
            }
            Step::While { condition, body } => {
                let header = while_header(target.list_target(), self.expr(condition, locals));
                return self.loop_body(&header, body, site);
            }
            Step::If(arms) => {
                for (i, (test, arm)) in arms.iter().enumerate() {
                    let condition = test.as_ref().map(|e| self.expr(e, locals));
                    self.line(
                        depth,
                        &branch_header(
                            target.list_target(),
                            i == 0,
                            condition.is_some(),
                            condition.unwrap_or_default(),
                        ),
                    );
                    self.step(arm, site.nested(1));
                }
                return self.line(depth, "}");
            }
        };
        self.line(depth, &line);
    }
}

impl NameTarget {
    fn math_target(self) -> MathTarget {
        match self {
            Self::RustNames => MathTarget::RustMath,
            Self::CppNames => MathTarget::CppMath,
            Self::ScriptNames => MathTarget::ScriptMath,
        }
    }

    pub(super) fn list_target(self) -> ListTarget {
        match self {
            Self::RustNames => ListTarget::RustList,
            Self::CppNames => ListTarget::CppList,
            Self::ScriptNames => ListTarget::ScriptList,
        }
    }
}
