//! The structure of a file as data: what its types are made of and how its
//! functions route their cases.
//!
//! A tool that draws a description (a UI preview, a diagram) needs more than
//! the tokens of a declaration: it needs a record's fields, a set's members, the
//! options of a union, and the tree of cases and matches of a function, each
//! with its place in the text. This module reads them from the declarations of
//! the parser, so a tool never parses Axiom a second time.
//!
//! - a type is a set `{a, b}`, a record `(name: T, …)` (a tuple when its fields
//!   have no names), a union `A | B`, a set of combinations `2 of Color`, an
//!   applied name `List(T)`, or a name;
//! - a function body is a block of cases; a case's body is a `match` over a
//!   subject, a `return`, or other text.
//!
//! This is passive like the routes: nothing is executed or checked here. A
//! file in `@draft` mode is read best-effort, so a sketch can be drawn while it
//! is not checked yet.
mod input;
use crate::body_reader as grammar;
use crate::model::{Declaration, DocumentModel, Source, Span, Token};
use crate::parser::parse_source;
pub(crate) use input::{
    arms, between, branches, call, closing, comma_parts, control, dotted, expression_case, infix,
    input_parts, loop_parts, named_paths, path_end, path_names, path_tokens, postfix,
    primary_start, seek, selection, short_parameters, skipped_syntax, split_expression,
    statement_end, statement_window, statements, top_level, Arm, Over,
};
use input::{Effects, Input};
use serde::Serialize;

pub(crate) fn scalar_slice(t: &[Token], usage: grammar::ScalarUse) -> grammar::ScalarSlice {
    grammar::scalar_slice(0, t.len() as i64, usage, &mut Effects, &Input(t))
}

// Axiom selects the tokens. Keep the numeric spelling, including an
// explicit sign, until the caller asks for a machine number.
pub(crate) fn scalar(
    d: &Declaration,
    usage: grammar::ScalarUse,
) -> Option<(grammar::ScalarForm, String)> {
    use grammar::ScalarForm::*;
    let tokens = d.value.as_deref().unwrap_or_default();
    let part = scalar_slice(tokens, usage);
    let text = match part.form {
        BadScalar => return None,
        EmptyScalar => String::new(),
        QuotedScalar => crate::render::text_of(tokens.get(part.first as usize)?)?,
        _ => {
            let mut text = tokens.get(part.first as usize)?.text.clone();
            if part.last != part.first {
                text.push_str(&tokens.get(part.last as usize)?.text);
            }
            text
        }
    };
    Some((part.form, text))
}

/// The host resolves labels within each column. Axiom owns the bounds,
/// both directions of the numbering and the decision to execute a row.
pub(crate) struct Product {
    columns: Vec<Vec<String>>,
    widths: Vec<i64>,
    pub size: i64,
}

impl Product {
    pub fn read(
        analysis: &crate::analysis::Analysis,
        owner: &Declaration,
        domains: &[&[Token]],
    ) -> Option<Self> {
        if !(2..=6).contains(&domains.len()) {
            return None;
        }
        let columns: Vec<_> = domains
            .iter()
            .map(|domain| {
                if domain
                    .iter()
                    .filter(|t| t.kind != "newline")
                    .map(|t| t.text.as_str())
                    .eq(["Bool"])
                {
                    Some(vec!["false".to_string(), "true".to_string()])
                } else {
                    analysis.finite_values(domain, owner)
                }
            })
            .collect::<Option<_>>()?;
        let widths: Vec<_> = columns.iter().map(|c| c.len() as i64).collect();
        let size = grammar::product_size(widths.clone());
        (size > 0).then_some(Self {
            columns,
            widths,
            size,
        })
    }

    pub fn ordinal(&self, words: &[String]) -> i64 {
        if words.len() != self.columns.len() {
            return -1;
        }
        let digits = self
            .columns
            .iter()
            .zip(words)
            .map(|(column, word)| {
                column
                    .iter()
                    .position(|x| x == word)
                    .map_or(-1, |i| i as i64)
            })
            .collect();
        grammar::product_ordinal(self.widths.clone(), digits)
    }

