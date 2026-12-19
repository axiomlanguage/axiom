//! The words of a text written in another language: `html"…"`, `svg"…"`,
//! `css"…"`, `regex"…"`, `json"…"`, `latex"…"`, and the texts a destination
//! writes (`Destination Html { … }`).
//!
//! These are read by the letters, not by a reader of the language: a word is
//! a tag because it stands after `<`, a property because a `:` follows it. That
//! is enough to colour a text and says nothing about whether it is right. A
//! language not named here is left to the editor (marks.rs, `languages`).
//!
//! `$name` stands for what a destination fills in, in every language here.

/// The marks of `text` in `language`, as UTF-16 offsets into `text`, in the
/// order of the text and without overlaps; None for a language not known here.
pub fn words(language: &str, text: &str) -> Option<Vec<(usize, usize, &'static str)>> {
    let mut out = Out::default();
    match language.to_ascii_lowercase().as_str() {
        "html" | "svg" | "xml" | "xhtml" | "markup" => markup(text, 0, &mut out),
        "css" => css(text, 0, &mut out),
        "regex" => regex(text, &mut out),
        "json" => json(text, &mut out),
        "latex" | "tex" | "math" | "katex" => latex(text, &mut out),
        _ => return None,
    }
    let units = utf16(text);
    Some(
        out.0
            .into_iter()
            .filter(|(s, e, _)| e > s)
            .map(|(s, e, k)| (units[s], units[e], k))
            .collect(),
    )
}

/// The places a destination fills in (`$name`) in a text of a language not
/// known here, the rest of it a text: as UTF-16 offsets into `text`.
pub fn filled(text: &str) -> Vec<(usize, usize, &'static str)> {
    let units = utf16(text);
    let b = text.as_bytes();
    let (mut out, mut from, mut i) = (vec![], 0, 0);
    while i < b.len() {
        let end = placeholder(b, i);
        if end > i {
            out.push((units[from], units[i], "string"));
            out.push((units[i], units[end], "variable"));
            from = end;
            i = end;
        } else {
            i += 1;
        }
    }
    out.push((units[from], units[b.len()], "string"));
    out.retain(|(s, e, _)| e > s);
    out
}

/// The UTF-16 offset of every byte offset of `text` that starts a character, and of its end.
fn utf16(text: &str) -> Vec<usize> {
    let mut units = vec![0; text.len() + 1];
    let mut at = 0;
    for (i, c) in text.char_indices() {
        units[i] = at;
        at += c.len_utf16();
    }
    units[text.len()] = at;
    units
}

