//! Markdown, written out as HTML.
//!
//! The core reads Markdown itself, so the command line, the editor in the
//! browser and the VS Code extension write the same HTML for the same text,
//! and nothing is fetched or run for it. It reads a part of CommonMark and of
//! GitHub's tables, the part documentation is written in:
//!
//! - headings with `#`, paragraphs, a hard break by two spaces or `\` at the
//!   end of a line, a line of `---`, `***` or `___`;
//! - lists with `-`, `*`, `+` or `1.`, nested by indenting, tight or loose;
//! - quotes with `>`, code between fences of ``` or `~~~`, tables with `|`;
//! - `*emphasis*`, `**strong**`, `~~struck~~`, `` `code` ``, `[links](url)`,
//!   `<https://…>`, and escapes with `\`.
//!
//! What it does not read is shown as it is written: HTML in the text is text,
//! a heading underlined with `===` is a paragraph, a block indented by four
//! spaces is no code. An image is a link to its picture with its alt text,
//! so that showing a text never loads anything. A link goes only to `http`,
//! `https`, `mailto`, a place in the page or a relative path; any other is
//! shown without its address.

use crate::markdown_reader::{markdown, Open, Storage, Terminal};
use std::borrow::Cow;
use std::cell::{Cell, RefCell};

struct Effects;
impl Storage for Effects {}
impl Terminal for Effects {}

// Borrow the original until a paragraph needs joining or an escape
// needs removing. Each invocation owns its row windows and output.
struct Document<'a> {
    bytes: RefCell<Cow<'a, [u8]>>,
    rows: RefCell<Vec<(i64, i64)>>,
    output: RefCell<Vec<u8>>,
    remaining: Cell<i64>,
}

impl Open for Document<'_> {
    fn md_at<E: Storage>(&self, p: i64, _: &mut E) -> i64 {
        self.bytes
            .borrow()
            .get(p as usize)
            .map_or(-1, |&b| b.into())
    }
    fn md_change<E: Storage>(&self, p: i64, c: i64, _: &mut E) -> i64 {
        self.bytes.borrow_mut().to_mut()[p as usize] = c as u8;
        0
    }
    fn md_alpha(&self, code: i64) -> bool {
        use crate::syntax::{member, UNICODE};
        member(&UNICODE.alphabetic, code) || member(&UNICODE.numbers, code)
    }
    fn md_start<E: Storage>(&self, row: i64, _: &mut E) -> i64 {
        self.rows.borrow()[row as usize].0
    }
    fn md_end<E: Storage>(&self, row: i64, _: &mut E) -> i64 {
        self.rows.borrow()[row as usize].1
    }
    fn md_window<E: Storage>(&self, row: i64, first: i64, end: i64, _: &mut E) -> i64 {
        let mut rows = self.rows.borrow_mut();
        if row as usize == rows.len() {
            rows.push((first, end));
        } else {
            rows[row as usize] = (first, end);
        }
        0
    }
    fn md_trim_spaces<E: Storage>(&self, _: i64, _: &mut E) -> i64 {
        let mut out = self.output.borrow_mut();
        let end = out.len();
        while out.last() == Some(&b' ') {
            out.pop();
        }
        (end - out.len()) as i64
    }
    fn md_reserve<E: Storage>(&self, cells: i64, _: &mut E) -> bool {
        if !(0..=self.remaining.get()).contains(&cells) {
            return false;
        }
        self.remaining.set(self.remaining.get() - cells);
        true
    }
    fn md_text<E: Terminal + Storage>(&self, value: String, _: &mut E) -> i64 {
        self.output.borrow_mut().extend_from_slice(value.as_bytes());
        0
    }
    fn md_send<E: Terminal + Storage>(&self, c: i64, _: &mut E) -> i64 {
        let mut out = self.output.borrow_mut();
        if c == -1 && out.last() == Some(&b'\n') {
            out.pop();
        } else if let Ok(byte) = u8::try_from(c) {
            out.push(byte);
        }
        0
    }
}

pub fn html(text: &str) -> String {
    let document = Document {
        bytes: RefCell::new(Cow::Borrowed(text.as_bytes())),
        rows: RefCell::default(),
        output: RefCell::new(Vec::with_capacity(text.len())),
        remaining: Cell::new(256 * 1024),
    };
    markdown(text.len() as i64, &mut Effects, &document);
    String::from_utf8(document.output.into_inner()).expect("Markdown preserves UTF-8")
}

#[cfg(test)]
mod tests {
    use super::html;

    #[test]
    fn blocks_of_documentation() {
        let text = "# Title\n\nA *short* **text** with `code`.\n\n- one\n- two\n  - deeper\n\n1. first\n2. second\n\n> quoted\n\n---\n\n```rust\nfn main() {}\n```\n";
        assert_eq!(
            html(text),
            "<h1>Title</h1>\n\
             <p>A <em>short</em> <strong>text</strong> with <code>code</code>.</p>\n\
             <ul>\n<li>one</li>\n<li>two\n<ul>\n<li>deeper</li>\n</ul></li>\n</ul>\n\
             <ol>\n<li>first</li>\n<li>second</li>\n</ol>\n\
             <blockquote>\n<p>quoted</p>\n</blockquote>\n\
             <hr>\n\
             <pre><code class=\"language-rust\">fn main() {}\n</code></pre>\n"
        );
    }

