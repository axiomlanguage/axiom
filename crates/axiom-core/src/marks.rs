//! Marks: what every word of a text is, for an editor to colour and to follow.
//!
//! A colour that is guessed from the letters says nothing. These marks come
//! from the same reading as the findings: a word is a keyword because the
//! parser took it as one, a name is a type because the declaration it resolves
//! to is one. A name that points at a declaration says which, so an editor
//! can show where a value comes from: the declaration, and inside its text
//! the names that one points at in turn.
//!
//! Nothing here is a finding. A word the reading does not know has no mark.

use crate::analysis::Analysis;
use crate::colours;
use crate::model::{Declaration, DocumentModel, Reference, Token};
use crate::parser::is_builtin;
use serde::Serialize;
use std::collections::BTreeMap;

const STRUCTURES: &[&str] = &["project", "component", "module", "namespace", "service"];
const WORDS: &[&str] = &[
    "type", "effect", "config", "const", "value", "doc", "uses", "requires", "provides", "connect",
    "return", "match", "if", "else", "with", "todo", "import", "from", "as", "let", "var", "in",
    "of", "pass", "for", "each", "while",
];
/// Signs that hold a text together without saying anything: they keep the colour of the text.
const PLAIN: &[&str] = &["{", "}", "(", ")", "[", "]", ",", "."];

#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct Mark {
    pub start: usize,
    pub end: usize,
    /// `comment`, `string`, `number`, `keyword`, `operator`, `decorator`,
    /// `namespace`, `type`, `function`, `constant` (a member of a set),
    /// `variable` (an instance, a parameter, a name of a body) or `field`.
    pub kind: &'static str,
    /// The declaration this name is, or points at: a place in `Marks::names`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<usize>,
    /// The name stands where it is declared; otherwise it points there.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub declared: bool,
}

/// A declaration that a name of the text is or points at.
#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct Name {
    pub path: String,
    /// What the declaration is, as the parser says it (`function`, `instance`, `value`, ...).
    pub kind: String,
    /// Where its name stands, and where its text ends: its body, its fields or its value.
    pub start: usize,
    pub end: usize,
    pub to: usize,
    /// The file it is in, when that is another one than the text read.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub uri: Option<String>,
    /// The text of its `doc`, when it has one of its own: the place of the words between the quotes.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub doc: Option<[usize; 2]>,
}

#[derive(Clone, Debug, Serialize, Default)]
pub struct Marks {
    /// In the order of the text; no two overlap.
    pub marks: Vec<Mark>,
    pub names: Vec<Name>,
    /// Where the text is written in another language than Axiom: the inside
    /// of a tagged text (`html"…"`) and the texts of a destination, which
    /// are what it writes, in a language the core does not colour
    /// (crates/axiom-core/src/colours.rs says which it does); an editor may.
    pub languages: Vec<Foreign>,
    /// The files the imports of the text name: where the path is written and
    /// the file it reads, so an editor can open it from there.
    pub files: Vec<FileLink>,
}

/// The path an import names, and the file it reads.
#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct FileLink {
    /// The words of the path, between its quotes.
    pub start: usize,
    pub end: usize,
    /// The whole import, from `import` to its end: the names it brings in stand inside.
    pub from: usize,
    pub to: usize,
    /// The address of the file it reads (crates/axiom-core/src/imports.rs, `import_uri`).
    pub uri: String,
}

/// A part of the text written in another language.
#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct Foreign {
    /// The words between the quotes.
    pub start: usize,
    pub end: usize,
    /// The tag that names the language (`markdown`, `sql`), or for a text
    /// of a destination the name of the destination (`swiftui`, `terminal`).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
}

/// The words of a text between its quotes: `token.text` from the UTF-16 place `start` to `end`.
fn inside(token: &Token, start: usize, end: usize) -> &str {
    let byte = |unit: usize| {
        let mut at = token.start;
        for (i, c) in token.text.char_indices() {
            if at >= unit {
                return i;
            }
            at += c.len_utf16();
        }
        token.text.len()
    };
    &token.text[byte(start)..byte(end)]
}

/// The innermost part of the text a place is in.
fn scope_at(model: &DocumentModel, offset: usize) -> Vec<String> {
    model
        .regions
        .iter()
        .filter(|r| r.start <= offset && offset <= r.end)
        .max_by_key(|r| r.scope.len())
        .map(|r| r.scope.clone())
        .unwrap_or_default()
}

