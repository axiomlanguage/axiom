//! Working out a value.
//!
//! A value is worked out from arithmetic over numbers, texts, names of other
//! values, and calls of functions whose contract says `! {}`. A body is read
//! as the algorithms guide of the skill writes it: outer cases
//! (`a => pass`, `n in Number => { … }`), `let`, `var`, an update of a `var`,
//! `if` / `else`, `match subject: Domain { … }`, `while`, `pass` and
//! `return`; an instance is built in a body (`Row "turn" { v.turn }`), a
//! declared one is read with the defaults of its type, and `v.turn` reads a
//! field; `v.name` is the name of an instance and `v.children` what is
//! written inside it, a list that stands part by part where a body writes
//! it inside an instance it builds, and `Label v.name` names an instance by
//! a value. A list is written `[a, b]`:
//! `for part in list` goes over it, `count(list)` says how many parts it
//! has and `list(0)` is its first. Integer ranges use the Axiom cursor
//! without allocating their elements. Between the braces of an instance a body
//! builds, `for` and `if` write fields and parts once for each part or only
//! when something holds. A function with an effect, or one that does not
//! say its effects, is never run. A product binds its arguments at once
//! or selects a row of a finite table. Records and `each` remain open.
//!
//! Working out has a bound of steps and of depth, and a value not reached
//! inside it says why. It is a step of its own, asked for by an editor that
//! shows a value (`embed.rs`) and by a render that writes a part through
//! the function on its type (`render.rs`): `check`, `verify` and `fmt`
//! never call it.
use crate::analysis::{plain_path, Analysis, Bounds};
use crate::body_reader::{next_round, range_cursor, Infix as Op, RangeCursor, RangeMode};
use crate::model::{Declaration, Token};
use crate::parser::{contract_parts, instance_kind};
use crate::structure::{
    arms, between, branches, closing, comma_parts, control, infix, input_parts, loop_parts,
    path_end, path_names, primary_start, seek, selection, short_parameters, skipped_syntax,
    split_expression, statement_end, statement_window, Arm, Over,
};
use std::collections::HashMap;

/// How many steps (words read and statements run) one value may take.
pub const STEPS: usize = 100_000;
/// How many names and calls deep one value may follow.
pub const DEPTH: usize = 64;

axiom_records!(evaluate);

impl Value {
    /// The value as it is shown: a text without its quotes, an instance as
    /// Axiom writes it.
    pub fn said(&self) -> String {
        match self {
            Value::Number(x) => said(*x),
            Value::Name(n) => n.clone(),
            Value::Text(t) => t.clone(),
            Value::Truth(b) => b.to_string(),
            Value::Instance { .. } => self.outline(0),
            Value::List(all) => format!(
                "[{}]",
                all.iter()
                    .map(Value::written)
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
            Value::Event { at, .. } => at.clone(),
            Value::Icon { path, .. } => path.clone(),
            Value::SvgIcon(body) => body.clone(),
            Value::Part { path, .. } => path.join("."),
        }
    }
    /// An instance as Axiom writes it, four spaces a level.
    fn outline(&self, depth: usize) -> String {
        let Value::Instance {
            ty,
            name,
            fields,
            children,
            ..
        } = self
        else {
            return self.written();
        };
        let pad = "    ".repeat(depth + 1);
        let mut out = ty.clone();
        if let Some(name) = name {
            out.push(' ');
            out.push_str(&serde_json::to_string(name).unwrap_or_default());
        }
        if fields.is_empty() && children.is_empty() {
            return out;
        }
        out.push_str(" {\n");
        for (field, value) in fields {
            out.push_str(&format!("{pad}{field} = {}\n", value.outline(depth + 1)));
        }
        for child in children {
            out.push_str(&format!("{pad}{}\n", child.outline(depth + 1)));
        }
        out.push_str(&"    ".repeat(depth));
        out.push('}');
        out
    }
    /// The value as it is written in a text: a text in quotes.
    pub(crate) fn written(&self) -> String {
        match self {
            Value::Text(t) => serde_json::to_string(t).unwrap_or_default(),
            other => other.said(),
        }
    }
    fn truth(&self) -> Option<bool> {
        match self {
            Value::Truth(b) => Some(*b),
            Value::Name(n) if n == "true" => Some(true),
            Value::Name(n) if n == "false" => Some(false),
            _ => None,
        }
    }
    fn same(&self, other: &Value) -> bool {
        self == other || matches!((self.truth(), other.truth()), (Some(a), Some(b)) if a == b)
    }
}

enum Stop {
    NotWorked,
    Reason(String),
}

type R<T> = Result<T, Stop>;

fn why<T>(text: String) -> R<T> {
    Err(Stop::Reason(text))
}

/// Works out the value of `d`.
pub fn work_out(analysis: &Analysis, d: &Declaration) -> Outcome {
    let mut work = Work::new(analysis);
    match work.declaration(d) {
        Ok(Value::Number(x)) if !x.is_finite() => {
            Outcome::Stopped("The result is too large to say.".into())
        }
        Ok(v) => Outcome::Worked(v),
        Err(Stop::NotWorked) => Outcome::NotWorked,
        Err(Stop::Reason(text)) => Outcome::Stopped(text),
    }
}

/// Works out the value of `d` with `names` bound before every name of the
/// files: what a line of an event writes, from the values before the event
/// (events.rs).
pub fn work_out_with(analysis: &Analysis, d: &Declaration, names: &[(String, Value)]) -> Outcome {
    let mut work = Work::new(analysis);
    let tokens: Vec<Token> = d
        .value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline" && t.kind != "comment")
        .cloned()
        .collect();
    if tokens.is_empty() {
        return Outcome::Stopped(format!("{} has no value.", d.name));
    }
    let frame = names
        .iter()
        .map(|(name, value)| (name.clone(), (value.clone(), false)))
        .collect();
    let locals = Locals {
        frames: vec![frame],
    };
    match work.expression(&tokens, &locals, d) {
        Ok(Value::Number(x)) if !x.is_finite() => {
            Outcome::Stopped("The result is too large to say.".into())
        }
        Ok(v) => Outcome::Worked(v),
        Err(Stop::NotWorked) => Outcome::NotWorked,
        Err(Stop::Reason(text)) => Outcome::Stopped(text),
    }
}

/// What the function `f` makes of the value of `d`: a written `show`
/// (`show Verdict = view`). `d` is a
/// value or an instance the text declares. Also the fields of the value
/// that the structure names as they are, in the order they are first named.
pub fn shown_by(analysis: &Analysis, f: &Declaration, d: &Declaration) -> (Outcome, Vec<String>) {
    let mut work = Work::new(analysis);
    work.hold(d, &held_now());
    let given = if instance_kind(&d.kind) {
        work.instance_of(d)
    } else {
        work.declaration(d)
    };
    let found = given.and_then(|value| {
        work.given = Some(value.clone());
        work.invoke(f, &f.name, value)
    });
    let outcome = match found {
        Ok(v) => Outcome::Worked(v),
        Err(Stop::NotWorked) => Outcome::NotWorked,
        Err(Stop::Reason(text)) => Outcome::Stopped(text),
    };
    (outcome, work.named)
}

/// The part `d` the text declares as a value, as it stands while the values
/// of its file hold what `held` says: what a function that draws its type is
/// given.
///
/// `handed` are the fields a program gives for this one render
/// (`render::render_given`): the path of a part, a field of it and what it
/// holds, which goes before what the part writes.
pub fn instance_now(
    analysis: &Analysis,
    d: &Declaration,
    held: &[(String, Value)],
    handed: &[(String, String, Value)],
) -> Outcome {
    let mut work = Work::new(analysis);
    work.hold(d, held);
    work.handed = handed.to_vec();
    outcome(work.instance_of(d))
}

/// What the function `f` makes of `value`, when its contract says `! {}`.
pub fn made_by(analysis: &Analysis, f: &Declaration, value: Value) -> Outcome {
    let mut work = Work::new(analysis);
    outcome(work.invoke(f, &f.name, value))
}

fn outcome(found: R<Value>) -> Outcome {
    match found {
        Ok(v) => Outcome::Worked(v),
        Err(Stop::NotWorked) => Outcome::NotWorked,
        Err(Stop::Reason(text)) => Outcome::Stopped(text),
    }
}

/// What the values of a file hold while the editor's preview draws
/// (`events::with_state`), each read back from how it is written.
pub(crate) fn held_now() -> Vec<(String, Value)> {
    crate::events::state()
        .into_iter()
        .map(|held| (held.name, crate::events::read(&held.value)))
        .collect()
}

/// Whether a value is a mark a page fills in itself, or a text with one in
/// it (`events::MARKS`): nothing can be worked out from it.
fn is_mark(v: &Value) -> bool {
    matches!(v, Value::Text(t) if t.contains(crate::events::MARKS[0]))
}

/// What a field holds that its type gives no value and a part of a
/// structure that is drawn leaves open: between these two, why. The render
/// says it and writes nothing for it, as it does where a text of a
/// destination asks for such a field.
pub(crate) const OPEN: [char; 2] = ['\u{E004}', '\u{E005}'];

/// How the reason starts when working out stopped at a mark: the render of
/// a page then works the part out once for each member the value can be.
pub(crate) const MARKED: &str = "A page fills this value in itself";

fn marked<T>(what: &str) -> R<T> {
    why(format!("{MARKED}; {what}."))
}

/// A number as it is shown: whole numbers without a point, others to twelve
/// places that count, so `0.1 + 0.2` is `0.3`.
pub fn said(x: f64) -> String {
    if x == x.trunc() && x.abs() < 1e15 {
        return format!("{}", x as i64);
    }
    let rounded: f64 = format!("{x:.11e}").parse().unwrap_or(x);
    format!("{rounded}")
}

/// The names a body binds, innermost block last; `true` marks a `var`.
#[derive(Default, Clone)]
struct Locals {
    frames: Vec<HashMap<String, (Value, bool)>>,
}

impl Locals {
    fn with(name: Option<String>, value: Value) -> Self {
        let mut frame = HashMap::new();
        if let Some(name) = name {
            frame.insert(name, (value, false));
        }
        Locals {
            frames: vec![frame],
        }
    }
    fn get(&self, name: &str) -> Option<&Value> {
        self.frames
            .iter()
            .rev()
            .find_map(|f| f.get(name))
            .map(|(v, _)| v)
    }
    fn bind(&mut self, name: &str, value: Value, var: bool) {
        if let Some(frame) = self.frames.last_mut() {
            frame.insert(name.into(), (value, var));
        }
    }
    fn update(&mut self, name: &str, value: Value) -> R<()> {
        for frame in self.frames.iter_mut().rev() {
            if let Some(slot) = frame.get_mut(name) {
                if !slot.1 {
                    return why(format!("{name} is not a `var` and cannot change."));
                }
                slot.0 = value;
                return Ok(());
            }
        }
        why(format!("{name} is not a `var` here."))
    }
}

enum Pending<'a> {
    Lines(&'a [Token]),
    Leave,
    Repeat(&'a [Token], &'a [Token]),
    Visit(&'a str, Iterations, &'a [Token]),
}

fn enter_block<'a>(
    pending: &mut Vec<Pending<'a>>,
    locals: &mut Locals,
    body: &'a [Token],
    binding: Option<(String, Value)>,
) {
    locals.frames.push(HashMap::new());
    if let Some((name, value)) = binding {
        locals.bind(&name, value, false);
    }
    pending.push(Pending::Leave);
    pending.push(Pending::Lines(body));
}

enum Iterations {
    List(std::vec::IntoIter<Value>),
    Range(RangeCursor),
}

impl Iterator for Iterations {
    type Item = Value;

    fn next(&mut self) -> Option<Value> {
        match self {
            Self::List(items) => items.next(),
            Self::Range(r) if r.mode == RangeMode::VisitIndex => {
                let value = r.value;
                *r = next_round(r.clone());
                Some(Value::Number(value as f64))
            }
            Self::Range(_) => None,
        }
    }
}

