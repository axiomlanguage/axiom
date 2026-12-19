//! What a structure does when a part of it is pressed (docs/sketch/62-events.axiom).
//!
//! The state of a structure is the values of its file: `count: Number = 0`.
//! A part says what an event changes in a block named for the event its type
//! declares (`press: Event` on `Button` in axiom:ui):
//!
//! ```text
//! Button Add {
//!     press {
//!         count = count + 1
//!     }
//! }
//! ```
//!
//! Each line of the block names a value of the file and what it is after the
//! event, worked out from the values as they are before it. Working out is
//! the step of `evaluate.rs`: arithmetic and functions whose contract says
//! `! {}`, within its bounds. It is asked for only by an editor whose preview
//! a person presses; `check`, `verify`, `fmt` and `render` never press.
//!
//! The values are carried as they would be written in the file: `3`, `"Ann"`,
//! `on`. The program that shows the structure holds them between events and
//! gives them back for the next render and the next event.

use crate::analysis::Analysis;
use crate::evaluate::{self, Outcome, Value};
use crate::model::{Declaration, DocumentModel, Token};
use crate::parser::instance_kind;

axiom_records!(events);

/// The set a field of an event is declared with.
pub const EVENT: &str = "Event";

/// Whether the field `field` of the type `ty` is an event: declared `: Event`.
pub fn is_event(analysis: &Analysis, ty: &Declaration, field: &str) -> bool {
    analysis.model(&ty.uri).is_some_and(|m| {
        m.declarations.iter().any(|f| {
            f.kind == "value"
                && f.scope == ty.path
                && f.name == field
                && f.annotation
                    .as_deref()
                    .is_some_and(|a| matches!(a, [one] if one.text == EVENT))
        })
    })
}

/// Whether `d` is the block of an event of the instance it stands in:
/// `press { … }` inside a `Button`. Such a block is no set of its own.
pub fn is_event_block(analysis: &Analysis, d: &Declaration) -> bool {
    if instance_kind(&d.kind) || d.kind == "value" || d.scope.is_empty() {
        return false;
    }
    let Some(model) = analysis.model(&d.uri) else {
        return false;
    };
    let Some(part) = model
        .declarations
        .iter()
        .find(|p| instance_kind(&p.kind) && p.path == d.scope)
    else {
        return false;
    };
    let Some(path) = part
        .annotation
        .as_deref()
        .and_then(crate::analysis::plain_path)
    else {
        return false;
    };
    match analysis.named(&path, part).as_slice() {
        [ty] => ty.kind == "set" && is_event(analysis, ty, &d.name),
        _ => false,
    }
}

/// The block of the event `event` that the instance `d` writes, if it writes one.
pub fn block<'m>(
    model: &'m DocumentModel,
    d: &Declaration,
    event: &str,
) -> Option<&'m Declaration> {
    model.declarations.iter().find(|b| {
        b.name == event && b.scope == d.path && !instance_kind(&b.kind) && b.kind != "value"
    })
}

/// How a control changes the value its field names when its event happens
/// (docs/sketch/62-events.axiom, point 7): the type says which field an
/// event changes (`press: Event = checked`), and the part names a value of
/// its file in that field (`checked = dark`), or its parent does
/// (`Tabs { selected = view }` for each `Tab`).
#[derive(Clone, Debug, PartialEq)]
pub enum Change {
    /// A Flag or a truth turns: `on` and `off`, `true` and `false`.
    Flip,
    /// The text the event carries: what was typed.
    Take,
    /// The name of the part that was chosen, for the value its parent names.
    Choose(String),
}

/// The type a part is one of, when its file says one set.
fn type_of(analysis: &Analysis, part: &Declaration) -> Option<Declaration> {
    let path = part
        .annotation
        .as_deref()
        .and_then(crate::analysis::plain_path)?;
    match analysis.named(&path, part).as_slice() {
        [ty] if ty.kind == "set" => Some(ty.clone()),
        _ => None,
    }
}

/// The events a type declares (`press: Event`).
fn event_names(analysis: &Analysis, ty: &Declaration) -> Vec<String> {
    analysis
        .model(&ty.uri)
        .map(|m| {
            m.declarations
                .iter()
                .filter(|f| f.kind == "value" && f.scope == ty.path)
                .filter(|f| is_event(analysis, ty, &f.name))
                .map(|f| f.name.clone())
                .collect()
        })
        .unwrap_or_default()
}

/// The one name a declaration's value is, if it is one.
fn one_name(d: &Declaration) -> Option<String> {
    let tokens: Vec<_> = d
        .value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline" && t.kind != "comment")
        .collect();
    match tokens.as_slice() {
        [t] if t.kind == "id" => Some(t.text.clone()),
        _ => None,
    }
}

/// The name of a part as it is said: `Tab "Two words"` is `Two words`.
fn said_name(part: &Declaration) -> String {
    if part.name.starts_with('"') {
        if let Ok(name) = serde_json::from_str::<String>(&part.name) {
            return name;
        }
    }
    part.name.clone()
}