    pub fn row(&self, pattern: &[Token]) -> i64 {
        let Some(parts) = input_parts(pattern) else {
            return -1;
        };
        let Some(words) = parts
            .iter()
            .map(|part| match *part {
                [word] => Some(word.text.clone()),
                _ => None,
            })
            .collect::<Option<Vec<_>>>()
        else {
            return -1;
        };
        self.ordinal(&words)
    }

    pub fn label(&self, index: i64) -> String {
        let digits = grammar::product_digits(self.widths.clone(), index);
        let names = self
            .columns
            .iter()
            .zip(digits)
            .map(|(c, i)| c[i as usize].as_str())
            .collect::<Vec<_>>();
        format!("({})", names.join(", "))
    }
}

/// The parts of a type expression.
#[derive(Clone, Debug, Serialize, PartialEq)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Type {
    Set {
        members: Vec<Named>,
        start: usize,
        end: usize,
    },
    Record {
        fields: Vec<Field>,
        start: usize,
        end: usize,
    },
    Union {
        options: Vec<Type>,
        start: usize,
        end: usize,
    },
    Of {
        count: usize,
        set: Box<Type>,
        start: usize,
        end: usize,
    },
    Apply {
        name: String,
        args: Vec<Type>,
        start: usize,
        end: usize,
    },
    Name {
        name: String,
        start: usize,
        end: usize,
    },
    Unknown {
        text: String,
        start: usize,
        end: usize,
    },
}

axiom_records!(structure);

impl Arm<'_> {
    pub fn source(&self) -> CaseSource {
        let at = span(self.pattern);
        let t = self.action;
        let view = grammar::case_result(0, t.len() as i64, &mut Effects, &Input(t));
        let result = t
            .get(view.first as usize..view.end as usize)
            .filter(|s| !s.is_empty())
            .map(span);
        let end = t
            .iter()
            .rfind(|t| t.kind != "newline")
            .map_or(at.end, |t| t.end);
        CaseSource { at, end, result }
    }
}

/// What a case does.
#[derive(Clone, Debug, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Step {
    /// `match subject: Domain { … }`.
    Match {
        /// The subject as written, e.g. `switcher(composer(t))`.
        subject: String,
        /// Its names from the outside in: `switcher`, `composer`, `t`.
        path: Vec<String>,
        domain: Option<Type>,
        block: Block,
        start: usize,
        end: usize,
    },
    /// `return value`: the value as written and the names it uses.
    Return {
        text: String,
        names: Vec<String>,
        start: usize,
        end: usize,
    },
    Other {
        text: String,
        start: usize,
        end: usize,
    },
}

/// The structure of one text. `@draft` on the first line is read past.
pub fn structure(source: Source) -> Structure {
    let mut source = source;
    if source
        .text
        .lines()
        .next()
        .map(|l| l.trim_end_matches([' ', '\t', '\r']))
        == Some("@draft")
    {
        source.text.replace_range(0..6, "      ");
    }
    structure_of(&parse_source(source))
}

/// The structure of a text that is read already, in the notation of its
/// folder (docs/sketch/60-notation.axiom): `axiom gen` takes it from there.
pub fn structure_of(model: &DocumentModel) -> Structure {
    let mut out = Structure::default();
    for d in &model.declarations {
        match d.kind.as_str() {
            "value" if d.annotation.as_ref().is_none_or(Vec::is_empty) => {
                if let Some(ty) = read_type(d.value.as_deref().unwrap_or_default()) {
                    out.types.push(TypeDeclaration {
                        name: d.name.clone(),
                        path: d.path.clone(),
                        start: d.start,
                        end: d.end,
                        ty,
                    });
                }
            }
            "function" => out.functions.push(function(model, d)),
            _ => {}
        }
    }
    out
}

