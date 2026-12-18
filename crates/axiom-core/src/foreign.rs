//! Tagged source literals. Only explicit built-in readers inspect their contents.
use crate::model::{Finding, Token};
use crate::pattern::Pattern as InlinePattern;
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

type Compiled = Result<InlinePattern, String>;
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
        let result = InlinePattern::inline(body, find);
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
    use crate::syntax::{SourceEffects, SourceInput};
    crate::doc_scanner::source_language(
        0,
        body.len() as i64,
        &mut SourceEffects,
        &SourceInput(body),
    )
    .then_some(body)
}

/// Only a complete parse may reach the icon renderer.
pub(crate) fn svg_problem(body: &str) -> Option<String> {
    use crate::syntax::{SourceEffects, SourceInput};
    let status = crate::doc_scanner::source_drawing(
        0,
        body.len() as i64,
        &mut SourceEffects,
        &SourceInput(body),
    );
    (status != 1).then(|| crate::doc_scanner::drawing_message(status))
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
        for (text, find, expected) in [
            ("12", false, true),
            ("no", false, true),
            ("x12", false, false),
            ("not", false, false),
            ("x12", true, true),
            ("٠١", false, true),
        ] {
            let rule = compile(body, find).unwrap();
            assert_eq!(rule.try_matches(text), Some(expected));
        }
    }

    #[test]
    fn inline_and_native_text_sets_agree_on_membership() {
        let tokens = tokenize(r##"Text("#", {"0".."9", "a".."f", "A".."F"} * {3, 6, 8})"##);
        let native = InlinePattern::text_set(&tokens.tokens).unwrap().unwrap();
        let inline = compile("#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})", false).unwrap();
        for (value, expected) in [
            ("#abc", true),
            ("#86D9ea", true),
            ("#000000ff", true),
            ("#abcd", false),
            ("#ggg", false),
            ("x#abc", false),
            ("#12x", false),
        ] {
            assert_eq!(native.try_matches(value), Some(expected), "{value}");
            assert_eq!(inline.try_matches(value), Some(expected), "{value}");
        }
    }

    #[test]
    fn inline_uses_axiom_text_rules_and_keeps_limits_open() {
        let rule = compile(r"\w\s\d\n", false).unwrap();
        assert_eq!(rule.try_matches("猫\u{2003}٣\n"), Some(true));
        assert_eq!(compile(".", false).unwrap().try_matches("\n"), Some(false));
        assert_eq!(rule.try_matches(&"x".repeat(513)), None);
        assert!(compile(r"\p{Greek}", false).is_err());
        assert!(compile("[a&&b]", false).is_err());
        assert!(compile(&"a".repeat(2049), false).is_err());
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
    fn language_names_keep_the_original_bytes() {
        for name in ["a", "svg", "x_2", "h264", "regex"] {
            assert_eq!(language(name), Some(name));
        }
        for name in ["", "A", "aZ", "_x", "2d", "a-b", "ä", "x\0"] {
            assert_eq!(language(name), None);
        }
    }

    #[test]
    fn drawing_boundaries_and_first_nested_failure() {
        let nested = |n| format!("{}{}", "<g>".repeat(n), "</g>".repeat(n));
        assert_eq!(svg_problem(""), None);
        assert_eq!(svg_problem(&nested(64)), None);
        assert!(svg_problem(&nested(65)).unwrap().contains("64"));
        let full = format!("<g/>{}", " ".repeat(65532));
        assert_eq!(svg_problem(&full), None);
        assert!(svg_problem(&(full + " ")).unwrap().contains("65536"));
        assert_eq!(
            svg_problem("<g><title>🐈</title><path\u{85}d=''/></g>"),
            None
        );
        for (bad, reason) in [
            ("<g><path OnLoad='x'/></g>", "would run"),
            ("<g><path X:HrEf='x'/></g>", "links elsewhere"),
            ("<g><path fill='url(#a) URL(x)'/></g>", "loads something"),
            ("<g><!--", "comment"),
            ("<g><path d='x/></g>", "not closed"),
        ] {
            assert!(svg_problem(bad).unwrap().contains(reason), "{bad}");
        }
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
