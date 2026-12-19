//! Names: an Axiom name in the convention of a target language, and what
//! happens when two of them come out the same.
//!
//! Shared by the emitters, so a further language only says its convention
//! and its reserved words.
use super::model::{Function, Member, MemberKind, Model, Name, Shape, TypeRef, Variant};
use super::Note;
use crate::model::Span;
use crate::name_policy::{
    name_style, reserve_helper, starts_word,
    NameRole::{self, *},
    NameStyle::*,
    NameTarget::{self, *},
};
use crate::reserved_names::*;
use std::collections::BTreeSet;

/// The words of a name: split at everything that is no letter or digit, and
/// where small letters turn into a capital (`usbC` is `usb`, `C`;
/// `HTTPServer` is `HTTP`, `Server`).
pub fn words(text: &str) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    let mut word = String::new();
    let mut chars = text.chars().peekable();
    let mut previous: Option<char> = None;
    while let Some(c) = chars.next() {
        if !c.is_alphanumeric() {
            if !word.is_empty() {
                out.push(std::mem::take(&mut word));
            }
            previous = None;
            continue;
        }
        let starts = starts_word(
            c.is_uppercase(),
            previous.is_some_and(|p| p.is_lowercase() || p.is_numeric()),
            previous.is_some_and(char::is_uppercase),
            chars.peek().is_some_and(|n| n.is_lowercase()),
        );
        if starts && !word.is_empty() {
            out.push(std::mem::take(&mut word));
        }
        word.push(c);
        previous = Some(c);
    }
    if !word.is_empty() {
        out.push(word);
    }
    out
}

fn all_words(parts: &[String]) -> Vec<String> {
    parts.iter().flat_map(|p| words(p)).collect()
}

fn capital(word: &str) -> String {
    let mut chars = word.chars();
    match chars.next() {
        Some(first) => first
            .to_uppercase()
            .chain(chars.flat_map(char::to_lowercase))
            .collect(),
        None => String::new(),
    }
}

/// `[save, Output]` as `SaveOutput`.
pub fn upper_camel(parts: &[String]) -> String {
    let name: String = all_words(parts).iter().map(|w| capital(w)).collect();
    match name.chars().next() {
        None => "Unnamed".into(),
        Some(c) if c.is_numeric() => format!("N{name}"),
        _ => name,
    }
}

/// `[save, Output]` as `saveOutput`.
pub fn lower_camel(parts: &[String]) -> String {
    let words = all_words(parts);
    let name: String = words
        .iter()
        .enumerate()
        .map(|(i, w)| if i == 0 { w.to_lowercase() } else { capital(w) })
        .collect();
    match name.chars().next() {
        None => "unnamed".into(),
        Some(c) if c.is_numeric() => format!("n{name}"),
        _ => name,
    }
}

/// `[save, Output]` as `save_output`.
pub fn snake(parts: &[String]) -> String {
    let name = all_words(parts)
        .iter()
        .map(|w| w.to_lowercase())
        .collect::<Vec<_>>()
        .join("_");
    match name.chars().next() {
        None => "unnamed".into(),
        Some(c) if c.is_numeric() => format!("n{name}"),
        _ => name,
    }
}

/// `[max, Retries]` as `MAX_RETRIES`.
pub fn screaming(parts: &[String]) -> String {
    snake(parts).to_uppercase()
}

/// A name both target languages take as it is: a letter or `_`, then letters,
/// digits and `_`.
pub fn is_identifier(text: &str) -> bool {
    let mut chars = text.chars();
    chars.next().is_some_and(|c| c.is_alphabetic() || c == '_')
        && chars.all(|c| c.is_alphanumeric() || c == '_')
}

