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
use std::cell::{Cell, RefCell};
use std::collections::HashMap;

fn indentation(depth: usize) -> usize {
    plan::indent_width(depth as i64) as usize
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

/// Prints a tree without walking the generated text again.
pub fn print(surface: Surface, tree: &Tree) -> String {
    project(surface, tree, false).0
}

// Borrow spellings in stored order. Axiom chooses the output order,
// indentation, escapes, punctuation and both coordinates of each row.
fn project<'a>(surface: Surface, tree: &'a Tree, mapped: bool) -> (String, Vec<Option<Shown>>) {
    use plan::PrintKind::*;
    let form = match surface {
        Surface::Braces => SurfaceForm::Braces,
        Surface::Lines => SurfaceForm::Lines,
        Surface::Indent => SurfaceForm::Indent,
    };
    let stream = surface == Surface::Lines;
    let nested = surface == Surface::Indent;
    let section = |items: &'a [Item], head: usize| {
        let names = if stream && items.iter().any(|i| matches!(i, Item::Block { .. })) {
            segments(items)
        } else {
            Vec::new()
        };
        (items.iter(), names.into_iter(), head)
    };
    let mut stack = vec![section(&tree.items, 0)];
    let mut rows: Vec<plan::PrintRow> = Vec::new();
    let mut text = Vec::new();
    let mut sections = Vec::new();
    while !stack.is_empty() {
        let depth = stack.len() as i64 - 1;
        let (items, names, opening) = &mut stack[depth as usize];
        let row = plan::print_row(depth, false, true, 0);
        let name = names.next();
        match items.next() {
            None => {
                let head = *opening;
                stack.pop();
                if stack.is_empty() {
                    break;
                }
                rows[head].pair = rows.len() as i64;
                rows.push(plan::PrintRow {
                    kind: EndRow,
                    depth: depth - 1,
                    empty: rows[head].empty,
                    ..row
                });
                text.push("}");
            }
            Some(Item::Blank) => {
                rows.push(row);
                text.push("");
            }
            Some(Item::Statement { lines }) => {
                for (i, line) in lines.iter().enumerate() {
                    let s = line.text.as_str();
                    let extra = (s.len() - trim_indent(s).len()) as i64;
                    rows.push(plan::PrintRow {
                        slash: i == 0 && s.starts_with('\\'),
                        cursor: stream && i == 0 && starts_with_at(s),
                        marker: nested && lines.len() == 1 && indent_mark(s).is_some(),
                        ..plan::print_row(depth, line.verbatim, s.is_empty(), extra)
                    });
                    text.push(s);
                }
            }
            Some(Item::Block { head, children }) => {
                let start = rows.len();
                if let Some(name) = name {
                    sections.push(name);
                }
                rows.push(plan::PrintRow {
                    kind: HeadRow,
                    empty: children.iter().all(|c| matches!(c, Item::Blank)),
                    slash: head.starts_with('\\'),
                    cursor: stream && starts_with_at(head),
                    marker: nested && indent_mark(head) == Some("="),
                    ..row
                });
                text.push(head);
                stack.push(section(children, start));
            }
        }
    }

    let mut out = String::new();
    let mut map = if mapped {
        vec![None; rows.len() + 1]
    } else {
        Vec::new()
    };
    let mut names = sections.iter();
    let mut path = Vec::new();
    for step in plan::print_layout(form, rows) {
        let i = step.source as usize;
        if step.section {
            path.truncate(step.prefix as usize);
            path.push(names.next().expect("one segment per block").as_str());
            out.push_str("\nat ");
            out.push_str(&path.join("."));
        } else {
            out.extend(std::iter::repeat_n(' ', step.prefix as usize));
            if step.escape {
                out.push('\\');
            }
            out.push_str(text[i]);
            out.push_str(&step.suffix);
            if mapped && step.stored >= 0 {
                map[i] = Some(Shown {
                    line: step.line as usize,
                    stored_indent: step.stored as usize,
                    shown_indent: step.shown as usize,
                });
                if step.mirror >= 0 {
                    map[step.mirror as usize] = map[i].clone();
                }
            }
        }
        out.push('\n');
    }
    (out, map)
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
        Surface::Lines | Surface::Indent => project(surface, &parsed.tree, true),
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

