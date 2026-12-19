//! The formatter. It changes whitespace: it re-indents lines by bracket depth,
//! trims trailing whitespace, collapses runs of blank lines and ends the file
//! with one newline. The result is re-tokenized and refused unless the token
//! and comment sequence is unchanged.
//!
//! One word is taken out before that: `type` in front of a name, which the
//! parser still reads and names (`type-word`). A name alone is a set, so the
//! text means the same without it.
use crate::doc_scanner;
use crate::layout::{self, Storage, Terminal};
use crate::model::Source;
use crate::parser::{parse_source, TYPE_WORD};
use crate::syntax::{is_draft, logical_char, SourceEffects, SourceInput};
use std::{borrow::Cow, cell::RefCell};

#[derive(Debug, PartialEq, Eq)]
pub enum FormatError {
    /// `@draft` files contain syntax the language does not understand yet.
    Draft,
    /// Carriage returns are not normalized because they may be part of strings.
    CarriageReturn,
    /// The source is not structurally complete enough to format safely.
    Incomplete(String),
}

impl std::fmt::Display for FormatError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Draft => write!(f, "@draft files are not formatted"),
            Self::CarriageReturn => write!(f, "files with carriage returns are not formatted yet"),
            Self::Incomplete(message) => write!(f, "{message}"),
        }
    }
}

// Compare only significant bytes. Both cursors use the generated scanner
// directly, so no list of copied tokens or repeated UTF-16 slices is needed.
fn signature(text: &str) -> impl Iterator<Item = (i64, &str)> {
    let input = SourceInput(text);
    let mut cursor = 0;
    std::iter::from_fn(move || {
        let token =
            doc_scanner::source_signature(cursor, text.len() as i64, &mut SourceEffects, &input);
        if token.kind == 0 {
            return None;
        }
        cursor = token.after;
        Some((token.kind, &text[token.body as usize..token.limit as usize]))
    })
}

// Only a parser finding can authorize removing a word. Translate its
// UTF-16 offset to a byte cursor once, monotonically, across all edits.
fn without_type_word(text: &str) -> Cow<'_, str> {
    if !text.contains("type") {
        return Cow::Borrowed(text);
    }
    let model = parse_source(Source {
        uri: "file:///format.axiom".into(),
        text: text.into(),
        group: None,
    });
    let mut words: Vec<_> = model
        .findings
        .iter()
        .filter(|f| f.code == TYPE_WORD)
        .map(|f| (f.start, f.end))
        .collect();
    if words.is_empty() {
        return Cow::Borrowed(text);
    }
    words.sort_unstable();
    let mut out = String::with_capacity(text.len());
    let (mut from, mut cursor, mut units) = (0, 0, 0);
    for (start, end) in words {
        while units < start {
            let (_, bytes, width) = logical_char(&text[cursor..]);
            cursor += bytes;
            units += width;
        }
        out.push_str(&text[from..cursor]);
        cursor += end - start; // ASCII keyword
        units = end;
        from = text.len() - text[cursor..].trim_start_matches([' ', '\t']).len();
    }
    out.push_str(&text[from..]);
    Cow::Owned(out)
}

struct Buffer<'a> {
    input: SourceInput<'a>,
    output: RefCell<String>,
}

impl Terminal for SourceEffects {}
impl Storage for SourceEffects {}

impl layout::Open for Buffer<'_> {
    fn layout_byte<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        self.input
            .0
            .as_bytes()
            .get(p as usize)
            .map_or(-1, |&b| b.into())
    }

    fn layout_protected<E: Terminal + Storage>(&self, first: i64, end: i64, _: &mut E) -> i64 {
        doc_scanner::source_protected(first, end, &mut SourceEffects, &self.input)
    }

    fn layout_write<E: Terminal + Storage>(
        &self,
        start: i64,
        end: i64,
        spaces: i64,
        blank: i64,
        _: i64,
        _: &mut E,
    ) -> i64 {
        let Some(line) = self.input.0.get(start as usize..end as usize) else {
            return -1;
        };
        let mut output = self.output.borrow_mut();
        if output
            .try_reserve(line.len() + (spaces + blank + 1) as usize)
            .is_err()
        {
            return -1;
        }
        if blank != 0 {
            output.push('\n');
        }
        output.extend(std::iter::repeat_n(' ', spaces as usize));
        output.push_str(line);
        output.push('\n');
        0
    }
}