fn function(model: &DocumentModel, d: &Declaration) -> Function {
    let contract = d.annotation.as_deref().unwrap_or_default();
    let arrow = top_level(contract, "->");
    let bang = top_level(contract, "!");
    let limit = bang.unwrap_or(contract.len());
    let input = read_type(&contract[..arrow.unwrap_or(limit).min(limit)]);
    let output = arrow
        .filter(|&a| a < limit)
        .and_then(|a| read_type(&contract[a + 1..limit]));
    let effects = bang.map(|b| {
        contract[b + 1..]
            .iter()
            .filter(|t| t.kind == "id")
            .map(|t| t.text.clone())
            .collect()
    });
    let body = between(model, d.value.as_deref().unwrap_or_default());
    let body = if body.first().is_some_and(|t| t.text == "{") {
        closing(body, 0).map(|close| block(&body[..=close], 1))
    } else {
        None
    };
    Function {
        name: d.name.clone(),
        path: d.path.clone(),
        start: d.start,
        end: d.end,
        input,
        output,
        effects,
        body,
    }
}

/// A block `{ … }` (its tokens, braces included) as its cases.
fn block(tokens: &[Token], depth: usize) -> Block {
    let first = &tokens[0];
    let last = &tokens[tokens.len() - 1];
    let inner = &tokens[1..tokens.len() - 1];
    let mut cases = vec![];
    for arm in arms(inner, false).unwrap_or_default() {
        let label = arm.pattern;
        let CaseSource { at, end, result } = arm.source();
        let (binds, within, member) = label_parts(label);
        cases.push(Case {
            label: text_of(label),
            start: at.start,
            end,
            at,
            binds,
            within,
            member,
            body: step_at(arm.action, depth),
            result,
        });
    }
    Block {
        start: first.start,
        end: last.end,
        cases,
    }
}

fn label_parts(label: &[Token]) -> (Vec<String>, Option<Type>, Option<String>) {
    if let Some(at) = top_level(label, "in") {
        let binds = label[..at]
            .iter()
            .filter(|t| t.kind == "id")
            .map(|t| t.text.clone())
            .collect();
        return (binds, read_type(&label[at + 1..]), None);
    }
    let member = match label {
        [t] if t.kind == "id" || t.kind == "string" || t.kind == "number" => Some(t.text.clone()),
        _ => None,
    };
    (vec![], None, member)
}

/// The body of a case.
pub(crate) fn step(tokens: &[Token]) -> Step {
    step_at(tokens, 0)
}

fn step_at(tokens: &[Token], depth: usize) -> Step {
    let solid: Vec<&Token> = tokens.iter().filter(|t| t.kind != "newline").collect();
    let (Some(first), Some(last)) = (solid.first(), solid.last()) else {
        return Step::Other {
            text: String::new(),
            start: 0,
            end: 0,
        };
    };
    if depth < 64 && first.text == "match" {
        let at = tokens.iter().position(|t| t.kind != "newline").unwrap_or(0);
        if let Some((colon, open, close)) = selection(tokens, at) {
            let subject: Vec<Token> = tokens[at + 1..colon]
                .iter()
                .filter(|t| t.kind != "newline")
                .cloned()
                .collect();
            return Step::Match {
                subject: text_of(&subject),
                path: subject
                    .iter()
                    .filter(|t| t.kind == "id")
                    .map(|t| t.text.clone())
                    .collect(),
                domain: read_type(&tokens[colon + 1..open]),
                block: block(&tokens[open..=close], depth + 1),
                start: first.start,
                end: tokens[close].end,
            };
        }
    }
    if first.text == "return" {
        let value: Vec<Token> = solid[1..].iter().map(|t| (*t).clone()).collect();
        return Step::Return {
            text: text_of(&value),
            names: value
                .iter()
                .filter(|t| t.kind == "id")
                .map(|t| t.text.clone())
                .collect(),
            start: first.start,
            end: last.end,
        };
    }
    let all: Vec<Token> = solid.iter().map(|t| (*t).clone()).collect();
    Step::Other {
        text: text_of(&all),
        start: first.start,
        end: last.end,
    }
}