/// Borrow the contiguous token slice starting on this physical line.
/// Lines and token positions use UTF-16. Leading spaces and tabs are ASCII.
struct Phys<'a> {
    text: &'a str,
    start: usize,
    starts_inside: bool,
    ends_inside: bool,
    tokens: &'a [Token],
    comment: bool,
    partner: Option<usize>,
}

impl Phys<'_> {
    fn blank(&self) -> bool {
        !self.starts_inside && trim_indent(self.text).is_empty()
    }

    fn column(&self) -> usize {
        if self.starts_inside {
            0
        } else {
            self.text.len() - trim_indent(self.text).len()
        }
    }

    fn head(&self) -> Option<&str> {
        trim_indent(self.text)
            .strip_suffix(" {")
            .filter(|s| !s.is_empty() && !s.ends_with([' ', '\t']))
    }
}

// Lexer spans are ordered and do not overlap. Only a quoted body or
// block comment can cross a line break. Advance both cursors once.
fn physical<'a>(text: &'a str, lexed: &'a Lexed) -> Vec<Phys<'a>> {
    let mut comments = lexed.comments.iter().peekable();
    let (mut start, mut next, mut protected) = (0, 0, 0);
    let mut rows = Vec::new();
    for part in text.split('\n') {
        let end = start + utf16_len(part);
        let starts_inside = start < protected;
        let first = next;
        while let Some(t) = lexed.tokens.get(next).filter(|t| t.start < end) {
            if matches!(t.kind.as_str(), "string" | "foreign") {
                protected = t.end;
            }
            next += 1;
        }
        let tokens = &lexed.tokens[first..next];
        let partner = tokens
            .last()
            .filter(|t| t.text == "{")
            .and_then(|_| lexed.pairs.get(&(next - 1)))
            .map(|close| lexed.tokens[*close].start);
        if lexed
            .tokens
            .get(next)
            .is_some_and(|t| t.start == end && t.kind == "newline")
        {
            next += 1;
        }
        let mut comment = false;
        while let Some(c) = comments.next_if(|c| c.start < end) {
            protected = protected.max(c.end);
            comment = true;
        }
        rows.push(Phys {
            text: part,
            start,
            starts_inside,
            ends_inside: end < protected,
            tokens,
            comment,
            partner,
        });
        start = end + 1;
    }
    rows
}

#[derive(Default)]
struct Builder {
    parents: Vec<(Vec<Item>, String, i64)>,
    items: Vec<Item>,
}

fn build(lines: &[Phys]) -> Vec<Item> {
    let input = Rows::new(lines);
    // The terminating newline contributes no item.
    assert!(plan::read_braces(
        lines.len() as i64 - 1,
        &mut SourceEffects,
        &input
    ));
    input.builder.into_inner().items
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
    braces_with_origins(text, None)
}

type Origin = Option<(usize, usize)>;

fn braces_with_origins(text: &str, origins: Option<&[Origin]>) -> Result<Parsed, SurfaceError> {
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
    let tree = Tree {
        items: build(&stored_lines),
    };
    let lines = physical(text, &lexed);
    let map = pair(&lines, &stored_lines, origins);
    Ok(Parsed { tree, stored, map })
}

