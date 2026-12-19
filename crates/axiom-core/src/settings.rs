//! The settings of a folder: how its files are to be written.
//!
//! They stand in the folder's own language, in a file named `axiom.axiom` (or
//! `axiom.ax`) at its root, as `Axiom { … }`. `Axiom` is the type and at the
//! same time its one instance (2026-12-08): a name with a block whose fields carry their values.
//!
//! ```text
//! Surface = {braces, indent, lines}
//! Language = {en, de}
//! Case = {PascalCase, camelCase, snake_case, UPPER_CASE}
//! AxiomFile = regex"[a-z][a-z0-9-]*\.(axiom|ax)"
//!
//! Axiom {
//!     surface: Surface = braces
//!     language: Language = de
//!     files = AxiomFile
//!     names {
//!         set: Case = PascalCase
//!         function: Case = camelCase
//!     }
//! }
//! ```
//!
//! The file declares the sets its values come from, so `axiom verify` checks
//! it like any other file. `config Axiom { … }` reads the same. What is read
//! here:
//!
//! - `surface`: the form to show (braces, indent, or lines).
//! - `stored`: the form to read and write on disk; defaults to braces.
//! - `definitionsFirst`: require local declarations before their uses.
//! - `spelling` and `words`: enable spelling and allow project words.
//!   The CLI reads a local word list for the chosen language.
//! - `language`: the language its comments, `doc` and `todo` texts are written in.
//! - `notation`: the words its files write for signs, `en` or `signs`
//!   (docs/sketch/60-notation.axiom), and `signs { "->" = "nach" }` own ones.
//! - `files`: the set of names a file of the language may have,
//!   `AxiomFile = regex"…"` declared in the file or `regex"…"` itself; it
//!   holds the whole name (compiler/filename-pattern.ax). The
//!   older form, a text, is a pattern found anywhere in the name.
//! - `system`: the folders (and files) that are the system of the folder, not
//!   its own work: a library, the sources of a tool. The editor's file list
//!   keeps them in a closed part of their own, System (2026-12-10).
//!   `system = {"lib", "web"}`: paths from the root, in quotes or as names.
//! - `names`: how the names a file declares are written, by what they are:
//!   `set`, `function`, `member` (of a set), `value`, `field`, `structure`
//!   (a project, module, component, service, namespace or config).
//!
//! A rule that is not written does not apply. A name in quotes is a text of
//! its own and is held to no case. The settings file itself follows no rule
//! of the folder: its names are the language's.

use crate::analysis::Analysis;
use crate::marks::marks;
use crate::model::{DocumentModel, Finding, Token};
use crate::operators::operators;
use crate::pattern::Pattern;
use crate::syntax::{utf16_slice, Notation};
use crate::word_reader::{self, word_language, word_shape};
use std::collections::{BTreeMap, BTreeSet};

/// The names a settings file may have, at the root of the folder it is for.
pub const FILES: &[&str] = &["axiom.axiom", "axiom.ax"];
/// The name of the block that holds the settings.
pub const NAME: &str = "Axiom";
pub const SURFACES: &[&str] = &["braces", "indent", "lines"];
pub const LANGUAGES: &[&str] = &["en", "de"];
pub const CASES: &[&str] = &["PascalCase", "camelCase", "snake_case", "UPPER_CASE"];
/// What a name can be, as `names` says it, and the mark that says so (crates/axiom-core/src/marks.rs).
pub const NAMED: &[(&str, &str)] = &[
    ("set", "set"),
    ("function", "function"),
    ("member", "constant"),
    ("value", "variable"),
    ("field", "field"),
    ("structure", "namespace"),
];

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Settings {
    pub surface: Option<String>,
    pub stored: Option<String>,
    pub spelling: bool,
    pub definitions_first: bool,
    pub words: BTreeSet<String>,
    pub language: Option<String>,
    pub files: Option<Pattern>,
    /// The set `files` names (`AxiomFile`), when it names one.
    pub files_set: Option<String>,
    /// By what a name is (the first of a pair in `NAMED`): the case it is written in.
    pub names: BTreeMap<String, String>,
    /// The notation its files are written in, `signs` or `en` (docs/sketch/60-notation.axiom).
    pub notation: Option<String>,
    /// Own words for signs, `signs { "|" = "oder" }`: a sign and its words.
    pub signs: BTreeMap<String, Vec<String>>,
    /// The paths from the root that are the system of the folder (`system = {"lib", "web"}`).
    pub system: BTreeSet<String>,
}

