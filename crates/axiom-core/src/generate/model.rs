//! What a file says, without the words of any target language: its types,
//! its values, its effects and its functions with their bodies as a tree.
//!
//! `lower.rs` reads this model from an analysis; an emitter prints it. An
//! emitter never looks at Axiom text, so a further language is one file that
//! prints these few shapes.
use crate::body_reader::{control_syntax, range_syntax, ControlHead, ListTarget};
use crate::model::Span;
use crate::name_policy::{type_notation, TypeLanguage::*, TypeNotation};
use std::sync::LazyLock;

pub type TypeId = usize;
pub type FunctionId = usize;
pub type EffectId = usize;

#[derive(Clone, Debug, Default)]
pub struct Model {
    /// The name of the file the model was read from.
    pub file: String,
    /// The SHA-256 of its text, in hex.
    pub hash: String,
    pub types: Vec<TypeDef>,
    pub effects: Vec<Effect>,
    pub constants: Vec<Constant>,
    pub functions: Vec<Function>,
    pub runs_each: Vec<bool>,
}

/// What something is called in Axiom. An emitter turns it into a name of its
/// language (names.rs).
#[derive(Clone, Debug, PartialEq)]
pub struct Name {
    /// The words the name is made of: `[Tone]`, or `[save, Output]` for a
    /// set that is written inside a contract and has no name of its own.
    pub words: Vec<String>,
    /// The blocks around it. They are put in front only when the short name
    /// is taken.
    pub scope: Vec<String>,
    /// How a note names it: `Desk.Hub.route`, or the text it was read from.
    pub axiom: String,
    /// The author wrote this name for this thing, so it is kept as written
    /// where the target takes it. A name that was put together is not.
    pub own: bool,
}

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

