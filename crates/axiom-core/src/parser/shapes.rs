//! Token indices and output storage for the Axiom document and contract readers.
//! A frame caches whether a function encloses it, just as the byte reader does.
use crate::{
    declaration_shapes::{self as grammar, Open, Storage, Terminal},
    diagnostic_policy::{declaration_notice, DeclarationIssue},
    foreign,
    imports::parse_imports,
    model::{Declaration, DocumentModel, Finding, Reference, ScopeRegion, Token},
    syntax::{doc_references, utf16_len, utf16_slice},
};
use std::cell::{RefCell, RefMut};
use std::collections::{BTreeMap, BTreeSet};

struct Input<'a> {
    tokens: &'a [Token],
    pairs: Option<&'a BTreeMap<usize, usize>>,
    length: usize,
    sink: Option<RefCell<Sink>>,
}

struct Effects;
impl Storage for Effects {}
impl Terminal for Effects {}

impl<'a> Input<'a> {
    fn slice(tokens: &'a [Token]) -> Self {
        Self {
            tokens,
            pairs: None,
            length: 0,
            sink: None,
        }
    }

    fn token(&self, p: i64) -> Option<&Token> {
        self.tokens.get(usize::try_from(p).ok()?)
    }
}

fn quoted(t: &Token) -> Option<String> {
    if t.kind != "string" || t.text.starts_with("\"\"\"") || t.text.contains('\n') {
        return None;
    }
    let text = utf16_slice(
        &t.text,
        t.content_start? - t.start,
        t.content_end? - t.start,
    );
    (!text.trim().is_empty()).then_some(text)
}

fn face(t: &Token) -> i64 {
    match t.kind.as_str() {
        "id" => 256,
        "newline" => 10,
        "string" => 257,
        _ if t.text.len() == 1 => i64::from(t.text.as_bytes()[0]),
        _ => 0,
    }
}

fn known(tokens: &[Token]) -> BTreeSet<String> {
    let mut state = 1;
    let mut names = BTreeSet::new();
    for (i, t) in tokens.iter().enumerate() {
        state = grammar::known_step(
            state,
            face(t),
            t.text == "import",
            tokens.get(i + 1).is_some_and(|n| n.text == "as"),
            t.text.starts_with(char::is_uppercase),
        );
        if state % 8 >= 4 {
            names.insert(t.text.clone());
        }
    }
    names
}

// The shared walk owns all parsing decisions. Its positions are indices
// into tokens. The sink retains paths and original UTF-16 coordinates.
struct Sink {
    model: DocumentModel,
    scope: Vec<String>,
    frames: Vec<grammar::WalkScope>,
    known: BTreeSet<String>,
    parts: BTreeSet<Vec<String>>,
    unnamed: BTreeMap<(Vec<String>, String), usize>,
}

impl Input<'_> {
    fn output(&self) -> RefMut<'_, Sink> {
        self.sink.as_ref().expect("document operation").borrow_mut()
    }

    fn name(&self, at: usize, ordinal: i64) -> String {
        let t = &self.tokens[at];
        let mut name = quoted(t).unwrap_or_else(|| t.text.clone());
        if ordinal > 0 {
            name.push(' ');
            name.push_str(&ordinal.to_string());
        }
        name
    }

    fn position(&self, p: usize) -> usize {
        self.tokens.get(p).map_or(self.length, |t| t.start)
    }

    fn meaningful(&self, first: i64, after: i64) -> Vec<Token> {
        self.tokens[first as usize..after as usize]
            .iter()
            .filter(|t| t.kind != "newline")
            .cloned()
            .collect()
    }
}

impl Sink {
    fn reference(&mut self, path: Vec<String>, start: usize, end: usize, role: &str) {
        if path.len() == 1 && super::is_builtin(&path[0]) {
            return;
        }
        self.model.references.push(Reference {
            start,
            end,
            path,
            scope: self.scope.clone(),
            uri: self.model.source.uri.clone(),
            group: self.model.source.group.clone().unwrap_or_default(),
            role: (!role.is_empty()).then(|| role.to_owned()),
        });
    }
}

