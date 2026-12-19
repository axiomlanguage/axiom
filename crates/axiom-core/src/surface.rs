//! One tree, several surfaces. See docs/surfaces.md for the grammar.
//!
//! The tree keeps every statement, comment and blank line of a file. It is
//! built from the stored form, which is exactly what `format_source` produces,
//! so printing a tree as `braces` gives formatted text by construction. The
//! `lines` surface shows the same tree with no closing marks: a block's head is
//! a plain line, and `at <path>` says where the following lines continue.
//!
//! A text in `lines` is turned into a tree by building the braces text it
//! stands for and reading that through the formatter, so both surfaces share
//! one normal form. All offsets and widths are UTF-16 code units, like every
//! other position the core reports.
use crate::format::format_source;
use crate::model::{Finding, Token};
use crate::surface_plan::{self as plan, IndentEvent, Storage, SurfaceForm};
use crate::syntax::SourceEffects;
use crate::syntax::{is_draft, tokenize, utf16_len, Lexed};
use serde::{Deserialize, Serialize};
use std::cell::RefCell;
use std::collections::HashMap;

const INDENT: &str = "    ";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Surface {
    /// The stored form: blocks in braces, four spaces per level.
    Braces,
    /// The stream form: every line complete, `at <path>` moves the cursor.
    Lines,
    /// Nested bodies marked by a terminal colon (or a function’s terminal equals).
    Indent,
}

impl Surface {
    pub fn from_name(name: &str) -> Option<Self> {
        match name {
            "braces" => Some(Self::Braces),
            "lines" => Some(Self::Lines),
            "indent" => Some(Self::Indent),
            _ => None,
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Self::Braces => "braces",
            Self::Lines => "lines",
            Self::Indent => "indent",
        }
    }
}

axiom_records!(surface);

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Item {
    Blank,
    /// Anything that is not a block of the canonical shape: a declaration, a
    /// comment, a one-line block `{}`, or a multi-line statement such as a
    /// text block or a list that spans lines.
    Statement {
        lines: Vec<Line>,
    },
    /// `head {`, the children one level deeper, and `}` alone on its line.
    Block {
        head: String,
        children: Vec<Item>,
    },
}

/// A text read in a surface: its tree, its stored form, and for every stored
/// line where it came from in the text that was read (`None` for blank lines
/// the formatter added or for a closing brace).
#[derive(Clone, Debug)]
pub struct Parsed {
    pub tree: Tree,
    pub stored: String,
    pub map: Vec<Option<Shown>>,
}

impl SurfaceError {
    fn new(start: usize, end: usize, code: &str, message: impl Into<String>) -> Self {
        Self {
            start,
            end,
            code: code.into(),
            message: message.into(),
        }
    }
    pub fn finding(&self) -> Finding {
        Finding {
            start: self.start,
            end: self.end,
            code: self.code.clone(),
            message: self.message.clone(),
            severity: "error".into(),
        }
    }
}

impl std::fmt::Display for SurfaceError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} [{}]", self.message, self.code)
    }
}

/// Reads `text` in `surface`.
pub fn parse(surface: Surface, text: &str) -> Result<Parsed, SurfaceError> {
    match surface {
        Surface::Braces => parse_braces(text),
        Surface::Lines => parse_lines(text),
        Surface::Indent => parse_indent(text),
    }
}

/// Prints `tree` in `surface`.
pub fn print(surface: Surface, tree: &Tree) -> String {
    let form = match surface {
        Surface::Braces => SurfaceForm::Braces,
        Surface::Lines => SurfaceForm::Lines,
        Surface::Indent => SurfaceForm::Indent,
    };
    let mut out = String::new();
    write_items(&tree.items, form, 0, &mut out);
    if surface == Surface::Lines {
        write_sections(&tree.items, &mut Vec::new(), &mut out);
    }
    out
}