impl Settings {
    /// The words the files of the folder are read with: those of `notation`,
    /// and the own ones of `signs` on top. Empty when neither is said.
    pub fn notation(&self) -> Notation {
        let mut notation = self
            .notation
            .as_deref()
            .and_then(Notation::named)
            .unwrap_or_default();
        if !self.signs.is_empty() {
            notation.name = match notation.name.as_str() {
                "" => "of this folder".into(),
                name => format!("{name} with own words"),
            };
        }
        for (sign, words) in &self.signs {
            for word in words {
                notation.words.insert(word.clone(), sign.clone());
            }
            // An own word is how the sign is written from now on.
            if let Some(first) = words.first() {
                notation.spelled.insert(sign.clone(), first.clone());
            }
        }
        notation
    }
}

// Borrow the input for one scan. The generated reader owns the traversal,
// shape rules, word lists and decision about the language of the text.
struct WordInput<'a>(&'a str);

impl word_reader::Terminal for () {}
impl word_reader::Storage for () {}

fn scalar(n: i64) -> Option<char> {
    char::from_u32(n.try_into().ok()?)
}

impl word_reader::Open for WordInput<'_> {
    fn word_scalar<E: word_reader::Terminal + word_reader::Storage>(
        &self,
        p: i64,
        _: &mut E,
    ) -> i64 {
        usize::try_from(p)
            .ok()
            .and_then(|i| self.0.get(i..))
            .and_then(|s| s.chars().next())
            .map_or(-1, |ch| ch as i64)
    }

    fn word_alphabetic(&self, c: i64) -> bool {
        scalar(c).is_some_and(char::is_alphabetic)
    }

    fn word_upper(&self, c: i64) -> bool {
        scalar(c).is_some_and(char::is_uppercase)
    }

    fn word_lower(&self, c: i64) -> bool {
        scalar(c).is_some_and(char::is_lowercase)
    }

    fn word_numeric(&self, c: i64) -> bool {
        scalar(c).is_some_and(char::is_numeric)
    }

    fn word_simple_lower(&self, c: i64) -> i64 {
        scalar(c)
            .and_then(|ch| ch.to_lowercase().next())
            .map_or(-1, |ch| ch as i64)
    }
}

fn plain_word(word: &str) -> bool {
    word_shape(0, word.len() as i64, 5, &mut (), &WordInput(word))
}

/// What a settings file says, and what is wrong with how it says it.
#[derive(Clone, Debug, Default)]
pub struct Read {
    pub settings: Settings,
    pub findings: Vec<Finding>,
}

fn finding(start: usize, end: usize, code: &str, severity: &str, message: String) -> Finding {
    Finding {
        start,
        end,
        code: code.into(),
        message,
        severity: severity.into(),
    }
}

fn listed(names: &[&str]) -> String {
    names
        .iter()
        .map(|n| format!("`{n}`"))
        .collect::<Vec<_>>()
        .join(", ")
}

/// The one name a value is, when it is one name.
fn word(value: &[Token]) -> Option<&str> {
    match value {
        [only] if only.kind == "id" => Some(&only.text),
        _ => None,
    }
}

/// The words between the quotes of a value that is one text, as they are meant:
/// `\\` is one `\`, `\"` is a `"`, every other `\` stays with its sign.
fn text(model: &DocumentModel, value: &[Token]) -> Option<String> {
    let [only] = value else { return None };
    if only.kind != "string" {
        return None;
    }
    let raw = utf16_slice(&model.source.text, only.content_start?, only.content_end?);
    crate::syntax::unescape(&raw, crate::doc_scanner::EscapeMode::FolderWord)
}

/// The body of `regex"…"` the value is, or of the set of this file it names.
fn regex_set(model: &DocumentModel, value: &[Token]) -> Option<String> {
    let regex = |tokens: &[Token]| match tokens {
        [only] => crate::foreign::parts(only)
            .filter(|(tag, _)| *tag == "regex")
            .map(|(_, body)| body.to_string()),
        _ => None,
    };
    if let Some(body) = regex(value) {
        return Some(body);
    }
    let [name] = value else { return None };
    if name.kind != "id" {
        return None;
    }
    model
        .declarations
        .iter()
        .filter(|d| d.path.len() == 1 && d.path[0] == name.text)
        .find_map(|d| regex(d.value.as_deref()?))
}

fn listed_words(model: &DocumentModel, tokens: &[Token]) -> Option<BTreeSet<String>> {
    let (first, rest) = tokens.split_first()?;
    let (last, words) = rest.split_last()?;
    if first.text != "{" || last.text != "}" {
        return None;
    }
    let mut out = BTreeSet::new();
    for token in words {
        if token.kind == "newline" || token.text == "," {
            continue;
        }
        let value = word(std::slice::from_ref(token))
            .map(str::to_owned)
            .or_else(|| text(model, std::slice::from_ref(token)))?;
        out.insert(value.to_lowercase());
    }
    Some(out)
}

