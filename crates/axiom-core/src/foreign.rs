//! Tagged source literals. Only explicit built-in readers inspect their contents.
use crate::model::{Finding, Token};
use regex::{Regex, RegexBuilder};
use std::{cell::RefCell, collections::VecDeque};

pub(crate) fn parts(token: &Token) -> Option<(&str, &str)> {
    if token.kind != "foreign" {
        return None;
    }
    let at = token.text.find(['"', '\''])?;
    let (tag, quoted) = token.text.split_at(at);
    let quote = &quoted[..1];
    let triple = quote.repeat(3);
    let delimiter = if quoted.starts_with(&triple) {
        triple.as_str()
    } else {
        quote
    };
    // A trailing escaped quote is part of the body, not a closing delimiter.
    if token.end.checked_sub(token.content_end?)? != delimiter.len() {
        return None;
    }
    Some((
        tag,
        quoted.strip_prefix(delimiter)?.strip_suffix(delimiter)?,
    ))
}

type Compiled = Result<Regex, String>;
type Cache = VecDeque<(String, bool, Compiled)>;
thread_local! {
    static RECENT: RefCell<Cache> = const { RefCell::new(VecDeque::new()) };
}

pub(crate) fn compile(body: &str, find: bool) -> Compiled {
    if body.len() > 4096 {
        return Err("Regex exceeds 4096 bytes.".into());
    }
    RECENT.with(|cache| {
        let mut recent = cache.borrow_mut();
        if let Some(at) = recent.iter().position(|(b, f, _)| b == body && *f == find) {
            let entry = recent.remove(at).unwrap();
            let result = entry.2.clone();
            recent.push_back(entry);
            return result;
        }
        let anchored;
        let pattern = if find {
            body
        } else {
            anchored = format!(r"\A(?:{body})\z");
            &anchored
        };
        let result = RegexBuilder::new(pattern)
            .size_limit(256 * 1024)
            .dfa_size_limit(128 * 1024)
            .nest_limit(64)
            .build()
            .map_err(|error| error.to_string());
        if recent.len() == 16 {
            recent.pop_front();
        }
        recent.push_back((body.into(), find, result.clone()));
        result
    })
}

pub(crate) fn query(tokens: &[Token]) -> Option<(bool, &Token, &str)> {
    let [op, open, value, comma, pattern, close] = tokens else {
        return None;
    };
    let find = match op.text.as_str() {
        "find" => true,
        "matches" => false,
        _ => return None,
    };
    if value.kind != "string" || open.text != "(" || comma.text != "," || close.text != ")" {
        return None;
    }
    let ("regex", body) = parts(pattern)? else {
        return None;
    };
    Some((find, value, body))
}