fn write_items(items: &[Item], form: SurfaceForm, depth: usize, out: &mut String) {
    let prefix = INDENT.repeat(depth);
    let stream = form == SurfaceForm::Lines;
    let nested = form == SurfaceForm::Indent;
    for item in items {
        match item {
            Item::Blank => out.push('\n'),
            Item::Statement { lines } => {
                for (i, line) in lines.iter().enumerate() {
                    let text = &line.text;
                    if !line.verbatim && !text.is_empty() {
                        out.push_str(&prefix);
                    }
                    if i == 0
                        && plan::line_escape(
                            form,
                            text.starts_with('\\'),
                            stream && starts_with_at(text),
                            nested && lines.len() == 1 && indent_mark(text).is_some(),
                        )
                    {
                        out.push('\\');
                    }
                    out.push_str(text);
                    out.push('\n');
                }
            }
            Item::Block { head, children } => {
                let block = plan::block_plan(
                    form,
                    nested && children.iter().all(|c| matches!(c, Item::Blank)),
                    nested && indent_mark(head) == Some("="),
                );
                out.push_str(&prefix);
                if stream
                    && plan::line_escape(form, head.starts_with('\\'), starts_with_at(head), false)
                {
                    out.push('\\');
                }
                out.push_str(head);
                out.push_str(&block.suffix);
                out.push('\n');
                if block.descend {
                    write_items(children, form, depth + 1, out);
                }
                if block.close {
                    out.push_str(&prefix);
                    out.push_str("}\n");
                }
            }
        }
    }
}

fn write_sections(items: &[Item], path: &mut Vec<String>, out: &mut String) {
    for (item, name) in items.iter().zip(segments(items)) {
        if let Item::Block { children, .. } = item {
            path.push(name);
            if !out.is_empty() {
                out.push('\n');
            }
            out.push_str("at ");
            out.push_str(&path.join("."));
            out.push('\n');
            write_items(children, SurfaceForm::Lines, 0, out);
            write_sections(children, path, out);
            path.pop();
        }
    }
}

pub fn print_braces(tree: &Tree) -> String {
    print(Surface::Braces, tree)
}
pub fn print_lines(tree: &Tree) -> String {
    print(Surface::Lines, tree)
}

pub fn translate(from: Surface, text: &str, to: Surface) -> Result<Translation, SurfaceError> {
    let parsed = parse(from, text)?;
    let (target, target_map) = show(to, &parsed);
    Ok(Translation {
        stored: parsed.stored,
        map: parsed.map,
        target,
        target_map,
    })
}

/// The text of a parsed tree in `surface` and where each stored line is in it.
pub fn show(surface: Surface, parsed: &Parsed) -> (String, Vec<Option<Shown>>) {
    match surface {
        Surface::Braces => {
            let map = parsed
                .stored
                .split('\n')
                .enumerate()
                .map(|(line, text)| {
                    let indent = utf16_len(&text[..text.len() - trim_indent(text).len()]);
                    Some(Shown {
                        line,
                        stored_indent: indent,
                        shown_indent: indent,
                    })
                })
                .collect();
            (parsed.stored.clone(), map)
        }
        Surface::Lines | Surface::Indent => {
            let text = print(surface, &parsed.tree);
            // Reading the printed text back gives the same tree (tested), and
            // reading is what knows where every stored line went.
            let map = parse(surface, &text).map(|p| p.map).unwrap_or_default();
            (text, map)
        }
    }
}

fn trim_indent(text: &str) -> &str {
    text.trim_start_matches([' ', '\t'])
}

fn delta(token: &Token) -> i32 {
    if token.kind != "symbol" {
        return 0;
    }
    match token.text.as_str() {
        "{" | "[" | "(" => 1,
        "}" | "]" | ")" => -1,
        _ => 0,
    }
}

/// A physical line and what the lexer knows about it.
struct Phys<'a> {
    text: &'a str,
    /// UTF-16 offset of the first character.
    start: usize,
    /// Begins inside a string or block comment opened on an earlier line.
    starts_inside: bool,
    /// Its line break is inside a string or block comment.
    ends_inside: bool,
    /// Indices of the tokens that start on this line.
    tokens: Vec<usize>,
    /// A comment starts on this line.
    comment: bool,
}