pub fn format_source(text: &str) -> Result<String, FormatError> {
    if is_draft(text, true) {
        return Err(FormatError::Draft);
    }
    if text.contains('\r') {
        return Err(FormatError::CarriageReturn);
    }
    let text = without_type_word(text);
    let buffer = Buffer {
        input: SourceInput(&text),
        output: RefCell::default(),
    };
    let result = layout::layout_pass(0, text.len() as i64, 1, &mut SourceEffects, &buffer);
    let out = buffer.output.into_inner();
    let invalid = |message: &str| FormatError::Incomplete(message.to_owned());
    match result {
        -1 => return Err(invalid("Formatted output exceeds 2 MiB")),
        -3 => return Err(FormatError::CarriageReturn),
        -4 | -5 => return Err(invalid(&doc_scanner::source_message(-result))),
        n if n < 0 || n as usize != out.len() => {
            return Err(invalid("Cannot construct formatted output"))
        }
        _ => {}
    }
    if !signature(&text).eq(signature(&out)) {
        return Err(invalid(
            "formatting would change tokens; file left unchanged",
        ));
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn indents_by_depth_and_trims() {
        let input =
            "project Notes {\ncomponent Web {   \n  uses Api\n}\n\n\n\ncomponent Api {}\n}\n\n";
        let expected = "project Notes {\n    component Web {\n        uses Api\n    }\n\n    component Api {}\n}\n";
        assert_eq!(format_source(input).unwrap(), expected);
    }

    #[test]
    fn takes_out_type_in_front_of_a_name_and_nothing_else() {
        let before = "type Path\ntype  Cat {\n  type: Text\n    type Tail\n}\ntype Exit = {0, type}\n// type Note\nnote = \"type Path\"\n";
        let after = "Path\nCat {\n    type: Text\n    Tail\n}\nExit = {0, type}\n// type Note\nnote = \"type Path\"\n";
        assert_eq!(format_source(before).unwrap(), after);
        assert_eq!(format_source(after).unwrap(), after);
        // Offsets are counted in UTF-16 units, also behind a character outside the basic plane.
        assert_eq!(
            format_source("a = \"𐐀\"\ntype B\n").unwrap(),
            "a = \"𐐀\"\nB\n"
        );
    }
    #[test]
    fn is_idempotent() {
        let input = "project A {\n  component B {\n uses C\n  }\n}";
        let once = format_source(input).unwrap();
        assert_eq!(format_source(&once).unwrap(), once);
    }

    #[test]
    fn keeps_multiline_strings_and_comments_verbatim() {
        let input = "doc \"\"\"\n  # Title  \n    indented\n\"\"\"\nproject A {\n/* keep\n      this */\n  x: Natural = 1 // note  \n}\n";
        let out = format_source(input).unwrap();
        assert!(out.contains("\"\"\"\n  # Title  \n    indented\n\"\"\""));
        assert!(out.contains("    /* keep\n      this */"));
        assert!(out.contains("    x: Natural = 1 // note\n"));
    }

    #[test]
    fn refuses_drafts_and_carriage_returns() {
        assert_eq!(
            format_source("@draft\n  anything {"),
            Err(FormatError::Draft)
        );
        assert_eq!(
            format_source("project A {}\r\n"),
            Err(FormatError::CarriageReturn)
        );
    }

    #[test]
    fn recognizes_the_marker_only_at_the_beginning_of_a_line() {
        for draft in ["@draft", "\u{feff}@draft \t\r\n{", "@draft\n/*"] {
            assert_eq!(format_source(draft), Err(FormatError::Draft));
        }
        for source in ["@draftX", " @draft", "note = \"@draft\"", "@draft\u{0}"] {
            assert!(format_source(source).is_ok());
        }
        let cr = "@draft\rno line feed";
        assert!(is_draft(cr, false));
        assert_eq!(format_source(cr), Err(FormatError::CarriageReturn));
    }

    #[test]
    fn only_the_parser_can_remove_a_legacy_word() {
        let text = "type  𐐀\ntype \"odd name\"\nX {\n  type: Text\n  type Tail\n}\n";
        let source = text.repeat(128);
        let expected = "𐐀\n\"odd name\"\nX {\n    type: Text\n    Tail\n}\n".repeat(128);
        assert_eq!(format_source(&source).unwrap(), expected);
    }

    #[test]
    fn comparisons_keep_comments_and_foreign_bytes() {
        let source =
            "A {\n  x = sql\"\"\"}  \n  \n\\\"\"a\n  \"\"\"  \n  // 😀  \t\n   /* {\n   } */\n\n}";
        let formatted = format_source(source).unwrap();
        assert_eq!(
            formatted,
            "A {\n    x = sql\"\"\"}  \n  \n\\\"\"a\n  \"\"\"  \n    // 😀\n    /* {\n   } */\n}\n"
        );
        assert_eq!(format_source(&formatted).unwrap(), formatted);
        for changed in [
            formatted.replace("😀", "x"),
            formatted.replace("}  ", "} "),
            formatted.replace("/* {", "/* ["),
        ] {
            assert!(!signature(source).eq(signature(&changed)));
        }
        assert!(signature(" // text  \t").eq(signature("// text\n")));
        assert!(!signature("text").eq(signature("te xt")));
    }

    #[test]
    fn output_limits_and_unclosed_tokens_are_reported_before_publication() {
        for (source, error) in [("A\n/*", 4), ("A\n\"a", 5)] {
            assert_eq!(
                format_source(source),
                Err(FormatError::Incomplete(doc_scanner::source_message(error)))
            );
        }
        let text = format!(
            "{}\n{}{}\n",
            "{".repeat(1000),
            "x\n".repeat(600),
            "}".repeat(1000)
        );
        assert_eq!(
            format_source(&text),
            Err(FormatError::Incomplete(
                "Formatted output exceeds 2 MiB".into()
            ))
        );
        assert_eq!(format_source("}\nA {\n b").unwrap(), "}\nA {\nb\n");
    }

    #[test]
    fn empty_stays_empty() {
        assert_eq!(format_source("").unwrap(), "");
        assert_eq!(format_source("\n\n").unwrap(), "");
    }
}