/// The Axiom reader chooses all node forms, boundaries and grouping.
/// A malformed child makes the whole original slice opaque.
pub(crate) fn read_type(tokens: &[Token]) -> Option<Type> {
    let mut significant = tokens.iter().filter(|t| t.kind != "newline");
    let first = significant.next()?;
    let last = significant.next_back().unwrap_or(first);
    Some(type_node(tokens, 0).unwrap_or_else(|| {
        Type::Unknown {
            text: tokens
                .iter()
                .filter(|t| t.kind != "newline")
                .map(|t| t.text.as_str())
                .collect::<Vec<_>>()
                .join(" "),
            start: first.start,
            end: last.end,
        }
    }))
}

fn type_node(t: &[Token], depth: i64) -> Option<Type> {
    let input = Input(t);
    let view = grammar::type_window(0, t.len() as i64, depth, &mut Effects, &input);
    if view.form == 0 {
        return None;
    }
    let start = t[view.first as usize].start;
    let end = t[view.last as usize].end;
    let inner = &t[view.left as usize..view.right as usize];
    let name = || {
        t[view.first as usize..=view.mark as usize]
            .iter()
            .filter(|t| t.kind != "newline")
            .map(|t| t.text.as_str())
            .collect::<String>()
    };
    let mut p = view.left;
    let children = std::iter::from_fn(|| {
        if p >= view.right {
            return None;
        }
        let part = grammar::type_child(p, view.right, view.form, &mut Effects, &input);
        let field_start = t[p as usize].start;
        p = part.next;
        let sub = &t[part.first as usize..part.until as usize];
        Some(type_node(sub, depth + 1).map(|ty| (field_start, part.name, ty)))
    });
    Some(match view.form {
        1 => Type::Name {
            name: name(),
            start,
            end,
        },
        2 | 3 => Type::Set {
            members: inner
                .iter()
                .filter(|t| t.kind != "newline" && t.text != ",")
                .map(|m| Named {
                    name: m.text.clone(),
                    start: m.start,
                    end: m.end,
                })
                .collect(),
            start,
            end,
        },
        4 => Type::Record {
            fields: children
                .map(|part| {
                    let (start, at, ty) = part?;
                    let name = (at != view.right).then(|| t[at as usize].text.clone());
                    Some(Field {
                        name,
                        start,
                        end: bounds(&ty).1,
                        ty,
                    })
                })
                .collect::<Option<_>>()?,
            start,
            end,
        },
        5 | 7 => {
            let options = children
                .map(|part| part.map(|(_, _, ty)| ty))
                .collect::<Option<Vec<_>>>()?;
            if view.form == 5 {
                Type::Apply {
                    name: name(),
                    args: options,
                    start,
                    end,
                }
            } else {
                Type::Union {
                    start: bounds(options.first()?).0,
                    end: bounds(options.last()?).1,
                    options,
                }
            }
        }
        6 => Type::Of {
            count: view.mark as usize,
            set: Box::new(type_node(inner, depth + 1)?),
            start,
            end,
        },
        8 => return type_node(inner, depth + 1),
        _ => return None,
    })
}

/// Where a type is written: its first and its last place.
pub(crate) fn bounds(ty: &Type) -> (usize, usize) {
    match ty {
        Type::Set { start, end, .. }
        | Type::Record { start, end, .. }
        | Type::Union { start, end, .. }
        | Type::Of { start, end, .. }
        | Type::Apply { start, end, .. }
        | Type::Name { start, end, .. }
        | Type::Unknown { start, end, .. } => (*start, *end),
    }
}

pub(crate) fn span(tokens: &[Token]) -> Span {
    Span {
        start: tokens.first().map_or(0, |t| t.start),
        end: tokens.last().map_or(0, |t| t.end),
    }
}