impl Phys<'_> {
    fn blank(&self) -> bool {
        !self.starts_inside
            && trim_indent(self.text)
                .trim_end_matches([' ', '\t'])
                .is_empty()
    }
}

fn physical<'a>(text: &'a str, lexed: &Lexed) -> Vec<Phys<'a>> {
    let mut protected: Vec<(usize, usize)> = lexed
        .tokens
        .iter()
        .filter(|t| ["string", "foreign"].contains(&t.kind.as_str()))
        .map(|t| (t.start, t.end))
        .chain(lexed.comments.iter().map(|c| (c.start, c.end)))
        .collect();
    protected.sort_unstable();
    let inside = |offset: usize| {
        let i = protected.partition_point(|(s, _)| *s < offset);
        i > 0 && offset < protected[i - 1].1
    };
    let mut lines = Vec::new();
    let mut offset = 0;
    for part in text.split('\n') {
        let end = offset + utf16_len(part);
        lines.push(Phys {
            text: part,
            start: offset,
            starts_inside: inside(offset),
            ends_inside: inside(end),
            tokens: Vec::new(),
            comment: false,
        });
        offset = end + 1;
    }
    let line_of = |offset: usize, lines: &[Phys]| lines.partition_point(|l| l.start <= offset) - 1;
    for (index, token) in lexed.tokens.iter().enumerate() {
        if token.kind != "newline" {
            let line = line_of(token.start, &lines);
            lines[line].tokens.push(index);
        }
    }
    for comment in &lexed.comments {
        let line = line_of(comment.start, &lines);
        lines[line].comment = true;
    }
    lines
}

/// The last line of the statement that starts at line `i`.
fn statement_end(lines: &[Phys], lexed: &Lexed, i: usize, limit: usize) -> usize {
    let mut depth = 0;
    for (j, line) in lines.iter().enumerate().take(limit).skip(i) {
        depth += line
            .tokens
            .iter()
            .map(|t| delta(&lexed.tokens[*t]))
            .sum::<i32>();
        if depth <= 0 && !line.ends_inside {
            return j;
        }
    }
    limit.saturating_sub(1).max(i)
}

/// For a line that opens a block of the canonical shape: its head and the line
/// of the closing brace.
fn block_at<'a>(
    lines: &[Phys<'a>],
    lexed: &Lexed,
    i: usize,
    limit: usize,
) -> Option<(&'a str, usize)> {
    let line = &lines[i];
    let (&last, head_tokens) = line.tokens.split_last()?;
    let open = &lexed.tokens[last];
    if open.kind != "symbol" || open.text != "{" || line.comment || line.ends_inside {
        return None;
    }
    let content = trim_indent(line.text);
    let head = content.strip_suffix(" {")?;
    if head.is_empty() || head.ends_with([' ', '\t']) {
        return None;
    }
    let mut depth = 0;
    for t in head_tokens {
        depth += delta(&lexed.tokens[*t]);
        if depth < 0 {
            return None;
        }
    }
    if depth != 0 {
        return None;
    }
    let close = *lexed.pairs.get(&last)?;
    let c = lines.partition_point(|l| l.start <= lexed.tokens[close].start) - 1;
    let closing = &lines[c];
    (c > i
        && c < limit
        && closing.tokens == [close]
        && !closing.comment
        && !closing.starts_inside
        && trim_indent(closing.text) == "}")
        .then_some((head, c))
}