fn texts(t: &[Token]) -> Vec<&str> {
    t.iter()
        .filter(|t| t.kind != "newline")
        .map(|t| t.text.as_str())
        .collect()
}

fn source(t: &[Token]) -> String {
    texts(t).join(" ")
}

struct Work<'a> {
    analysis: &'a Analysis,
    steps: usize,
    expression_depth: usize,
    /// The values and functions being worked out, to find one that needs
    /// itself and to bound the depth.
    chain: Vec<(String, usize, Vec<String>)>,
    /// The value a written `show` is given, and the fields of it that a
    /// structure names as they are (`Row { r.level }`): those may be written
    /// back to their place in the text.
    given: Option<Value>,
    named: Vec<String>,
    /// The file whose values are held, and what each holds now: the state of
    /// a structure that is drawn. A value of
    /// that file named here is not read from the text.
    home: Option<String>,
    held: Vec<(String, Value)>,
    /// The fields a program gives for one render: part, field, value.
    handed: Vec<(String, String, Value)>,
}

impl<'a> Work<'a> {
    fn new(analysis: &'a Analysis) -> Self {
        Work {
            analysis,
            steps: 0,
            expression_depth: 0,
            chain: vec![],
            given: None,
            named: vec![],
            home: None,
            held: vec![],
            handed: vec![],
        }
    }

    /// Holds the values of the file of `d` as `held` says.
    fn hold(&mut self, d: &Declaration, held: &[(String, Value)]) {
        self.home = Some(d.uri.clone());
        self.held = held.to_vec();
    }

    /// What a value at the top of the held file holds now, when it is held.
    fn held(&self, d: &Declaration) -> Option<Value> {
        if !d.scope.is_empty() || self.home.as_deref() != Some(d.uri.as_str()) {
            return None;
        }
        self.held
            .iter()
            .find(|(name, _)| *name == d.name)
            .map(|(_, value)| value.clone())
    }

    fn step(&mut self) -> R<()> {
        self.steps += 1;
        if self.steps > STEPS {
            return why(format!("Not reached within {STEPS} steps."));
        }
        Ok(())
    }

    fn enter(&mut self, d: &Declaration, recursive: bool) -> R<()> {
        let key = (d.uri.clone(), d.start, d.path.clone());
        if !recursive && self.chain.contains(&key) {
            return why(format!("{} needs its own value.", d.name));
        }
        if self.chain.len() >= DEPTH {
            return why(format!(
                "Not reached: more than {DEPTH} names and calls deep."
            ));
        }
        self.chain.push(key);
        Ok(())
    }

    fn declaration(&mut self, d: &Declaration) -> R<Value> {
        let held = d.value.as_deref().unwrap_or_default();
        let mut tokens: Vec<Token> = held
            .iter()
            .filter(|t| t.kind != "newline" && t.kind != "comment")
            .cloned()
            .collect();
        // An instance written as the value (`Point { x = 3 \n y = 4 }`) needs
        // the ends of its lines, which only the text of the file still has.
        if let (Some(first), Some(last)) = (held.first(), held.last()) {
            if tokens.iter().any(|t| t.text == "{") {
                if let Some(model) = self.analysis.model(&d.uri) {
                    tokens = model
                        .tokens
                        .iter()
                        .filter(|t| t.start >= first.start && t.end <= last.end)
                        .filter(|t| t.kind != "comment")
                        .cloned()
                        .collect();
                }
            }
        }
        if tokens.is_empty() {
            return why(format!("{} has no value.", d.name));
        }
        // A field that holds the one word it is named itself means what
        // that word names outside its part: `said = said` keeps the field
        // in the value `said` of the file.
        let own_name = matches!(tokens.as_slice(), [t] if t.kind == "id" && t.text == d.name);
        let outside = (own_name && !d.scope.is_empty())
            .then(|| self.analysis.model(&d.uri))
            .flatten()
            .and_then(|m| m.declarations.iter().find(|p| p.path == d.scope));
        self.enter(d, false)?;
        let found = self.expression(&tokens, &Locals::default(), outside.unwrap_or(d));
        self.chain.pop();
        found
    }

    // Expressions.

    fn expression(&mut self, t: &[Token], locals: &Locals, owner: &Declaration) -> R<Value> {
        // The ends of lines count only inside braces, where they part the
        // fields and the children of an instance.
        // Named calls have their own budget, charged by enter().
        if self.expression_depth.saturating_sub(self.chain.len()) >= DEPTH {
            return why(format!("Not reached: more than {DEPTH} expressions deep."));
        }
        let kept;
        let input = if t.iter().any(|token| token.kind == "newline") {
            let mut depth = 0usize;
            kept = t
                .iter()
                .filter(|token| {
                    match token.text.as_str() {
                        "{" => depth += 1,
                        "}" => depth = depth.saturating_sub(1),
                        _ => {}
                    }
                    token.kind != "newline" || depth > 0
                })
                .cloned()
                .collect::<Vec<_>>();
            &kept[..]
        } else {
            t
        };
        self.expression_depth += 1;
        let result = self.calculate(input, locals, owner);
        self.expression_depth -= 1;
        result
    }

    fn truth(v: &Value) -> R<bool> {
        if is_mark(v) {
            return marked("nothing is decided by it here");
        }
        v.truth()
            .ok_or_else(|| Stop::Reason(format!("{} is not true or false.", v.written())))
    }

    /// One word a function gives that is a member of the set it gives is
    /// that member, even beside a value or a part of the file with the same
    /// name (`return none` beside the icon `none`). A name of the body goes
    /// first.
    fn member_given(&self, t: &[Token], l: &Locals, o: &Declaration) -> Option<Value> {
        let words: Vec<&Token> = t.iter().filter(|t| t.kind != "newline").collect();
        let [word] = words.as_slice() else {
            return None;
        };
        if word.kind != "id" || l.get(&word.text).is_some() || o.kind != "function" {
            return None;
        }
        let contract = o.annotation.as_deref().and_then(contract_parts)?;
        let members = self.analysis.finite_values(contract.output, o)?;
        members
            .contains(&word.text)
            .then(|| Value::Name(word.text.clone()))
    }

    // The Axiom cursor gives the next primary and the operation after it.
    // Pending operations have strictly increasing precedence. The stack
    // therefore holds at most one left operand per level, even on long sums.
    fn calculate(&mut self, mut t: &[Token], l: &Locals, o: &Declaration) -> R<Value> {
        // A zero-argument method has an implicit receiver. The ordinary
        // expression cursor requires an operand inside its parentheses.
        if t.len() >= 5
            && t[t.len() - 2].text == "("
            && t.last().unwrap().text == ")"
            && crate::artifact::entry_name(&t[t.len() - 3].text)
            && t[t.len() - 4].text == "."
        {
            if let Some(path) = plain_path(&t[..t.len() - 2]) {
                self.step()?;
                return self.call(&path, &[], l, o);
            }
        }
        let mut pending: Vec<(Value, Op)> = Vec::new();
        loop {
            let end = split_expression(t, 5).ok_or(Stop::NotWorked)?;
            let mut value = self.primary(&t[..end], l, o)?;
            t = &t[end..];
            loop {
                use crate::body_reader::{expression_move, infix_code, ExpressionMove::*};
                let top = pending.last().map_or(0, |(_, op)| infix_code(*op));
                let next = t.first().and_then(infix);
                let incoming = next.map_or(0, infix_code);
                let truth = value.truth().map_or(-1, i64::from);
                match expression_move(top, incoming, truth) {
                    ReduceLeft => {
                        let (left, op) = pending.pop().ok_or(Stop::NotWorked)?;
                        value = Self::binary(op, left, value)?;
                    }
                    FinishValue if t.is_empty() => return Ok(value),
                    FinishValue => return Err(Stop::NotWorked),
                    RejectTruth => return Self::truth(&value).map(Value::Truth),
                    OmitRight => {
                        let op = next.ok_or(Stop::NotWorked)?;
                        t = &t[1..];
                        let limit =
                            split_expression(t, op.binding().into()).ok_or(Stop::NotWorked)?;
                        if !skipped_syntax(&t[..limit]) {
                            return Err(Stop::NotWorked);
                        }
                        t = &t[limit..];
                        value = Value::Truth(Self::truth(&value)?);
                    }
                    ReadRight => {
                        pending.push((value, next.ok_or(Stop::NotWorked)?));
                        t = &t[1..];
                        break;
                    }
                }
            }
        }
    }

    fn primary(&mut self, t: &[Token], l: &Locals, o: &Declaration) -> R<Value> {
        let start = primary_start(t);
        let mut value = if let Some((path, given)) = crate::structure::call(&t[start..]) {
            self.step()?;
            self.call(&path, given, l, o)?
        } else {
            let mut at = start;
            let primary = self.atom(t, &mut at, l, o)?;
            if at != t.len() {
                return Err(Stop::NotWorked);
            }
            primary
        };
        for sign in t[..start].iter().rev() {
            self.step()?;
            value = match sign.text.as_str() {
                "-" => Value::Number(-Self::number(&value)?),
                "+" => value,
                "not" => Value::Truth(!Self::truth(&value)?),
                _ => return Err(Stop::NotWorked),
            }
        }
        Ok(value)
    }

    fn number(v: &Value) -> R<f64> {
        match v {
            Value::Number(x) => Ok(*x),
            mark if is_mark(mark) => marked("nothing is counted with it here"),
            other => why(format!("{} is not a number.", other.written())),
        }
    }

    fn binary(op: Op, left: Value, right: Value) -> R<Value> {
        use Op::*;
        // A logical operator reaches this point only if its left side
        // could not settle the result.
        match op {
            AndAlso | OrElse => return Ok(Value::Truth(Self::truth(&right)?)),
            Addition => {
                if let (Value::Text(a), Value::Text(b)) = (&left, &right) {
                    return Ok(Value::Text(format!("{a}{b}")));
                }
            }
            Equal | NotEqual | Less | LessOrEqual | Greater | GreaterOrEqual
                if is_mark(&left) || is_mark(&right) =>
            {
                return marked("it is not compared here")
            }
            Equal | NotEqual => return Ok(Value::Truth(left.same(&right) == (op == Equal))),
            _ => {}
        }
        let (a, b) = (Self::number(&left)?, Self::number(&right)?);
        Ok(match op {
            Addition => Value::Number(a + b),
            Subtraction => Value::Number(a - b),
            Multiplication => Value::Number(a * b),
            Divide | Remainder if b == 0.0 => return why("Division by zero.".into()),
            Divide => Value::Number(a / b),
            Remainder => {
                if a.fract() != 0.0 || b.fract() != 0.0 {
                    return Err(Stop::NotWorked);
                }
                let n = crate::body_reader::small_remainder(a as i64, b as i64);
                if n < 0 {
                    return Err(Stop::NotWorked);
                }
                Value::Number(n as f64)
            }
            Less => Value::Truth(a < b),
            LessOrEqual => Value::Truth(a <= b),
            Greater => Value::Truth(a > b),
            GreaterOrEqual => Value::Truth(a >= b),
            _ => return Err(Stop::NotWorked),
        })
    }