pub(super) fn read(
    mut model: DocumentModel,
    pairs: BTreeMap<usize, usize>,
    strict: bool,
) -> DocumentModel {
    let tokens = std::mem::take(&mut model.tokens);
    let length = utf16_len(&model.source.text);
    let initial_findings = model.findings.len();
    model.regions.push(ScopeRegion {
        start: 0,
        end: length,
        scope: vec![],
    });
    let input = Input {
        tokens: &tokens,
        pairs: Some(&pairs),
        length,
        sink: Some(RefCell::new(Sink {
            model,
            scope: vec![],
            frames: vec![grammar::WalkScope {
                limit: tokens.len() as i64,
                depth: 0,
                local: false,
            }],
            known: known(&tokens),
            parts: BTreeSet::new(),
            unnamed: BTreeMap::new(),
        })),
    };
    let complete = grammar::walk_document(0, tokens.len() as i64, strict, &mut Effects, &input);
    let mut model = input.sink.unwrap().into_inner().model;
    if !complete {
        model.declarations.clear();
        model.references.clear();
        model.imports.clear();
        model.regions.truncate(1);
        model.findings.truncate(initial_findings);
        model.findings.push(Finding {
            start: 0,
            end: length,
            code: "analysis-limit".into(),
            message: "The document could not be read completely.".into(),
            severity: "information".into(),
        });
    }
    model.tokens = tokens;
    model
}