/// Builds the items of lines `a..b` of a formatted text at block depth `depth`.
fn build(lines: &[Phys], lexed: &Lexed, a: usize, b: usize, depth: usize) -> Vec<Item> {
    let base = INDENT.repeat(depth);
    let mut items = Vec::new();
    let mut i = a;
    while i < b {
        if lines[i].blank() {
            items.push(Item::Blank);
            i += 1;
            continue;
        }
        if let Some((head, close)) = block_at(lines, lexed, i, b) {
            items.push(Item::Block {
                head: head.to_string(),
                children: build(lines, lexed, i + 1, close, depth + 1),
            });
            i = close + 1;
            continue;
        }
        let end = statement_end(lines, lexed, i, b);
        let statement = (i..=end)
            .map(|j| {
                let line = &lines[j];
                if j > i && line.starts_inside {
                    Line {
                        text: line.text.to_string(),
                        verbatim: true,
                    }
                } else {
                    Line {
                        text: line
                            .text
                            .strip_prefix(&base)
                            .unwrap_or(line.text)
                            .to_string(),
                        verbatim: false,
                    }
                }
            })
            .collect();
        items.push(Item::Statement { lines: statement });
        i = end + 1;
    }
    items
}

fn first_error(text: &str, lexed: &Lexed) -> Option<SurfaceError> {
    if let Some(offset) = text.find('\r') {
        let start = utf16_len(&text[..offset]);
        return Some(SurfaceError::new(
            start,
            start + 1,
            "carriage-return",
            "Carriage returns are not read yet; save the file with LF line ends.",
        ));
    }
    lexed
        .findings
        .iter()
        .filter(|f| {
            matches!(
                f.code.as_str(),
                "open-comment" | "open-string" | "open-bracket" | "unexpected-close"
            )
        })
        .min_by_key(|f| f.start)
        .map(|f| SurfaceError::new(f.start, f.end, &f.code, f.message.clone()))
}

/// Reads the stored form or any text that formats to it.
pub fn parse_braces(text: &str) -> Result<Parsed, SurfaceError> {
    if is_draft(text, true) {
        let end = utf16_len(text.split('\n').next().unwrap_or(""));
        return Err(SurfaceError::new(
            0,
            end,
            "draft",
            "@draft files are not translated: they may use syntax the language does not have yet.",
        ));
    }
    let lexed = tokenize(text);
    if let Some(error) = first_error(text, &lexed) {
        return Err(error);
    }
    let stored =
        format_source(text).map_err(|e| SurfaceError::new(0, 0, "format", e.to_string()))?;
    let stored_lexed = tokenize(&stored);
    let stored_lines = physical(&stored, &stored_lexed);
    let count = if stored.is_empty() {
        0
    } else {
        stored_lines.len() - 1 // the text ends with a line break
    };
    let tree = Tree {
        items: build(&stored_lines, &stored_lexed, 0, count, 0),
    };
    let lines = physical(text, &lexed);
    let origins: Vec<Option<(usize, usize)>> = lines
        .iter()
        .enumerate()
        .map(|(n, l)| {
            let column = if l.starts_inside {
                0
            } else {
                utf16_len(&l.text[..l.text.len() - trim_indent(l.text).len()])
            };
            Some((n, column))
        })
        .collect();
    let map = pair(&lines, &stored_lines, &origins);
    Ok(Parsed { tree, stored, map })
}

/// Pairs the lines the formatter keeps: every line that continues a string or
/// comment and every line that is not blank, in order.
fn pair(raw: &[Phys], stored: &[Phys], origins: &[Option<(usize, usize)>]) -> Vec<Option<Shown>> {
    let kept = |l: &Phys| l.starts_inside || !l.blank();
    let mut raw_kept = raw
        .iter()
        .enumerate()
        .filter(|(_, l)| kept(l))
        .map(|(n, _)| n);
    stored
        .iter()
        .map(|line| {
            if !kept(line) {
                return None;
            }
            let (shown, column) = origins.get(raw_kept.next()?).copied().flatten()?;
            let stored_indent = if line.starts_inside {
                0
            } else {
                utf16_len(&line.text[..line.text.len() - trim_indent(line.text).len()])
            };
            Some(Shown {
                line: shown,
                stored_indent,
                shown_indent: column,
            })
        })
        .collect()
}

