//! Axiom text domains, imported inline patterns and filename rules.
//!
//! The Axiom reader builds one graph for all three inputs. Filename
//! shorthands use ASCII. Tagged text shorthands use Unicode. The
//! compatibility syntax includes these forms:
//!
//! - a character, `.` for any one, `\` before a sign to mean the sign itself;
//! - `\d`, `\w`, `\s` and their opposites `\D`, `\W`, `\S`;
//! - a class `[a-z0-9_-]`, `[^…]` for everything else;
//! - `^` and `$` for the start and the end of the name;
//! - `( … )` and `(?: … )` to hold a part together, `|` between alternatives;
//! - `*`, `+`, `?`, `{n}`, `{n,}`, `{n,m}` after a part.
//!
//! Not read, and said so: a part named again (`\1`), looking ahead or behind
//! (`(?=`), a lazy or possessive repeat (`*?`, `*+`), flags (`(?i)`). A
//! pattern matches when it is found anywhere in the name, so one that means
//! the whole name starts with `^` and ends with `$`.

use crate::filename_reader::{compile_filename, matches_file, Open, Storage, Terminal};
use std::cell::{Cell, RefCell};

struct Effects;
impl Storage for Effects {}
impl Terminal for Effects {}

// Map only the four windows used by the filename dialect. During parsing
// scratch holds the nodes. During matching they are borrowed read-only,
// and scratch grows only with the pending alternatives for this name.
const NODES: usize = 1975010;
const STACK: usize = 1979220;
const STATE: usize = 1985140;
const SOURCE: usize = 1993500;
const NAME: usize = 1995600;

#[derive(Default)]
struct Memory<'a> {
    input: Vec<Cell<char>>,
    nodes: &'a [i64],
    state: [Cell<i64>; 10],
    scratch: RefCell<Vec<i64>>,
    problem: RefCell<Option<String>>,
}

