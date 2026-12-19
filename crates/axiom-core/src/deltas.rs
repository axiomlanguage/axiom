//! Targets: a state to reach, the state that is, and what lies between
//! (docs/sketch/34-targets.axiom, after sketches 17 and 26).
//!
//! A type is the set of the states its fields can take. `now Type { … }`
//! says which one is, `target Type name { … }` which one shall be. What lies
//! between is derived and never typed: every field the target states and
//! `now` does not have yet is one step.
//!
//! A target is split by writing instances of its type inside it. Each part is
//! a smaller target, and together the parts have to give what the target
//! states: a step no part gives is a gap, a field a part sets and the target
//! does not state is a surplus. A part can be split again.
//!
//! Whether a target is reached is read, not typed: `done` when `now` has
//! everything it states, `next` when it can be worked on, `later` while
//! something it `uses` is not done.
//!
//! Passive like the routes: nothing is executed and nothing is an error.
use crate::analysis::{plain_path, scalar, Analysis};
use crate::model::{Declaration, DocumentModel};
use crate::parser::instance_kind;
use crate::target_plan as plan;
use std::collections::{HashMap, HashSet};

axiom_records!(deltas);

// Keep the display spelling separately from the canonical comparison key.
type Present = HashMap<String, (String, String)>;

/// Parts inside parts are read this deep; deeper ones are left out.
const DEPTH: usize = 16;

struct Reader<'a> {
    analysis: &'a Analysis,
    model: &'a DocumentModel,
    children: HashMap<&'a [String], Vec<&'a Declaration>>,
}

impl<'a> Reader<'a> {
    fn children(&self, d: &Declaration) -> impl Iterator<Item = &'a Declaration> + '_ {
        self.children
            .get(d.path.as_slice())
            .into_iter()
            .flatten()
            .copied()
    }

    /// The type an instance is a state of, when its name resolves to one.
    fn type_of(&self, d: &Declaration) -> Option<Declaration> {
        let path = plain_path(d.annotation.as_deref()?)?;
        let found = self.analysis.named(&path, d);
        let [ty]: [Declaration; 1] = found.try_into().ok()?;
        (ty.kind == "set").then_some(ty)
    }
    fn same(a: &Declaration, b: &Declaration) -> bool {
        a.uri == b.uri && a.start == b.start
    }
    fn steps(&self, d: &Declaration, now: &Present) -> Vec<Step> {
        self.children(d)
            .filter(|f| f.kind == "value")
            .filter_map(|f| {
                let tokens = f.value.as_deref()?;
                let words: Vec<_> = tokens
                    .iter()
                    .filter(|t| t.kind != "newline")
                    .map(|t| t.text.as_str())
                    .collect();
                if words.is_empty() {
                    return None;
                }
                let to = words.join(" ");
                let key = scalar(tokens).map_or_else(|| to.clone(), |s| s.key);
                let prior = now.get(&f.name);
                Some(Step {
                    field: f.name.clone(),
                    start: f.start,
                    end: f.end,
                    from: prior.map(|(_, text)| text.clone()),
                    reached: prior.is_some_and(|(k, _)| k == &key),
                    key,
                    to,
                })
            })
            .collect()
    }
    /// The state that is, for a target of `ty`: the `now` of that type whose
    /// place is nearest around the target.
    fn now(&self, ty: &Declaration, target: &Declaration) -> Present {
        self.model
            .declarations
            .iter()
            .filter(|n| n.kind == "now" && target.scope.starts_with(&n.scope))
            .filter(|n| self.type_of(n).is_some_and(|t| Self::same(&t, ty)))
            .max_by_key(|n| n.scope.len())
            .map(|n| {
                // A duplicate field in a draft resolves to its first assignment.
                self.steps(n, &Present::new())
                    .into_iter()
                    .rev()
                    .map(|s| (s.field, (s.key, s.to)))
                    .collect()
            })
            .unwrap_or_default()
    }
    /// The instance a declaration is written in, when that is a state of the
    /// same type: then it is a part of it.
    fn holder(&self, d: &Declaration, ty: &Declaration) -> bool {
        self.model.declarations.iter().any(|h| {
            h.path == d.scope
                && instance_kind(&h.kind)
                && h.kind != "now"
                && self.type_of(h).is_some_and(|t| Self::same(&t, ty))
        })
    }
    /// The names after `uses` in the block of a target.
    fn after(&self, d: &Declaration) -> Vec<String> {
        self.model
            .references
            .iter()
            .filter(|r| r.scope == d.path)
            .filter(|r| {
                let i = self.model.tokens.partition_point(|t| t.start < r.start);
                i > 0
                    && self.model.tokens.get(i).is_some_and(|t| t.start == r.start)
                    && self.model.tokens[i - 1].text == "uses"
            })
            .map(|r| r.path.join("."))
            .collect()
    }
    fn read(&self, d: &Declaration, ty: &Declaration, now: &Present, depth: usize) -> Target {
        let steps = self.steps(d, now);
        let parts: Vec<Target> = if depth >= DEPTH {
            vec![]
        } else {
            self.children(d)
                .filter(|p| instance_kind(&p.kind) && p.kind != "now")
                .filter(|p| self.type_of(p).is_some_and(|t| Self::same(&t, ty)))
                .map(|p| self.read(p, ty, now, depth + 1))
                .collect()
        };
        let done = plan::target_reached(
            !steps.is_empty() || !parts.is_empty(),
            steps.iter().all(|s| s.reached),
            parts.iter().all(|t| t.state == "done"),
        );
        let mut target = Target {
            name: d.name.clone(),
            path: d.path.join("."),
            of: d
                .annotation
                .iter()
                .flatten()
                .map(|t| t.text.as_str())
                .collect(),
            start: d.start,
            end: d.end,
            state: plan::target_phase(done, false, false).as_str(),
            steps,
            parts,
            after: self.after(d),
            gaps: vec![],
            surplus: vec![],
            twice: vec![],
        };
        sum(&mut target);
        target
    }
}