fn significant(text: &str) -> Vec<Token> {
    tokenize(text)
        .tokens
        .into_iter()
        .filter(|t| t.kind != "newline")
        .collect()
}

fn simple_string(token: &Token) -> bool {
    let text = token.text.as_str();
    token.kind == "string"
        && text.len() >= 2
        && !text.starts_with("\"\"\"")
        && !text.starts_with("'''")
        && !text.contains('\n')
        && text.ends_with(&text[..1])
        && token.content_end.is_some_and(|end| end < token.end)
}

/// The name a cursor uses for a statement or block head, from its first line.
pub fn name_of(first_line: &str) -> Option<String> {
    let tokens = significant(first_line);
    if tokens.len() >= 2
        && tokens[0].kind == "id"
        && (tokens[1].text == ":" || tokens[1].text == "=")
    {
        return Some(tokens[0].text.clone());
    }
    let leading = tokens
        .iter()
        .take_while(|t| t.kind == "id" || simple_string(t))
        .count();
    // The state that is can stand without a name: `now Editor` is named `now`,
    // as in the model, and not like the type it is a state of.
    let after = crate::structure::path_end(&tokens, 1);
    let rest = tokens.get(after).map(|t| t.text.as_str());
    if leading == 2
        && tokens[0].text == "now"
        && tokens[1].kind == "id"
        && [None, Some("{")].contains(&rest)
    {
        return Some("now".into());
    }
    leading.checked_sub(1).map(|last| tokens[last].text.clone())
}

fn starts_with_at(text: &str) -> bool {
    significant(text)
        .first()
        .is_some_and(|t| t.start == 0 && t.kind == "id" && t.text == "at")
}

fn item_name(item: &Item) -> Option<String> {
    match item {
        Item::Blank => None,
        Item::Statement { lines } => name_of(&lines[0].text),
        Item::Block { head, .. } => name_of(head),
    }
}

/// The path segment of `items[k]`: its name when no sibling has the same name,
/// otherwise its position among the siblings that are not blank.
fn segments(items: &[Item]) -> Vec<String> {
    let names: Vec<Option<String>> = items.iter().map(item_name).collect();
    let mut counts: HashMap<&str, usize> = HashMap::new();
    for name in names.iter().flatten() {
        *counts.entry(name).or_default() += 1;
    }
    let mut position = 0;
    names
        .iter()
        .zip(items)
        .map(|(name, item)| {
            if !matches!(item, Item::Blank) {
                position += 1;
            }
            match name {
                Some(name) if counts[name.as_str()] == 1 => name.clone(),
                _ => format!("#{position}"),
            }
        })
        .collect()
}

/// A tree while a `lines` text is read; every line remembers where it came from.
enum Raw {
    Blank,
    Statement {
        lines: Vec<(Line, usize, usize)>,
        /// One line without comments: a cursor may turn it into a block.
        opens: bool,
    },
    Block {
        head: String,
        origin: (usize, usize),
        children: Vec<Raw>,
    },
}

impl Raw {
    fn name(&self) -> Option<String> {
        match self {
            Raw::Blank => None,
            Raw::Statement { lines, .. } => name_of(&lines[0].0.text),
            Raw::Block { head, .. } => name_of(head),
        }
    }
}

enum Segment {
    Name(String),
    Position(usize),
}

fn cursor_path(lexed: &Lexed, tokens: &[usize]) -> Option<Vec<Segment>> {
    let mut path = Vec::new();
    let mut rest = tokens.iter().map(|t| &lexed.tokens[*t]).skip(1).peekable();
    if rest.peek().is_none() {
        return Some(path);
    }
    loop {
        let token = rest.next()?;
        if token.kind == "id" || simple_string(token) {
            path.push(Segment::Name(token.text.clone()));
        } else if token.text == "#" {
            let number = rest.next()?;
            if number.kind != "number" || !number.text.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let position: usize = number.text.parse().ok()?;
            if position == 0 {
                return None;
            }
            path.push(Segment::Position(position));
        } else {
            return None;
        }
        match rest.next() {
            None => return Some(path),
            Some(t) if t.text == "." => continue,
            Some(_) => return None,
        }
    }
}