#[derive(Clone, Debug)]
pub struct TypeDef {
    pub name: Name,
    /// The Axiom text it was read from, on one line.
    pub written: String,
    pub at: Span,
    /// The file it was imported from, when it is not declared in this one.
    pub from: Option<String>,
    pub shape: Shape,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Shape {
    /// A set whose members are listed.
    Members(Vec<Member>),
    /// A set of numbers: a range, a step, or both.
    Numbers(Numbers),
    Record(Vec<Field>),
    /// One of several: members, types, or both.
    Union(Vec<Variant>),
    /// Another name for a type.
    Alias(TypeRef),
    /// Declared, and nothing says what is behind it.
    Open,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum MemberKind {
    /// A name, or a text: `plain`, `"two words"`.
    Name,
    Number,
    Bool,
    Null,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Member {
    /// What the checker compares the member by.
    pub key: String,
    pub kind: MemberKind,
    /// The name, the number in plain decimal digits, `true`, `false` or `null`.
    pub text: String,
}

/// A set of numbers, said exactly: every number is counted in units of ten
/// to the power `-places`, so `-180..180 by 0.5` has one place, the ends
/// -1800 and 1800 and the step 5.
#[derive(Clone, Debug, PartialEq)]
pub struct Numbers {
    pub places: u32,
    pub low: Option<i128>,
    pub high: Option<i128>,
    /// Only every `step`th number belongs to the set, counted from `from`.
    pub step: Option<i128>,
    pub from: i128,
}

impl Numbers {
    /// Only whole numbers belong to the set.
    pub fn whole(&self) -> bool {
        self.places == 0 && self.step.is_some()
    }
    /// Only compiler-authored tests contain substitutions. User names and
    /// escaped diagnostic text enter the declaration after this step.
    fn bounds(&self, mut text: String, script: bool) -> String {
        let bound = |n| {
            let value = self.decimal(n);
            if script || self.whole() {
                value
            } else {
                super::names::float(&value)
            }
        };
        if let Some(low) = self.low {
            text = text.replace("@l", &bound(low));
        }
        if let Some(high) = self.high {
            text = text.replace("@h", &bound(high));
        }
        text
    }

    fn fill_step(&self, mut text: String) -> String {
        if let Some(step) = self.period() {
            text = text
                .replace("@u", &10i128.pow(self.places).to_string())
                .replace("@p", &step.to_string())
                .replace("@r", &self.from.rem_euclid(step).to_string());
        }
        text
    }

    fn period(&self) -> Option<i128> {
        self.step.filter(|&s| !self.whole() || s != 1)
    }

    pub fn predicate(&self, dialect: crate::number_grid::GridDialect) -> Option<String> {
        self.period()?;
        Some(self.fill_step(crate::number_grid::grid_predicate(dialect, self.whole())))
    }

    pub(super) fn declaration(
        &self,
        dialect: crate::number_grid::GridDialect,
        name: String,
        detail: String,
    ) -> Vec<String> {
        use crate::number_grid::{
            cpp_grid, grid_outside, rust_grid, script_grid, script_guard, GridDialect::*,
        };
        let whole = self.whole();
        let (low, high) = (self.low.is_some(), self.high.is_some());
        if dialect == ScriptPredicate {
            let test = script_guard(whole, self.period().is_some(), low, high).concat();
            return script_grid(name, detail, self.fill_step(self.bounds(test, true)));
        }
        let outside = self.bounds(grid_outside(dialect, whole, low, high).concat(), false);
        let step = self.predicate(dialect).unwrap_or_default();
        let render = if dialect == RustPredicate {
            rust_grid
        } else {
            cpp_grid
        };
        render(name, whole, outside, step, detail)
    }

    /// Whether the number `m` times ten to the power `e` belongs to the set:
    /// the ends are among it, and a step is counted from `from`, as the
    /// checker does it (analysis.rs, `Numbers::holds`).
    pub fn holds(&self, m: i128, e: i32) -> bool {
        self.decides(m, e).unwrap_or(false)
    }
    fn decides(&self, m: i128, e: i32) -> Option<bool> {
        let places = i32::try_from(self.places).ok()?;
        // Both sides are counted in units of ten to the power `-scale`.
        let scale = places.max(e.checked_neg()?);
        let x = m.checked_mul(power(u32::try_from(e.checked_add(scale)?).ok()?)?)?;
        let unit = power(u32::try_from(scale - places).ok()?)?;
        if let Some(low) = self.low {
            if x < low.checked_mul(unit)? {
                return Some(false);
            }
        }
        if let Some(high) = self.high {
            if x > high.checked_mul(unit)? {
                return Some(false);
            }
        }
        if let Some(step) = self.step {
            if step <= 0 || x % unit != 0 {
                return Some(false);
            }
            return Some((x / unit).checked_sub(self.from)?.rem_euclid(step) == 0);
        }
        Some(true)
    }
    /// A count of units in plain decimal digits: 1800 with one place is `180`.
    pub fn decimal(&self, units: i128) -> String {
        decimal(units, -(self.places as i32)).unwrap_or_else(|| units.to_string())
    }
}

fn power(by: u32) -> Option<i128> {
    if by > 30 {
        return None;
    }
    10i128.checked_pow(by)
}

/// `m` times ten to the power `e` in plain decimal digits, without an
/// exponent and without zeros that say nothing: `-225e-1` is `-22.5`.
pub fn decimal(m: i128, e: i32) -> Option<String> {
    if e >= 0 {
        return Some(m.checked_mul(power(u32::try_from(e).ok()?)?)?.to_string());
    }
    let places = usize::try_from(e.checked_neg()?).ok()?;
    if places > 30 {
        return None;
    }
    let digits = m.unsigned_abs().to_string();
    let digits = format!("{digits:0>width$}", width = places + 1);
    let (whole, part) = digits.split_at(digits.len() - places);
    let part = part.trim_end_matches('0');
    let sign = if m < 0 { "-" } else { "" };
    Some(if part.is_empty() {
        format!("{sign}{whole}")
    } else {
        format!("{sign}{whole}.{part}")
    })
}

#[derive(Clone, Debug, PartialEq)]
pub struct Field {
    pub name: String,
    pub ty: TypeRef,
    /// The value the type gives the field, where one is written.
    pub default: Option<Value>,
    pub at: Span,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Variant {
    Member(Member),
    Type(TypeRef),
}

/// A type where it is used.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum TypeRef {
    Named(TypeId),
    Text,
    Bool,
    Number,
    Integer,
    Natural,
    Unit,
    List(Box<TypeRef>),
    Tuple(Vec<TypeRef>),
    /// `Grid(T)`: a table of values in columns and rows, read and written at
    /// a column and a row, both counted from 0 (docs/sketch/57-numerics.axiom).
    Grid(Box<TypeRef>),
}

// One immutable vocabulary per language, shared across documents.
static AXIOM_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(AxiomTypes));
pub(super) static RUST_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(RustTypes));
pub(super) static CPP_TYPES: LazyLock<TypeNotation> = LazyLock::new(|| type_notation(CppTypes));
pub(super) static SCRIPT_TYPES: LazyLock<TypeNotation> =
    LazyLock::new(|| type_notation(ScriptTypes));

impl TypeNotation {
    pub(super) fn render<'a>(
        &self,
        ty: &TypeRef,
        grid: &str,
        named: &dyn Fn(TypeId) -> &'a str,
    ) -> String {
        let mut out = String::new();
        self.write(ty, grid, named, &mut out);
        out
    }