/// Pairs the lines the formatter keeps: every line that continues a string or
/// comment and every line that is not blank, in order.
fn pair(raw: &[Phys], stored: &[Phys], origins: Option<&[Origin]>) -> Vec<Option<Shown>> {
    let mut kept = raw.iter().enumerate().filter(|(_, line)| !line.blank());
    stored
        .iter()
        .map(|line| {
            if line.blank() {
                return None;
            }
            let (row, source) = kept.next()?;
            let (shown, column) = match origins {
                Some(map) => map.get(row).copied().flatten()?,
                None => (row, source.column()),
            };
            Some(Shown {
                line: shown,
                stored_indent: line.column(),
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
    let leading = tokens
        .iter()
        .take_while(|t| t.kind == "id" || simple_string(t))
        .count();
    let first = tokens.first()?;
    let next = tokens.get(1);
    let binding = first.kind == "id" && next.is_some_and(|t| matches!(t.text.as_str(), ":" | "="));
    let state = first.text == "now" && next.is_some_and(|t| t.kind == "id");
    let complete = state
        && tokens
            .get(crate::structure::path_end(&tokens, 1))
            .is_none_or(|t| t.text == "{");
    let chosen = plan::cursor_name(leading as i64, binding, state, complete);
    tokens.get(chosen as usize).map(|t| t.text.clone())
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

// The same first occurrence determines display names and cursor lookup.
#[derive(Default)]
struct Siblings {
    positions: Vec<usize>,
    names: HashMap<String, plan::CursorChoice>,
}

impl Siblings {
    fn add(&mut self, index: usize, name: Option<String>) {
        self.positions.push(index);
        if let Some(name) = name {
            let previous = self.names.entry(name).or_insert(plan::CursorChoice {
                index: -1,
                ordinal: 0,
                repeated: false,
            });
            *previous =
                plan::cursor_hit(previous.clone(), index as i64, self.positions.len() as i64);
        }
    }
}

fn segments(items: &[Item]) -> Vec<String> {
    let mut siblings = Siblings::default();
    for (i, item) in items.iter().enumerate() {
        if !matches!(item, Item::Blank) {
            siblings.add(i, item_name(item));
        }
    }
    let mut result = vec![String::new(); items.len()];
    for (name, choice) in siblings.names {
        if !choice.repeated {
            result[choice.index as usize] = name;
        }
    }
    for (position, i) in siblings.positions.into_iter().enumerate() {
        if result[i].is_empty() {
            result[i] = format!("#{}", position + 1);
        }
    }
    result
}

fn position(token: &Token) -> Option<usize> {
    if token.kind != "number" || !token.text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    token.text.parse().ok().filter(|n| *n > 0)
}

pub fn parse_lines(text: &str) -> Result<Parsed, SurfaceError> {
    parse_layout(text, SurfaceForm::Lines)
}

fn read_emitted(
    raw: &str,
    lines: &[Phys],
    origins: &[Option<(usize, usize)>],
) -> Result<Parsed, SurfaceError> {
    braces_with_origins(raw, Some(origins)).map_err(|error| {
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

// The stream uses one zeroed slot per source row and one for its root.
#[derive(Default)]
struct Rows<'a> {
    builder: RefCell<Builder>,
    lines: &'a [Phys<'a>],
    events: RefCell<Vec<(IndentEvent, usize, usize, usize)>>,
    nodes: Vec<[Cell<i64>; plan::StreamField::ALL.len()]>,
    sections: RefCell<HashMap<i64, Siblings>>,
}

impl<'a> Rows<'a> {
    fn new(lines: &'a [Phys<'a>]) -> Self {
        Self {
            lines,
            ..Self::default()
        }
    }
}

impl Storage for SourceEffects {}
impl plan::Open for Rows<'_> {
    fn row_input<E: Storage>(&self, row: i64, _: &mut E) -> plan::RowInput {
        let line = &self.lines[row as usize];
        let left = trim_indent(line.text);
        let column = line.text.len() - left.len();
        let mut balance = 0;
        let mut minimum = 0;
        for token in line.tokens {
            balance += i64::from(delta(token));
            minimum = minimum.min(balance);
        }
        plan::RowInput {
            column: column as i64,
            tab: line.text[..column].contains('\t'),
            blank: line.blank(),
            escaped: left.starts_with('\\'),
            marker: line.tokens.len() > 1
                && line
                    .tokens
                    .last()
                    .is_some_and(|t| matches!(t.text.as_str(), ":" | "=")),
            cursor: line.tokens.first().is_some_and(|t| {
                t.start == line.start + column && t.kind == "id" && t.text == "at"
            }),
            comment: line.comment,
            continues: line.ends_inside,
            balance,
            minimum,
            head: line.head().is_some(),
            closing: !line.starts_inside && left == "}" && line.tokens.len() == 1,
            partner: line.partner.map_or(-1, |offset| {
                self.lines.partition_point(|l| l.start <= offset) as i64 - 1
            }),
        }
    }
    fn stream_get<E: Storage>(&self, node: i64, field: plan::StreamField, _: &mut E) -> i64 {
        self.nodes[node as usize][field as usize].get()
    }

    fn stream_put<E: Storage>(
        &self,
        node: i64,
        field: plan::StreamField,
        value: i64,
        _: &mut E,
    ) -> i64 {
        self.nodes[node as usize][field as usize].set(value);
        0
    }

    fn cursor_token<E: Storage>(&self, row: i64, index: i64, _: &mut E) -> plan::CursorToken {
        use plan::CursorToken::*;
        match self.lines[row as usize].tokens.get(index as usize) {
            None => CursorEnd,
            Some(t) if t.kind == "id" || simple_string(t) => CursorWord,
            Some(t) if t.text == "#" => CursorHash,
            Some(t) if t.text == "." => CursorDot,
            Some(t) if position(t).is_some() => CursorPosition,
            _ => BadToken,
        }
    }

    fn index_child<E: Storage>(&self, parent: i64, child: i64, escaped: bool, _: &mut E) -> i64 {
        let line = &self.lines[child as usize - 1];
        let name = name_of(&line.text[line.column() + usize::from(escaped)..]);
        self.sections
            .borrow_mut()
            .entry(parent)
            .or_default()
            .add(child as usize, name);
        0
    }

    fn find_child<E: Storage>(
        &self,
        parent: i64,
        row: i64,
        part: i64,
        _: &mut E,
    ) -> plan::CursorChoice {
        let t = &self.lines[row as usize].tokens[part as usize];
        let sections = self.sections.borrow();
        let section = sections.get(&parent);
        if let Some(n) = position(t) {
            let index = section.and_then(|s| s.positions.get(n - 1));
            return plan::CursorChoice {
                index: index.map_or(-1, |i| *i as i64),
                ordinal: n as i64,
                repeated: false,
            };
        }
        section
            .and_then(|s| s.names.get(&t.text))
            .cloned()
            .unwrap_or(plan::CursorChoice {
                index: -1,
                ordinal: 0,
                repeated: false,
            })
    }

    fn cursor_text<E: Storage>(&self, row: i64, first: i64, end: i64, _: &mut E) -> String {
        let mut text = String::new();
        for t in &self.lines[row as usize].tokens[first as usize..end as usize] {
            if let Some(n) = position(t) {
                text.push_str(&n.to_string());
            } else {
                text.push_str(&t.text);
            }
        }
        text
    }

    fn ordinal_text<E: Storage>(&self, ordinal: i64, _: &mut E) -> String {
        ordinal.to_string()
    }

    fn brace_emit<E: Storage>(
        &self,
        event: IndentEvent,
        row: i64,
        last: i64,
        depth: i64,
        limit: i64,
        _: &mut E,
    ) -> i64 {
        let Builder { parents, items } = &mut *self.builder.borrow_mut();
        let (row, last) = (row as usize, last as usize);
        match event {
            IndentEvent::BlankLine => items.push(Item::Blank),
            IndentEvent::OpenBody => {
                let head = self.lines[row]
                    .head()
                    .expect("checked block head")
                    .to_owned();
                parents.push((std::mem::take(items), head, limit));
            }
            IndentEvent::CloseBody => {
                let Some((outer, head, stop)) = parents.pop() else {
                    return -1;
                };
                let children = std::mem::replace(items, outer);
                items.push(Item::Block { head, children });
                return stop;
            }
            IndentEvent::CopyRows => {
                let skip = indentation(depth as usize);
                let statement = self.lines[row..=last]
                    .iter()
                    .enumerate()
                    .map(|(n, line)| {
                        let verbatim = n != 0 && line.starts_inside;
                        let text = if !verbatim
                            && line
                                .text
                                .as_bytes()
                                .get(..skip)
                                .is_some_and(|s| s.iter().all(|&b| b == b' '))
                        {
                            &line.text[skip..]
                        } else {
                            line.text
                        };
                        Line {
                            text: text.to_owned(),
                            verbatim,
                        }
                    })
                    .collect();
                items.push(Item::Statement { lines: statement });
            }
            _ => unreachable!("layout event in stored rows"),
        }
        0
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
    parse_layout(text, SurfaceForm::Indent)
}

// Both surface readers emit the same events. A stream supplies the
// nesting depth, while indentation uses the original prefix verbatim.
fn parse_layout(text: &str, form: SurfaceForm) -> Result<Parsed, SurfaceError> {
    let lexed = tokenize(text);
    if let Some(error) = first_error(text, &lexed) {
        return Err(error);
    }
    let lines = physical(text, &lexed);
    let mut input = Rows::new(&lines);
    let stream = form == SurfaceForm::Lines;
    let size = lines.len() as i64;
    if stream {
        input.nodes.resize_with(lines.len() + 1, Default::default);
        let result = plan::read_lines(size, &mut SourceEffects, &input);
        if !result.code.is_empty() {
            let line = &lines[result.row as usize];
            return Err(SurfaceError::new(
                line.tokens[0].start,
                line.start + utf16_len(line.text),
                &result.code,
                result.message,
            ));
        }
    } else {
        let result = plan::read_indent(size, &mut SourceEffects, &input);
        if !result.message.is_empty() {
            let line = &lines[result.row as usize];
            return Err(SurfaceError::new(
                line.start,
                line.start + utf16_len(line.text),
                "indentation",
                result.message,
            ));
        }
    }
    let mut raw = String::new();
    let mut origins = Vec::new();
    for (event, row, last, depth) in input.events.into_inner() {
        use IndentEvent::*;
        match event {
            MoveCursor => unreachable!("cursor in emitted rows"),
            BlankLine => {
                raw.push('\n');
                origins.push(None);
            }
            OpenBody | CloseBody => {
                raw.extend(std::iter::repeat_n(' ', indentation(depth)));
                let origin = stream.then(|| {
                    let skip =
                        input.nodes[row + 1][plan::StreamField::SlashRow as usize].get() as usize;
                    (row, lines[row].column() + skip)
                });
                if event == CloseBody {
                    raw.push_str("}\n");
                    origins.push(origin);
                } else {
                    let column = origin.map_or_else(|| lines[row].column(), |(_, col)| col);
                    let head = &lines[row].text[column..];
                    if stream {
                        raw.push_str(head.trim_end_matches([' ', '\t']));
                    } else {
                        let head = head.trim_end();
                        raw.push_str(head.strip_suffix(':').unwrap_or(head).trim_end());
                    }
                    raw.push_str(" {\n");
                    origins.push(Some((row, column)));
                }
            }
            CopyRows | UnescapeRows => {
                for (i, part) in lines.iter().enumerate().take(last + 1).skip(row) {
                    let col = part.column();
                    let skip = usize::from(event == UnescapeRows && i == row);
                    if !stream {
                        raw.push_str(&part.text[..col]);
                    } else if i == row || !part.starts_inside {
                        raw.extend(std::iter::repeat_n(' ', indentation(depth)));
                    }
                    raw.push_str(&part.text[col + skip..]);
                    raw.push('\n');
                    origins.push(Some((i, col + skip)));
                }
            }
        }
    }
    read_emitted(&raw, &lines, &origins)
}