fn describe(path: &[Segment]) -> String {
    if path.is_empty() {
        return "the top of the file".into();
    }
    path.iter()
        .map(|s| match s {
            Segment::Name(n) => n.clone(),
            Segment::Position(p) => format!("#{p}"),
        })
        .collect::<Vec<_>>()
        .join(".")
}

/// Finds the container a cursor names and returns the index path to it.
fn resolve(root: &mut [Raw], path: &[Segment]) -> Result<Vec<usize>, String> {
    let mut indices = Vec::new();
    let mut items: &mut [Raw] = root;
    for (depth, segment) in path.iter().enumerate() {
        use plan::CursorItem::*;
        let wanted = match segment {
            Segment::Name(_) => 0,
            Segment::Position(n) => i64::try_from(*n).unwrap_or(i64::MAX),
        };
        let candidates = items
            .iter()
            .map(|item| match (item, segment) {
                (Raw::Blank, _) => SkipItem,
                (_, Segment::Name(name)) if item.name().as_ref() == Some(name) => NamedItem,
                _ => OtherItem,
            })
            .collect();
        let choice = plan::select_cursor(candidates, wanted);
        if choice.index < 0 || choice.duplicate_at != 0 {
            let suggestion = if choice.duplicate_at == 0 {
                String::new()
            } else {
                choice.duplicate_at.to_string()
            };
            return Err(plan::cursor_failure(
                describe(&path[depth..=depth]),
                describe(&path[..depth]),
                suggestion,
            ));
        }
        let index = choice.index as usize;
        let item = &mut items[index];
        if let Raw::Statement { lines, opens } = item {
            if !*opens {
                return Err(format!(
                    "{} cannot hold lines: only a one-line statement without a comment can.",
                    describe(&path[..=depth])
                ));
            }
            let (line, row, column) = lines.remove(0);
            *item = Raw::Block {
                head: line.text.trim_end_matches([' ', '\t']).to_string(),
                origin: (row, column),
                children: Vec::new(),
            };
        }
        let Raw::Block { children, .. } = item else {
            unreachable!("a statement was turned into a block above")
        };
        indices.push(index);
        items = children;
    }
    Ok(indices)
}

fn container<'a>(root: &'a mut Vec<Raw>, indices: &[usize]) -> &'a mut Vec<Raw> {
    let mut items = root;
    for index in indices {
        let Raw::Block { children, .. } = &mut items[*index] else {
            unreachable!("cursor paths only name blocks")
        };
        items = children;
    }
    items
}

