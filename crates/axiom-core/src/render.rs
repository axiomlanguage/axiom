//! Rendering: a tree of instances written out through a destination
//! (docs/sketch/35-render.axiom).
//!
//! A structure says what there is: `Button "Check all"` inside `Row Head`
//! inside `Column Board`. It names no HTML and no SwiftUI. A destination says
//! what each type is swapped for: one text per type, with `$name`, `$children`
//! and `$field` standing for the instance that is written out. The same
//! structure goes through any destination, and a destination serves any
//! structure made of the types it has a text for.
//!
//! The core knows no destination. HTML, SwiftUI and whatever comes next are
//! Axiom files; escaping and the words a destination uses for the members of
//! a set are part of them:
//!
//! - `Type = "…"` in the destination: the text an instance of `Type` becomes;
//! - a block named like a field or like the set of a field: the word for each
//!   member (`md = "16px"`), a member without a word is written as it is;
//! - a block named `escape`: what a piece of text is replaced with before it
//!   is put into the output (`"<" = "&lt;"`).
//!
//! What is written out is an instance with what is written inside it, or a
//! plain value: `accent: Colour = "#86d9ea"` goes through the text for
//! `Colour`, where `$value` stands for what it holds.
//!
//! A type the destination has no text for is written through the function
//! on it, when there is one (docs/sketch/64-components.axiom): the part is
//! given to it as a value and what it gives is written the same way. Only a
//! function whose contract says `! {}` is worked out, inside the bounds of
//! `evaluate.rs`; nothing else is executed. What cannot be written out is a
//! note, and the rest is still rendered.
use crate::analysis::{canonical_json_string, plain_path, value_path, Analysis};
use crate::body_reader::{ScalarForm::*, ScalarUse::*};
use crate::evaluate::{Outcome, Value};
use crate::model::{Declaration, DocumentModel, Reference, Token};
use crate::parser::instance_kind;
use crate::structure::scalar;
use crate::syntax::utf16_slice;
use std::collections::{BTreeMap, BTreeSet};

axiom_records!(render);

/// A field a program gives an instance for one render, over what the text
/// writes (docs/sketch/58-terminal.axiom): a screen is written in Axiom, and
/// the program that shows it says which part is chosen and where the cursor
/// stands. Nothing is worked out: the value is put in as a member or a text.
#[derive(Clone, Debug, PartialEq)]
pub struct Given {
    /// The path of the instance in its file, `choose.skill`.
    pub at: String,
    pub field: String,
    pub value: GivenValue,
}

#[derive(Clone, Debug, PartialEq)]
pub enum GivenValue {
    /// A member of the set of the field, as `on` is written.
    Member(String),
    /// A text, as `"~/.local/bin"` is written.
    Text(String),
}

impl Given {
    pub fn member(at: &str, field: &str, member: &str) -> Self {
        Given {
            at: at.into(),
            field: field.into(),
            value: GivenValue::Member(member.into()),
        }
    }
    pub fn text(at: &str, field: &str, text: &str) -> Self {
        Given {
            at: at.into(),
            field: field.into(),
            value: GivenValue::Text(text.into()),
        }
    }
}

/// How deep a structure may nest before the rest is left out.
const DEPTH: usize = 64;

/// The text a string token stands for. A text in three quotes is taken as it
/// is written, without the indentation of its block.
pub(crate) fn text_of(token: &Token) -> Option<String> {
    if token.kind != "string" {
        return None;
    }
    let raw = &token.text;
    if raw.starts_with("\"\"\"") || raw.starts_with("'''") {
        let (from, to) = (token.content_start?, token.content_end?);
        let content = utf16_slice(raw, from - token.start, to - token.start);
        return Some(dedent(&content));
    }
    if raw.starts_with('"') {
        return serde_json::from_str::<String>(&canonical_json_string(raw)?).ok();
    }
    crate::syntax::unescape(
        raw.get(1..raw.len().saturating_sub(1))?,
        crate::doc_scanner::EscapeMode::SingleValue,
    )
}

/// A block of text without the indentation its lines share, and without the
/// empty line after the opening quotes and the one before the closing ones.
fn dedent(text: &str) -> String {
    let mut lines: Vec<&str> = text.split('\n').collect();
    if lines.first().is_some_and(|l| l.trim().is_empty()) {
        lines.remove(0);
    }
    if lines.last().is_some_and(|l| l.trim().is_empty()) {
        lines.pop();
    }
    let indent = lines
        .iter()
        .filter(|l| !l.trim().is_empty())
        .map(|l| l.len() - l.trim_start_matches([' ', '\t']).len())
        .min()
        .unwrap_or(0);
    lines
        .iter()
        .map(|l| l.get(indent..).unwrap_or("").trim_end_matches('\r'))
        .collect::<Vec<_>>()
        .join("\n")
}

/// A name as it is said. A name written in quotes is kept as it stands
/// between them, so `\"` in it is one quote.
pub(crate) fn spoken(name: &str) -> String {
    serde_json::from_str::<String>(&format!("\"{name}\"")).unwrap_or_else(|_| name.to_string())
}

/// The name of a part as it is said: nothing for a part written without
/// one (`Divider` alone on a line, `parser::unnamed`).
pub(crate) fn said(d: &Declaration) -> String {
    if crate::parser::unnamed(d) {
        String::new()
    } else {
        spoken(&d.name)
    }
}

/// Where the structure stands in the part a frame puts around it, until
/// the part is written.
const HERE: &str = "\u{E006}";

/// Puts `piece` at the end of `out`. A piece of several lines keeps the
/// indentation of the place it is put at.
fn put(out: &mut String, piece: &str) {
    let line = out.rsplit('\n').next().unwrap_or("");
    let indent = if line.chars().all(|c| c == ' ' || c == '\t') {
        line.to_string()
    } else {
        String::new()
    };
    for (i, part) in piece.split('\n').enumerate() {
        if i > 0 {
            out.push('\n');
            if !part.is_empty() {
                out.push_str(&indent);
            }
        }
        out.push_str(part);
    }
}

struct Renderer<'a> {
    analysis: &'a Analysis,
    /// The destination and the file it is written in.
    to: &'a Declaration,
    home: &'a DocumentModel,
    /// What a piece of text is replaced with, the longest piece first.
    escape: Vec<(String, String)>,
    notes: Vec<Note>,
    /// The types the destination has no text for, each named once.
    missing: BTreeSet<String>,
    /// One instance alone, as the face of a box of a diagram
    /// (docs/sketch/45-hierarchy.axiom, point 8): `$children` writes nothing.
    alone: bool,
    /// Fields the program gives for this render.
    given: &'a [Given],
    /// The values of the files as the events pressed so far left them
    /// (events.rs, docs/sketch/62-events.axiom); a value not here is as its
    /// file writes it.
    state: Vec<crate::events::Held>,
    /// A mark in place of every value of the file, for the script of a page.
    marking: bool,
    /// The words of the destination a marked value is written as, one map
    /// for each field and set that has some.
    words: Vec<BTreeMap<String, String>>,
    /// Whether a part said what an event does.
    pressed: bool,
    /// The script of the page, `$script` in the frame.
    script: String,
    /// What the script of the page works with, where the script is a part
    /// the frame hands on and no text of the destination.
    data: Option<String>,
    /// What a page that fills in its values itself cannot follow, and so
    /// shows as it starts (`script_for`).
    open: Vec<String>,
    /// How many times a part was worked out once more for a member a value
    /// of the file can be: a bound on what a page carries.
    variants: usize,
    /// SVG identifiers must also be distinct for repeated copies of one icon.
    icon_ids: BTreeSet<String>,
    /// The sets a set is written from and their members, by the file that
    /// names it and its name (`sets_of`): asked once.
    sets: SetsKnown,
}

type SetsKnown = std::cell::RefCell<BTreeMap<(String, String), (Vec<String>, Vec<String>)>>;

