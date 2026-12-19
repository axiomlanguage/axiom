//! A function as a workflow: nodes with ports, and the wires between them
//! (docs/sketch/36-workflow.axiom).
//!
//! The text stays the source. A function with a body is a workflow: its input
//! is the trigger, a call is an action, a `match` is a decision with one port
//! per member, and what a branch ends in is an end. The graph is read from the
//! body as it is written, with the place of every part, so a visual editor can
//! select the text of a node and change it by replacing exactly that place.
//!
//! - `f: In -> Out ! {E} = { … }`: the trigger, one port per case;
//! - `match g(x): {a, b} { … }`: the action `g`, one port per member;
//! - `match x: Set { … }`: a decision over a value;
//! - `let y = g(x)` inside `{ … }`: an action that is followed by the next line;
//! - `return g(x)`: an action whose result leaves the workflow;
//! - `return a`, or `a` alone: an end.
//!
//! Anything else is a node of kind `source` that shows its text: it is never
//! dropped and never rewritten. Passive like the routes: nothing is executed.
use crate::analysis::{plain_path, Analysis};
use crate::model::{Declaration, Span, Token};
use crate::routes::{routes, Route};
use crate::structure::{
    arms, between, call, closing, selection, span, statements, text_of, top_level,
};
use std::collections::{BTreeSet, HashMap};

axiom_records!(flow);

pub(crate) struct Contract {
    pub(crate) input: Vec<Token>,
    pub(crate) output: Vec<Token>,
    pub(crate) effects: Vec<String>,
    /// The contract says what it touches, be it nothing: it has a `!`.
    pub(crate) says_effects: bool,
    /// Where it is written.
    at: Option<Span>,
}

pub(crate) fn contract(d: &Declaration) -> Contract {
    let tokens: Vec<Token> = d
        .annotation
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline")
        .cloned()
        .collect();
    let arrow = top_level(&tokens, "->");
    let bang = top_level(&tokens, "!");
    let end = bang.unwrap_or(tokens.len());
    Contract {
        input: tokens[..arrow.unwrap_or(end).min(end)].to_vec(),
        output: arrow.map_or(vec![], |a| tokens[(a + 1).min(end)..end].to_vec()),
        says_effects: bang.is_some(),
        at: (!tokens.is_empty()).then(|| span(&tokens)),
        effects: bang.map_or(vec![], |b| {
            tokens[b + 1..]
                .iter()
                .filter(|t| t.kind == "id")
                .map(|t| t.text.clone())
                .collect()
        }),
    }
}

fn trimmed(tokens: &[Token]) -> &[Token] {
    let from = tokens
        .iter()
        .position(|t| t.kind != "newline")
        .unwrap_or(tokens.len());
    let to = tokens
        .iter()
        .rposition(|t| t.kind != "newline")
        .map_or(from, |i| i + 1);
    &tokens[from..to]
}

fn solid(tokens: &[Token]) -> Vec<Token> {
    tokens
        .iter()
        .filter(|t| t.kind != "newline")
        .cloned()
        .collect()
}

type Names = HashMap<String, (Vec<Token>, Declaration)>;

struct Reader<'a> {
    depth: usize,
    analysis: &'a Analysis,
    owner: &'a Declaration,
    routes: &'a [Route],
    path: String,
    output: Vec<Token>,
    /// What the workflow says it touches; `None` when it does not say.
    effects: Option<Vec<String>>,
    results: Vec<String>,
    names: BTreeSet<String>,
    nodes: Vec<Node>,
}

