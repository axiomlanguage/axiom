use crate::doc_scanner::{self, Storage, Terminal};
use crate::model::{Finding, Span, Token};
use std::{collections::BTreeMap, sync::LazyLock};
// One immutable index per host. Each scalar lookup borrows a sorted
// slice. The native compiler searches the packed Axiom tables in place.
pub(crate) static UNICODE: LazyLock<doc_scanner::SourceIndex> =
    LazyLock::new(|| doc_scanner::source_index(0));

fn interval(runs: &[doc_scanner::ScalarRun], c: i64) -> Option<&doc_scanner::ScalarRun> {
    runs.get(runs.partition_point(|row| row.last < c))
        .filter(|row| row.first <= c)
}

pub(crate) fn member(runs: &[doc_scanner::ScalarRun], c: i64) -> bool {
    interval(runs, c).is_some()
}

pub(crate) fn simple_lower(c: i64) -> i64 {
    interval(&UNICODE.mapping, c).map_or(c, |row| doc_scanner::source_mapped(row.clone(), c))
}

pub(crate) fn logical_char(text: &str) -> (char, usize, usize) {
    #[cfg(target_arch = "wasm32")]
    {
        crate::wasm::logical_char(text)
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let c = text.chars().next().expect("nonempty character");
        (c, c.len_utf8(), c.len_utf16())
    }
}
// Axiom owns the escape alphabet, cursor and UTF-16 pair decision.
// Copy runs as slices so the editor's private transport stays intact.
pub(crate) fn quoted_parts(
    raw: &str,
    mode: doc_scanner::EscapeMode,
    mut append: impl FnMut(&str, i64) -> Option<()>,
) -> Option<()> {
    let mut pos = 0;
    let input = SourceInput(raw);
    while pos < raw.len() {
        let part = doc_scanner::source_piece(
            pos as i64,
            raw.len() as i64,
            mode,
            &mut SourceEffects,
            &input,
        );
        let next = usize::try_from(part.after).ok()?;
        if next <= pos || next > raw.len() {
            return None;
        }
        append(raw.get(pos..usize::try_from(part.limit).ok()?)?, part.code)?;
        pos = next;
    }
    Some(())
}

pub(crate) fn unescape(raw: &str, mode: doc_scanner::EscapeMode) -> Option<String> {
    let mut out = String::with_capacity(raw.len());
    quoted_parts(raw, mode, |plain, code| {
        out.push_str(plain);
        if code >= 0 {
            out.push(char::from_u32(code as u32)?);
        }
        Some(())
    })?;
    Some(out)
}

pub fn utf16_len(text: &str) -> usize {
    let mut i = 0;
    let mut length = 0;
    while i < text.len() {
        let (_, bytes, width) = logical_char(&text[i..]);
        i += bytes;
        length += width;
    }
    length
}
pub fn utf16_slice(text: &str, start: usize, end: usize) -> String {
    #[cfg(target_arch = "wasm32")]
    {
        crate::wasm::from_utf16(
            crate::wasm::utf16_units(text)
                .into_iter()
                .skip(start)
                .take(end.saturating_sub(start)),
        )
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        String::from_utf16_lossy(
            &text
                .encode_utf16()
                .skip(start)
                .take(end.saturating_sub(start))
                .collect::<Vec<_>>(),
        )
    }
}
axiom_records!(syntax);
/// How a folder writes the signs: the words
/// that stand for one. A word is read as its sign, at the place of the word,
/// so everything after the tokenizer sees the signs. Empty, the language is
/// read as it always was.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Notation {
    /// A word and the sign it stands for.
    pub words: BTreeMap<String, String>,
    /// What the notation is called, for a message: `en`, or `en` with own words.
    pub name: String,
    /// How a sign is written in it, when it has a word for it: the word of the
    /// notation, or an own word that takes its place.
    pub spelled: BTreeMap<String, String>,
}