/// The paths of `system = {"lib", "web/src"}`: texts or names in braces, each a
/// path from the root without `..`, a leading or a trailing `/`.
fn listed_paths(model: &DocumentModel, tokens: &[Token]) -> Option<BTreeSet<String>> {
    let (first, rest) = tokens.split_first()?;
    let (last, items) = rest.split_last()?;
    if first.text != "{" || last.text != "}" {
        return None;
    }
    let mut out = BTreeSet::new();
    for token in items {
        if token.kind == "newline" || token.text == "," {
            continue;
        }
        let path = word(std::slice::from_ref(token))
            .map(str::to_owned)
            .or_else(|| text(model, std::slice::from_ref(token)))?;
        if path.is_empty()
            || path.starts_with('/')
            || path.ends_with('/')
            || path
                .split('/')
                .any(|part| part.is_empty() || part == "." || part == "..")
        {
            return None;
        }
        out.insert(path);
    }
    Some(out)
}

/// Whether a file of this name is where the settings of its folder stand.
pub fn is_settings(name: &str) -> bool {
    FILES.contains(&name)
}

/// What `Axiom { … }` of a file says. `None` when the file has none.
pub fn read(model: &DocumentModel) -> Option<Read> {
    if model.draft == Some(true) {
        return None;
    }
    model
        .declarations
        .iter()
        .find(|d| matches!(d.kind.as_str(), "set" | "config") && d.path == [NAME])?;
    let mut read = Read::default();
    // Every own word with the sign it stands for and where it is said.
    let mut own: Vec<(String, String, usize, usize)> = vec![];
    for d in &model.declarations {
        if d.kind != "value" || d.path.first().map(String::as_str) != Some(NAME) {
            continue;
        }
        let keys: Vec<&str> = d.path[1..].iter().map(String::as_str).collect();
        let value = d.value.as_deref().unwrap_or_default();
        let (from, to) = match (value.first(), value.last()) {
            (Some(first), Some(last)) => (first.start, last.end),
            _ => (d.start, d.end),
        };
        let mut one_of = |what: &str, among: &[&str]| -> Option<String> {
            let found = word(value).filter(|w| among.contains(w)).map(String::from);
            if found.is_none() {
                read.findings.push(finding(
                    from,
                    to,
                    "settings-value",
                    "error",
                    format!("`{what}` is one of {}", listed(among)),
                ));
            }
            found
        };
        match keys.as_slice() {
            ["surface"] => read.settings.surface = one_of("surface", SURFACES),
            ["stored"] => read.settings.stored = one_of("stored", SURFACES),
            ["definitionsFirst"] => read.settings.definitions_first = one_of("definitionsFirst", &["on", "off"]).as_deref() == Some("on"),
            ["spelling"] => read.settings.spelling = one_of("spelling", &["on", "off"]).as_deref() == Some("on"),
            ["words"] => match listed_words(model, value) {
                Some(words) => read.settings.words = words,
                None => read.findings.push(finding(from, to, "settings-value", "error", "words is a set of identifiers or quoted words".into())),
            },
            ["system"] => match listed_paths(model, value) {
                Some(paths) => read.settings.system = paths,
                None => read.findings.push(finding(from, to, "settings-value", "error", "`system` is a set of paths from the root, `{\"lib\", \"web/src\"}`".into())),
            },
            ["language"] => read.settings.language = one_of("language", LANGUAGES),
            ["notation"] => read.settings.notation = one_of("notation", &operators().notation_names()),
            ["signs", written] => {
                let sign = &crate::operators::name(written);
                let sign = sign.as_str();
                let words = text(model, value)
                    .map(|w| BTreeSet::from([w]))
                    .or_else(|| listed_words(model, value));
                match words {
                    _ if !operators().signs.iter().any(|s| s == sign) => read.findings.push(finding(
                        d.start,
                        d.end,
                        "settings-value",
                        "error",
                        format!("`{sign}` is no sign a word can stand for; there are {}", listed(&operators().signs.iter().map(String::as_str).collect::<Vec<_>>())),
                    )),
                    Some(words) if words.iter().all(|w| plain_word(w)) => {
                        own.extend(words.iter().map(|w| (w.clone(), sign.to_string(), from, to)));
                        read.settings.signs.insert(sign.to_string(), words.into_iter().collect());
                    }
                    _ => read.findings.push(finding(
                        from,
                        to,
                        "settings-value",
                        "error",
                        format!("the words for `{sign}` are a text, `\"oder\"`, or a set of them, each one word of letters"),
                    )),
                }
            }
            // The older word for a declared set: read as `set`, and named.
            ["names", "type"] => {
                if let Some(case) = one_of("names.type", CASES) {
                    read.settings.names.insert("set".into(), case);
                }
                read.findings.push(finding(
                    d.start,
                    d.end,
                    "settings-unknown",
                    "warning",
                    "`names.type` is called `names.set`: a type is a set. It is read as `names.set`.".into(),
                ));
            }
            ["names", what] if NAMED.iter().any(|(name, _)| name == what) => {
                if let Some(case) = one_of(&format!("names.{what}"), CASES) {
                    read.settings.names.insert((*what).into(), case);
                }
            }
            // `files = AxiomFile` with `AxiomFile = regex"…"`: a set of names,
            // which holds the whole name as a regex set does. A text is the
            // older form, a pattern found anywhere in the name.
            ["files"] => match regex_set(model, value)
                .map(|body| Pattern::compile(&body, true))
                .or_else(|| text(model, value).map(|source| Pattern::read(&source)))
            {
                Some(Ok(pattern)) => {
                    read.settings.files = Some(pattern);
                    read.settings.files_set = match value {
                        [name] if name.kind == "id" => Some(name.text.clone()),
                        _ => None,
                    };
                }
                Some(Err(why)) => read.findings.push(finding(
                    from,
                    to,
                    "settings-value",
                    "error",
                    format!("`files` is not a pattern that is read: {why}"),
                )),
                None => read.findings.push(finding(
                    from,
                    to,
                    "settings-value",
                    "error",
                    "`files` is a set of names, `AxiomFile = regex\"…\"` declared in this file, or `regex\"…\"` itself".into(),
                )),
            },
            ["names", what] => read.findings.push(finding(
                d.start,
                d.end,
                "settings-unknown",
                "warning",
                format!(
                    "`names.{what}` is no kind of name; there are {}",
                    listed(&NAMED.iter().map(|(name, _)| *name).collect::<Vec<_>>())
                ),
            )),
            _ => read.findings.push(finding(
                d.start,
                d.end,
                "settings-unknown",
                "warning",
                format!(
                    "`{}` is no setting; there are surface, stored, language, notation, signs, files, names, definitionsFirst, spelling, words and system",
                    keys.join(".")
                ),
            )),
        }
    }
    // A word stands for one sign: two of its own, or one of its own and one
    // of the notation it adds to, may not share a word.
    let shipped = read
        .settings
        .notation
        .as_deref()
        .and_then(Notation::named)
        .unwrap_or_default();
    let mut taken: BTreeMap<String, String> = shipped.words;
    for (word, sign, from, to) in own {
        match taken.get(&word) {
            Some(other) if *other != sign => read.findings.push(finding(
                from,
                to,
                "notation-twice",
                "error",
                format!("`{word}` stands for `{other}` already, and a word stands for one sign"),
            )),
            _ => {
                taken.insert(word, sign);
            }
        }
    }
    Some(read)
}