impl NameTarget {
    /// Collect the columns independently, so each member is appended once.
    pub fn listed(
        self,
        name: String,
        members: &[Member],
        tags: &[String],
        list: String,
        quote: fn(&str) -> String,
    ) -> Vec<String> {
        use crate::name_policy::{
            cpp_members, member_lines, rust_members, script_members, MemberForm::*, MemberLines,
        };
        let form = if members.iter().all(|m| m.kind == MemberKind::Name) {
            if self == CppNames && members.iter().any(|m| m.text.contains('\0')) {
                SizedMembers
            } else {
                TextMembers
            }
        } else if members.iter().all(|m| m.kind == MemberKind::Number) {
            NumberMembers
        } else {
            PlainMembers
        };
        let mut rows = MemberLines {
            tags: String::new(),
            entries: String::new(),
            forward: String::new(),
            reverse: String::new(),
        };
        for (i, m) in members.iter().enumerate() {
            let tag = if self == ScriptNames {
                String::new()
            } else {
                tags[i].clone()
            };
            let value = match m.kind {
                MemberKind::Name if form == SizedMembers => crate::name_policy::text_literal(
                    self,
                    quote(&m.text),
                    m.text.len().to_string(),
                    false,
                    true,
                ),
                MemberKind::Name => quote(&m.text),
                _ if self == ScriptNames => m.text.clone(),
                MemberKind::Number => float(&m.text),
                _ => String::new(),
            };
            let row = member_lines(self, form, name.clone(), tag, value, i == 0);
            rows.tags.push_str(&row.tags);
            rows.entries.push_str(&row.entries);
            rows.forward.push_str(&row.forward);
            rows.reverse.push_str(&row.reverse);
        }
        match self {
            RustNames => rust_members(form, name, members.len().to_string(), rows),
            CppNames => cpp_members(form, name, rows),
            ScriptNames => script_members(name, list, rows),
        }
    }

    fn escape(self, role: NameRole, mut name: String) -> String {
        let (words, helpers) = match self {
            RustNames => (RUST_WORDS, RUST_HELPERS),
            CppNames => (CPP_WORDS, CPP_HELPERS),
            ScriptNames => (TS_WORDS, TS_HELPERS),
        };
        if words.contains(&name.as_str())
            || reserve_helper(self, role) && helpers.contains(&name.as_str())
        {
            name.push('_');
        }
        name
    }

    fn spelling(self, role: NameRole, parts: &[String], own: bool) -> String {
        let single = matches!(parts, [one] if own && is_identifier(one));
        let capital = single
            && !parts[0].contains('_')
            && parts[0].chars().next().is_some_and(char::is_uppercase);
        let name = match name_style(self, role, single, capital) {
            Original => parts[0].clone(),
            UpperCamel => upper_camel(parts),
            LowerCamel => lower_camel(parts),
            LowerSnake => snake(parts),
            UpperSnake => screaming(parts),
        };
        self.escape(role, name)
    }

    pub fn generated_value(self, parts: &[String]) -> String {
        self.spelling(FunctionName, parts, false)
    }

    pub fn local(self, input: &str, taken: &Taken, space: Option<&str>) -> String {
        let mut name = self.spelling(FunctionName, &[input.to_owned()], true);
        if taken.has(&name) || space == Some(&name) {
            name.push('_');
        }
        name
    }

    pub fn declarations(self, model: &Model, notes: &mut Vec<Note>) -> Declarations {
        let mut taken = Taken::default();
        if self == CppNames {
            for word in CPP_HELPERS {
                taken.take(word);
            }
        }
        let mut assign = |role, name: &Name, at: &Span| {
            claim(
                &mut taken,
                name,
                at,
                &|parts, own| self.spelling(role, parts, own),
                notes,
            )
        };
        let types = model
            .types
            .iter()
            .map(|d| assign(TypeName, &d.name, &d.at))
            .collect();
        let effects = model
            .effects
            .iter()
            .map(|d| assign(TypeName, &d.name, &d.at))
            .collect();
        let constants = model
            .constants
            .iter()
            .map(|d| assign(ConstantName, &d.name, &d.at))
            .collect();
        let functions = model
            .functions
            .iter()
            .map(|d| assign(FunctionName, &d.name, &d.at))
            .collect();
        Declarations {
            taken,
            types,
            effects,
            constants,
            functions,
        }
    }