/// The value of the file that the event `event` of `part` changes, and how.
pub fn bound(
    analysis: &Analysis,
    model: &DocumentModel,
    part: &Declaration,
    event: &str,
) -> Option<(String, Change)> {
    let ty = type_of(analysis, part)?;
    let home = analysis.model(&ty.uri)?;
    let field_of_type = |name: &str| {
        home.declarations
            .iter()
            .find(|f| f.kind == "value" && f.scope == ty.path && f.name == name)
    };
    let target = one_name(field_of_type(event)?)?;
    let set = field_of_type(&target)?
        .annotation
        .as_deref()
        .and_then(|a| a.last())
        .map(|t| t.text.clone())
        .unwrap_or_default();
    let names = |at: &Declaration| {
        model
            .declarations
            .iter()
            .find(|f| f.kind == "value" && f.scope == at.path && f.name == target)
            .and_then(one_name)
            .filter(|name| value_of_file(model, name).is_some())
    };
    if let Some(name) = names(part) {
        let change = if set == "Text" {
            Change::Take
        } else {
            Change::Flip
        };
        return Some((name, change));
    }
    let parent = model
        .declarations
        .iter()
        .find(|p| instance_kind(&p.kind) && p.path == part.scope)?;
    Some((names(parent)?, Change::Choose(said_name(part))))
}

/// The value of the file a part's parent names in `field`, when the part
/// itself does not write that field: a Tab is selected when its Tabs'
/// `selected` names it.
pub(crate) fn chosen_by_parent(
    model: &DocumentModel,
    part: &Declaration,
    field: &str,
) -> Option<(String, String)> {
    let parent = model
        .declarations
        .iter()
        .find(|p| instance_kind(&p.kind) && p.path == part.scope)?;
    let name = model
        .declarations
        .iter()
        .find(|f| f.kind == "value" && f.scope == parent.path && f.name == field)
        .and_then(one_name)
        .filter(|name| value_of_file(model, name).is_some())?;
    Some((name, said_name(part)))
}

/// What a value is after `change`.
fn changed(change: &Change, was: Option<&Value>, given: Option<&str>) -> Result<Value, String> {
    match change {
        Change::Flip => match was {
            Some(Value::Name(n)) if n == "on" => Ok(Value::Name("off".into())),
            Some(Value::Name(n)) if n == "off" => Ok(Value::Name("on".into())),
            Some(Value::Truth(b)) => Ok(Value::Truth(!b)),
            Some(other) => Err(format!("{} is not on, off, true or false.", other.said())),
            None => Err("The value has nothing to turn.".into()),
        },
        Change::Take => Ok(Value::Text(given.unwrap_or_default().to_string())),
        Change::Choose(it) => Ok(match was {
            Some(Value::Name(_)) => Value::Name(it.clone()),
            _ => Value::Text(it.clone()),
        }),
    }
}

/// The value of the file `model` called `name` at its top, if there is one.
pub fn value_of_file<'m>(model: &'m DocumentModel, name: &str) -> Option<&'m Declaration> {
    model
        .declarations
        .iter()
        .find(|d| d.kind == "value" && d.scope.is_empty() && d.name == name)
}

/// What `name` holds now: as the state says, else as its file writes it,
/// when it writes one number, text or word. Nothing is worked out here:
/// `press` does that, for the editor, and `render` only for a part a
/// function on its type draws (docs/sketch/64-components.axiom).
pub fn now(state: &[Held], model: &DocumentModel, name: &str) -> Option<Value> {
    if let Some(held) = state.iter().find(|h| h.name == name) {
        return Some(read(&held.value));
    }
    literal(
        value_of_file(model, name)?,
        crate::body_reader::ScalarUse::EventBinding,
    )
}

pub(crate) fn literal(d: &Declaration, usage: crate::body_reader::ScalarUse) -> Option<Value> {
    use crate::body_reader::ScalarForm::*;
    match crate::structure::scalar(d, usage)? {
        (QuotedScalar, text) => Some(Value::Text(text)),
        (NumericScalar | NamedScalar, text) => Some(read(&text)),
        _ => None,
    }
}

/// The state after the event `event` of the instance at `at` (a path such as
/// `Counter.Keys.Add`) in the file `uri`: every value the file declares at its
/// top, with those the event changes changed.
pub fn press(
    analysis: &Analysis,
    uri: &str,
    at: &str,
    event: &str,
    state: &[Held],
) -> Result<Vec<Held>, String> {
    press_with(analysis, uri, at, event, None, state)
}