    #[test]
    fn indented_as_a_whole_is_read_without_it() {
        assert_eq!(
            html("\n        ## Goal\n        Check *every* file.\n    "),
            "<h2>Goal</h2>\n<p>Check <em>every</em> file.</p>\n"
        );
    }

    #[test]
    fn loose_lists_and_ordered_starts() {
        assert_eq!(
            html("3. a\n\n4. b\n"),
            "<ol start=\"3\">\n<li><p>a</p>\n</li>\n<li><p>b</p>\n</li>\n</ol>\n"
        );
    }

    #[test]
    fn tables() {
        assert_eq!(
            html("| Name | Count |\n|:--|--:|\n| a | 1 |\n| `b\\|c` | 2 |\n"),
            "<table>\n<thead>\n<tr><th style=\"text-align: left\">Name</th><th style=\"text-align: right\">Count</th></tr>\n</thead>\n<tbody>\n\
             <tr><td style=\"text-align: left\">a</td><td style=\"text-align: right\">1</td></tr>\n\
             <tr><td style=\"text-align: left\"><code>b\\|c</code></td><td style=\"text-align: right\">2</td></tr>\n</tbody>\n</table>\n"
        );
    }

    #[test]
    fn links_go_only_where_they_may() {
        assert_eq!(
            html("[site](https://example.com \"Example\") [here](#goal) [doc](./guide.md) <https://a.test/x>"),
            "<p><a href=\"https://example.com\" title=\"Example\" rel=\"noopener noreferrer\">site</a> \
             <a href=\"#goal\">here</a> <a href=\"./guide.md\">doc</a> \
             <a href=\"https://a.test/x\" rel=\"noopener noreferrer\">https://a.test/x</a></p>\n"
        );
        assert_eq!(
            html("[click](javascript:alert(1)) [x](JavaScript:void) ![pic](data:image/png;base64,AAAA)"),
            "<p>click x pic</p>\n"
        );
        // An image loads nothing: it is a link to its picture.
        assert_eq!(
            html("![a cat](cat.png)"),
            "<p><a href=\"cat.png\" class=\"image\">a cat</a></p>\n"
        );
    }

    #[test]
    fn html_in_the_text_is_text() {
        assert_eq!(
            html("<script>alert(1)</script> & <b onclick=\"x\">b</b>"),
            "<p>&lt;script&gt;alert(1)&lt;/script&gt; &amp; &lt;b onclick=&quot;x&quot;&gt;b&lt;/b&gt;</p>\n"
        );
        assert_eq!(
            html("```\n<img src=x onerror=y>\n```"),
            "<pre><code>&lt;img src=x onerror=y&gt;\n</code></pre>\n"
        );
        assert_eq!(
            html("[<i>](https://a.test)"),
            "<p><a href=\"https://a.test\" rel=\"noopener noreferrer\">&lt;i&gt;</a></p>\n"
        );
    }

    #[test]
    fn marks_inside_words_and_escapes() {
        assert_eq!(
            html("snake_case_name and *a **b** c* and \\*not\\* and ~~gone~~"),
            "<p>snake_case_name and <em>a <strong>b</strong> c</em> and *not* and <del>gone</del></p>\n"
        );
        assert_eq!(
            html("line one  \nline two\\\nthree"),
            "<p>line one<br>\nline two<br>\nthree</p>\n"
        );
        assert_eq!(html("a * b * c"), "<p>a * b * c</p>\n");
    }

    #[test]
    fn alphabetic_marks_and_numbers_keep_underscores_inside_words() {
        assert_eq!(
            html("\u{0345}_x_ Ⅲ_y_ _z_"),
            "<p>\u{0345}_x_ Ⅲ_y_ <em>z</em></p>\n"
        );
    }

    #[test]
    fn indentation_does_not_split_multibyte_space() {
        assert_eq!(html("- a\n\u{3000}b"), "<ul>\n<li>a\nb</li>\n</ul>\n");
        assert_eq!(
            html("  ~~~\n\u{3000}x\n~~~"),
            "<pre><code>x\n</code></pre>\n"
        );
    }

    #[test]
    fn table_padding_has_a_document_budget() {
        let text = format!(
            "{}\n{}\n{}",
            "a|".repeat(513),
            "-|".repeat(513),
            "x\n".repeat(512)
        );
        let rendered = html(&text);
        assert!(!rendered.contains("<table>"));
        assert!(rendered.len() < text.len() * 2);
    }

    #[test]
    fn deep_and_large_texts_stay_bounded() {
        let deep = ">".repeat(200) + " x";
        assert!(html(&deep).contains("x"));
        let nested = "*".repeat(5000);
        assert_eq!(html(&nested), "<hr>\n");
        let brackets = "[".repeat(5000);
        assert!(html(&brackets).starts_with("<p>[[["));
        let large = "a".repeat(256 * 1024 + 1);
        assert!(html(&large).starts_with("<pre><code>"));
    }
}