impl Reader<'_> {
    fn function(&self, path: &[String]) -> Option<Declaration> {
        let found = self.analysis.named(path, self.owner);
        match found.as_slice() {
            [d] if d.kind == "function" => Some(d.clone()),
            _ => None,
        }
    }
    /// Whether every state of `a` is one of `b`. `None` when it is not decided.
    fn fits(
        &self,
        a: &[Token],
        home: &Declaration,
        b: &[Token],
        other: &Declaration,
    ) -> Option<bool> {
        let listed = (
            self.analysis.finite_values(a, home),
            self.analysis.finite_values(b, other),
        );
        if let (Some(a), Some(b)) = listed {
            return Some(a.iter().all(|m| b.contains(m)));
        }
        let (a, b) = (plain_path(a)?, plain_path(b)?);
        let (a, b) = (
            self.analysis.named(&a, home),
            self.analysis.named(&b, other),
        );
        match (a.as_slice(), b.as_slice()) {
            ([a], [b]) => Some(a.uri == b.uri && a.start == b.start),
            _ => None,
        }
    }
    /// The members of a route that no case takes, found by the place of its set.
    fn open(&self, kind: &str, at: usize) -> Vec<String> {
        self.routes
            .iter()
            .find(|r| r.kind == kind && r.owner == self.path && r.start == at)
            .map_or(vec![], |r| r.open.clone())
    }
    /// The cases of a block (its braces included) as ports.
    fn cases(&mut self, tokens: &[Token], id: &str, names: &Names) -> Vec<Port> {
        let inner = &tokens[1..tokens.len() - 1];
        let mut ports = vec![];
        for arm in arms(inner, false).unwrap_or_default() {
            let label = arm.pattern;
            let body = trimmed(arm.action);
            let name = text_of(label);
            // `x in Set` binds a name the branch can pass on.
            let mut inside = names.clone();
            if let Some(at) = top_level(label, "in") {
                if let [bound] = &label[..at] {
                    if bound.kind == "id" {
                        self.names.insert(bound.text.clone());
                        inside.insert(
                            bound.text.clone(),
                            (label[at + 1..].to_vec(), self.owner.clone()),
                        );
                    }
                }
            }
            let to = self.step(body, &format!("{id}/{name}"), &inside);
            ports.push(Port {
                name,
                at: Some(span(label)),
                body: (!body.is_empty()).then(|| span(body)),
                to,
                open: false,
            });
        }
        ports
    }
    /// An action node for a call, without its ports.
    fn action(
        &mut self,
        id: &str,
        whole: &[Token],
        names: &Names,
    ) -> Option<(Node, Option<(Contract, Declaration)>)> {
        let (path, args) = call(whole)?;
        let mut node = Node {
            id: id.to_string(),
            kind: "action",
            label: path.join("."),
            detail: text_of(args),
            start: whole[0].start,
            end: whole[whole.len() - 1].end,
            edit: Some(span(whole)),
            ..Node::default()
        };
        let Some(called) = self.function(&path) else {
            node.notes
                .push(format!("No function is called {} here.", node.label));
            return Some((node, None));
        };
        let said = contract(&called);
        node.input = text_of(&said.input);
        node.output = text_of(&said.output);
        node.effects = said.effects.clone();
        if let Some(allowed) = &self.effects {
            let more: Vec<_> = said
                .effects
                .iter()
                .filter(|e| !allowed.contains(e))
                .cloned()
                .collect();
            if !more.is_empty() {
                node.notes.push(format!(
                    "{} touches {}; {} does not say so.",
                    node.label,
                    more.join(", "),
                    self.owner.name
                ));
            }
        }
        if let [argument] = args {
            if let Some((ty, home)) = names.get(&argument.text) {
                if self.fits(ty, home, &said.input, &called) == Some(false) {
                    node.notes.push(format!(
                        "{} is {}; {} takes {}.",
                        argument.text,
                        text_of(ty),
                        node.label,
                        node.input
                    ));
                }
            }
        }
        Some((node, Some((said, called))))
    }
    fn end(&mut self, id: &str, value: &[Token], whole: &[Token], names: &Names) -> String {
        let mut node = Node {
            id: id.to_string(),
            kind: "end",
            label: text_of(value),
            start: value[0].start,
            end: value[value.len() - 1].end,
            edit: Some(span(value)),
            step: Some(span(whole)),
            ..Node::default()
        };
        if let [one] = value {
            if one.kind == "id"
                && !self.results.is_empty()
                && !names.contains_key(&one.text)
                && !self.results.contains(&one.text)
            {
                node.notes.push(format!(
                    "{} is no member of {}.",
                    one.text,
                    text_of(&self.output)
                ));
            }
        }
        self.nodes.push(node);
        id.to_string()
    }
    /// What a case does, as a node. Returns the node the case leads to.
    fn step(&mut self, tokens: &[Token], id: &str, names: &Names) -> Option<String> {
        let tokens = trimmed(tokens);
        tokens.first()?;
        if self.depth >= 64 {
            return Some(self.source(&solid(tokens), id));
        }
        self.depth += 1;
        let to = self.step_at(tokens, id, names);
        self.depth -= 1;
        to
    }

    fn step_at(&mut self, tokens: &[Token], id: &str, names: &Names) -> Option<String> {
        let first = tokens.first()?;
        if first.text == "{" && closing(tokens, 0) == Some(tokens.len() - 1) {
            return self.lines(&tokens[1..tokens.len() - 1], id, names);
        }
        let whole = solid(tokens);
        if first.text == "match" {
            if let Some((colon, open, _)) =
                selection(tokens, 0).filter(|&(_, _, close)| close + 1 == tokens.len())
            {
                let subject = solid(&tokens[1..colon]);
                let domain = solid(&tokens[colon + 1..open]);
                if !subject.is_empty() && !domain.is_empty() {
                    let (mut node, said) = match self.action(id, &subject, names) {
                        Some(found) => found,
                        None => (
                            Node {
                                id: id.to_string(),
                                kind: "decision",
                                label: text_of(&subject),
                                start: subject[0].start,
                                end: subject[subject.len() - 1].end,
                                edit: Some(span(&subject)),
                                ..Node::default()
                            },
                            None,
                        ),
                    };
                    if node.kind == "decision" {
                        node.detail = text_of(&domain);
                    }
                    if let Some((said, called)) = &said {
                        let gives = self.analysis.finite_values(&said.output, called);
                        let asked = self.analysis.finite_values(&domain, self.owner);
                        if let (Some(gives), Some(asked)) = (gives, asked) {
                            let same = gives.len() == asked.len()
                                && gives.iter().all(|m| asked.contains(m));
                            if !same {
                                node.notes.push(format!(
                                    "{} gives {}; the match says {}.",
                                    node.label,
                                    node.output,
                                    text_of(&domain)
                                ));
                            }
                        }
                    }
                    node.step = Some(span(&whole));
                    node.block = Some(span(&tokens[open..]));
                    node.ports = self.cases(&tokens[open..], id, names);
                    let open_members = self.open("match", domain[0].start);
                    if !open_members.is_empty() {
                        node.notes
                            .push(format!("No case takes {}.", open_members.join(", ")));
                    }
                    for member in open_members {
                        node.ports.push(Port {
                            name: member,
                            at: None,
                            body: None,
                            to: None,
                            open: true,
                        });
                    }
                    self.nodes.push(node);
                    return Some(id.to_string());
                }
            }
        }
        let value: &[Token] = if first.text == "return" {
            &whole[1..]
        } else {
            &whole
        };
        let plain = !value.is_empty()
            && ![
                "let", "var", "match", "if", "for", "each", "while", "todo", "pass",
            ]
            .contains(&value[0].text.as_str())
            && top_level(value, "=").is_none()
            && top_level(value, "=>").is_none();
        if plain {
            if let Some((mut node, said)) = self.action(id, value, names) {
                node.step = Some(span(&whole));
                let result = format!("{id}/end");
                let mut gives = "result".to_string();
                if let Some((said, called)) = &said {
                    if !said.output.is_empty() {
                        gives = text_of(&said.output);
                    }
                    if !self.output.is_empty()
                        && self.fits(&said.output, called, &self.output, self.owner) == Some(false)
                    {
                        node.notes.push(format!(
                            "{} gives {}; {} gives {}.",
                            node.label,
                            gives,
                            self.owner.name,
                            text_of(&self.output)
                        ));
                    }
                }
                node.ports.push(Port {
                    name: String::new(),
                    at: None,
                    body: None,
                    to: Some(result.clone()),
                    open: false,
                });
                self.nodes.push(Node {
                    id: result,
                    kind: "end",
                    label: gives,
                    start: node.start,
                    end: node.end,
                    ..Node::default()
                });
                self.nodes.push(node);
                return Some(id.to_string());
            }
            return Some(self.end(id, value, &whole, names));
        }
        Some(self.source(&whole, id))
    }

    fn source(&mut self, whole: &[Token], id: &str) -> String {
        self.nodes.push(Node {
            id: id.to_string(),
            kind: "source",
            label: text_of(whole),
            start: whole[0].start,
            end: whole[whole.len() - 1].end,
            step: Some(span(whole)),
            ..Node::default()
        });
        id.to_string()
    }
    /// The lines of a body in braces: each is followed by the next.
    fn lines(&mut self, inner: &[Token], id: &str, names: &Names) -> Option<String> {
        let statements = statements(inner);
        // A line `let y = g(x)` binds what `g` gives for the lines after it.
        let mut names = names.clone();
        let bound = |statement: &[Token]| -> Option<(String, Vec<Token>)> {
            let tokens = solid(statement);
            let named = ["let", "var"].contains(&tokens.first()?.text.as_str())
                && tokens.get(1)?.kind == "id"
                && tokens.get(2)?.text == "=";
            named.then(|| (tokens[1].text.clone(), tokens[3..].to_vec()))
        };
        for statement in &statements {
            if let Some((name, value)) = bound(statement) {
                self.names.insert(name.clone());
                if let Some(called) = call(&value).and_then(|(path, _)| self.function(&path)) {
                    names.insert(name, (contract(&called).output, called));
                }
            }
        }
        let mut next: Option<String> = None;
        for (i, statement) in statements.iter().enumerate().rev() {
            let here = format!("{id}#{i}");
            if i + 1 == statements.len() {
                next = self.step(statement, &here, &names);
                continue;
            }
            let whole = solid(statement);
            let mut node = bound(statement)
                .and_then(|(_, value)| self.action(&here, &value, &names))
                .map(|(node, _)| node)
                .unwrap_or_else(|| Node {
                    id: here.clone(),
                    kind: "source",
                    label: text_of(&whole),
                    start: whole[0].start,
                    end: whole[whole.len() - 1].end,
                    ..Node::default()
                });
            if node.kind == "action" {
                node.detail = format!("{} → {}", node.detail, whole[1].text);
            }
            node.step = Some(span(&whole));
            node.ports.push(Port {
                name: String::new(),
                at: None,
                body: None,
                to: next.take(),
                open: false,
            });
            self.nodes.push(node);
            next = Some(here);
        }
        next
    }
}