    fn write<'a>(
        &self,
        ty: &TypeRef,
        grid: &str,
        named: &dyn Fn(TypeId) -> &'a str,
        out: &mut String,
    ) {
        let suffix: &str = match ty {
            TypeRef::Named(id) => named(*id),
            TypeRef::Text => &self.text_name,
            TypeRef::Bool => &self.bool_name,
            TypeRef::Number => &self.number_name,
            TypeRef::Integer => &self.integer_name,
            TypeRef::Natural => &self.natural_name,
            TypeRef::Unit => &self.unit_name,
            TypeRef::List(item) => {
                out.push_str(&self.list_start);
                self.write(item, grid, named, out);
                &self.list_end
            }
            TypeRef::Grid(item) => {
                out.push_str(grid);
                out.push_str(&self.grid_start);
                self.write(item, grid, named, out);
                &self.grid_end
            }
            TypeRef::Tuple(items) => {
                out.push_str(&self.tuple_start);
                for (i, item) in items.iter().enumerate() {
                    if i > 0 {
                        out.push_str(", ");
                    }
                    self.write(item, grid, named, out);
                }
                if items.len() == 1 {
                    &self.single_end
                } else {
                    &self.tuple_end
                }
            }
        };
        out.push_str(suffix);
    }
}

/// A value that is written in the file, held against its type.
#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    /// A member of a set that is listed.
    Member {
        ty: TypeId,
        index: usize,
    },
    /// One option of a union: a member of it, or a value of one of its types.
    Variant {
        ty: TypeId,
        index: usize,
        inner: Option<Box<Value>>,
    },
    /// A number in plain decimal digits, of a set of numbers or a builtin one.
    Number {
        ty: TypeRef,
        text: String,
    },
    Text(String),
    Bool(bool),
    List(Vec<Value>),
}

#[derive(Clone, Debug)]
pub struct Constant {
    pub name: Name,
    pub written: String,
    pub at: Span,
    pub ty: TypeRef,
    pub value: Value,
}

/// An effect: what a function that names it after `!` is given to do it with.
#[derive(Clone, Debug)]
pub struct Effect {
    pub name: Name,
    pub at: Span,
    pub from: Option<String>,
}

#[derive(Clone, Debug)]
pub struct Param {
    pub name: String,
    pub ty: TypeRef,
}