// Flatten a branch in source order. Repetition is between distinct
// immediate owners, even when the matching steps are nested.
fn collect<'a>(parts: &'a [Target], out: &mut Vec<(usize, &'a Step)>, owner: Option<usize>) {
    for (i, part) in parts.iter().enumerate() {
        let branch = owner.unwrap_or(i);
        out.extend(part.steps.iter().map(|step| (branch, step)));
        collect(&part.parts, out, Some(branch));
    }
}

fn sum(t: &mut Target) {
    if t.parts.is_empty() {
        return;
    }
    let mut given = vec![];
    collect(&t.parts, &mut given, None);
    // The last owner answers both coverage and "does a later part give this?".
    let last: HashMap<_, _> = given
        .iter()
        .map(|(i, s)| ((&s.field, &s.key), *i))
        .collect();
    let fields: HashSet<_> = t.steps.iter().map(|s| &s.field).collect();
    t.gaps.extend(
        t.steps
            .iter()
            .filter(|s| {
                plan::needs_part(!t.parts.is_empty(), s.reached)
                    && !last.contains_key(&(&s.field, &s.key))
            })
            .cloned(),
    );
    let mut reported = HashSet::new();
    for (i, s) in given {
        if i < last[&(&s.field, &s.key)] {
            let said = plan::assignment_text(s.field.clone(), s.to.clone());
            if reported.insert(said.clone()) {
                t.twice.push(said);
            }
        }
        if !fields.is_empty() && !fields.contains(&s.field) {
            t.surplus.push(Extra {
                part: t.parts[i].name.clone(),
                field: s.field.clone(),
                to: s.to.clone(),
                start: s.start,
                end: s.end,
            });
        }
    }
}

// Snapshot completion before applying dependencies. Repeated names
// resolve to the last sibling. A missing dependency imposes no wait.
fn order(siblings: &mut [Target], held: bool) -> bool {
    let finished: HashMap<_, _> = siblings
        .iter()
        .map(|t| (t.name.clone(), t.state == "done"))
        .collect();
    let (mut waiting, mut ready) = (false, false);
    for t in siblings {
        let done = finished[&t.name];
        let waits = held
            || t.after
                .iter()
                .any(|name| finished.get(name.rsplit('.').next().unwrap_or(name)) == Some(&false));
        let stuck = order(&mut t.parts, plan::hold_parts(done, waits));
        let phase = plan::target_phase(done, waits, stuck);
        t.state = phase.as_str();
        waiting |= phase == plan::TargetPhase::Later;
        ready |= phase == plan::TargetPhase::Next;
    }
    plan::all_waiting(waiting, ready)
}

