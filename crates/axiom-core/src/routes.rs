//! Where the states of a file go, read from the language as it is written.
//!
//! A set with more than one member is a decision still to be taken. It is
//! taken where the text routes it:
//!
//! - a function `f: In -> Out ! {E} = { a => … b => … }` routes its input:
//!   every member of `In` needs a case (`x in Set =>` takes a whole set);
//! - `match subject: {a, b} { a => … b => … }` routes the members it names;
//! - a value `mode: Mode` without a value leaves its state open, while
//!   `mode: Mode = fast` has decided it;
//! - a set of combinations (`2 of Color`, combinations.rs) is routed by
//!   properties: the members of the route are its combinations, and a case
//!   takes every combination its label holds for.
//!
//! A member without a case is an open state: not wired yet. Effects (`! {E}`)
//! are where state is kept or changed, at the ends of the wiring. A part of
//! the description (project, namespace, component) is stateless when nothing
//! in it is open, every function says its effects and none has any.
//!
//! This is passive: nothing is executed, nothing is reported as an error, and
//! a body the reader cannot follow makes its route unclear instead of open.
use crate::analysis::{scalar, Analysis};
use crate::body_reader as grammar;
use crate::model::{Declaration, DocumentModel, Span, Token};
use crate::structure::{
    arms, between, closing, dotted, input_parts, selection, span, table_columns, table_words,
    text_of, top_level, Arm, CaseSource,
};
use std::collections::HashMap;

axiom_records!(routes);

#[derive(Clone, PartialEq, Eq, Hash)]
enum Key {
    Member(String),
    Named(String),
}

struct Part {
    key: Key,
    name: String,
    at: Option<Span>,
}

const CONTAINERS: [&str; 3] = ["project", "namespace", "component"];

/// The routes and the scope states of one document of an analysis.
pub fn routes(analysis: &Analysis, uri: &str) -> Routes {
    let Some(model) = analysis.documents.iter().find(|d| d.source.uri == uri) else {
        return Routes::default();
    };
    let mut out = Routes::default();
    let mut effects: Vec<(Vec<String>, Option<Vec<String>>)> = vec![];
    for d in &model.declarations {
        match d.kind.as_str() {
            "function" => {
                let contract = crate::flow::contract(d);
                function_routes(analysis, model, d, &contract, &mut out.routes);
                effects.push((
                    d.path.clone(),
                    contract.says_effects.then_some(contract.effects),
                ));
            }
            "value" => {
                // A field of a type without a value is not a choice left open:
                // the type says what may be chosen, its instances choose.
                let undecided = d.value.as_ref().is_none_or(|v| v.is_empty());
                let in_type = model
                    .declarations
                    .iter()
                    .any(|t| t.kind == "set" && t.path == d.scope);
                if undecided && in_type {
                    continue;
                }
                if let Some(route) = choice(analysis, model, d) {
                    out.routes.push(route);
                }
            }
            _ => {}
        }
    }
    for c in model
        .declarations
        .iter()
        .filter(|d| CONTAINERS.contains(&d.kind.as_str()))
    {
        let inside = |path: &[String]| path.len() > c.path.len() && path.starts_with(&c.path);
        let owned: Vec<&Route> = out
            .routes
            .iter()
            .filter(|r| inside(&r.owner.split('.').map(String::from).collect::<Vec<_>>()))
            .collect();
        let functions: Vec<_> = effects.iter().filter(|(p, _)| inside(p)).collect();
        if owned.is_empty() && functions.is_empty() {
            continue;
        }
        let open: usize = owned.iter().map(|r| r.open.len()).sum();
        let mut said = vec![];
        let mut unclear = vec![];
        for (path, e) in &functions {
            match e {
                Some(list) => {
                    for name in list {
                        if !said.contains(name) {
                            said.push(name.clone());
                        }
                    }
                }
                None => unclear.push(path.join(".")),
            }
        }
        for r in owned.iter().filter(|r| r.unclear) {
            if !unclear.contains(&r.owner) {
                unclear.push(r.owner.clone());
            }
        }
        use grammar::ScopeStatus::*;
        let (state, message) =
            match grammar::scope_status(open as i64, !unclear.is_empty(), !said.is_empty()) {
                OpenScope => {
                    let s = if open == 1 { "" } else { "s" };
                    ("open", format!("{open} open state{s}, not wired yet"))
                }
                UnknownScope => ("unclear", format!("state unclear: {}", unclear.join(", "))),
                EffectScope => ("effects", format!("state at the ends: {}", said.join(", "))),
                PureScope => ("stateless", "stateless".to_string()),
            };
        let (start, end) = name_span(model, c);
        out.scopes.push(ScopeState {
            path: c.path.join("."),
            kind: c.kind.clone(),
            start,
            end,
            state,
            open,
            effects: said,
            unclear,
            message,
        });
    }
    out
}