#[derive(Clone, Debug)]
pub struct Function {
    pub name: Name,
    /// Its contract as it is written, on one line.
    pub written: String,
    pub at: Span,
    pub from: Option<String>,
    pub params: Vec<Param>,
    pub output: TypeRef,
    pub effects: Vec<EffectId>,
    /// `None`: a contract without a body, which is open.
    pub body: Option<Step>,
    /// It calls a function without a body, itself or through another one,
    /// so it has to be given the open contracts.
    pub needs_open: bool,
}

/// One step of a body.
#[derive(Clone, Debug)]
pub enum Step {
    /// One arm for every member or option of the type, in its order.
    Switch {
        subject: Expr,
        ty: TypeId,
        arms: Vec<Arm>,
    },
    Return(Expr),
    /// Run a call once for its effects and discard its result.
    Call(Expr),
    /// Steps one after the other.
    Block(Vec<Step>),
    /// `let name = value` (`mutable` false) or `var name: Type = value`.
    Let {
        name: String,
        ty: TypeRef,
        mutable: bool,
        value: Expr,
    },
    /// `name = value`, to a name a `var` bound; `ty` is the type of the name.
    Assign {
        name: String,
        ty: TypeRef,
        value: Expr,
    },
    /// `name[column, row] = value`, into a grid a `var` bound.
    Put {
        name: String,
        column: Expr,
        row: Expr,
        value: Expr,
    },
    /// `for item in from..to by step { … }`: whole numbers from `from` up to
    /// and with `to`, `step` apart (1 when no step is written). Written with
    /// `each` instead of `for`, the rounds do not depend on one another and
    /// may run at once (`parallel`): every name a round gives a value is its
    /// own, a grid outside is written only in a cell one of whose indices is
    /// `item`, and a name outside only as `x = max(x, …)` or `min`, the
    /// reductions listed here.
    Range {
        item: String,
        from: Expr,
        to: Expr,
        step: Option<Expr>,
        body: Box<Step>,
        parallel: Option<Parallel>,
    },
    /// `while condition { … }`.
    While {
        condition: Expr,
        body: Box<Step>,
    },
    /// `for item in list { … }`.
    For {
        item: String,
        list: Expr,
        body: Box<Step>,
    },
    /// A flat chain. Only a final `else` has no condition.
    If(Vec<(Option<Expr>, Step)>),
    /// A step that is not generated: the Axiom text it stands for (empty
    /// when there is none) and what the generated code says when it is run.
    NotGenerated {
        text: String,
        message: String,
    },
}

/// Outputs in source order, with ownership determined by Axiom.
pub type Parallel = Vec<crate::round_access::RoundOutput>;

#[derive(Clone, Debug)]
pub struct Arm {
    pub pattern: Pattern,
    pub body: Step,
}

#[derive(Clone, Debug)]
pub enum Pattern {
    /// The member at this place of a listed set, or of the options of a union.
    Member(usize),
    /// The option of a union that is a type, and the name its value gets.
    Type {
        variant: usize,
        bind: Option<String>,
    },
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

#[derive(Clone, Debug)]
pub enum Expr {
    /// A name the body binds: a parameter, or the value of a case.
    Name(String),
    Value(Value),
    Call {
        function: FunctionId,
        args: Vec<Expr>,
    },
    /// A value given as one option of a union.
    Wrap {
        value: Box<Expr>,
        to: TypeId,
        variant: usize,
    },
    /// A field of a record: `entry.path`.
    Field {
        value: Box<Expr>,
        ty: TypeId,
        index: usize,
    },
    /// Each field once, in evaluation order, paired with its declaration index.
    Record {
        ty: TypeId,
        fields: Vec<(usize, Expr)>,
    },
    /// A list written with its items.
    List {
        items: Vec<Expr>,
        element: TypeRef,
    },
    /// Two values and what is done with them. `ty` is the type of the left
    /// one: `+` joins two lists or two texts and adds two numbers.
    Binary {
        op: Op,
        left: Box<Expr>,
        right: Box<Expr>,
        ty: TypeRef,
    },
    Not(Box<Expr>),
    /// `-x`.
    Negate(Box<Expr>),
    /// A function the language has, with its arguments; `whole`: it works
    /// on whole numbers (`abs`, `min`, `max`).
    Builtin {
        builtin: Builtin,
        args: Vec<Expr>,
        whole: bool,
    },
    /// A checked Natural to Integer conversion or promotion to Number.
    Cast {
        integer: bool,
        value: Box<Expr>,
    },
    /// `grid(width, height, value)`: a grid with every cell `value`.
    Grid {
        width: Box<Expr>,
        height: Box<Expr>,
        value: Box<Expr>,
        cell: TypeRef,
    },
    /// Length or selection, measured in items for lists and UTF-8 bytes for text.
    Sequence {
        bytes: bool,
        list: Box<Expr>,
        index: Option<Box<Expr>>,
    },
    /// `grid[column, row]`: the value of one cell.
    At {
        grid: Box<Expr>,
        column: Box<Expr>,
        row: Box<Expr>,
    },
    /// A value of a smaller type given as one of a larger: every member or
    /// option of `from` with its place in `to`.
    Widen {
        value: Box<Expr>,
        from: TypeId,
        to: TypeId,
        destinations: Vec<usize>,
    },
}

impl Expr {
    pub(super) fn computed(&self) -> bool {
        !matches!(self, Self::Name(_) | Self::Value(_))
    }

