//! Axiom chooses the marks for embedded text. The host exposes a borrowed
//! UTF-8 buffer and converts ordered byte ranges to editor coordinates.
use crate::colour_scanner::{colour_scan, Open, Shade, Storage, Syntax, Terminal};
use std::cell::RefCell;

type Marks = Vec<(usize, usize, &'static str)>;

pub fn words(language: &str, text: &str) -> Option<Marks> {
    let mode = match language.to_ascii_lowercase().as_str() {
        "html" | "svg" | "xml" | "xhtml" | "markup" => Syntax::Markup,
        "css" => Syntax::Style,
        "regex" => Syntax::Expression,
        "json" => Syntax::Data,
        "latex" | "tex" | "math" | "katex" => Syntax::Maths,
        _ => return None,
    };
    Some(scan(mode, text))
}

pub fn filled(text: &str) -> Marks {
    scan(Syntax::Template, text)
}

struct Effects;
impl Terminal for Effects {}
impl Storage for Effects {}

struct Input<'a> {
    text: &'a str,
    marks: RefCell<Marks>,
}

impl Open for Input<'_> {
    fn at_byte<E: Storage>(&self, at: i64, _: &mut E) -> i64 {
        self.text
            .as_bytes()
            .get(at as usize)
            .map_or(-1, |&c| c.into())
    }

    fn spells<E: Storage>(&self, at: i64, end: i64, word: String, fold: bool, _: &mut E) -> bool {
        let Some(bytes) = self.text.as_bytes().get(at as usize..end as usize) else {
            return false;
        };
        if fold {
            bytes
                .get(..word.len())
                .is_some_and(|s| s.eq_ignore_ascii_case(word.as_bytes()))
        } else {
            bytes.starts_with(word.as_bytes())
        }
    }

    fn paint<E: Terminal>(&self, a: i64, b: i64, kind: Shade, _: &mut E) -> i64 {
        if a < b {
            let role = match kind {
                Shade::Literal => "string",
                Shade::OperatorSign => "operator",
                Shade::Field => "set",
                Shade::Callable => "function",
                _ => kind.as_str(),
            };
            self.marks.borrow_mut().push((a as usize, b as usize, role));
        }
        b
    }
}

fn scan(mode: Syntax, text: &str) -> Marks {
    let input = Input {
        text,
        marks: RefCell::default(),
    };
    colour_scan(mode, text.len() as i64, &mut Effects, &input);
    // Walk each gap and span once. No byte-indexed offset table is needed.
    let mut marks = input.marks.into_inner();
    let (mut cursor, mut units) = (0, 0);
    marks.retain_mut(|(start, end, _)| {
        let Some(gap) = text.get(cursor..*start) else {
            return false;
        };
        let Some(span) = text.get(*start..*end) else {
            return false;
        };
        cursor = *end;
        units += gap.encode_utf16().count();
        *start = units;
        units += span.encode_utf16().count();
        *end = units;
        true
    });
    marks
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