impl<'a> Renderer<'a> {
    fn note(&mut self, at: &Declaration, code: &'static str, message: String) {
        let note = Note {
            uri: at.uri.clone(),
            start: at.start,
            end: at.end,
            code,
            message,
        };
        if !self.notes.contains(&note) {
            self.notes.push(note);
        }
    }
    /// The values written directly in `scope` of `model`.
    fn values<'m>(
        model: &'m DocumentModel,
        scope: &'m [String],
    ) -> impl Iterator<Item = &'m Declaration> {
        model
            .declarations
            .iter()
            .filter(move |d| d.kind == "value" && d.scope == scope)
    }
    /// One text or number a value of the destination holds.
    fn written(d: &Declaration) -> Option<String> {
        match scalar(d, DestinationWord)? {
            (QuotedScalar | NumericScalar, text) => Some(text),
            _ => None,
        }
    }
    /// What the destination says under `name` in one of its blocks, or in
    /// itself when `block` is empty.
    fn said(&self, block: &[&str], name: &str) -> Option<String> {
        let mut scope = self.to.path.clone();
        scope.extend(block.iter().map(|s| s.to_string()));
        let home = self.home;
        let found = Self::values(home, &scope).find(|d| d.name == name)?;
        let text = Self::written(found)?;
        // A word of a member may write a word of a set by name: `muted = "$dim"`.
        Some(if block.is_empty() {
            text
        } else {
            self.named(&text, 0)
        })
    }
    /// The word of a set the destination names (docs/sketch/58-terminal.axiom):
    /// `Words Code { bold = "…" }` lets every text of the destination write
    /// `$bold`. The blocks are those named after a set, with a capital letter,
    /// in the order they are written; a field of the instance goes first.
    fn word_of_set(&self, name: &str, depth: usize) -> Option<String> {
        let home = self.home;
        let mut blocks: Vec<&Declaration> = home
            .declarations
            .iter()
            .filter(|b| {
                instance_kind(&b.kind)
                    && b.scope == self.to.path
                    && b.name.chars().next().is_some_and(char::is_uppercase)
            })
            .collect();
        blocks.sort_by_key(|b| b.start);
        let mut scope = self.to.path.clone();
        scope.push(String::new());
        for b in blocks {
            *scope.last_mut()? = b.name.clone();
            if let Some(found) = Self::values(home, &scope).find(|d| d.name == name) {
                let text = Self::written(found)?;
                return Some(self.named(&text, depth + 1));
            }
        }
        None
    }
    /// `text` with each `$word` that names a word of a set swapped for it; any
    /// other `$` stays as it is.
    fn named(&self, text: &str, depth: usize) -> String {
        if depth > 4 || !text.contains('$') {
            return text.to_string();
        }
        let mut out = String::new();
        let mut rest = text;
        while let Some(at) = rest.find('$') {
            out.push_str(&rest[..at]);
            rest = &rest[at + 1..];
            let length = rest
                .char_indices()
                .find(|(i, c)| !(c.is_alphabetic() || *c == '_' || *i > 0 && c.is_ascii_digit()))
                .map_or(rest.len(), |(i, _)| i);
            let (word, after) = rest.split_at(length);
            match self.word_of_set(word, depth).filter(|_| length > 0) {
                Some(found) => {
                    out.push_str(&found);
                    rest = after;
                }
                None => out.push('$'),
            }
        }
        out.push_str(rest);
        out
    }
    fn escaped(&self, text: &str) -> String {
        if self.escape.is_empty() {
            return text.to_string();
        }
        let mut out = String::new();
        let mut rest = text;
        'next: while let Some(c) = rest.chars().next() {
            for (from, to) in &self.escape {
                if rest.starts_with(from.as_str()) {
                    out.push_str(to);
                    rest = &rest[from.len()..];
                    continue 'next;
                }
            }
            out.push(c);
            rest = &rest[c.len_utf8()..];
        }
        out
    }
    /// The type an instance is one of, or the named set a value is in.
    fn type_of(&self, d: &Declaration) -> Option<Declaration> {
        let annotation = d.annotation.as_deref()?;
        let path = plain_path(annotation)?;
        let found = self.analysis.named(&path, d);
        let [ty] = found.as_slice() else {
            return None;
        };
        (ty.kind == "set" || self.analysis.finite_values(annotation, d).is_some())
            .then(|| ty.clone())
    }
    /// What `field` of an instance is written as: its own value, or the one
    /// its type gives the field.
    fn field(&mut self, d: &Declaration, ty: &Declaration, field: &str) -> String {
        let analysis = self.analysis;
        let own = analysis
            .model(&d.uri)
            .and_then(|m| Self::values(m, &d.path).find(|f| f.name == field));
        let declared = analysis
            .model(&ty.uri)
            .and_then(|m| Self::values(m, &ty.path).find(|f| f.name == field));
        if own.is_none() && declared.is_none() {
            self.note(
                d,
                "render-unknown",
                format!(
                    "The text for {} asks for ${field}, which {} does not have.",
                    ty.name, ty.name
                ),
            );
            return String::new();
        }
        // An event is written only where the part says what it does: through
        // the text `Event` of the destination, in which `$name` is the event
        // and `$value` the path of the part (` data-ax-press="Counter.Add"`),
        // or as the path where the destination has no such text.
        if crate::events::is_event(analysis, ty, field) {
            let written = analysis.model(&d.uri).is_some_and(|m| {
                crate::events::block(m, d, field).is_some()
                    || crate::events::bound(analysis, m, d, field).is_some()
            });
            if !written {
                return String::new();
            }
            self.pressed = true;
            let path = self.escaped(&d.path.join("."));
            let Some(text) = self.said(&[], crate::events::EVENT) else {
                return path;
            };
            let name = self.escaped(field);
            return self.fill(&text, &mut |r, word| match word {
                "name" => name.clone(),
                "value" => path.clone(),
                "do" => r.native_do(d, field),
                _ => String::new(),
            });
        }
        // A field the program gives for this render goes before the text.
        let at = d.path.join(".");
        if let Some(given) = self.given.iter().find(|g| g.at == at && g.field == field) {
            let set = declared
                .and_then(|f| f.annotation.as_deref())
                .and_then(plain_path)
                .and_then(|p| p.last().cloned());
            let word = |member: &str| self.word_for(field, set.as_deref(), declared, member);
            return match &given.value {
                GivenValue::Member(member) => word(member).unwrap_or_else(|| member.clone()),
                GivenValue::Text(text) => word(text).unwrap_or_else(|| self.escaped(text)),
            };
        }
        let Some(mut holder) = own.filter(|f| f.value.is_some()).or(declared) else {
            return String::new();
        };
        // A field the part does not write, whose parent names a value of the
        // file in a field of the same name, is on when that value is the
        // name of the part: `Tabs { selected = view }` selects the Tab named
        // as `view` (docs/sketch/62-events.axiom, point 7).
        if own.is_none_or(|f| f.value.is_none()) {
            let chosen = analysis
                .model(&d.uri)
                .and_then(|m| crate::events::chosen_by_parent(m, d, field));
            if let Some((name, it)) = chosen {
                let set = declared
                    .and_then(|f| f.annotation.as_deref())
                    .and_then(plain_path)
                    .and_then(|p| p.last().cloned());
                if self.marking {
                    let words = self.words_for(field, set.as_deref(), declared);
                    return crate::events::marked_as(&name, Some(&it), words);
                }
                let now = self
                    .current(d, &name)
                    .and_then(|v| crate::events::shown(&v))
                    .unwrap_or_default();
                let flag = if now == it { "on" } else { "off" };
                return self
                    .word_for(field, set.as_deref(), declared, flag)
                    .unwrap_or_else(|| flag.to_string());
            }
        }
        // A field that names an icon is written as the picture of it
        // (docs/sketch/45-hierarchy.axiom, point 9), unless the destination
        // has a word for that name in the block of the field: `Words icon {
        // none = "" }` writes nothing for the icon `none`
        // (docs/sketch/47-components.axiom).
        if let Some(path) = holder.value.as_deref().and_then(plain_path) {
            if let [name] = path.as_slice() {
                if let Some(word) = self.said(&[field], name) {
                    return word;
                }
            }
        }
        if let Some(slot) = declared.or(own) {
            if let Some(annotation) = slot.annotation.as_deref() {
                let legacy = plain_path(annotation).is_some_and(|p| p == ["Icon"]);
                if legacy || crate::icon::ui_slot(analysis, annotation, slot) {
                    let value = holder.value.as_deref().unwrap_or_default();
                    let drawing = crate::icon::drawing(analysis, value, holder, 0);
                    return match drawing {
                        Ok(Some(Value::SvgIcon(_))) if legacy => {
                            self.note(
                                d,
                                "render-value",
                                format!("{field} requires a geometric Icon."),
                            );
                            String::new()
                        }
                        Ok(Some(icon)) => self.node_value(&icon, d, 0),
                        other => {
                            let why = other
                                .err()
                                .unwrap_or_else(|| "Unresolved icon reference.".into());
                            self.note(d, "render-value", format!("{field} of {}: {why}", d.name));
                            String::new()
                        }
                    };
                }
            }
        }
        // A value of the file is written as it stands now (`value = count`).
        if let Some(path) = holder.value.as_deref().and_then(plain_path) {
            if let [name] = path.as_slice() {
                if let Some(now) = self.current(d, name) {
                    let set = declared
                        .and_then(|f| f.annotation.as_deref())
                        .and_then(plain_path)
                        .and_then(|p| p.last().cloned());
                    let text = crate::events::shown(&now).unwrap_or_default();
                    if self.marking {
                        // A value the destination writes as a word of its own
                        // is marked with those words, for the page to choose.
                        let words = self.words_for(field, set.as_deref(), declared);
                        if words.is_some() {
                            return crate::events::marked_as(name, None, words);
                        }
                    }
                    return self
                        .word_for(field, set.as_deref(), declared, &text)
                        .unwrap_or_else(|| self.escaped(&text));
                }
            }
        }
        // A pointer is followed to the value it names.
        let mut steps = 0;
        while let Some(path) = holder.value.as_deref().and_then(value_path) {
            let found = analysis.named(&path, holder);
            let next = match found.as_slice() {
                [next] if steps < 16 => analysis.model(&next.uri).and_then(|m| {
                    m.declarations
                        .iter()
                        .find(|x| x.start == next.start && x.path == next.path)
                }),
                _ => None,
            };
            let Some(next) = next else { break };
            holder = next;
            steps += 1;
        }
        let value = scalar(holder, FieldBinding);
        if matches!(value, Some((EmptyScalar, _))) {
            self.note(d, "render-open", format!("{} leaves {field} open.", d.name));
            return String::new();
        }
        // The word of the destination for a member: by the field, then by its set.
        let set = declared
            .and_then(|f| f.annotation.as_deref())
            .and_then(plain_path)
            .and_then(|p| p.last().cloned());
        let word = |member: &str| self.word_for(field, set.as_deref(), declared, member);
        match value {
            Some((NamedScalar, text)) => word(&text).unwrap_or(text),
            Some((QuotedScalar, text)) => word(&text).unwrap_or_else(|| {
                let text = self.filled_in(d, &text);
                self.escaped(&text)
            }),
            Some((NumericScalar, text)) => text,
            _ => {
                self.note(
                    d,
                    "render-value",
                    format!("{field} of {} is not one text, number or name.", d.name),
                );
                String::new()
            }
        }
    }
    /// An icon as its picture. The shapes of an icon are named inside its
    /// picture; two icons in one page keep them apart by the icon's name.
    fn picture(&mut self, uri: &str, own: &str) -> Result<String, String> {
        let svg = crate::icon::svg(self.analysis, uri, Some(own))?;
        let prefix: String = own
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        let mut id = prefix.clone();
        let mut n = self.icon_ids.len();
        while !self.icon_ids.insert(id.clone()) {
            n += 1;
            id = format!("{prefix}-{n}");
        }
        Ok(svg
            .trim_end()
            .replace("\"ax-", &format!("\"ax-{id}-"))
            .replace("#ax-", &format!("#ax-{id}-")))
    }
    /// The destination chooses how to embed a drawing. Only generated
    /// geometry can be placed directly in markup.
    fn icon_text(&self, kind: &str, svg: String) -> Result<String, String> {
        match self.said(&["iconDrawing"], kind) {
            Some(template) => {
                let encoded = url::form_urlencoded::byte_serialize(svg.as_bytes())
                    .collect::<String>()
                    .replace('+', "%20");
                Ok(template.replace("$encoded", &encoded))
            }
            None if kind == "geometry" => Ok(svg),
            None => Err("The destination has no iconDrawing word for SVG fragments.".into()),
        }
    }
    /// A text without what a part leaves open (`evaluate::OPEN`): each is
    /// said once and nothing is written for it.
    fn closed(&mut self, at: &Declaration, text: &str) -> String {
        let [from, to] = crate::evaluate::OPEN;
        let mut out = String::new();
        let mut rest = text;
        while let Some(start) = rest.find(from) {
            out.push_str(&rest[..start]);
            let after = &rest[start + from.len_utf8()..];
            let Some(end) = after.find(to) else {
                rest = after;
                break;
            };
            let why = after[..end].to_string();
            if !self.notes.iter().any(|n| n.message == why) {
                self.note(at, "render-open", why);
            }
            rest = &after[end + to.len_utf8()..];
        }
        out.push_str(rest);
        out
    }
    /// What stands between two fields of `$fields`: what the destination
    /// says in its text `Between` (`, ` between the arguments of a call,
    /// docs/sketch/75-swiftui.axiom); without one a line, unless the text
    /// `Field` starts with a space of its own, as an attribute of HTML does.
    fn between(&self, template: &Option<String>) -> String {
        if let Some(said) = self.said(&[], "Between") {
            return said;
        }
        match template {
            Some(text) if text.starts_with(char::is_whitespace) => String::new(),
            _ => "\n".to_string(),
        }
    }
    /// The sets whose words a member of the field `declared` is written
    /// with: the set the field is of (`set`, or each set its type names,
    /// `Ink | Faded`), and then every set that one is written from, in the
    /// order they are named (`Length = Space | 0..999` is written with the
    /// words of Length and then with those of Space,
    /// docs/sketch/75-swiftui.axiom). With them, the members those sets
    /// list. A set is a word with a capital letter that names one thing.
    fn sets_of(&self, set: Option<&str>, declared: &Declaration) -> (Vec<String>, Vec<String>) {
        let capital = |word: &str| word.chars().next().is_some_and(char::is_uppercase);
        let starts: Vec<String> = match set {
            Some(set) => vec![set.to_string()],
            None => declared
                .annotation
                .iter()
                .flatten()
                .filter(|t| t.kind == "id" && capital(&t.text))
                .map(|t| t.text.clone())
                .collect(),
        };
        let key = (
            format!("{}#{}", declared.uri, declared.start),
            starts.join("|"),
        );
        if let Some(known) = self.sets.borrow().get(&key) {
            return known.clone();
        }
        let mut sets = vec![];
        let mut members = vec![];
        let mut open: Vec<(String, Declaration, usize)> = starts
            .into_iter()
            .rev()
            .map(|name| (name, declared.clone(), 0))
            .collect();
        while let Some((name, owner, depth)) = open.pop() {
            if sets.contains(&name) {
                continue;
            }
            sets.push(name.clone());
            let found = self.analysis.named(std::slice::from_ref(&name), &owner);
            let [decl] = found.as_slice() else {
                continue;
            };
            let mut inner = vec![];
            for t in decl.value.iter().flatten().filter(|t| t.kind == "id") {
                let one = self
                    .analysis
                    .named(std::slice::from_ref(&t.text), decl)
                    .len()
                    == 1;
                if capital(&t.text) && one && depth < 4 {
                    inner.push((t.text.clone(), decl.clone(), depth + 1));
                } else if !members.contains(&t.text) {
                    members.push(t.text.clone());
                }
            }
            // The last one pushed is taken first: keep the order written.
            open.extend(inner.into_iter().rev());
        }
        self.sets
            .borrow_mut()
            .insert(key, (sets.clone(), members.clone()));
        (sets, members)
    }
    /// The word of the destination for the member `said` of a field: by
    /// the field, then by its set and the sets that one is written from.
    fn word_for(
        &self,
        field: &str,
        set: Option<&str>,
        declared: Option<&Declaration>,
        said: &str,
    ) -> Option<String> {
        if let Some(word) = self.said(&[field], said) {
            return Some(word);
        }
        if let Some(word) = set.and_then(|set| self.said(&[set], said)) {
            return Some(word);
        }
        let (sets, _) = self.sets_of(set, declared?);
        sets.iter().find_map(|set| self.said(&[set.as_str()], said))
    }
    /// The index of the words the destination writes for each member of the
    /// set of `field`, when it has words for any of them.
    fn words_for(
        &mut self,
        field: &str,
        set: Option<&str>,
        declared: Option<&Declaration>,
    ) -> Option<usize> {
        let mut members = match declared {
            Some(declared) => self.sets_of(set, declared).1,
            None => vec![],
        };
        if set == Some("Bool") || members.is_empty() {
            members.extend(["true".to_string(), "false".to_string()]);
        }
        let mut words = BTreeMap::new();
        for member in members {
            if let Some(word) = self.word_for(field, set, declared, &member) {
                words.insert(member, word);
            }
        }
        if words.is_empty() {
            return None;
        }
        if let Some(at) = self.words.iter().position(|w| *w == words) {
            return Some(at);
        }
        self.words.push(words);
        Some(self.words.len() - 1)
    }
    /// What the value `name` of the file of `d` holds now, when the file
    /// declares one at its top.
    fn current(&self, d: &Declaration, name: &str) -> Option<Value> {
        let model = self.analysis.model(&d.uri)?;
        crate::events::value_of_file(model, name)?;
        if self.marking {
            return Some(Value::Text(crate::events::marked(name)));
        }
        crate::events::now(&self.state, model, name)
    }
    /// A text of the structure with `$value` swapped for what that value of
    /// its file holds now: `Label "Pressed $count times"`. A `$word` that
    /// names no value stays as it is written.
    fn filled_in(&self, d: &Declaration, text: &str) -> String {
        if !text.contains('$') {
            return text.to_string();
        }
        let mut out = String::new();
        let mut rest = text;
        while let Some(at) = rest.find('$') {
            out.push_str(&rest[..at]);
            let after = &rest[at + 1..];
            let length = after
                .char_indices()
                .find(|(i, c)| !(c.is_alphabetic() || *c == '_' || *i > 0 && c.is_ascii_digit()))
                .map_or(after.len(), |(i, _)| i);
            let word = &after[..length];
            let now = (length > 0)
                .then(|| self.current(d, word))
                .flatten()
                .and_then(|v| crate::events::shown(&v));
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
    /// Whether `field` is one the instance sets or its type declares.
    fn has_field(&self, d: &Declaration, ty: &Declaration, field: &str) -> bool {
        [(d, &d.path), (ty, &ty.path)]
            .into_iter()
            .any(|(at, scope)| {
                self.analysis
                    .model(&at.uri)
                    .is_some_and(|m| Self::values(m, scope).any(|f| f.name == field))
            })
    }
    /// What a plain value holds, as it is written out: `$value`. The
    /// destination may have a word for it, in a block named like its type.
    fn value(&mut self, d: &Declaration, ty: &Declaration) -> String {
        let word = |member: &str| self.said(&[ty.name.as_str()], member);
        match scalar(d, FieldBinding) {
            Some((EmptyScalar, _)) => {
                self.note(d, "render-open", format!("{} has no value yet.", d.name));
                String::new()
            }
            Some((NamedScalar, text)) => word(&text).unwrap_or(text),
            Some((QuotedScalar, text)) => word(&text).unwrap_or_else(|| self.escaped(&text)),
            Some((NumericScalar, text)) => text,
            _ => {
                self.note(
                    d,
                    "render-value",
                    format!("{} is not one text, number or name.", d.name),
                );
                String::new()
            }
        }
    }
    /// The instances written directly inside `d`, in the order of the text.
    fn children(&self, d: &Declaration) -> Vec<&'a Declaration> {
        let mut parts: Vec<_> = self
            .analysis
            .model(&d.uri)
            .into_iter()
            .flat_map(|m| &m.declarations)
            .filter(|c| instance_kind(&c.kind) && c.scope == d.path)
            .collect();
        parts.sort_by_key(|c| c.start);
        parts
    }
    fn join_children(&self, mut parts: Vec<String>) -> String {
        if let Some(separator) = self.said(&[], "BetweenChildren") {
            return parts.join(&separator);
        }
        parts.retain(|text| !text.is_empty());
        parts.join("\n")
    }
    fn node(&mut self, d: &Declaration, depth: usize) -> String {
        let children = |r: &mut Self| {
            if depth >= DEPTH {
                return String::new();
            }
            let parts = r
                .children(d)
                .into_iter()
                .map(|c| r.node(c, depth + 1))
                .collect();
            r.join_children(parts)
        };
        let Some(ty) = self.type_of(d) else {
            self.note(
                d,
                "render-missing",
                format!("{} is not an instance of one set that is declared.", d.name),
            );
            return children(self);
        };
        let Some(template) = self.said(&[], &ty.name) else {
            // A part the destination has no text for is written through the
            // function on its type (docs/sketch/64-components.axiom).
            if let Some(f) = self.function_for(d, &ty) {
                return self.part_through(d, &f, depth);
            }
            let way = self
                .analysis
                .model(&ty.uri)
                .and_then(|m| m.declarations.iter().find(|t| t.start == ty.start))
                .and_then(|ty| self.elsewhere(ty));
            if let Some(way) = way {
                if let Ok(mut other) = Renderer::new(self.analysis, way) {
                    other.given = self.given;
                    let text = other.node(d, depth);
                    self.notes.append(&mut other.notes);
                    return text;
                }
            }
            if self.missing.insert(ty.name.clone()) {
                let to = self.to.name.clone();
                self.note(
                    d,
                    "render-missing",
                    format!("{to} has no text for {}.", ty.name),
                );
            }
            return children(self);
        };
        self.fill(&template, &mut |r, word| match word {
            "name" => {
                let name = if let Some(parts) = crate::inline::parts(d) {
                    let held = r.held(d);
                    crate::inline::compose(
                        parts,
                        |path| crate::inline::binding(r.analysis, d, path, &held),
                        None,
                    )
                    .unwrap_or_else(|| {
                        r.note(d, "render-open", "Cannot resolve a Label text part.".into());
                        String::new()
                    })
                } else {
                    r.filled_in(d, &said(d))
                };
                r.escaped(&name)
            }
            "children" if r.alone => String::new(),
            "children" => children(r),
            "value" if !r.has_field(d, &ty, "value") => r.value(d, &ty),
            "fields" if !r.has_field(d, &ty, "fields") => r.fields(d, &ty),
            field if !r.has_field(d, &ty, field) => match r.word_of_set(field, 0) {
                Some(word) => word,
                None => r.field(d, &ty, field),
            },
            field => r.field(d, &ty, field),
        })
    }
    /// `$fields`: every field the instance sets itself, in the order it is
    /// written, each through the text `Field` of the destination, in which
    /// `$name` is the name of the field and `$value` what it is written as
    /// (as `$field` would write it). One field to a line; without a text
    /// `Field`, `name: value`. This is how a rule of a style sheet writes the
    /// properties it sets and no other (lib/css.axiom).
    fn fields(&mut self, d: &Declaration, ty: &Declaration) -> String {
        let analysis = self.analysis;
        let mut own: Vec<&Declaration> = analysis
            .model(&d.uri)
            .into_iter()
            .flat_map(|m| Self::values(m, &d.path))
            .filter(|f| f.value.is_some())
            .collect();
        own.sort_by_key(|f| f.start);
        let template = self.said(&[], "Field");
        let mut lines = Vec::new();
        for f in own {
            let value = self.field(d, ty, &f.name);
            let name = spoken(&f.name);
            lines.push(self.field_line(d, &template, &name, value));
        }
        lines.join(&self.between(&template))
    }
    /// One field of `$fields`, through the text `Field` of the destination.
    fn field_line(
        &mut self,
        d: &Declaration,
        template: &Option<String>,
        name: &str,
        value: String,
    ) -> String {
        match template {
            Some(text) => self.fill(text, &mut |r, word| match word {
                "name" => r.escaped(name),
                "value" => value.clone(),
                other if r.word_of_set(other, 0).is_some() => {
                    r.word_of_set(other, 0).unwrap_or_default()
                }
                other => {
                    r.note(
                        d,
                        "render-unknown",
                        format!(
                            "The text for Field asks for ${other}, which a field does not have."
                        ),
                    );
                    String::new()
                }
            }),
            None => format!("{name}: {value}"),
        }
    }
}

