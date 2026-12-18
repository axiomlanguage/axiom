//! What a file says, without the words of any target language: its types,
//! its values, its effects and its functions with their bodies as a tree.
//!
//! `lower.rs` reads this model from an analysis; an emitter prints it. An
//! emitter never looks at Axiom text, so a further language is one file that
//! prints these few shapes.
use crate::body_reader::ListTarget;
use crate::dependency_plan::{
    after_child, body_route, can_continue, inspect_child, BodyRoute, BodyShape::*,
};
use crate::model::Span;
use crate::name_policy::{type_notation, TypeLanguage::*, TypeNotation};
use std::sync::LazyLock;

// The shared tree is generated from src/records.axiom.
axiom_records!(generator);

impl Name {
    pub fn declared(scope: &[String], name: &str) -> Self {
        let mut path = scope.to_vec();
        path.push(name.to_string());
        Name {
            words: vec![name.to_string()],
            scope: scope.to_vec(),
            axiom: path.join("."),
            own: true,
        }
    }
    /// The name of something written inside this one: `[save]` and `Output`
    /// give `[save, Output]`.
    pub fn with(&self, word: &str) -> Self {
        let mut words = self.words.clone();
        words.push(word.to_string());
        Name {
            words,
            scope: self.scope.clone(),
            axiom: format!("{} ({word})", self.axiom),
            own: false,
        }
    }
}

pub use crate::name_policy::{Member, MemberKind};

// The Axiom grid reader works on signed digits without narrowing them.
impl crate::number_grid::NumberGrid {
    pub fn holds(&self, m: i128, e: i32) -> bool {
        crate::number_grid::grid_literal(self.clone(), m.to_string(), e.into())
    }
}

pub fn decimal(m: i128, e: i32) -> Option<String> {
    let text = crate::number_grid::literal_decimal(m.to_string(), e.into());
    (!text.is_empty()).then_some(text)
}

// One immutable vocabulary per language, shared across documents.
static AXIOM_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(AxiomTypes));
pub(super) static RUST_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(RustTypes));
pub(super) static CPP_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(CppTypes));
pub(super) static SCRIPT_TYPES: LazyLock<TypeNotation> =
    LazyLock::new(|| type_notation(ScriptTypes));

// Borrow notation fields only for printing. Layout and reachability
// consume the same events without allocating any target strings.
pub(super) enum TypeEvent {
    Reference(TypeId),
    Word(fn(&TypeNotation) -> &str),
    GridName,
    Separator,
}

impl TypeNotation {
    pub(super) fn render<'a>(
        &self,
        ty: &TypeRef,
        grid: &str,
        named: &dyn Fn(TypeId) -> &'a str,
    ) -> String {
        let mut out = String::new();
        ty.scan(true, &mut |event| {
            out.push_str(match event {
                TypeEvent::Reference(id) => named(id),
                TypeEvent::Word(field) => field(self),
                TypeEvent::GridName => grid,
                TypeEvent::Separator => ", ",
            });
            false
        });
        out
    }
}

impl Pattern {
    pub fn index(&self) -> usize {
        match self {
            Pattern::Member(index) => *index,
            Pattern::Type { variant, .. } => *variant,
        }
    }
}

pub use crate::body_reader::{Builtin, Infix as Op};

impl Expr {
    pub(super) fn computed(&self) -> bool {
        !matches!(self, Self::Name { .. } | Self::Value(_))
    }

    pub(super) fn has_call(&self) -> bool {
        let mut found = false;
        self.visit(&mut |e| found |= matches!(e, Expr::Call { .. }));
        found
    }

    fn visit(&self, see: &mut dyn FnMut(&Expr)) {
        see(self);
        self.visit_children(see);
    }
}

// A borrowed view of the typed tree. A query with no callbacks asks
// only about fallthrough. Other queries must see the full source.
#[derive(Default)]
pub(super) struct BodyScan<'a> {
    pub statement: Option<&'a mut dyn FnMut(&Step)>,
    pub expression: Option<&'a mut dyn FnMut(&Expr)>,
    pub binding: Option<&'a mut Vec<String>>,
    pub outer: Option<&'a str>,
}