    fn atom(&mut self, t: &[Token], at: &mut usize, l: &Locals, o: &Declaration) -> R<Value> {
        self.step()?;
        let Some(token) = t.get(*at) else {
            return Err(Stop::NotWorked);
        };
        if token.kind == "number" {
            *at += 1;
            return token
                .text
                .parse()
                .map(Value::Number)
                .map_err(|_| Stop::NotWorked);
        }
        if token.kind == "string" {
            *at += 1;
            // A tagged text such as `latex"…"` is no plain text.
            let text = crate::render::text_of(token)
                .filter(|_| token.text.starts_with('"') || token.text.starts_with('\''))
                .ok_or(Stop::NotWorked)?;
            return Self::joined(text, l);
        }
        if token.text == "(" {
            let close = closing(t, *at).ok_or(Stop::NotWorked)?;
            let v = self.expression(&t[*at + 1..close], l, o)?;
            *at = close + 1;
            return Ok(v);
        }
        // `[a, b]`: a list, each part worked out.
        if token.text == "[" {
            let close = closing(t, *at).ok_or(Stop::NotWorked)?;
            let inside = &t[*at + 1..close];
            *at = close + 1;
            let mut all = vec![];
            for part in comma_parts(inside, true).ok_or(Stop::NotWorked)? {
                all.push(self.expression(part, l, o)?);
            }
            return Ok(Value::List(all));
        }
        if token.kind != "id" {
            return Err(Stop::NotWorked);
        }
        let end = path_end(t, *at);
        let path = path_names(&t[*at..end]);
        *at = end;
        // The same adjacent parts inside a component can read its parameter.
        if path.len() == 1 && path[0] == "Label" && l.get("Label").is_none() {
            let after = crate::parser::label_parts_end(t, *at);
            if after > *at {
                let name = crate::inline::compose(
                    &t[*at..after],
                    |path| {
                        if let Some(v) = l.get(&path[0]) {
                            Self::field(v.clone(), &path[0], &path[1..]).ok()
                        } else {
                            crate::inline::binding(self.analysis, o, path, &self.held)
                        }
                    },
                    None,
                )
                .ok_or_else(|| Stop::Reason("Cannot resolve a Label text part.".into()))?;
                *at = after;
                return self.build("Label".into(), Some(name), t, at, l, o);
            }
        }
        // `Row "turn" { … }`: an instance built here.
        if t.get(*at)
            .is_some_and(|t| t.kind == "string" || t.text == "{")
        {
            return self.build(path.join("."), None, t, at, l, o);
        }
        // `Label r.name`: an instance named by a value, where the first word
        // is a set and no name of the body.
        if t.get(*at).is_some_and(|t| t.kind == "id")
            && l.get(&path[0]).is_none()
            && matches!(self.analysis.named(&path, o).as_slice(), [d] if d.kind == "set")
        {
            // The value is one name and its fields: `r.name`, `title`.
            let end = path_end(t, *at);
            let value = self.expression(&t[*at..end], l, o)?;
            *at = end;
            let name = match value {
                Value::Text(text) => text,
                Value::Number(x) => said(x),
                Value::Name(name) => name,
                other => {
                    return why(format!(
                        "{} is named by a text, a number or a word, not by {}.",
                        path.join("."),
                        other.written()
                    ))
                }
            };
            return self.build(path.join("."), Some(name), t, at, l, o);
        }
        // `v.turn`: a field of an instance a name holds.
        if path.len() > 1 {
            if let Some(v) = l.get(&path[0]) {
                return Self::field(v.clone(), &path[0], &path[1..]);
            }
        }
        let name = path.join(".");
        if path.len() == 1 {
            if let Some(v) = l.get(&name) {
                return Ok(v.clone());
            }
            if name == "true" || name == "false" {
                return Ok(Value::Truth(name == "true"));
            }
        }
        let found = self.analysis.named(&path, o);
        match found.as_slice() {
            [d] if d.kind == "value" => match self.held(d) {
                Some(value) => Ok(value),
                None => self.declaration(d),
            },
            [d] if instance_kind(&d.kind) => self.instance_of(d),
            [] if path.len() == 1 => Ok(Value::Name(name)),
            [] => why(format!("{name} is not known here.")),
            [_] => Err(Stop::NotWorked),
            _ => why(format!("{name} names more than one value.")),
        }
    }

    /// A text written in a body, with what the names of the body hold put
    /// in: `"ax-kbd ax-size-$k.size"`. A
    /// `$name` that is no name of the body stays as it is written, and so
    /// does a `.word` after one that is no field of what it holds.
    fn joined(text: String, l: &Locals) -> R<Value> {
        if !text.contains('$') {
            return Ok(Value::Text(text));
        }
        let chars: Vec<char> = text.chars().collect();
        let word = |from: usize| {
            let mut end = from;
            while end < chars.len() && (chars[end].is_alphanumeric() || chars[end] == '_') {
                end += 1;
            }
            end
        };
        let mut out = String::new();
        let mut i = 0;
        while i < chars.len() {
            let end = word(i + 1);
            let first: String = chars[(i + 1).min(end)..end].iter().collect();
            let held = match chars[i] {
                '$' => l.get(&first),
                _ => None,
            };
            let Some(held) = held else {
                out.push(chars[i]);
                i += 1;
                continue;
            };
            let mut value = held.clone();
            let mut at = end;
            while at + 1 < chars.len()
                && chars[at] == '.'
                && (chars[at + 1].is_alphabetic() || chars[at + 1] == '_')
            {
                let next = word(at + 1);
                let step: String = chars[at + 1..next].iter().collect();
                let Ok(inner) = Self::field(value.clone(), &first, std::slice::from_ref(&step))
                else {
                    break;
                };
                value = inner;
                at = next;
            }
            match value {
                Value::Instance { .. } | Value::List(_) | Value::Event { .. } => {
                    return why(format!("${first} in a text holds no text, number or word."))
                }
                other => out.push_str(&other.said()),
            }
            i = at;
        }
        Ok(Value::Text(out))
    }

    // Instances.

    /// `Type`, `Type "name"`, `Type { … }`: an instance built in a body. Each
    /// line inside the braces is a field (`gap = lg`) or what is written
    /// inside the instance: another instance or a value.
    fn build(
        &mut self,
        ty: String,
        named: Option<String>,
        t: &[Token],
        at: &mut usize,
        l: &Locals,
        o: &Declaration,
    ) -> R<Value> {
        let mut name = named;
        if let Some(token) = t.get(*at).filter(|t| t.kind == "string" && name.is_none()) {
            let text = crate::render::text_of(token).ok_or(Stop::NotWorked)?;
            name = Some(Self::joined(text, l)?.said());
            *at += 1;
        }
        let (mut fields, mut children) = (vec![], vec![]);
        let path: Vec<String> = ty.split('.').map(String::from).collect();
        if t.get(*at).is_some_and(|t| t.text == "{") {
            let close = closing(t, *at).ok_or(Stop::NotWorked)?;
            let inside = &t[*at + 1..close];
            *at = close + 1;
            self.fill(&path, inside, l, o, &mut fields, &mut children)?;
        }
        let set = self.defaults(&path, o, &mut fields)?;
        Ok(Value::Instance {
            ty,
            set,
            name,
            fields,
            children,
        })
    }

    /// What stands between the braces of an instance a body builds: a field
    /// (`gap = lg`), a part, and what gives fields and parts more than once
    /// or only sometimes: `for c in g.children { Row { c } }` writes its
    /// inside once for each part of the list, `if r.selected == on { … }
    /// else { … }` the inside of the branch that holds.
    fn fill(
        &mut self,
        path: &[String],
        inside: &[Token],
        l: &Locals,
        o: &Declaration,
        fields: &mut Vec<(String, Value)>,
        children: &mut Vec<Value>,
    ) -> R<()> {
        let mut i = 0;
        while i < inside.len() {
            let end = statement_end(inside, i, b',');
            let part = &inside[i..end];
            i = end + 1;
            if part.is_empty() {
                continue;
            }
            if part[0].text == "for" {
                let round = loop_parts(part, 0)
                    .filter(|r| r.next == part.len())
                    .ok_or(Stop::NotWorked)?;
                for one in self.iterations(round.over, l, o)? {
                    self.step()?;
                    let mut inner = l.clone();
                    inner.frames.push(HashMap::new());
                    inner.bind(round.item, one, false);
                    self.fill(path, round.inside, &inner, o, fields, children)?;
                }
                continue;
            }
            if part[0].text == "if" {
                let (selected, next) = self.selected(part, 0, l, o)?;
                if next != part.len() {
                    return Err(Stop::NotWorked);
                }
                if let Some(block) = selected {
                    self.fill(path, block, l, o, fields, children)?;
                }
                continue;
            }
            // A field is named by a word, or by a text where its name is no
            // word: `"aria-label" = k.name`.
            let field = match part.first() {
                Some(t) if part.len() > 2 && part[1].text == "=" && t.kind == "id" => {
                    Some(t.text.clone())
                }
                Some(t) if part.len() > 2 && part[1].text == "=" && t.kind == "string" => {
                    crate::render::text_of(t)
                }
                _ => None,
            };
            self.note_named(if field.is_some() { &part[2..] } else { part }, l);
            if let Some(field) = field {
                let member = self.written_field(path, o, &field, &part[2..], l)?;
                let value = match (member, self.set_alone(&part[2..], l, o)) {
                    (Some(member), _) => member,
                    (None, Some(set)) => self.build(set, None, &[], &mut 0, l, o)?,
                    (None, None) => self.expression(&part[2..], l, o)?,
                };
                fields.push((field, value));
            } else if let Some(named) = self.part_named(part, l, o) {
                children.push(named);
            } else if let Some(set) = self.set_alone(part, l, o) {
                children.push(self.build(set, None, &[], &mut 0, l, o)?);
            } else {
                // What is written inside another part stands here, each
                // of them: `g.children`.
                match self.expression(part, l, o)? {
                    Value::List(all) => children.extend(all),
                    one => children.push(one),
                }
            }
        }
        Ok(())
    }

    /// The part of a file that `t` names, when `t` is one word that is no
    /// name of the body and names one part: `look` inside `Element "style"`.
    /// An icon is its picture, as everywhere.
    fn part_named(&self, t: &[Token], l: &Locals, o: &Declaration) -> Option<Value> {
        let [word] = t else {
            return None;
        };
        if word.kind != "id" || l.get(&word.text).is_some() {
            return None;
        }
        let found = self.analysis.named(std::slice::from_ref(&word.text), o);
        let [d] = found.as_slice() else {
            return None;
        };
        (instance_kind(&d.kind) && !crate::icon::is_icon(self.analysis, d)).then(|| Value::Part {
            uri: d.uri.clone(),
            path: d.path.clone(),
        })
    }

    /// The set `t` names, when `t` is one word that is no name of the body
    /// and names one set of parts: alone, it is one part of that set with
    /// nothing said about it (`Bold`, `shape = Capsule`).
    fn set_alone(&self, t: &[Token], l: &Locals, o: &Declaration) -> Option<String> {
        let words: Vec<&Token> = t.iter().filter(|t| t.kind != "newline").collect();
        let [word] = words.as_slice() else {
            return None;
        };
        if word.kind != "id" || l.get(&word.text).is_some() {
            return None;
        }
        let found = self.analysis.named(std::slice::from_ref(&word.text), o);
        matches!(found.as_slice(), [d] if d.kind == "set").then(|| word.text.clone())
    }

    fn iterations(&mut self, over: Over<'_>, l: &Locals, o: &Declaration) -> R<Iterations> {
        let (first, last, step) = match over {
            Over::Range(first, last, step) => (first, last, step),
            Over::List(t) => {
                return match self.expression(t, l, o)? {
                    Value::List(all) => Ok(Iterations::List(all.into_iter())),
                    other => why(format!(
                        "`for` goes over a list, not over {}.",
                        other.written()
                    )),
                }
            }
        };
        let mut integer = |tokens| {
            let n = Self::number(&self.expression(tokens, l, o)?)?;
            if n.fract() != 0.0 {
                return why("A range needs exact whole numbers.".into());
            }
            Ok(n as i64)
        };
        let cursor = range_cursor(
            integer(first)?,
            integer(last)?,
            step.map_or(Ok(1), integer)?,
        );
        match cursor.mode {
            RangeMode::RejectRange => why("A range needs exact whole numbers.".into()),
            RangeMode::RejectStep => why("The range step must be positive.".into()),
            _ => Ok(Iterations::Range(cursor)),
        }
    }