/// `press`, with what the event carries: the text typed into an Input.
pub fn press_with(
    analysis: &Analysis,
    uri: &str,
    at: &str,
    event: &str,
    given: Option<&str>,
    state: &[Held],
) -> Result<Vec<Held>, String> {
    let model = analysis
        .model(uri)
        .ok_or_else(|| "The file was not read.".to_string())?;
    let d = model
        .declarations
        .iter()
        .find(|d| instance_kind(&d.kind) && d.path.join(".") == at)
        .ok_or_else(|| format!("No part {at} in the file."))?;
    let bind = bound(analysis, model, d, event);
    let block = block(model, d, event);
    if block.is_none() && bind.is_none() {
        return Err(format!("{} does not say what {event} does.", d.name));
    }
    // Every line works from the values as they are before the event.
    let before: Vec<(String, Value)> = model
        .declarations
        .iter()
        .filter(|v| v.kind == "value" && v.scope.is_empty())
        .filter_map(|v| {
            let value =
                now(state, model, &v.name).or_else(|| match evaluate::work_out(analysis, v) {
                    Outcome::Worked(value) => Some(value),
                    _ => None,
                })?;
            Some((v.name.clone(), value))
        })
        .collect();
    let mut after = before.clone();
    // The field the event changes, where it names a value of the file.
    if let Some((name, change)) = &bind {
        let was = before
            .iter()
            .find(|(n, _)| n == name)
            .map(|(_, v)| v.clone());
        let value = changed(change, was.as_ref(), given)?;
        match after.iter_mut().find(|(n, _)| n == name) {
            Some(held) => held.1 = value,
            None => after.push((name.clone(), value)),
        }
    }
    let lines: Vec<&Declaration> = match block {
        Some(block) => model
            .declarations
            .iter()
            .filter(|l| l.kind == "value" && l.scope == block.path)
            .collect(),
        None => vec![],
    };
    for line in lines {
        if value_of_file(model, &line.name).is_none() {
            return Err(format!(
                "{event} of {} sets {}, which is no value of the file.",
                d.name, line.name
            ));
        }
        let value = match evaluate::work_out_with(analysis, line, &before) {
            Outcome::Worked(v) => v,
            Outcome::Stopped(why) => return Err(format!("{} after {event}: {why}", line.name)),
            Outcome::NotWorked => {
                return Err(format!(
                    "{} after {event} is written in a way that is not worked out.",
                    line.name
                ))
            }
        };
        match after.iter_mut().find(|(name, _)| *name == line.name) {
            Some(held) => held.1 = value,
            None => after.push((line.name.clone(), value)),
        }
    }
    after
        .into_iter()
        .map(|(name, v)| {
            let value = written(&v).ok_or_else(|| format!("{name} is no number, text or word."))?;
            Ok(Held { name, value })
        })
        .collect()
}

thread_local! {
    /// Some while the editor's preview draws: it holds the state and works
    /// out the events itself, so a page it draws carries none of them.
    static STATE: std::cell::RefCell<Option<Vec<Held>>> = const { std::cell::RefCell::new(None) };
}

/// Runs `f` with `state` as the values every render inside it writes: the
/// preview draws a structure as it stands after the events pressed so far,
/// through the same drawing the hover uses, which knows nothing of a state.
pub fn with_state<T>(state: &[Held], f: impl FnOnce() -> T) -> T {
    let before = STATE.with(|s| s.borrow_mut().replace(state.to_vec()));
    let out = f();
    STATE.with(|s| *s.borrow_mut() = before);
    out
}

/// The state the render that runs now writes (`with_state`).
pub(crate) fn state() -> Vec<Held> {
    STATE.with(|s| s.borrow().clone().unwrap_or_default())
}

/// The two signs around the name of a value of the file where a page writes
/// it, so the page's script finds the places it fills in again.
///
/// A mark is `\u{E000}name\u{E001}`; between them, after `\u{E002}`, the name of
/// a part the value is held against (a Tab and its Tabs), and after
/// `\u{E003}` the index of the words the destination writes the value as.
pub(crate) const MARKS: [char; 4] = ['\u{E000}', '\u{E001}', '\u{E002}', '\u{E003}'];

pub(crate) fn marked(name: &str) -> String {
    format!("{}{name}{}", MARKS[0], MARKS[1])
}

pub(crate) fn marked_as(name: &str, against: Option<&str>, words: Option<usize>) -> String {
    let mut out = format!("{}{name}", MARKS[0]);
    if let Some(it) = against {
        out.push(MARKS[2]);
        out.push_str(it);
    }
    if let Some(k) = words {
        out.push(MARKS[3]);
        out.push_str(&k.to_string());
    }
    out.push(MARKS[1]);
    out
}

/// The value a text marks and the name it is held against, when the text is
/// one mark and nothing else.
pub(crate) fn mark_of(text: &str) -> Option<(String, Option<String>)> {
    let inner = text.strip_prefix(MARKS[0])?.strip_suffix(MARKS[1])?;
    if inner.contains(MARKS[0]) || inner.contains(MARKS[1]) {
        return None;
    }
    let head = inner.split(MARKS[3]).next()?;
    let mut parts = head.split(MARKS[2]);
    let name = parts.next()?.to_string();
    Some((name, parts.next().map(str::to_string)))
}