impl Open for Input<'_> {
    fn decl_face<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        if p >= end {
            return 0;
        }
        let Some(t) = self.token(p) else {
            return 0;
        };
        if t.kind == "string" && quoted(t).is_none() {
            return 0;
        }
        face(t)
    }

    fn decl_select<E: Terminal + Storage>(&self, p: i64, words: String, _: &mut E) -> i64 {
        let Some(t) = self.token(p).filter(|t| t.kind == "id") else {
            return 0;
        };
        words
            .split_ascii_whitespace()
            .position(|w| w == t.text)
            .map_or(0, |i| i as i64 + 1)
    }

    fn decl_next<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        p.saturating_add(1).min(end)
    }

    fn decl_after<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        self.pairs
            .and_then(|pairs| pairs.get(&(p as usize)))
            .map(|&i| i as i64)
            .filter(|&i| p < i && i < end)
            .map_or(p, |i| i + 1)
    }

    fn decl_kind<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        if p >= end {
            return 0;
        }
        let Some(t) = self.token(p) else { return 0 };
        match t.kind.as_str() {
            "id" => 256,
            "string" => 257,
            "number" => 259,
            "foreign" if foreign::parts(t).is_some() => 260,
            "foreign" => 261,
            _ => match t.text.as_str() {
                "→" | "->" => 258,
                sign if sign.len() == 3 => sign
                    .chars()
                    .next()
                    .filter(|c| c.len_utf8() == 3)
                    .map_or(0, |c| c as i64),
                sign if sign.len() == 1 => i64::from(sign.as_bytes()[0]),
                _ => 0,
            },
        }
    }

    fn decl_step<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        let mut next = p.saturating_add(1).min(end);
        while next < end && self.token(next).is_some_and(|t| t.kind == "newline") {
            next += 1;
        }
        next
    }

    fn decl_skip<E: Terminal + Storage>(&self, p: i64, end: i64, effects: &mut E) -> i64 {
        let last = self.pairs.and_then(|map| map.get(&(p as usize)));
        self.decl_step(last.map_or(p, |&i| i as i64), end, effects)
    }

    fn decl_text_set<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> bool {
        self.tokens
            .get(p as usize..end as usize)
            .and_then(crate::pattern::Pattern::text_set)
            .is_some_and(|rule| rule.is_ok())
    }

    fn decl_is<E: Terminal + Storage>(&self, p: i64, word: String, _: &mut E) -> bool {
        self.token(p).is_some_and(|t| {
            t.text == word || foreign::parts(t).is_some_and(|(tag, _)| tag == word)
        })
    }

    fn decl_width<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        self.token(p)
            .filter(|t| p < end && matches!(t.kind.as_str(), "id" | "number"))
            .map_or(0, |t| t.text.len() as i64)
    }

    fn decl_byte<E: Terminal + Storage>(&self, p: i64, end: i64, offset: i64, _: &mut E) -> i64 {
        self.token(p)
            .filter(|_| p < end)
            .and_then(|t| t.text.as_bytes().get(usize::try_from(offset).ok()?))
            .map_or(-1, |b| i64::from(*b))
    }

    fn decl_touch<E: Terminal + Storage>(&self, p: i64, next: i64, _: &mut E) -> bool {
        self.token(p)
            .zip(self.token(next))
            .is_some_and(|(left, right)| left.end == right.start)
    }

    fn decl_member<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> bool {
        self.token(p).is_some_and(|t| {
            crate::operators::operators()
                .means("member", &t.text)
                .is_some()
        })
    }

    fn decl_token<E: Terminal + Storage>(&self, p: i64, end: i64, effects: &mut E) -> i64 {
        if p < end {
            if let Some(t) = self.token(p) {
                if t.kind == "newline" {
                    return 10;
                }
                if t.text == "=>" {
                    return 264;
                }
                if t.text == ">>" {
                    return 263;
                }
            }
        }
        self.decl_kind(p, end, effects)
    }

    fn decl_close<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        self.pairs
            .and_then(|map| map.get(&(p as usize)))
            .map(|&n| n as i64)
            .filter(|&n| p < n && n < end)
            .unwrap_or(end)
    }

    fn decl_line<E: Terminal + Storage>(&self, p: i64, ending: bool, _: &mut E) -> bool {
        let i = if ending { p } else { p - 1 };
        self.token(i).is_none_or(|t| t.kind == "newline")
    }

    fn decl_upper<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> bool {
        self.token(p).is_some_and(|t| {
            t.text
                .as_bytes()
                .first()
                .is_some_and(u8::is_ascii_uppercase)
        })
    }

    fn decl_tag<E: Terminal + Storage>(&self, p: i64, tag: String, _: &mut E) -> bool {
        self.token(p)
            .and_then(foreign::parts)
            .is_some_and(|(name, _)| name == tag)
    }

    fn decl_frame<E: Terminal + Storage>(&self, _: i64, _: &mut E) -> grammar::WalkScope {
        self.output().frames.last().unwrap().clone()
    }

    fn decl_enter<E: Terminal + Storage>(
        &self,
        name: i64,
        ordinal: i64,
        opening: i64,
        close: i64,
        owner: i64,
        _: &mut E,
    ) -> bool {
        let out = &mut *self.output();
        let name = if owner == -2 {
            format!("@{}", self.tokens[name as usize].start)
        } else {
            self.name(name as usize, ordinal)
        };
        out.frames.push(grammar::WalkScope {
            limit: close,
            depth: out.frames.len() as i64,
            local: name.starts_with('@') || out.frames.last().unwrap().local,
        });
        out.scope.push(name);
        if owner >= 0 {
            out.parts.insert(out.scope.clone());
        }
        out.model.regions.push(ScopeRegion {
            start: self.tokens[opening as usize].end,
            end: self.position(close as usize),
            scope: out.scope.clone(),
        });
        true
    }

    fn decl_leave<E: Terminal + Storage>(&self, _: i64, _: &mut E) -> i64 {
        let mut out = self.output();
        out.scope.pop();
        out.frames.pop();
        0
    }

    fn decl_known<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> bool {
        let out = self.output();
        out.parts.contains(&out.scope) && out.known.contains(&self.tokens[p as usize].text)
    }

    fn decl_write<E: Terminal + Storage>(
        &self,
        p: i64,
        kind: String,
        fields: grammar::WrittenFields,
        keyword: i64,
        unnamed: bool,
        _: &mut E,
    ) -> i64 {
        let out = &mut *self.output();
        let token = &self.tokens[p as usize];
        let ordinal = if unnamed {
            let n = out
                .unnamed
                .entry((out.scope.clone(), token.text.clone()))
                .or_default();
            *n += 1;
            *n as i64
        } else {
            0
        };
        let name = self.name(p as usize, ordinal);
        let mut path = out.scope.clone();
        path.push(name.clone());
        out.model.declarations.push(Declaration {
            start: token.start,
            end: token.end,
            name,
            path,
            scope: out.scope.clone(),
            kind: if kind.is_empty() {
                self.tokens[keyword as usize].text.clone()
            } else {
                kind
            },
            uri: out.model.source.uri.clone(),
            group: out.model.source.group.clone().unwrap_or_default(),
            annotation: fields
                .annotated
                .then(|| self.meaningful(fields.first, fields.type_end)),
            value: fields
                .assigned
                .then(|| self.meaningful(fields.value_start, fields.stop_at)),
        });
        ordinal
    }

    fn decl_use<E: Terminal + Storage>(
        &self,
        first: i64,
        last: i64,
        role: String,
        _: &mut E,
    ) -> i64 {
        let (i, j) = (first as usize, last as usize);
        let path = (i..=j).step_by(2).map(|n| self.name(n, 0)).collect();
        self.output()
            .reference(path, self.tokens[i].start, self.tokens[j].end, &role);
        0
    }

    fn decl_doc<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        let t = &self.tokens[p as usize];
        let base = t.content_start.unwrap();
        let text = utf16_slice(&t.text, base - t.start, t.content_end.unwrap() - t.start);
        let mut out = self.output();
        for r in doc_references(&text, base) {
            out.reference(r.path, r.start, r.end, "doc");
        }
        0
    }

    fn decl_import<E: Terminal + Storage>(&self, first: i64, last: i64, _: &mut E) -> i64 {
        let mut out = self.output();
        let mut imports = parse_imports(self.tokens, first as usize, last as usize, &out.scope);
        if last as usize == self.tokens.len() && imports.len() == 1 {
            let item = &mut imports[0];
            if item.path_prefix.is_none() {
                if let Some(list) = &mut item.list_span {
                    if list.end == item.end {
                        list.end = self.length;
                    }
                }
                item.end = self.length;
            }
        }
        let complete = imports.iter().all(|item| item.complete);
        out.model.imports.extend(imports);
        i64::from(complete)
    }

    fn decl_notice<E: Terminal + Storage>(
        &self,
        first: i64,
        last: i64,
        code: String,
        message: String,
        severity: String,
        _: &mut E,
    ) -> i64 {
        let start = self.position(first as usize);
        let end = if code == "analysis-limit" {
            start
        } else {
            self.tokens[last as usize].end
        };
        let message = if code == "missing-effects" {
            declaration_notice(DeclarationIssue::OpenEffects).lead
        } else {
            message
        };
        self.output().model.findings.push(Finding {
            start,
            end,
            code,
            message,
            severity,
        });
        0
    }

    fn decl_angle<E: Terminal + Storage>(
        &self,
        first: i64,
        open: i64,
        after: i64,
        complete: bool,
        _: &mut E,
    ) -> bool {
        let name = &self.tokens[first as usize];
        let (end, written) = if complete {
            let tokens = self.meaningful(first, after);
            let mut text = String::new();
            for (i, t) in tokens.iter().enumerate() {
                if i > 0
                    && ![",", ")", ">", ">>", "(", "<"].contains(&t.text.as_str())
                    && !["(", "<"].contains(&tokens[i - 1].text.as_str())
                {
                    text.push(' ');
                }
                text.push_str(&t.text);
            }
            (tokens.last().unwrap().end, text)
        } else {
            (self.tokens[open as usize].end, format!("{}<…>", name.text))
        };
        let round = written.replace('<', "(").replace('>', ")");
        self.output().model.findings.push(Finding {
            start: name.start,
            end,
            code: "angle-brackets".into(),
            severity: "error".into(),
            message: format!(
                "Axiom writes a set made of sets with round brackets: {round}, not {written}."
            ),
        });
        true
    }
}

