//! Names: an Axiom name in the convention of a target language, and what
//! happens when two of them come out the same.
//!
//! Shared by the emitters, so a further language only says its convention
//! and its reserved words.
use super::model::Name;
use super::Note;
use crate::model::Span;
use std::collections::BTreeSet;

/// The words of a name: split at everything that is no letter or digit, and
/// where small letters turn into a capital (`usbC` is `usb`, `C`;
/// `HTTPServer` is `HTTP`, `Server`).
pub fn words(text: &str) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    let mut word = String::new();
    let chars: Vec<char> = text.chars().collect();
    for (i, &c) in chars.iter().enumerate() {
        if !c.is_alphanumeric() {
            if !word.is_empty() {
                out.push(std::mem::take(&mut word));
            }
            continue;
        }
        let previous = i.checked_sub(1).map(|p| chars[p]);
        let next = chars.get(i + 1);
        let starts = c.is_uppercase()
            && previous.is_some_and(|p| {
                p.is_lowercase()
                    || p.is_numeric()
                    || p.is_uppercase() && next.is_some_and(|n| n.is_lowercase())
            });
        if starts && !word.is_empty() {
            out.push(std::mem::take(&mut word));
        }
        word.push(c);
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