impl<'a> Renderer<'a> {
    fn new(analysis: &'a Analysis, to: &'a Declaration) -> Result<Self, String> {
        let home = analysis
            .model(&to.uri)
            .ok_or_else(|| "The destination is in no file that was read.".to_string())?;
        let mut scope = to.path.clone();
        scope.push("escape".into());
        let mut escape: Vec<(String, String)> = Renderer::values(home, &scope)
            .filter_map(|d| {
                // The name is what stands between its quotes: `\"` is one quote.
                let from = said(d);
                Some((from, Renderer::written(d)?))
            })
            .filter(|(from, _)| !from.is_empty())
            .collect();
        escape.sort_by(|a, b| b.0.len().cmp(&a.0.len()).then(a.0.cmp(&b.0)));
        Ok(Renderer {
            analysis,
            to,
            home,
            escape,
            notes: vec![],
            missing: BTreeSet::new(),
            alone: false,
            given: &[],
            state: crate::events::state(),
            marking: false,
            words: vec![],
            pressed: false,
            script: String::new(),
            data: None,
            open: vec![],
            variants: 0,
            icon_ids: BTreeSet::new(),
            sets: Default::default(),
        })
    }
    /// The script of the page, when a part of `root` says what an event
    /// does, the destination has a text `Script` and the page is no preview
    /// of the editor (docs/sketch/62-events.axiom, point 6). `$value` in it
    /// is what the page works with: the structure as written with a mark
    /// where a value of the file stands, the values as they start, the lines
    /// of each event, and the escape of the destination.
    fn script_for(&mut self, root: &Declaration) {
        if !self.pressed || self.alone || crate::events::in_preview() {
            return;
        }
        // The script is a text `Script` of the destination, or a part of
        // the set `Script` the destination's file knows, which the frame
        // hands to the part it puts around the structure
        // (docs/sketch/74-page.axiom).
        let text = self.said(&[], "Script");
        if text.is_none() && self.set_named("Script").is_none() {
            return;
        }
        let Some(model) = self.analysis.model(&root.uri) else {
            return;
        };
        let mut marked = match Renderer::new(self.analysis, self.to) {
            Ok(marked) => marked,
            Err(_) => return,
        };
        marked.marking = true;
        marked.given = self.given;
        let template = marked.node(root, 0);
        for what in std::mem::take(&mut marked.open) {
            self.note(root, "render-open", format!("The page shows {what}"));
        }
        let (events, state, open) = crate::events::page(self.analysis, model, root);
        for why in open {
            self.note(root, "render-open", format!("The page leaves out {why}"));
        }
        let data = serde_json::json!({
            "template": template,
            "mark": crate::events::MARKS.iter().map(char::to_string).collect::<Vec<_>>(),
            "state": state,
            "events": events,
            "escape": self.escape,
            "words": marked.words,
        });
        // A script ends at the first `</`, so the data says `<` another way.
        let json = data.to_string().replace('<', "\\u003c");
        match text {
            Some(text) => {
                self.script = self.fill(&text, &mut |_, word| match word {
                    "value" => json.clone(),
                    _ => String::new(),
                });
            }
            None => self.data = Some(json),
        }
    }
    /// The one set named `name` that the file of the destination knows.
    fn set_named(&self, name: &str) -> Option<&'a Declaration> {
        let found = self.analysis.named(&[name.to_string()], self.to);
        let [one] = found.as_slice() else {
            return None;
        };
        self.analysis
            .model(&one.uri)?
            .declarations
            .iter()
            .find(|t| t.start == one.start && t.kind == "set")
    }
    /// `$Document` in a frame (docs/sketch/74-page.axiom): one part of the set
    /// that word names, named as the root of the structure and holding it,
    /// drawn as any part is. After the structure it holds the script of
    /// the page, a part of the set `Script`, where there is one.
    fn around(&mut self, at: &Declaration, word: &str, name: &str, inner: &str) -> String {
        let Some(ty) = self.set_named(word) else {
            self.note(
                at,
                "render-unknown",
                format!(
                    "The frame of {} asks for ${word}, which is no set its file knows.",
                    self.to.name
                ),
            );
            return inner.to_string();
        };
        let place = |ty: &Declaration| crate::evaluate::Place {
            uri: ty.uri.clone(),
            start: ty.start,
        };
        let mut children = vec![Value::Text(HERE.to_string())];
        let script = self.data.take().zip(self.set_named("Script"));
        if let Some((data, script)) = script {
            children.push(Value::Instance {
                ty: script.name.clone(),
                set: Some(place(script)),
                name: Some(name.to_string()),
                fields: vec![("value".to_string(), Value::Text(data))],
                children: vec![],
            });
        }
        let part = Value::Instance {
            ty: ty.name.clone(),
            set: Some(place(ty)),
            name: Some(name.to_string()),
            fields: vec![],
            children,
        };
        self.node_value(&part, at, 0).replacen(HERE, inner, 1)
    }
    /// A part this destination has no text and no function for, written by
    /// the one other destination in the file of its type that has a text
    /// for it: a sheet of axiom:css in a page. What that one writes stands
    /// as it is written (docs/sketch/74-page.axiom).
    fn elsewhere(&self, ty: &Declaration) -> Option<&'a Declaration> {
        let analysis = self.analysis;
        let mut ways = crate::embed::destinations(analysis.model(&ty.uri)?).filter(|to| {
            !(to.uri == self.to.uri && to.path == self.to.path)
                && crate::embed::has_text(analysis, to, &ty.name)
        });
        let way = ways.next()?;
        ways.next().is_none().then_some(way)
    }
    /// The whole structure inside the `frame` of the destination, when it has
    /// one (docs/sketch/47-components.axiom): the page around a structure of
    /// components, with what they look like. `$children` is the structure,
    /// `$name` the name of its root.
    fn framed(&mut self, at: &Declaration, name: &str, inner: String) -> String {
        let Some(frame) = self.said(&[], "frame") else {
            return inner;
        };
        self.fill(&frame, &mut |r, word| match word {
            "name" => r.escaped(name),
            "children" => inner.clone(),
            part if part.chars().next().is_some_and(char::is_uppercase) => {
                r.around(at, part, name, &inner)
            }
            "script" => r.script.clone(),
            "state" => r.native_state(at),
            other if r.word_of_set(other, 0).is_some() => {
                r.word_of_set(other, 0).unwrap_or_default()
            }
            other => {
                r.note(
                    at,
                    "render-unknown",
                    format!(
                        "The frame of {} asks for ${other}, which a frame does not have.",
                        r.to.name
                    ),
                );
                String::new()
            }
        })
    }
    /// Whether the destination follows the values of the file in its own
    /// language (docs/sketch/72-native-state.axiom): it has a text `Read`,
    /// how a value is read where it stands (`app.$name` in SwiftUI). Then
    /// every value of the file in the structure is written as that language
    /// reads it, the frame declares them through the text `State`, and an
    /// event writes its lines through `Set` as `$do` of the text `Event`.
    fn native(&self) -> bool {
        !self.alone && self.said(&[], "Read").is_some()
    }
    /// The text `name` of the destination with `$name` and `$value` filled in.
    fn native_said(&mut self, text: &str, name: &str, value: &str) -> String {
        let Some(template) = self.said(&[], text) else {
            return value.to_string();
        };
        self.fill(&template, &mut |_, word| match word {
            "name" => name.to_string(),
            "value" => value.to_string(),
            _ => String::new(),
        })
    }
    /// A value of the file as the destination reads it: `Read`, or `Shown`
    /// where it is needed as a text.
    fn native_read(&mut self, name: &str, as_text: bool) -> String {
        if as_text && self.said(&[], "Shown").is_some() {
            return self.native_said("Shown", name, "");
        }
        self.native_said("Read", name, "")
    }
    /// A text as a literal of the destination's language.
    fn native_literal(&self, text: &str) -> String {
        format!("\"{}\"", self.escaped(text))
    }
    fn native_number(x: f64) -> String {
        let said = crate::evaluate::said(x);
        if said.contains(['.', 'e', 'E']) {
            said
        } else {
            format!("{said}.0")
        }
    }
    /// One line of an event (a tree of `events::tree`) as an expression.
    fn native_expression(&mut self, tree: &serde_json::Value) -> String {
        let Some(list) = tree.as_array() else {
            return String::new();
        };
        let op = list.first().and_then(|o| o.as_str()).unwrap_or_default();
        let at = |i: usize| list.get(i).cloned().unwrap_or_default();
        match (op, list.len()) {
            ("n", 2) => Self::native_number(at(1).as_f64().unwrap_or_default()),
            ("t", 2) => self.native_literal(at(1).as_str().unwrap_or_default()),
            ("w", 2) => self.native_literal(at(1).as_str().unwrap_or_default()),
            ("b", 2) => at(1).as_bool().unwrap_or_default().to_string(),
            ("v", 2) => self.native_read(at(1).as_str().unwrap_or_default(), false),
            ("not", 2) => format!("!({})", self.native_expression(&at(1))),
            ("neg", 2) => format!("-({})", self.native_expression(&at(1))),
            (op, 3) => {
                let op = match op {
                    "or" => "||",
                    "and" => "&&",
                    other => other,
                };
                let left = self.native_expression(&at(1));
                let right = self.native_expression(&at(2));
                format!("({left} {op} {right})")
            }
            _ => String::new(),
        }
    }
    /// `$do` of the text `Event`: what the event changes, one `Set` for
    /// each value, in the order the part writes them.
    fn native_do(&mut self, d: &Declaration, event: &str) -> String {
        let analysis = self.analysis;
        let Some(model) = analysis.model(&d.uri) else {
            return String::new();
        };
        let mut lines = vec![];
        if let Some((name, change)) = crate::events::bound(analysis, model, d, event) {
            let read = self.native_read(&name, false);
            let value = match change {
                crate::events::Change::Flip => match crate::events::now(&[], model, &name) {
                    Some(Value::Truth(_)) => Some(format!("!{read}")),
                    _ => Some(format!("({read} == \"on\" ? \"off\" : \"on\")")),
                },
                crate::events::Change::Choose(it) => Some(self.native_literal(&it)),
                crate::events::Change::Take => None,
            };
            if let Some(value) = value {
                lines.push(self.native_said("Set", &name, &value));
            }
        }
        if let Some(block) = crate::events::block(model, d, event) {
            let changed: Vec<&Declaration> = model
                .declarations
                .iter()
                .filter(|l| l.kind == "value" && l.scope == block.path)
                .collect();
            for line in changed {
                match crate::events::tree(model, line) {
                    Ok(tree) => {
                        let value = self.native_expression(&tree);
                        lines.push(self.native_said("Set", &line.name, &value));
                    }
                    Err(why) => self.note(line, "render-open", why),
                }
            }
        }
        lines.join("; ")
    }
    /// `$state` in the frame: each value the file of `at` writes at its top
    /// as one number, truth, text or word, through the text `State`, with
    /// `$kind` the word of `Words kind` for `number`, `truth` or `text`.
    fn native_state(&mut self, at: &Declaration) -> String {
        if !self.native() {
            return String::new();
        }
        let analysis = self.analysis;
        let Some(model) = analysis.model(&at.uri) else {
            return String::new();
        };
        let Some(template) = self.said(&[], "State") else {
            return String::new();
        };
        let mut out = vec![];
        for v in model
            .declarations
            .iter()
            .filter(|v| v.kind == "value" && v.scope.is_empty())
        {
            let (kind, value) = match crate::events::now(&[], model, &v.name) {
                Some(Value::Number(x)) => ("number", Self::native_number(x)),
                Some(Value::Truth(b)) => ("truth", b.to_string()),
                Some(Value::Text(t)) | Some(Value::Name(t)) => ("text", self.native_literal(&t)),
                _ => continue,
            };
            let kind = self
                .said(&["kind"], kind)
                .unwrap_or_else(|| kind.to_string());
            let name = v.name.clone();
            out.push(self.fill(&template, &mut |_, word| match word {
                "name" => name.clone(),
                "kind" => kind.clone(),
                "value" => value.clone(),
                _ => String::new(),
            }));
        }
        out.join("\n")
    }
    /// The structure with each mark of a value swapped for what the
    /// destination reads: inside a quoted text through `InText`, else as
    /// it is; a value held against a part (a Tab of its Tabs) is a
    /// comparison, and a value with words of the destination chooses one.
    fn native_text(&mut self, text: String) -> String {
        if !self.marking || !text.contains(crate::events::MARKS[0]) {
            return text;
        }
        let [open, close, against_mark, words_mark] = crate::events::MARKS;
        let mut out = String::new();
        let mut quoted = false;
        let mut slashes = 0;
        let mut rest = text.as_str();
        while let Some(c) = rest.chars().next() {
            if c == open {
                let Some(end) = rest.find(close) else {
                    out.push_str(rest);
                    break;
                };
                let inner = rest[c.len_utf8()..end].to_string();
                rest = &rest[end + close.len_utf8()..];
                let (head, k) = match inner.split_once(words_mark) {
                    Some((head, k)) => (head.to_string(), k.parse::<usize>().ok()),
                    None => (inner.clone(), None),
                };
                let (name, against) = match head.split_once(against_mark) {
                    Some((name, it)) => (name.to_string(), Some(it.to_string())),
                    None => (head, None),
                };
                let words = k.and_then(|k| self.words.get(k).cloned());
                let shown = self.native_read(&name, true);
                let expression = match (&against, &words) {
                    (Some(it), Some(words)) => {
                        let on = words.get("on").cloned().unwrap_or_else(|| "true".into());
                        let off = words.get("off").cloned().unwrap_or_else(|| "false".into());
                        format!("({shown} == {} ? {on} : {off})", self.native_literal(it))
                    }
                    (Some(it), None) => {
                        format!(
                            "({shown} == {} ? \"on\" : \"off\")",
                            self.native_literal(it)
                        )
                    }
                    (None, Some(words)) if !words.is_empty() => {
                        let mut chain = String::new();
                        let last = words.values().last().cloned().unwrap_or_default();
                        for (member, word) in words.iter().take(words.len() - 1) {
                            chain.push_str(&format!(
                                "{shown} == {} ? {word} : ",
                                self.native_literal(member)
                            ));
                        }
                        format!("({chain}{last})")
                    }
                    _ if quoted => shown,
                    _ => self.native_read(&name, false),
                };
                if quoted {
                    out.push_str(&self.native_said("InText", &name, &expression));
                } else {
                    out.push_str(&expression);
                }
                slashes = 0;
                continue;
            }
            if c == '"' && slashes % 2 == 0 {
                quoted = !quoted;
            }
            slashes = if c == '\\' { slashes + 1 } else { 0 };
            out.push(c);
            rest = &rest[c.len_utf8()..];
        }
        out
    }
    fn done(self, mut text: String) -> Rendered {
        if !text.ends_with('\n') || self.said(&[], "BetweenChildren").is_some() {
            text.push('\n');
        }
        Rendered {
            text,
            notes: self.notes,
        }
    }
    /// What a destination that follows the values of the file itself could
    /// not write as the app will show it: said, where a page says it with
    /// its script (`script_for`).
    fn say_open(&mut self, root: &Declaration) {
        if !self.marking {
            return;
        }
        for what in std::mem::take(&mut self.open) {
            self.note(root, "render-open", format!("The app shows {what}"));
        }
    }
    /// A text of the destination with each `$word` swapped for `piece(word)`;
    /// `$$` is one dollar sign.
    fn fill(&mut self, template: &str, piece: &mut dyn FnMut(&mut Self, &str) -> String) -> String {
        let mut out = String::new();
        let mut rest = template;
        while let Some(at) = rest.find('$') {
            out.push_str(&rest[..at]);
            rest = &rest[at + 1..];
            if let Some(after) = rest.strip_prefix('$') {
                out.push('$');
                rest = after;
                continue;
            }
            let length = rest
                .char_indices()
                .find(|(i, c)| !(c.is_alphabetic() || *c == '_' || *i > 0 && c.is_ascii_digit()))
                .map_or(rest.len(), |(i, _)| i);
            if length == 0 {
                out.push('$');
                continue;
            }
            let (word, after) = rest.split_at(length);
            rest = after;
            let text = piece(self, word);
            put(&mut out, &text);
        }
        out.push_str(rest);
        out
    }
    /// The function that draws `ty`, seen from the file of `at`, then from
    /// the file of the destination, which maps the parts of another file
    /// onto its own (docs/sketch/75-swiftui.axiom), and then from the file
    /// that writes the type; two in one file are said and none is used.
    fn function_for(&mut self, at: &Declaration, ty: &Declaration) -> Option<Declaration> {
        let from = [at.uri.as_str(), self.to.uri.as_str()];
        match crate::embed::function_on(self.analysis, &from, ty) {
            Ok(found) => found,
            Err(several) => {
                // More than one function on the type, one for each language
                // it is written in: the one whose result this destination
                // has a text for (docs/sketch/66-mappings.axiom).
                let fitting: Vec<&Declaration> = several
                    .iter()
                    .filter(|f| {
                        plain_path(&crate::flow::contract(f).output)
                            .and_then(|path| path.last().cloned())
                            .is_some_and(|word| self.said(&[], &word).is_some())
                    })
                    .collect();
                if let [one] = fitting.as_slice() {
                    return Some((*one).clone());
                }
                let names: Vec<String> = several.iter().map(|f| f.name.clone()).collect();
                if self.missing.insert(ty.name.clone()) {
                    self.note(
                        at,
                        "render-missing",
                        format!(
                            "{} each draw {}; none is used.",
                            names.join(" and "),
                            ty.name
                        ),
                    );
                }
                None
            }
        }
    }
    /// What the values of the file of `d` hold now, for a function that
    /// draws a part: as the state says, else as the file writes them. A page
    /// that fills its values in itself gets the mark of each instead.
    fn held(&self, d: &Declaration) -> Vec<(String, Value)> {
        let Some(model) = self.analysis.model(&d.uri) else {
            return vec![];
        };
        model
            .declarations
            .iter()
            .filter(|v| v.kind == "value" && v.scope.is_empty())
            .filter_map(|v| {
                let now = crate::events::now(&self.state, model, &v.name)?;
                let value = if self.marking {
                    Value::Text(crate::events::marked(&v.name))
                } else {
                    now
                };
                Some((v.name.clone(), value))
            })
            .collect()
    }
    /// The part `d` written through the function `f` on its type: the part
    /// as a value, as it stands now, and what the function makes of it
    /// through the texts of the destination.
    fn part_through(&mut self, d: &Declaration, f: &Declaration, depth: usize) -> String {
        let held = self.held(d);
        // What the program gives for this render reaches the function as
        // the part's own fields do.
        let handed: Vec<_> = self
            .given
            .iter()
            .map(|g| {
                let value = match &g.value {
                    GivenValue::Member(member) => Value::Name(member.clone()),
                    GivenValue::Text(text) => Value::Text(text.clone()),
                };
                (g.at.clone(), g.field.clone(), value)
            })
            .collect();
        let found = match crate::evaluate::instance_now(self.analysis, d, &held, &handed) {
            Outcome::Worked(mut value) => {
                if self.alone {
                    if let Value::Instance { children, .. } = &mut value {
                        children.clear();
                    }
                }
                self.made(f, value, d, depth)
            }
            Outcome::Stopped(why) => Err(why),
            Outcome::NotWorked => Err("it is written in a way that is not worked out yet.".into()),
        };
        match found {
            Ok(text) => text,
            // A page cannot follow it: the part is written as it starts.
            Err(why) if self.marking => {
                self.open.push(format!("{} as it starts: {why}", d.name));
                self.marking = false;
                let text = self.part_through(d, f, depth);
                self.marking = true;
                text
            }
            Err(why) => {
                self.note(
                    d,
                    "render-value",
                    format!("{} of {}: {why}", f.name, d.name),
                );
                String::new()
            }
        }
    }
    /// What the function `f` makes of `value`, written out. In a page that
    /// fills its values in itself, a value of the file that the function
    /// only hands on stays a mark; where it works with one (`if r.selected
    /// == on`), the part is worked out once for each member the field that
    /// holds it can be, and the page chooses: no function runs in the page.
    fn made(
        &mut self,
        f: &Declaration,
        value: Value,
        at: &Declaration,
        depth: usize,
    ) -> Result<String, String> {
        if depth >= DEPTH {
            return Err(format!("more than {DEPTH} parts deep."));
        }
        let stopped = match crate::evaluate::made_by(self.analysis, f, value.clone()) {
            Outcome::Worked(made) => return Ok(self.node_value(&made, at, depth + 1)),
            Outcome::Stopped(why) => why,
            Outcome::NotWorked => {
                return Err(format!(
                    "{} is written in a way that is not worked out yet.",
                    f.name
                ))
            }
        };
        // The function works with a value the page fills in.
        if !self.marking || !stopped.starts_with(crate::evaluate::MARKED) {
            return Err(stopped);
        }
        self.variants += 1;
        if self.variants > 512 {
            return Err("more than 512 ways the page could show its parts.".into());
        }
        // The first field that holds a value of the file and can be one of
        // a few members: a field that holds a text or a number the function
        // only hands on (`value = i.text`) is passed over.
        let live = live_fields(&value);
        if live.is_empty() {
            return Err(stopped);
        }
        let mut chosen = None;
        let mut why = String::new();
        for (field, name, against) in live {
            let members = match &against {
                Some(_) => Some(vec!["on".to_string(), "off".to_string()]),
                None => self.members_of(&value, &field),
            };
            match members {
                Some(members) if members.len() <= 16 => {
                    chosen = Some((field, name, against, members));
                    break;
                }
                Some(_) if why.is_empty() => {
                    why = format!("{field} holds {name}, which has more than 16 members.");
                }
                None if why.is_empty() => {
                    why = format!("{field} holds {name}, which is not one of a few members.");
                }
                _ => {}
            }
        }
        let Some((field, name, against, members)) = chosen else {
            return Err(why);
        };
        let mut words = BTreeMap::new();
        for member in members {
            let mut one = value.clone();
            let now = crate::events::read(&member);
            if let Value::Instance { fields, .. } = &mut one {
                for slot in fields.iter_mut().filter(|(name, _)| *name == field) {
                    slot.1 = now.clone();
                }
            }
            let key = crate::events::shown(&now).unwrap_or(member);
            words.insert(key, self.made(f, one, at, depth)?);
        }
        self.words.push(words);
        Ok(crate::events::marked_as(
            &name,
            against.as_deref(),
            Some(self.words.len() - 1),
        ))
    }
    /// The set a value that was worked out is an instance of.
    fn set_of(&self, v: &Value) -> Option<&'a Declaration> {
        let Value::Instance {
            set: Some(place), ..
        } = v
        else {
            return None;
        };
        self.analysis
            .model(&place.uri)?
            .declarations
            .iter()
            .find(|t| t.start == place.start && t.kind == "set")
    }
    /// The field `field` as the set `ty` declares it.
    fn declared(&self, ty: &Declaration, field: &str) -> Option<&'a Declaration> {
        self.analysis
            .model(&ty.uri)?
            .declarations
            .iter()
            .find(|f| f.kind == "value" && f.scope == ty.path && f.name == field)
    }
    /// The members the field `field` of an instance can be, when its set
    /// lists them.
    fn members_of(&self, v: &Value, field: &str) -> Option<Vec<String>> {
        let declared = self.declared(self.set_of(v)?, field)?;
        self.analysis
            .finite_values(declared.annotation.as_deref()?, declared)
    }
    /// A value that was worked out: an instance through the text of its
    /// type, or through the function on its type where the destination has
    /// no text for it; anything else as it is said.
    fn node_value(&mut self, v: &Value, at: &Declaration, depth: usize) -> String {
        if let Value::List(all) = v {
            let parts = all.iter().map(|c| self.node_value(c, at, depth)).collect();
            return self.join_children(parts);
        }
        // A part a file declares stands here as the part it is.
        if let Value::Part { uri, path } = v {
            let analysis = self.analysis;
            let declared = analysis.model(uri).and_then(|m| {
                m.declarations
                    .iter()
                    .find(|d| instance_kind(&d.kind) && d.path == *path)
            });
            return match declared {
                Some(d) if depth < DEPTH => self.node(d, depth + 1),
                _ => String::new(),
            };
        }
        if let Value::SvgIcon(body) = v {
            let svg = format!(
                r#"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{body}</svg>"#
            );
            return self.icon_text("fragment", svg).unwrap_or_else(|why| {
                self.note(at, "render-value", why);
                String::new()
            });
        }
        // An icon is written as its picture; one without a shape draws
        // nothing (`none`).
        if let Value::Icon { uri, path } = v {
            let scope: Vec<String> = path.split('.').map(str::to_string).collect();
            let drawn = self
                .analysis
                .model(uri)
                .is_some_and(|m| m.declarations.iter().any(|d| d.scope == scope));
            if !drawn {
                return String::new();
            }
            return match self
                .picture(uri, path)
                .and_then(|svg| self.icon_text("geometry", svg))
            {
                Ok(svg) => svg,
                Err(why) => {
                    self.note(at, "render-value", format!("the icon {path}: {why}"));
                    String::new()
                }
            };
        }
        let Value::Instance {
            ty,
            name,
            fields,
            children,
            ..
        } = v
        else {
            if let Value::Text(text) = v {
                let text = self.closed(at, text);
                return self.escaped(&text);
            }
            return self.plain(v, &[]);
        };
        let inside = |r: &mut Self| {
            if depth >= DEPTH {
                return String::new();
            }
            let parts = children
                .iter()
                .map(|c| r.node_value(c, at, depth + 1))
                .collect();
            r.join_children(parts)
        };
        let set = self.set_of(v);
        let word = ty.rsplit('.').next().unwrap_or(ty).to_string();
        let Some(template) = self.said(&[], &word) else {
            if let Some(f) = set.and_then(|set| self.function_for(at, set)) {
                return match self.made(&f, v.clone(), at, depth) {
                    Ok(text) => text,
                    Err(why) if self.marking => {
                        self.open.push(format!("no {word} of {}: {why}", f.name));
                        String::new()
                    }
                    Err(why) => {
                        self.note(at, "render-value", format!("{} of a {word}: {why}", f.name));
                        String::new()
                    }
                };
            }
            if let Some(way) = set.and_then(|set| self.elsewhere(set)) {
                if let Ok(mut other) = Renderer::new(self.analysis, way) {
                    let text = other.node_value(v, at, depth);
                    self.notes.append(&mut other.notes);
                    return text;
                }
            }
            if self.missing.insert(word.clone()) {
                let to = self.to.name.clone();
                self.note(
                    at,
                    "render-missing",
                    format!("{to} has no text for {word}."),
                );
            }
            return inside(self);
        };
        self.fill(&template, &mut |r, part| match part {
            "name" => r.escaped(name.as_deref().unwrap_or_default()),
            "children" => inside(r),
            // `$fields`: every field the value holds that is no event, each
            // through the text `Field`, as a declared instance writes those
            // it sets (an element of HTML and its attributes).
            "fields" if !fields.iter().any(|(f, _)| f == "fields") => {
                let template = r.said(&[], "Field");
                let mut lines = Vec::new();
                for (field, value) in fields {
                    // An event is written where the text asks for it, and
                    // a field this part leaves open itself is no field it
                    // sets. One that another part left open and a function
                    // handed on is written, empty, and said.
                    let own = name.as_deref().is_some_and(|name| {
                        matches!(value, Value::Text(t)
                            if t.starts_with(&format!("{}{name} leaves ", crate::evaluate::OPEN[0])))
                    });
                    if own || matches!(value, Value::Event { .. }) {
                        continue;
                    }
                    // An event that could not be worked out is said where
                    // the text asks for it, and is no field either.
                    if set.is_some_and(|ty| crate::events::is_event(r.analysis, ty, field)) {
                        continue;
                    }
                    let written = r.field_value(value, field, set, at, depth);
                    lines.push(r.field_line(at, &template, field, written));
                }
                lines.join(&r.between(&template))
            }
            field => match fields.iter().find(|(f, _)| f == field) {
                Some((_, value)) => r.field_value(value, field, set, at, depth),
                None if r.word_of_set(field, 0).is_some() => {
                    r.word_of_set(field, 0).unwrap_or_default()
                }
                // A field the set declares and gives no value: an event
                // nothing is said for writes nothing.
                None if set.is_some_and(|set| r.declared(set, field).is_some()) => {
                    let event = set.is_some_and(|set| crate::events::is_event(r.analysis, set, field));
                    if !event {
                        r.note(at, "render-open", format!("A {word} leaves {field} open."));
                    }
                    String::new()
                }
                None => {
                    r.note(
                        at,
                        "render-unknown",
                        format!("The text for {word} asks for ${field}, which this {word} does not have."),
                    );
                    String::new()
                }
            },
        })
    }
    /// What a field of a value that was worked out is written as: an
    /// instance through its own text, an event through the text `Event` of
    /// the destination, a member as the word of the destination for it, by
    /// the field and then by its set.
    fn field_value(
        &mut self,
        value: &Value,
        field: &str,
        ty: Option<&Declaration>,
        at: &Declaration,
        depth: usize,
    ) -> String {
        match value {
            Value::Instance { .. }
            | Value::List(_)
            | Value::Icon { .. }
            | Value::SvgIcon(_)
            | Value::Part { .. } => self.node_value(value, at, depth + 1),
            Value::Event { at: path, name } => {
                if path.is_empty() {
                    return String::new();
                }
                self.pressed = true;
                // The part that says what the event does: a function
                // handed its event on (`press = b.press`).
                let analysis = self.analysis;
                let part = analysis.model(&at.uri).and_then(|m| {
                    m.declarations
                        .iter()
                        .find(|d| instance_kind(&d.kind) && d.path.join(".") == *path)
                });
                let event = name.clone();
                let path = self.escaped(path);
                let Some(text) = self.said(&[], crate::events::EVENT) else {
                    return path;
                };
                let name = self.escaped(name);
                self.fill(&text, &mut |r, word| match word {
                    "name" => name.clone(),
                    "value" => path.clone(),
                    "do" => part.map_or_else(String::new, |d| r.native_do(d, &event)),
                    _ => String::new(),
                })
            }
            _ => {
                let closed;
                let value = match value {
                    Value::Text(text) if text.contains(crate::evaluate::OPEN[0]) => {
                        closed = Value::Text(self.closed(at, text));
                        &closed
                    }
                    other => other,
                };
                let declared = ty.and_then(|ty| self.declared(ty, field));
                let set = declared
                    .and_then(|f| f.annotation.as_deref())
                    .and_then(plain_path)
                    .and_then(|p| p.last().cloned());
                // A value a page fills in itself, with the words for it.
                if let Value::Text(text) = value {
                    if let Some((name, against)) = crate::events::mark_of(text) {
                        let words = self.words_for(field, set.as_deref(), declared);
                        return crate::events::marked_as(&name, against.as_deref(), words);
                    }
                }
                let said = value.said();
                let word = self.word_for(field, set.as_deref(), declared, &said);
                match (word, value) {
                    (Some(word), _) => word,
                    (None, Value::Number(_) | Value::Truth(_)) => said,
                    (None, _) => self.escaped(&said),
                }
            }
        }
    }
    /// A value that is no instance, with the word of the destination for it
    /// in the block named `block`, when there is one.
    fn plain(&self, v: &Value, block: &[&str]) -> String {
        let said = v.said();
        if !block.is_empty() {
            if let Some(word) = self.said(block, &said) {
                return word;
            }
        }
        match v {
            Value::Number(_) | Value::Truth(_) => said,
            _ => self.escaped(&said),
        }
    }
}