    /// Fields and variants each have a private namespace per type.
    pub fn parts(
        self,
        model: &Model,
        notes: &mut Vec<Note>,
        variant: impl Fn(usize, &TypeRef) -> String,
    ) -> Parts {
        let mut variants = Vec::with_capacity(model.types.len());
        let mut fields = Vec::with_capacity(model.types.len());
        for def in &model.types {
            let mut taken = Taken::default();
            let mut distinct = |name, what| {
                let name = self.escape(TypeName, name);
                let given = taken.numbered(&name);
                if given != name {
                    notes.push(Note {
                        start: def.at.start, end: def.at.end,
                        message: format!("name collision: a {what} of {} is generated as {given}, {name} is taken", def.name.axiom),
                    });
                }
                given
            };
            variants.push(match &def.shape {
                Shape::Members(ms) => ms
                    .iter()
                    .map(|m| distinct(member_name(self, m), "member"))
                    .collect(),
                Shape::Union(vs) => vs
                    .iter()
                    .enumerate()
                    .map(|(i, v)| {
                        let name = match v {
                            Variant::Member(m) => member_name(self, m),
                            Variant::Type(ty) => variant(i, ty),
                        };
                        distinct(name, "member")
                    })
                    .collect(),
                _ => vec![],
            });
            fields.push(match &def.shape {
                Shape::Record(fs) => fs
                    .iter()
                    .map(|f| {
                        distinct(
                            self.spelling(FunctionName, std::slice::from_ref(&f.name), true),
                            "field",
                        )
                    })
                    .collect(),
                _ => vec![],
            });
        }
        Parts { variants, fields }
    }
}

pub struct Declarations {
    pub taken: Taken,
    pub types: Vec<String>,
    pub effects: Vec<String>,
    pub constants: Vec<String>,
    pub functions: Vec<String>,
}

pub struct Parts {
    pub variants: Vec<Vec<String>>,
    pub fields: Vec<Vec<String>>,
}

pub struct Locals {
    pub effects: String,
    pub open: String,
    pub matched: String,
}

impl Locals {
    pub fn new(function: &Function, local: impl Fn(&str) -> String) -> Self {
        let mut bound: Vec<_> = function.params.iter().map(|p| local(&p.name)).collect();
        if let Some(body) = &function.body {
            bound.extend(body.binds().iter().map(|b| local(b)));
        }
        let free = |base: &str| fresh(base, &|name| bound.iter().any(|b| b == name));
        Self {
            effects: free("effects"),
            open: free("open"),
            matched: fresh("matched", &|name| bound.iter().any(|b| b.starts_with(name))),
        }
    }
}

pub fn float(text: &str) -> String {
    if text.contains('.') {
        text.to_string()
    } else {
        format!("{text}.0")
    }
}

fn member_name(target: NameTarget, member: &Member) -> String {
    let text = &member.text;
    if crate::name_policy::encode_member(
        target,
        text.is_ascii(),
        text.starts_with("Axu0") || text.starts_with("axu0"),
    ) {
        return format!("Axu0{}", crate::stamp::hex(text.as_bytes()));
    }
    if matches!(member.kind, MemberKind::Number) {
        let digits = member.text.trim_start_matches('-').replace('.', "_");
        let prefix = if member.text.starts_with('-') {
            "Neg"
        } else {
            "N"
        };
        format!("{prefix}{digits}")
    } else {
        upper_camel(std::slice::from_ref(&member.text))
    }
}

/// The names of one place of a target file where no two may be the same.
#[derive(Default)]
pub struct Taken(BTreeSet<String>);

impl Taken {
    pub fn has(&self, name: &str) -> bool {
        self.0.contains(name)
    }
    pub fn take(&mut self, name: &str) -> bool {
        self.0.insert(name.to_string())
    }
    /// `wanted`, or `wanted2`, `wanted3`, … when it is taken.
    pub fn numbered(&mut self, wanted: &str) -> String {
        if self.take(wanted) {
            return wanted.to_string();
        }
        let mut n = 2;
        loop {
            let name = format!("{wanted}{n}");
            if self.take(&name) {
                return name;
            }
            n += 1;
        }
    }
}

/// The name of a declaration in the target: its own words in the target's
/// convention. When another declaration has that name already, the blocks
/// around it are put in front; when that is taken too, it is numbered. A
/// name that could not be the one that was wanted is a note, so nothing is
/// renamed without a word.
pub fn claim(
    taken: &mut Taken,
    name: &Name,
    at: &Span,
    convert: &dyn Fn(&[String], bool) -> String,
    notes: &mut Vec<Note>,
) -> String {
    let wanted = convert(&name.words, name.own);
    if taken.take(&wanted) {
        return wanted;
    }
    let mut long = name.scope.clone();
    long.extend(name.words.iter().cloned());
    let qualified = convert(&long, false);
    let given = if !name.scope.is_empty() && taken.take(&qualified) {
        qualified
    } else {
        taken.numbered(&wanted)
    };
    notes.push(Note {
        start: at.start,
        end: at.end,
        message: format!(
            "name collision: {} is generated as {given}, {wanted} is taken",
            name.axiom
        ),
    });
    given
}