fn name_span(model: &DocumentModel, d: &Declaration) -> (usize, usize) {
    model
        .tokens
        .iter()
        .find(|t| t.start >= d.start && t.kind == "id" && t.text == d.name)
        .map_or((d.start, d.start), |t| (t.start, t.end))
}

fn function_routes(
    analysis: &Analysis,
    model: &DocumentModel,
    d: &Declaration,
    contract: &crate::flow::Contract,
    routes: &mut Vec<Route>,
) {
    let Some(value) = d.value.as_ref().filter(|v| !v.is_empty()) else {
        return;
    };
    let body = between(model, value);
    let owner = d.path.join(".");
    // The input: when the body starts with cases, every member needs one.
    if body.first().map(|t| t.text.as_str()) == Some("{") {
        if let Some(close) = closing(body, 0) {
            let cases = arms(&body[1..close], false).unwrap_or_default();
            if !cases.is_empty() {
                let input = &contract.input;
                let (start, end) = match (input.first(), input.last()) {
                    (Some(a), Some(b)) => (a.start, b.end),
                    _ => name_span(model, d),
                };
                let mut table = route(
                    Route::new("input", &owner, start, end),
                    analysis,
                    d,
                    input,
                    &cases,
                );
                if contract.says_effects && contract.effects.is_empty() {
                    table.image = table
                        .literal_image(analysis, d, &contract.output, &cases)
                        .unwrap_or_default();
                }
                routes.push(table);
            }
        }
    }
    // Every `match subject: Domain { … }` in the body.
    for (i, t) in body.iter().enumerate() {
        if t.kind != "id" || t.text != "match" {
            continue;
        }
        let Some((colon, open, close)) = selection(body, i) else {
            continue;
        };
        let domain = &body[colon + 1..open];
        let cases = arms(&body[open + 1..close], false);
        let (start, end) = match (domain.first(), domain.last()) {
            (Some(a), Some(b)) => (a.start, b.end),
            _ => (t.start, t.end),
        };
        let mut result = Route::new("match", &owner, start, end);
        result.subject = body.get(i + 1..colon).filter(|s| !s.is_empty()).map(span);
        if let Some(cases) = cases {
            result = route(result, analysis, d, domain, &cases);
        } else {
            result.unclear = true;
        }
        routes.push(result);
    }
}

/// A value whose type is a set of more than one member: decided, or open.
fn choice(analysis: &Analysis, model: &DocumentModel, d: &Declaration) -> Option<Route> {
    let annotation = d.annotation.as_ref().filter(|a| !a.is_empty())?;
    let value = d.value.as_ref().filter(|v| !v.is_empty());
    let (start, end) = name_span(model, d);
    let mut out = Route::new("choice", &d.path.join("."), start, end);
    if let Some(bag) = analysis.bag(annotation, d) {
        let chosen = value.and_then(|v| bag.exact(v));
        out.unclear = value.is_some() && chosen.is_none();
        for row in bag.combinations() {
            out.choice(
                bag.name(&row),
                None,
                value.is_none(),
                chosen.as_ref() == Some(&row),
            );
        }
    } else {
        let chosen = value.and_then(|v| scalar(v)).map(|s| s.key);
        for part in parts(analysis, annotation, d, 0, true)? {
            let Part {
                key: Key::Member(key),
                name,
                at,
            } = part
            else {
                return None;
            };
            out.choice(name, at, value.is_none(), chosen.as_ref() == Some(&key));
        }
    }
    (out.members.len() >= 2).then_some(out)
}