    /// The part of a list at the place `given` is worked out to, counted
    /// from 0: a list is a map from `0..n-1`.
    fn place(
        &mut self,
        all: &[Value],
        name: &str,
        given: &[Token],
        l: &Locals,
        o: &Declaration,
    ) -> R<Value> {
        let Value::Number(x) = self.expression(given, l, o)? else {
            return why(format!(
                "A part of {name} is asked for by its place, a number."
            ));
        };
        if x < 0.0 || x.fract() != 0.0 || x >= all.len() as f64 {
            return why(format!(
                "{name} has {} parts, counted from 0; there is none at {}.",
                all.len(),
                said(x)
            ));
        }
        Ok(all[x as usize].clone())
    }

    /// The fields the type at `path` gives a value and `fields` does not
    /// have yet, added after them.
    fn defaults(
        &mut self,
        path: &[String],
        o: &Declaration,
        fields: &mut Vec<(String, Value)>,
    ) -> R<Option<Place>> {
        let analysis = self.analysis;
        let found = analysis.named(path, o);
        let [ty] = found.as_slice() else {
            return Ok(None);
        };
        let place = Some(Place {
            uri: ty.uri.clone(),
            start: ty.start,
        });
        for f in analysis
            .values_in(ty)
            .filter(|f| f.value.as_ref().is_some_and(|v| !v.is_empty()))
        {
            if fields.iter().all(|(name, _)| *name != f.name) {
                let held = f.value.as_deref().unwrap_or_default();
                let value = match self.member(f, held, &Locals::default()) {
                    Some(member) => member,
                    None => self.declaration(f)?,
                };
                fields.push((f.name.clone(), value));
            }
        }
        // An event the part says nothing for is there all the same, empty:
        // a function hands it on (`press = r.press`) and nothing is written.
        for f in analysis.values_in(ty) {
            if fields.iter().all(|(name, _)| *name != f.name)
                && crate::events::is_event(analysis, ty, &f.name)
            {
                fields.push((
                    f.name.clone(),
                    Value::Event {
                        at: String::new(),
                        name: f.name.clone(),
                    },
                ));
            }
        }
        Ok(place)
    }

    /// Keep the drawing typed while a component function passes it to a
    /// destination. Local variables already hold evaluated values.
    fn written_field(
        &self,
        ty: &[String],
        o: &Declaration,
        field: &str,
        written: &[Token],
        l: &Locals,
    ) -> R<Option<Value>> {
        if written.first().is_some_and(|t| l.get(&t.text).is_some()) {
            return Ok(None);
        }
        let Some(slot) = self.declared_field(ty, o, field) else {
            return Ok(None);
        };
        if crate::icon::ui_slot(
            self.analysis,
            slot.annotation.as_deref().unwrap_or_default(),
            slot,
        ) {
            let drawing = crate::icon::drawing(self.analysis, written, o, 0)
                .map_err(Stop::Reason)?
                .ok_or_else(|| Stop::Reason(format!("Unresolved icon in {field}.")))?;
            return Ok(Some(drawing));
        }
        Ok(self.member(slot, written, l))
    }

    fn declared_field(
        &self,
        path: &[String],
        o: &Declaration,
        field: &str,
    ) -> Option<&Declaration> {
        let found = self.analysis.named(path, o);
        let [ty] = found.as_slice() else {
            return None;
        };
        self.analysis.value_in(ty, field)
    }

    /// A field written as one word that is a member of the set its type
    /// declares for it is that member, even beside a value or a part of the
    /// file with the same name: `padding = none` beside the icon `none`. A
    /// name of the body goes first.
    fn member(&self, declared: &Declaration, written: &[Token], l: &Locals) -> Option<Value> {
        let words: Vec<&Token> = written.iter().filter(|t| t.kind != "newline").collect();
        let [word] = words.as_slice() else {
            return None;
        };
        if word.kind != "id" || l.get(&word.text).is_some() {
            return None;
        }
        let members = self
            .analysis
            .finite_values(declared.annotation.as_deref()?, declared)?;
        members
            .contains(&word.text)
            .then(|| Value::Name(word.text.clone()))
    }

    /// Notes a field of the given value that `part` names as it is:
    /// `r.level`, where `r` holds that value.
    /// A deeper field is named by its path, `place.x`.
    fn note_named(&mut self, part: &[Token], l: &Locals) {
        let [holder, rest @ ..] = part else {
            return;
        };
        if holder.kind != "id" || rest.is_empty() || rest.len() % 2 != 0 {
            return;
        }
        let mut path = vec![];
        for pair in rest.chunks(2) {
            if pair[0].text != "." || pair[1].kind != "id" {
                return;
            }
            path.push(pair[1].text.as_str());
        }
        let path = path.join(".");
        let given = l
            .get(&holder.text)
            .is_some_and(|v| self.given.as_ref() == Some(v));
        if given && !self.named.contains(&path) {
            self.named.push(path);
        }
    }

    /// A field of an instance, followed along `path`.
    fn field(mut value: Value, holder: &str, path: &[String]) -> R<Value> {
        let mut said = holder.to_string();
        for step in path {
            let Value::Instance {
                fields,
                name,
                children,
                ..
            } = &value
            else {
                return why(format!("{said} has no fields."));
            };
            // A field goes first; `name` and `children` are what `$name` and
            // `$children` are in a text of a destination.
            let next = match fields.iter().find(|(name, _)| name == step) {
                Some((_, next)) => next.clone(),
                None if step == "name" => Value::Text(name.clone().unwrap_or_default()),
                None if step == "children" => Value::List(children.clone()),
                None => return why(format!("{said} has no field {step}.")),
            };
            value = next;
            said = format!("{said}.{step}");
        }
        Ok(value)
    }

    /// An instance the text declares, `Card hello { tone = loud }`: the
    /// fields it writes, then those its type gives a value, then the
    /// instances written inside it.
    fn instance_of(&mut self, d: &Declaration) -> R<Value> {
        self.enter(d, false)?;
        let found = self.instance_inside(d);
        self.chain.pop();
        found
    }

    fn instance_inside(&mut self, d: &Declaration) -> R<Value> {
        let analysis = self.analysis;
        // An icon is a picture: what is inside it is drawn, not worked out.
        if crate::icon::is_icon(analysis, d) {
            return Ok(Value::Icon {
                uri: d.uri.clone(),
                path: d.path.join("."),
            });
        }
        analysis.model(&d.uri).ok_or(Stop::NotWorked)?;
        let path = d
            .annotation
            .as_deref()
            .and_then(plain_path)
            .unwrap_or_default();
        let mut fields = vec![];
        for f in analysis.values_in(d).filter(|f| f.value.is_some()) {
            let held = f.value.as_deref().unwrap_or_default();
            let value = match self.written_field(&path, d, &f.name, held, &Locals::default())? {
                Some(member) => member,
                None => match self.declaration(f) {
                    // A field that is written in a way that is not worked
                    // out yet is left open where a structure is drawn: the
                    // rest of it is written, and the render says which
                    // field. Elsewhere the value stops there.
                    Err(Stop::NotWorked) => {
                        let why = format!(
                            "{} of {} is written in a way that is not worked out yet.",
                            f.name, d.name
                        );
                        if self.home.is_none() {
                            return Err(Stop::Reason(why));
                        }
                        Value::Text(format!("{}{why}{}", OPEN[0], OPEN[1]))
                    }
                    // So is one that stops with a reason, a function with
                    // an effect say. Where it stops at a value of the file
                    // the part is worked out for each member instead.
                    Err(Stop::Reason(why)) if self.home.is_some() && !why.starts_with(MARKED) => {
                        let why = format!("{} of {}: {why}", f.name, d.name);
                        Value::Text(format!("{}{why}{}", OPEN[0], OPEN[1]))
                    }
                    other => other?,
                },
            };
            // A text the part writes itself holds the values of the file it
            // names, as its name does: `description = "All $count kept."`.
            let literal = held
                .iter()
                .filter(|t| t.kind != "newline")
                .collect::<Vec<_>>();
            let value = match (value, literal.as_slice()) {
                (Value::Text(text), [t]) if t.kind == "string" => {
                    Value::Text(self.filled_now(text, d))
                }
                (value, _) => value,
            };
            fields.push((f.name.clone(), value));
        }
        // A field the program gives for this render goes before the text.
        let at = d.path.join(".");
        for (_, field, value) in self.handed.iter().filter(|(part, _, _)| *part == at) {
            match fields.iter_mut().find(|(name, _)| name == field) {
                Some((_, held)) => *held = value.clone(),
                None => fields.push((field.clone(), value.clone())),
            }
        }
        let own: Vec<String> = fields.iter().map(|(name, _)| name.clone()).collect();
        let set = self.defaults(&path, d, &mut fields)?;
        if self.home.is_some() {
            self.left_open(d, set.as_ref(), &mut fields);
        }
        self.as_it_stands(d, set.as_ref(), &own, &mut fields);
        let mut children = vec![];
        for c in analysis.instances_in(d) {
            children.push(self.instance_of(c)?);
        }
        Ok(Value::Instance {
            ty: path.join("."),
            set,
            name: Some(self.name_now(d)?),
            fields,
            children,
        })
    }

    /// The fields the type of the part `d` gives no value and `d` does not
    /// write, where a structure is drawn: each holds why it is open (`OPEN`).
    fn left_open(&self, d: &Declaration, set: Option<&Place>, fields: &mut Vec<(String, Value)>) {
        let analysis = self.analysis;
        let Some(set) = set else {
            return;
        };
        let Some(types) = analysis.model(&set.uri) else {
            return;
        };
        let Some(ty) = types.declarations.iter().find(|t| t.start == set.start) else {
            return;
        };
        for f in analysis
            .values_in(ty)
            .filter(|f| f.value.as_ref().is_none_or(|v| v.is_empty()))
        {
            if fields.iter().all(|(name, _)| *name != f.name)
                && !crate::events::is_event(analysis, ty, &f.name)
            {
                let why = format!("{} leaves {} open.", d.name, f.name);
                fields.push((
                    f.name.clone(),
                    Value::Text(format!("{}{why}{}", OPEN[0], OPEN[1])),
                ));
            }
        }
    }

    /// The name of a part as it is said, with each `$value` of it swapped
    /// for what that value of the held file holds now.
    fn name_now(&self, d: &Declaration) -> R<String> {
        if let Some(parts) = crate::inline::parts(d) {
            return crate::inline::compose(
                parts,
                |path| crate::inline::binding(self.analysis, d, path, &self.held),
                None,
            )
            .ok_or_else(|| Stop::Reason("Cannot resolve a Label text part.".into()));
        }
        Ok(self.filled_now(crate::render::said(d), d))
    }

    /// A text of the part `d` with each `$value` of it swapped for what
    /// that value of the held file holds now.
    fn filled_now(&self, name: String, d: &Declaration) -> String {
        if !name.contains('$') || self.home.as_deref() != Some(d.uri.as_str()) {
            return name;
        }
        let mut out = String::new();
        let mut rest = name.as_str();
        while let Some(at) = rest.find('$') {
            out.push_str(&rest[..at]);
            let after = &rest[at + 1..];
            let length = after
                .char_indices()
                .find(|(i, c)| !(c.is_alphabetic() || *c == '_' || *i > 0 && c.is_ascii_digit()))
                .map_or(after.len(), |(i, _)| i);
            let word = &after[..length];
            let now = self
                .held
                .iter()
                .find(|(name, _)| name == word)
                .and_then(|(_, value)| crate::events::shown(value));
            match now {
                Some(now) => out.push_str(&now),
                None => {
                    out.push('$');
                    out.push_str(word);
                }
            }
            rest = &after[length..];
        }
        out.push_str(rest);
        out
    }