/// The tokens as written, one space where the text had space between them.
pub(crate) fn text_of(tokens: &[Token]) -> String {
    let mut out = String::new();
    for (i, t) in tokens.iter().enumerate() {
        if i > 0 && tokens[i - 1].end < t.start {
            out.push(' ');
        }
        out.push_str(&t.text);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn of(text: &str) -> Structure {
        structure(Source {
            uri: "file:///a.axiom".into(),
            text: text.into(),
            group: None,
        })
    }

    fn names(ty: &Type) -> String {
        match ty {
            Type::Set { members, .. } => format!(
                "{{{}}}",
                members
                    .iter()
                    .map(|m| m.name.as_str())
                    .collect::<Vec<_>>()
                    .join(",")
            ),
            Type::Record { fields, .. } => format!(
                "({})",
                fields
                    .iter()
                    .map(|f| format!(
                        "{}{}",
                        f.name.as_deref().map_or(String::new(), |n| format!("{n}:")),
                        names(&f.ty)
                    ))
                    .collect::<Vec<_>>()
                    .join(",")
            ),
            Type::Union { options, .. } => options.iter().map(names).collect::<Vec<_>>().join("|"),
            Type::Of { count, set, .. } => format!("{count} of {}", names(set)),
            Type::Apply { name, args, .. } => {
                format!(
                    "{name}({})",
                    args.iter().map(names).collect::<Vec<_>>().join(",")
                )
            }
            Type::Name { name, .. } => name.clone(),
            Type::Unknown { text, .. } => format!("?{text}"),
        }
    }

    #[test]
    fn types_are_read_with_their_parts() {
        let s = of("Mode = {open, answered}\nCard = (mode: Mode, re: AskId | {null})\nThread = (items: List(Bubble | Card), n: 2 of Mode)\nShape = Type\nPair = (Mode, Card)\n");
        let read: Vec<String> = s
            .types
            .iter()
            .map(|t| format!("{}={}", t.name, names(&t.ty)))
            .collect();
        assert_eq!(
            read,
            [
                "Mode={open,answered}",
                "Card=(mode:Mode,re:AskId|{null})",
                "Thread=(items:List(Bubble|Card),n:2 of Mode)",
                "Shape=Type",
                "Pair=(Mode,Card)",
            ]
        );
        let Type::Set { members, .. } = &s.types[0].ty else {
            panic!()
        };
        assert_eq!((members[1].start, members[1].end), (14, 22));
    }

    #[test]
    fn functions_give_their_case_tree() {
        let text = "@draft\non: (Thread, Event) -> Thread ! {Flow} = {\n    (t, e) in (Thread, Event) => match e: Event {\n        tap => return focus(t, card)\n        pick => match switcher(composer(t)): {shown, hidden} {\n            shown => return reshape(t)\n            hidden => return t\n        }\n    }\n}\n";
        let s = of(text);
        let f = &s.functions[0];
        assert_eq!(f.name, "on");
        assert_eq!(names(f.input.as_ref().unwrap()), "(Thread,Event)");
        assert_eq!(names(f.output.as_ref().unwrap()), "Thread");
        assert_eq!(f.effects.as_deref(), Some(&["Flow".to_string()][..]));
        let outer = &f.body.as_ref().unwrap().cases[0];
        assert_eq!(outer.binds, ["t", "e"]);
        let Step::Match { path, block, .. } = &outer.body else {
            panic!("{:?}", outer.body)
        };
        assert_eq!(path, &["e"]);
        assert_eq!(
            block
                .cases
                .iter()
                .map(|c| c.member.clone().unwrap())
                .collect::<Vec<_>>(),
            ["tap", "pick"]
        );
        assert_eq!(&text[block.cases[0].at.start..block.cases[0].at.end], "tap");
        let Step::Return { names: used, .. } = &block.cases[0].body else {
            panic!()
        };
        assert_eq!(used, &["focus", "t", "card"]);
        let Step::Match {
            path,
            domain,
            block: inner,
            ..
        } = &block.cases[1].body
        else {
            panic!()
        };
        assert_eq!(path, &["switcher", "composer", "t"]);
        assert_eq!(names(domain.as_ref().unwrap()), "{shown,hidden}");
        assert_eq!(inner.cases.len(), 2);
        assert_eq!(
            &text[inner.cases[1].start..inner.cases[1].end],
            "hidden => return t"
        );
    }
}