impl BodyScan<'_> {
    fn value(&mut self, expr: &Expr) {
        if let Some(see) = &mut self.expression {
            expr.visit(*see);
        }
    }

    fn bind(&mut self, name: &str) {
        if let Some(see) = &mut self.binding {
            see.push(name.to_owned());
        }
    }

    fn child(&mut self, route: &mut BodyRoute, body: &Step, name: Option<&str>) {
        if let Some(n) = name {
            self.bind(n);
        }
        let structural =
            self.statement.is_some() || self.expression.is_some() || self.binding.is_some();
        let hidden = name.is_some() && name == self.outer;
        if inspect_child(*route, structural, hidden) {
            *route = after_child(*route, body.walk(self));
        }
    }

    fn receiver(&mut self, name: &str) {
        if let Some(see) = &mut self.expression {
            see(&Expr::Name {
                name: name.to_owned(),
                copy: false,
            });
        }
    }

    fn block(&mut self, steps: &[Step]) -> BodyRoute {
        let mut route = body_route(StepBlock, false);
        for step in steps {
            self.child(&mut route, step, None);
            if matches!(step, Step::Let { name, .. } if Some(name.as_str()) == self.outer) {
                break;
            }
        }
        route
    }

    fn branches(&mut self, arms: &[Arm]) -> BodyRoute {
        let mut route = body_route(Alternatives, true);
        for arm in arms {
            let name = match &arm.pattern {
                Pattern::Type { bind, .. } => bind.as_deref(),
                _ => None,
            };
            self.child(&mut route, &arm.body, name);
        }
        route
    }

    fn conditions(&mut self, arms: &[(Option<Expr>, Step)]) -> BodyRoute {
        let mut route = body_route(Alternatives, matches!(arms.last(), Some((None, _))));
        for (test, arm) in arms {
            if let Some(e) = test {
                self.value(e);
            }
            self.child(&mut route, arm, None);
        }
        route
    }

    fn loop_body(&mut self, body: &Step, item: Option<&str>) -> BodyRoute {
        let mut route = body_route(LoopBody, false);
        self.child(&mut route, body, item);
        route
    }
}

impl Step {
    pub(super) fn walk(&self, scan: &mut BodyScan<'_>) -> bool {
        if let Some(see) = &mut scan.statement {
            see(self);
        }
        can_continue(self.scan_children(scan))
    }

    pub fn falls_through(&self) -> bool {
        self.walk(&mut BodyScan::default())
    }

    pub(super) fn references(&self, binding: Option<&mut Vec<String>>) -> (Vec<FunctionId>, bool) {
        let mut calls = vec![];
        let mut parallel = false;
        self.walk(&mut BodyScan {
            statement: Some(&mut |s| {
                if let Step::Range { parallel: mode, .. } = s {
                    parallel |= mode.is_some();
                }
            }),
            expression: Some(&mut |e| {
                if let Expr::Call { function, .. } = e {
                    calls.push(*function);
                }
            }),
            binding,
            outer: None,
        });
        (calls, parallel)
    }

    pub fn calls(&self) -> Vec<FunctionId> {
        self.references(None).0
    }

    pub fn each_step(&self, see: &mut dyn FnMut(&Step)) {
        self.walk(&mut BodyScan {
            statement: Some(see),
            ..BodyScan::default()
        });
    }

    pub fn uses(&self, name: &str) -> bool {
        let mut used = false;
        self.walk(&mut BodyScan {
            outer: Some(name),
            expression: Some(&mut |e| used |= matches!(e, Expr::Name {name:n,..} if n == name)),
            ..BodyScan::default()
        });
        used
    }

    pub fn binds(&self) -> Vec<String> {
        let mut out = vec![];
        self.walk(&mut BodyScan {
            binding: Some(&mut out),
            ..BodyScan::default()
        });
        out
    }
}

impl Model {
    pub(super) fn by_copy(&self, ty: &TypeRef) -> bool {
        match self.settled(ty) {
            TypeRef::Named(id) => {
                matches!(self.types[id].shape, Shape::Members(_) | Shape::Numbers(_))
            }
            TypeRef::Text | TypeRef::List(_) | TypeRef::Grid(_) => false,
            _ => true,
        }
    }