    /// The fields of a declared part as a structure that is drawn holds
    /// them: an event is the part's own
    /// (`r.press`), and a field the part does not write, whose parent names
    /// a value of the file in a field of the same name, is on when that
    /// value is the name of the part (`Tabs { selected = view }`).
    fn as_it_stands(
        &mut self,
        d: &Declaration,
        set: Option<&Place>,
        own: &[String],
        fields: &mut Vec<(String, Value)>,
    ) {
        let analysis = self.analysis;
        let (Some(set), Some(model)) = (set, analysis.model(&d.uri)) else {
            return;
        };
        let Some(types) = analysis.model(&set.uri) else {
            return;
        };
        let Some(ty) = types.declarations.iter().find(|t| t.start == set.start) else {
            return;
        };
        for f in analysis.values_in(ty) {
            let value = if crate::events::is_event(analysis, ty, &f.name) {
                let said = crate::events::block(model, d, &f.name).is_some()
                    || crate::events::bound(analysis, model, d, &f.name).is_some();
                Value::Event {
                    at: if said {
                        d.path.join(".")
                    } else {
                        String::new()
                    },
                    name: f.name.clone(),
                }
            } else if own.contains(&f.name) {
                continue;
            } else if let Some((name, it)) = crate::events::chosen_by_parent(model, d, &f.name) {
                let held = self
                    .held
                    .iter()
                    .find(|(n, _)| *n == name)
                    .map(|(_, value)| value.clone())
                    .filter(|_| self.home.as_deref() == Some(d.uri.as_str()))
                    .or_else(|| crate::events::now(&[], model, &name));
                match held {
                    Some(mark) if is_mark(&mark) => {
                        Value::Text(crate::events::marked_as(&name, Some(&it), None))
                    }
                    Some(now) => {
                        let on = crate::events::shown(&now).is_some_and(|now| now == it);
                        Value::Name(if on { "on" } else { "off" }.into())
                    }
                    None => continue,
                }
            } else {
                continue;
            };
            match fields.iter_mut().find(|(name, _)| *name == f.name) {
                Some(field) => field.1 = value,
                None => fields.push((f.name.clone(), value)),
            }
        }
    }

    // Direct constructions use the same instance, interpolation and
    // defaults as brace notation. Only UI components have a name slot.
    fn construct(
        &mut self,
        path: &[String],
        given: &[Token],
        l: &Locals,
        o: &Declaration,
        keys: &[&str],
        ui: bool,
    ) -> R<Value> {
        let ty = path.join(".");
        let inputs = comma_parts(given, false).ok_or(Stop::NotWorked)?;
        let (name, args) = match inputs.as_slice() {
            [[label], rest @ ..] if ui && label.kind == "string" => {
                let text = crate::render::text_of(label).ok_or(Stop::NotWorked)?;
                (Some(Self::joined(text, l)?.said()), rest)
            }
            all => (None, all),
        };
        let plan = crate::structure::field_inputs(keys, args)
            .map_err(|e| Stop::Reason(format!("{ty}: {e}")))?;
        let mut fields = Vec::with_capacity(plan.len());
        for (index, part) in plan {
            let key = keys[index];
            self.note_named(part, l);
            let value = match self.written_field(path, o, key, part, l)? {
                Some(member) => member,
                None => self.expression(part, l, o)?,
            };
            fields.push((key.to_owned(), value));
        }
        let set = self.defaults(path, o, &mut fields)?;
        Ok(Value::Instance {
            ty,
            set,
            name,
            fields,
            children: vec![],
        })
    }

    // Calls.

    fn call(&mut self, path: &[String], given: &[Token], l: &Locals, o: &Declaration) -> R<Value> {
        let name = path.join(".");
        // Build on a named declaration or on a local value. Keep the
        // current evaluator and its depth and step limits for user code.
        let member = path.len() > 1
            && given.is_empty()
            && path.last().is_some_and(|n| crate::artifact::entry_name(n));
        if (member || crate::artifact::entry_name(&name)) && self.analysis.named(path, o).is_empty()
        {
            let receiver = if member {
                Some(path[..path.len() - 1].to_vec())
            } else {
                plain_path(given)
            };
            if let Some(p) = &receiver {
                if let [d] = self.analysis.named(p, o).as_slice() {
                    if let Some(f) =
                        crate::artifact::builder(self.analysis, d).map_err(Stop::Reason)?
                    {
                        let input = if instance_kind(&d.kind) {
                            self.instance_of(d)?
                        } else {
                            self.declaration(d)?
                        };
                        let result = self.invoke(&f, &f.name, input)?;
                        return crate::artifact::mapped(&f, result)
                            .map(|product| product.as_value())
                            .map_err(Stop::Reason);
                    }
                    if d.kind == "value"
                        && !d
                            .annotation
                            .as_deref()
                            .and_then(plain_path)
                            .is_some_and(|ty| ty == ["Solid"])
                    {
                        let value = self.declaration(d)?;
                        if matches!(&value,Value::Instance{ty,..} if ty=="Artifact") {
                            return Ok(value);
                        }
                        return Ok(crate::artifact::literal(value).as_value());
                    } else {
                        return crate::artifact::build(self.analysis, d)
                            .map(|v| v.as_value())
                            .map_err(Stop::Reason);
                    }
                }
            }
            let input = if member {
                let first = l.get(&path[0]).ok_or(Stop::NotWorked)?;
                Self::field(first.clone(), &path[0], &path[1..path.len() - 1])?
            } else {
                self.expression(given, l, o)?
            };
            if matches!(&input, Value::Instance{ty,..} if ty=="Artifact") {
                return Ok(input);
            }
            return Ok(crate::artifact::literal(input).as_value());
        }
        // A list is a map from its places: `parts(0)` is the first.
        if let Some(held) = l.get(&path[0]) {
            let held = match path.len() {
                1 => held.clone(),
                _ => Self::field(held.clone(), &path[0], &path[1..])?,
            };
            if let Value::List(all) = held {
                return self.place(&all, &name, given, l, o);
            }
        }
        let found = self.analysis.named(path, o);
        if path.len() == 1 && l.get(&name).is_none() {
            let implicit =
                found.is_empty() && o.kind == "function" && crate::artifact::entry_name(&o.name);
            let imported =
                matches!(found.as_slice(), [d] if d.kind == "set" && d.uri == "axiom:///ui.axiom");
            if implicit || imported {
                let solid = implicit
                    && crate::solid::SHAPES.contains(&name.as_str())
                    && plain_path(&crate::flow::contract(o).output).as_deref() == Some(path);
                let keys = if solid {
                    Some(crate::solid::fields_of(&name))
                } else {
                    crate::artifact::ui_fields(&name)
                };
                if let Some(keys) = keys {
                    let names: Vec<_> = keys.iter().map(String::as_str).collect();
                    return self.construct(path, given, l, o, &names, !solid);
                }
            }
        }
        if found.is_empty() && name == "quotient" {
            let parts = comma_parts(given, false).ok_or(Stop::NotWorked)?;
            let [a, b] = parts.as_slice() else {
                return why("quotient takes two integers.".into());
            };
            let a = Self::number(&self.expression(a, l, o)?)?;
            let b = Self::number(&self.expression(b, l, o)?)?;
            if b == 0.0 {
                return why("Division by zero.".into());
            }
            if a.fract() != 0.0 || b.fract() != 0.0 {
                return Err(Stop::NotWorked);
            }
            let answer = crate::body_reader::small_quotient(a as i64, b as i64);
            if answer == 9007199254740992 {
                return Err(Stop::NotWorked);
            }
            return Ok(Value::Number(answer as f64));
        }
        // `floor(x)` and `round(x)` are built in, unless a function of that
        // name is declared. `round` takes a half
        // up, as generated code does.
        if found.is_empty() && ["floor", "round"].contains(&name.as_str()) {
            let Value::Number(x) = self.expression(given, l, o)? else {
                return why(format!("{name} takes a number."));
            };
            return Ok(Value::Number(if name == "floor" {
                x.floor()
            } else {
                (x + 0.5).floor()
            }));
        }
        // `count(parts)`: how many parts a list has, unless a function of
        // that name is declared.
        if found.is_empty() && name == "count" {
            let Value::List(all) = self.expression(given, l, o)? else {
                return why("count takes a list.".into());
            };
            return Ok(Value::Number(all.len() as f64));
        }
        let functions: Vec<_> = found.iter().filter(|d| d.kind == "function").collect();
        let f = match (functions.as_slice(), found.is_empty()) {
            ([f], _) => (*f).clone(),
            ([], true) => return why(format!("{name} is not known here.")),
            ([], false) => return why(format!("{name} is not a function.")),
            _ => return why(format!("{name} names more than one function.")),
        };
        let parts = comma_parts(given, false).ok_or(Stop::NotWorked)?;
        let domains = Self::inputs(&f, &name, parts.len())?;
        let mut values = Vec::with_capacity(parts.len());
        for part in parts {
            values.push(self.expression(part, l, o)?);
        }
        self.apply(&f, &name, &domains, values)
    }