    pub(super) fn has_call(&self) -> bool {
        let mut found = false;
        self.visit(&mut |e| found |= matches!(e, Expr::Call { .. }));
        found
    }

    fn visit(&self, see: &mut dyn FnMut(&Expr)) {
        see(self);
        match self {
            Expr::Call { args, .. } => args.iter().for_each(|a| a.visit(see)),
            Expr::Wrap { value, .. }
            | Expr::Widen { value, .. }
            | Expr::Field { value, .. }
            | Expr::Not(value)
            | Expr::Negate(value)
            | Expr::Cast { value, .. } => value.visit(see),
            Expr::Record { fields, .. } => fields.iter().for_each(|(_, e)| e.visit(see)),
            Expr::List { items, .. } | Expr::Builtin { args: items, .. } => {
                items.iter().for_each(|i| i.visit(see))
            }
            Expr::Grid {
                width,
                height,
                value,
                ..
            } => {
                width.visit(see);
                height.visit(see);
                value.visit(see);
            }
            Expr::Sequence { list, index, .. } => {
                list.visit(see);
                if let Some(i) = index {
                    i.visit(see);
                }
            }
            Expr::At { grid, column, row } => {
                grid.visit(see);
                column.visit(see);
                row.visit(see);
            }
            Expr::Binary { left, right, .. } => {
                left.visit(see);
                right.visit(see);
            }
            Expr::Name(_) | Expr::Value(_) => {}
        }
    }
}

impl Step {
    pub(super) fn has_range(&self, matches: impl Fn(bool) -> bool) -> bool {
        let mut found = false;
        self.each_step(&mut |s| {
            if let Step::Range { parallel, .. } = s {
                found |= matches(parallel.is_some());
            }
        });
        found
    }

    /// Can control reach the statement after this one? A loop may have
    /// no iterations. An unbuilt branch already ends in a diagnostic.
    pub fn falls_through(&self) -> bool {
        match self {
            Step::Return(_) | Step::NotGenerated { .. } => false,
            Step::Block(steps) => steps.iter().all(Step::falls_through),
            Step::Switch { arms, .. } => arms.iter().any(|arm| arm.body.falls_through()),
            Step::If(arms) => {
                !matches!(arms.last(), Some((None, _)))
                    || arms.iter().any(|(_, arm)| arm.falls_through())
            }
            Step::Call(_)
            | Step::Let { .. }
            | Step::Assign { .. }
            | Step::Put { .. }
            | Step::Range { .. }
            | Step::For { .. }
            | Step::While { .. } => true,
        }
    }

