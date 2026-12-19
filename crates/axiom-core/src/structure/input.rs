//! Token storage for compiler/body-reader.ax. Slices borrow the tokens
//! of their document. All grammar positions are relative to the slice.
use crate::{
    body_reader::{self as grammar, Open, Storage, Terminal},
    doc_scanner::source_bracket,
    model::{DocumentModel, Token},
};

pub(super) struct Input<'a>(pub &'a [Token]);
pub(super) struct Effects;
impl Storage for Effects {}
impl Terminal for Effects {}

fn symbol(s: &str) -> i64 {
    match s {
        "→" | "->" => 258,
        "=>" => 264,
        "∅" | "∩" | "∪" => s.chars().next().unwrap() as i64,
        _ if s.len() == 1 => i64::from(s.as_bytes()[0]),
        _ => 0,
    }
}

// The storage adapter supplies spellings only. The shared Axiom
// functions determine precedence, associativity and evaluation order.
pub(crate) fn infix(t: &Token) -> Option<grammar::Infix> {
    use grammar::Infix::*;
    Some(match t.text.as_str() {
        "or" => OrElse,
        "and" => AndAlso,
        "==" => Equal,
        "!=" => NotEqual,
        "<" => Less,
        "<=" => LessOrEqual,
        ">" => Greater,
        ">=" => GreaterOrEqual,
        "+" => Addition,
        "-" => Subtraction,
        "*" => Multiplication,
        "/" => Divide,
        "%" => Remainder,
        _ => return None,
    })
}

pub(crate) fn split_expression(t: &[Token], level: i64) -> Option<usize> {
    let at = grammar::expression_split(0, t.len() as i64, level, &mut Effects, &Input(t));
    usize::try_from(at).ok().filter(|&i| i <= t.len())
}

pub(crate) fn short_parameters(t: &[Token], arity: usize) -> Vec<String> {
    grammar::short_parameters(0, t.len() as i64, arity as i64, &mut Effects, &Input(t))
        .into_iter()
        .map(|p| t[p as usize].text.clone())
        .collect()
}

pub(crate) fn expression_case(t: &[Token]) -> bool {
    grammar::expression_case(0, t.len() as i64, &mut Effects, &Input(t))
}

pub(crate) fn primary_start(t: &[Token]) -> usize {
    grammar::primary_start(0, t.len() as i64, &mut Effects, &Input(t)) as usize
}

pub(crate) fn skipped_syntax(t: &[Token]) -> bool {
    grammar::skipped_syntax(0, t.len() as i64, &mut Effects, &Input(t))
}

impl Open for Input<'_> {
    fn body_operator<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        let Some(t) = self.0.get(p as usize).filter(|_| p < end) else {
            return 0;
        };
        if t.text == "not" {
            318
        } else {
            infix(t).map_or(0, grammar::infix_code)
        }
    }

    fn body_kind<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        let Some(t) = self.0.get(p as usize).filter(|_| p < end) else {
            return 0;
        };
        match t.kind.as_str() {
            "id" => 256,
            "string" => 257,
            "number" => 259,
            "newline" => 10,
            _ => symbol(&t.text),
        }
    }

    fn body_word<E: Terminal + Storage>(&self, p: i64, word: String, _: &mut E) -> bool {
        self.0
            .get(p as usize)
            .is_some_and(|t| t.kind == "id" && t.text == word)
    }

    fn body_number<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        self.0[p as usize].text.parse::<u32>().map_or(-1, i64::from)
    }

    fn body_next<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        p.saturating_add(1).min(end)
    }

    fn body_back<E: Terminal + Storage>(&self, first: i64, end: i64, _: &mut E) -> i64 {
        (first..end)
            .rev()
            .find(|&p| self.0[p as usize].kind != "newline")
            .unwrap_or(end)
    }

    fn body_mate<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        let mut active = symbol(&self.0[p as usize].text);
        let mut parents = Vec::new();
        for i in p + 1..end {
            let k = symbol(&self.0[i as usize].text);
            match source_bracket(active, k) {
                1 => {
                    parents.push(active);
                    active = k;
                }
                2 => match parents.pop() {
                    Some(outer) => active = outer,
                    None => return i,
                },
                3 => return end,
                _ => (),
            }
        }
        end
    }
}

// A declaration stores only significant tokens. Recover its original
// line breaks with two searches in the immutable, ordered snapshot.
pub(crate) fn between<'a>(model: &'a DocumentModel, range: &[Token]) -> &'a [Token] {
    let (Some(a), Some(b)) = (range.first(), range.last()) else {
        return &[];
    };
    let from = model.tokens.partition_point(|t| t.start < a.start);
    let tail = &model.tokens[from..];
    &tail[..tail.partition_point(|t| t.end <= b.end)]
}

pub(crate) fn postfix(t: &[Token]) -> Option<usize> {
    let p = grammar::body_postfix(0, t.len() as i64, &mut Effects, &Input(t)) as usize;
    (p < t.len()).then_some(p)
}

pub(crate) fn closing(t: &[Token], open: usize) -> Option<usize> {
    let p = grammar::body_close(open as i64, t.len() as i64, &mut Effects, &Input(t)) as usize;
    (p < t.len()).then_some(p)
}

pub(crate) fn seek(t: &[Token], from: usize, sign: &str, lines: bool) -> usize {
    let code = match sign {
        "in" => 301,
        "by" => 302,
        _ => symbol(sign),
    };
    grammar::body_seek(
        from as i64,
        t.len() as i64,
        code,
        lines,
        &mut Effects,
        &Input(t),
    ) as usize
}

pub(crate) fn top_level(t: &[Token], text: &str) -> Option<usize> {
    let at = seek(t, 0, text, false);
    (at < t.len()).then_some(at)
}

pub(crate) fn selection(t: &[Token], first: usize) -> Option<(usize, usize, usize)> {
    let view = grammar::match_window(first as i64, t.len() as i64, &mut Effects, &Input(t));
    (view.close < t.len() as i64).then_some((
        view.colon as usize,
        view.opening as usize,
        view.close as usize,
    ))
}

pub(crate) struct Arm<'a> {
    pub pattern: &'a [Token],
    pub action: &'a [Token],
    pub block: bool,
}

pub(crate) fn arms(t: &[Token], execute: bool) -> Option<Vec<Arm<'_>>> {
    let input = Input(t);
    let mut out = vec![];
    let mut p = 0;
    let end = t.len() as i64;
    while p < end {
        let view = grammar::case_window(p, end, execute, &mut Effects, &input);
        if view.label == end {
            break;
        }
        if view.next <= p
            || view.arrow == end
            || (execute && !view.block && view.action >= view.until)
        {
            return None;
        }
        out.push(Arm {
            pattern: t.get(view.label as usize..view.arrow as usize)?,
            action: t.get(view.action as usize..view.until as usize)?,
            block: view.block,
        });
        p = view.next;
    }
    Some(out)
}

pub(crate) fn statements(mut t: &[Token]) -> Vec<&[Token]> {
    let mut out = vec![];
    while !t.is_empty() {
        let end = seek(t, 0, ";", true);
        if end > 0 {
            out.push(&t[..end])
        }
        if end == t.len() {
            break;
        }
        t = &t[end + 1..];
    }
    out
}