/// Whether a name is written in a case.
pub fn in_case(name: &str, case: &str) -> bool {
    let rule = CASES
        .iter()
        .position(|&c| c == case)
        .map_or(0, |i| i as i64 + 1);
    word_shape(0, name.len() as i64, rule, &mut (), &WordInput(name))
}

fn called(language: &str) -> &'static str {
    match language {
        "en" => "English",
        "de" => "German",
        _ => "another language",
    }
}

pub fn reads_as(text: &str) -> Option<&'static str> {
    let language = word_language(0, text.len() as i64, &mut (), &WordInput(text));
    LANGUAGES.get(usize::try_from(language - 1).ok()?).copied()
}

/// The texts of a file that are written for a reader: its comments (lines
/// that follow each other are one text) and what `doc` and `todo` say.
fn prose(model: &DocumentModel) -> Vec<(usize, usize, String)> {
    let source = &model.source.text;
    let mut out: Vec<(usize, usize, String)> = vec![];
    let mut last: Option<usize> = None;
    for comment in &model.comments {
        let said = utf16_slice(source, comment.start, comment.end);
        let between = last.map(|end| utf16_slice(source, end, comment.start));
        match (out.last_mut(), between) {
            (Some(open), Some(between))
                if between.chars().all(char::is_whitespace)
                    && between.matches('\n').count() <= 1 =>
            {
                open.1 = comment.end;
                open.2.push('\n');
                open.2.push_str(&said);
            }
            _ => out.push((comment.start, comment.end, said)),
        }
        last = Some(comment.end);
    }
    let mut saying = false;
    for token in &model.tokens {
        match token.kind.as_str() {
            "newline" => saying = false,
            "id" if token.text == "doc" || token.text == "todo" => saying = true,
            "string" if saying => {
                if let (Some(start), Some(end)) = (token.content_start, token.content_end) {
                    out.push((start, end, utf16_slice(source, start, end)));
                }
                saying = false;
            }
            _ => {}
        }
    }
    out.sort_by_key(|(start, _, _)| *start);
    out
}