    /// Every expression of the step. `bound` is asked at each arm that binds
    /// a name; where it answers false, the arm is not looked into.
    pub(super) fn visit(&self, bound: &dyn Fn(&str) -> bool, see: &mut dyn FnMut(&Expr)) {
        match self {
            Step::Switch { subject, arms, .. } => {
                subject.visit(see);
                for arm in arms {
                    let enter = match &arm.pattern {
                        Pattern::Type {
                            bind: Some(name), ..
                        } => bound(name),
                        _ => true,
                    };
                    if enter {
                        arm.body.visit(bound, see);
                    }
                }
            }
            Step::Return(value) | Step::Call(value) => value.visit(see),
            Step::Block(steps) => steps.iter().for_each(|s| s.visit(bound, see)),
            Step::Let { value, .. } | Step::Assign { value, .. } => value.visit(see),
            Step::Put {
                name,
                column,
                row,
                value,
            } => {
                see(&Expr::Name(name.clone()));
                column.visit(see);
                row.visit(see);
                value.visit(see);
            }
            Step::Range {
                item,
                from,
                to,
                step,
                body,
                ..
            } => {
                from.visit(see);
                to.visit(see);
                if let Some(step) = step {
                    step.visit(see);
                }
                if bound(item) {
                    body.visit(bound, see);
                }
            }
            Step::While { condition, body } => {
                condition.visit(see);
                body.visit(bound, see);
            }
            Step::For { item, list, body } => {
                list.visit(see);
                if bound(item) {
                    body.visit(bound, see);
                }
            }
            Step::If(arms) => {
                for (test, arm) in arms {
                    if let Some(condition) = test {
                        condition.visit(see);
                    }
                    arm.visit(bound, see);
                }
            }
            Step::NotGenerated { .. } => {}
        }
    }
    /// The functions the step calls.
    pub fn calls(&self) -> Vec<FunctionId> {
        let mut out = vec![];
        self.visit(&|_| true, &mut |e| {
            if let Expr::Call { function, .. } = e {
                out.push(*function);
            }
        });
        out
    }
    /// Every step inside this one, this one first.
    pub fn each_step(&self, see: &mut dyn FnMut(&Step)) {
        see(self);
        match self {
            Step::Switch { arms, .. } => arms.iter().for_each(|a| a.body.each_step(see)),
            Step::Block(steps) => steps.iter().for_each(|s| s.each_step(see)),
            Step::Range { body, .. } | Step::While { body, .. } | Step::For { body, .. } => {
                body.each_step(see)
            }
            Step::If(arms) => arms.iter().for_each(|(_, arm)| arm.each_step(see)),
            _ => {}
        }
    }
    /// Whether the step reads the name; an arm that binds the same name
    /// again reads its own.
    pub fn uses(&self, name: &str) -> bool {
        let mut used = false;
        self.visit(&|bind| bind != name, &mut |e| {
            used |= matches!(e, Expr::Name(n) if n == name);
        });
        used
    }
    /// Every name the step binds in a case.
    pub fn binds(&self) -> Vec<String> {
        let mut out = vec![];
        self.collect_binds(&mut out);
        out
    }
    fn collect_binds(&self, out: &mut Vec<String>) {
        match self {
            Step::Switch { arms, .. } => {
                for arm in arms {
                    if let Pattern::Type {
                        bind: Some(name), ..
                    } = &arm.pattern
                    {
                        out.push(name.clone());
                    }
                    arm.body.collect_binds(out);
                }
            }
            Step::Block(steps) => steps.iter().for_each(|s| s.collect_binds(out)),
            Step::Let { name, .. } => out.push(name.clone()),
            Step::For { item, body, .. } | Step::Range { item, body, .. } => {
                out.push(item.clone());
                body.collect_binds(out);
            }
            Step::While { body, .. } => body.collect_binds(out),
            Step::If(arms) => arms.iter().for_each(|(_, arm)| arm.collect_binds(out)),
            _ => {}
        }
    }
}

pub(super) fn while_header(target: ListTarget, condition: String) -> String {
    let form = control_syntax(target, ControlHead::LoopTest);
    format!("{}{condition}{}{{", form.prefix, form.suffix)
}

pub(super) fn branch_header(target: ListTarget, index: usize, condition: Option<String>) -> String {
    let head = match (index, &condition) {
        (_, None) => ControlHead::FinalBlock,
        (0, _) => ControlHead::FirstTest,
        _ => ControlHead::NextTest,
    };
    let form = control_syntax(target, head);
    let close = if index == 0 { "" } else { "} " };
    format!(
        "{close}{}{}{}{{",
        form.prefix,
        condition.unwrap_or_default(),
        form.suffix
    )
}

/// The Axiom projection supplies the binder, iterator and delimiters.
pub(super) fn range_header(
    target: ListTarget,
    item: String,
    from: &Expr,
    to: &Expr,
    step: Option<&Expr>,
    render: impl Fn(&Expr) -> String,
) -> String {
    let form = range_syntax(target);
    format!(
        "{}{item}{}{}, {}, {}{} {{",
        form.prefix,
        form.middle,
        render(from),
        render(to),
        step.map_or_else(|| "1".into(), render),
        form.suffix
    )
}

impl Model {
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
    pub fn selects_list(&self) -> bool {
        self.functions
            .iter()
            .filter_map(|f| f.body.as_ref())
            .any(|body| {
                let mut found = false;
                body.visit(&|_| true, &mut |e| {
                    found |= matches!(e, Expr::Sequence { index: Some(_), .. })
                });
                found
            })
    }