impl Open for Memory<'_> {
    fn pattern_get<E: Terminal + Storage>(&self, address: i64, _: &mut E) -> i64 {
        let at = address as usize;
        match at {
            0 => 0,
            NODES..=1979209 if self.nodes.is_empty() => self.scratch.borrow()[at - NODES],
            NODES..=1979209 => self.nodes[at - NODES],
            STACK..=1985009 => self.scratch.borrow()[at - STACK],
            STATE..=1985149 => self.state[at - STATE].get(),
            SOURCE..=1995547 => self.input[at - SOURCE].get() as i64,
            NAME..=1996111 => self.input[at - NAME].get() as i64,
            _ => unreachable!("outside the filename reader"),
        }
    }

    fn pattern_put<E: Terminal + Storage>(&self, address: i64, value: i64, _: &mut E) -> i64 {
        let at = address as usize;
        let slot = match at {
            NODES..=1979209 if self.nodes.is_empty() => at - NODES,
            STACK..=1985009 => at - STACK,
            STATE..=1985149 => {
                self.state[at - STATE].set(value);
                return 0;
            }
            SOURCE..=1995547 if self.nodes.is_empty() => {
                // The dialect pass only rewrites ASCII escapes.
                let Some(c) = u32::try_from(value).ok().and_then(char::from_u32) else {
                    return 0;
                };
                self.input[at - SOURCE].set(c);
                return 0;
            }
            _ => unreachable!("outside the writable filename windows"),
        };
        let mut cells = self.scratch.borrow_mut();
        if slot == cells.len() {
            cells.push(value);
        } else {
            cells[slot] = value;
        }
        0
    }

    fn pattern_problem<E: Storage>(
        &self,
        message: String,
        first: i64,
        last: i64,
        _: &mut E,
    ) -> i64 {
        let mut text = message;
        for c in [first, last] {
            if let Some(c) = u32::try_from(c).ok().and_then(char::from_u32) {
                text = text.replacen("{}", &c.to_string(), 1);
            }
        }
        self.problem.replace(Some(text));
        0
    }

    fn text_property(&self, kind: i64, c: i64) -> i64 {
        use crate::syntax::{member, UNICODE};
        match kind {
            100 | 68 => member(&UNICODE.digits, c).into(),
            119 | 87 => member(&UNICODE.words, c).into(),
            _ => crate::filename_reader::text_space(c),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Pattern {
    pub source: String,
    nodes: Vec<i64>,
    root: i64,
    whole: bool,
    inline: bool,
}

impl Pattern {
    pub fn read(source: &str) -> Result<Self, String> {
        Self::compile(source, false)
    }

    pub(crate) fn compile(source: &str, whole: bool) -> Result<Self, String> {
        Self::parse(source, whole.into(), false)
    }

    pub(crate) fn text_set(tokens: &[crate::model::Token]) -> Option<Result<Self, String>> {
        let [name, open, ..] = tokens else {
            return None;
        };
        if name.kind != "id" || name.text != "Text" || open.text != "(" {
            return None;
        }
        let mut source = String::new();
        let mut end = open.start;
        for t in &tokens[1..] {
            if t.start > end {
                source.push(' ');
            }
            if source.len() + t.text.len() > 8192 {
                return Some(Err("text domain exceeds the input limit".into()));
            }
            source.push_str(&t.text);
            end = t.end;
        }
        Some(Self::parse(&source, 2, false))
    }

    pub(crate) fn inline(source: &str, find: bool) -> Result<Self, String> {
        Self::parse(source, (!find).into(), true)
    }

    fn parse(source: &str, mode: i64, inline: bool) -> Result<Self, String> {
        let memory = Memory {
            input: source.chars().take(2049).map(Cell::new).collect(),
            ..Memory::default()
        };
        if inline {
            memory.state[0].set(SOURCE as i64);
            memory.state[9].set(1);
            let len = memory.input.len() as i64;
            if len > 2048 || crate::filename_reader::text_dialect(len, &mut Effects, &memory) == 0 {
                return Err("Unsupported inline pattern or more than 2048 characters.".into());
            }
        }
        if compile_filename(memory.input.len() as i64, mode, &mut Effects, &memory) == 0 {
            return Err(memory
                .problem
                .into_inner()
                .unwrap_or_else(|| "unsupported file pattern".into()));
        }
        Ok(Self {
            source: source.into(),
            nodes: memory.scratch.into_inner(),
            root: memory.state[4].get(),
            whole: mode != 0,
            inline,
        })
    }

    /// A search limit leaves the answer open. Only a definite miss
    /// can justify a file-name finding.
    pub fn try_matches(&self, text: &str) -> Option<bool> {
        let memory = Memory {
            nodes: &self.nodes,
            input: text.chars().take(513).map(Cell::new).collect(),
            ..Memory::default()
        };
        memory.state[9].set(self.inline.into());
        memory.state[4].set(self.root);
        memory.state[5].set(self.whole.into());
        match matches_file(memory.input.len() as i64, &mut Effects, &memory) {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub fn matches(&self, text: &str) -> bool {
        self.try_matches(text) == Some(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(pattern: &str, text: &str) -> bool {
        Pattern::read(pattern).expect(pattern).matches(text)
    }

    #[test]
    fn a_limit_is_not_a_negative_result_and_a_later_query_is_independent() {
        let rule = Pattern::compile("a+", true).unwrap();
        assert_eq!(rule.try_matches(&"a".repeat(512)), Some(true));
        assert_eq!(rule.try_matches(&"a".repeat(513)), None);
        assert_eq!(rule.try_matches("a.ax"), Some(false));
        let repeated = Pattern::read("^(a+)+$").unwrap();
        assert_eq!(repeated.try_matches(&("a".repeat(40) + "b")), None);
        assert_eq!(repeated.try_matches("aaa"), Some(true));
        assert_eq!(repeated.try_matches("ba"), Some(false));
        assert_eq!(Pattern::read("a").unwrap().try_matches("ba"), Some(true));
        assert_eq!(
            Pattern::read(".").unwrap().try_matches(&"猫".repeat(512)),
            Some(true)
        );
    }

    #[test]
    fn whole_matching_does_not_spend_an_extra_group_or_node() {
        let group = "(".repeat(32) + "a" + &")".repeat(32);
        assert!(Pattern::compile(&group, true).unwrap().matches("a"));
        assert!(Pattern::read(&format!("({group})")).is_err());
        assert!(Pattern::read(&"a".repeat(699)).is_ok());
        assert!(Pattern::read(&"a".repeat(700)).is_err());
        let long = "a{0}".repeat(512);
        assert!(Pattern::compile(&long, true).unwrap().matches(""));
        assert!(Pattern::read(&(long + "a")).is_err());
    }

    #[test]
    fn huge_inputs_stop_before_recursing_or_collecting_the_entire_text() {
        assert!(Pattern::read(&"(".repeat(100_000)).is_err());
        assert_eq!(
            Pattern::read("a*")
                .unwrap()
                .try_matches(&"a".repeat(100_000)),
            None
        );
    }

    #[test]
    fn a_pattern_is_found_anywhere_unless_it_says_where() {
        assert!(found("shop", "my-shop.axiom"));
        assert!(!found("^shop", "my-shop.axiom"));
        assert!(found("^my.*axiom$", "my-shop.axiom"));
        assert!(!found("^shop$", "shops"));
        assert!(found("", "anything"));
    }

    #[test]
    fn classes_counts_and_alternatives() {
        let names = r"^[a-z][a-z0-9-]*(\.(spec|plan|arch|config))?\.(axiom|ax)$";
        for name in [
            "shop.axiom",
            "order-desk2.spec.axiom",
            "a.ax",
            "work.plan.ax",
        ] {
            assert!(found(names, name), "{name}");
        }
        for name in [
            "Shop.axiom",
            "shop.Axiom",
            "shop.md",
            "shop..axiom",
            "2shop.axiom",
            "shop.axiom.bak",
        ] {
            assert!(!found(names, name), "{name}");
        }
        assert!(found(r"^\d{4}-\d{2}$", "2026-12"));
        assert!(!found(r"^\d{4}-\d{2}$", "2026-123"));
        assert!(found(r"^a{2,}$", "aaaa"));
        assert!(!found(r"^a{2,3}$", "aaaa"));
        assert!(found(r"^[^.]+$", "noDots"));
        assert!(!found(r"^[^.]+$", "a.b"));
        assert!(found(r"^[\w.-]+$", "a_b-c.d"));
        assert!(found(r"^a{b$", "a{b"));
        assert!(found(r"^(?:ab)+$", "ababab"));
        assert!(found(r"^grün\.ax$", "grün.ax"));
    }

    #[test]
    fn what_is_not_read_is_said() {
        for (pattern, part) in [
            ("(a", "not closed"),
            ("a)", "closes nothing"),
            ("[a", "not closed"),
            ("*a", "repeats nothing"),
            ("a*?", "lazy"),
            ("(?=a)", "(?:"),
            (r"(a)\1", "named again"),
            (r"\b", "not read"),
            ("a{3,2}", "backwards"),
            ("[z-a]", "backwards"),
            ("a**", "repeat of a repeat"),
        ] {
            let error = Pattern::read(pattern).expect_err(pattern);
            assert!(error.contains(part), "{pattern}: {error}");
        }
    }

    #[test]
    fn a_pattern_that_would_take_for_ever_gives_up() {
        let text = "a".repeat(40) + "b";
        assert!(!found("^(a+)+$", &text));
    }
}