/// A name that no name in `taken` is: `base`, then `base_`, `base__`, ….
pub fn fresh(base: &str, taken: &dyn Fn(&str) -> bool) -> String {
    let mut name = base.to_string();
    while taken(&name) {
        name.push('_');
    }
    name
}

/// A text on one line: what a line comment can hold.
pub fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The first words of a text, for a message that names a step.
pub fn short(text: &str) -> String {
    let line = one_line(text);
    if line.chars().count() <= 72 {
        return line;
    }
    let cut: String = line.chars().take(69).collect();
    format!("{cut}...")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parts(names: &[&str]) -> Vec<String> {
        names.iter().map(|n| n.to_string()).collect()
    }

    #[test]
    fn a_name_is_split_into_words_and_put_together_in_each_convention() {
        assert_eq!(words("usbC"), ["usb", "C"]);
        assert_eq!(words("HTTPServer"), ["HTTP", "Server"]);
        assert_eq!(words("Build output"), ["Build", "output"]);
        assert_eq!(words("snake_case2go"), ["snake", "case2go"]);
        assert_eq!(upper_camel(&parts(&["save", "Output"])), "SaveOutput");
        assert_eq!(upper_camel(&parts(&["usbC"])), "UsbC");
        assert_eq!(upper_camel(&parts(&["#86d9ea"])), "N86d9ea");
        assert_eq!(upper_camel(&parts(&["!?"])), "Unnamed");
        assert_eq!(
            lower_camel(&parts(&["HTTPServer", "Members"])),
            "httpServerMembers"
        );
        assert_eq!(snake(&parts(&["maxRetries"])), "max_retries");
        assert_eq!(screaming(&parts(&["maxRetries"])), "MAX_RETRIES");
        assert!(is_identifier("_a1") && !is_identifier("1a") && !is_identifier("a b"));
    }

    #[test]
    fn target_and_role_control_spelling_and_escaping() {
        let id = |word: &str| parts(&[word]);
        assert_eq!(ScriptNames.spelling(TypeName, &id("Map"), true), "Map");
        assert_eq!(
            ScriptNames.spelling(FunctionName, &id("Math"), true),
            "Math_"
        );
        assert_eq!(ScriptNames.spelling(TypeName, &id("Math"), true), "Math");
        assert_eq!(
            ScriptNames.spelling(FunctionName, &id("class"), true),
            "class_"
        );
        for target in [RustNames, CppNames] {
            assert_eq!(
                target.spelling(TypeName, &id("HTTPServer"), true),
                "HTTPServer"
            );
            assert_eq!(
                target.spelling(TypeName, &id("HTTPServer"), false),
                "HttpServer"
            );
            assert_eq!(
                target.spelling(FunctionName, &id("HTTPServer"), true),
                "http_server"
            );
            assert_eq!(
                target.spelling(ConstantName, &id("usb2Port"), true),
                "USB2_PORT"
            );
        }
        assert_eq!(RustNames.spelling(TypeName, &id("Vec"), true), "Vec_");
        assert_eq!(CppNames.spelling(FunctionName, &id("main"), true), "main_");
        assert_eq!(words("ΣήμαHTTPÜber_3D"), ["Σήμα", "HTTP", "Über", "3", "D"]);
    }

    #[test]
    fn a_name_that_is_taken_gets_its_blocks_in_front_and_a_note() {
        let mut taken = Taken::default();
        let mut notes = vec![];
        let at = Span { start: 3, end: 7 };
        let camel = |p: &[String], _: bool| lower_camel(p);
        let first = Name::declared(&parts(&["Desk", "Signal"]), "kind");
        let second = Name::declared(&parts(&["Desk", "Hub"]), "kind");
        assert_eq!(claim(&mut taken, &first, &at, &camel, &mut notes), "kind");
        assert!(notes.is_empty());
        assert_eq!(
            claim(&mut taken, &second, &at, &camel, &mut notes),
            "deskHubKind"
        );
        assert_eq!(claim(&mut taken, &second, &at, &camel, &mut notes), "kind2");
        assert_eq!(notes.len(), 2);
        assert_eq!(
            notes[0].message,
            "name collision: Desk.Hub.kind is generated as deskHubKind, kind is taken"
        );
        assert_eq!((notes[0].start, notes[0].end), (3, 7));
    }
}