    /// Listed members and typed options share one declaration order.
    pub fn alternatives(&self, ty: &TypeRef) -> Option<(TypeId, Vec<Variant>)> {
        let TypeRef::Named(id) = *ty else { return None };
        let variants = match &self.types[id].shape {
            Shape::Members(members) => members.iter().cloned().map(Variant::Member).collect(),
            Shape::Union(variants) => variants.clone(),
            _ => return None,
        };
        Some((id, variants))
    }

    /// The type behind a name that is only another name for it.
    pub fn settled(&self, ty: &TypeRef) -> TypeRef {
        // Before finish, a cycle may still be present. After visiting
        // every declaration, another named alias means a repeated name.
        let mut current = ty;
        for _ in 0..self.types.len() {
            let TypeRef::Named(id) = current else { break };
            let Shape::Alias(next) = &self.types[*id].shape else {
                break;
            };
            current = next;
        }
        current.clone()
    }
    /// How a note names a type.
    pub fn label(&self, ty: &TypeRef) -> String {
        AXIOM_TYPES.render(ty, "Grid", &|id| &self.types[id].name.axiom)
    }
    // Each target schedules support code from these same facts. Type
    // annotations can require the grid runtime even in an open contract.
    pub(super) fn file_needs(&self) -> crate::name_policy::FileNeeds {
        let holds = |ty: &TypeRef| ty.scan(true, &mut |e| matches!(e, TypeEvent::GridName));
        let shapes = self
            .types
            .iter()
            .any(|t| t.shape.any_type(&mut |ty, _| holds(ty)));
        let mut needs = crate::name_policy::FileNeeds {
            selection: false,
            ranges: false,
            grids: shapes || self.constants.iter().any(|c| holds(&c.ty)),
            parallel: false,
        };
        for f in &self.functions {
            needs.grids |= holds(&f.output) || f.params.iter().any(|p| holds(&p.ty));
            let Some(body) = &f.body else { continue };
            let mut constructs_grid = false;
            body.walk(&mut BodyScan {
                statement: Some(&mut |s| match s {
                    Step::Let { ty, .. } | Step::Assign { ty, .. } => needs.grids |= holds(ty),
                    Step::Put { .. } => needs.grids = true,
                    Step::Range {
                        parallel: Some(_), ..
                    } => needs.parallel = true,
                    Step::Range { .. } => needs.ranges = true,
                    _ => {}
                }),
                expression: Some(&mut |e| match e {
                    Expr::Sequence { index: Some(_), .. } => needs.selection = true,
                    Expr::Grid { .. } => constructs_grid = true,
                    _ => {}
                }),
                ..BodyScan::default()
            });
            needs.grids |= constructs_grid;
        }
        needs
    }

    pub fn selects_list(&self) -> bool {
        self.file_needs().selection
    }

    pub fn uses_each(&self) -> bool {
        self.file_needs().parallel
    }

    pub fn uses_range(&self, target: ListTarget) -> bool {
        let needs = self.file_needs();
        needs.ranges || (needs.parallel && target != ListTarget::CppList)
    }

    pub fn uses_grids(&self) -> bool {
        self.file_needs().grids
    }

    /// Whether a function calls one that has effects, and so hands on what
    /// it was given to do them with.
    pub fn hands_on_effects(&self, function: &Function) -> bool {
        function.body.as_ref().is_some_and(|body| {
            body.calls()
                .iter()
                .any(|c| !self.functions[*c].effects.is_empty())
        })
    }
}

// Keep the public names used before the Axiom projection. The source
// names must also round-trip through the English operator notation.
#[allow(non_upper_case_globals)]
impl Op {
    pub const And: Self = Self::AndAlso;
    pub const Or: Self = Self::OrElse;
    pub const Plus: Self = Self::Addition;
    pub const Minus: Self = Self::Subtraction;
    pub const Times: Self = Self::Multiplication;

    pub fn binding(self) -> u8 {
        crate::body_reader::precedence(crate::body_reader::infix_code(self)) as u8
    }
}

impl Expr {
    /// Whether the value has to stand in parentheses as a side of `op`: a
    /// looser operator does, and on the right one as tight, since `a - b - c`
    /// is `(a - b) - c`.
    pub fn bracketed(&self, op: Op, right: bool) -> bool {
        match self {
            Expr::Binary { op: inner, .. } => crate::body_reader::group_operand(*inner, op, right),
            _ => false,
        }
    }
}