impl Route {
    fn new(kind: &'static str, owner: &str, start: usize, end: usize) -> Self {
        Self {
            kind,
            owner: owner.into(),
            start,
            end,
            members: vec![],
            rows: vec![],
            image: vec![],
            subject: None,
            open: vec![],
            twice: vec![],
            unclear: false,
        }
    }

    fn literal_image(
        &self,
        analysis: &Analysis,
        d: &Declaration,
        output: &[Token],
        cases: &[Arm<'_>],
    ) -> Option<Vec<Vec<i64>>> {
        if self.unclear
            || !self.open.is_empty()
            || !self.twice.is_empty()
            || cases.len() != self.members.len()
            || cases.len() > 62
        {
            return None;
        }
        let keys = self
            .members
            .iter()
            .map(|m| i64::try_from(m.case.as_ref()?.start).ok())
            .collect::<Option<_>>()?;
        let offsets = cases
            .iter()
            .map(|c| {
                if top_level(c.pattern, "in").is_some() {
                    return None;
                }
                i64::try_from(c.pattern.first()?.start).ok()
            })
            .collect::<Option<Vec<_>>>()?;
        let rows = grammar::compose_rows(offsets.clone(), offsets, keys);
        let values = analysis.literal_outputs(output, d, cases.iter().map(|c| c.action))?;
        Some(grammar::case_image(cases.len() as i64, rows, values))
    }

    fn choice(&mut self, name: String, at: Option<Span>, open: bool, selected: bool) {
        if open {
            self.open.push(name.clone());
        }
        let case = selected.then_some(Span {
            start: self.start,
            end: self.end,
        });
        self.members.push(Member { name, at, case });
    }

    // Two hits suffice. Even a draft with thousands of duplicate rows
    // retains only the first source span for each member.
    fn link<'a>(
        &mut self,
        name: String,
        at: Option<Span>,
        mut hits: impl Iterator<Item = &'a [Token]>,
    ) {
        use grammar::RouteStatus::*;
        let first = hits.next();
        match grammar::route_status(first.is_some(), hits.next().is_some(), self.unclear) {
            MissingRow => self.open.push(name.clone()),
            MultipleRows => self.twice.push(name.clone()),
            OneRow | UnknownRow => {}
        }
        self.members.push(Member {
            name,
            at,
            case: first.map(span),
        });
    }
}

fn keys(analysis: &Analysis, d: &Declaration, label: &[Token]) -> Option<Vec<Key>> {
    if let [_, op, ty @ ..] = label {
        if op.text == "in" {
            return Some(
                parts(analysis, ty, d, 0, false)?
                    .into_iter()
                    .map(|p| p.key)
                    .collect(),
            );
        }
    }
    Some(vec![Key::Member(scalar(label)?.key)])
}

