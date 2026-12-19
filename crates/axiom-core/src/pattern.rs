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

#[derive(Clone, Debug, PartialEq)]
enum Node {
    Char(char),
    Any,
    Class {
        not: bool,
        ranges: Vec<(char, char)>,
    },
    Start,
    End,
    Seq(Vec<Node>),
    Alt(Vec<Node>),
    Repeat {
        node: Box<Node>,
        min: u32,
        max: Option<u32>,
    },
}

/// A pattern that was read. `source` is what was written.
#[derive(Clone, Debug, PartialEq)]
pub struct Pattern {
    pub source: String,
    node: Node,
}

/// How many steps a match may take before it is given up: a pattern that
/// repeats a repeat can take longer than anyone waits for.
const STEPS: u32 = 200_000;
/// The most a `{n,m}` may ask for.
const MOST: u32 = 1000;

struct Reader {
    chars: Vec<char>,
    at: usize,
}

/// The ranges a letter after `\` stands for, and whether it means everything else.
fn escaped(c: char) -> Option<(bool, Vec<(char, char)>)> {
    let digits = vec![('0', '9')];
    let words = vec![('a', 'z'), ('A', 'Z'), ('0', '9'), ('_', '_')];
    let spaces = vec![(' ', ' '), ('\t', '\t'), ('\n', '\n'), ('\r', '\r')];
    match c {
        'd' => Some((false, digits)),
        'D' => Some((true, digits)),
        'w' => Some((false, words)),
        'W' => Some((true, words)),
        's' => Some((false, spaces)),
        'S' => Some((true, spaces)),
        _ => None,
    }
}

impl Reader {
    fn peek(&self) -> Option<char> {
        self.chars.get(self.at).copied()
    }

    fn alternatives(&mut self) -> Result<Node, String> {
        let mut options = vec![self.sequence()?];
        while self.peek() == Some('|') {
            self.at += 1;
            options.push(self.sequence()?);
        }
        Ok(if options.len() == 1 {
            options.remove(0)
        } else {
            Node::Alt(options)
        })
    }

    fn sequence(&mut self) -> Result<Node, String> {
        let mut parts = vec![];
        while let Some(c) = self.peek() {
            if c == '|' || c == ')' {
                break;
            }
            let part = self.part()?;
            parts.push(self.repeated(part)?);
        }
        Ok(Node::Seq(parts))
    }

    fn part(&mut self) -> Result<Node, String> {
        let c = self.peek().expect("a sign");
        self.at += 1;
        Ok(match c {
            '.' => Node::Any,
            '^' => Node::Start,
            '$' => Node::End,
            '(' => {
                if self.peek() == Some('?') {
                    if self.chars.get(self.at + 1) != Some(&':') {
                        return Err("`(?` is read only as `(?:`".into());
                    }
                    self.at += 2;
                }
                let inner = self.alternatives()?;
                if self.peek() != Some(')') {
                    return Err("a `(` is not closed".into());
                }
                self.at += 1;
                inner
            }
            '[' => self.class()?,
            '\\' => {
                let Some(c) = self.peek() else {
                    return Err("a `\\` stands at the end".into());
                };
                self.at += 1;
                if c.is_ascii_digit() {
                    return Err(format!("`\\{c}` (a part named again) is not read"));
                }
                match escaped(c) {
                    Some((not, ranges)) => Node::Class { not, ranges },
                    None if c.is_ascii_alphabetic() => {
                        return Err(format!("`\\{c}` is not read"));
                    }
                    None => Node::Char(c),
                }
            }
            '*' | '+' | '?' => return Err(format!("a `{c}` repeats nothing")),
            c => Node::Char(c),
        })
    }

    fn class(&mut self) -> Result<Node, String> {
        let not = self.peek() == Some('^');
        if not {
            self.at += 1;
        }
        let mut ranges = vec![];
        let mut first = true;
        loop {
            let Some(c) = self.peek() else {
                return Err("a `[` is not closed".into());
            };
            self.at += 1;
            if c == ']' && !first {
                break;
            }
            first = false;
            let from = if c == '\\' {
                let Some(c) = self.peek() else {
                    return Err("a `[` is not closed".into());
                };
                self.at += 1;
                if let Some((opposite, more)) = escaped(c) {
                    if opposite {
                        return Err(format!("`\\{c}` is not read inside `[ ]`"));
                    }
                    ranges.extend(more);
                    continue;
                }
                c
            } else {
                c
            };
            // `a-z`, but a `-` right before the `]` is the sign itself.
            if self.peek() == Some('-') && self.chars.get(self.at + 1).is_some_and(|c| *c != ']') {
                self.at += 1;
                let mut to = self.peek().expect("a sign");
                self.at += 1;
                if to == '\\' {
                    to = self.peek().ok_or("a `[` is not closed")?;
                    self.at += 1;
                }
                if to < from {
                    return Err(format!("`{from}-{to}` runs backwards"));
                }
                ranges.push((from, to));
            } else {
                ranges.push((from, from));
            }
        }
        Ok(Node::Class { not, ranges })
    }