/// Reads a text in the `lines` surface.
pub fn parse_lines(text: &str) -> Result<Parsed, SurfaceError> {
    let lexed = tokenize(text);
    if let Some(error) = first_error(text, &lexed) {
        return Err(error);
    }
    let lines = physical(text, &lexed);
    let mut root: Vec<Raw> = Vec::new();
    let mut cursor: Vec<usize> = Vec::new();
    let mut i = 0;
    while i < lines.len() {
        let line = &lines[i];
        if line.blank() {
            container(&mut root, &cursor).push(Raw::Blank);
            i += 1;
            continue;
        }
        let end = statement_end(&lines, &lexed, i, lines.len());
        let content = trim_indent(line.text);
        let indent = utf16_len(&line.text[..line.text.len() - content.len()]);
        let escaped = content.starts_with('\\');
        if !escaped && starts_with_at(content) {
            let at = &lexed.tokens[line.tokens[0]];
            let line_end = line.start + utf16_len(line.text);
            let path = (end == i && !line.comment)
                .then(|| cursor_path(&lexed, &line.tokens))
                .flatten()
                .ok_or_else(|| {
                    SurfaceError::new(
                        at.start,
                        line_end,
                        "cursor",
                        "A cursor is `at` and a path such as `Axiom.Core`, `\"shop\".\"web\"` or `#2`, alone on its line. A statement that starts with `at` is written `\\at`.",
                    )
                })?;
            // Blank lines directly before a cursor only separate sections.
            let items = container(&mut root, &cursor);
            while matches!(items.last(), Some(Raw::Blank)) {
                items.pop();
            }
            cursor = resolve(&mut root, &path).map_err(|message| {
                SurfaceError::new(at.start, line_end, "cursor-target", message)
            })?;
            i = end + 1;
            continue;
        }
        let mut statement = Vec::new();
        for (j, physical) in lines.iter().enumerate().take(end + 1).skip(i) {
            if j > i && physical.starts_inside {
                statement.push((
                    Line {
                        text: physical.text.to_string(),
                        verbatim: true,
                    },
                    j,
                    0,
                ));
            } else {
                let mut content = trim_indent(physical.text);
                let mut column = utf16_len(&physical.text[..physical.text.len() - content.len()]);
                if j == i && escaped {
                    content = &content[1..];
                    column += 1;
                }
                statement.push((
                    Line {
                        text: content.to_string(),
                        verbatim: false,
                    },
                    j,
                    column,
                ));
            }
        }
        let opens = end == i && !line.comment && !line.ends_inside;
        let _ = indent;
        container(&mut root, &cursor).push(Raw::Statement {
            lines: statement,
            opens,
        });
        i = end + 1;
    }
    // The braces text these lines stand for, with the origin of every line.
    fn emit(
        items: &[Raw],
        depth: usize,
        out: &mut String,
        origins: &mut Vec<Option<(usize, usize)>>,
    ) {
        for item in items {
            match item {
                Raw::Blank => {
                    out.push('\n');
                    origins.push(None);
                }
                Raw::Statement { lines, .. } => {
                    for (line, row, column) in lines {
                        if !line.verbatim {
                            out.push_str(&INDENT.repeat(depth));
                        }
                        out.push_str(&line.text);
                        out.push('\n');
                        origins.push(Some((*row, *column)));
                    }
                }
                Raw::Block {
                    head,
                    origin,
                    children,
                } => {
                    out.push_str(&INDENT.repeat(depth));
                    out.push_str(head);
                    out.push_str(" {\n");
                    origins.push(Some(*origin));
                    emit(children, depth + 1, out, origins);
                    out.push_str(&INDENT.repeat(depth));
                    out.push_str("}\n");
                    origins.push(Some(*origin));
                }
            }
        }
    }
    let mut raw = String::new();
    let mut origins = Vec::new();
    emit(&root, 0, &mut raw, &mut origins);
    read_emitted(&raw, &lines, &origins)
}

fn read_emitted(
    raw: &str,
    lines: &[Phys],
    origins: &[Option<(usize, usize)>],
) -> Result<Parsed, SurfaceError> {
    let parsed = parse_braces(raw).map_err(|error| {
        // Point at the line of the text that was read.
        let raw_line = raw
            .encode_utf16()
            .take(error.start)
            .filter(|u| *u == u16::from(b'\n'))
            .count();
        let (row, column) = origins.get(raw_line).copied().flatten().unwrap_or((0, 0));
        let start = lines.get(row).map_or(0, |l| l.start) + column;
        let end = lines
            .get(row)
            .map_or(start, |l| l.start + utf16_len(l.text))
            .max(start);
        SurfaceError::new(start, end, &error.code, error.message)
    })?;
    let raw_lexed = tokenize(raw);
    let raw_lines = physical(raw, &raw_lexed);
    let stored_lexed = tokenize(&parsed.stored);
    let stored_lines = physical(&parsed.stored, &stored_lexed);
    let map = pair(&raw_lines, &stored_lines, origins);
    Ok(Parsed {
        tree: parsed.tree,
        stored: parsed.stored,
        map,
    })
}

#[cfg(test)]
mod tests;