fn route(
    mut out: Route,
    analysis: &Analysis,
    d: &Declaration,
    domain: &[Token],
    cases: &[Arm<'_>],
) -> Route {
    if let Some(bag) = analysis.bag(domain, d) {
        let properties: Vec<_> = cases.iter().map(|c| bag.property(c.pattern)).collect();
        out.unclear = properties.iter().any(Option::is_none);
        for row in bag.combinations() {
            out.link(
                bag.name(&row),
                None,
                cases
                    .iter()
                    .zip(&properties)
                    .filter(|(_, p)| p.as_ref().is_some_and(|p| p.takes(&row)))
                    .map(|(c, _)| c.pattern),
            );
        }
    } else if let Some(tuples) = input_parts(domain)
        .filter(|ds| ds.len() >= 2)
        .and_then(|ds| table_columns(analysis, d, &ds))
        .map(grammar::tuple_labels)
        .filter(|keys| !keys.is_empty())
    {
        // Keep at most two hits per key even for a long unfinished draft.
        let mut rows: HashMap<_, _> = tuples.iter().map(|t| (t, Vec::new())).collect();
        for case in cases {
            if let Some(hits) = table_words(case.pattern).and_then(|key| rows.get_mut(&key)) {
                if hits.len() < 2 {
                    hits.push(case.pattern);
                }
            } else {
                out.unclear = true;
            }
        }
        // A single tuple of parameters may bind the entire domain.
        if cases.len() == 1 && out.unclear {
            return out;
        }
        for key in &tuples {
            let hits = rows.remove(key).unwrap_or_default();
            out.link(format!("({})", key.join(", ")), None, hits.into_iter());
        }
    } else if let Some(parts) = parts(analysis, domain, d, 0, true) {
        let mut rows = HashMap::<Key, Vec<_>>::new();
        for case in cases {
            if let Some(keys) = keys(analysis, d, case.pattern) {
                for key in keys {
                    rows.entry(key).or_default().push(case.pattern);
                }
            } else {
                out.unclear = true;
            }
        }
        for part in parts {
            out.link(
                part.name,
                part.at,
                rows.remove(&part.key).into_iter().flatten(),
            );
        }
    } else if let [case] = cases {
        // An exact domain binder can cover even a non-enumerable alias.
        if matches!(case.pattern, [name, op, _, ..] if name.kind == "id" && op.text == "in")
            && case.pattern[2..].iter().map(|t| &t.text).eq(domain
                .iter()
                .filter(|t| t.kind != "newline")
                .map(|t| &t.text))
        {
            out.link(text_of(domain), None, std::iter::once(case.pattern));
        }
    }
    if out.members.iter().any(|m| m.case.is_some()) {
        out.rows = cases.iter().map(Arm::source).collect();
    }
    out.unclear |= out.members.is_empty();
    out
}

/// The parts of a domain: its members where they can be listed, else the
/// named sets it is made of. `here`: the tokens are in the place being shown,
/// so the members written in them get their span.
fn parts(
    analysis: &Analysis,
    tokens: &[Token],
    owner: &Declaration,
    depth: usize,
    here: bool,
) -> Option<Vec<Part>> {
    if depth > 16 {
        return None;
    }
    let ts: Vec<Token> = tokens
        .iter()
        .filter(|t| t.kind != "newline")
        .cloned()
        .collect();
    if ts.is_empty() {
        return None;
    }
    // The shared cursor skips nested groups. Resolve set arithmetic once.
    if ["&", "∩", "\\"]
        .iter()
        .any(|op| top_level(&ts, op).is_some())
    {
        return Some(
            analysis
                .finite_members(&ts, owner)?
                .into_iter()
                .map(|(k, name)| Part {
                    key: Key::Member(k),
                    name,
                    at: None,
                })
                .collect(),
        );
    }
    let mut rest = ts.as_slice();
    let mut out = vec![];
    loop {
        let bar = top_level(rest, "|");
        let piece = &rest[..bar.unwrap_or(rest.len())];
        match piece.first()?.text.as_str() {
            "∅" if piece.len() == 1 => {}
            "(" if closing(piece, 0) == Some(piece.len() - 1) => {
                out.extend(parts(
                    analysis,
                    &piece[1..piece.len() - 1],
                    owner,
                    depth + 1,
                    here,
                )?);
            }
            "{" if closing(piece, 0) == Some(piece.len() - 1) => {
                for item in piece[1..piece.len() - 1]
                    .split(|t| t.text == ",")
                    .filter(|v| !v.is_empty())
                {
                    out.push(Part {
                        key: Key::Member(scalar(item)?.key),
                        name: item.iter().map(|t| t.text.as_str()).collect(),
                        at: here.then(|| span(item)),
                    });
                }
            }
            _ => {
                let path = dotted(piece)?;
                match analysis.named(&path, owner).as_slice() {
                    [d] if d.kind == "value" && d.annotation.is_none() && d.value.is_some() => {
                        out.extend(parts(analysis, d.value.as_ref()?, d, depth + 1, false)?)
                    }
                    _ => {
                        let name = path.join(".");
                        out.push(Part {
                            key: Key::Named(name.clone()),
                            name,
                            at: None,
                        });
                    }
                }
            }
        }
        let Some(at) = bar else { break };
        rest = &rest[at + 1..];
    }
    let mut seen = std::collections::HashSet::new();
    out.retain(|p| seen.insert(p.key.clone()));
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;

    fn of(text: &str) -> Routes {
        let model = parse_source(Source {
            uri: "file:///a.axiom".into(),
            text: text.into(),
            group: None,
        });
        routes(&analyze_documents(vec![model]), "file:///a.axiom")
    }

    #[test]
    fn inverse_images_keep_source_order_and_require_a_total_pure_table() {
        let text = r#"T = {pending, received, failed}
f: T -> Text ! {} = { failed => "none"; received => return "name"; pending => "n\u006fne" }"#;
        let r = of(text);
        assert_eq!(r.routes[0].image, [vec![0, 2], vec![1]]);
        assert_eq!(r.routes[0].rows[2].at.start, text.rfind("pending").unwrap());
        for bad in [
            text.replace("pending =>", "failed =>"),
            text.replace("pending =>", "other =>"),
            text.replace("failed =>", "x in T =>"),
            text.replace("! {}", "! {Storage}"),
            text.replace("! {}", ""),
            text.replace("return \"name\"", "read()"),
            text.replace("return \"name\"", "true"),
            text.replace("return \"name\"", "{ return \"name\" }"),
            text.replace("received => return \"name\";", ""),
        ] {
            assert!(of(&bad).routes[0].image.is_empty(), "{bad}");
        }
    }

    #[test]
    fn product_image_and_repeated_inputs_are_different() {
        let text = "T = {a,b}\nf: (T, Bool) -> Integer ! {} = { (b, true) => -1; (a, false) => 2; (a, true) => -1; (b, false) => 2 }";
        assert_eq!(of(text).routes[0].image, [vec![0, 2], vec![1, 3]]);
        let r = of(&text.replace("(a, true)", "(b, true)"));
        assert!(r.routes[0].image.is_empty());
        assert_eq!(r.routes[0].twice, ["(b, true)"]);
    }

    #[test]
    fn a_shared_alias_does_not_create_a_second_input() {
        let r = of(
            "A = {one, two}\nB = {two, three}\nf: A ∪ B | {four} -> Integer ! {} = { one => 1 }\n",
        );
        assert_eq!(r.routes[0].open, ["two", "three", "four"]);
    }

    #[test]
    fn products_show_missing_and_repeated_inputs_without_running_rows() {
        let src = "Signal = {up, down}\nf: (Signal, Bool) -> Integer ! {} = {\n    (down, true) => 1 / 0\n    (up, false) => 3\n    (down, true) => 4\n}\n";
        let r = of(src);
        let f = &r.routes[0];
        assert!(!f.unclear, "{f:?}");
        assert_eq!(f.open, ["(up, true)", "(down, false)"]);
        assert_eq!(f.twice, ["(down, true)"]);
        let first = f.members[3].case.as_ref().unwrap();
        assert_eq!(first.start, src.find("(down, true)").unwrap());
        let draft = of(&src.replace("(up, false)", "(up, missing)"));
        let d = &draft.routes[0];
        assert!(d.unclear && d.open.is_empty());
        assert_eq!(d.twice, ["(down, true)"]);
    }

    #[test]
    fn product_drafts_keep_the_first_of_many_equal_keys() {
        let rows = "    (true, false) => 0\n".repeat(2048);
        let src = format!(
            "f: (Bool, Bool) -> Integer ! {{}} = {{\n{rows}    (false, missing) => 1\n}}\n"
        );
        let r = of(&src);
        let f = &r.routes[0];
        assert!(f.unclear && f.open.is_empty() && f.image.is_empty());
        assert_eq!(f.twice, ["(true, false)"]);
        assert_eq!(f.members.len(), 4);
        assert_eq!(
            f.members[2].case.as_ref().unwrap().start,
            src.find("(true, false)").unwrap()
        );
    }

    #[test]
    fn product_bindings_and_large_tables_are_not_expanded() {
        for row in ["(a, b)", "(true, false) in (Bool, Bool)"] {
            let r = of(&format!(
                "f: (Bool, Bool) -> Integer ! {{}} = {{ {row} => 0 }}\n"
            ));
            assert!(r.routes[0].open.is_empty() && r.routes[0].members.is_empty());
        }
        let r = of("f: (Bool, Bool, Bool, Bool, Bool, Bool) -> Integer ! {} = { (false, false, false, false, false, false) => 0 }\n");
        assert!(r.routes[0].unclear && r.routes[0].members.is_empty());
    }

    #[test]
    fn choices_keep_the_original_numeric_key() {
        let r = of("Count = {1, 2, 3}\nn: Count = 2\n");
        assert!(r.routes[0].members[1].case.is_some());
    }

    #[test]
    fn a_function_routes_its_input_and_its_matches() {
        let r = of("Port = {hdmi, usbC, aux}\nproject P {\n    namespace N {\n        light: Port -> {on, off} ! {} = {\n            hdmi => on\n            usbC => {\n                match level(): {high, low} {\n                    high => on\n                }\n            }\n        }\n    }\n}\n");
        let input = r.routes.iter().find(|r| r.kind == "input").unwrap();
        assert_eq!(input.owner, "P.N.light");
        assert_eq!(input.open, ["aux"]);
        assert!(
            input.members.iter().all(|m| m.at.is_none()),
            "Port is named, not listed here"
        );
        let m = r.routes.iter().find(|r| r.kind == "match").unwrap();
        assert_eq!(m.open, ["low"]);
        assert!(m.members[0].at.is_some() && m.members[0].case.is_some());
        let n = r.scopes.iter().find(|s| s.path == "P.N").unwrap();
        assert_eq!((n.state, n.open), ("open", 2));
        assert_eq!(n.message, "2 open states, not wired yet");
    }

    #[test]
    fn a_field_of_a_type_is_not_an_open_choice_but_an_instance_is() {
        let r = of("Status = {todo, done}\nRelease {\n    server: Status\n}\nnow Release {\n    server = todo\n}\nRelease later {\n    server: Status\n}\n");
        let open: Vec<_> = r
            .routes
            .iter()
            .filter(|r| r.kind == "choice" && !r.open.is_empty())
            .map(|r| r.owner.as_str())
            .collect();
        assert_eq!(open, ["later.server"]);
    }

    #[test]
    fn every_member_wired_and_no_effect_is_stateless() {
        let r = of("Mode = {fast, slow}\nproject P {\n    pick: Mode -> {a, b} ! {} = {\n        fast => a\n        slow => b\n    }\n}\n");
        assert!(r.routes.iter().all(|r| r.open.is_empty()));
        assert_eq!(r.scopes[0].state, "stateless");
    }

    #[test]
    fn effects_and_unsaid_effects_are_not_stateless() {
        let r = of("Draft\neffect Storage\nproject P {\n    namespace Keep {\n        save: Draft -> {saved, failed} ! {Storage}\n    }\n    namespace Vague {\n        guess: Draft -> Draft\n    }\n}\n");
        let keep = r.scopes.iter().find(|s| s.path == "P.Keep").unwrap();
        assert_eq!(
            (keep.state, keep.message.as_str()),
            ("effects", "state at the ends: Storage")
        );
        let vague = r.scopes.iter().find(|s| s.path == "P.Vague").unwrap();
        assert_eq!(vague.state, "unclear");
        assert_eq!(
            r.scopes.iter().find(|s| s.path == "P").unwrap().state,
            "unclear"
        );
    }

    #[test]
    fn a_value_of_a_set_is_decided_or_open() {
        let r = of("Port = {hdmi, usbC}\nproject P {\n    config c {\n        chosen: Port = hdmi\n        undecided: Port\n    }\n}\n");
        let chosen = r.routes.iter().find(|r| r.owner == "P.c.chosen").unwrap();
        assert!(chosen.open.is_empty());
        assert!(chosen.members[0].case.is_some() && chosen.members[1].case.is_none());
        let undecided = r
            .routes
            .iter()
            .find(|r| r.owner == "P.c.undecided")
            .unwrap();
        assert_eq!(undecided.open, ["hdmi", "usbC"]);
        assert_eq!(r.scopes[0].message, "2 open states, not wired yet");
    }

    #[test]
    fn a_set_of_combinations_is_routed_by_properties() {
        let r = of("Color = {white, black, red}\nPaws = 2 of Color\nproject P {\n    look: Paws -> {plain, mixed, loud} ! {} = {\n        red => loud\n        same, not red => plain\n        white, black => mixed\n    }\n    odd: 2 of Color -> {plain, loud} ! {} = {\n        same => plain\n        red => loud\n    }\n    vague: Paws -> {a} ! {} = {\n        same => a\n        green => a\n    }\n}\n");
        let look = r.routes.iter().find(|r| r.owner == "P.look").unwrap();
        assert_eq!(look.members.len(), 6);
        assert!(
            look.open.is_empty() && look.twice.is_empty() && !look.unclear,
            "{look:?}"
        );
        // A combination shows the case that takes it.
        let red = look
            .members
            .iter()
            .find(|m| m.name == "black + red")
            .unwrap();
        assert_eq!(red.case, look.members.last().unwrap().case);
        let odd = r.routes.iter().find(|r| r.owner == "P.odd").unwrap();
        assert_eq!(odd.open, ["white + black"]);
        assert_eq!(odd.twice, ["red + red"]);
        // A label that is no property of the set: nothing is called open.
        let vague = r.routes.iter().find(|r| r.owner == "P.vague").unwrap();
        assert!(vague.unclear && vague.open.is_empty(), "{vague:?}");
        assert_eq!(r.scopes[0].message, "1 open state, not wired yet");
    }

    #[test]
    fn a_match_over_combinations_is_routed_by_properties_too() {
        let r = of("Color = {white, black}\nproject P {\n    f: Color -> {a, b} ! {} = {\n        c in Color => {\n            match pair(c): 2 of Color {\n                same => return a\n            }\n        }\n    }\n}\n");
        let m = r.routes.iter().find(|r| r.kind == "match").unwrap();
        assert_eq!(m.open, ["white + black"]);
        assert_eq!(m.members.len(), 3);
    }

    #[test]
    fn a_value_of_a_set_of_combinations_is_one_of_them_or_open() {
        let r = of("Color = {white, black}\nproject P {\n    config c {\n        front: 2 of Color = black + white\n        back: 2 of Color\n    }\n}\n");
        let front = r.routes.iter().find(|r| r.owner == "P.c.front").unwrap();
        assert!(front.open.is_empty() && !front.unclear);
        let chosen: Vec<_> = front
            .members
            .iter()
            .filter(|m| m.case.is_some())
            .map(|m| m.name.as_str())
            .collect();
        assert_eq!(chosen, ["white + black"]);
        let back = r.routes.iter().find(|r| r.owner == "P.c.back").unwrap();
        assert_eq!(
            back.open,
            ["white + white", "white + black", "black + black"]
        );
    }

    #[test]
    fn a_member_that_two_cases_take_is_named() {
        let r = of("Port = {hdmi, usbC}\nproject P {\n    f: Port -> {a} ! {} = {\n        hdmi => a\n        usbC => a\n        hdmi => a\n    }\n}\n");
        assert_eq!(r.routes[0].twice, ["hdmi"]);
        assert!(r.routes[0].open.is_empty());
    }

    #[test]
    fn a_case_covering_the_same_non_enumerable_alias_is_exhaustive() {
        let r = of("Term\nExpr = Term[]\nPositive = Natural \\ {0}\ntrace: Expr -> Expr ! {} = {\n    terms in Expr => terms\n}\nkeep: Positive -> Positive ! {} = {\n    n in Positive => n\n}\nunknown: Expr -> Expr ! {} = {\n    x in Positive => x\n}\n");
        for name in ["trace", "keep"] {
            let route = r
                .routes
                .iter()
                .find(|r| r.owner == name && r.kind == "input")
                .unwrap();
            assert!(!route.unclear && route.open.is_empty(), "{route:?}");
            assert!(route.members.iter().any(|m| m.case.is_some()));
        }
        assert!(
            r.routes
                .iter()
                .find(|r| r.owner == "unknown" && r.kind == "input")
                .unwrap()
                .unclear
        );
    }

    #[test]
    fn a_case_that_takes_a_whole_set_and_an_unreadable_case() {
        let r = of("Draft\nInput = Draft | {null}\nproject P {\n    save: Input -> {ok} ! {} = {\n        null => ok\n        draft in Draft => ok\n    }\n    odd: {a, b} -> {ok} ! {} = {\n        a => ok\n        f(x) => ok\n    }\n}\n");
        let save = r.routes.iter().find(|r| r.owner == "P.save").unwrap();
        assert!(save.open.is_empty() && !save.unclear, "{save:?}");
        let odd = r.routes.iter().find(|r| r.owner == "P.odd").unwrap();
        assert!(odd.unclear && odd.open.is_empty(), "{odd:?}");
    }
}