/// What a page needs to work out its events itself: for each part of the
/// structure `root` that says what an event does, the lines as trees
/// (`tree`), and the values of the file as they start. An event that cannot
/// be written so is left out and said in the second list.
pub(crate) fn page(
    analysis: &Analysis,
    model: &DocumentModel,
    root: &Declaration,
) -> (serde_json::Value, serde_json::Value, Vec<String>) {
    let mut events = serde_json::Map::new();
    let mut open = vec![];
    for part in model
        .declarations
        .iter()
        .filter(|p| instance_kind(&p.kind) && p.path.starts_with(&root.path))
    {
        let Some(ty) = type_of(analysis, part) else {
            continue;
        };
        let at = part.path.join(".");
        for event in event_names(analysis, &ty) {
            let bind = bound(analysis, model, part, &event);
            let block = block(model, part, &event);
            if bind.is_none() && block.is_none() {
                continue;
            }
            let mut lines = vec![];
            let mut whole = true;
            for line in model
                .declarations
                .iter()
                .filter(|l| block.is_some_and(|b| l.kind == "value" && l.scope == b.path))
            {
                if now(&[], model, &line.name).is_none() {
                    open.push(format!(
                        "{event} of {at} sets {}, which is no value the file writes as a number, text or word.",
                        line.name
                    ));
                    whole = false;
                    continue;
                }
                match tree(model, line) {
                    Ok(tree) => lines.push(serde_json::json!([line.name, tree])),
                    Err(why) => {
                        open.push(format!("{event} of {at}: {why}"));
                        whole = false;
                    }
                }
            }
            if whole {
                let bind = bind.map(|(name, change)| match change {
                    Change::Flip => serde_json::json!([name, "flip"]),
                    Change::Take => serde_json::json!([name, "take"]),
                    Change::Choose(it) => serde_json::json!([name, "choose", it]),
                });
                let entry = events
                    .entry(at.clone())
                    .or_insert_with(|| serde_json::json!({}));
                entry[event.as_str()] = serde_json::json!({ "bind": bind, "lines": lines });
            }
        }
    }
    let mut state = serde_json::Map::new();
    for v in model
        .declarations
        .iter()
        .filter(|v| v.kind == "value" && v.scope.is_empty())
    {
        let json = match now(&[], model, &v.name) {
            Some(Value::Number(x)) => serde_json::json!(x),
            Some(Value::Truth(b)) => serde_json::json!(b),
            Some(Value::Text(t)) | Some(Value::Name(t)) => serde_json::json!(t),
            _ => continue,
        };
        state.insert(v.name.clone(), json);
    }
    (
        serde_json::Value::Object(events),
        serde_json::Value::Object(state),
        open,
    )
}

/// Whether the render that runs now is the editor's preview (`with_state`).
pub(crate) fn in_preview() -> bool {
    STATE.with(|s| s.borrow().is_some())
}

/// A line of an event as a tree a page works out itself (docs/sketch/62-events.axiom,
/// point 6): `["+", ["v", "count"], ["n", 1]]`. Only what a page can work
/// out without the core is written: numbers, texts, truths, words, the
/// values of the file, `+ - * /`, comparisons, `and`, `or`, `not` and
/// brackets. A call of a function is not: the page leaves that event out.
pub fn tree(model: &DocumentModel, line: &Declaration) -> Result<serde_json::Value, String> {
    let tokens: Vec<&Token> = line
        .value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline" && t.kind != "comment")
        .collect();
    let mut reader = Tree {
        model,
        tokens: &tokens,
        at: 0,
    };
    let found = reader.or()?;
    match tokens.get(reader.at) {
        None => Ok(found),
        Some(t) => Err(format!(
            "{} after {} is not written into the page.",
            t.text, line.name
        )),
    }
}

struct Tree<'a> {
    model: &'a DocumentModel,
    tokens: &'a [&'a Token],
    at: usize,
}

impl Tree<'_> {
    fn peek(&self) -> Option<&str> {
        self.tokens.get(self.at).map(|t| t.text.as_str())
    }
    fn binary(
        &mut self,
        ops: &[&str],
        next: fn(&mut Self) -> Result<serde_json::Value, String>,
    ) -> Result<serde_json::Value, String> {
        let mut left = next(self)?;
        while let Some(op) = self
            .peek()
            .filter(|op| ops.contains(op))
            .map(str::to_string)
        {
            self.at += 1;
            let right = next(self)?;
            left = serde_json::json!([op, left, right]);
        }
        Ok(left)
    }
    fn or(&mut self) -> Result<serde_json::Value, String> {
        self.binary(&["or"], Self::and)
    }
    fn and(&mut self) -> Result<serde_json::Value, String> {
        self.binary(&["and"], Self::not)
    }
    fn not(&mut self) -> Result<serde_json::Value, String> {
        if self.peek() == Some("not") {
            self.at += 1;
            return Ok(serde_json::json!(["not", self.not()?]));
        }
        self.compare()
    }
    fn compare(&mut self) -> Result<serde_json::Value, String> {
        let left = self.sum()?;
        match self
            .peek()
            .filter(|op| ["==", "!=", "<", ">", "<=", ">="].contains(op))
        {
            Some(op) => {
                let op = op.to_string();
                self.at += 1;
                Ok(serde_json::json!([op, left, self.sum()?]))
            }
            None => Ok(left),
        }
    }
    fn sum(&mut self) -> Result<serde_json::Value, String> {
        self.binary(&["+", "-"], Self::product)
    }
    fn product(&mut self) -> Result<serde_json::Value, String> {
        self.binary(&["*", "/"], Self::unary)
    }
    fn unary(&mut self) -> Result<serde_json::Value, String> {
        match self.peek() {
            Some("-") => {
                self.at += 1;
                Ok(serde_json::json!(["neg", self.unary()?]))
            }
            Some("+") => {
                self.at += 1;
                self.unary()
            }
            _ => self.atom(),
        }
    }
    fn atom(&mut self) -> Result<serde_json::Value, String> {
        let Some(t) = self.tokens.get(self.at) else {
            return Err("A line of an event ends too early.".into());
        };
        self.at += 1;
        match t.kind.as_str() {
            "number" => t
                .text
                .parse::<f64>()
                .map(|x| serde_json::json!(["n", x]))
                .map_err(|_| format!("{} is no number a page reads.", t.text)),
            "string" => Ok(serde_json::json!([
                "t",
                crate::render::text_of(t).unwrap_or_default()
            ])),
            "id" if t.text == "true" || t.text == "false" => {
                Ok(serde_json::json!(["b", t.text == "true"]))
            }
            "id" => {
                if matches!(self.peek(), Some("(") | Some(".")) {
                    return Err(format!(
                        "{} is a call or a path, which a page does not work out; only the editor's preview does.",
                        t.text
                    ));
                }
                Ok(if value_of_file(self.model, &t.text).is_some() {
                    serde_json::json!(["v", t.text])
                } else {
                    serde_json::json!(["w", t.text])
                })
            }
            _ if t.text == "(" => {
                let inside = self.or()?;
                if self.peek() != Some(")") {
                    return Err("A bracket of an event is not closed.".into());
                }
                self.at += 1;
                Ok(inside)
            }
            _ => Err(format!("{} is not written into the page.", t.text)),
        }
    }
}