fn indent_mark(text: &str) -> Option<&'static str> {
    let lexed = tokenize(text);
    if !lexed.comments.is_empty() {
        return None;
    }
    let mut tokens = lexed.tokens.iter().filter(|t| t.kind != "newline");
    let tail = tokens.next_back()?;
    tokens.next()?;
    match tail.text.as_str() {
        ":" => Some(":"),
        "=" => Some("="),
        _ => None,
    }
}

// The Axiom pass owns the grammar. Its stack is local to this conversion.
// Keep output events private until every input row has been accepted.
struct Indentation<'a> {
    lines: &'a [Phys<'a>],
    lexed: &'a Lexed,
    events: RefCell<Vec<(IndentEvent, usize, usize, usize)>>,
}

impl Storage for SourceEffects {}
impl plan::Open for Indentation<'_> {
    fn indent_input<E: Storage>(&self, row: i64, _: &mut E) -> plan::IndentInput {
        let i = row as usize;
        let line = &self.lines[i];
        let blank = line.blank();
        let left = trim_indent(line.text);
        let prefix = &line.text[..line.text.len() - left.len()];
        let escaped = left.starts_with('\\');
        let last = if blank {
            i
        } else {
            statement_end(self.lines, self.lexed, i, self.lines.len())
        };
        let marker = if !blank && !escaped && last == i {
            indent_mark(left)
        } else {
            None
        };
        plan::IndentInput {
            blank,
            column: prefix.len() as i64,
            tab: prefix.contains('\t'),
            escaped,
            marker: marker.unwrap_or_default().into(),
            last: last as i64,
        }
    }
    fn indent_emit<E: Storage>(
        &self,
        event: IndentEvent,
        row: i64,
        last: i64,
        depth: i64,
        _: &mut E,
    ) -> i64 {
        self.events
            .borrow_mut()
            .push((event, row as usize, last as usize, depth as usize));
        0
    }
}

fn parse_indent(text: &str) -> Result<Parsed, SurfaceError> {
    if is_draft(text, true) {
        return parse_braces(text);
    }
    let lexed = tokenize(text);
    if let Some(error) = first_error(text, &lexed) {
        return Err(error);
    }
    let lines = physical(text, &lexed);
    let input = Indentation {
        lines: &lines,
        lexed: &lexed,
        events: RefCell::default(),
    };
    let result = plan::read_indent(lines.len() as i64, &mut SourceEffects, &input);
    if !result.message.is_empty() {
        let line = &lines[result.row as usize];
        return Err(SurfaceError::new(
            line.start,
            line.start + utf16_len(line.text),
            "indentation",
            result.message,
        ));
    }
    let mut raw = String::new();
    let mut origins = Vec::new();
    for (event, row, last, depth) in input.events.into_inner() {
        use IndentEvent::*;
        match event {
            CloseBody | BlankLine => {
                if event == CloseBody {
                    raw.push_str(&INDENT.repeat(depth));
                    raw.push('}');
                }
                raw.push('\n');
                origins.push(None);
            }
            OpenBody => {
                let text = lines[row].text;
                let left = trim_indent(text);
                let head = left.trim_end();
                raw.push_str(&INDENT.repeat(depth));
                raw.push_str(head.strip_suffix(':').unwrap_or(head).trim_end());
                raw.push_str(" {\n");
                origins.push(Some((row, text.len() - left.len())));
            }
            CopyRows | UnescapeRows => {
                for (i, part) in lines.iter().enumerate().take(last + 1).skip(row) {
                    let col = if part.starts_inside {
                        0
                    } else {
                        part.text.len() - trim_indent(part.text).len()
                    };
                    let skip = usize::from(event == UnescapeRows && i == row);
                    raw.push_str(&part.text[..col]);
                    raw.push_str(&part.text[col + skip..]);
                    raw.push('\n');
                    origins.push(Some((i, col + skip)));
                }
            }
        }
    }
    read_emitted(&raw, &lines, &origins)
}