    /// A malformed or effectful call must not force even its first argument.
    fn inputs<'f>(f: &'f Declaration, name: &str, given: usize) -> R<Vec<&'f [Token]>> {
        use crate::body_reader::{call_shape, CallShape::*};
        let Some(contract) = f.annotation.as_deref().and_then(contract_parts) else {
            return Err(Stop::NotWorked);
        };
        let domains = input_parts(contract.input).ok_or(Stop::NotWorked)?;
        let effects = contract.effects.map(texts);
        let pure = matches!(effects.as_deref(), Some(["{", "}"]));
        let expected = domains.len();
        match call_shape(expected as i64, given as i64, pure) {
            ReadyCall => Ok(domains),
            UnsupportedCall => Err(Stop::NotWorked),
            WrongArity if given == 0 => why(format!("{name} is given no value.")),
            WrongArity if expected == 1 => why(format!(
                "{name} is given {given} values; a function takes one."
            )),
            WrongArity => why(format!(
                "{name} takes {expected} arguments and is given {given}."
            )),
            BlockedCall => match effects {
                Some(other) => why(format!(
                    "{name} has effects ({}) and is not run.",
                    other.join(" ")
                )),
                None => why(format!(
                    "{name} does not say its effects; only a function with `! {{}}` is worked out."
                )),
            },
        }
    }

    fn invoke(&mut self, f: &Declaration, name: &str, value: Value) -> R<Value> {
        self.apply(f, name, &Self::inputs(f, name, 1)?, vec![value])
    }

    fn apply(
        &mut self,
        f: &Declaration,
        name: &str,
        domains: &[&[Token]],
        values: Vec<Value>,
    ) -> R<Value> {
        self.enter(f, true)?;
        let found = self.function(f, name, domains, values);
        self.chain.pop();
        found
    }

    /// The tokens of the body of `f`, with the ends of its lines.
    fn body(&self, f: &Declaration) -> Option<Vec<Token>> {
        let value = f.value.as_deref()?;
        Some(between(self.analysis.model(&f.uri)?, value).to_vec())
    }

    fn function(
        &mut self,
        f: &Declaration,
        name: &str,
        domains: &[&[Token]],
        values: Vec<Value>,
    ) -> R<Value> {
        let Some(body) = self.body(f).filter(|b| !b.is_empty()) else {
            return why(format!("{name} has nothing behind it."));
        };
        if body[0].text != "{" || closing(&body, 0) != Some(body.len() - 1) {
            return Err(Stop::NotWorked);
        }
        if values.iter().any(is_mark) {
            return marked("no case is chosen by it here");
        }
        let cases = arms(&body[1..body.len() - 1], true).ok_or(Stop::NotWorked)?;
        let (case, mut locals) = self.select_case(f, name, domains, values, &cases)?;
        let action = if case.block {
            let Some(result) = self.statements(case.action, &mut locals, f)? else {
                return why(format!("A case of {name} ends without `return`."));
            };
            if self.chain.len() == 1 {
                self.note_named(result, &locals);
            }
            result
        } else {
            case.action
        };
        if let Some(member) = self.member_given(action, &locals, f) {
            return Ok(member);
        }
        self.expression(action, &locals, f)
    }

    fn select_case<'s, 't>(
        &mut self,
        f: &Declaration,
        name: &str,
        domains: &[&[Token]],
        values: Vec<Value>,
        cases: &'s [Arm<'t>],
    ) -> R<(&'s Arm<'t>, Locals)> {
        use crate::body_reader::{input_choice, InputChoice::*};
        let first = cases.first().ok_or(Stop::NotWorked)?;
        let pattern = first.pattern;
        let at = seek(pattern, 0, "in", false);
        let explicit = at < pattern.len();
        let n = domains.len();
        let params = short_parameters(&pattern[..at], n);
        let listed = !explicit && self.analysis.input_labels(&params, domains, f);
        Ok(
            match input_choice(n as i64, cases.len() as i64, explicit, listed) {
                BindInputs => {
                    if params.len() != n {
                        return Err(Stop::NotWorked);
                    }
                    if explicit {
                        let types = input_parts(&pattern[at + 1..]).ok_or(Stop::NotWorked)?;
                        if types.len() != n {
                            return Err(Stop::NotWorked);
                        }
                        for ((value, ty), domain) in values.iter().zip(types).zip(domains) {
                            if !self.inside(value, ty, domain, f)? {
                                return why(format!(
                                    "{} matches no case of {name}.",
                                    value.written()
                                ));
                            }
                        }
                    }
                    let mut frame = HashMap::new();
                    for (param, value) in params.into_iter().zip(values) {
                        if frame.insert(param, (value, false)).is_some() {
                            return Err(Stop::NotWorked);
                        }
                    }
                    (
                        first,
                        Locals {
                            frames: vec![frame],
                        },
                    )
                }
                ChooseValue => {
                    let value = &values[0];
                    let mut selected = None;
                    for case in cases {
                        if let Some(bound) = self.matches(case.pattern, value, domains[0], f)? {
                            selected = Some((case, Locals::with(bound, value.clone())));
                            break;
                        }
                    }
                    let Some(selected) = selected else {
                        return why(format!("{} matches no case of {name}.", value.written()));
                    };
                    selected
                }
                ChooseProduct => {
                    let row = self.product_row(f, domains, &values, cases)?;
                    (cases.get(row).ok_or(Stop::NotWorked)?, Locals::default())
                }
            },
        )
    }

    /// Resolve each column against its own domain. The Axiom reader checks
    /// the complete table and returns an action index or declines it.
    fn product_row(
        &self,
        f: &Declaration,
        domains: &[&[Token]],
        values: &[Value],
        cases: &[Arm<'_>],
    ) -> R<usize> {
        use crate::structure::{table_columns, table_labels};
        let columns = table_columns(self.analysis, f, domains).ok_or(Stop::NotWorked)?;
        let labels = table_labels(cases).ok_or(Stop::NotWorked)?;
        let input = values.iter().map(Value::written).collect();
        usize::try_from(crate::body_reader::choose_tuple(columns, labels, input))
            .map_err(|_| Stop::NotWorked)
    }

    /// Whether `value` takes a case: `None` when not, and the name it binds.
    fn matches(
        &mut self,
        pattern: &[Token],
        value: &Value,
        domain: &[Token],
        o: &Declaration,
    ) -> R<Option<Option<String>>> {
        if is_mark(value) {
            return marked("no case is chosen by it here");
        }
        let pattern: Vec<Token> = pattern
            .iter()
            .filter(|t| t.kind != "newline")
            .cloned()
            .collect();
        if let [bind, word, set @ ..] = pattern.as_slice() {
            if word.text == "in" && bind.kind == "id" {
                let inside = self.inside(value, set, domain, o)?;
                return Ok(inside.then(|| Some(bind.text.clone())));
            }
        }
        if texts(&pattern) == ["_"] {
            return Ok(Some(None));
        }
        let case = self.expression(&pattern, &Locals::default(), o)?;
        Ok(case.same(value).then_some(None))
    }

    /// Whether a value is in the set the words say.
    fn inside(
        &mut self,
        value: &Value,
        set: &[Token],
        domain: &[Token],
        o: &Declaration,
    ) -> R<bool> {
        let words = texts(set);
        // The value given to a function is taken to be of its input.
        if !domain.is_empty() && words == texts(domain) {
            return Ok(true);
        }
        let whole = |x: f64| x == x.trunc();
        let builtin = match (words.as_slice(), value) {
            (["Number" | "ℝ" | "ℚ"], v) => Some(matches!(v, Value::Number(_))),
            (["Integer" | "ℤ"], v) => Some(matches!(v, Value::Number(x) if whole(*x))),
            (["Natural" | "ℕ"], v) => {
                Some(matches!(v, Value::Number(x) if whole(*x) && *x >= 0.0))
            }
            (["Text" | "String"], v) => Some(matches!(v, Value::Text(_))),
            (["Bool"], v) => Some(v.truth().is_some()),
            _ => None,
        };
        if let Some(inside) = builtin {
            return Ok(inside);
        }
        if let Some(members) = self.analysis.finite_values(set, o) {
            return Ok(members.contains(&value.written()) || members.contains(&value.said()));
        }
        if let Some(bounds) = self.analysis.bounds(set, o) {
            let Value::Number(x) = value else {
                return Ok(false);
            };
            if let Some(inside) = within(&bounds, *x) {
                return Ok(inside);
            }
        }
        why(format!(
            "Cannot tell whether {} is in {}.",
            value.written(),
            words.join(" ")
        ))
    }

    // Keep the remaining lines and loop cursors off the host call stack.
    // A return keeps the visible frames and drops every pending command.
    fn statements<'t>(
        &mut self,
        t: &'t [Token],
        l: &mut Locals,
        o: &Declaration,
    ) -> R<Option<&'t [Token]>> {
        use crate::body_reader::StatementForm::*;
        use Pending::*;
        let mut pending = vec![];
        enter_block(&mut pending, l, t, None);
        while let Some(item) = pending.pop() {
            match item {
                Leave => {
                    l.frames.pop();
                }
                Repeat(test, body) => {
                    self.step()?;
                    if Self::truth(&self.expression(test, l, o)?)? {
                        pending.push(Repeat(test, body));
                        enter_block(&mut pending, l, body, None);
                    }
                }
                Visit(name, mut items, body) => {
                    if let Some(item) = items.next() {
                        self.step()?;
                        pending.push(Visit(name, items, body));
                        enter_block(&mut pending, l, body, Some((name.to_owned(), item)));
                    }
                }
                Lines([]) => {}
                Lines(line) => {
                    let plan = statement_window(line);
                    let until = plan.until as usize;
                    if plan.form != SkipLine {
                        self.step()?;
                    }
                    match plan.form {
                        BranchLine => {
                            let (selected, next) = self.selected(line, 0, l, o)?;
                            pending.push(Lines(&line[next..]));
                            if let Some(body) = selected {
                                enter_block(&mut pending, l, body, None);
                            }
                        }
                        WhileLine => {
                            let part = control(line, 0).ok_or(Stop::NotWorked)?;
                            pending.push(Lines(&line[part.next..]));
                            pending
                                .push(Repeat(part.condition.ok_or(Stop::NotWorked)?, part.inside));
                        }
                        ForLine => {
                            let round = loop_parts(line, 0).ok_or(Stop::NotWorked)?;
                            pending.push(Lines(&line[round.next..]));
                            pending.push(Visit(
                                round.item,
                                self.iterations(round.over, l, o)?,
                                round.inside,
                            ));
                        }
                        MatchLine => self.choose(line, l, o, &mut pending)?,
                        EachLine => return why("A `each` loop is not worked out yet.".into()),
                        InvalidLine => return Err(Stop::NotWorked),
                        ReturnLine => return Ok(Some(&line[plan.value as usize..until])),
                        SkipLine | PassLine => pending.push(Lines(&line[until..])),
                        BindLet | BindVar | AssignLine | ExpressionLine => {
                            let v = self.expression(&line[plan.value as usize..until], l, o)?;
                            if plan.form == AssignLine {
                                l.update(&line[0].text, v)?;
                            } else if plan.form != ExpressionLine {
                                l.bind(&line[1].text, v, plan.form == BindVar);
                            }
                            pending.push(Lines(&line[until..]));
                        }
                    }
                }
            }
        }
        Ok(None)
    }

    fn selected<'t>(
        &mut self,
        t: &'t [Token],
        at: usize,
        l: &Locals,
        o: &Declaration,
    ) -> R<(Option<&'t [Token]>, usize)> {
        let (arms, next) = branches(t, at).ok_or(Stop::NotWorked)?;
        for arm in arms {
            if let Some(test) = arm.condition {
                if !Self::truth(&self.expression(test, l, o)?)? {
                    continue;
                }
            }
            return Ok((Some(arm.inside), next));
        }
        Ok((None, next))
    }

    /// `match subject: Domain { case => action … }`.
    fn choose<'t>(
        &mut self,
        t: &'t [Token],
        l: &mut Locals,
        o: &Declaration,
        pending: &mut Vec<Pending<'t>>,
    ) -> R<()> {
        let (colon, open, close) = selection(t, 0).ok_or(Stop::NotWorked)?;
        let domain = &t[colon + 1..open];
        let subject = self.expression(&t[1..colon], l, o)?;
        for case in arms(&t[open + 1..close], true).ok_or(Stop::NotWorked)? {
            if let Some(bound) = self.matches(case.pattern, &subject, domain, o)? {
                pending.push(Pending::Lines(&t[close + 1..]));
                enter_block(pending, l, case.action, bound.map(|name| (name, subject)));
                return Ok(());
            }
        }
        why(format!(
            "{} matches no case of the match on {}.",
            subject.written(),
            source(&t[1..colon])
        ))
    }
}