/// The fields of an instance that hold one value of the file as a page
/// marks it: the field, the value, and the name it is held against.
fn live_fields(v: &Value) -> Vec<(String, String, Option<String>)> {
    let Value::Instance { fields, .. } = v else {
        return vec![];
    };
    fields
        .iter()
        .filter_map(|(field, value)| {
            let Value::Text(text) = value else {
                return None;
            };
            let (name, against) = crate::events::mark_of(text)?;
            Some((field.clone(), name, against))
        })
        .collect()
}

/// One declaration by its name at the top of a file: `name` when given,
/// otherwise the only instance the file has at its top.
pub(crate) fn pick<'a>(
    analysis: &'a Analysis,
    uri: &str,
    name: Option<&str>,
    what: &str,
) -> Result<&'a Declaration, String> {
    let model = analysis
        .model(uri)
        .ok_or_else(|| format!("{uri} is not one of the files that were read."))?;
    let Some(name) = name else {
        let top: Vec<_> = model
            .declarations
            .iter()
            .filter(|d| instance_kind(&d.kind) && d.scope.is_empty())
            .collect();
        return match top.as_slice() {
            [one] => Ok(one),
            [] => Err(format!(
                "The file of the {what} has no instance at its top."
            )),
            many => Err(format!(
                "The file of the {what} has more than one instance at its top; name one of: {}.",
                many.iter()
                    .map(|d| d.name.as_str())
                    .collect::<Vec<_>>()
                    .join(", ")
            )),
        };
    };
    let found = analysis.resolve(&Reference {
        start: 0,
        end: 0,
        path: name.split('.').map(str::to_string).collect(),
        scope: vec![],
        uri: uri.to_string(),
        group: model.source.group.clone().unwrap_or_default(),
        role: None,
    });
    let [one] = found.as_slice() else {
        return Err(format!("{name} names no {what}, or more than one."));
    };
    if !instance_kind(&one.kind) {
        return Err(format!(
            "{name} is no instance: a {what} is written as a set and a name."
        ));
    }
    // The declaration as the model holds it, so it lives as long as the analysis.
    analysis
        .model(&one.uri)
        .and_then(|m| {
            m.declarations
                .iter()
                .find(|d| d.start == one.start && d.path == one.path)
        })
        .ok_or_else(|| format!("{name} names no {what}."))
}