/// The targets of one document of an analysis, each with its parts.
pub fn deltas(analysis: &Analysis, uri: &str) -> Deltas {
    let Some(model) = analysis.documents.iter().find(|d| d.source.uri == uri) else {
        return Deltas::default();
    };
    if !model.declarations.iter().any(|d| d.kind == "target") {
        return Deltas::default();
    }
    let mut children = HashMap::<&[String], Vec<_>>::new();
    for d in &model.declarations {
        children.entry(&d.scope).or_default().push(d);
    }
    let reader = Reader {
        analysis,
        model,
        children,
    };
    let mut out = Deltas::default();
    for d in model.declarations.iter().filter(|d| d.kind == "target") {
        let Some(ty) = reader.type_of(d) else {
            continue;
        };
        // A target written inside a state of its type is a part and is read with it.
        if reader.holder(d, &ty) {
            continue;
        }
        let now = reader.now(&ty, d);
        out.targets.push(reader.read(d, &ty, &now, 0));
    }
    order(&mut out.targets, false);
    out
}

impl Deltas {
    fn visit(&self, mut show: impl FnMut(&Target, usize)) {
        fn walk(parts: &[Target], depth: usize, show: &mut impl FnMut(&Target, usize)) {
            for t in parts {
                show(t, depth);
                walk(&t.parts, depth + 1, show);
            }
        }
        walk(&self.targets, 0, &mut show);
    }

    pub fn display(&self) -> String {
        let mut out = String::new();
        self.visit(|t, depth| {
            let phase = t.state.parse().expect("phase from targetPhase");
            let pad = "  ".repeat(depth);
            out.push_str(&pad);
            out.push_str(&plan::target_heading(
                phase,
                t.name.clone(),
                t.of.clone(),
                t.after.join(", "),
                depth == 0,
            ));
            out.push('\n');
            let mut line = |text: String| {
                out.push_str(&pad);
                out.push_str("         ");
                out.push_str(&text);
                out.push('\n');
            };
            for s in &t.steps {
                line(plan::step_line(
                    s.field.clone(),
                    s.from.as_deref().unwrap_or("?").into(),
                    s.to.clone(),
                    s.reached,
                ));
            }
            for s in &t.gaps {
                line(plan::gap_line(s.field.clone(), s.to.clone()));
            }
            for s in &t.surplus {
                line(plan::surplus_line(
                    s.part.clone(),
                    s.field.clone(),
                    s.to.clone(),
                ));
            }
            for s in &t.twice {
                line(plan::twice_line(s.clone()));
            }
        });
        out
    }
}

