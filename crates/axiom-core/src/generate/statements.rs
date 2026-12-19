//! One walk of a checked body. Axiom supplies statement syntax.
//! Target hooks retain ownership, pattern matching and parallel execution.
use super::{dependencies::Layout, model::*, names::Locals};
use crate::body_reader::ListTarget;
use crate::name_policy::{
    assignment_line, binding_line, capture_operand, cell_line, invoke_function, list_loop_line,
    ordered_scope, result_line, sequence_operands, NameTarget,
};

/// Read declaration names and storage decisions once per conversion.
/// Axiom chooses how to construct the result and transfer a payload.
pub(super) struct Choices<'a> {
    pub target: NameTarget,
    pub model: &'a Model,
    pub layout: Option<&'a Layout<'a>>,
    pub quote: fn(&str) -> String,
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
            ((self.quote)(name), true)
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
                let (name, whole) = match self.model.settled(ty) {
                    TypeRef::Named(id) => (
                        self.types[id].clone(),
                        matches!(&self.model.types[id].shape, Shape::Numbers(n) if n.whole()),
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
                text_literal(self.target, (self.quote)(text), size, borrowed, false)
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

/// Allocated identifiers, including the target's generic parameter names.
#[derive(Default)]
pub(super) struct FunctionNames {
    pub functions: Vec<String>,
    pub effects: Vec<String>,
    pub open: String,
    pub doer: String,
    pub holder: String,
}

impl Function {
    fn path(&self) -> crate::name_policy::CallPath {
        crate::name_policy::call_path(self.body.is_some(), self.needs_open)
    }
}

pub(super) trait Statements {
    const TARGET: NameTarget;
    fn line(&mut self, depth: usize, text: &str);
    fn ty(&self, ty: &TypeRef) -> String;
    fn local(&self, name: &str) -> String;
    fn choices(&self) -> Choices<'_>;
    fn switch(&mut self, subject: &Expr, ty: TypeId, arms: &[Arm], site: Site<'_>) {
        use crate::name_policy::{match_plan, MatchSite};
        let names = self.choices();
        let plan = match_plan(
            Self::TARGET,
            self.expr(subject, site.locals),
            format!("{}{}", site.locals.matched, site.nesting),
            MatchSite {
                owner: names.types[ty].clone(),
                named: matches!(subject, Expr::Name(_)),
                tagged: names.tagged(ty),
                tail: site.tail,
            },
        );
        let depth = site.depth + usize::from(plan.scope);
        if plan.scope {
            self.line(site.depth, "{");
        }
        if !plan.binding.is_empty() {
            self.line(depth, &plan.binding);
        }
        self.line(depth, &plan.heading);
        self.cases(&plan.subject, ty, arms, Site { depth, ..site });
        self.line(depth, "}");
        if plan.scope {
            self.line(site.depth, "}");
        }
        if !plan.failure.is_empty() {
            self.line(site.depth, &plan.failure);
        }
    }

    // TypeScript has no discriminant for an untagged payload.
    fn cases(&mut self, subject: &str, ty: TypeId, arms: &[Arm], site: Site<'_>) {
        use crate::name_policy::{match_tag, CaseKind};
        for arm in arms {
            let variant = self.choices().site(ty, arm.pattern.index());
            let indirect = variant.kind == CaseKind::BoxedCase;
            self.case_arm(
                arm,
                match_tag(Self::TARGET, variant),
                subject,
                indirect,
                site.arm(2),
            );
        }
    }
    fn not_generated(&mut self, depth: usize, text: &str, message: &str);

    // Keep a storage path borrowed while selecting from it. A boxed
    // C++ field is a value and ends the direct path.
    fn place(&self, expr: &Expr) -> Option<String> {
        let names = self.choices();
        match expr {
            Expr::Name(name) => Some(self.local(name)),
            Expr::Field { value, ty, index } => {
                let indirect = names.layout?.indirect(*ty, *index);
                if indirect && Self::TARGET == NameTarget::CppNames {
                    return None;
                }
                Some(names.access(self.place(value)?, *ty, *index))
            }
            _ => None,
        }
    }

    fn receiver(&self, expr: &Expr, locals: &Locals) -> String {
        if Self::TARGET != NameTarget::RustNames {
            return self.expr(expr, locals);
        }
        if let Expr::Sequence { bytes, list, index } = expr {
            return super::sequence(
                ListTarget::RustList,
                *bytes,
                self.receiver(list, locals),
                index.as_ref().map(|i| self.expr(i, locals)),
            );
        }
        self.place(expr).unwrap_or_else(|| self.expr(expr, locals))
    }

    fn elements(&self, items: &[Expr], element: &TypeRef, locals: &Locals) -> String {
        items
            .iter()
            .map(|i| self.owned(i, element, locals))
            .collect::<Vec<_>>()
            .join(", ")
    }

    fn list_side(&self, side: &Expr, locals: &Locals) -> String {
        let (text, literal) = match (Self::TARGET, side) {
            (NameTarget::ScriptNames, Expr::List { items, element }) => {
                (self.elements(items, element, locals), true)
            }
            _ => (self.expr(side, locals), false),
        };
        crate::name_policy::spread_input(Self::TARGET, text, literal)
    }

    fn record(&self, ty: TypeId, fields: &[(usize, Expr)], locals: &Locals) -> String {
        let names = self.choices();
        let Shape::Record(declared) = &names.model.types[ty].shape else {
            unreachable!()
        };
        let reordered = fields.iter().enumerate().any(|(slot, (i, _))| slot != *i);
        let mut order = Operands::new(Self::TARGET, fields.iter().map(|(_, v)| v), !reordered);
        let mut given = vec![String::new(); fields.len()];
        for (position, (i, value)) in fields.iter().enumerate() {
            let indirect = names.layout.is_some_and(|l| l.indirect(ty, *i));
            let kind = if indirect && Self::TARGET == NameTarget::CppNames {
                self.ty(&declared[*i].ty)
            } else {
                String::new()
            };
            let text = order.take(value, self.owned(value, &declared[*i].ty, locals));
            let slot = if Self::TARGET == NameTarget::CppNames {
                *i
            } else {
                position
            };
            given[slot] = crate::name_policy::record_argument(
                Self::TARGET,
                names.key(ty, *i).0,
                kind,
                text,
                indirect,
            );
        }
        order.finish(crate::name_policy::record_expression(
            Self::TARGET,
            names.types[ty].clone(),
            given.join(", "),
        ))
    }

    fn expr(&self, expr: &Expr, locals: &Locals) -> String {
        use crate::body_reader::MathTarget::*;
        use crate::name_policy::{self as policy, NameTarget::*};
        let target = Self::TARGET;
        let names = self.choices();
        let emit = |e: &Expr| self.expr(e, locals);
        match expr {
            Expr::Name(name) => policy::read_result(target, self.local(name), true),
            Expr::Value(value) => names.value(value, false),
            Expr::Field { value, ty, index } => {
                let base = if target == ScriptNames {
                    emit(value)
                } else {
                    self.place(value)
                        .unwrap_or_else(|| format!("({})", emit(value)))
                };
                policy::read_result(target, names.access(base, *ty, *index), true)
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
                let math = match target {
                    RustNames => RustMath,
                    CppNames => CppMath,
                    ScriptNames => ScriptMath,
                };
                let mut order = Operands::new(target, args, false);
                let result = super::numeric(
                    math,
                    *builtin,
                    *whole,
                    args.iter().map(|a| {
                        let text = match builtin {
                            Builtin::Width | Builtin::Height => self.receiver(a, locals),
                            _ => emit(a),
                        };
                        order.take(a, text)
                    }),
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
            Expr::Sequence { bytes, list, index } => {
                let read = super::sequence(
                    target.list_target(),
                    *bytes,
                    self.receiver(list, locals),
                    index.as_deref().map(emit),
                );
                policy::read_result(target, read, index.is_some() && !bytes)
            }
            Expr::At { grid, column, row } => {
                let mut order = Operands::new(target, [column.as_ref(), row.as_ref()], false);
                let base = if target == ScriptNames {
                    emit(grid)
                } else {
                    self.place(grid).unwrap_or_else(|| {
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
                    match names.model.settled(ty) {
                        TypeRef::List(_) => {
                            return policy::list_sum(
                                target,
                                self.list_side(left, locals),
                                self.list_side(right, locals),
                            )
                        }
                        TypeRef::Text if target == RustNames => {
                            return format!(
                                "format!(\"{{}}{{}}\", {}, {})",
                                emit(left),
                                emit(right)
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

    fn case_arm(&mut self, arm: &Arm, tag: String, subject: &str, indirect: bool, site: Site<'_>) {
        use crate::name_policy::{case_row, CaseKind::*};
        let (kind, local) = match &arm.pattern {
            Pattern::Member(_) => (MemberCase, String::new()),
            Pattern::Type { bind, .. } => (
                if indirect { BoxedCase } else { DirectCase },
                bind.as_ref()
                    .filter(|b| arm.body.uses(b))
                    .map(|b| self.local(b))
                    .unwrap_or_default(),
            ),
        };
        let row = case_row(
            Self::TARGET,
            tag,
            kind,
            local,
            subject.to_owned(),
            arm.body.falls_through(),
        );
        self.line(site.depth - 1, &row.heading);
        if !row.binding.is_empty() {
            self.line(site.depth, &row.binding);
        }
        self.step(&arm.body, site);
        if row.leave {
            self.line(site.depth, "break;");
        }
        self.line(site.depth - 1, "}");
    }

    fn owned(&self, value: &Expr, _: &TypeRef, locals: &Locals) -> String {
        self.expr(value, locals)
    }

    fn loop_name(&self, item: &str, _: &Step) -> String {
        self.local(item)
    }

    // Only the C++ emitter distributes independent rounds.
    fn each(&mut self, rounds: Rounds<'_>, _: &Parallel, site: Site<'_>) {
        self.serial(rounds, site);
    }

    fn serial(&mut self, rounds: Rounds<'_>, site: Site<'_>) {
        let line = range_header(
            Self::TARGET.list_target(),
            self.loop_name(rounds.item, rounds.body),
            rounds.from,
            rounds.to,
            rounds.step,
            |e| self.expr(e, site.locals),
        );
        self.loop_body(&line, rounds.body, site);
    }

    fn loop_body(&mut self, header: &str, body: &Step, site: Site<'_>) {
        self.line(site.depth, header);
        self.step(body, site.nested(1));
        self.line(site.depth, "}");
    }

    fn locals(&self, function: &Function) -> Locals {
        Locals::new(function, |name| self.local(name))
    }

    fn signature(
        &self,
        model: &Model,
        names: &FunctionNames,
        id: FunctionId,
        locals: &Locals,
        defining: bool,
    ) -> String {
        use crate::name_policy::{
            effect_bound, effect_separator, parameter_text, signature_text, Signature,
        };
        let target = Self::TARGET;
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
                    || match model.settled(&p.ty) {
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
                    self.local(&p.name),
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
                effect_name: locals.effects.clone(),
                host_name: locals.open.clone(),
                effect_type: names.doer.clone(),
                host_type: names.holder.clone(),
                contract_type: names.open.clone(),
            },
        )
    }

    fn call(&self, called: &Function, name: &str, args: &[Expr], locals: &Locals) -> String {
        let mut order = Operands::new(Self::TARGET, args, false);
        let given: Vec<_> = args
            .iter()
            .zip(&called.params)
            .map(|(arg, p)| order.take(arg, self.owned(arg, &p.ty, locals)))
            .collect();
        let effects = if called.effects.is_empty() {
            String::new()
        } else {
            locals.effects.clone()
        };
        order.finish(invoke_function(
            Self::TARGET,
            called.path(),
            name.to_owned(),
            given.join(", "),
            effects,
            locals.open.clone(),
        ))
    }

    fn binary(
        &self,
        model: &Model,
        op: Op,
        left: &Expr,
        right: &Expr,
        ty: &TypeRef,
        locals: &Locals,
    ) -> String {
        use crate::body_reader::{infix_text, remainder_prefix, RemainderTarget::*};
        use NameTarget::*;
        let target = Self::TARGET;
        let lazy = matches!(op, Op::AndAlso | Op::OrElse);
        let mut order = Operands::new(target, [left, right], lazy);
        let mut side = |e: &Expr, right: bool| {
            let text = self.expr(e, locals);
            let and_in_or = target == CppNames
                && op == Op::OrElse
                && matches!(
                    e,
                    Expr::Binary {
                        op: Op::AndAlso,
                        ..
                    }
                );
            let grouped = e.bracketed(op, right) || and_in_or;
            order.take(e, if grouped { format!("({text})") } else { text })
        };
        let (l, r) = (side(left, false), side(right, true));
        let value = if op == Op::Remainder {
            let dialect = match target {
                CppNames => CppWord,
                ScriptNames => ScriptWord,
                RustNames if model.settled(ty) == TypeRef::Natural => RustCount,
                RustNames => RustWord,
            };
            let end = if target == CppNames { "})" } else { ")" };
            format!("{}{l}, {r}{end}", remainder_prefix(dialect))
        } else {
            let sign = infix_text(op, target == ScriptNames);
            format!("{l} {sign} {r}")
        };
        order.finish(value)
    }

    fn step(&mut self, step: &Step, site: Site<'_>) {
        let Site {
            depth,
            locals,
            tail,
            ..
        } = site;
        let target = Self::TARGET;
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
                self.local(name),
                self.ty(ty),
                self.owned(value, ty, locals),
            ),
            Step::Assign { name, ty, value } => {
                assignment_line(self.local(name), self.owned(value, ty, locals))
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
                    self.local(name),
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
                    Some(plan) => self.each(rounds, plan, site),
                    None => self.serial(rounds, site),
                };
            }
            Step::For { item, list, body } => {
                let header =
                    list_loop_line(target, self.loop_name(item, body), self.expr(list, locals));
                return self.loop_body(&header, body, site);
            }
            Step::While { condition, body } => {
                let header = while_header(target.list_target(), self.expr(condition, locals));
                return self.loop_body(&header, body, site);
            }
            Step::If(arms) => {
                for (i, (test, arm)) in arms.iter().enumerate() {
                    let condition = test.as_ref().map(|e| self.expr(e, locals));
                    self.line(depth, &branch_header(target.list_target(), i, condition));
                    self.step(arm, site.nested(1));
                }
                return self.line(depth, "}");
            }
        };
        self.line(depth, &line);
    }
}

impl NameTarget {
    fn list_target(self) -> ListTarget {
        match self {
            Self::RustNames => ListTarget::RustList,
            Self::CppNames => ListTarget::CppList,
            Self::ScriptNames => ListTarget::ScriptList,
        }
    }
}