/// The members a file names where it writes a set in braces: `{plain, loud}`.
/// They are declared nowhere else, so this is where their spelling is decided.
fn members(model: &DocumentModel) -> Vec<&Token> {
    let mut out: Vec<&Token> = vec![];
    for d in &model.declarations {
        for tokens in [d.value.as_deref(), d.annotation.as_deref()]
            .into_iter()
            .flatten()
        {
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
                // As the marks read it (crates/axiom-core/src/marks.rs, `states`).
                let plain = inside.iter().all(|t| {
                    matches!(t.kind.as_str(), "id" | "number" | "string" | "newline")
                        || [",", "+", "-"].contains(&t.text.as_str())
                });
                if plain {
                    out.extend(inside.iter().filter(|t| {
                        t.kind == "id" && !["true", "false", "null"].contains(&t.text.as_str())
                    }));
                }
                i = close + 1;
            }
        }
    }
    out.sort_by_key(|t| t.start);
    out.dedup_by_key(|t| t.start);
    out
}

/// What a file does not keep of the settings of its folder: names in another
/// case (an error: the rule is written down) and texts in another language (a
/// warning: the language is read from the words, not known).
pub fn check(settings: &Settings, analysis: &Analysis, uri: &str) -> Vec<Finding> {
    let Some(model) = analysis.model(uri) else {
        return vec![];
    };
    if model.draft == Some(true) {
        return vec![];
    }
    let mut findings = vec![];
    if settings.definitions_first || !settings.names.is_empty() {
        if let Some(case) = settings.names.get("member") {
            for member in members(model) {
                if !in_case(&member.text, case) {
                    findings.push(finding(
                        member.start,
                        member.end,
                        "name-case",
                        "error",
                        format!(
                            "`{}` is a member of a set: this folder writes those in {case}",
                            member.text
                        ),
                    ));
                }
            }
        }
        let marked = marks(analysis, uri);
        for mark in &marked.marks {
            if !mark.declared {
                let Some(target) = mark.name.and_then(|id| marked.names.get(id)) else {
                    continue;
                };
                if settings.definitions_first && target.uri.is_none() && mark.start < target.start {
                    findings.push(finding(
                        mark.start,
                        mark.end,
                        "definition-order",
                        "error",
                        format!("Declare `{}` before this use.", target.path),
                    ));
                }
                continue;
            }
            let Some((what, _)) = NAMED.iter().find(|(_, kind)| *kind == mark.kind) else {
                continue;
            };
            let Some(case) = settings.names.get(*what) else {
                continue;
            };
            let name = utf16_slice(&model.source.text, mark.start, mark.end);
            // A name in quotes is a text of its own (`"Build output"`): no case is asked of it.
            if !name.starts_with('"') && !in_case(&name, case) {
                findings.push(finding(
                    mark.start,
                    mark.end,
                    "name-case",
                    "error",
                    format!("`{name}` is a {what}: this folder writes those in {case}"),
                ));
            }
        }
    }
    findings.sort_by_key(|f| (f.start, f.end));
    findings.dedup_by_key(|f| (f.start, f.end));
    if let Some(language) = &settings.language {
        for (start, end, said) in prose(model) {
            if let Some(other) = reads_as(&said).filter(|other| other != language) {
                findings.push(finding(
                    start,
                    end,
                    "language",
                    "warning",
                    format!(
                        "this reads as {}; the folder is written in {} (`language = {language}`)",
                        called(other),
                        called(language)
                    ),
                ));
            }
        }
    }
    findings
}

