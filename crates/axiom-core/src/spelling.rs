//! Opt-in spelling against a caller-supplied UTF-8 word list. The core never
//! reads files, downloads a dictionary, or embeds one in WebAssembly.
use crate::{
    analysis::Analysis,
    marks::marks,
    model::Finding,
    syntax::{utf16_len, utf16_slice},
};
use std::collections::BTreeSet;

pub type Dictionary = BTreeSet<String>;

pub fn dictionary(text: &str) -> Dictionary {
    text.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && line.chars().all(char::is_alphabetic))
        .map(str::to_lowercase)
        .collect()
}

fn words(text: &str, names: bool) -> Vec<(usize, &str)> {
    let mut out = vec![];
    let mut start = None;
    let mut prior = None::<char>;
    let mut code = false;
    let mut chars = text.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        let boundary = c == '\x60'
            || !c.is_alphabetic()
            || (names
                && c.is_uppercase()
                && prior.is_some_and(|p| {
                    p.is_lowercase()
                        || (p.is_uppercase() && chars.peek().is_some_and(|(_, n)| n.is_lowercase()))
                }));
        if boundary {
            if let Some(begin) = start.take() {
                out.push((begin, &text[begin..i]));
            }
        }
        if c == '\x60' && !names {
            code = !code;
        }
        if !code && c.is_alphabetic() {
            start.get_or_insert(i);
            prior = Some(c);
        } else {
            prior = None;
        }
    }
    if let Some(begin) = start {
        out.push((begin, &text[begin..]));
    }
    out
}

pub fn check(
    analysis: &Analysis,
    uri: &str,
    dictionary: &Dictionary,
    extra: &Dictionary,
) -> Vec<Finding> {
    let Some(model) = analysis.model(uri) else {
        return vec![];
    };
    if model.draft == Some(true) {
        return vec![];
    }
    let source = &model.source.text;
    let mut found = vec![];
    let mut scan = |start, end, name: bool| {
        let raw = utf16_slice(source, start, end);
        if name && (raw.starts_with('"') || extra.contains(&raw.to_lowercase())) {
            return;
        }
        for (at, word) in words(&raw, name) {
            if word.chars().count() < 3 || word.chars().all(char::is_uppercase) {
                continue;
            }
            let lower = word.to_lowercase();
            if dictionary.contains(&lower) || extra.contains(&lower) {
                continue;
            }
            let offset = start + utf16_len(&raw[..at]);
            found.push(Finding {
                start: offset,
                end: offset + utf16_len(word),
                code: "spelling".into(),
                severity: "warning".into(),
                message: format!("Word not in the project dictionary: {word}"),
            });
        }
    };
    for comment in &model.comments {
        scan(comment.start, comment.end, false);
    }
    let mut prose = false;
    for token in &model.tokens {
        match token.kind.as_str() {
            "newline" => prose = false,
            "id" if token.text == "doc" || token.text == "todo" => prose = true,
            "string" if prose => {
                if let (Some(start), Some(end)) = (token.content_start, token.content_end) {
                    scan(start, end, false);
                }
                prose = false;
            }
            _ => {}
        }
    }
    for mark in marks(analysis, uri).marks.iter().filter(|m| m.declared) {
        scan(mark.start, mark.end, true);
    }
    found.sort_by_key(|f| (f.start, f.end));
    found.dedup_by_key(|f| (f.start, f.end));
    found
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{analysis::analyze_documents, model::Source, parser::parse_source};
    #[test]
    fn reports_exact_word_offsets_and_respects_project_words() {
        let text =
            "// 🎨 Palette texxt\nPaintPallette {\n    doc \"Axiom normal \x60skipThis\x60\"\n}\n";
        let uri = "file:///colors.axiom";
        let a = analyze_documents(vec![parse_source(Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        })]);
        let found = check(
            &a,
            uri,
            &dictionary("Palette\npaint\nnormal"),
            &dictionary("Axiom"),
        );
        let words: Vec<_> = found
            .iter()
            .map(|f| utf16_slice(text, f.start, f.end))
            .collect();
        assert_eq!(words, ["texxt", "Pallette"]);
    }
}