pub(crate) struct Contract<'a> {
    pub input: &'a [Token],
    pub output: &'a [Token],
    pub effects: Option<&'a [Token]>,
}

pub(crate) fn label_parts_end(tokens: &[Token], first: usize) -> usize {
    let input = Input::slice(tokens);
    grammar::label_parts_end(first as i64, tokens.len() as i64, &mut Effects, &input) as usize
}

pub(crate) enum PureRule<'a> {
    Affine(grammar::AffineRule),
    Guards {
        fields: Vec<(&'a String, &'a str)>,
        results: Vec<&'a [Token]>,
    },
}

pub(crate) fn pure_rule<'a>(
    doc: &'a DocumentModel,
    domain: &[Token],
    body: &[Token],
) -> Option<PureRule<'a>> {
    let tokens = &doc.tokens;
    let offset = |t: &Token| tokens.partition_point(|v| v.start < t.start) as i64;
    let declared = offset(domain.first()?);
    let first = offset(body.first()?);
    let end = offset(body.last()?) + 1;
    let input = Input::slice(tokens);
    let rule = grammar::affine_rule(declared, first, end, &mut Effects, &input);
    if rule.valid {
        return Some(PureRule::Affine(rule));
    }
    let mut p = grammar::guard_start(declared, first, end, &mut Effects, &input);
    let mut fields = Vec::new();
    let mut results = Vec::new();
    while p < end {
        let row = grammar::guard_row(declared, first, p, end, &mut Effects, &input);
        if row.result == end || row.after <= p {
            return None;
        }
        p = row.after;
        if row.field != end {
            fields.push((
                &tokens.get(row.domain as usize)?.text,
                tokens.get(row.field as usize)?.text.as_str(),
            ));
        }
        results.push(std::slice::from_ref(tokens.get(row.result as usize)?));
    }
    (!results.is_empty()).then_some(PureRule::Guards { fields, results })
}

pub(crate) fn contract_parts(tokens: &[Token]) -> Option<Contract<'_>> {
    let input = Input::slice(tokens);
    let end = tokens.len() as i64;
    let part = grammar::contract_slice(0, end, &mut Effects, &input);
    if part.arrow >= end {
        return None;
    }
    let (arrow, bang) = (part.arrow as usize, part.bang as usize);
    Some(Contract {
        input: &tokens[..arrow],
        output: &tokens[arrow + 1..bang],
        effects: (part.bang < end).then(|| &tokens[bang + 1..]),
    })
}