/// What is wrong with the name of a file, when the folder says how files are named.
pub fn file_name(settings: &Settings, name: &str) -> Option<Finding> {
    let pattern = settings.files.as_ref()?;
    match pattern.try_matches(name) {
        Some(true) => return None,
        None => {
            return Some(finding(
                0,
                0,
                "file-name-open",
                "information",
                "The filename exceeds the pattern reader's input or search limit.".into(),
            ))
        }
        Some(false) => {}
    }
    Some(finding(
        0,
        0,
        "file-name",
        "error",
        match &settings.files_set {
            Some(set) => format!(
                "the name `{name}` is no {set}, the set of names this folder gives its files"
            ),
            None => format!(
                "the name `{name}` does not match `{}`, the pattern this folder gives its files",
                pattern.source
            ),
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;

    const SETTINGS: &str = r#"Surface = {braces, lines}
Language = {en, de}
Case = {PascalCase, camelCase, snake_case, UPPER_CASE}

Axiom {
    doc "How this folder is written."
    surface: Surface = lines
    language: Language = de
    files: Text = "^[a-z][a-z0-9-]*\\.(axiom|ax)$"
    names {
        set: Case = PascalCase
        function: Case = camelCase
        member: Case = snake_case
    }
}
"#;

    fn model(name: &str, text: &str) -> DocumentModel {
        parse_source(Source {
            uri: format!("file:///{name}"),
            text: text.into(),
            group: None,
        })
    }

    fn settings(text: &str) -> Read {
        read(&model("axiom.axiom", text)).expect("Axiom { }")
    }

    fn found(settings: &Settings, text: &str) -> Vec<String> {
        let analysis = analyze_documents(vec![model("shop.axiom", text)]);
        check(settings, &analysis, "file:///shop.axiom")
            .into_iter()
            .map(|f| {
                format!(
                    "{} {} {}",
                    f.code,
                    f.severity,
                    utf16_slice(text, f.start, f.end)
                )
            })
            .collect()
    }

    #[test]
    fn a_settings_file_is_read() {
        let whole = settings(SETTINGS);
        assert_eq!(whole.findings.len(), 0, "{:?}", whole.findings);
        let said = whole.settings;
        assert_eq!(said.surface.as_deref(), Some("lines"));
        assert_eq!(said.language.as_deref(), Some("de"));
        assert_eq!(
            said.files.as_ref().map(|p| p.source.as_str()),
            Some(r"^[a-z][a-z0-9-]*\.(axiom|ax)$")
        );
        assert_eq!(
            said.names.iter().collect::<Vec<_>>(),
            [
                (&"function".to_string(), &"camelCase".to_string()),
                (&"member".to_string(), &"snake_case".to_string()),
                (&"set".to_string(), &"PascalCase".to_string()),
            ]
        );
        // The older word for a set is read as `set`, and named.
        let older = settings("Axiom {\n    names {\n        type = PascalCase\n    }\n}\n");
        assert_eq!(
            older.settings.names.get("set").map(String::as_str),
            Some("PascalCase")
        );
        assert_eq!(
            older
                .findings
                .iter()
                .map(|f| format!("{} {}", f.code, f.severity))
                .collect::<Vec<_>>(),
            ["settings-unknown warning"]
        );
        assert!(read(&model("axiom.axiom", "Other {\n    a = 1\n}\n")).is_none());
        // A value named Axiom is no block of settings.
        assert!(read(&model("axiom.axiom", "Axiom = 1\n")).is_none());
        // The same block as a `config` reads the same.
        let config = settings(&SETTINGS.replace("\nAxiom {", "\nconfig Axiom {"));
        assert_eq!(config.findings.len(), 0, "{:?}", config.findings);
        assert_eq!(config.settings, settings(SETTINGS).settings);
        assert!(read(&model("axiom.axiom", &format!("@draft\n{SETTINGS}"))).is_none());
        assert!(is_settings("axiom.ax") && !is_settings("Axiom.axiom"));
    }

    #[test]
    fn a_folder_names_its_notation_and_its_own_words() {
        // docs/sketch/60-notation.axiom
        let read = settings(
            "Axiom {\n    notation = en\n    signs {\n        \"->\" = \"nach\"\n        \"|\" = {\"oder\", \"or2\"}\n    }\n}\n",
        );
        assert!(read.findings.is_empty(), "{:?}", read.findings);
        let notation = read.settings.notation();
        assert_eq!(notation.name, "en with own words");
        for (word, sign) in [
            ("to", "->"),
            ("nach", "->"),
            ("oder", "|"),
            ("or2", "|"),
            ("plus", "+"),
        ] {
            assert_eq!(
                notation.words.get(word).map(String::as_str),
                Some(sign),
                "{word}"
            );
        }
        // Without the setting, nothing is read as a sign.
        assert!(settings("Axiom {\n    surface = braces\n}\n")
            .settings
            .notation()
            .is_empty());
        let wrong = settings(
            "Axiom {\n    notation = fr\n    signs {\n        \"(\" = \"auf\"\n        \"-\" = \"plus\"\n        \"*\" = \"two words\"\n    }\n}\n",
        );
        let said: Vec<&str> = wrong.findings.iter().map(|f| f.code.as_str()).collect();
        assert_eq!(said, ["settings-value", "settings-value", "settings-value"]);
        let twice = settings(
            "Axiom {\n    notation = en\n    signs {\n        \"-\" = \"plus\"\n    }\n}\n",
        );
        let said: Vec<String> = twice
            .findings
            .iter()
            .map(|f| format!("{} {}", f.code, f.message))
            .collect();
        assert_eq!(
            said,
            ["notation-twice `plus` stands for `+` already, and a word stands for one sign"]
        );
    }

    #[test]
    fn a_folder_says_which_of_its_folders_are_its_system() {
        let read = settings("Axiom {\n    system = {\"lib\", \"web/src\", crates}\n}\n");
        assert!(read.findings.is_empty(), "{:?}", read.findings);
        assert_eq!(
            read.settings
                .system
                .iter()
                .map(String::as_str)
                .collect::<Vec<_>>(),
            ["crates", "lib", "web/src"]
        );
        for wrong in [
            "\"lib\"",
            "{\"../up\"}",
            "{\"/lib\"}",
            "{\"lib/\"}",
            "{\"\"}",
        ] {
            let read = settings(&format!("Axiom {{\n    system = {wrong}\n}}\n"));
            assert_eq!(
                read.findings
                    .iter()
                    .map(|f| f.code.as_str())
                    .collect::<Vec<_>>(),
                ["settings-value"],
                "{wrong}"
            );
            assert!(read.settings.system.is_empty());
        }
    }

    #[test]
    fn what_a_settings_file_says_wrong_is_found() {
        let read = settings(
            "Axiom {\n    surface = tabs\n    language = \"de\"\n    files = \"(a\"\n    colour = red\n    names {\n        set = kebab\n        thing = camelCase\n        value = camelCase\n    }\n}\n",
        );
        let said: Vec<String> = read
            .findings
            .iter()
            .map(|f| format!("{} {}", f.code, f.severity))
            .collect();
        assert_eq!(
            said,
            [
                "settings-value error",
                "settings-value error",
                "settings-value error",
                "settings-unknown warning",
                "settings-value error",
                "settings-unknown warning",
            ]
        );
        assert!(read.findings[2].message.contains("not closed"));
        assert_eq!(read.settings.surface, None);
        assert_eq!(
            read.settings.names.get("value").map(String::as_str),
            Some("camelCase")
        );
    }

    #[test]
    fn cases() {
        for (name, case, holds) in [
            ("OrderDesk", "PascalCase", true),
            ("orderDesk", "PascalCase", false),
            ("Order_Desk", "PascalCase", false),
            ("orderDesk", "camelCase", true),
            ("order", "camelCase", true),
            ("order_desk", "camelCase", false),
            ("order_desk2", "snake_case", true),
            ("order__desk", "snake_case", false),
            ("orderDesk", "snake_case", false),
            ("ORDER_DESK", "UPPER_CASE", true),
            ("Order_DESK", "UPPER_CASE", false),
            ("größe", "camelCase", true),
            ("Größe", "PascalCase", true),
            ("𐐀z", "PascalCase", true),
            ("猫", "PascalCase", false),
            ("Σύνολο", "PascalCase", true),
            ("τιμή_α", "snake_case", true),
            ("τιμή_Β", "snake_case", false),
            ("τιμή_Ⅷ", "snake_case", true),
            ("Δ_٢", "UPPER_CASE", true),
            ("δ_猫", "snake_case", false),
            ("A猫", "PascalCase", true),
            ("a", "unknown", true),
            ("", "unknown", false),
        ] {
            assert_eq!(in_case(name, case), holds, "{name} as {case}");
        }
    }

    #[test]
    fn names_are_held_to_the_case_of_what_they_are() {
        let said = settings(SETTINGS).settings;
        let text = "Tone = {plain, veryLoud}\nreceipt {\n    total: Natural\n}\nSave: Receipt -> Tone\nmodule shop {\n    Order\n}\n\"Build output\"\n";
        assert_eq!(
            found(&said, text),
            [
                "name-case error veryLoud",
                "name-case error receipt",
                "name-case error Save",
            ]
        );
        assert_eq!(found(&Settings::default(), text), Vec::<String>::new());
    }

    #[test]
    fn word_boundaries_and_exact_votes() {
        assert!(plain_word("動作__٢"));
        assert!(!plain_word("٣猫"));
        assert!(!plain_word("猫🌱"));
        assert_eq!(reads_as("the and 猫 犬"), Some("en"));
        assert_eq!(reads_as("猫 犬 The AND"), Some("en"));
        assert_eq!(reads_as("the and 猫犬"), None);
        assert_eq!(reads_as("the猫 and 犬 this猫"), None);
        assert_eq!(reads_as("the and der die"), None);
        assert_eq!(reads_as("der die the and und"), Some("de"));
        assert_eq!(reads_as("FÜR ÜBER 猫 犬"), Some("de"));
        assert_eq!(reads_as("Kann der 猫 犬"), Some("de"));
        assert_eq!(reads_as("İs the 猫 犬"), None);
        assert_eq!(reads_as("Ⓐthe and 猫 犬"), None);
        let mut all = BTreeSet::new();
        for (german, language, size) in [(false, "en", 43), (true, "de", 55)] {
            let words = word_reader::word_list(german);
            let entries = words.split(' ').collect::<Vec<_>>();
            assert_eq!(entries.len(), size);
            assert!(entries.windows(2).all(|w| w[0] < w[1]));
            for word in entries {
                assert!(all.insert(word.to_owned()));
                let sentence = format!("{word} 猫 犬 {}", word.to_uppercase());
                assert_eq!(reads_as(&sentence), Some(language), "{word}");
            }
        }
    }

    #[test]
    fn a_text_in_another_language_is_noted() {
        assert_eq!(
            reads_as("Der Laden ist nicht offen und das bleibt so."),
            Some("de")
        );
        assert_eq!(
            reads_as("The shop is not open and it stays that way."),
            Some("en")
        );
        assert_eq!(reads_as("axiom check . --json"), None);
        assert_eq!(reads_as("Der Laden"), None);
        let said = settings(SETTINGS).settings;
        let text = "// The shop takes an order and\n// gives it to the kitchen.\n\n// Der Laden nimmt eine Bestellung an und gibt sie der Küche.\nmodule Shop {\n    doc \"What the shop does is not a secret of the kitchen.\"\n    doc \"Was der Laden tut, ist kein Geheimnis der Küche.\"\n    todo \"Say how the order is paid and by whom.\"\n}\nname = \"The text of a value is not for a reader of the file.\"\n";
        assert_eq!(
            found(&said, text),
            [
                "language warning // The shop takes an order and\n// gives it to the kitchen.",
                "language warning What the shop does is not a secret of the kitchen.",
                "language warning Say how the order is paid and by whom.",
            ]
        );
    }

    #[test]
    fn a_file_name_is_held_to_the_pattern() {
        let said = settings(SETTINGS).settings;
        assert!(file_name(&said, "order-desk.axiom").is_none());
        let wrong = file_name(&said, "OrderDesk.axiom").expect("a finding");
        assert_eq!(
            (wrong.code.as_str(), wrong.severity.as_str()),
            ("file-name", "error")
        );
        assert!(wrong.message.contains("OrderDesk.axiom"));
        assert!(file_name(&Settings::default(), "Anything at all").is_none());
    }

    #[test]
    fn the_names_of_files_are_a_set() {
        let named = settings(
            "AxiomFile = regex\"[a-z0-9][a-z0-9_-]*\\.axiom\"\nAxiom {\n    files = AxiomFile\n}\n",
        );
        assert_eq!(named.findings.len(), 0, "{:?}", named.findings);
        let said = named.settings;
        assert!(file_name(&said, "qa-pc.axiom").is_none());
        // The set holds the whole name, as `regex"…"` does everywhere.
        for name in ["Qa-pc.axiom", "qa-pc.axiom.bak", "x.ax"] {
            let wrong = file_name(&said, name).expect(name);
            assert_eq!(
                wrong.message,
                format!("the name `{name}` is no AxiomFile, the set of names this folder gives its files")
            );
        }
        // `regex"…"` itself reads the same.
        let inline = settings("Axiom {\n    files = regex\"[a-z]+\\.axiom\"\n}\n").settings;
        assert!(file_name(&inline, "plan.axiom").is_none());
        assert!(file_name(&inline, "plan2.axiom").is_some());
        // A name that is no regex set is said so.
        let open = settings("Other = {a, b}\nAxiom {\n    files = Other\n}\n");
        assert_eq!(open.findings.len(), 1, "{:?}", open.findings);
        assert!(open.findings[0].message.contains("set of names"));
        assert!(open.settings.files.is_none());
    }
}