/// What the sum rule found, for `axiom check`: (start, end, code, message).
pub fn notes(deltas: &Deltas) -> Vec<(usize, usize, &'static str, String)> {
    let mut out = vec![];
    deltas.visit(|t, _| {
        for s in &t.gaps {
            out.push((
                t.start,
                t.end,
                "target-gap",
                plan::gap_note(t.name.clone(), s.field.clone(), s.to.clone()),
            ));
        }
        for s in &t.surplus {
            out.push((
                s.start,
                s.end,
                "target-surplus",
                plan::surplus_note(t.name.clone(), s.part.clone(), s.field.clone()),
            ));
        }
        for s in &t.twice {
            out.push((
                t.start,
                t.end,
                "target-twice",
                plan::twice_note(t.name.clone(), s.clone()),
            ));
        }
    });
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;

    const URI: &str = "file:///workspace/plan.axiom";
    const EDITOR: &str = "Built = {missing, built}\nEditor {\n    serve: Built, views: {none, braces, both}\n    colours: {model, core}, find: Built\n}\nnow Editor {\n    serve = built, views = both, colours = model, find = missing\n}\n";

    fn read(body: &str) -> (Deltas, Vec<(String, String)>) {
        let a = analyze(vec![Source {
            uri: URI.into(),
            text: format!("{EDITOR}{body}"),
            group: Some("workspace".into()),
        }]);
        let found = a
            .findings
            .get(URI)
            .into_iter()
            .flatten()
            .map(|f| (f.code.clone(), f.message.clone()))
            .collect();
        (deltas(&a, URI), found)
    }
    fn step(s: &Step) -> String {
        format!(
            "{}: {} -> {}{}",
            s.field,
            s.from.as_deref().unwrap_or("?"),
            s.to,
            if s.reached { " (reached)" } else { "" }
        )
    }

    #[test]
    fn a_target_is_the_difference_to_now() {
        let (d, found) = read("target Editor Answers {\n    serve = built, colours = core\n}\n");
        assert_eq!(found, []);
        let [t] = d.targets.as_slice() else {
            panic!("{d:?}");
        };
        assert_eq!(
            (t.name.as_str(), t.of.as_str(), t.state),
            ("Answers", "Editor", "next")
        );
        let steps: Vec<_> = t.steps.iter().map(step).collect();
        assert_eq!(
            steps,
            ["serve: built -> built (reached)", "colours: model -> core"]
        );
        // What `now` has already is reached, in quotes or not.
        let (d, _) = read("target Editor Served {\n    serve = \"built\"\n}\n");
        assert_eq!(d.targets[0].state, "done");
        // Without a `now` every step is open.
        let a = analyze(vec![Source {
            uri: URI.into(),
            text: "Cat {\n    paw: {white, black}\n}\ntarget Cat Painted {\n    paw = black\n}\n"
                .into(),
            group: None,
        }]);
        let d = deltas(&a, URI);
        assert_eq!(step(&d.targets[0].steps[0]), "paw: ? -> black");
        assert_eq!(d.targets[0].state, "next");
    }

    #[test]
    fn the_parts_of_a_target_give_what_it_states() {
        let split = "target Editor Shipped {\n    colours = core, find = built\n    Editor Answers {\n        colours = core\n    }\n    Editor Selections {\n        find = built\n        uses Answers\n    }\n}\n";
        let (d, found) = read(split);
        assert_eq!(found, []);
        let t = &d.targets[0];
        assert_eq!(t.state, "next");
        let parts: Vec<_> = t
            .parts
            .iter()
            .map(|p| (p.name.as_str(), p.state, p.after.join(",")))
            .collect();
        assert_eq!(
            parts,
            [
                ("Answers", "next", String::new()),
                ("Selections", "later", "Answers".to_string())
            ]
        );
        assert!(t.gaps.is_empty() && t.surplus.is_empty() && t.twice.is_empty());

        // A step no part gives is a gap; a field no target states is a surplus.
        let (d, found) = read("target Editor Shipped {\n    colours = core, find = built\n    Editor Answers {\n        colours = core, views = braces\n    }\n}\n");
        let t = &d.targets[0];
        assert_eq!(
            t.gaps.iter().map(step).collect::<Vec<_>>(),
            ["find: missing -> built"]
        );
        assert_eq!(t.surplus.len(), 1);
        assert_eq!(
            (t.surplus[0].part.as_str(), t.surplus[0].field.as_str()),
            ("Answers", "views")
        );
        assert_eq!(
            found,
            [
                (
                    "target-gap".to_string(),
                    "No part of Shipped gives find = built.".to_string()
                ),
                (
                    "target-surplus".to_string(),
                    "Answers sets views, which Shipped does not state.".to_string()
                ),
            ]
        );

        // Two parts that give the same step are named.
        let (d, found) = read("target Editor Shipped {\n    Editor A {\n        find = built\n    }\n    Editor B {\n        find = built\n    }\n}\n");
        assert_eq!(d.targets[0].twice, ["find = built"]);
        assert_eq!(found[0].0, "target-twice");
    }

    #[test]
    fn a_part_is_split_again_and_states_follow_now() {
        let body = "target Editor Shipped {\n    Editor Served {\n        serve = built\n    }\n    Editor Answers {\n        colours = core, find = built\n        uses Served\n        Editor Colours {\n            colours = core\n        }\n        Editor Find {\n            find = built\n            uses Colours\n        }\n    }\n}\n";
        let (d, found) = read(body);
        assert_eq!(found, []);
        let t = &d.targets[0];
        assert_eq!(
            (t.parts[0].name.as_str(), t.parts[0].state),
            ("Served", "done")
        );
        let answers = &t.parts[1];
        assert_eq!(answers.state, "next");
        assert_eq!(answers.path, "Shipped.Answers");
        let inner: Vec<_> = answers
            .parts
            .iter()
            .map(|p| (p.name.as_str(), p.state))
            .collect();
        assert_eq!(inner, [("Colours", "next"), ("Find", "later")]);
        // Nothing that is no state of the type is a part, and another
        // target is a target of its own.
        let (d, _) = read("Cat\ntarget Editor A {\n    find = built\n    Cat tom\n}\ntarget Editor B {\n    colours = core\n    uses A\n}\n");
        let names: Vec<_> = d
            .targets
            .iter()
            .map(|t| (t.name.as_str(), t.state, t.parts.len()))
            .collect();
        assert_eq!(names, [("A", "next", 0), ("B", "later", 0)]);
    }
}