/// Byte ranges and kinds; a mark that would start inside the last one is dropped.
#[derive(Default)]
struct Out(Vec<(usize, usize, &'static str)>);

impl Out {
    fn put(&mut self, start: usize, end: usize, kind: &'static str) {
        if end > start && self.0.last().is_none_or(|last| start >= last.1) {
            self.0.push((start, end, kind));
        }
    }
}

fn word(c: u8) -> bool {
    c.is_ascii_alphanumeric() || c == b'_' || c == b'-'
}

/// Where `$name` that starts at `i` ends, or `i`.
fn placeholder(b: &[u8], i: usize) -> usize {
    if b[i] != b'$'
        || !b
            .get(i + 1)
            .is_some_and(|c| c.is_ascii_alphabetic() || *c == b'_')
    {
        return i;
    }
    let mut end = i + 1;
    while end < b.len() && (b[end].is_ascii_alphanumeric() || b[end] == b'_') {
        end += 1;
    }
    end
}

fn find(b: &[u8], from: usize, what: &[u8]) -> Option<usize> {
    (from..b.len().saturating_sub(what.len() - 1)).find(|&i| b[i..].starts_with(what))
}

/// A quoted text from `i` (at its quote) to after its closing quote, its `$name`s marked.
fn quoted(b: &[u8], i: usize, out: &mut Out) -> usize {
    let quote = b[i];
    let mut end = i + 1;
    while end < b.len() && b[end] != quote && b[end] != b'\n' {
        end += if b[end] == b'\\' { 2 } else { 1 };
    }
    let end = (end + 1).min(b.len());
    let mut from = i;
    let mut at = i + 1;
    while at < end {
        let to = placeholder(b, at);
        if to > at {
            out.put(from, at, "string");
            out.put(at, to, "variable");
            from = to;
            at = to;
        } else {
            at += 1;
        }
    }
    out.put(from, end, "string");
    end
}

/// HTML, SVG and XML: tags, their attributes and values, comments, entities.
/// The inside of `<style>` is read as CSS.
fn markup(text: &str, base: usize, out: &mut Out) {
    let b = text.as_bytes();
    let mut i = 0;
    while i < b.len() {
        if b[i..].starts_with(b"<!--") {
            let end = find(b, i + 4, b"-->").map_or(b.len(), |p| p + 3);
            out.put(base + i, base + end, "comment");
            i = end;
        } else if b[i] == b'<' && b.get(i + 1) == Some(&b'!') {
            // <!doctype html>, <![CDATA[ … ]]>
            let end = find(b, i, b">").map_or(b.len(), |p| p + 1);
            out.put(base + i, base + end, "keyword");
            i = end;
        } else if b[i] == b'<'
            && b.get(i + 1)
                .is_some_and(|c| c.is_ascii_alphabetic() || *c == b'/' || *c == b'?')
        {
            let mut at = i + 1;
            if matches!(b[at], b'/' | b'?') {
                at += 1;
            }
            out.put(base + i, base + at, "operator");
            let name = at;
            while at < b.len() && (word(b[at]) || matches!(b[at], b':' | b'.')) {
                at += 1;
            }
            out.put(base + name, base + at, "keyword");
            let closing = b[i + 1] == b'/';
            let tag = text[name..at].to_ascii_lowercase();
            // Attributes up to the end of the tag.
            while at < b.len() && b[at] != b'>' {
                let c = b[at];
                if c == b'"' || c == b'\'' {
                    at = quoted_into(b, at, &mut Shifted(base, out));
                } else if c == b'=' || c == b'/' || c == b'?' {
                    out.put(base + at, base + at + 1, "operator");
                    at += 1;
                } else if placeholder(b, at) > at {
                    let end = placeholder(b, at);
                    out.put(base + at, base + end, "variable");
                    at = end;
                } else if c.is_ascii_whitespace() {
                    at += 1;
                } else {
                    let start = at;
                    while at < b.len()
                        && !b[at].is_ascii_whitespace()
                        && !matches!(b[at], b'=' | b'>' | b'/' | b'"' | b'\'')
                    {
                        at += 1;
                    }
                    // A name, or a value without quotes after `=`.
                    let value = start > 0
                        && b[..start].iter().rev().find(|c| !c.is_ascii_whitespace())
                            == Some(&b'=');
                    out.put(
                        base + start,
                        base + at,
                        if value { "string" } else { "function" },
                    );
                    if at == start {
                        at += 1;
                    }
                }
            }
            if at < b.len() {
                out.put(base + at, base + at + 1, "operator");
                at += 1;
            }
            i = at;
            if tag == "style" && !closing {
                let end =
                    find(&text.as_bytes().to_ascii_lowercase(), i, b"</style").unwrap_or(b.len());
                css(&text[i..end], base + i, out);
                i = end;
            }
        } else if b[i] == b'&' {
            let end = (i + 1..b.len().min(i + 12))
                .find(|&p| b[p] == b';')
                .filter(|&p| {
                    b[i + 1..p]
                        .iter()
                        .all(|c| c.is_ascii_alphanumeric() || *c == b'#')
                });
            match end {
                Some(end) if end > i + 1 => {
                    out.put(base + i, base + end + 1, "constant");
                    i = end + 1;
                }
                _ => i += 1,
            }
        } else if placeholder(b, i) > i {
            let end = placeholder(b, i);
            out.put(base + i, base + end, "variable");
            i = end;
        } else {
            i += 1;
        }
    }
}

/// Puts marks shifted by a base offset (the inside of a text in a larger one).
struct Shifted<'a>(usize, &'a mut Out);

trait Put {
    fn put(&mut self, start: usize, end: usize, kind: &'static str);
}
impl Put for Out {
    fn put(&mut self, start: usize, end: usize, kind: &'static str) {
        Out::put(self, start, end, kind)
    }
}
impl Put for Shifted<'_> {
    fn put(&mut self, start: usize, end: usize, kind: &'static str) {
        self.1.put(self.0 + start, self.0 + end, kind)
    }
}

/// `quoted` for anything that puts marks.
fn quoted_into(b: &[u8], i: usize, out: &mut impl Put) -> usize {
    let mut own = Out::default();
    let end = quoted(b, i, &mut own);
    for (s, e, k) in own.0 {
        out.put(s, e, k);
    }
    end
}

/// CSS: selectors, at-rules, properties and their values, comments.
fn css(text: &str, base: usize, out: &mut Out) {
    let b = text.as_bytes();
    let mut out = Shifted(base, out);
    // Inside a declaration, after its `:`.
    let mut value = false;
    // At the start of a statement: is it a rule (a `{` comes first) or a declaration?
    let mut start = true;
    let mut selector = true;
    // After an at-rule, up to its `{` or `;`: `@media (width < 40em)`.
    let mut prelude = false;
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if start && !c.is_ascii_whitespace() && !b[i..].starts_with(b"/*") {
            let next = (i..b.len()).find(|&p| matches!(b[p], b'{' | b';' | b'}'));
            selector = next.is_none_or(|p| b[p] == b'{');
            start = false;
        }
        if b[i..].starts_with(b"/*") {
            let end = find(b, i + 2, b"*/").map_or(b.len(), |p| p + 2);
            out.put(i, end, "comment");
            i = end;
        } else if c == b'"' || c == b'\'' {
            i = quoted_into(b, i, &mut out);
        } else if c == b'{' || c == b'}' || c == b';' {
            value = false;
            prelude = false;
            start = true;
            i += 1;
        } else if placeholder(b, i) > i {
            let end = placeholder(b, i);
            out.put(i, end, "variable");
            i = end;
        } else if c == b'@' {
            let mut end = i + 1;
            while end < b.len() && word(b[end]) {
                end += 1;
            }
            out.put(i, end, "keyword");
            prelude = true;
            i = end;
        } else if prelude {
            if c.is_ascii_digit() {
                let mut end = i + 1;
                while end < b.len()
                    && (b[end].is_ascii_alphanumeric() || matches!(b[end], b'.' | b'%'))
                {
                    end += 1;
                }
                out.put(i, end, "number");
                i = end;
            } else if word(c) {
                let mut end = i;
                while end < b.len() && word(b[end]) {
                    end += 1;
                }
                let kind = if matches!(&text[i..end], "and" | "or" | "not" | "only") {
                    "keyword"
                } else {
                    "set"
                };
                out.put(i, end, kind);
                i = end;
            } else {
                if matches!(c, b'<' | b'>' | b'=' | b',' | b':') {
                    out.put(i, i + 1, "operator");
                }
                i += 1;
            }
        } else if selector {
            // A selector: names, classes, ids and states read as one colour, the signs between them as another.
            if word(c) || matches!(c, b'.' | b'#' | b':' | b'*' | b'&') || c >= 0x80 {
                let pseudo = c == b':';
                let mut end = i + 1;
                while end < b.len()
                    && (word(b[end]) || b[end] == b':' || b[end] >= 0x80)
                    && !(b[end] == b':' && !pseudo && end > i)
                {
                    end += 1;
                }
                out.put(i, end, if pseudo { "keyword" } else { "function" });
                i = end;
            } else if matches!(c, b'>' | b'+' | b'~' | b',') {
                out.put(i, i + 1, "operator");
                i += 1;
            } else {
                i += 1;
            }
        } else if !value {
            if word(c) {
                let mut end = i;
                while end < b.len() && word(b[end]) {
                    end += 1;
                }
                out.put(
                    i,
                    end,
                    if b[i..end].starts_with(b"--") {
                        "variable"
                    } else {
                        "set"
                    },
                );
                i = end;
            } else {
                if c == b':' {
                    out.put(i, i + 1, "operator");
                    value = true;
                }
                i += 1;
            }
        } else if c == b'#' && b.get(i + 1).is_some_and(|c| c.is_ascii_hexdigit()) {
            let mut end = i + 1;
            while end < b.len() && b[end].is_ascii_alphanumeric() {
                end += 1;
            }
            out.put(i, end, "constant");
            i = end;
        } else if c.is_ascii_digit()
            || (matches!(c, b'.' | b'-' | b'+')
                && b.get(i + 1).is_some_and(|d| d.is_ascii_digit())
                && (i == 0 || !word(b[i - 1])))
        {
            let mut end = i + 1;
            while end < b.len() && (b[end].is_ascii_digit() || b[end] == b'.') {
                end += 1;
            }
            while end < b.len() && (b[end].is_ascii_alphabetic() || b[end] == b'%') {
                end += 1;
            }
            out.put(i, end, "number");
            i = end;
        } else if c == b'!' {
            let mut end = i + 1;
            while end < b.len() && b[end].is_ascii_alphabetic() {
                end += 1;
            }
            out.put(i, end, "keyword");
            i = end;
        } else if word(c) {
            let mut end = i;
            while end < b.len() && word(b[end]) {
                end += 1;
            }
            let kind = if b.get(end) == Some(&b'(') {
                "function"
            } else if b[i..end].starts_with(b"--") {
                "variable"
            } else {
                "constant"
            };
            out.put(i, end, kind);
            i = end;
        } else {
            if matches!(c, b',' | b'/' | b'*' | b'+' | b'>') {
                out.put(i, i + 1, "operator");
            }
            i += 1;
        }
    }
}