/// Whether a number is in a set of numbers, when the bounds can tell.
fn within(b: &Bounds, x: f64) -> Option<bool> {
    if b.low.is_some_and(|low| x < low) || b.high.is_some_and(|high| x > high) {
        return Some(false);
    }
    if let Some(step) = b.step {
        if step <= 0.0 {
            return None;
        }
        let k = (x - b.from) / step;
        if (k - k.round()).abs() > 1e-9 {
            return Some(false);
        }
    }
    if b.gaps {
        return None;
    }
    Some(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;

    fn worked(text: &str, name: &str) -> Outcome {
        let model = parse_source(Source {
            uri: "file:///w.axiom".into(),
            text: text.into(),
            group: None,
        });
        let analysis = analyze_documents(vec![model]);
        let d = analysis
            .model("file:///w.axiom")
            .unwrap()
            .declarations
            .iter()
            .find(|d| d.name == name && d.kind == "value")
            .unwrap()
            .clone();
        work_out(&analysis, &d)
    }

    fn number(x: f64) -> Outcome {
        Outcome::Worked(Value::Number(x))
    }

    fn name(n: &str) -> Outcome {
        Outcome::Worked(Value::Name(n.into()))
    }

    fn stopped(text: &str) -> Outcome {
        Outcome::Stopped(text.into())
    }

    #[test]
    fn arithmetic_over_numbers_and_names_is_worked_out() {
        assert_eq!(worked("x = 1 + 2 * 3\n", "x"), number(7.0));
        assert_eq!(worked("x = (1 + 2) * 3\n", "x"), number(9.0));
        assert_eq!(worked("x = -(4 - 10) / 4\n", "x"), number(1.5));
        assert_eq!(worked("a = 40\nb = a + 2\nx = b * 2\n", "x"), number(84.0));
        assert_eq!(
            worked("Box {\n    w = 3\n}\nx = Box.w * 2\n", "x"),
            number(6.0)
        );
        assert_eq!(
            worked("x = \"a\" + \"b\"\n", "x"),
            Outcome::Worked(Value::Text("ab".into()))
        );
        assert_eq!(said(0.1 + 0.2), "0.3");
        assert_eq!(said(-0.0), "0");
        assert_eq!(said(2.5e-7), "0.00000025");
    }

    #[test]
    fn skipped_operands_never_enter_a_call_or_force_a_name() {
        let run = |term: &str| {
            worked(
                &format!("read: Integer -> Bool ! {{Storage}}\ncyclic = cyclic\nx = {term}\n"),
                "x",
            )
        };
        for expr in [
            "true or read(1)",
            "true or cyclic",
            "false and read(1) or true",
            "true or 1 % 0 == 0 and read(1)",
        ] {
            assert_eq!(run(expr), Outcome::Worked(Value::Truth(true)), "{expr}");
        }
        assert_eq!(
            run("false or read(1)"),
            stopped("read has effects ({ Storage }) and is not run.")
        );
        assert_eq!(
            run("true and cyclic"),
            stopped("cyclic needs its own value.")
        );
        assert_eq!(run("not 0 == 1"), stopped("0 is not true or false."));
        assert_eq!(
            run("false and (true or 1 / 0 == 2)"),
            Outcome::Worked(Value::Truth(false))
        );
        assert_eq!(
            run("false and true or 1 / 0 == 2"),
            stopped("Division by zero.")
        );
    }

    #[test]
    fn expression_storage_depends_on_nesting_and_rank() {
        let run = |term: &str| worked(&format!("x = {term}\n"), "x");
        assert_eq!(run(&("-".repeat(4096) + "1")), number(1.0));
        assert_eq!(run(&("1 - ".repeat(3000) + "1")), number(-2999.0));
        let nested = |n| "(".repeat(n) + "1" + &")".repeat(n);
        assert_eq!(run(&nested(DEPTH)), number(1.0));
        assert_eq!(
            run(&nested(DEPTH + 1)),
            stopped(&format!("Not reached: more than {DEPTH} expressions deep."))
        );
        for op in Op::ALL {
            let text = match op {
                Op::AndAlso => String::from("and"),
                Op::OrElse => String::from("or"),
                _ => crate::body_reader::infix_text(op, false),
            };
            let tokens = crate::syntax::tokenize(&text).tokens;
            assert_eq!(infix(&tokens[0]), Some(op));
            assert!((1..=5).contains(&op.binding()));
        }
    }

    #[test]
    fn the_editor_works_out_only_exact_whole_remainders() {
        for (term, value) in [
            ("-9 % -4", 3.0),
            ("9 % -4", 1.0),
            ("-6 % 3", 0.0),
            ("-1 % 9007199254740991", 9007199254740990.0),
        ] {
            assert_eq!(worked(&format!("x = {term}\n"), "x"), number(value));
        }
        for term in ["9007199254740992 % 3", "2 % 1.5", "1.5 % 2"] {
            assert_eq!(worked(&format!("x = {term}\n"), "x"), Outcome::NotWorked);
        }
    }

    #[test]
    fn integer_quotient_truncates_without_changing_real_division() {
        assert_eq!(worked("x = quotient(-7, 3)\n", "x"), number(-2.0));
        assert_eq!(
            worked("x = quotient(17, quotient(-7, 2))\n", "x"),
            number(-5.0)
        );
        assert_eq!(worked("x = 7 / 2\n", "x"), number(3.5));
        assert_eq!(
            worked(
                "quotient: Integer -> Integer ! {} = { n in Integer => n + 1 }\nx = quotient(3)\n",
                "x"
            ),
            number(4.0)
        );
    }
    #[test]
    fn floor_and_round_are_built_in_as_generated_code_has_them() {
        assert_eq!(worked("x = floor(7 / 2)\n", "x"), number(3.0));
        assert_eq!(worked("x = floor(-0.5)\n", "x"), number(-1.0));
        assert_eq!(worked("x = round(2.5)\n", "x"), number(3.0));
        // A half goes up, also below zero, as `Math.round` does.
        assert_eq!(worked("x = round(-2.5)\n", "x"), number(-2.0));
        // A function of that name that is declared is the one called.
        assert_eq!(
            worked(
                "floor: Number -> Number ! {} = {\n    n in Number => n + 1\n}\nx = floor(2)\n",
                "x"
            ),
            number(3.0)
        );
    }

    #[test]
    fn what_is_not_worked_out_is_left_and_what_is_not_reached_says_why() {
        assert_eq!(worked("x = 1 +\n", "x"), Outcome::NotWorked);
        assert_eq!(worked("x = latex\"a\"\n", "x"), Outcome::NotWorked);
        let Outcome::Worked(list) = worked("x = [1, \"b\", 1 + 2]\n", "x") else {
            panic!("a list is worked out");
        };
        assert_eq!(list.said(), "[1, \"b\", 3]");
        assert_eq!(
            worked("x = 1 / (2 - 2)\n", "x"),
            stopped("Division by zero.")
        );
        assert_eq!(worked("x = y + 1\n", "x"), stopped("y is not a number."));
        assert_eq!(worked("x = f(2)\n", "x"), stopped("f is not known here."));
        assert_eq!(
            worked("t = \"a\"\nx = t * 2\n", "x"),
            stopped("\"a\" is not a number.")
        );
        assert_eq!(
            worked("a = b + 1\nb = a + 1\nx = a\n", "x"),
            stopped("a needs its own value.")
        );
        let deep: String = (0..70)
            .map(|i| format!("v{} = v{} + 1\n", i, i + 1))
            .collect::<String>()
            + "v70 = 0\n";
        assert_eq!(
            worked(&deep, "v0"),
            stopped(&format!(
                "Not reached: more than {DEPTH} names and calls deep."
            ))
        );
        let long = format!("x = {}1\n", "1 + ".repeat(STEPS));
        assert_eq!(
            worked(&long, "x"),
            stopped(&format!("Not reached within {STEPS} steps."))
        );
    }

    #[test]
    fn a_bare_case_continues_only_while_waiting_for_an_operand() {
        let run = |action: &str| {
            let source = format!("T = {{a, b}}\nf: T -> Integer ! {{}} = {{\n    a => {action}\n    b => 3\n}}\nx = f(a)\ny = f(b)\n");
            (worked(&source, "x"), worked(&source, "y"))
        };
        for action in [
            "1 + 2 * 4",
            "\n        1 +\n        2 *\n\n        4",
            "1 +\n (2 * 4)",
        ] {
            assert_eq!(run(action), (number(9.0), number(3.0)), "{action}");
        }
        for action in ["1\n2", "1 +; 2", ""] {
            assert_eq!(run(action).0, Outcome::NotWorked, "{action}");
        }
        assert_eq!(run("1 +").1, number(3.0));
    }

    #[test]
    fn a_selected_case_requires_a_complete_sequence() {
        let run = |cases: &str| {
            worked(
                &format!("T = {{a,b}}\nf: T -> T ! {{}} = {{ {cases} }}\nx = f(a)\n"),
                "x",
            )
        };
        assert_eq!(run("a => b"), name("b"));
        assert_eq!(run("a => { return b }\nb => a"), name("b"));
        for cases in ["a => b\nbad\nb => a", "a => b\nb =>", "a => b\n=> a"] {
            assert_eq!(run(cases), Outcome::NotWorked, "{cases}");
        }
    }

    #[test]
    fn a_function_without_effects_is_worked_out_by_its_cases() {
        let sheet = "Grade = {a, b, c, d}\nclassify: Grade -> {pass, fail} ! {} = {\n    a => pass\n    g in Grade => {\n        if g == d {\n            return fail\n        } else if g == c {\n            return pass\n        }\n        return pass\n    }\n}\nr = classify(c)\ns = classify(d)\nt = classify(a)\n";
        assert_eq!(worked(sheet, "r"), name("pass"));
        assert_eq!(worked(sheet, "s"), name("fail"));
        assert_eq!(worked(sheet, "t"), name("pass"));
        let clamp = "clamp: Integer -> Natural ! {} = {\n    count in Integer => {\n        if count < 0 {\n            return 0\n        } else {\n            return count\n        }\n    }\n}\nx = clamp(-4)\ny = clamp(3) + 1\nz = clamp(1.5)\n";
        assert_eq!(worked(clamp, "x"), number(0.0));
        assert_eq!(worked(clamp, "y"), number(4.0));
        // The input is taken to be of its domain; the case is the same words.
        assert_eq!(worked(clamp, "z"), number(1.5));
    }

    #[test]
    fn locals_loops_matches_and_recursion_are_worked_out() {
        let text = "sumTo: Natural -> Natural ! {} = {\n    n in Natural => {\n        var total = 0\n        var i = 1\n        while i <= n {\n            total = total + i\n            i = i + 1\n        }\n        return total\n    }\n}\nfact: Natural -> Natural ! {} = {\n    0 => 1\n    n in Natural => n * fact(n - 1)\n}\nweather: {dry, wet} -> {walk, indoor} ! {} = {\n    day in {dry, wet} => {\n        let doubled = 2\n        match day: {dry, wet} {\n            wet => return indoor\n            dry => pass\n        }\n        return walk\n    }\n}\na = sumTo(10)\nb = fact(5)\nc = weather(wet)\nd = weather(dry)\n";
        assert_eq!(worked(text, "a"), number(55.0));
        assert_eq!(worked(text, "b"), number(120.0));
        assert_eq!(worked(text, "c"), name("indoor"));
        assert_eq!(worked(text, "d"), name("walk"));
    }

    #[test]
    fn a_range_freezes_the_three_operands_and_visits_only_reachable_values() {
        let cases = include_str!("../../../compiler/order-sample.ax");
        for (last, sum) in [(-1, 0), (0, 0), (1, 1), (5, 9), (6, 9), (7, 16)] {
            let source = format!("{cases}\nx = frozen({last})\n");
            assert_eq!(worked(&source, "x"), number(sum.into()));
        }
        let test = |range: &str, body: &str| {
            let source = format!("f: Integer -> Integer ! {{}} = {{ n in Integer => {{\nvar sum = 0; for i in {range} {{ {body} }}; return sum\n}} }}\nx = f(3)\n");
            worked(&source, "x")
        };
        let inc = "sum = sum + 1";
        assert_eq!(test("-3..n by 2", inc), number(4.0));
        assert_eq!(test("0..(n + 1) by n", "sum = sum + i"), number(3.0));
        assert_eq!(
            test("9007199254740990..9007199254740991 by 2", inc),
            number(1.0)
        );
        assert_eq!(
            test(
                "-9007199254740991..9007199254740991 by 9007199254740991",
                inc
            ),
            number(3.0)
        );
        assert_eq!(test("1..9007199254740991", "return i"), number(1.0));
        assert_eq!(test("4..n", "return 1 / 0"), number(0.0));
        for range in ["4..n by 0", "4..n by -1", "1..2 by 0"] {
            assert_eq!(
                test(range, inc),
                stopped("The range step must be positive.")
            );
        }
        for range in ["0.5..2", "2..3.5", "2..3 by 1.5", "2..9007199254740992"] {
            assert_eq!(
                test(range, inc),
                stopped("A range needs exact whole numbers.")
            );
        }
        for range in ["1. .3", "1..", "..3", "1..3 by", "1..3 by 1 by 2"] {
            assert!(!matches!(test(range, inc), Outcome::Worked(_)), "{range}");
        }
        assert_eq!(
            test("1..9007199254740991", "pass"),
            stopped("Not reached within 100000 steps.")
        );
    }

    #[test]
    fn a_conditional_chain_checks_all_braces_and_skips_unneeded_tests() {
        let value = |body: &str| {
            let source = format!("f: Integer -> Integer ! {{}} = {{ n in Integer => {{\n{body}\nreturn 0\n}} }}\nx = f(3)\n");
            worked(&source, "x")
        };
        let repeated = "else if false { return 7 }\n".repeat(2048);
        for (condition, expected) in [("true", 4.0), ("false", 5.0)] {
            let chain = format!("if {condition} {{ return 4 }}\n{repeated}else {{ return 5 }}");
            assert_eq!(value(&chain), number(expected));
        }
        assert_eq!(
            value("if true { return 6 } else if 1 / 0 > 0 { return 7 }"),
            number(6.0)
        );
        assert_eq!(
            value("if true { return 6 } else if false"),
            Outcome::NotWorked
        );
        assert_eq!(
            value("var sum = 0; for i in 1..3 { for j in 1..i { sum = sum + j } }; return sum"),
            number(10.0)
        );
    }

    #[test]
    fn a_function_with_effects_or_without_a_body_is_not_run() {
        let text = "save: Text -> {saved} ! {Storage} = {\n    t in Text => saved\n}\nopen: Text -> Text\nquiet: Text -> Text ! {}\nnone: Number -> Number ! {} = {\n    1 => 2\n}\nx = save(\"a\")\ny = open(\"a\")\nz = quiet(\"a\")\nw = none(5)\nv = quiet(\"a\", \"b\")\n";
        assert_eq!(
            worked(text, "x"),
            stopped("save has effects ({ Storage }) and is not run.")
        );
        assert_eq!(
            worked(text, "y"),
            stopped("open does not say its effects; only a function with `! {}` is worked out.")
        );
        assert_eq!(worked(text, "z"), stopped("quiet has nothing behind it."));
        assert_eq!(worked(text, "w"), stopped("5 matches no case of none."));
        assert_eq!(
            worked(text, "v"),
            stopped("quiet is given 2 values; a function takes one.")
        );
        let forever =
            "spin: Number -> Number ! {} = {\n    n in Number => spin(n)\n}\nx = spin(1)\n";
        assert_eq!(
            worked(forever, "x"),
            stopped(&format!(
                "Not reached: more than {DEPTH} names and calls deep."
            ))
        );
        let looping = "spin: Number -> Number ! {} = {\n    n in Number => {\n        var i = 0\n        while i >= 0 {\n            i = i + 1\n        }\n        return i\n    }\n}\nx = spin(1)\n";
        assert_eq!(
            worked(looping, "x"),
            stopped(&format!("Not reached within {STEPS} steps."))
        );
    }

    #[test]
    fn products_bind_once_and_preserve_the_callers_scope() {
        let defs = r#"
add: (Integer, Integer) -> Integer ! {} = { (x, y) => x + y }
subtract: (Integer, Integer) -> Integer ! {} = { (x, y) in (Integer, Integer) => x - y }
pick: (List(Integer), Integer) -> Integer ! {} = { (xs, i) => xs(i) }
twice: Integer -> Integer ! {} = { n => n * 2 }
six: (Integer,Integer,Integer,Integer,Integer,Integer) -> Integer ! {} = {
    (a,b,c,d,e,f) => a + b * c + d * e + f
}
outer: Integer -> Integer ! {} = { x => subtract(add(x, 1), x) }
total: (Integer, Integer) -> Integer ! {} = {
    (n, a) => { if n == 0 { return a }; return total(n - 1, a + n) }
}
"#;
        for (expr, expected) in [
            ("outer(7)", 1.0),
            ("subtract(10, subtract(6, 1))", 5.0),
            ("twice(add(2, 4))", 12.0),
            ("pick([1, add(1, 2), 4,], 1)", 3.0),
            ("six(1, 2, 3, 4, 5, 6)", 33.0),
            ("total(10, 0)", 55.0),
        ] {
            assert_eq!(
                worked(&format!("{defs}v = {expr}\n"), "v"),
                number(expected),
                "{expr}"
            );
        }
        let run = |s| worked(&format!("{defs}v = {s}\n"), "v");
        for expr in [
            "add(1,)",
            "add(,2)",
            "add(1,,2)",
            "twice(2,)",
            "pick([1,,2],0)",
        ] {
            assert_eq!(run(expr), Outcome::NotWorked, "{expr}");
        }
        assert_eq!(run("add(1/0, unknown())"), stopped("Division by zero."));
        assert_eq!(
            run("add(unknown(), 1/0)"),
            stopped("unknown is not known here.")
        );
        assert_eq!(
            run("add(1/0, 2, 3)"),
            stopped("add takes 2 arguments and is given 3.")
        );
        assert_eq!(
            run("true or add(1/0, 2) == 0"),
            Outcome::Worked(Value::Truth(true))
        );
        assert!(matches!(run("total(100, 0)"), Outcome::Stopped(_)));
        let effects =
            "write: (Number,Number) -> Number ! {Storage} = { (a,b) => 1 }\nv = write(1/0, 0)\n";
        assert_eq!(
            worked(effects, "v"),
            stopped("write has effects ({ Storage }) and is not run.")
        );
        let bad = "bad: (Integer,Integer) -> Integer ! {} = { (x,x) => x }\nv = bad(1,2)\n";
        assert_eq!(worked(bad, "v"), Outcome::NotWorked);
    }

    #[test]
    fn a_return_keeps_visible_locals_and_discards_pending_work() {
        let body = r#"
f: (Integer, Bool) -> Integer ! {} = {
    (n, take) => {
        var sum = 0
        for i in 1..n {
            let saved = sum
            sum = sum + i
            match take: Bool {
                true => { if i == 3 { return saved + i } }
                false => pass
            }
        }
        return sum
    }
}
x = f(7, true)
y = f(7, false)
"#;
        assert_eq!(worked(body, "x"), number(6.0));
        assert_eq!(worked(body, "y"), number(28.0));
        let recurse = "countDown: (Integer, Integer) -> Integer ! {} = { (n, total) => { if n == 0 { return total }; return countDown(n-1, total+1) } }";
        let count = |n| worked(&format!("{recurse}\nx = countDown({n}, 0)\n"), "x");
        assert_eq!(count(DEPTH - 2), number((DEPTH - 2) as f64));
        assert_eq!(
            count(DEPTH - 1),
            stopped(&format!(
                "Not reached: more than {DEPTH} names and calls deep."
            ))
        );
        let inside = format!("{}return i{}", "if true { ".repeat(256), " }".repeat(256));
        let deep = format!("f: Integer -> Integer ! {{}} = {{ n => {{ for i in 1..n {{ {inside} }}; return 0 }} }}\nx = f(2)\n");
        assert_eq!(worked(&deep, "x"), number(1.0));
    }

    #[test]
    fn products_validate_the_entire_table_before_running_one_action() {
        let text = include_str!("../../../compiler/browser/fares.ax");
        for (ticket, values) in [("single", [3, 5]), ("group", [8, 12]), ("day", [14, 21])] {
            for (zone, price) in ["local", "outer"].into_iter().zip(values) {
                let example = format!("{text}\nv = fare({ticket}, {zone})\n");
                assert_eq!(worked(&example, "v"), number(price as f64));
            }
        }
        let sample = format!("{text}\nv = main(0)\n");
        assert_eq!(
            worked(&sample.replace("=> 21", "=> 1 / 0"), "v"),
            number(12.0)
        );
        for bad in [
            "(day, local)",
            "(day, missing)",
            "(day)",
            "(day,)",
            "day, outer",
        ] {
            assert_eq!(
                worked(&sample.replace("(day, outer)", bad), "v"),
                Outcome::NotWorked,
                "{bad}"
            );
        }
        assert_eq!(
            worked(&sample.replace("(day, outer) => 21", ""), "v"),
            Outcome::NotWorked
        );
        let bools = r#"
code: (Bool, Bool) -> Integer ! {} = {
    (true, true) => 4
    (false, true) => 2
    (false, false) => 1
    (true, false) => { return 3 }
}
v = code(true, false)
"#;
        assert_eq!(worked(bools, "v"), number(3.0));
        let binder = r#"
A = {on, off}
B = {left, right}
explicit: (A, B) -> B ! {} = { (on, left) in (A, B) => left }
partial: (A, B) -> B ! {} = { (on, other) => other }
v = explicit(off, right)
w = partial(off, right)
"#;
        assert_eq!(worked(binder, "v"), name("right"));
        assert_eq!(worked(binder, "w"), name("right"));
    }

    #[test]
    fn mixed_radix_selection_checks_bounds_and_is_independent_of_row_order() {
        use crate::body_reader::{product_digits, product_ordinal, product_size, select_product};
        fn product_choice(widths: Vec<i64>, digits: Vec<i64>) -> i64 {
            let mut rows = digits
                .chunks(widths.len())
                .map(|row| product_ordinal(widths.clone(), row.to_vec()));
            select_product(
                product_size(widths.clone()),
                rows.next().unwrap_or(-1),
                rows.collect(),
            )
        }
        for (a, b) in [(1, 1), (1, 62), (2, 31), (3, 7), (31, 2), (62, 1), (7, 9)] {
            let rows: Vec<_> = (0..a)
                .flat_map(|x| (0..b).map(move |y| [x, y]))
                .rev()
                .collect();
            for (row, wanted) in rows.iter().enumerate() {
                let table = wanted
                    .iter()
                    .chain(rows.iter().flatten())
                    .copied()
                    .collect();
                let result = if rows.len() > 62 { -1 } else { row as i64 };
                assert_eq!(product_choice(vec![a, b], table), result);
                if result >= 0 {
                    let index = product_ordinal(vec![a, b], wanted.to_vec());
                    assert_eq!(product_digits(vec![a, b], index), *wanted);
                }
            }
        }
        for digits in [
            vec![0, 0, 0, 0, 0, 0],
            vec![0, 0, 0, 0, 0, 2],
            vec![0, -1, 0, 0, 0, 1],
            vec![],
        ] {
            assert_eq!(product_choice(vec![1, 2], digits), -1);
        }
        for width in [i64::MIN, 0, 63, i64::MAX] {
            assert_eq!(product_choice(vec![1, width], vec![]), -1);
        }
    }

    #[test]
    fn a_list_is_worked_out_part_by_part() {
        // A list is written in square brackets, `for` goes over its parts,
        // `count` says how many there are, and the list applied to a place
        // gives the part there, counted from 0: a list is a map from
        // `0..n-1`.
        let text = "sum: List(Number) -> Number ! {} = {\n    values in List(Number) => {\n        var total = 0\n        for value in values {\n            total = total + value\n        }\n        return total\n    }\n}\nfirstOver: List(Number) -> Number ! {} = {\n    values in List(Number) => {\n        for value in values {\n            if value > 4 {\n                return value\n            }\n        }\n        return 0\n    }\n}\nlast: List(Number) -> Number ! {} = {\n    values in List(Number) => values(count(values) - 1)\n}\nthird: List(Number) -> Number ! {} = {\n    values in List(Number) => values(3)\n}\nover: Number -> Number ! {} = {\n    n in Number => {\n        for one in n {\n            return one\n        }\n        return 0\n    }\n}\na = sum([1, 2, 3 + 4])\nb = sum([])\nc = firstOver([1, 5, 9])\nd = last([4, 5, 6])\ne = count([\"x\", \"y\"])\nf = third([4, 5, 6])\ng = over(2)\n";
        assert_eq!(worked(text, "a"), number(10.0));
        assert_eq!(worked(text, "b"), number(0.0));
        assert_eq!(worked(text, "c"), number(5.0));
        assert_eq!(worked(text, "d"), number(6.0));
        assert_eq!(worked(text, "e"), number(2.0));
        assert_eq!(
            worked(text, "f"),
            stopped("values has 3 parts, counted from 0; there is none at 3.")
        );
        assert_eq!(
            worked(text, "g"),
            stopped("`for` goes over a list, not over 2.")
        );
    }
}