/// The name of a language, as `language"markdown"` writes it: the word that
/// stands before the quotes of a text in that language.
pub(crate) fn language(body: &str) -> Option<&str> {
    let mut chars = body.chars();
    let first = chars.next()?;
    (first.is_ascii_lowercase()
        && chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_'))
    .then_some(body)
}

/// The elements a text written `svg"…"` may hold: what draws, and nothing
/// that loads, links or runs (docs/sketch/53-languages.axiom).
const SVG_ELEMENTS: &[&str] = &[
    "svg",
    "g",
    "path",
    "circle",
    "ellipse",
    "rect",
    "line",
    "polyline",
    "polygon",
    "title",
    "desc",
    "defs",
    "linearGradient",
    "radialGradient",
    "stop",
    "clipPath",
    "mask",
    "symbol",
    "text",
    "tspan",
];
/// The elements of SVG whose text is written between their tags.
const SVG_TEXT: &[&str] = &["title", "desc", "text", "tspan"];

/// Why a text written `svg"…"` is no drawing the core lets through, or None.
/// It is read as SVG elements: tags that close, attributes in quotes, and
/// only the elements of `SVG_ELEMENTS`. An attribute that runs (`on…`),
/// links (`href`) or loads (`url(…)` other than `url(#…)`) is refused, so
/// what the text holds can be put into a page as it is.
pub(crate) fn svg_problem(body: &str) -> Option<String> {
    if body.len() > 65536 {
        return Some("An SVG text exceeds 65536 bytes.".into());
    }
    let mut open: Vec<&str> = vec![];
    let mut rest = body;
    loop {
        let Some(at) = rest.find('<') else {
            if !rest.trim().is_empty() && !open.last().is_some_and(|e| SVG_TEXT.contains(e)) {
                return Some(format!(
                    "`{}` stands outside of any element that holds text.",
                    rest.trim()
                ));
            }
            break;
        };
        let between = &rest[..at];
        if !between.trim().is_empty() && !open.last().is_some_and(|e| SVG_TEXT.contains(e)) {
            return Some(format!(
                "`{}` stands outside of any element that holds text.",
                between.trim()
            ));
        }
        rest = &rest[at + 1..];
        if let Some(after) = rest.strip_prefix("!--") {
            let Some(end) = after.find("-->") else {
                return Some("A comment is not closed with `-->`.".into());
            };
            rest = &after[end + 3..];
            continue;
        }
        let Some(end) = rest.find('>') else {
            return Some("A tag is not closed with `>`.".into());
        };
        let tag = &rest[..end];
        rest = &rest[end + 1..];
        if let Some(name) = tag.strip_prefix('/') {
            let name = name.trim();
            match open.pop() {
                Some(was) if was == name => continue,
                Some(was) => return Some(format!("`</{name}>` closes `<{was}>`.")),
                None => return Some(format!("`</{name}>` closes nothing.")),
            }
        }
        let (tag, alone) = match tag.strip_suffix('/') {
            Some(tag) => (tag, true),
            None => (tag, false),
        };
        let name_end = tag.find(|c: char| c.is_whitespace()).unwrap_or(tag.len());
        let name = &tag[..name_end];
        if !SVG_ELEMENTS.contains(&name) {
            return Some(format!(
                "`<{name}>` is no element an SVG text may hold here; it may hold {}.",
                SVG_ELEMENTS.join(", ")
            ));
        }
        if let Some(why) = svg_attributes(&tag[name_end..]) {
            return Some(format!("<{name}>: {why}"));
        }
        if !alone {
            open.push(name);
        }
    }
    open.last().map(|name| format!("`<{name}>` is not closed."))
}

/// Why the attributes of one tag are refused, or None.
fn svg_attributes(mut text: &str) -> Option<String> {
    loop {
        text = text.trim_start();
        if text.is_empty() {
            return None;
        }
        let name_end = text
            .find(|c: char| c == '=' || c.is_whitespace())
            .unwrap_or(text.len());
        let name = &text[..name_end];
        let valid = name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | ':' | '_'));
        if name.is_empty() || !valid {
            return Some(format!("`{name}` is no name of an attribute."));
        }
        let lower = name.to_ascii_lowercase();
        if lower.starts_with("on") {
            return Some(format!(
                "`{name}` would run something; an SVG text only draws."
            ));
        }
        if lower == "href" || lower.ends_with(":href") || lower == "xmlns:xlink" {
            return Some(format!(
                "`{name}` links elsewhere; an SVG text only draws what it holds."
            ));
        }
        text = text[name_end..].trim_start();
        let Some(after) = text.strip_prefix('=') else {
            return Some(format!("`{name}` has no value in quotes."));
        };
        let after = after.trim_start();
        let Some(quote) = after.chars().next().filter(|c| *c == '"' || *c == '\'') else {
            return Some(format!("The value of `{name}` is not in quotes."));
        };
        let Some(close) = after[1..].find(quote) else {
            return Some(format!("The value of `{name}` is not closed."));
        };
        let value = after[1..1 + close].to_ascii_lowercase();
        let mut loads = value.match_indices("url(").map(|(at, _)| &value[at + 4..]);
        if loads.any(|inner| {
            !inner
                .trim_start()
                .trim_start_matches(['"', '\''])
                .starts_with('#')
        }) {
            return Some(format!(
                "`{name}` loads something; only `url(#…)` of the drawing itself is read."
            ));
        }
        text = &after[1 + close + 1..];
    }
}

