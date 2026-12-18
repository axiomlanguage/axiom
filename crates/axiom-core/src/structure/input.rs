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
        sign if sign.len() == 3 => crate::parser::set_symbol(sign).unwrap_or(0),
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

pub(crate) fn path_end(t: &[Token], first: usize) -> usize {
    grammar::path_end(first as i64, t.len() as i64, false, &mut Effects, &Input(t)) as usize
}

pub(crate) fn path_names(t: &[Token]) -> Vec<String> {
    t.iter()
        .filter(|t| t.kind == "id")
        .map(|t| t.text.clone())
        .collect()
}

pub(crate) fn path_tokens(t: &[Token], rule: grammar::PathRule) -> Option<&[Token]> {
    let first = grammar::path_start(0, t.len() as i64, rule, &mut Effects, &Input(t)) as usize;
    t.get(first..).filter(|path| !path.is_empty())
}

pub(crate) fn dotted(t: &[Token]) -> Option<Vec<String>> {
    path_tokens(t, grammar::PathRule::BarePath).map(path_names)
}

pub(crate) fn named_paths(t: &[Token]) -> Vec<(Vec<String>, usize, usize)> {
    let mut paths = vec![];
    let mut p = 0;
    while p < t.len() as i64 {
        let span = grammar::next_type_path(p, t.len() as i64, &mut Effects, &Input(t));
        let path = &t[span.first as usize..span.end as usize];
        if let (Some(a), Some(b)) = (path.first(), path.last()) {
            paths.push((path_names(path), a.start, b.end));
        }
        p = span.end;
    }
    paths
}

/// A qualified call keeps its original argument slice. A passive
/// workflow can still display the call while an argument is missing.
pub(crate) fn call(t: &[Token]) -> Option<(Vec<String>, &[Token])> {
    let open = grammar::call_opening(0, t.len() as i64, &mut Effects, &Input(t)) as usize;
    let args = t.get(open + 1..t.len().checked_sub(1)?)?;
    Some((path_names(&t[..open]), args))
}

pub(crate) fn input_parts(t: &[Token]) -> Option<Vec<&[Token]>> {
    let span = grammar::input_window(0, t.len() as i64, &mut Effects, &Input(t));
    comma_parts(t.get(span.first as usize..span.end as usize)?, false)
}

pub(crate) fn comma_parts(t: &[Token], trailing: bool) -> Option<Vec<&[Token]>> {
    let end = t.len() as i64;
    let mut p = grammar::body_start(0, end, &mut Effects, &Input(t));
    let mut parts = vec![];
    while p < end {
        let item = grammar::comma_item(p, end, trailing, &mut Effects, &Input(t));
        if !item.valid || item.next <= p {
            return None;
        }
        parts.push(t.get(item.first as usize..item.until as usize)?);
        p = item.next;
    }
    Some(parts)
}

// Bind the complete call before either code generation or evaluation
// visits an argument. Preserve source order, including reordered labels.
pub(crate) fn field_inputs<'a>(
    keys: &[&str],
    args: &[&'a [Token]],
) -> Result<Vec<(usize, &'a [Token])>, String> {
    use crate::name_policy::{field_choice, FieldChoice::*};
    let labeled = |arg: &&[Token]| arg.get(1).is_some_and(|t| t.text == ":");
    let named = args.first().is_some_and(labeled);
    let mut seen = vec![false; keys.len()];
    let mut result = Vec::with_capacity(args.len());
    for (position, arg) in args.iter().enumerate() {
        let (index, expression) =
            match field_choice(named, labeled(arg), position as i64, keys.len() as i64) {
                FieldByPosition => (position, *arg),
                FieldByName => {
                    let key = &arg[0].text;
                    let index = keys
                        .iter()
                        .position(|k| *k == key)
                        .ok_or_else(|| format!("unknown field {key}"))?;
                    (index, &arg[2..])
                }
                MixedFields => return Err("use either named or positional fields".into()),
                ExcessField => return Err("too many fields".into()),
            };
        if seen[index] {
            return Err(format!("{} is given twice", keys[index]));
        }
        if expression.is_empty() {
            return Err(format!("{} has no value", keys[index]));
        }
        seen[index] = true;
        result.push((index, expression));
    }
    Ok(result)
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

    fn body_touch<E: Terminal + Storage>(&self, p: i64, q: i64, _: &mut E) -> bool {
        self.0
            .get(p as usize)
            .zip(self.0.get(q as usize))
            .is_some_and(|(a, b)| a.end == b.start)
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

pub(crate) enum Over<'a> {
    List(&'a [Token]),
    Range(&'a [Token], &'a [Token], Option<&'a [Token]>),
}

pub(crate) struct Loop<'a> {
    pub item: &'a str,
    pub over: Over<'a>,
    pub inside: &'a [Token],
    pub next: usize,
}

pub(crate) fn loop_parts(t: &[Token], first: usize) -> Option<Loop<'_>> {
    let w = grammar::loop_window(first as i64, t.len() as i64, &mut Effects, &Input(t));
    let (open, close) = (w.opening as usize, w.close as usize);
    let (dots, by) = (w.dots as usize, w.step_at as usize);
    let input = t.get(w.first as usize..dots)?;
    Some(Loop {
        item: &t.get(w.item as usize)?.text,
        over: if dots == open {
            Over::List(input)
        } else {
            let step = if by == open {
                None
            } else {
                Some(t.get(by + 1..open)?)
            };
            Over::Range(input, t.get(dots + 2..by)?, step)
        },
        inside: t.get(open + 1..close)?,
        next: close + 1,
    })
}

pub(crate) struct Control<'a> {
    pub condition: Option<&'a [Token]>,
    pub inside: &'a [Token],
    pub next: usize,
    pub other: Option<usize>,
}

pub(crate) fn control(t: &[Token], first: usize) -> Option<Control<'_>> {
    let w = grammar::control_window(first as i64, t.len() as i64, &mut Effects, &Input(t));
    let (open, close) = (w.opening as usize, w.close as usize);
    let condition = t.get(w.condition as usize..open)?;
    Some(Control {
        condition: (!condition.is_empty()).then_some(condition),
        inside: t.get(open + 1..close)?,
        next: close + 1,
        other: (w.other < t.len() as i64).then_some(w.other as usize),
    })
}

pub(crate) fn branches(t: &[Token], mut at: usize) -> Option<(Vec<Control<'_>>, usize)> {
    let mut all = Vec::new();
    loop {
        let arm = control(t, at)?;
        let (next, other) = (arm.next, arm.other);
        all.push(arm);
        match other {
            Some(p) if p > at => at = p,
            Some(_) => return None,
            None => return Some((all, next)),
        }
    }
}

pub(crate) fn statement_window(t: &[Token]) -> grammar::StatementWindow {
    grammar::statement_window(0, t.len() as i64, &mut Effects, &Input(t))
}

pub(crate) fn statement_end(t: &[Token], from: usize, separator: u8) -> usize {
    grammar::statement_end(
        from as i64,
        t.len() as i64,
        separator.into(),
        &mut Effects,
        &Input(t),
    ) as usize
}

pub(crate) fn statements(mut t: &[Token]) -> Vec<&[Token]> {
    let mut out = vec![];
    while !t.is_empty() {
        let end = statement_end(t, 0, b';');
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