/// Writes the structure `view` of the file `uri` out through the destination
/// `to` of the file `to_uri`. A name that is left out means the only instance
/// at the top of its file.
pub fn render(
    analysis: &Analysis,
    uri: &str,
    view: Option<&str>,
    to_uri: &str,
    to: Option<&str>,
) -> Result<Rendered, String> {
    let root = pick(analysis, uri, view, "structure")?;
    let to = pick(analysis, to_uri, to, "destination")?;
    through(analysis, root, to)
}

/// `render`, with fields the program gives for this render over those the
/// text writes (docs/sketch/58-terminal.axiom). A given field of an instance
/// that is not in the structure is left unused; one the type does not have is
/// `render-unknown`, as a text that asks for it is.
pub fn render_given(
    analysis: &Analysis,
    uri: &str,
    view: Option<&str>,
    to_uri: &str,
    to: Option<&str>,
    given: &[Given],
) -> Result<Rendered, String> {
    let root = pick(analysis, uri, view, "structure")?;
    let to = pick(analysis, to_uri, to, "destination")?;
    let mut renderer = Renderer::new(analysis, to)?;
    renderer.given = given;
    for g in given {
        let held = analysis.model(uri).and_then(|m| {
            m.declarations
                .iter()
                .find(|d| instance_kind(&d.kind) && d.path.join(".") == g.at)
        });
        if let Some(d) = held {
            if let Some(ty) = renderer.type_of(d) {
                if !renderer.has_field(d, &ty, &g.field) {
                    renderer.note(
                        d,
                        "render-unknown",
                        format!(
                            "{} is given {}, which {} does not have.",
                            d.name, g.field, ty.name
                        ),
                    );
                }
            }
        }
    }
    renderer.marking = renderer.native();
    let text = renderer.node(root, 0);
    renderer.say_open(root);
    let text = renderer.native_text(text);
    renderer.script_for(root);
    let text = renderer.framed(root, &spoken(&root.name), text);
    Ok(renderer.done(text))
}