/// Where the text of a declaration ends: the last of its body, its fields or its value.
pub fn extent(model: &DocumentModel, d: &Declaration) -> usize {
    model
        .regions
        .iter()
        .filter(|region| region.scope == d.path && region.start >= d.end)
        .map(|region| region.end)
        .chain(d.annotation.iter().flatten().map(|token| token.end))
        .chain(d.value.iter().flatten().map(|token| token.end))
        .fold(d.end, usize::max)
}

fn kind_of(d: &Declaration, analysis: &Analysis) -> &'static str {
    match d.kind.as_str() {
        "document" | "config" => "namespace",
        kind if STRUCTURES.contains(&kind) => "namespace",
        // `press { … }` in a button says what pressing it does (events.rs).
        "set" if crate::events::is_event_block(analysis, d) => "function",
        "set" | "effect" => "set",
        "function" => "function",
        "parameter" | "instance" | "target" | "now" => "variable",
        _ => {
            // A name that holds a set is coloured as a set: members that are listed, a
            // range of numbers, or another set under a new name.
            if d.value.as_ref().is_some_and(|value| {
                analysis.finite_values(value, d).is_some()
                    || d.annotation.is_none() && analysis.says_set(value, d)
            }) {
                "set"
            } else if d.scope.is_empty() || d.scope.iter().any(|part| part.starts_with('@')) {
                // A value that stands by itself is a name of the text; inside a part it is a field of that part.
                "variable"
            } else {
                "field"
            }
        }
    }
}

struct Reader<'a> {
    analysis: &'a Analysis,
    model: &'a DocumentModel,
    uri: &'a str,
    found: BTreeMap<usize, Mark>,
    names: Vec<Name>,
}

impl Reader<'_> {
    fn put(&mut self, start: usize, end: usize, kind: &'static str) {
        if end > start {
            self.found.insert(
                start,
                Mark {
                    start,
                    end,
                    kind,
                    name: None,
                    declared: false,
                },
            );
        }
    }
    /// The place of a declaration in the names, added when it is new.
    fn name(&mut self, d: &Declaration) -> usize {
        let path = d.path.join(".");
        let uri = (d.uri != self.uri).then(|| d.uri.clone());
        if let Some(at) = self
            .names
            .iter()
            .position(|n| n.start == d.start && n.path == path && n.uri == uri)
        {
            return at;
        }
        let model = self.analysis.model(&d.uri);
        let to = model.map_or(d.end, |m| extent(m, d));
        // Its own `doc`: the first one directly inside it.
        let doc = model.and_then(|m| {
            m.tokens.windows(2).find_map(|pair| {
                let (word, text) = (&pair[0], &pair[1]);
                (word.kind == "id"
                    && word.text == "doc"
                    && text.kind == "string"
                    && word.start > d.end
                    && word.start <= to
                    && scope_at(m, word.start) == d.path)
                    .then(|| {
                        [
                            text.content_start.unwrap_or(text.start),
                            text.content_end.unwrap_or(text.end),
                        ]
                    })
            })
        });
        self.names.push(Name {
            path,
            kind: d.kind.clone(),
            start: d.start,
            end: d.end,
            to,
            uri,
            doc,
        });
        self.names.len() - 1
    }
    /// A name written at `start..end` that is said by `path` from where it stands.
    fn classify(&mut self, start: usize, end: usize, path: &[String], role: Option<&str>) {
        let reference = Reference {
            start,
            end,
            path: path.to_vec(),
            scope: scope_at(self.model, start),
            uri: self.uri.to_string(),
            group: self.model.source.group.clone().unwrap_or_default(),
            role: role.map(String::from),
        };
        let targets = self.analysis.resolve(&reference);
        if let [target] = targets.as_slice() {
            let kind = kind_of(target, self.analysis);
            let name = self.name(target);
            self.found.insert(
                start,
                Mark {
                    start,
                    end,
                    kind,
                    name: Some(name),
                    declared: false,
                },
            );
        } else if targets.is_empty()
            && path.len() == 1
            && (is_builtin(&path[0]) || crate::solid::known(&path[0]))
        {
            self.put(start, end, "set");
        }
    }
    /// Plain members of a set written in braces are states, not names of anything.
    fn states(&mut self, tokens: &[Token]) {
        let mut i = 0;
        while i < tokens.len() {
            if tokens[i].text != "{" {
                i += 1;
                continue;
            }
            let Some(close) = (i + 1..tokens.len()).find(|j| tokens[*j].text == "}") else {
                break;
            };
            let inside = &tokens[i + 1..close];
            let plain = inside.iter().all(|t| {
                matches!(t.kind.as_str(), "id" | "number" | "string" | "newline")
                    || [",", "+", "-"].contains(&t.text.as_str())
            });
            if plain {
                for t in inside {
                    if t.kind == "id" && !["true", "false", "null"].contains(&t.text.as_str()) {
                        self.put(t.start, t.end, "constant");
                    }
                }
            }
            i = close + 1;
        }
    }
}

