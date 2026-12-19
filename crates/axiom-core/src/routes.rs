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
use crate::combinations::Bag;
use crate::model::{Declaration, DocumentModel, Reference, Span, Token};
use crate::structure::{arms, between, closing, selection, span, text_of, top_level};
use serde::Serialize;

/// One place where a set of states is routed, or left open.
#[derive(Clone, Debug, Serialize)]
pub struct Route {
    /// `input` (the cases of a function), `match`, or `choice` (a value).
    pub kind: &'static str,
    /// The declaration the route belongs to, as a dotted path.
    pub owner: String,
    /// Where an open state is shown: the domain, or the name of a value.
    pub start: usize,
    pub end: usize,
    pub members: Vec<Member>,
    /// The members that no case takes.
    pub open: Vec<String>,
    /// The members that more than one case takes.
    pub twice: Vec<String>,
    /// A case or the domain could not be read, so `open` may be incomplete.
    pub unclear: bool,
}

/// One member of a routed set: where it is named, and the case that takes it.
#[derive(Clone, Debug, Serialize)]
pub struct Member {
    pub name: String,
    /// In the domain, when its members are written in this place.
    pub at: Option<Span>,
    /// The label of the case that takes it.
    pub case: Option<Span>,
}

/// The state of one project, namespace or component.
#[derive(Clone, Debug, Serialize)]
pub struct ScopeState {
    pub path: String,
    pub kind: String,
    /// The name in its header.
    pub start: usize,
    pub end: usize,
    /// `stateless`, `effects`, `open` or `unclear`.
    pub state: &'static str,
    pub open: usize,
    pub effects: Vec<String>,
    /// Functions whose effects are not said, and routes that could not be read.
    pub unclear: Vec<String>,
    pub message: String,
}

#[derive(Clone, Debug, Default, Serialize)]
pub struct Routes {
    pub routes: Vec<Route>,
    pub scopes: Vec<ScopeState>,
}

