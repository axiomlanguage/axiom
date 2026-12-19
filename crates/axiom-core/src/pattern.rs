//! A pattern for a name, in the common spelling of regular expressions.
//!
//! The settings of a folder say which names its files may have
//! (crates/axiom-core/src/settings.rs). This is the part of regular
//! expressions that such a pattern needs, read and matched here so the core
//! stays without a dependency and runs the same in the browser:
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
    input: Vec<char>,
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
            SOURCE..=1995547 => self.input[at - SOURCE] as i64,
            NAME..=1996111 => self.input[at - NAME] as i64,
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

    // This host supports filenames only. No extended text classes.
    fn text_property(&self, _: i64, _: i64) -> i64 {
        0
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Pattern {
    pub source: String,
    nodes: Vec<i64>,
    root: i64,
    whole: bool,
}

impl Pattern {
    pub fn read(source: &str) -> Result<Self, String> {
        Self::compile(source, false)
    }

    pub(crate) fn compile(source: &str, whole: bool) -> Result<Self, String> {
        let memory = Memory {
            input: source.chars().take(2049).collect(),
            ..Memory::default()
        };
        if compile_filename(
            memory.input.len() as i64,
            whole.into(),
            &mut Effects,
            &memory,
        ) == 0
        {
            return Err(memory
                .problem
                .into_inner()
                .unwrap_or_else(|| "unsupported file pattern".into()));
        }
        Ok(Self {
            source: source.into(),
            nodes: memory.scratch.into_inner(),
            root: memory.state[4].get(),
            whole,
        })
    }

    /// A search limit leaves the answer open. Only a definite miss
    /// can justify a file-name finding.
    pub fn try_matches(&self, text: &str) -> Option<bool> {
        let memory = Memory {
            nodes: &self.nodes,
            input: text.chars().take(513).collect(),
            ..Memory::default()
        };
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
