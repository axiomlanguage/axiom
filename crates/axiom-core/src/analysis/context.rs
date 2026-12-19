//! Supply known argument and event contexts to the shared member rule.
//! Nothing in the call or handler is evaluated.
use super::{policy, scalar, Analysis};
use crate::{
    events, flow,
    model::{Declaration, DocumentModel, Token},
    parser::{contract_parts, instance_kind},
    structure::{closing, top_level},
};
use std::collections::HashSet;

// Keep commas inside calls, lists and literal sets in the same item.
fn items(mut input: &[Token]) -> Option<Vec<&[Token]>> {
    let mut parts = Vec::new();
    while let Some(i) = top_level(input, ",") {
        if i == 0 {
            return None;
        }
        parts.push(&input[..i]);
        input = &input[i + 1..];
    }
    if input.is_empty() {
        return None;
    }
    parts.push(input);
    Some(parts)
}

fn event_state<'a>(
    a: &Analysis,
    doc: &'a DocumentModel,
    d: &Declaration,
) -> Option<&'a Declaration> {
    if d.annotation.is_some() || d.scope.len() < 2 {
        return None;
    }
    let state = events::value_of_file(doc, &d.name)?;
    let targets = a.named(std::slice::from_ref(&d.name), state);
    if !matches!(targets.as_slice(), [one] if one.uri == state.uri && one.start == state.start) {
        return None;
    }
    let handlers = a.own(doc, &d.scope);
    let [handler] = handlers.as_slice() else {
        return None;
    };
    if handler.kind != "set" {
        return None;
    }
    let owners = a.own(doc, &handler.scope);
    let [part] = owners.as_slice() else {
        return None;
    };
    if !instance_kind(&part.kind) {
        return None;
    }
    let ty = a.set_of(part)?;
    if !events::is_event(a, &ty, &handler.name) {
        return None;
    }
    let mut field = ty.path;
    field.push(handler.name.clone());
    (a.own(a.model(&ty.uri)?, &field).len() == 1).then_some(state)
}

pub(super) fn members(a: &Analysis, doc: &DocumentModel) -> HashSet<(usize, usize)> {
    let mut found = HashSet::new();
    for d in &doc.declarations {
        let Some(value) = d.value.as_deref().filter(|_| d.kind == "value") else {
            continue;
        };
        let unique = std::cell::OnceCell::new();
        let mut mark = |item: &[Token],
                        domain: &[Token],
                        owner: &Declaration,
                        expected: usize,
                        supplied: usize| {
            let [word] = item else { return };
            // An independently declared import still needs its own resolution
            // diagnostic if its binding is unavailable or ambiguous.
            if doc
                .imports
                .iter()
                .any(|i| i.scope.is_empty() && i.bindings.iter().any(|b| b.local == word.text))
            {
                return;
            }
            let Some(member) = scalar(item) else { return };
            // Compare canonical keys of the resulting finite set, including
            // quoted equivalents and after any set difference.
            let listed = a
                .finite_members(domain, owner)
                .is_some_and(|names| names.iter().any(|(key, _)| key == &member.key));
            if policy::accept_member(policy::ContextFacts {
                direct: word.kind == "id",
                unique: *unique.get_or_init(|| a.own(doc, &d.path).len() == 1),
                expected: expected as i64,
                supplied: supplied as i64,
                listed,
            }) {
                found.insert((word.start, word.end));
            }
        };
        if let Some((path, given)) = flow::call(value) {
            if value.last().is_none_or(|t| t.text != ")") {
                continue;
            }
            let functions = a.named(&path, d);
            let [function] = functions.as_slice() else {
                continue;
            };
            if function.kind != "function" {
                continue;
            }
            let Some(contract) = function.annotation.as_deref().and_then(contract_parts) else {
                continue;
            };
            if contract.output.is_empty() {
                continue;
            }
            let input = match contract.input {
                [left, inside @ .., right]
                    if left.text == "("
                        && right.text == ")"
                        && closing(contract.input, 0) == Some(contract.input.len() - 1) =>
                {
                    inside
                }
                other => other,
            };
            let (Some(params), Some(args)) = (items(input), items(given)) else {
                continue;
            };
            for (item, param) in args.iter().zip(&params) {
                mark(item, param, function, params.len(), args.len());
            }
        } else if matches!(value, [one] if one.kind == "id") {
            let Some(state) = event_state(a, doc, d) else {
                continue;
            };
            if let Some(domain) = &state.annotation {
                mark(value, domain, state, 1, 1);
            }
        }
    }
    found
}
