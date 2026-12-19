//! The operators of the language, as lib/operators.axiom (`axiom:operators`)
//! says them: the signs a word can stand for, what each sign means on each
//! kind of value, and the notations the core ships (docs/sketch/59-sets-and-maps.axiom,
//! docs/sketch/60-notation.axiom, docs/sketch/61-operators.axiom). The file
//! is read once, in signs.
use crate::{
    model::{Source, Token},
    parser::parse_source,
    syntax::utf16_slice,
};
use std::collections::BTreeMap;
use std::sync::OnceLock;

const TEXT: &str = include_str!("../../../lib/operators.axiom");
const URI: &str = "axiom:///operators.axiom";

#[derive(Debug, Default)]
pub struct Operators {
    /// The signs a word can stand for, in the order of `Sign`.
    pub signs: Vec<String>,
    /// By kind of value (`set`, `number`, `list`, `value`, `member`): a sign and what it means.
    pub on: BTreeMap<String, BTreeMap<String, String>>,
    /// By name of notation: a sign and its word.
    pub notations: BTreeMap<String, BTreeMap<String, String>>,
}

impl Operators {
    /// What `sign` means on a value of `kind`; `None` when it does not work on it.
    pub fn means(&self, kind: &str, sign: &str) -> Option<&str> {
        self.on.get(kind)?.get(sign).map(String::as_str)
    }
    /// The names of the notations, `signs` first, which has no words.
    pub fn notation_names(&self) -> Vec<&str> {
        std::iter::once("signs")
            .chain(self.notations.keys().map(String::as_str))
            .collect()
    }
}

/// The operators of the language, read from `axiom:operators` the first time.
pub fn operators() -> &'static Operators {
    static READ: OnceLock<Operators> = OnceLock::new();
    READ.get_or_init(|| read(TEXT))
}

/// A name written in quotes, as it is meant: `"\\"` names the sign `\`.
pub fn name(written: &str) -> String {
    written.replace("\\\\", "\\").replace("\\\"", "\"")
}

/// The text between the quotes of a token, as it is meant: `\\` is `\`.
fn unquoted(text: &str, token: &Token) -> Option<String> {
    if token.kind != "string" {
        return None;
    }
    let raw = utf16_slice(text, token.content_start?, token.content_end?);
    let mut out = String::new();
    let mut chars = raw.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\\' && matches!(chars.peek(), Some('\\' | '"')) {
            out.push(chars.next().expect("a sign"));
        } else {
            out.push(c);
        }
    }
    Some(out)
}

fn read(text: &str) -> Operators {
    let model = parse_source(Source {
        uri: URI.into(),
        text: text.into(),
        group: None,
    });
    let mut out = Operators::default();
    for d in &model.declarations {
        let value = d.value.as_deref().unwrap_or_default();
        match d.path.iter().map(String::as_str).collect::<Vec<_>>()[..] {
            ["Sign"] => {
                out.signs = value.iter().filter_map(|t| unquoted(text, t)).collect();
            }
            ["Operators", kind, sign] => {
                if let [meaning] = value {
                    out.on
                        .entry(kind.into())
                        .or_default()
                        .insert(name(sign), meaning.text.clone());
                }
            }
            ["Notations", notation, sign] => {
                if let Some(word) = value.first().and_then(|t| unquoted(text, t)) {
                    out.notations
                        .entry(notation.into())
                        .or_default()
                        .insert(name(sign), word);
                }
            }
            _ => {}
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_operators_are_read_from_the_library() {
        let o = operators();
        assert_eq!(o.signs.len(), 18);
        assert!(o.signs.contains(&"\\".to_string()));
        assert_eq!(o.means("set", "|"), Some("union"));
        assert_eq!(o.means("set", "\\"), Some("difference"));
        assert_eq!(o.means("number", "+"), Some("plus"));
        assert_eq!(o.means("list", "+"), Some("join"));
        assert_eq!(o.means("list", "-"), None);
        assert_eq!(o.means("text", "+"), None);
        assert_eq!(o.means("member", "*"), Some("times"));
        assert_eq!(o.notation_names(), ["signs", "en"]);
        let en = &o.notations["en"];
        assert_eq!(en.len(), o.signs.len());
        assert_eq!(en.get("\\").map(String::as_str), Some("without"));
        assert_eq!(en.get("->").map(String::as_str), Some("to"));
        // Every word of a notation stands for a sign of `Sign`.
        assert!(en.keys().all(|sign| o.signs.contains(sign)));
    }
}