pub(crate) fn check(token: &Token) -> Option<Finding> {
    let (tag, body) = parts(token)?;
    // Both matching modes use the same strict pattern syntax and resource limits.
    let (code, error) = match tag {
        "regex" => ("invalid-regex", compile(body, false).err()?),
        "language" => (
            "invalid-language",
            match language(body) {
                Some(_) => return None,
                None => format!(
                    "`{body}` is no name of a language: a word in small letters, as it stands before the quotes of a text in it."
                ),
            },
        ),
        "svg" => ("invalid-svg", svg_problem(body)?),
        "json" => (
            "invalid-json",
            serde_json::from_str::<serde::de::IgnoredAny>(body)
                .err()?
                .to_string(),
        ),
        _ => return None,
    };
    Some(Finding {
        start: token.content_start.unwrap_or(token.start),
        end: token.content_end.unwrap_or(token.end),
        code: code.into(),
        severity: "error".into(),
        message: error,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::syntax::tokenize;

    #[test]
    fn raw_regex_and_full_vs_partial() {
        let lex = tokenize(r#"regex"\d{2}|no""#);
        let (_, body) = parts(&lex.tokens[0]).unwrap();
        assert_eq!(body, r"\d{2}|no");
        let whole = compile(body, false).unwrap();
        assert!(whole.is_match("12"));
        assert!(whole.is_match("no"));
        assert!(!whole.is_match("x12"));
        assert!(!whole.is_match("not"));
        assert!(compile(body, true).unwrap().is_match("x12"));
    }

    #[test]
    fn surface_changes_do_not_reindent_the_foreign_source() {
        let source =
            "project App {\n    style: Snippet = css\"\"\"\n div { color: red; }  \n\"\"\"\n}\n";
        let before = tokenize(source);
        let expected = parts(before.tokens.iter().find(|t| t.kind == "foreign").unwrap());
        let formatted = crate::format::format_source(source).unwrap();
        let after = tokenize(&formatted);
        assert_eq!(
            expected,
            parts(after.tokens.iter().find(|t| t.kind == "foreign").unwrap())
        );
    }

    #[test]
    fn an_svg_text_holds_only_what_draws() {
        assert_eq!(svg_problem("<path d='M8 4h8'/>"), None);
        assert_eq!(
            svg_problem("<g fill=\"none\"><circle cx='12' cy='12' r='9'/><!-- mark --><path d='M8 12l3 3'/></g>"),
            None
        );
        assert_eq!(svg_problem("<text x='1'>A &amp; B</text>"), None);
        assert_eq!(svg_problem("<rect fill='url(#shade)'/>"), None);
        for (bad, says) in [
            ("<script>alert(1)</script>", "no element"),
            ("<path d='M0 0' onclick='x()'/>", "would run"),
            ("<use href='#a'/>", "no element"),
            ("<rect href='x'/>", "links elsewhere"),
            ("<rect fill='url(https://x.org/a)'/>", "loads something"),
            ("<g><path d='M0 0'/>", "not closed"),
            ("<g></path>", "closes"),
            ("M8 4h8", "outside of any element"),
            ("<path d=M0/>", "not in quotes"),
            ("<foreignObject/>", "no element"),
        ] {
            let why = svg_problem(bad).unwrap_or_default();
            assert!(why.contains(says), "{bad}: {why}");
        }
        let lex = tokenize("svg\"<script/>\"");
        assert_eq!(check(&lex.tokens[0]).unwrap().code, "invalid-svg");
    }

    #[test]
    fn retained_payload_and_local_errors() {
        let lex = tokenize("glsl\"\"\"{\n// keep\n}\"\"\"\njson\"\"\"{oops}\"\"\"\nregex\"[\"");
        assert!(lex.findings.is_empty());
        assert_eq!(parts(&lex.tokens[0]), Some(("glsl", "{\n// keep\n}")));
        assert_eq!(check(&lex.tokens[2]).unwrap().code, "invalid-json");
        assert_eq!(check(&lex.tokens[4]).unwrap().code, "invalid-regex");
        assert!(parts(&tokenize(r#"sql"\""#).tokens[0]).is_none());
        assert!(compile(&"a".repeat(4097), false).is_err());
        let json = tokenize(r#"json'{"n":1e1000,"n":9007199254740993}'"#);
        assert!(check(&json.tokens[0]).is_none());
        assert_eq!(
            parts(&json.tokens[0]).unwrap().1,
            r#"{"n":1e1000,"n":9007199254740993}"#
        );
    }
}