impl Notation {
    /// A notation the core ships, by its name; `signs` has no words.
    pub fn named(name: &str) -> Option<Notation> {
        // The notations stand in lib/operators.axiom (`axiom:operators`).
        let words = match name {
            "signs" => BTreeMap::new(),
            _ => crate::operators::operators().notations.get(name)?.clone(),
        };
        Some(Notation {
            spelled: words.clone(),
            words: words.into_iter().map(|(sign, word)| (word, sign)).collect(),
            name: name.into(),
        })
    }
    pub fn is_empty(&self) -> bool {
        self.words.is_empty()
    }
}

/// Read operator aliases only at the positions selected by the Axiom scanner.
pub fn tokenize_in(text: &str, notation: &Notation) -> Lexed {
    scan(text, Some(notation).filter(|n| !n.is_empty()))
}

/// A text written in the notation `from`, written in the notation `to`:
/// every sign, written as a sign
/// or as a word of `from`, is written as `to` writes it, and nothing else of
/// the text changes; comments, texts in quotes and the spaces between stay.
/// A word takes a space where it would touch a name or a number; `..` is
/// written without the spaces around it, as signs. A sign before a number
/// it touches that stands for one (`-3`) is the number's and stays.
/// From one notation to another and back gives the text again where the
/// signs stand with spaces around them, which is how `fmt` writes them.
pub fn translate(text: &str, from: &Notation, to: &Notation) -> String {
    translate_moves(text, from, to).0
}

fn sign_code(sign: &str) -> i64 {
    match sign.as_bytes() {
        [one] => i64::from(*one),
        [a, b] => i64::from(u16::from_be_bytes([*a, *b])),
        _ => 0,
    }
}

/// `translate`, and every sign it wrote anew.
pub fn translate_moves(text: &str, from: &Notation, to: &Notation) -> (String, Vec<Move>) {
    let input = SourceInput(text);
    let mut effects = SourceEffects;
    let signs = &crate::operators::operators().signs;
    let mut out = String::with_capacity(text.len());
    let mut moves = Vec::new();
    let end = text.len() as i64;
    let mut p = doc_scanner::source_visible(0, end, &mut effects, &input);
    let (mut previous, mut before) = (-1, 0);
    // Both offsets advance by the same amount in each untouched gap.
    // Count logical editor characters, including isolated UTF-16 units.
    let mut prior_word = false;
    let (mut at, mut from_end, mut to_end) = (0, 0, 0);
    while p < end {
        let item = doc_scanner::source_spelling(p, end, previous, before, &mut effects, &input);
        let raw = &text[p as usize..item.last as usize];
        let sign = match item.role {
            1 | 3 | 4 => from
                .words
                .get(raw)
                .filter(|sign| doc_scanner::source_alias(item.role, sign_code(sign)))
                .map(String::as_str),
            2 if signs.iter().any(|s| s == raw) => Some(raw),
            _ => None,
        };
        if let Some(sign) = sign {
            let written = to.spelled.get(sign).map_or(sign, String::as_str);
            let cut = doc_scanner::source_rewrite(
                item.clone(),
                at as i64,
                end,
                written != sign,
                sign == "..",
                prior_word,
                &mut effects,
                &input,
            );
            let (first, after) = (cut.first as usize, cut.after as usize);
            let gap = &text[at..first];
            let width = utf16_len(gap);
            let from_start = from_end + width;
            let to_start = to_end + width + cut.leading as usize;
            out.push_str(gap);
            if cut.leading != 0 {
                out.push(' ');
            }
            out.push_str(written);
            if cut.trailing != 0 {
                out.push(' ');
            }
            from_end = from_start + utf16_len(&text[first..after]);
            to_end = to_start + utf16_len(written) + cut.trailing as usize;
            moves.push(Move {
                from_start,
                from_end,
                to_start,
                to_end,
            });
            prior_word = written != sign && cut.trailing == 0;
            at = after;
        }
        previous = if sign.is_some() && item.role != 2 {
            -1
        } else {
            p
        };
        (before, p) = (item.last, item.next);
    }
    out.push_str(&text[at..]);
    (out, moves)
}

fn source_finding(problem: i64, start: usize, end: usize, symbol: &str) -> Finding {
    Finding {
        start,
        end,
        code: doc_scanner::source_code(problem),
        severity: doc_scanner::source_severity(problem),
        message: doc_scanner::source_message(problem) + symbol,
    }
}