/// A regular expression: escapes, classes, groups, quantifiers and anchors.
fn regex(text: &str, out: &mut Out) {
    let b = text.as_bytes();
    let mut i = 0;
    let escape = |i: usize| -> usize {
        // \d, \p{L}, \u{1F600}, \x41
        let mut end = (i + 2).min(b.len());
        if matches!(b.get(i + 1), Some(b'p' | b'P' | b'u' | b'x')) && b.get(end) == Some(&b'{') {
            end = find(b, end, b"}").map_or(b.len(), |p| p + 1);
        }
        while end < b.len() && !text.is_char_boundary(end) {
            end += 1;
        }
        end
    };
    while i < b.len() {
        let c = b[i];
        if c == b'\\' {
            let end = escape(i);
            out.put(i, end, "constant");
            i = end;
        } else if c == b'[' {
            let mut end = i + 1;
            while end < b.len() && b[end] != b']' {
                end = if b[end] == b'\\' {
                    escape(end)
                } else {
                    end + 1
                };
            }
            let end = (end + 1).min(b.len());
            out.put(i, end, "string");
            i = end;
        } else if c == b'(' {
            let mut end = i + 1;
            if b.get(end) == Some(&b'?') {
                end += 1;
                if b.get(end) == Some(&b'<') && !matches!(b.get(end + 1), Some(b'=' | b'!')) {
                    out.put(i, end + 1, "operator");
                    let name = end + 1;
                    let close = find(b, name, b">").unwrap_or(b.len());
                    out.put(name, close, "variable");
                    out.put(close, (close + 1).min(b.len()), "operator");
                    i = (close + 1).min(b.len());
                    continue;
                }
                while end < b.len() && matches!(b[end], b':' | b'=' | b'!' | b'<' | b'>') {
                    end += 1;
                }
            }
            out.put(i, end, "operator");
            i = end;
        } else if c == b'{' {
            let end = (i + 1..b.len()).find(|&p| !(b[p].is_ascii_digit() || b[p] == b','));
            match end {
                Some(end) if b[end] == b'}' && end > i + 1 => {
                    out.put(i, end + 1, "number");
                    i = end + 1;
                }
                _ => i += 1,
            }
        } else if c == b')' {
            out.put(i, i + 1, "operator");
            i += 1;
        } else if matches!(c, b'*' | b'+' | b'?') {
            out.put(i, i + 1, "number");
            i += 1;
        } else if matches!(c, b'|' | b'^' | b'$' | b'.') {
            out.put(i, i + 1, "keyword");
            i += 1;
        } else {
            i += 1;
        }
    }
}

