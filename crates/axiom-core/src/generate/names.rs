//! Names: an Axiom name in the convention of a target language, and what
//! happens when two of them come out the same.
//!
//! Shared by the emitters, so a further language only says its convention
//! and its reserved words.
use super::model::{Function, Member, MemberKind, Model, Name, Shape, TypeRef, Variant};
use super::Note;
use crate::model::Span;
use crate::name_policy::{
    binding_base, collision_note, name_blocked, name_style, word_move,
    NameRole::{self, *},
    NameStyle::{self, *},
    NameTarget::{self, *},
    WordCursor, WordLetter,
};
use crate::reserved_names::*;
use std::collections::{BTreeMap, BTreeSet};

// Keep Unicode classification here. The planner returns byte spans
// into this immutable string, so no intermediate word needs a copy.
fn words(text: &str) -> impl Iterator<Item = &str> {
    let mut input = text.char_indices().chain([(text.len(), '\0')]).peekable();
    let mut cursor = WordCursor {
        start: -1,
        after_small: false,
        after_capital: false,
    };
    std::iter::from_fn(move || {
        while let Some((position, c)) = input.next() {
            let letter = WordLetter {
                position: position as i64,
                alphanumeric: c.is_alphanumeric(),
                small: c.is_lowercase() || c.is_numeric(),
                capital: c.is_uppercase(),
                before_lower: input.peek().is_some_and(|(_, n)| n.is_lowercase()),
            };
            let step = word_move(cursor.clone(), letter);
            cursor = step.next;
            if step.start < step.stop {
                return Some(&text[step.start as usize..step.stop as usize]);
            }
        }
        None
    })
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

fn styled(style: NameStyle, parts: &[String]) -> String {
    if style == Original {
        return parts[0].clone();
    }
    let form = crate::name_policy::word_form(style);
    let mut name = String::new();
    for (i, word) in parts.iter().flat_map(|part| words(part)).enumerate() {
        if i > 0 {
            name.push_str(&form.separator);
        } else if word.starts_with(char::is_numeric) {
            name.push_str(&form.digit);
        }
        let uppercase = if i == 0 { form.first } else { form.rest };
        if uppercase {
            name.push_str(&capital(word));
        } else {
            name.push_str(&word.to_lowercase());
        }
    }
    if name.is_empty() {
        name = form.empty;
    }
    if form.upper {
        name.to_uppercase()
    } else {
        name
    }
}

pub fn lower_camel(parts: &[String]) -> String {
    styled(LowerCamel, parts)
}

pub fn is_identifier(text: &str) -> bool {
    let mut chars = text.chars();
    chars.next().is_some_and(|c| c.is_alphabetic() || c == '_')
        && chars.all(|c| c.is_alphanumeric() || c == '_')
}

impl NameTarget {
    fn blocked(self, role: NameRole, name: &str, occupied: bool) -> bool {
        let (words, helpers) = match self {
            RustNames => (RUST_WORDS, RUST_HELPERS),
            CppNames => (CPP_WORDS, CPP_HELPERS),
            ScriptNames => (TS_WORDS, TS_HELPERS),
        };
        name_blocked(
            self,
            role,
            words.contains(&name),
            helpers.contains(&name),
            self == ScriptNames && TS_TYPE_HELPERS.contains(&name),
            occupied,
        )
    }

    fn escape(self, role: NameRole, mut name: String) -> String {
        if self.blocked(role, &name, false) {
            name.push('_');
        }
        name
    }

    fn spelling(self, role: NameRole, parts: &[String], own: bool) -> String {
        let single = matches!(parts, [one] if own && is_identifier(one));
        let capital = single
            && !parts[0].contains('_')
            && parts[0].chars().next().is_some_and(char::is_uppercase);
        let name = styled(name_style(self, role, single, capital), parts);
        self.escape(role, name)
    }

    pub fn generated_value(self, parts: &[String]) -> String {
        self.spelling(FunctionName, parts, false)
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
                        start: def.at.start,
                        end: def.at.end,
                        message: collision_note(
                            format!("a {what} of {}", def.name.axiom),
                            given.clone(),
                            name,
                        ),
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

#[derive(Default)]
pub struct Parts {
    pub variants: Vec<Vec<String>>,
    pub fields: Vec<Vec<String>>,
}

pub struct Locals {
    bindings: BTreeMap<String, String>,
    pub implicit: crate::name_policy::ImplicitNames,
}

impl Locals {
    pub fn new(
        function: &Function,
        target: NameTarget,
        taken: &Taken,
        space: Option<&str>,
        functions: &[String],
    ) -> Self {
        let hidden = |name: &str| taken.has(name) || space == Some(name);
        let mut used = Taken::default();
        let mut bindings = BTreeMap::new();
        let params = function.params.iter().map(|p| p.name.clone());
        let mut locals = Vec::new();
        let (calls, _) = function
            .body
            .as_ref()
            .map(|body| body.references(Some(&mut locals)))
            .unwrap_or_default();
        for raw in params.chain(locals) {
            if bindings.contains_key(&raw) {
                continue;
            }
            let name = target.spelling(FunctionName, std::slice::from_ref(&raw), true);
            let base = binding_base(target, name.clone(), hidden(&name), name.ends_with('_'));
            let candidate = used.available(&base, |word| {
                target.blocked(FunctionName, word, hidden(word))
            });
            bindings.insert(raw, candidate);
        }
        // A helper shares scope with calls in this function only.
        for id in calls {
            used.take(&functions[id]);
        }
        if let Some(namespace) = space {
            used.take(namespace);
        }
        let mut implicit = crate::name_policy::implicit_names(target, vec![]);
        let mut candidates = vec![];
        for base in [&implicit.effects, &implicit.matched, &implicit.open] {
            candidates.extend(
                used.words
                    .range(base.clone()..)
                    .take_while(|s| s.starts_with(base))
                    .cloned(),
            );
        }
        if !candidates.is_empty() {
            implicit = crate::name_policy::implicit_names(target, candidates);
        }
        Self { bindings, implicit }
    }

    pub fn name(&self, source: &str) -> String {
        self.bindings[source].clone()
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
        styled(UpperCamel, std::slice::from_ref(&member.text))
    }
}

/// The names of one place of a target file where no two may be the same.
#[derive(Default)]
pub struct Taken {
    words: BTreeSet<String>,
    suffixes: BTreeMap<String, usize>,
}

impl Taken {
    pub fn has(&self, name: &str) -> bool {
        self.words.contains(name)
    }
    pub fn take(&mut self, name: &str) -> bool {
        self.words.insert(name.to_string())
    }
    pub fn numbered(&mut self, wanted: &str) -> String {
        self.available(wanted, |_| false)
    }
    // Membership only grows. A skipped suffix cannot become available
    // again in this scope, even if two different bases share a candidate.
    fn available(&mut self, wanted: &str, reserved: impl Fn(&str) -> bool) -> String {
        if !reserved(wanted) && self.take(wanted) {
            return wanted.to_string();
        }
        let next = self.suffixes.entry(wanted.to_string()).or_insert(2);
        loop {
            let name = format!("{wanted}{next}");
            *next += 1;
            if !reserved(&name) && self.words.insert(name.clone()) {
                return name;
            }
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
        message: collision_note(name.axiom.clone(), given.clone(), wanted),
    });
    given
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
        assert_eq!(words("usbC").collect::<Vec<_>>(), ["usb", "C"]);
        assert_eq!(words("HTTPServer").collect::<Vec<_>>(), ["HTTP", "Server"]);
        assert_eq!(
            words("Build output").collect::<Vec<_>>(),
            ["Build", "output"]
        );
        assert_eq!(
            words("snake_case2go").collect::<Vec<_>>(),
            ["snake", "case2go"]
        );
        assert_eq!(
            styled(UpperCamel, &parts(&["save", "Output"])),
            "SaveOutput"
        );
        assert_eq!(styled(UpperCamel, &parts(&["usbC"])), "UsbC");
        assert_eq!(styled(UpperCamel, &parts(&["#86d9ea"])), "N86d9ea");
        assert_eq!(styled(UpperCamel, &parts(&["!?"])), "Unnamed");
        assert_eq!(
            lower_camel(&parts(&["HTTPServer", "Members"])),
            "httpServerMembers"
        );
        assert_eq!(styled(LowerSnake, &parts(&["maxRetries"])), "max_retries");
        assert_eq!(styled(UpperSnake, &parts(&["maxRetries"])), "MAX_RETRIES");
        assert_eq!(styled(UpperSnake, &parts(&["??"])), "UNNAMED");
        assert_eq!(styled(LowerSnake, &parts(&["42Items"])), "n42_items");
        assert_eq!(styled(UpperSnake, &parts(&["42Items"])), "N42_ITEMS");
        assert!(is_identifier("_a1") && !is_identifier("1a") && !is_identifier("a b"));
    }

    #[test]
    fn target_and_role_control_spelling_and_escaping() {
        let id = |word: &str| parts(&[word]);
        assert_eq!(ScriptNames.spelling(TypeName, &id("Map"), true), "Map");
        for word in TS_HELPERS {
            assert_eq!(ScriptNames.spelling(TypeName, &id(word), true), *word);
            assert_eq!(
                ScriptNames.spelling(FunctionName, &id(word), true),
                format!("{word}_")
            );
        }
        for word in TS_TYPE_HELPERS {
            assert_eq!(
                ScriptNames.spelling(TypeName, &id(word), true),
                format!("{word}_")
            );
            assert_eq!(ScriptNames.spelling(FunctionName, &id(word), true), *word);
        }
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
        assert_eq!(
            words("ΣήμαHTTPÜber_3D").collect::<Vec<_>>(),
            ["Σήμα", "HTTP", "Über", "3", "D"]
        );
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