// Axiom owns token boundaries and recovery. Keep the original source
// here, mapping each disjoint byte interval to UTF-16 as we consume it.
pub fn tokenize(text: &str) -> Lexed {
    scan(text, None)
}

fn symbol(text: &str, start: usize, end: usize) -> Token {
    Token {
        start,
        end,
        kind: doc_scanner::source_kind(7),
        text: text.into(),
        content_start: None,
        content_end: None,
    }
}

fn scan(text: &str, notation: Option<&Notation>) -> Lexed {
    let (mut previous, mut before) = (-1, 0);
    let input = SourceInput(text);
    let mut effects = SourceEffects;
    let mut tokens: Vec<Token> = Vec::new();
    let mut comments = Vec::new();
    let mut findings = Vec::new();
    let mut closings = Vec::new();
    let mut pairs = BTreeMap::new();
    let mut stack: Vec<(usize, i64)> = Vec::new();
    let mut pos = 0;
    let mut units = 0;
    while pos < text.len() {
        let item = doc_scanner::source_next(pos as i64, text.len() as i64, 0, &mut effects, &input);
        let first = pos;
        pos = item.after as usize;
        assert!(first < pos && pos <= text.len());
        let raw = &text[first..pos];
        let start = units;
        units += utf16_len(raw);
        if item.kind == 0 {
            continue;
        }
        if item.kind == 1 {
            comments.push(Span { start, end: units });
            if item.problem != 0 {
                findings.push(source_finding(item.problem, start, start + 2, ""));
            }
            continue;
        }
        let (content_start, content_end) = if item.body > 0 {
            let body = start + utf16_len(&text[first..item.body as usize]);
            let limit = units - utf16_len(&text[item.limit as usize..pos]);
            if item.problem != 0 {
                findings.push(source_finding(item.problem, start, body, ""));
            }
            (Some(body), Some(limit))
        } else {
            (None, None)
        };
        if item.kind == 7 {
            let top = stack.last().map_or(-1, |entry| entry.1);
            let c = i64::from(raw.as_bytes()[0]);
            match doc_scanner::source_bracket(top, c) {
                1 => stack.push((tokens.len(), c)),
                2 => {
                    pairs.insert(stack.pop().expect("matched opener").0, tokens.len());
                }
                3 => closings.push(source_finding(6, start, units, raw)),
                _ => {}
            }
        }
        if let Some(notation) = notation {
            let sign = (item.kind == 2).then(|| notation.words.get(raw)).flatten();
            let context = doc_scanner::source_context(
                previous,
                before,
                first as i64,
                item.clone(),
                sign.map_or(0, |s| sign_code(s)),
                text.len() as i64,
                &mut effects,
                &input,
            );
            (previous, before) = (context.previous, context.before);
            if let Some(sign) = sign.filter(|_| context.accepted) {
                if sign == ".." {
                    let left = (start + 1).min(units);
                    tokens.push(symbol(".", start, left));
                    tokens.push(symbol(".", left, units));
                } else {
                    tokens.push(symbol(sign, start, units));
                }
                continue;
            }
        }
        tokens.push(Token {
            start,
            end: units,
            kind: doc_scanner::source_kind(item.kind),
            text: raw.into(),
            content_start,
            content_end,
        });
    }
    findings.extend(closings);
    for (index, _) in stack {
        let token = &tokens[index];
        findings.push(source_finding(7, token.start, token.end, &token.text));
    }
    Lexed {
        tokens,
        findings,
        pairs,
        comments,
    }
}

// The same Axiom scanner drives the native compiler and this adapter.
// Byte reads may inspect UTF-8 continuation bytes. Scalar operations
// use the editor's logical character mapping, including its UTF-16 escapes.
pub(crate) struct SourceInput<'a>(pub(crate) &'a str);
pub(crate) fn decimal_span(raw: &str, coordinate: bool) -> Option<doc_scanner::DecimalSpan> {
    let end = i64::try_from(raw.len()).ok()?;
    let span =
        doc_scanner::source_decimal(0, end, coordinate, &mut SourceEffects, &SourceInput(raw));
    (span.after == end).then_some(span)
}