/// JSON: keys, texts, numbers and the three words.
fn json(text: &str, out: &mut Out) {
    let b = text.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if c == b'"' {
            let mut own = Out::default();
            let end = quoted(b, i, &mut own);
            let key = b[end..].iter().find(|c| !c.is_ascii_whitespace()) == Some(&b':');
            if key {
                out.put(i, end, "set");
            } else {
                for (s, e, k) in own.0 {
                    out.put(s, e, k);
                }
            }
            i = end;
        } else if c == b'-' || c.is_ascii_digit() {
            let mut end = i + 1;
            while end < b.len()
                && (b[end].is_ascii_digit() || matches!(b[end], b'.' | b'e' | b'E' | b'+' | b'-'))
            {
                end += 1;
            }
            out.put(i, end, "number");
            i = end;
        } else if c.is_ascii_alphabetic() {
            let mut end = i;
            while end < b.len() && b[end].is_ascii_alphabetic() {
                end += 1;
            }
            if matches!(&text[i..end], "true" | "false" | "null") {
                out.put(i, end, "constant");
            }
            i = end;
        } else if c == b':' {
            out.put(i, i + 1, "operator");
            i += 1;
        } else {
            i += 1;
        }
    }
}

/// LaTeX: commands, the names of environments, math signs, comments.
fn latex(text: &str, out: &mut Out) {
    let b = text.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if c == b'%' && (i == 0 || b[i - 1] != b'\\') {
            let end = find(b, i, b"\n").unwrap_or(b.len());
            out.put(i, end, "comment");
            i = end;
        } else if c == b'\\' {
            let mut end = i + 1;
            while end < b.len() && b[end].is_ascii_alphabetic() {
                end += 1;
            }
            if end == i + 1 {
                end = (i + 2).min(b.len());
                while end < b.len() && !text.is_char_boundary(end) {
                    end += 1;
                }
                out.put(i, end, "operator");
                i = end;
                continue;
            }
            out.put(i, end, "keyword");
            let command = &text[i + 1..end];
            i = end;
            // \begin{matrix}: the name of the environment.
            if matches!(command, "begin" | "end") && b.get(i) == Some(&b'{') {
                let close = find(b, i, b"}").unwrap_or(b.len());
                out.put(i + 1, close, "set");
                i = close;
            }
        } else if matches!(
            c,
            b'$' | b'&' | b'^' | b'_' | b'=' | b'+' | b'-' | b'<' | b'>'
        ) {
            out.put(i, i + 1, "operator");
            i += 1;
        } else if c.is_ascii_digit() {
            let mut end = i + 1;
            while end < b.len() && (b[end].is_ascii_digit() || b[end] == b'.') {
                end += 1;
            }
            out.put(i, end, "number");
            i = end;
        } else {
            i += 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn said<'a>(language: &str, text: &'a str) -> Vec<(&'a str, &'static str)> {
        words(language, text)
            .expect("a known language")
            .into_iter()
            .map(|(s, e, k)| (&text[s..e], k))
            .collect()
    }

    #[test]
    fn markup_says_tags_attributes_and_values() {
        let got = said(
            "html",
            r#"<p class="big $tone">hi &amp; $value</p><!-- note -->"#,
        );
        assert_eq!(
            got,
            [
                ("<", "operator"),
                ("p", "keyword"),
                ("class", "function"),
                ("=", "operator"),
                ("\"big ", "string"),
                ("$tone", "variable"),
                ("\"", "string"),
                (">", "operator"),
                ("&amp;", "constant"),
                ("$value", "variable"),
                ("</", "operator"),
                ("p", "keyword"),
                (">", "operator"),
                ("<!-- note -->", "comment"),
            ]
        );
    }

    #[test]
    fn a_style_in_markup_is_css() {
        let got = said("svg", "<style>.a { fill: #fff }</style>");
        assert!(got.contains(&(".a", "function")), "{got:?}");
        assert!(got.contains(&("fill", "set")), "{got:?}");
        assert!(got.contains(&("#fff", "constant")), "{got:?}");
        assert_eq!(got.iter().filter(|(_, k)| *k == "keyword").count(), 2);
    }

    #[test]
    fn css_says_selectors_properties_and_values() {
        let got = said("css", "@media (width < 40em) {\n  .card:hover > b { margin: 0 4px !important; color: var(--fg); }\n}\n/* end */");
        for want in [
            ("@media", "keyword"),
            ("40em", "number"),
            (".card", "function"),
            (":hover", "keyword"),
            (">", "operator"),
            ("margin", "set"),
            ("4px", "number"),
            ("!important", "keyword"),
            ("var", "function"),
            ("--fg", "variable"),
            ("/* end */", "comment"),
        ] {
            assert!(got.contains(&want), "{want:?} in {got:?}");
        }
    }

    #[test]
    fn regex_json_and_latex() {
        let got = said("regex", r"^(?<year>\d{4})-[0-9]+$");
        assert!(got.contains(&("^", "keyword")) && got.contains(&("year", "variable")));
        assert!(got.contains(&("\\d", "constant")) && got.contains(&("{4}", "number")));
        assert!(got.contains(&("[0-9]", "string")) && got.contains(&("+", "number")));
        assert!(got.contains(&(")", "operator")));
        let got = said("json", r#"{"a": [1, true, "x"]}"#);
        assert_eq!(
            got,
            [
                ("\"a\"", "set"),
                (":", "operator"),
                ("1", "number"),
                ("true", "constant"),
                ("\"x\"", "string")
            ]
        );
        let got = said("latex", r"\begin{pmatrix} a^2 \\ b \end{pmatrix} % c");
        assert!(got.contains(&("\\begin", "keyword")) && got.contains(&("pmatrix", "set")));
        assert!(got.contains(&("^", "operator")) && got.contains(&("2", "number")));
        assert!(got.contains(&("% c", "comment")));
    }

    #[test]
    fn offsets_count_utf16_and_an_unknown_language_is_left() {
        let text = "<b>ä😀</b>";
        let marks = words("html", text).unwrap();
        // The closing `</` stands after ä (1 unit) and 😀 (2 units).
        assert!(marks.contains(&(6, 8, "operator")), "{marks:?}");
        assert!(words("markdown", "# a").is_none());
        assert_eq!(
            filled("a $b c"),
            [(0, 2, "string"), (2, 4, "variable"), (4, 6, "string")]
        );
    }
}