/// Writes one declaration, an instance or a plain value, out through a
/// destination. Both are declarations of the files that were read.
pub(crate) fn through<'a>(
    analysis: &'a Analysis,
    root: &'a Declaration,
    to: &'a Declaration,
) -> Result<Rendered, String> {
    let mut renderer = Renderer::new(analysis, to)?;
    renderer.marking = renderer.native();
    let text = renderer.node(root, 0);
    renderer.say_open(root);
    let text = renderer.native_text(text);
    renderer.script_for(root);
    let text = renderer.framed(root, &spoken(&root.name), text);
    Ok(renderer.done(text))
}

/// One instance alone through a destination: the face of a box of a
/// diagram, without what stands inside it (docs/sketch/45-hierarchy.axiom).
pub(crate) fn through_alone<'a>(
    analysis: &'a Analysis,
    root: &'a Declaration,
    to: &'a Declaration,
) -> Result<Rendered, String> {
    let mut renderer = Renderer::new(analysis, to)?;
    renderer.alone = true;
    let text = renderer.node(root, 0);
    Ok(renderer.done(text))
}

/// Writes a value that was worked out, such as the structure a written
/// `show` gives (docs/sketch/43-show.axiom, point 5), out through a
/// destination. Notes are placed at `at`, the declaration that is shown.
pub(crate) fn through_value<'a>(
    analysis: &'a Analysis,
    value: &Value,
    at: &'a Declaration,
    to: &'a Declaration,
) -> Result<Rendered, String> {
    let mut renderer = Renderer::new(analysis, to)?;
    let text = renderer.node_value(value, at, 0);
    let name = match value {
        Value::Instance { name, .. } => name.clone().unwrap_or_default(),
        _ => String::new(),
    };
    let text = renderer.framed(at, &name, text);
    Ok(renderer.done(text))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;

    const WORDS: &str = "Space = {none, md}\nSwitch = {on, off}\nPage\nColumn {\n    gap: Space = none\n}\nLabel {\n    tone: {plain, loud} = plain\n    note: Text\n}\nButton {\n    enabled: Switch = on\n}\nDestination\nWords\n";
    const HTML: &str = "import { Destination, Words } from \"./words.axiom\"\nDestination Html {\n    Page = \"\"\"\n    <body title=\"$name\">\n      $children\n    </body>\n    \"\"\"\n    Column = \"\"\"\n    <div style=\"gap: $gap\">\n      $children\n    </div>\n    \"\"\"\n    Label = '<span class=\"$tone\">$name</span>'\n    Button = '<button$enabled>$name costs 5$$</button>'\n    Words Space {\n        none = \"0\", md = \"16px\"\n    }\n    Words enabled {\n        on = \"\", off = \" disabled\"\n    }\n    Words escape {\n        \"&\" = \"&amp;\", \"<\" = \"&lt;\", \"\\\"\" = \"&quot;\"\n    }\n}\n";

    fn rendered(view: &str, name: Option<&str>) -> Result<Rendered, String> {
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let view =
            format!("import {{ Page, Column, Label, Button }} from \"./words.axiom\"\n{view}");
        let analysis = analyze(vec![
            source("file:///ui/words.axiom", WORDS),
            source("file:///ui/html.axiom", HTML),
            source("file:///ui/view.axiom", &view),
        ]);
        assert!(
            analysis
                .findings
                .values()
                .flatten()
                .all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings
        );
        render(
            &analysis,
            "file:///ui/view.axiom",
            name,
            "file:///ui/html.axiom",
            None,
        )
    }

    #[test]
    fn a_rule_of_a_style_sheet_writes_the_fields_it_sets() {
        // docs/sketch/52-css.axiom: axiom:css, `$fields` and quoted fields.
        let sheet = "import { Sheet, Part, Rule, Media } from \"axiom:css\"\nSheet s {\n    Part p {\n        Rule \"header, nav\" {\n            \"font-size\" = \"13px\"\n            gap = \"var(--pad)\"\n        }\n        Media \"(max-width: 700px)\" {\n            Rule nav {\n                display = \"none\"\n            }\n        }\n    }\n    Part q {\n        Rule nav {\n            content = '\"x\"'\n        }\n    }\n}\n";
        let source = |text: &str| Source {
            uri: "file:///s.axiom".into(),
            text: text.into(),
            group: None,
        };
        let analysis = analyze(vec![source(sheet)]);
        let errors: Vec<_> = analysis
            .findings
            .values()
            .flatten()
            .filter(|f| f.severity == "error")
            .collect();
        assert!(errors.is_empty(), "{errors:?}");
        let out = render(
            &analysis,
            "file:///s.axiom",
            None,
            "axiom:///css.axiom",
            None,
        )
        .unwrap();
        assert_eq!(out.notes, []);
        assert_eq!(
            out.text,
            "header, nav {\n  font-size: 13px;\n  gap: var(--pad);\n}\n@media (max-width: 700px) {\n  nav {\n    display: none;\n  }\n}\nnav {\n  content: \"x\";\n}\n"
        );
        // A property the library does not know is an error in the file.
        let misspelt = analyze(vec![source(
            &sheet.replace("\"font-size\"", "\"font-sise\""),
        )]);
        assert!(misspelt
            .findings
            .values()
            .flatten()
            .any(|f| f.code == "unknown-field" && f.message.contains("font-sise")));
    }
    #[test]
    fn a_destination_with_read_follows_the_values_of_the_file() {
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let words = "Event\nFlag = {on, off}\nPage\nLabel\nButton {\n    press: Event\n}\nTabs {\n    selected: Text = \"\"\n}\nTab {\n    press: Event = selected\n    selected: Flag = off\n}\nDestination\nWords\n";
        let swift = "import { Destination, Words } from \"./words.axiom\"\nDestination Swift {\n    frame = \"\"\"\n    class State {\n        $state\n    }\n    $children\n    \"\"\"\n    Page = '$children'\n    Label = 'Text(\"$name\")'\n    Button = 'Button { $press }'\n    Tabs = '$children'\n    Tab = 'Tab($selected) { $press }'\n    Read = 'app.$name'\n    Shown = 'shown(app.$name)'\n    InText = \"\\\\($value)\"\n    State = 'var $name: $kind = $value'\n    Set = 'app.$name = $value'\n    Event = '$do'\n    Words kind {\n        number = \"Double\", text = \"String\"\n    }\n    Words selected {\n        on = \"true\", off = \"false\"\n    }\n    Words escape {\n        \"\\\"\" = \"\\\\\\\"\"\n    }\n}\n";
        let view = "import { Page, Label, Button, Tabs, Tab } from \"./words.axiom\"\ncount: Number = 2\nview: Text = \"One\"\nPage Main {\n    Label \"Pressed $count times\"\n    Button Add {\n        press {\n            count = count + 1\n        }\n    }\n    Tabs Views {\n        selected = view\n        Tab One\n        Tab Two\n    }\n}\n";
        let analysis = analyze(vec![
            source("file:///ui/words.axiom", words),
            source("file:///ui/swift.axiom", swift),
            source("file:///ui/view.axiom", view),
        ]);
        let out = render(
            &analysis,
            "file:///ui/view.axiom",
            None,
            "file:///ui/swift.axiom",
            None,
        )
        .unwrap();
        assert_eq!(
            out.text,
            "class State {\n    var count: Double = 2.0\n    var view: String = \"One\"\n}\nText(\"Pressed \\(shown(app.count)) times\")\nButton { app.count = (app.count + 1.0) }\nTab((shown(app.view) == \"One\" ? true : false)) { app.view = \"One\" }\nTab((shown(app.view) == \"Two\" ? true : false)) { app.view = \"Two\" }\n"
        );
    }
    #[test]
    fn a_destination_maps_the_parts_of_another_file_onto_a_structure_of_its_own() {
        // The file of the destination holds the views of the language it
        // writes as sets, a function from each component onto them, and a
        // short text for each view (docs/sketch/75-swiftui.axiom). The
        // components are of another file, which knows nothing of it.
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let words = r#"Event
Flag = {on, off}
Space = {sm, md}
Tone = {plain, loud}
Column {
    gap: Space = md
}
Label {
    tone: Tone = plain
}
Button {
    press: Event
}
Destination
Words
"#;
        let swift = r#"import { Destination, Words, Event, Column, Label, Button, Space, Tone } from "./words.axiom"
Length = Space | 0..99
View
VStack {
    spacing: Length
}
Padding {
    length: Length
}
Frame {
    width: Number
    height: Number
}
TextView
Foreground {
    style: Tone | Secondary
}
Secondary
Bold
ButtonView {
    press: Event
}
column: Column -> View ! {} = {
    c in Column => {
        return View {
            VStack {
                spacing = c.gap
                c.children
            }
            Padding { length = 3 }
            Frame { width = 10, height = 20 }
        }
    }
}
label: Label -> View ! {} = {
    l in Label => {
        return View {
            TextView l.name
            Foreground { style = l.tone }
            Bold
        }
    }
}
button: Button -> View ! {} = {
    b in Button => {
        return View {
            ButtonView b.name { press = b.press }
            Foreground { style = Secondary }
        }
    }
}
Destination Swift {
    frame = """
    class State {
        $state
    }
    $children
    """
    Field = '$name: $value'
    Between = ', '
    View = '$children'
    VStack = """
    VStack($fields) {
        $children
    }
    """
    Padding = '.padding($length)'
    Frame = '.frame($fields)'
    TextView = 'Text("$name")'
    Foreground = '.foregroundStyle($style)'
    Secondary = '.secondary'
    Bold = '.bold()'
    ButtonView = 'Button("$name") { $press }'
    Read = 'app.$name'
    Shown = 'shown(app.$name)'
    InText = "\\($value)"
    State = 'var $name: $kind = $value'
    Set = 'app.$name = $value'
    Event = '$do'
    Words kind {
        number = "Double", text = "String"
    }
    Words Space {
        sm = "8", md = "12"
    }
    Words Tone {
        plain = "Color.primary", loud = "Color.red"
    }
}
"#;
        let view = r#"import { Column, Label, Button, Tone } from "./words.axiom"
count: Number = 2
tone: Tone = loud
Column Main {
    gap = sm
    Label "Pressed $count times" {
        tone = tone
    }
    Label Still
    Button Add {
        press {
            count = count + 1
        }
    }
}
"#;
        let analysis = analyze(vec![
            source("file:///ui/words.axiom", words),
            source("file:///ui/swift.axiom", swift),
            source("file:///ui/view.axiom", view),
        ]);
        let out = render(
            &analysis,
            "file:///ui/view.axiom",
            None,
            "file:///ui/swift.axiom",
            None,
        )
        .unwrap();
        assert_eq!(out.notes, []);
        // The function is found in the file of the destination. `$fields`
        // are the arguments a view is given, with `Between` between two.
        // A word of a set a field is written from has the word of that set
        // (`sm` of Space in a Length), and a value of the file in a field
        // of several sets is one of the members they list. A set alone is
        // one part of it (`Bold`, `style = Secondary`). The event a
        // function hands on does what its part says, and a field named as
        // the value it holds follows that value (`tone = tone`).
        assert_eq!(
            out.text,
            r#"class State {
    var count: Double = 2.0
    var tone: String = "loud"
}
VStack(spacing: 8) {
    Text("Pressed \(shown(app.count)) times")
    .foregroundStyle((shown(app.tone) == "loud" ? Color.red : Color.primary))
    .bold()
    Text("Still")
    .foregroundStyle(Color.primary)
    .bold()
    Button("Add") { app.count = (app.count + 1.0) }
    .foregroundStyle(.secondary)
}
.padding(3)
.frame(width: 10, height: 20)
"#
        );
    }
    #[test]
    fn explicit_child_separators_preserve_empty_positions() {
        let source = Source {
            uri: "file:///parts.axiom".into(),
            text: r#"Sheet
Cell
Blank
Destination
Sheet data { Cell first, Blank middle, Cell last, Blank end }
Destination Rows { Sheet = "$children", Cell = "$name", Blank = "", BetweenChildren = "\n" }
Destination Inline { Sheet = "$children", Cell = "$name", Blank = "", BetweenChildren = ", " }
"#
            .into(),
            group: None,
        };
        let uri = source.uri.clone();
        let analysis = analyze(vec![source]);
        for (to, expected) in [
            ("Rows", "first\n\nlast\n\n"),
            ("Inline", "first, , last, \n"),
        ] {
            let output = render(&analysis, &uri, Some("data"), &uri, Some(to)).unwrap();
            assert_eq!(output.notes, []);
            assert_eq!(output.text, expected);
        }
    }

    #[test]
    fn adjacent_labels_preserve_spacing_and_escape_once() {
        let view = r#"price: Number = 42
item: Text = "<A&B"
Page Root {
    Label "Price: " price " CHF" { tone = loud }
    Label "Price: " item "!"
    Label "Plain"
}
"#;
        let out = rendered(view, Some("Root")).unwrap();
        assert_eq!(out.notes, []);
        assert!(out
            .text
            .contains(r#"<span class="loud">Price: 42 CHF</span>"#));
        assert!(out.text.contains("Price: &lt;A&amp;B!"));
        assert!(out.text.contains(">Plain</span>"));
    }

    #[test]
    fn a_structure_is_written_out_through_a_destination() {
        let view = "Page \"A \\\"b\\\" <c>\" {\n    Column Main {\n        gap = md\n        Label \"R&D\" {\n            tone = loud\n        }\n        Button Go\n        Column Inner {\n            Button Stop {\n                enabled = off\n            }\n        }\n    }\n}\n";
        let out = rendered(view, None).unwrap();
        assert_eq!(out.notes, []);
        assert_eq!(
            out.text,
            "<body title=\"A &quot;b&quot; &lt;c>\">\n  <div style=\"gap: 16px\">\n    <span class=\"loud\">R&amp;D</span>\n    <button>Go costs 5$</button>\n    <div style=\"gap: 0\">\n      <button disabled>Stop costs 5$</button>\n    </div>\n  </div>\n</body>\n"
        );
    }

    #[test]
    fn what_cannot_be_written_out_is_a_note_and_the_rest_is_rendered() {
        // A type the destination has no text for: its parts are still written.
        let view = "Box\nBox Outer {\n    Label Hello\n    Box Again\n}\nNumber lives\n";
        let out = rendered(view, Some("Outer")).unwrap();
        assert_eq!(out.text, "<span class=\"plain\">Hello</span>\n");
        assert_eq!(
            out.notes
                .iter()
                .map(|n| (n.code, n.message.as_str()))
                .collect::<Vec<_>>(),
            [("render-missing", "Html has no text for Box.")]
        );
        // More than one instance at the top: one has to be named.
        let error = rendered(view, None).unwrap_err();
        assert!(error.contains("Outer, lives"), "{error}");
        assert!(rendered(view, Some("Box"))
            .unwrap_err()
            .contains("no instance"));
        assert!(rendered(view, Some("Nobody")).is_err());
    }

    #[test]
    fn a_text_of_a_destination_can_only_ask_for_what_the_type_has() {
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let text = "Card {\n    note: Text\n    size: Number = 2\n    odd: Text\n}\nTo\nTo Plain {\n    Card = \"[$name|$note|$size|$odd|$nothing|$ 1]\"\n}\nCard First {\n    odd = f(1)\n}\n";
        let analysis = analyze(vec![source("file:///one.axiom", text)]);
        let out = render(
            &analysis,
            "file:///one.axiom",
            Some("First"),
            "file:///one.axiom",
            Some("Plain"),
        )
        .unwrap();
        assert_eq!(out.text, "[First||2|||$ 1]\n");
        assert_eq!(
            out.notes.iter().map(|n| n.code).collect::<Vec<_>>(),
            ["render-open", "render-value", "render-unknown"]
        );
    }

    #[test]
    fn a_text_in_three_quotes_loses_the_indentation_of_its_block() {
        assert_eq!(dedent("\n    a\n      b\n\n    c\n    "), "a\n  b\n\nc");
        assert_eq!(dedent("one"), "one");
        let mut out = String::from("x\n  ");
        put(&mut out, "a\nb\n\nc");
        assert_eq!(out, "x\n  a\n  b\n\n  c");
        let mut inline = String::from("x = ");
        put(&mut inline, "a\nb");
        assert_eq!(inline, "x = a\nb");
    }

    #[test]
    fn a_program_gives_fields_for_one_render() {
        // docs/sketch/58-terminal.axiom: the text says what there is, the
        // program says what is chosen now.
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let view = "import { Page, Label, Button } from \"./words.axiom\"\nPage p {\n    Label a {\n        note = \"written\"\n    }\n    Button go\n}\n";
        let analysis = analyze(vec![
            source("file:///ui/words.axiom", WORDS),
            source("file:///ui/html.axiom", HTML),
            source("file:///ui/view.axiom", view),
        ]);
        let render = |given: &[Given]| {
            render_given(
                &analysis,
                "file:///ui/view.axiom",
                None,
                "file:///ui/html.axiom",
                None,
                given,
            )
            .unwrap()
        };
        let plain = render(&[]);
        assert!(
            plain.text.contains("<span class=\"plain\">a</span>"),
            "{}",
            plain.text
        );
        assert!(plain.text.contains("<button>go"), "{}", plain.text);
        let given = render(&[
            Given::member("p.a", "tone", "loud"),
            Given::member("p.go", "enabled", "off"),
        ]);
        assert!(
            given.text.contains("<span class=\"loud\">a</span>"),
            "{}",
            given.text
        );
        assert!(given.text.contains("<button disabled>go"), "{}", given.text);
        assert!(given.notes.is_empty(), "{:?}", given.notes);
        // A text is escaped as one the file writes; a field the type does not
        // have is a note.
        let odd = render(&[Given::text("p.a", "colour", "<b>")]);
        assert_eq!(odd.notes.len(), 1, "{:?}", odd.notes);
        assert_eq!(odd.notes[0].code, "render-unknown");
    }

    #[test]
    fn a_frame_puts_a_part_around_the_structure() {
        // docs/sketch/74-page.axiom: `$Wrap` in a frame is one part of that
        // set around the structure, drawn by the function on it. A part a
        // file declares, named alone inside what the function builds, stands
        // there as the part it is; this destination has no text for it, so
        // the destination in the file of its type writes it.
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let notes = "Destination\nNote\nDestination Plain {\n    Note = \"note: $name\"\n}\n";
        let out = "import { Note } from \"./notes.axiom\"\nDestination\nCard\nBox\nWrap\nNote shared\nwrap: Wrap -> Box ! {} = {\n    w in Wrap => {\n        return Box \"outer\" {\n            shared\n            w.name\n            w.children\n        }\n    }\n}\nDestination Out {\n    frame = \"\"\"\n    start\n    $Wrap\n    \"\"\"\n    Box = \"[$name $children]\"\n    Card = \"<$name>\"\n}\n";
        let view = "import { Card } from \"./out.axiom\"\nCard A\n";
        let analysis = analyze(vec![
            source("file:///p/notes.axiom", notes),
            source("file:///p/out.axiom", out),
            source("file:///p/view.axiom", view),
        ]);
        assert!(
            analysis
                .findings
                .values()
                .flatten()
                .all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings
        );
        let written = render(
            &analysis,
            "file:///p/view.axiom",
            None,
            "file:///p/out.axiom",
            Some("Out"),
        )
        .unwrap();
        assert_eq!(written.notes, []);
        assert_eq!(written.text, "start\n[outer note: shared\nA\n<A>]\n");
        // A frame that asks for a set its file does not know says so and
        // writes the structure alone.
        let lost = out.replace("$Wrap", "$Cover");
        let analysis = analyze(vec![
            source("file:///p/notes.axiom", notes),
            source("file:///p/out.axiom", &lost),
            source("file:///p/view.axiom", view),
        ]);
        let written = render(
            &analysis,
            "file:///p/view.axiom",
            None,
            "file:///p/out.axiom",
            Some("Out"),
        )
        .unwrap();
        assert_eq!(written.text, "start\n<A>\n");
        assert_eq!(
            written.notes.iter().map(|n| n.code).collect::<Vec<_>>(),
            ["render-unknown"]
        );
    }

    #[test]
    fn a_destination_names_its_codes_once_in_a_set() {
        // docs/sketch/58-terminal.axiom: `$bold` is the word of the set Code,
        // in a text and in another word; a field of the instance goes first.
        let source = |uri: &str, text: &str| Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        };
        let words = "Code = {bold, off}\nTone = {plain, loud}\nLine {\n    tone: Tone = plain\n}\nCard {\n    bold: Text\n}\nDestination\nWords\nDestination T {\n    Line = \"$tone$name$off $$5\"\n    Card = \"$bold$off\"\n    Words Code {\n        bold = \"<b>\", off = \"</>\"\n    }\n    Words Tone {\n        plain = \"\", loud = \"$bold\"\n    }\n}\n";
        let view = "import { Line, Card } from \"./t.axiom\"\nLine hi {\n    tone = loud\n}\nCard c {\n    bold = \"mine\"\n}\n";
        let analysis = analyze(vec![
            source("file:///t/t.axiom", words),
            source("file:///t/v.axiom", view),
        ]);
        let render = |name: &str| {
            super::render(
                &analysis,
                "file:///t/v.axiom",
                Some(name),
                "file:///t/t.axiom",
                Some("T"),
            )
            .unwrap()
        };
        let line = render("hi");
        assert_eq!(line.text, "<b>hi</> $5\n");
        assert!(line.notes.is_empty(), "{:?}", line.notes);
        assert_eq!(render("c").text, "mine</>\n");
    }
}