    fn number(&mut self) -> Option<u32> {
        let from = self.at;
        while self.peek().is_some_and(|c| c.is_ascii_digit()) {
            self.at += 1;
        }
        self.chars[from..self.at]
            .iter()
            .collect::<String>()
            .parse()
            .ok()
    }

    fn repeated(&mut self, node: Node) -> Result<Node, String> {
        let (min, max) = match self.peek() {
            Some('*') => (0, None),
            Some('+') => (1, None),
            Some('?') => (0, Some(1)),
            Some('{') => {
                let back = self.at;
                self.at += 1;
                let Some(min) = self.number() else {
                    // Not a count: the brace is a sign like any other.
                    self.at = back;
                    return Ok(node);
                };
                let max = if self.peek() == Some(',') {
                    self.at += 1;
                    self.number()
                } else {
                    Some(min)
                };
                if self.peek() != Some('}') {
                    return Err("a `{` is not closed".into());
                }
                if min > MOST || max.is_some_and(|m| m > MOST || m < min) {
                    return Err(format!(
                        "a count is at most {MOST} and does not run backwards"
                    ));
                }
                (min, max)
            }
            _ => return Ok(node),
        };
        self.at += 1;
        if matches!(node, Node::Start | Node::End) {
            return Err("`^` and `$` are not repeated".into());
        }
        if matches!(self.peek(), Some('?' | '+')) {
            return Err("a lazy or possessive repeat (`*?`, `*+`) is not read".into());
        }
        if matches!(self.peek(), Some('*' | '{')) {
            return Err("a repeat of a repeat needs `( )` around the first".into());
        }
        Ok(Node::Repeat {
            node: Box::new(node),
            min,
            max,
        })
    }
}

struct Run<'a> {
    text: &'a [char],
    steps: u32,
}

impl Run<'_> {
    /// Whether `node` matches at `at` and `then` holds for where it ends.
    fn node(
        &mut self,
        node: &Node,
        at: usize,
        then: &mut dyn FnMut(&mut Self, usize) -> bool,
    ) -> bool {
        self.steps += 1;
        if self.steps > STEPS {
            return false;
        }
        match node {
            Node::Char(c) => self.text.get(at) == Some(c) && then(self, at + 1),
            Node::Any => at < self.text.len() && then(self, at + 1),
            Node::Class { not, ranges } => {
                self.text
                    .get(at)
                    .is_some_and(|c| ranges.iter().any(|(from, to)| from <= c && c <= to) != *not)
                    && then(self, at + 1)
            }
            Node::Start => at == 0 && then(self, at),
            Node::End => at == self.text.len() && then(self, at),
            Node::Seq(parts) => self.seq(parts, at, then),
            Node::Alt(options) => options.iter().any(|option| self.node(option, at, then)),
            Node::Repeat { node, min, max } => self.repeat(node, *min, *max, 0, at, then),
        }
    }

    fn seq(
        &mut self,
        parts: &[Node],
        at: usize,
        then: &mut dyn FnMut(&mut Self, usize) -> bool,
    ) -> bool {
        match parts.split_first() {
            None => then(self, at),
            Some((first, rest)) => self.node(first, at, &mut |run, next| run.seq(rest, next, then)),
        }
    }

    /// As many as there are first, then fewer.
    fn repeat(
        &mut self,
        node: &Node,
        min: u32,
        max: Option<u32>,
        done: u32,
        at: usize,
        then: &mut dyn FnMut(&mut Self, usize) -> bool,
    ) -> bool {
        if max.is_none_or(|max| done < max)
            && self.node(node, at, &mut |run, next| {
                // A round that takes nothing would go on for ever.
                next != at && run.repeat(node, min, max, done + 1, next, then)
            })
        {
            return true;
        }
        done >= min && then(self, at)
    }
}

impl Pattern {
    pub fn read(source: &str) -> Result<Self, String> {
        let mut reader = Reader {
            chars: source.chars().collect(),
            at: 0,
        };
        let node = reader.alternatives()?;
        if reader.at < reader.chars.len() {
            return Err("a `)` closes nothing".into());
        }
        Ok(Self {
            source: source.into(),
            node,
        })
    }

    /// Whether the pattern is found in the text.
    pub fn matches(&self, text: &str) -> bool {
        let chars: Vec<char> = text.chars().collect();
        let mut run = Run {
            text: &chars,
            steps: 0,
        };
        (0..=chars.len()).any(|from| run.node(&self.node, from, &mut |_, _| true))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(pattern: &str, text: &str) -> bool {
        Pattern::read(pattern).expect(pattern).matches(text)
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