/// The marks of one file of an analysis.
pub fn marks(analysis: &Analysis, uri: &str) -> Marks {
    let mut result = token_marks(analysis, uri);
    let Some(model) = analysis.model(uri) else {
        return result;
    };
    result.files = model
        .imports
        .iter()
        .filter_map(|item| {
            let span = item.specifier_span.as_ref()?;
            Some(FileLink {
                start: span.start,
                end: span.end,
                from: item.start,
                to: item.end,
                uri: crate::imports::import_uri(model, item)?,
            })
        })
        .collect();
    result
}

/// The web editor normally supplies file links from its Axiom reader.
pub(crate) fn token_marks(analysis: &Analysis, uri: &str) -> Marks {
    let Some(model) = analysis.model(uri) else {
        return Marks::default();
    };
    let mut reader = Reader {
        analysis,
        model,
        uri,
        found: BTreeMap::new(),
        names: vec![],
    };
    let tokens = &model.tokens;
    // `target` and `now` are words only in front of the type of a target or of the state that is.
    let mut roles = vec![];
    for d in &model.declarations {
        if d.kind != "target" && d.kind != "now" {
            continue;
        }
        let Some(first) = d.annotation.as_ref().and_then(|a| a.first()) else {
            continue;
        };
        if let Some(at) = tokens.iter().position(|t| t.start == first.start) {
            if at > 0 && tokens[at - 1].text == d.kind {
                roles.push(tokens[at - 1].start);
            }
        }
    }
    // What a destination writes is its texts: the places of its bodies, in
    // the language it is named for (`Destination Html`).
    let written: Vec<(usize, usize, String)> = model
        .declarations
        .iter()
        .filter(|d| {
            d.scope.is_empty()
                && d.annotation.as_deref().is_some_and(
                    |a| matches!(a, [one] if one.text == "Destination" || one.text == "Visualiser"),
                )
        })
        .map(|d| (d.end, extent(model, d), d.name.to_lowercase()))
        .collect();
    let mut languages = vec![];
    let mut i = 0;
    while i < tokens.len() {
        let token = &tokens[i];
        match token.kind.as_str() {
            "string" => {
                let destination = written
                    .iter()
                    .find(|(from, to, _)| token.start >= *from && token.end <= *to);
                match (destination, token.content_start, token.content_end) {
                    (Some((_, _, language)), Some(start), Some(end)) if end > start => {
                        let inside = inside(token, start, end);
                        let known = colours::words(language, inside);
                        let unknown = known.is_none();
                        reader.put(token.start, start, "string");
                        for (from, to, kind) in known.unwrap_or_else(|| colours::filled(inside)) {
                            reader.put(start + from, start + to, kind);
                        }
                        reader.put(end, token.end, "string");
                        if unknown {
                            languages.push(Foreign {
                                start,
                                end,
                                language: Some(language.clone()),
                            });
                        }
                    }
                    _ => reader.put(token.start, token.end, "string"),
                }
            }
            // A tagged text: its tag names a language, the rest is a text in it.
            "foreign" => {
                let tag: String = token
                    .text
                    .chars()
                    .take_while(|c| !matches!(c, '"' | '\''))
                    .collect();
                let tag_end = token.start + tag.encode_utf16().count();
                reader.put(token.start, tag_end, "set");
                let content = match (token.content_start, token.content_end) {
                    (Some(start), Some(end)) if end > start => Some((start, end)),
                    _ => None,
                };
                let known = content.and_then(|(start, end)| {
                    colours::words(&tag, inside(token, start, end)).map(|w| (start, end, w))
                });
                match known {
                    Some((start, end, words)) => {
                        reader.put(tag_end, start, "string");
                        for (from, to, kind) in words {
                            reader.put(start + from, start + to, kind);
                        }
                        reader.put(end, token.end, "string");
                    }
                    None => {
                        reader.put(tag_end, token.end, "string");
                        if let Some((start, end)) = content {
                            languages.push(Foreign {
                                start,
                                end,
                                language: Some(tag),
                            });
                        }
                    }
                }
            }
            "number" => reader.put(token.start, token.end, "number"),
            "symbol" => {
                // A line that starts with `@word` is a decorator: `@draft`, `@later`.
                let first = i == 0 || tokens[i - 1].kind == "newline";
                let word = tokens.get(i + 1).filter(|next| {
                    token.text == "@" && first && next.kind == "id" && next.start == token.end
                });
                if let Some(word) = word {
                    reader.put(token.start, word.end, "decorator");
                    i += 2;
                    continue;
                }
                if !PLAIN.contains(&token.text.as_str()) {
                    reader.put(token.start, token.end, "operator");
                }
            }
            "id" => {
                let text = token.text.as_str();
                if STRUCTURES.contains(&text)
                    || WORDS.contains(&text)
                    || roles.contains(&token.start)
                {
                    reader.put(token.start, token.end, "keyword");
                } else if ["true", "false", "null"].contains(&text) {
                    reader.put(token.start, token.end, "constant");
                } else {
                    let mut path = vec![token.text.clone()];
                    reader.classify(token.start, token.end, &path, None);
                    while tokens.get(i + 1).is_some_and(|t| t.text == ".")
                        && tokens.get(i + 2).is_some_and(|t| t.kind == "id")
                    {
                        i += 2;
                        path.push(tokens[i].text.clone());
                        reader.classify(tokens[i].start, tokens[i].end, &path, None);
                    }
                }
            }
            _ => {}
        }
        i += 1;
    }
    for d in &model.declarations {
        if let Some(value) = &d.value {
            reader.states(value);
        }
        if let Some(annotation) = &d.annotation {
            let bang = annotation.iter().position(|t| t.text == "!");
            reader.states(&annotation[..bang.unwrap_or(annotation.len())]);
            // One name as a value that is a member of the annotated set and no declaration.
            if let Some([only]) = d.value.as_deref() {
                if only.kind == "id"
                    && analysis
                        .finite_values(annotation, d)
                        .is_some_and(|values| values.contains(&only.text))
                    && reader
                        .found
                        .get(&only.start)
                        .is_none_or(|m| m.name.is_none())
                {
                    reader.put(only.start, only.end, "constant");
                }
            }
        }
        // A config block without a name uses its keyword as its name.
        if d.kind == "config" && d.name == "config" {
            continue;
        }
        let kind = kind_of(d, analysis);
        let name = reader.name(d);
        if d.end > d.start {
            reader.found.insert(
                d.start,
                Mark {
                    start: d.start,
                    end: d.end,
                    kind,
                    name: Some(name),
                    declared: true,
                },
            );
        }
    }
    for item in &model.imports {
        for binding in &item.bindings {
            let span = &binding.local_span;
            reader.classify(
                span.start,
                span.end,
                std::slice::from_ref(&binding.local),
                None,
            );
        }
    }
    // A name inside a text of documentation (`$Name`) is a mark inside the mark of the text.
    let mut inner = vec![];
    for reference in model
        .references
        .iter()
        .filter(|r| r.role.as_deref() == Some("doc"))
    {
        let mut start = reference.start;
        for (i, part) in reference.path.iter().enumerate() {
            let end = start + part.encode_utf16().count();
            let before = reader.found.remove(&start);
            reader.classify(start, end, &reference.path[..=i], Some("doc"));
            if let Some(mark) = reader.found.remove(&start) {
                inner.push(mark);
            }
            if let Some(before) = before {
                reader.found.insert(start, before);
            }
            start = end + 1;
        }
    }
    // A comment is nothing but a comment, whatever stands in it.
    let comments: Vec<(usize, usize)> = model.comments.iter().map(|c| (c.start, c.end)).collect();
    let mut marks: Vec<Mark> = reader
        .found
        .into_values()
        .filter(|m| {
            !comments
                .iter()
                .any(|(start, end)| m.start >= *start && m.start < *end)
        })
        .collect();
    for (start, end) in comments {
        marks.push(Mark {
            start,
            end,
            kind: "comment",
            name: None,
            declared: false,
        });
    }
    marks.sort_by_key(|m| m.start);
    Marks {
        marks: flat(marks, inner),
        names: reader.names,
        languages,
        files: vec![],
    }
}