pub(crate) struct SourceEffects;
impl Terminal for SourceEffects {}
impl Storage for SourceEffects {}

pub(crate) fn is_draft(text: &str, formatting: bool) -> bool {
    let first = if text.starts_with('\u{feff}') { 3 } else { 0 };
    doc_scanner::source_draft(
        first,
        text.len() as i64,
        formatting,
        &mut SourceEffects,
        &SourceInput(text),
    ) == 1
}

impl SourceInput<'_> {
    fn scalar(&self, p: i64) -> Option<(char, i64)> {
        let rest = self.0.get(usize::try_from(p).ok()?..)?;
        if rest.is_empty() {
            return None;
        }
        let (c, bytes, _) = logical_char(rest);
        Some((c, bytes as i64))
    }
}

impl doc_scanner::Open for SourceInput<'_> {
    fn doc_byte<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        usize::try_from(p)
            .ok()
            .and_then(|at| self.0.as_bytes().get(at))
            .map_or(-1, |&b| i64::from(b))
    }

    fn doc_blank<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        self.scalar(p)
            .filter(|&(c, width)| {
                p + width <= end && crate::filename_reader::text_space(c as i64) == 1
            })
            .map_or(0, |(_, width)| width)
    }

    fn doc_width<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        self.scalar(p).map_or(1, |(_, width)| width)
    }

    fn doc_space<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        self.scalar(p)
            .filter(|&(c, _)| doc_scanner::source_space(c as i64) == 1)
            .map_or(0, |(_, width)| width)
    }

    fn doc_name_width<E: Terminal + Storage>(&self, p: i64, continued: i64, _: &mut E) -> i64 {
        let Some((c, width)) = self.scalar(p) else {
            return -1;
        };
        let code = c as i64;
        if continued == 2 {
            return if member(&UNICODE.words, code) {
                width
            } else {
                -width
            };
        }
        let category = if c.is_ascii() {
            0
        } else if member(&UNICODE.letters, code) {
            1
        } else if continued == 1 && member(&UNICODE.numbers, code) {
            2
        } else {
            0
        };
        if doc_scanner::source_name(c as i64, category, continued) == 1 {
            width
        } else {
            -width
        }
    }

    fn doc_match<E: Terminal + Storage>(
        &self,
        p: i64,
        end: i64,
        text: String,
        fold: i64,
        _: &mut E,
    ) -> i64 {
        let (Ok(p), Ok(end)) = (usize::try_from(p), usize::try_from(end)) else {
            return 0;
        };
        let Some(prefix) = self
            .0
            .as_bytes()
            .get(p..end)
            .and_then(|s| s.get(..text.len()))
        else {
            return 0;
        };
        i64::from(if fold == 1 {
            prefix.eq_ignore_ascii_case(text.as_bytes())
        } else {
            prefix == text.as_bytes()
        })
    }
}

pub fn doc_references(text: &str, base: usize) -> Vec<DocReference> {
    let input = SourceInput(text);
    let mut effects = SourceEffects;
    let mut refs = Vec::new();
    let mut cursor = 0;
    let mut units = base;
    // Count each UTF-16 interval once, including the skipped text between
    // references. No offset table or copy of the whole input is needed.
    while cursor < text.len() {
        let span = doc_scanner::source_reference(
            0,
            cursor as i64,
            text.len() as i64,
            &mut effects,
            &input,
        );
        if span.start == text.len() as i64 && span.after == span.start {
            break;
        }
        if span.start <= cursor as i64 || span.after <= span.start || span.after > text.len() as i64
        {
            break;
        }
        let first = span.start as usize;
        let after = span.after as usize;
        let Some(path) = text.get(first..after) else {
            break;
        };
        let Some(start) = units.checked_add(utf16_len(&text[cursor..first])) else {
            break;
        };
        let Some(end) = start.checked_add(utf16_len(path)) else {
            break;
        };
        refs.push(DocReference {
            start,
            end,
            path: path.split('.').map(String::from).collect(),
        });
        cursor = after;
        units = end;
    }
    refs
}

#[cfg(test)]
include!("syntax/tests.rs");