    fn has_range(&self, matches: impl Fn(bool) -> bool) -> bool {
        self.functions
            .iter()
            .filter_map(|f| f.body.as_ref())
            .any(|body| body.has_range(&matches))
    }

    pub fn uses_each(&self) -> bool {
        self.has_range(|parallel| parallel)
    }

    /// Only C++ emits a separate parallel loop for `each`.
    pub fn uses_range(&self, target: ListTarget) -> bool {
        self.has_range(|parallel| !parallel || target != ListTarget::CppList)
    }

    /// Whether a grid is used anywhere in the file, so the target needs what
    /// it writes a grid with.
    pub fn uses_grids(&self) -> bool {
        fn holds(ty: &TypeRef) -> bool {
            match ty {
                TypeRef::Grid(_) => true,
                TypeRef::List(item) => holds(item),
                TypeRef::Tuple(items) => items.iter().any(holds),
                _ => false,
            }
        }
        fn in_step(step: &Step) -> bool {
            match step {
                Step::Let { ty, .. } | Step::Assign { ty, .. } => holds(ty),
                Step::Put { .. } => true,
                Step::Block(steps) => steps.iter().any(in_step),
                Step::For { body, .. } | Step::Range { body, .. } | Step::While { body, .. } => {
                    in_step(body)
                }
                Step::If(arms) => arms.iter().any(|(_, arm)| in_step(arm)),
                Step::Switch { arms, .. } => arms.iter().any(|a| in_step(&a.body)),
                Step::Return(_) | Step::Call(_) | Step::NotGenerated { .. } => false,
            }
        }
        let shapes = self.types.iter().any(|t| match &t.shape {
            Shape::Record(fields) => fields.iter().any(|f| holds(&f.ty)),
            Shape::Union(variants) => variants
                .iter()
                .any(|v| matches!(v, Variant::Type(ty) if holds(ty))),
            Shape::Alias(ty) => holds(ty),
            _ => false,
        });
        let mut made = false;
        for f in &self.functions {
            if let Some(body) = &f.body {
                body.visit(&|_| true, &mut |e| made |= matches!(e, Expr::Grid { .. }));
            }
        }
        shapes
            || made
            || self.constants.iter().any(|c| holds(&c.ty))
            || self.functions.iter().any(|f| {
                holds(&f.output)
                    || f.params.iter().any(|p| holds(&p.ty))
                    || f.body.as_ref().is_some_and(in_step)
            })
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