/// One list without overlaps: a mark that reaches into the next one ends
/// there, and a mark inside another splits it.
fn flat(marks: Vec<Mark>, mut inner: Vec<Mark>) -> Vec<Mark> {
    inner.sort_by_key(|m| m.start);
    let mut out: Vec<Mark> = vec![];
    for mark in marks {
        if out.last().is_some_and(|last| mark.start < last.end) {
            continue;
        }
        let mut from = mark.start;
        for within in inner
            .iter()
            .filter(|w| w.start >= mark.start && w.end <= mark.end)
        {
            if within.start < from {
                continue;
            }
            if within.start > from {
                out.push(Mark {
                    start: from,
                    end: within.start,
                    ..mark.clone()
                });
            }
            out.push(within.clone());
            from = within.end;
        }
        if from < mark.end {
            out.push(Mark {
                start: from,
                ..mark
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source as Text;
    use crate::parser::parse_source;

    fn of(text: &str) -> (Marks, String) {
        let model = parse_source(Text {
            uri: "file:///a.axiom".into(),
            text: text.into(),
            group: Some("test".into()),
        });
        let analysis = analyze_documents(vec![model]);
        (marks(&analysis, "file:///a.axiom"), text.to_string())
    }
    /// The kind of the mark that starts at the `nth` place `word` is written.
    fn at<'a>(found: &'a (Marks, String), word: &str, nth: usize) -> &'a Mark {
        let start = found.1.match_indices(word).nth(nth).expect("the word").0;
        found
            .0
            .marks
            .iter()
            .find(|m| m.start == start)
            .unwrap_or_else(|| panic!("no mark at {word} #{nth}"))
    }

    #[test]
    fn a_word_is_what_the_reading_says_it_is() {
        let found = of("// a note\nOrder = {small, large}\ncharge: Order -> {paid, declined} ! {Bank}\nnamespace Shop {\n    limit: Number = 3\n    title: Text = \"shop\"\n}\n");
        assert_eq!(at(&found, "// a note", 0).kind, "comment");
        assert_eq!(at(&found, "Order", 0).kind, "set");
        assert!(at(&found, "Order", 0).declared);
        assert_eq!(at(&found, "small", 0).kind, "constant");
        assert_eq!(at(&found, "charge", 0).kind, "function");
        assert_eq!(at(&found, "->", 0).kind, "operator");
        assert_eq!(at(&found, "namespace", 0).kind, "keyword");
        assert_eq!(at(&found, "Shop", 0).kind, "namespace");
        assert_eq!(at(&found, "limit", 0).kind, "field");
        assert_eq!(at(&found, "Number", 0).kind, "set");
        assert_eq!(at(&found, "3", 0).kind, "number");
        assert_eq!(at(&found, "\"shop\"", 0).kind, "string");
        // No two marks overlap, and they stand in the order of the text.
        for pair in found.0.marks.windows(2) {
            assert!(pair[0].end <= pair[1].start, "{pair:?}");
        }
    }

    #[test]
    fn a_name_that_points_says_where() {
        let found = of("Order = {small, large}\ncharge: Order -> {paid, declined} ! {Bank}\n");
        let used = at(&found, "Order", 1);
        assert_eq!(used.kind, "set");
        assert!(!used.declared);
        let name = &found.0.names[used.name.expect("it points")];
        assert_eq!(name.path, "Order");
        assert_eq!(name.start, 0);
        assert_eq!(&found.1[name.start..name.to], "Order = {small, large}");
        assert_eq!(at(&found, "Order", 0).name, used.name);
        // A word the reading does not know has no mark at all.
        let bank = found.1.find("Bank").expect("the word");
        assert!(found.0.marks.iter().all(|m| m.start != bank));
    }

    #[test]
    fn an_import_names_the_file_it_reads_and_its_names_point_there() {
        let gauge = parse_source(Text {
            uri: "file:///dir/gauge.axiom".into(),
            text: "Reading {\n    level: Number = 0\n}\n".into(),
            group: Some("test".into()),
        });
        let text =
            "import { Reading } from \"./gauge.axiom\"\nReading boiler {\n    level = 7\n}\n";
        let boiler = parse_source(Text {
            uri: "file:///dir/boiler.axiom".into(),
            text: text.into(),
            group: Some("test".into()),
        });
        let analysis = analyze_documents(vec![gauge, boiler]);
        let found = marks(&analysis, "file:///dir/boiler.axiom");
        let [file] = found.files.as_slice() else {
            panic!("one file: {:?}", found.files)
        };
        assert_eq!(&text[file.start..file.end], "./gauge.axiom");
        assert_eq!(file.uri, "file:///dir/gauge.axiom");
        assert_eq!(file.from, 0);
        // The name in the import and the name used below point at one declaration of the other file.
        let bound = text.find("Reading").unwrap();
        let used = text.rfind("Reading").unwrap();
        let mark = |at: usize| found.marks.iter().find(|m| m.start == at).expect("a mark");
        assert!(bound < file.to && used > file.to);
        let name = mark(bound).name.expect("it points");
        assert_eq!(mark(used).name, Some(name));
        assert_eq!(
            found.names[name].uri.as_deref(),
            Some("file:///dir/gauge.axiom")
        );
    }

    #[test]
    fn a_solid_and_its_parts_are_followed() {
        let found = of("Box plate {\n    wide = 8\n}\nCylinder hole {\n    radius = 1\n}\n@show\npart: Solid = plate \\ hole\n");
        assert_eq!(at(&found, "Box", 0).kind, "set");
        assert_eq!(at(&found, "plate", 0).kind, "variable");
        assert_eq!(at(&found, "@show", 0).kind, "decorator");
        assert_eq!(at(&found, "Solid", 0).kind, "set");
        let part = at(&found, "part", 0);
        let whole = &found.0.names[part.name.expect("declared")];
        assert_eq!(
            &found.1[whole.start..whole.to],
            "part: Solid = plate \\ hole"
        );
        // Inside its text stand the two names it is made of.
        let made: Vec<&str> = found
            .0
            .marks
            .iter()
            .filter(|m| m.start > whole.end && m.end <= whole.to && !m.declared)
            .filter_map(|m| m.name.map(|n| found.0.names[n].path.as_str()))
            .collect();
        assert_eq!(made, ["plate", "hole"]);
        let plate = &found.0.names[at(&found, "plate", 1).name.expect("it points")];
        assert_eq!(&found.1[plate.start..plate.to], "plate {\n    wide = 8\n");
    }

    #[test]
    fn a_text_in_another_language_is_coloured_or_named_for_the_editor() {
        let text = "Colour\nDestination Html {\n    Colour = '<b>$value</b>'\n}\nDestination Cards {\n    Colour = \"[$value]\"\n}\npage = html\"<p>hi</p>\"\nnote = markdown\"# hi\"\nplain = \"no\"\n";
        let found = of(text);
        // A language the core knows is coloured word by word.
        assert_eq!(at(&found, "html", 0).kind, "set");
        assert_eq!(at(&found, "p>", 0).kind, "keyword");
        assert_eq!(at(&found, "b>", 0).kind, "keyword");
        assert_eq!(at(&found, "$value", 0).kind, "variable");
        // One it does not know is a text with its places filled in, and named for the editor.
        assert_eq!(at(&found, "\"[", 0).kind, "string");
        assert_eq!(at(&found, "$value", 1).kind, "variable");
        assert_eq!(at(&found, "\"# hi\"", 0).kind, "string");
        let said: Vec<(&str, Option<&str>)> = found
            .0
            .languages
            .iter()
            .map(|f| (&text[f.start..f.end], f.language.as_deref()))
            .collect();
        assert_eq!(
            said,
            [("[$value]", Some("cards")), ("# hi", Some("markdown"))]
        );
        for pair in found.0.marks.windows(2) {
            assert!(pair[0].end <= pair[1].start, "{pair:?}");
        }
    }

    #[test]
    fn a_comment_holds_no_other_mark() {
        let found = of("// Order = {small}\nOrder = {small}\n");
        assert_eq!(found.0.marks[0].kind, "comment");
        assert_eq!(found.0.marks[0].end, 18);
        assert_eq!(found.0.marks[1].kind, "set");
    }
}
