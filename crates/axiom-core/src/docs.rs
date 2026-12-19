//! The documentation of a file, written out as HTML: what the editor shows
//! when its picture shows the docs (docs/sketch/53-languages.axiom).
//!
//! Documentation is Markdown. In an Axiom file it is every `doc` text and
//! every text written `markdown"…"`, in the order of the file, each with the
//! declaration it stands in; a Markdown file is one text, the whole file.
use crate::analysis::Analysis;
use crate::model::{DocumentModel, Token};
use crate::{foreign, markdown, parser, render};

axiom_records!(docs);

/// The documentation of the file at `uri`.
pub fn docs(analysis: &Analysis, uri: &str) -> Vec<Doc> {
    analysis.model(uri).map(of).unwrap_or_default()
}

/// The documentation of one file.
pub fn of(model: &DocumentModel) -> Vec<Doc> {
    if let Some(document) = &model.document {
        if document.format != "markdown" {
            return vec![];
        }
        return vec![Doc {
            path: String::new(),
            start: 0,
            end: crate::syntax::utf16_len(&model.source.text),
            html: markdown::html(&model.source.text),
        }];
    }
    let tokens = &model.tokens;
    let mut out = vec![];
    for (i, t) in tokens.iter().enumerate() {
        let after_doc = i > 0 && tokens[i - 1].text == "doc";
        let text = match foreign::parts(t) {
            Some(("markdown", body)) => Some(body.to_owned()),
            Some(_) => None,
            None if after_doc && parser::doc_text(t) => render::text_of(t),
            None => None,
        };
        let Some(text) = text else { continue };
        out.push(Doc {
            path: holder(model, t),
            start: t.start,
            end: t.end,
            html: markdown::html(&text),
        });
    }
    out
}

/// The path of the declaration a token is the value of, or else of the
/// innermost block it is written in.
fn holder(model: &DocumentModel, t: &Token) -> String {
    if let Some(d) = model
        .declarations
        .iter()
        .find(|d| d.value.iter().flatten().any(|v| v.start == t.start))
    {
        return d.path.join(".");
    }
    model
        .regions
        .iter()
        .filter(|r| r.start <= t.start && t.end <= r.end)
        .max_by_key(|r| (r.scope.len(), r.start))
        .map(|r| r.scope.join("."))
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Source;
    use crate::parser::parse_source;

    fn docs_of(uri: &str, text: &str) -> Vec<Doc> {
        of(&parse_source(Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }))
    }

    #[test]
    fn every_doc_text_and_markdown_text_in_order_with_its_place() {
        let text = "doc \"# Shop\"\nnamespace Orders {\n    doc \"\"\"\n        Orders are *paid* first.\n    \"\"\"\n    notes = markdown\"- one\"\n    doc markdown\"`code`\"\n    other = json\"{}\"\n}\n";
        let found = docs_of("file:///a.axiom", text);
        let seen: Vec<_> = found
            .iter()
            .map(|d| (d.path.as_str(), d.html.as_str()))
            .collect();
        assert_eq!(
            seen,
            [
                ("", "<h1>Shop</h1>\n"),
                ("Orders", "<p>Orders are <em>paid</em> first.</p>\n"),
                ("Orders.notes", "<ul>\n<li>one</li>\n</ul>\n"),
                ("Orders", "<p><code>code</code></p>\n"),
            ]
        );
        let at = found[0].start;
        assert_eq!(&text[at..found[0].end], "\"# Shop\"");
    }

    #[test]
    fn a_markdown_file_is_one_text() {
        let found = docs_of("file:///guide.md", "# Guide\n\nRead **this**.\n");
        assert_eq!(found.len(), 1);
        assert_eq!(
            found[0].html,
            "<h1>Guide</h1>\n<p>Read <strong>this</strong>.</p>\n"
        );
        assert!(docs_of("file:///page.mdx", "# Page").is_empty());
    }
}