/// One part of a domain: a member, or a whole named set that is not listed.
enum Part {
    Member {
        key: String,
        name: String,
        at: Option<Span>,
    },
    Named(String),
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
                let contract = d.annotation.clone().unwrap_or_default();
                effects.push((d.path.clone(), effects_of(&contract)));
                function_routes(analysis, model, d, &contract, &mut out.routes);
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
        let (state, message) = if open > 0 {
            let s = if open == 1 { "" } else { "s" };
            ("open", format!("{open} open state{s}, not wired yet"))
        } else if !unclear.is_empty() {
            ("unclear", format!("state unclear: {}", unclear.join(", ")))
        } else if !said.is_empty() {
            ("effects", format!("state at the ends: {}", said.join(", ")))
        } else {
            ("stateless", "stateless".to_string())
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

/// The effects a contract says, `Some(vec![])` for `! {}`; None when it says none.
fn effects_of(contract: &[Token]) -> Option<Vec<String>> {
    let at = top_level(contract, "!")?;
    let rest = &contract[at + 1..];
    if rest.first().map(|t| t.text.as_str()) != Some("{") {
        return None;
    }
    Some(
        rest.iter()
            .skip(1)
            .take_while(|t| t.text != "}")
            .filter(|t| t.kind == "id")
            .map(|t| t.text.clone())
            .collect(),
    )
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
    contract: &[Token],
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
            let cases = cases(analysis, d, &body[..=close]);
            if !cases.is_empty() {
                let arrow = top_level(contract, "->").unwrap_or(contract.len());
                let input = &contract[..arrow];
                let (start, end) = match (input.first(), input.last()) {
                    (Some(a), Some(b)) => (a.start, b.end),
                    _ => name_span(model, d),
                };
                routes.push(route(
                    "input", &owner, start, end, analysis, d, input, &cases,
                ));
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
        let cases = cases(analysis, d, &body[open..=close]);
        let (start, end) = match (domain.first(), domain.last()) {
            (Some(a), Some(b)) => (a.start, b.end),
            _ => (t.start, t.end),
        };
        routes.push(route(
            "match", &owner, start, end, analysis, d, domain, &cases,
        ));
    }
}

/// A value whose type is a set of more than one member: decided, or open.
fn choice(analysis: &Analysis, model: &DocumentModel, d: &Declaration) -> Option<Route> {
    let annotation = d.annotation.as_ref().filter(|a| !a.is_empty())?;
    if let Some(bag) = analysis.bag(annotation, d) {
        return combination_choice(model, d, &bag);
    }
    let parts = parts(analysis, annotation, d, 0, true)?;
    let members: Vec<_> = parts
        .into_iter()
        .map(|p| match p {
            Part::Member { name, at, .. } => Some((name, at)),
            Part::Named(_) => None,
        })
        .collect::<Option<_>>()?;
    if members.len() < 2 {
        return None;
    }
    let decided = d.value.as_ref().is_some_and(|v| !v.is_empty());
    let chosen = d.value.as_ref().and_then(|v| scalar(v)).map(|s| s.key);
    let (start, end) = name_span(model, d);
    let mut open = vec![];
    let members = members
        .into_iter()
        .map(|(name, at)| {
            let key = scalar(&[Token {
                start: 0,
                end: 0,
                kind: if name.starts_with('"') {
                    "string"
                } else {
                    "id"
                }
                .into(),
                text: name.clone(),
                content_start: None,
                content_end: None,
            }])
            .map(|s| s.key);
            let case = (decided && key.is_some() && key == chosen).then_some(Span { start, end });
            if !decided {
                open.push(name.clone());
            }
            Member { name, at, case }
        })
        .collect();
    Some(Route {
        kind: "choice",
        owner: d.path.join("."),
        start,
        end,
        members,
        open,
        twice: vec![],
        unclear: false,
    })
}

/// A value of a set of combinations: one of them (`white + black`), or open between all.
fn combination_choice(model: &DocumentModel, d: &Declaration, bag: &Bag) -> Option<Route> {
    let combinations = bag.combinations();
    if combinations.len() < 2 {
        return None;
    }
    let value = d.value.as_ref().filter(|v| !v.is_empty());
    let chosen = value.and_then(|v| bag.exact(v));
    let (start, end) = name_span(model, d);
    let mut open = vec![];
    let members = combinations
        .iter()
        .map(|c| {
            let name = bag.name(c);
            if value.is_none() {
                open.push(name.clone());
            }
            let case = (chosen.as_ref() == Some(c)).then_some(Span { start, end });
            Member {
                name,
                at: None,
                case,
            }
        })
        .collect();
    Some(Route {
        kind: "choice",
        owner: d.path.join("."),
        start,
        end,
        members,
        open,
        twice: vec![],
        // A value that reads as no combination of the set is the checker's to report.
        unclear: value.is_some() && chosen.is_none(),
    })
}

/// What a case label takes.
enum Taken {
    Member(String),
    Parts(Vec<Part>),
    Unknown,
}

/// One case of a block: what its label takes, where it is, and the label itself.
struct Case {
    taken: Taken,
    span: Span,
    label: Vec<Token>,
}

/// The cases of a block `{ … }`: lines of the block whose label ends in `=>`.
fn cases(analysis: &Analysis, owner: &Declaration, block: &[Token]) -> Vec<Case> {
    arms(&block[1..block.len() - 1], false)
        .unwrap_or_default()
        .into_iter()
        .map(|arm| {
            let label = arm.pattern;
            let taken = if label.len() >= 3 && label[1].text == "in" {
                parts(analysis, &label[2..], owner, 0, false).map_or(Taken::Unknown, Taken::Parts)
            } else {
                scalar(label).map_or(Taken::Unknown, |s| Taken::Member(s.key))
            };
            Case {
                taken,
                span: span(label),
                label: label.to_vec(),
            }
        })
        .collect()
}

#[allow(clippy::too_many_arguments)]
fn route(
    kind: &'static str,
    owner: &str,
    start: usize,
    end: usize,
    analysis: &Analysis,
    d: &Declaration,
    domain: &[Token],
    cases: &[Case],
) -> Route {
    let mut out = Route {
        kind,
        owner: owner.into(),
        start,
        end,
        members: vec![],
        open: vec![],
        twice: vec![],
        unclear: false,
    };
    // Each member with the cases that take it.
    let mut taken: Vec<(String, Option<Span>, Vec<&Case>)> = vec![];
    if let Some(bag) = analysis.bag(domain, d) {
        // A set of combinations: every case is a property of a combination.
        let properties: Vec<_> = cases.iter().map(|c| bag.property(&c.label)).collect();
        out.unclear = properties.iter().any(Option::is_none);
        for combination in bag.combinations() {
            let by = cases
                .iter()
                .zip(&properties)
                .filter(|(_, p)| p.as_ref().is_some_and(|p| p.takes(&combination)))
                .map(|(c, _)| c)
                .collect();
            taken.push((bag.name(&combination), None, by));
        }
    } else {
        let Some(parts) = parts(analysis, domain, d, 0, true) else {
            // A single case over this same domain is exhaustive even if
            // its members cannot be enumerated (e.g. a list or set difference).
            if let [case] = cases {
                if matches!(case.label.as_slice(), [name, op, _, ..]
                    if name.kind == "id" && op.text == "in")
                    && case.label[2..].iter().map(|t| &t.text).eq(domain
                        .iter()
                        .filter(|t| t.kind != "newline")
                        .map(|t| &t.text))
                {
                    out.members.push(Member {
                        name: text_of(domain),
                        at: None,
                        case: Some(case.span.clone()),
                    });
                    return out;
                }
            }
            out.unclear = true;
            return out;
        };
        out.unclear = cases.iter().any(|c| matches!(c.taken, Taken::Unknown));
        for part in &parts {
            taken.push(match part {
                Part::Member { key, name, at } => {
                    let by = cases
                        .iter()
                        .filter(|c| match &c.taken {
                            Taken::Member(k) => k == key,
                            Taken::Parts(ps) => ps.iter().any(|p| match p {
                                Part::Member { key: k, .. } => k == key,
                                Part::Named(_) => false,
                            }),
                            Taken::Unknown => false,
                        })
                        .collect();
                    (name.clone(), at.clone(), by)
                }
                Part::Named(name) => {
                    let by = cases
                        .iter()
                        .filter(|c| match &c.taken {
                            Taken::Parts(ps) => {
                                ps.iter().any(|p| matches!(p, Part::Named(n) if n == name))
                            }
                            _ => false,
                        })
                        .collect();
                    (name.clone(), None, by)
                }
            });
        }
    }
    if taken.is_empty() {
        out.unclear = true;
    }
    for (name, at, by) in taken {
        match by.len() {
            0 => out.open.push(name.clone()),
            1 => {}
            _ => out.twice.push(name.clone()),
        }
        out.members.push(Member {
            name,
            at,
            case: by.first().map(|c| c.span.clone()),
        });
    }
    // An unreadable case may be the one that takes what looks open.
    if out.unclear {
        out.open.clear();
    }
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
    // Anything but a union is left to the set arithmetic of the checker.
    let mut level = 0i32;
    let mut pieces = vec![vec![]];
    for t in &ts {
        match t.text.as_str() {
            "{" | "(" | "[" => level += 1,
            "}" | ")" | "]" => level -= 1,
            "&" | "∩" | "\\" if level == 0 => {
                let members = analysis.finite_values(&ts, owner)?;
                return members
                    .into_iter()
                    .map(|name| member(name, None))
                    .collect::<Option<_>>();
            }
            "|" | "∪" if level == 0 => {
                pieces.push(vec![]);
                continue;
            }
            _ => {}
        }
        pieces.last_mut()?.push(t.clone());
    }
    let mut out = vec![];
    for piece in pieces {
        let first = piece.first()?;
        if first.text == "∅" && piece.len() == 1 {
            continue;
        }
        if first.text == "(" && piece.last()?.text == ")" {
            out.extend(parts(
                analysis,
                &piece[1..piece.len() - 1],
                owner,
                depth + 1,
                here,
            )?);
            continue;
        }
        if first.text == "{" && piece.last()?.text == "}" {
            for item in piece[1..piece.len() - 1].split(|t| t.text == ",") {
                if item.is_empty() {
                    continue;
                }
                let s = scalar(item)?;
                let name: String = item.iter().map(|t| t.text.as_str()).collect();
                let at = here.then(|| Span {
                    start: item[0].start,
                    end: item[item.len() - 1].end,
                });
                if !out
                    .iter()
                    .any(|p| matches!(p, Part::Member { key, .. } if *key == s.key))
                {
                    out.push(Part::Member {
                        key: s.key,
                        name,
                        at,
                    });
                }
            }
            continue;
        }
        if piece.iter().any(|t| t.kind != "id" && t.text != ".") {
            return None;
        }
        let path: Vec<String> = piece
            .iter()
            .filter(|t| t.kind == "id")
            .map(|t| t.text.clone())
            .collect();
        let defs = analysis.resolve(&Reference {
            path: path.clone(),
            scope: owner.scope.clone(),
            uri: owner.uri.clone(),
            group: owner.group.clone(),
            start: owner.start,
            end: owner.end,
            role: None,
        });
        match defs.as_slice() {
            [d] if d.kind == "value" && d.annotation.is_none() && d.value.is_some() => {
                out.extend(parts(analysis, d.value.as_ref()?, d, depth + 1, false)?);
            }
            // A type, a builtin or a name that is not found: a set as a whole.
            _ => out.push(Part::Named(path.join("."))),
        }
    }
    Some(out)
}

fn member(name: String, at: Option<Span>) -> Option<Part> {
    let kind = if name.starts_with('"') {
        "string"
    } else if name.chars().next()?.is_ascii_digit() || name.starts_with('-') {
        "number"
    } else {
        "id"
    };
    let s = scalar(&[Token {
        start: 0,
        end: 0,
        kind: kind.into(),
        text: name.clone(),
        content_start: None,
        content_end: None,
    }])?;
    Some(Part::Member {
        key: s.key,
        name,
        at,
    })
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