fn extent(d: &Declaration) -> usize {
    [&d.annotation, &d.value]
        .into_iter()
        .flatten()
        .filter_map(|tokens| tokens.last())
        .map(|t| t.end)
        .fold(d.end, usize::max)
}

/// The workflows of one file, and every function a workflow can call.
pub fn flows(analysis: &Analysis, uri: &str) -> Flows {
    let Some(model) = analysis.documents.iter().find(|d| d.source.uri == uri) else {
        return Flows::default();
    };
    let found = routes(analysis, uri);
    let mut out = Flows::default();
    for d in model.declarations.iter().filter(|d| d.kind == "function") {
        let said = contract(d);
        let path = d.path.join(".");
        out.actions.push(Action {
            name: d.name.clone(),
            path: path.clone(),
            input: text_of(&said.input),
            output: text_of(&said.output),
            effects: said.effects.clone(),
            gives: analysis.finite_values(&said.output, d).unwrap_or_default(),
            start: d.start,
            end: extent(d),
            contract: said.at.clone(),
            says_effects: said.says_effects,
        });
        let body = between(model, d.value.as_deref().unwrap_or_default());
        if body.first().is_none_or(|t| t.text != "{") || closing(body, 0) != Some(body.len() - 1) {
            continue;
        }
        let mut reader = Reader {
            depth: 1,
            analysis,
            owner: d,
            routes: &found.routes,
            path: path.clone(),
            results: analysis.finite_values(&said.output, d).unwrap_or_default(),
            output: said.output.clone(),
            effects: said.says_effects.then(|| said.effects.clone()),
            names: BTreeSet::new(),
            nodes: vec![],
        };
        let mut trigger = Node {
            id: path.clone(),
            kind: "trigger",
            label: d.name.clone(),
            detail: text_of(&said.input),
            start: d.start,
            end: d.end,
            block: Some(span(body)),
            output: text_of(&said.output),
            effects: said.effects.clone(),
            ..Node::default()
        };
        trigger.ports = reader.cases(body, &path, &Names::new());
        let open = said
            .input
            .first()
            .map_or(vec![], |t| reader.open("input", t.start));
        if !open.is_empty() {
            trigger
                .notes
                .push(format!("No case takes {}.", open.join(", ")));
        }
        for member in open {
            trigger.ports.push(Port {
                name: member,
                at: None,
                body: None,
                to: None,
                open: true,
            });
        }
        let mut nodes = vec![trigger];
        nodes.append(&mut reader.nodes);
        out.flows.push(Flow {
            name: d.name.clone(),
            path,
            start: d.start,
            end: extent(d),
            input: text_of(&said.input),
            output: text_of(&said.output),
            results: reader.results,
            names: reader.names.into_iter().collect(),
            nodes,
        });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;

    const SETS: &str = "Order = {small, large}\nPayment = {paid, declined}\nResult = {shipped, refused, held}\nTicket = {open}\n";

    fn of(body: &str) -> (String, Flows) {
        let text = format!(
            "{SETS}project Shop {{\n    charge: Order -> Payment ! {{Bank}}\n    ship: Order -> {{shipped, held}} ! {{Post}}\n    file: Ticket -> Result ! {{}}\n{body}}}\n"
        );
        let model = parse_source(Source {
            uri: "file:///a.axiom".into(),
            text: text.clone(),
            group: None,
        });
        let flows = flows(&analyze_documents(vec![model]), "file:///a.axiom");
        (text, flows)
    }

    fn node<'a>(flow: &'a Flow, id: &str) -> &'a Node {
        flow.nodes
            .iter()
            .find(|n| n.id == id)
            .unwrap_or_else(|| panic!("no node {id} in {:?}", ids(flow)))
    }

    fn ids(flow: &Flow) -> Vec<&str> {
        flow.nodes.iter().map(|n| n.id.as_str()).collect()
    }

    const HANDLE: &str = "    handle: Order -> Result ! {Bank, Post} = {\n        order in Order => match charge(order): Payment {\n            paid => return ship(order)\n            declined => refused\n        }\n    }\n";

    #[test]
    fn a_function_is_a_trigger_its_calls_are_actions_and_its_results_are_ends() {
        let (text, found) = of(HANDLE);
        assert_eq!(found.actions.len(), 4);
        let charge = found.actions.iter().find(|a| a.name == "charge").unwrap();
        assert_eq!(
            (charge.input.as_str(), charge.output.as_str()),
            ("Order", "Payment")
        );
        assert_eq!(charge.gives, ["paid", "declined"]);
        assert_eq!(charge.effects, ["Bank"]);
        assert_eq!(
            found.flows.len(),
            1,
            "only a function with a body is a workflow"
        );
        let flow = &found.flows[0];
        assert_eq!(flow.path, "Shop.handle");
        assert!(text[flow.start..flow.end].starts_with("handle: Order"));
        assert!(text[flow.start..flow.end].ends_with("        }\n    }"));
        assert!(text[charge.start..charge.end].ends_with("! {Bank}"));
        assert_eq!(flow.results, ["shipped", "refused", "held"]);
        assert_eq!(flow.names, ["order"]);
        let trigger = &flow.nodes[0];
        assert_eq!(
            (trigger.kind, trigger.detail.as_str()),
            ("trigger", "Order")
        );
        assert_eq!(trigger.ports.len(), 1);
        assert_eq!(trigger.ports[0].name, "order in Order");
        let action = node(flow, trigger.ports[0].to.as_deref().unwrap());
        assert_eq!(action.id, "Shop.handle/order in Order");
        assert_eq!(
            (action.kind, action.label.as_str(), action.detail.as_str()),
            ("action", "charge", "order")
        );
        assert_eq!(
            (action.input.as_str(), action.output.as_str()),
            ("Order", "Payment")
        );
        assert!(action.notes.is_empty(), "{:?}", action.notes);
        let edit = action.edit.as_ref().unwrap();
        assert_eq!(&text[edit.start..edit.end], "charge(order)");
        let names: Vec<_> = action.ports.iter().map(|p| p.name.as_str()).collect();
        assert_eq!(names, ["paid", "declined"]);
        let body = action.ports[0].body.as_ref().unwrap();
        assert_eq!(&text[body.start..body.end], "return ship(order)");
        let ship = node(flow, "Shop.handle/order in Order/paid");
        assert_eq!((ship.kind, ship.label.as_str()), ("action", "ship"));
        assert!(ship.notes.is_empty(), "{:?}", ship.notes);
        let left = node(flow, ship.ports[0].to.as_deref().unwrap());
        assert_eq!((left.kind, left.label.as_str()), ("end", "{shipped, held}"));
        let refused = node(flow, "Shop.handle/order in Order/declined");
        assert_eq!((refused.kind, refused.label.as_str()), ("end", "refused"));
        let edit = refused.edit.as_ref().unwrap();
        assert_eq!(&text[edit.start..edit.end], "refused");
    }

    #[test]
    fn a_function_says_where_its_contract_is_written() {
        let (text, flows) = of("    plain: Order -> Result\n");
        let place = |name: &str| {
            let action = flows.actions.iter().find(|a| a.name == name).unwrap();
            let at = action.contract.clone().unwrap();
            (&text[at.start..at.end], action.says_effects)
        };
        assert_eq!(place("charge"), ("Order -> Payment ! {Bank}", true));
        assert_eq!(place("ship"), ("Order -> {shipped, held} ! {Post}", true));
        assert_eq!(place("file"), ("Ticket -> Result ! {}", true));
        // A contract that says nothing about effects has no `!`, and that is kept apart from `! {}`.
        assert_eq!(place("plain"), ("Order -> Result", false));
    }

    #[test]
    fn a_member_no_case_takes_is_an_open_port_with_a_note() {
        let (text, found) = of("    handle: Order -> Result ! {Bank} = {\n        order in Order => match charge(order): Payment {\n            paid => shipped\n        }\n    }\n");
        let action = node(&found.flows[0], "Shop.handle/order in Order");
        let open: Vec<_> = action
            .ports
            .iter()
            .filter(|p| p.open)
            .map(|p| p.name.as_str())
            .collect();
        assert_eq!(open, ["declined"]);
        assert_eq!(action.notes, ["No case takes declined."]);
        // What an action touches belongs into the contract of the workflow.
        let (_, pure) = of("    handle: Order -> Result ! {} = {\n        order in Order => match charge(order): Payment {\n            paid => shipped\n            declined => refused\n        }\n    }\n");
        assert_eq!(
            node(&pure.flows[0], "Shop.handle/order in Order").notes,
            ["charge touches Bank; handle does not say so."]
        );
        let block = action.block.as_ref().unwrap();
        assert!(text[block.start..block.end].starts_with('{'));
        assert!(text[block.start..block.end].ends_with('}'));
    }

    #[test]
    fn an_input_of_another_type_and_a_result_outside_the_output_are_named() {
        let (_, found) = of("    handle: Order -> Result ! {Bank} = {\n        order in Order => match file(order): Result {\n            shipped => lost\n            refused => refused\n            held => return charge(order)\n        }\n    }\n");
        let flow = &found.flows[0];
        let file = node(flow, "Shop.handle/order in Order");
        assert_eq!(file.notes, ["order is Order; file takes Ticket."]);
        let lost = node(flow, "Shop.handle/order in Order/shipped");
        assert_eq!(lost.notes, ["lost is no member of Result."]);
        let charge = node(flow, "Shop.handle/order in Order/held");
        assert_eq!(charge.notes, ["charge gives Payment; handle gives Result."]);
        assert!(node(flow, "Shop.handle/order in Order/refused")
            .notes
            .is_empty());
    }

    #[test]
    fn the_lines_of_a_body_follow_each_other_and_what_is_not_read_stays_as_source() {
        let (text, found) = of("    handle: Order -> Result ! {Bank} = {\n        small => {\n            let payment = charge(small)\n            log payment\n            match payment: Payment {\n                paid => shipped\n                declined => while waiting { retry }\n            }\n        }\n        large => held\n    }\n");
        let flow = &found.flows[0];
        assert_eq!(flow.names, ["payment"]);
        let first = node(flow, flow.nodes[0].ports[0].to.as_deref().unwrap());
        assert_eq!(first.id, "Shop.handle/small#0");
        assert_eq!(
            (first.kind, first.label.as_str(), first.detail.as_str()),
            ("action", "charge", "small → payment")
        );
        let second = node(flow, first.ports[0].to.as_deref().unwrap());
        assert_eq!(
            (second.kind, second.label.as_str()),
            ("source", "log payment")
        );
        assert!(second.edit.is_none(), "what is not read is never rewritten");
        let third = node(flow, second.ports[0].to.as_deref().unwrap());
        assert_eq!(
            (third.kind, third.label.as_str(), third.detail.as_str()),
            ("decision", "payment", "Payment")
        );
        let kept = node(flow, "Shop.handle/small#2/declined");
        assert_eq!(kept.kind, "source");
        assert_eq!(&text[kept.start..kept.end], "while waiting { retry }");
        assert_eq!(node(flow, "Shop.handle/large").label, "held");
    }

    #[test]
    fn a_node_keeps_its_id_when_text_is_written_above_it() {
        let (_, before) = of(HANDLE);
        let (_, after) = of(&format!(
            "    // a note\n    extra: Order -> Payment ! {{}}\n{HANDLE}"
        ));
        assert_eq!(ids(&before.flows[0]), ids(&after.flows[0]));
        let (a, b) = (
            node(&before.flows[0], "Shop.handle/order in Order/declined"),
            node(&after.flows[0], "Shop.handle/order in Order/declined"),
        );
        assert!(b.start > a.start);
    }
}