/// A value as it is written in a file: `3`, `"Ann"`, `on`, `true`.
pub fn written(v: &Value) -> Option<String> {
    match v {
        Value::Number(x) => Some(evaluate::said(*x)),
        Value::Name(name) => Some(name.clone()),
        Value::Truth(b) => Some(b.to_string()),
        Value::Text(text) => Some(serde_json::to_string(text).unwrap_or_default()),
        Value::Instance { .. }
        | Value::List(_)
        | Value::Event { .. }
        | Value::Icon { .. }
        | Value::SvgIcon(_)
        | Value::Part { .. } => None,
    }
}

/// A value as `written` writes it, read back.
pub fn read(text: &str) -> Value {
    if text.starts_with('"') {
        return Value::Text(
            serde_json::from_str(text).unwrap_or_else(|_| text.trim_matches('"').into()),
        );
    }
    match text {
        "true" => return Value::Truth(true),
        "false" => return Value::Truth(false),
        _ => {}
    }
    match text.parse::<f64>() {
        Ok(x) => Value::Number(x),
        Err(_) => Value::Name(text.into()),
    }
}

/// A value as it is shown inside a text: a text without its quotes.
pub fn shown(v: &Value) -> Option<String> {
    match v {
        Value::Text(text) => Some(text.clone()),
        other => written(other),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;

    const COUNTER: &str = "Event\nButton {\n    press: Event\n}\ncount: Number = 0\nlimit: Number = 3\nButton Add {\n    press {\n        count = count + 1\n    }\n}\nButton Twice {\n    press {\n        count = count * 2\n        limit = count\n    }\n}\nButton Wrong {\n    press {\n        nothing = 1\n    }\n}\n";

    fn analysed() -> Analysis {
        analyze(vec![Source {
            uri: "file:///w/c.axiom".into(),
            text: COUNTER.into(),
            group: None,
        }])
    }
    fn held(state: &[Held], name: &str) -> String {
        state
            .iter()
            .find(|h| h.name == name)
            .map(|h| h.value.clone())
            .unwrap_or_default()
    }

    #[test]
    fn a_press_works_out_what_its_block_sets() {
        let analysis = analysed();
        let once = press(&analysis, "file:///w/c.axiom", "Add", "press", &[]).unwrap();
        assert_eq!(held(&once, "count"), "1");
        assert_eq!(held(&once, "limit"), "3");
        let twice = press(&analysis, "file:///w/c.axiom", "Add", "press", &once).unwrap();
        assert_eq!(held(&twice, "count"), "2");
        // Every line works from the values before the event: limit takes the old count.
        let doubled = press(&analysis, "file:///w/c.axiom", "Twice", "press", &twice).unwrap();
        assert_eq!(held(&doubled, "count"), "4");
        assert_eq!(held(&doubled, "limit"), "2");
    }

    #[test]
    fn a_press_says_what_it_cannot_do() {
        let analysis = analysed();
        let wrong = press(&analysis, "file:///w/c.axiom", "Wrong", "press", &[]).unwrap_err();
        assert!(
            wrong.contains("nothing, which is no value of the file"),
            "{wrong}"
        );
        assert!(press(&analysis, "file:///w/c.axiom", "Add", "hover", &[]).is_err());
        assert!(press(&analysis, "file:///w/c.axiom", "Gone", "press", &[]).is_err());
    }

    #[test]
    fn a_render_writes_the_values_as_they_stand_and_the_events_a_part_says() {
        let text = "Event\nDestination\nRow\nLabel\nProgress {\n    value: Number = 0\n}\nButton {\n    press: Event\n}\ncount: Number = 2\nRow Top {\n    Label \"n=$count, $none\"\n    Progress Bar {\n        value = count\n    }\n    Button Add {\n        press {\n            count = count + 1\n        }\n    }\n    Button Plain\n}\nDestination Html {\n    Event = ' on$name=\"$value\"'\n    Row = \"$children\"\n    Label = \"<i>$name</i>\"\n    Progress = \"<p>$value</p>\"\n    Button = \"<b$press>$name</b>\"\n}\n";
        let analysis = analyze(vec![Source {
            uri: "file:///w/r.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        let render = || {
            crate::render::render(
                &analysis,
                "file:///w/r.axiom",
                Some("Top"),
                "file:///w/r.axiom",
                Some("Html"),
            )
            .unwrap()
            .text
        };
        // As the file writes it; a `$word` that names no value stays.
        let first = render();
        assert!(first.contains("<i>n=2, $none</i>"), "{first}");
        assert!(first.contains("<p>2</p>"), "{first}");
        assert!(first.contains("<b onpress=\"Top.Add\">Add</b>"), "{first}");
        assert!(first.contains("<b>Plain</b>"), "{first}");
        // As the events left it.
        let state = press(&analysis, "file:///w/r.axiom", "Top.Add", "press", &[]).unwrap();
        let after = with_state(&state, render);
        assert!(
            after.contains("<i>n=3, $none</i>") && after.contains("<p>3</p>"),
            "{after}"
        );
        // Outside `with_state` nothing is held.
        assert!(render().contains("<p>2</p>"));
        // The block of an event is no set of its own.
        let model = analysis.model("file:///w/r.axiom").unwrap();
        let block = model
            .declarations
            .iter()
            .find(|d| d.name == "press" && d.scope.len() == 2)
            .unwrap();
        assert!(is_event_block(&analysis, block));
    }

    #[test]
    fn a_page_carries_what_it_needs_to_work_out_a_press_itself() {
        let text = "Event\nDestination\nRow\nLabel\nButton {\n    press: Event\n}\ncount: Number = 2\non: Bool = true\nRow Top {\n    Label \"n=$count\"\n    Button Add {\n        press {\n            count = (count + 1) * 2\n            on = not on and count < 10\n        }\n    }\n    Button Far {\n        press {\n            count = twice(count)\n        }\n    }\n}\nDestination Html {\n    frame = \"<body>$children$script</body>\"\n    Script = \"<script>$value</script>\"\n    Event = ' on$name=\"$value\"'\n    Row = \"$children\"\n    Label = \"<i>$name</i>\"\n    Button = \"<b$press>$name</b>\"\n    escape {\n        \"<\" = \"&lt;\"\n    }\n}\n";
        let analysis = analyze(vec![Source {
            uri: "file:///w/p.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        let render = || {
            crate::render::render(
                &analysis,
                "file:///w/p.axiom",
                Some("Top"),
                "file:///w/p.axiom",
                Some("Html"),
            )
            .unwrap()
        };
        let page = render();
        let script = page
            .text
            .split("<script>")
            .nth(1)
            .unwrap()
            .split("</script>")
            .next()
            .unwrap();
        let data: serde_json::Value = serde_json::from_str(script).unwrap();
        assert_eq!(
            data["state"],
            serde_json::json!({ "count": 2.0, "on": true })
        );
        assert_eq!(
            data["events"]["Top.Add"]["press"]["lines"],
            serde_json::json!([
                [
                    "count",
                    ["*", ["+", ["v", "count"], ["n", 1.0]], ["n", 2.0]]
                ],
                [
                    "on",
                    [
                        "and",
                        ["not", ["v", "on"]],
                        ["<", ["v", "count"], ["n", 10.0]]
                    ]
                ]
            ])
        );
        // The page writes the structure with a mark where a value stands,
        // and says `<` so that the script does not end early.
        let template = data["template"].as_str().unwrap();
        assert!(
            template.contains(&format!("<i>n={}</i>", marked("count"))),
            "{template}"
        );
        assert!(!script.contains('<'), "{script}");
        // A call is worked out only by the editor: the page leaves it out and says so.
        assert!(data["events"].get("Top.Far").is_none());
        assert!(
            page.notes
                .iter()
                .any(|n| n.code == "render-open" && n.message.contains("twice")),
            "{:?}",
            page.notes
        );
        // The editor's preview holds the values itself: no script.
        let preview = with_state(&[], render);
        assert!(
            preview.text.contains("<body><i>n=2</i>"),
            "{}",
            preview.text
        );
        assert!(!preview.text.contains("<script>"), "{}", preview.text);
    }

    #[test]
    fn a_control_changes_the_value_its_field_names() {
        let text = "Event\nDestination\nFlag = {on, off}\nColumn\nSwitch {\n    press: Event = checked\n    checked: Flag = off\n}\nInput {\n    edit: Event = text\n    text: Text = \"\"\n}\nTabs {\n    selected: Text = \"\"\n}\nTab {\n    press: Event = selected\n    selected: Flag = off\n}\ndark: Flag = off\nname: Text = \"\"\nview: Text = \"Code\"\nColumn Top {\n    Switch Dark {\n        checked = dark\n    }\n    Input Name {\n        text = name\n    }\n    Tabs Views {\n        selected = view\n        Tab Code\n        Tab Notes\n    }\n    Switch Loose\n}\nDestination Html {\n    frame = \"<body>$children$script</body>\"\n    Script = \"<script>$value</script>\"\n    Event = ' on$name=\"$value\"'\n    Column = \"$children\"\n    Tabs = \"$children\"\n    Switch = \"<s$press$checked>\"\n    Input = \"<i value=\\\"$text\\\"$edit>\"\n    Tab = \"<t$press>$name=$selected</t>\"\n    Words checked {\n        on = \" checked\", off = \"\"\n    }\n}\n";
        let analysis = analyze(vec![Source {
            uri: "file:///w/b.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        let uri = "file:///w/b.axiom";
        let held = |state: &[Held], name: &str| {
            state
                .iter()
                .find(|h| h.name == name)
                .map(|h| h.value.clone())
        };
        // A Switch turns the Flag it names; an Input keeps what was typed;
        // a Tab sets the value its Tabs names to its own name.
        let turned = press(&analysis, uri, "Top.Dark", "press", &[]).unwrap();
        assert_eq!(held(&turned, "dark").as_deref(), Some("on"));
        let back = press(&analysis, uri, "Top.Dark", "press", &turned).unwrap();
        assert_eq!(held(&back, "dark").as_deref(), Some("off"));
        let typed = press_with(&analysis, uri, "Top.Name", "edit", Some("Ann"), &[]).unwrap();
        assert_eq!(held(&typed, "name").as_deref(), Some("\"Ann\""));
        let chosen = press(&analysis, uri, "Top.Views.Notes", "press", &[]).unwrap();
        assert_eq!(held(&chosen, "view").as_deref(), Some("\"Notes\""));
        // A Switch that names no value has nothing to change.
        assert!(press(&analysis, uri, "Top.Loose", "press", &[]).is_err());
        let render = || {
            crate::render::render(&analysis, uri, Some("Top"), uri, Some("Html"))
                .unwrap()
                .text
        };
        let drawn = with_state(&chosen, render);
        assert!(
            drawn.contains("<t onpress=\"Top.Views.Code\">Code=off</t>"),
            "{drawn}"
        );
        assert!(
            drawn.contains("<t onpress=\"Top.Views.Notes\">Notes=on</t>"),
            "{drawn}"
        );
        assert!(drawn.contains("<s onpress=\"Top.Dark\">"), "{drawn}");
        assert!(drawn.contains("<s>"), "{drawn}");
        // The page marks a value with the words it is written as, and a Tab
        // against its name.
        let page = render();
        let script = page
            .split("<script>")
            .nth(1)
            .unwrap()
            .split("</script>")
            .next()
            .unwrap();
        let data: serde_json::Value = serde_json::from_str(script).unwrap();
        let template = data["template"].as_str().unwrap();
        assert!(
            template.contains(&format!(
                "<s onpress=\"Top.Dark\"{}>",
                marked_as("dark", None, Some(0))
            )),
            "{template}"
        );
        assert!(
            template.contains(&format!("Notes={}", marked_as("view", Some("Notes"), None))),
            "{template}"
        );
        assert_eq!(
            data["words"],
            serde_json::json!([{ "on": " checked", "off": "" }])
        );
        assert_eq!(
            data["events"]["Top.Dark"]["press"]["bind"],
            serde_json::json!(["dark", "flip"])
        );
        assert_eq!(
            data["events"]["Top.Name"]["edit"]["bind"],
            serde_json::json!(["name", "take"])
        );
        assert_eq!(
            data["events"]["Top.Views.Code"]["press"]["bind"],
            serde_json::json!(["view", "choose", "Code"])
        );
        assert!(data["events"].get("Top.Loose").is_none());
    }

    #[test]
    fn a_type_is_mapped_onto_each_language_by_a_function_of_its_own() {
        // Two functions on Key, one for each language it is written in: a
        // destination takes the one whose result it has a text for. A text
        // in a body is joined from what its names hold, and the fields a
        // built part sets are written through `Field`
        // (docs/sketch/66-mappings.axiom).
        let text = "Destination\nWords\nRow\nKey {\n    hint: Text = \"\"\n}\nElement {\n    class: Text\n    title: Text\n}\nLine\nhtml: Key -> Element ! {} = {\n    k in Key => {\n        return Element \"kbd\" {\n            class = \"key key-$k.name\"\n            if k.hint != \"\" {\n                title = \"$k.hint.\"\n            }\n        }\n    }\n}\nplain: Key -> Line ! {} = {\n    k in Key => {\n        return Line \"[$k.name] costs $5\"\n    }\n}\nRow Keys {\n    Key K {\n        hint = \"Search\"\n    }\n    Key J\n}\nDestination Html {\n    Row = \"<r>$children</r>\"\n    Element = \"<$name$fields></$name>\"\n    Field = ' $name=\"$value\"'\n}\nDestination Plain {\n    Row = \"$children\"\n    Line = \"$name\"\n}\nDestination Other {\n    Row = \"$children\"\n}\n";
        let uri = "file:///w/k.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let render =
            |to: &str| crate::render::render(&analysis, uri, Some("Keys"), uri, Some(to)).unwrap();
        let html = render("Html");
        assert_eq!(html.notes, []);
        assert_eq!(
            html.text,
            "<r><kbd class=\"key key-K\" title=\"Search.\"></kbd>\n<kbd class=\"key key-J\"></kbd></r>\n"
        );
        let plain = render("Plain");
        assert_eq!(plain.notes, []);
        assert_eq!(plain.text, "[K] costs $5\n[J] costs $5\n");
        let other = render("Other");
        assert_eq!(other.notes.len(), 1, "{:?}", other.notes);
        assert_eq!(other.notes[0].code, "render-missing");
        assert_eq!(
            other.notes[0].message,
            "html and plain each draw Key; none is used."
        );
    }

    #[test]
    fn a_part_without_a_text_is_written_through_the_function_on_its_type() {
        // No text of the destination names Choices or Choice: each is
        // written through the function on its type, from parts that have one
        // (docs/sketch/64-components.axiom). `none` is a member of Paint and
        // the name of a part of the file.
        let text = "Event\nDestination\nWords\nFlag = {on, off}\nPaint = {none, loud}\nColumn\nRow {\n    press: Event\n}\nLabel\nDot {\n    fill: Paint = none\n}\nMark\nMark none\nChoices {\n    selected: Text = \"\"\n}\nChoice {\n    press: Event = selected\n    selected: Flag = off\n    note: Text = \"\"\n}\nShout {\n    text: Text = \"\"\n}\nchoices: Choices -> Column ! {} = {\n    g in Choices => {\n        return Column {\n            Label g.name\n            g.children\n        }\n    }\n}\nchoice: Choice -> Row ! {} = {\n    c in Choice => {\n        return Row {\n            press = c.press\n            Dot { fill = paint(c.selected) }\n            Label c.name\n            Label c.note\n        }\n    }\n}\npaint: Flag -> Paint ! {} = {\n    on => loud\n    off => none\n}\nshout: Shout -> Label ! {} = {\n    s in Shout => {\n        if s.text == \"\" {\n            return Label \"nothing\"\n        }\n        return Label s.text\n    }\n}\npick: Text = \"B\"\nColumn Top {\n    Choices \"Pick one\" {\n        selected = pick\n        Choice A {\n            note = \"first\"\n        }\n        Choice B\n    }\n}\nColumn Loud {\n    Shout Said {\n        text = pick\n    }\n    Choices Again {\n        selected = pick\n        Choice A\n    }\n}\nDestination Html {\n    frame = \"<body>$children$script</body>\"\n    Script = \"<script>$value</script>\"\n    Event = ' on$name=\"$value\"'\n    Column = \"<c>$children</c>\"\n    Row = \"<r$press>$children</r>\"\n    Label = \"<i>$name</i>\"\n    Dot = \"<d $fill>\"\n    Words Paint {\n        none = \"-\", loud = \"!\"\n    }\n}\n";
        let uri = "file:///w/c.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let render = |view: &str| {
            crate::render::render(&analysis, uri, Some(view), uri, Some("Html")).unwrap()
        };
        let a_off = "<r onpress=\"Top.Pick one.A\"><d ->\n<i>A</i>\n<i>first</i></r>";
        let a_on = "<r onpress=\"Top.Pick one.A\"><d !>\n<i>A</i>\n<i>first</i></r>";
        let b_on = "<r onpress=\"Top.Pick one.B\"><d !>\n<i>B</i>\n<i></i></r>";
        // The editor's preview holds the values: the Choice named as `pick`
        // is on, and each says the press of its own part.
        let drawn = with_state(&[], || render("Top"));
        assert_eq!(drawn.notes, []);
        assert!(drawn.text.contains("<c><i>Pick one</i>"), "{}", drawn.text);
        assert!(drawn.text.contains(a_off), "{}", drawn.text);
        assert!(drawn.text.contains(b_on), "{}", drawn.text);
        // A press sets the value the group names to the name of the part.
        let chosen = press(&analysis, uri, "Top.Pick one.A", "press", &[]).unwrap();
        assert_eq!(chosen[0].name, "pick");
        assert_eq!(chosen[0].value, "\"A\"");
        let after = with_state(&chosen, || render("Top"));
        assert!(after.text.contains(a_on), "{}", after.text);
        // A page runs no function: where one works with a value of the
        // file, the part is worked out once for each member and the page
        // chooses between them.
        let page = render("Top");
        assert_eq!(page.notes, []);
        let script = |page: &str| -> serde_json::Value {
            let script = page.split("<script>").nth(1).unwrap();
            serde_json::from_str(script.split("</script>").next().unwrap()).unwrap()
        };
        let data = script(&page.text);
        let template = data["template"].as_str().unwrap();
        assert!(
            template.contains(&marked_as("pick", Some("A"), Some(0))),
            "{template}"
        );
        assert_eq!(data["words"][0]["on"], serde_json::json!(a_on));
        assert_eq!(data["words"][0]["off"], serde_json::json!(a_off));
        assert_eq!(data["words"][1]["on"], serde_json::json!(b_on));
        assert_eq!(
            data["events"]["Top.Pick one.A"]["press"]["bind"],
            serde_json::json!(["pick", "choose", "A"])
        );
        // A value that is not one of a few members cannot be chosen so: the
        // page shows the part as it starts and says it.
        let loud = render("Loud");
        assert!(loud.text.contains("<c><i>B</i>\n<c>"), "{}", loud.text);
        let template = script(&loud.text)["template"].to_string();
        assert!(template.contains("<c><i>B</i>"), "{template}");
        assert!(
            loud.notes.iter().any(|n| n.code == "render-open"
                && n.message.starts_with("The page shows Said as it starts")),
            "{:?}",
            loud.notes
        );
        let held = with_state(&chosen, || render("Loud"));
        assert!(held.text.contains("<c><i>A</i>\n<c>"), "{}", held.text);
    }

    #[test]
    fn a_value_is_carried_as_it_is_written() {
        for text in ["3", "-1.5", "\"Ann \\\"A\\\"\"", "on", "true"] {
            assert_eq!(written(&read(text)).as_deref(), Some(text));
        }
        let analysis = analysed();
        let model = analysis.model("file:///w/c.axiom").unwrap();
        let ty = model
            .declarations
            .iter()
            .find(|d| d.name == "Button" && d.kind != "instance")
            .unwrap();
        assert!(is_event(&analysis, ty, "press"));
        assert!(!is_event(&analysis, ty, "count"));
    }
}
