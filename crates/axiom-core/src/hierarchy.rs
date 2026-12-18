//! An architecture diagram: the instances of a file as boxes inside boxes.
//!
//! Flow charts show logic. Hierarchy diagrams show architecture. What stands
//! inside what is read from the text as it is written:
//!
//! - an instance written inside another (`Host node_a { Cluster k3s { … } }`)
//!   stands inside it;
//! - the files of a folder beside a file of its name go on with the instance
//!   of that name (`lab/pc/node-a.axiom` stands inside `pc` of
//!   `lab/pc.axiom`, crates/axiom-core/src/analysis.rs `continuations`).
//!
//! A field whose value names other instances (`networks = [overlay,
//! lab.lan]`, `agents = [on_the_go.book.node_b]`, `rented = ionos`) crosses
//! the hierarchy: it is a link from the box of the instance to the box of
//! each instance it names. Every other field stays text in its box.
//!
//! Passive like the routes and the workflows: nothing is executed or checked
//! here. Whether a box may stand where it stands (`in Site, Zone`, sketch 44)
//! is `axiom check`'s finding; the diagram draws what is written.
use crate::analysis::{plain_path, Analysis};
use crate::embed::Embed;
use crate::model::{Declaration, DocumentModel, Span, Token};
use std::collections::{HashMap, HashSet};

/// How deep boxes are read inside each other, and how many are read at all:
/// a folder that goes on with itself cannot make the diagram endless.
const DEEPEST: usize = 32;
const MOST: usize = 2000;

axiom_records!(hierarchy);

/// The diagram of the file `uri`: its instances and everything the analysis
/// reads in the folders that go on with them.
pub fn hierarchy(analysis: &Analysis, uri: &str) -> Hierarchy {
    let mut out = Hierarchy {
        around: vec![],
        parts: vec![],
        links: vec![],
        cut: false,
        operations: vec![],
    };
    let Some(model) = analysis.model(uri) else {
        return out;
    };
    let continuations = analysis.continuations();
    // The way down: what goes on with an instance of a file, file by file.
    let mut below: HashMap<(String, String), Vec<usize>> = HashMap::new();
    // The way up: the longest name a file stands under.
    let mut above: HashMap<String, Vec<String>> = HashMap::new();
    for (owner, prefix, index) in &continuations {
        let file = &analysis.documents[*index].source.uri;
        if let [name] = prefix.as_slice() {
            below
                .entry((owner.clone(), name.clone()))
                .or_default()
                .push(*index);
        }
        let known = above.entry(file.clone()).or_default();
        if prefix.len() > known.len() {
            *known = prefix.clone();
        }
    }
    for files in below.values_mut() {
        files.sort_by(|a, b| {
            analysis.documents[*a]
                .source
                .uri
                .cmp(&analysis.documents[*b].source.uri)
        });
    }
    out.around = above.get(&model.source.uri).cloned().unwrap_or_default();
    // The findings of `check` are shown on the boxes, not found again.
    let misplaced: HashMap<(String, usize), String> = analysis
        .nesting_findings()
        .into_iter()
        .filter(|(_, f)| f.code == "invalid-nesting")
        .map(|(uri, f)| ((uri, f.start), f.message))
        .collect();
    let mut reader = Reader {
        analysis,
        misplaced: &misplaced,
        below: &below,
        above: &above,
        ids: HashMap::new(),
        written: vec![],
        seen: HashSet::new(),
        count: 0,
        cut: false,
    };
    reader.seen.insert(model.source.uri.clone());
    out.parts = reader.parts(model, &[], &out.around, 0);
    let ids = std::mem::take(&mut reader.ids);
    for (from, instance, d) in std::mem::take(&mut reader.written) {
        reader.link(&ids, &from, &instance, &d, &mut out.links);
    }
    out.cut = reader.cut;
    out.operations = crate::operations::operations(model, &ids, &out.links);
    out
}

struct Reader<'a> {
    analysis: &'a Analysis,
    below: &'a HashMap<(String, String), Vec<usize>>,
    above: &'a HashMap<String, Vec<String>>,
    misplaced: &'a HashMap<(String, usize), String>,
    /// The box of each instance read, by its file and its place.
    ids: HashMap<(String, usize), String>,
    /// The fields read, to be linked once every box has its id.
    written: Vec<(String, Declaration, Declaration)>,
    /// The files read, so a folder that goes on with itself ends.
    seen: HashSet<String>,
    count: usize,
    cut: bool,
}

impl Reader<'_> {
    /// The instances of `model` written directly in `scope`, and what stands
    /// inside each. `around` is the name `scope` has in the whole diagram.
    fn parts(
        &mut self,
        model: &DocumentModel,
        scope: &[String],
        around: &[String],
        depth: usize,
    ) -> Vec<Part> {
        let mut parts = vec![];
        for d in self
            .analysis
            .direct(&model.source.uri, scope)
            .filter(|d| d.kind == "instance")
        {
            if depth >= DEEPEST || self.count >= MOST {
                self.cut = true;
                break;
            }
            self.count += 1;
            parts.push(self.part(model, d, around, depth));
        }
        parts
    }

    fn part(
        &mut self,
        model: &DocumentModel,
        d: &Declaration,
        around: &[String],
        depth: usize,
    ) -> Part {
        let mut whole = around.to_vec();
        whole.push(d.name.clone());
        let id = whole.join(".");
        self.ids
            .insert((model.source.uri.clone(), d.start), id.clone());
        let text = &model.source.text;
        let mut description = None;
        let mut fields = vec![];
        for f in self.analysis.values_in(d) {
            let Some(value) = f.value.as_deref().filter(|v| !v.is_empty()) else {
                continue;
            };
            let (start, end) = (value[0].start, value[value.len() - 1].end);
            if f.name == "description" {
                if let [t] = value {
                    if t.kind == "string" {
                        description = Some(unquoted(text, t));
                        continue;
                    }
                }
            }
            self.written.push((id.clone(), d.clone(), f.clone()));
            fields.push(Value {
                name: f.name.clone(),
                text: crate::syntax::utf16_slice(text, start, end),
                start,
                end,
            });
        }
        let mut parts = self.parts(model, &d.path, &whole, depth + 1);
        // A folder goes on with an instance at the top of its file only.
        if d.scope.is_empty() {
            let key = (model.source.uri.clone(), d.name.clone());
            for index in self.below.get(&key).cloned().unwrap_or_default() {
                let file = &self.analysis.documents[index];
                if !self.seen.insert(file.source.uri.clone()) {
                    continue;
                }
                parts.extend(self.parts(file, &[], &whole, depth + 1));
            }
        }
        Part {
            id,
            // A part written without a name shows its type alone.
            name: if crate::parser::unnamed(d) {
                String::new()
            } else {
                d.name.clone()
            },
            ty: d
                .annotation
                .as_deref()
                .map(|a| {
                    plain_path(a)
                        .map(|p| p.join("."))
                        .unwrap_or_else(|| written(text, a))
                })
                .unwrap_or_default(),
            uri: d.uri.clone(),
            start: d.start,
            // A block reaches to the end of its region, not of its first line.
            end: model
                .regions
                .iter()
                .filter(|r| r.scope == d.path)
                .map(|r| r.end)
                .fold(d.end, usize::max),
            description,
            fields,
            misplaced: self
                .misplaced
                .get(&(model.source.uri.clone(), d.start))
                .cloned(),
            icon: self.icon(d),
            face: crate::embed::face(self.analysis, d),
            parts,
        }
    }

    /// The links of one field: every name in its value that means one instance.
    fn link(
        &self,
        ids: &HashMap<(String, usize), String>,
        from: &str,
        instance: &Declaration,
        d: &Declaration,
        links: &mut Vec<Link>,
    ) {
        let field = d.name.as_str();
        let wanted = self.field_types(instance, field);
        let (Some(model), Some(value)) = (self.analysis.model(&d.uri), d.value.as_deref()) else {
            return;
        };
        let (Some(first), Some(last)) = (value.first(), value.last()) else {
            return;
        };
        for r in model
            .references
            .iter()
            .filter(|r| r.start >= first.start && r.end <= last.end)
        {
            let found = self.analysis.resolve(r);
            let [target] = found.as_slice() else {
                continue;
            };
            // An icon is the picture of the box, not an arrow (point 9).
            if target.kind != "instance"
                || (target.uri == instance.uri && target.start == instance.start)
                || crate::icon::is_icon(self.analysis, target)
            {
                continue;
            }
            // `distribution = k3s` inside `Cluster k3s` names a member of
            // the field's set, not the cluster: a link needs the type the
            // field asks for.
            if let Some(wanted) = &wanted {
                if !self.type_of(target).is_some_and(|t| wanted.contains(&t)) {
                    continue;
                }
            }
            let (to, outside) = match ids.get(&(target.uri.clone(), target.start)) {
                Some(id) => (id.clone(), false),
                None => {
                    let mut whole = self.above.get(&target.uri).cloned().unwrap_or_default();
                    whole.extend_from_slice(&target.path);
                    (whole.join("."), true)
                }
            };
            links.push(Link {
                from: from.to_owned(),
                to,
                field: field.to_owned(),
                uri: d.uri.clone(),
                at: Span {
                    start: r.start,
                    end: r.end,
                },
                outside,
            });
        }
    }
}

impl Reader<'_> {
    /// The types a field of the instance's type names (`List(Network)`: `List`
    /// and `Network`), each as its file and place; `None` when the type or
    /// the field is not found, and then any instance it names is a link.
    fn field_types(&self, instance: &Declaration, field: &str) -> Option<Vec<(String, usize)>> {
        let ty = self.type_of(instance)?;
        let home = self.analysis.model(&ty.0)?;
        let ty = home.declarations.iter().find(|d| d.start == ty.1)?;
        let f = self.analysis.value_in(ty, field)?;
        let annotation = f.annotation.as_deref()?;
        Some(
            annotation
                .iter()
                .filter(|t| t.kind == "id")
                .filter_map(|t| {
                    match self
                        .analysis
                        .named(std::slice::from_ref(&t.text), f)
                        .as_slice()
                    {
                        [d] => Some((d.uri.clone(), d.start)),
                        _ => None,
                    }
                })
                .collect(),
        )
    }

    /// The icon of an instance: the first field it writes, or else its type
    /// gives, whose value names an `Icon`, as the SVG of that icon.
    fn icon(&self, d: &Declaration) -> Option<String> {
        let written = self.analysis.values_in(d);
        let given = self.type_of(d).and_then(|(uri, start)| {
            self.analysis
                .model(&uri)?
                .declarations
                .iter()
                .find(|t| t.start == start)
        });
        let defaults = given
            .into_iter()
            .flat_map(|ty| self.analysis.values_in(ty))
            .filter(|f| self.analysis.value_in(d, &f.name).is_none());
        written.chain(defaults).find_map(|f| {
            let path = plain_path(f.value.as_deref()?)?;
            let found = self.analysis.named(&path, f);
            let [icon] = found.as_slice() else {
                return None;
            };
            if !crate::icon::is_icon(self.analysis, icon) {
                return None;
            }
            crate::icon::svg(self.analysis, &icon.uri, Some(&icon.path.join(".")))
                .ok()
                .map(|svg| svg.trim_end().to_string())
        })
    }

    /// The type an instance is one of, as its file and place.
    fn type_of(&self, instance: &Declaration) -> Option<(String, usize)> {
        let path = plain_path(instance.annotation.as_deref()?)?;
        match self.analysis.named(&path, instance).as_slice() {
            [ty] => Some((ty.uri.clone(), ty.start)),
            _ => None,
        }
    }
}

fn written(text: &str, tokens: &[Token]) -> String {
    match (tokens.first(), tokens.last()) {
        (Some(a), Some(b)) => crate::syntax::utf16_slice(text, a.start, b.end),
        _ => String::new(),
    }
}

fn unquoted(text: &str, t: &Token) -> String {
    match (t.content_start, t.content_end) {
        (Some(a), Some(b)) => crate::syntax::utf16_slice(text, a, b),
        _ => t.text.trim_matches('"').to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;

    fn source(path: &str, text: &str) -> Source {
        Source {
            uri: format!("file:///m/{path}"),
            text: text.into(),
            group: None,
        }
    }

    // Each folder continues its parent declaration, from a zone to a
    // site, a machine and a host with an inline cluster.
    fn model() -> Vec<Source> {
        vec![
            source("types.axiom", "Zone\nNetwork {\n    domain: Text\n}\nSite\nMachine\nHost {\n    networks: List(Network)\n    description: Text\n}\nDistribution = {k3s, kubernetes}\nCluster {\n    distribution: Distribution\n    agents: List(Host)\n}\n"),
            source("infra.axiom", "import { Zone } from \"./types.axiom\"\n\nZone infra\n"),
            source("infra/networks.axiom", "import { Network } from \"../types.axiom\"\n\nNetwork overlay {\n    domain = \"vpn.example.net\"\n}\n"),
            source("infra/lab.axiom", "import { Site, Network } from \"../types.axiom\"\n\nSite lab {\n    Network lan {\n        domain = \"lan\"\n    }\n}\n"),
            source("infra/lab/pc.axiom", "import { Machine } from \"../../types.axiom\"\n\nMachine pc\n"),
            source("infra/lab/pc/node-a.axiom", "import { Host, Cluster } from \"../../../types.axiom\"\nimport { overlay } from \"../../networks.axiom\"\nimport { lab } from \"../../lab.axiom\"\nimport { on_the_go } from \"../../on_the_go.axiom\"\n\nHost node_a {\n    networks = [overlay, lab.lan]\n    description = \"Always on.\"\n\n    Cluster k3s {\n        distribution = k3s\n        agents = [on_the_go.book.node_b]\n    }\n}\n"),
            source("infra/on_the_go.axiom", "import { Site } from \"../types.axiom\"\n\nSite on_the_go\n"),
            source("infra/on_the_go/book.axiom", "import { Machine } from \"../../types.axiom\"\n\nMachine book\n"),
            source("infra/on_the_go/book/node-b.axiom", "import { Host } from \"../../../types.axiom\"\nimport { overlay } from \"../../networks.axiom\"\n\nHost node_b {\n    networks = [overlay]\n}\n"),
        ]
    }

    fn ids(parts: &[Part], out: &mut Vec<String>) {
        for p in parts {
            out.push(format!("{} {}", p.ty, p.id));
            ids(&p.parts, out);
        }
    }

    #[test]
    fn folders_and_blocks_nest_the_boxes() {
        let a = analyze(model());
        let h = hierarchy(&a, "file:///m/infra.axiom");
        assert!(h.around.is_empty());
        let mut all = vec![];
        ids(&h.parts, &mut all);
        assert_eq!(
            all,
            [
                "Zone infra",
                "Site infra.lab",
                "Network infra.lab.lan",
                "Machine infra.lab.pc",
                "Host infra.lab.pc.node_a",
                "Cluster infra.lab.pc.node_a.k3s",
                "Network infra.overlay",
                "Site infra.on_the_go",
                "Machine infra.on_the_go.book",
                "Host infra.on_the_go.book.node_b",
            ]
        );
        assert!(!h.cut);
    }

    #[test]
    fn a_field_that_names_an_instance_is_a_link() {
        let a = analyze(model());
        let h = hierarchy(&a, "file:///m/infra.axiom");
        let links: Vec<_> = h
            .links
            .iter()
            .map(|l| {
                format!(
                    "{} -{}-> {}{}",
                    l.from,
                    l.field,
                    l.to,
                    if l.outside { " (outside)" } else { "" }
                )
            })
            .collect();
        assert_eq!(
            links,
            [
                "infra.lab.pc.node_a -networks-> infra.overlay",
                "infra.lab.pc.node_a -networks-> infra.lab.lan",
                "infra.lab.pc.node_a.k3s -agents-> infra.on_the_go.book.node_b",
                "infra.on_the_go.book.node_b -networks-> infra.overlay",
            ]
        );
        // The description is the box's text, every other field stays as written.
        let node_a = &h.parts[0].parts[0].parts[1].parts[0];
        assert_eq!(node_a.description.as_deref(), Some("Always on."));
        assert_eq!(node_a.fields[0].name, "networks");
        assert_eq!(node_a.fields[0].text, "[overlay, lab.lan]");
        // A box reaches over its whole block: the cluster written inside it is inside it.
        let k3s = &node_a.parts[0];
        assert!(node_a.start < k3s.start && k3s.end <= node_a.end);
    }

    #[test]
    fn a_file_inside_a_folder_names_what_it_stands_in() {
        let a = analyze(model());
        let h = hierarchy(&a, "file:///m/infra/lab/pc.axiom");
        assert_eq!(h.around, ["infra", "lab"]);
        let mut all = vec![];
        ids(&h.parts, &mut all);
        assert_eq!(
            all,
            [
                "Machine infra.lab.pc",
                "Host infra.lab.pc.node_a",
                "Cluster infra.lab.pc.node_a.k3s",
            ]
        );
        // What it names outside its own boxes is still a link, drawn as text.
        assert!(h.links.iter().any(|l| l.to == "infra.overlay" && l.outside));
    }

    #[test]
    fn a_box_its_type_does_not_allow_there_carries_the_finding() {
        let a = analyze(vec![
            source("types.axiom", "Site\nHost\nMachine {\n    in Site\n}\n"),
            source("a.axiom", "import { Site, Host, Machine } from \"./types.axiom\"\n\nSite lab {\n    Machine pc\n}\nHost h {\n    Machine wrong\n}\n"),
        ]);
        let h = hierarchy(&a, "file:///m/a.axiom");
        assert_eq!(h.parts[0].parts[0].misplaced, None);
        let wrong = &h.parts[1].parts[0];
        assert_eq!(wrong.name, "wrong");
        assert_eq!(
            wrong.misplaced.as_deref(),
            Some("A Machine stands in Site; wrong stands in a Host.")
        );
    }

    // Point 7 to 9: the `show` line of the type draws the face of a box,
    // alone, and a field of type `Icon` is its picture, not an arrow.
    #[test]
    fn a_box_is_drawn_by_the_show_line_of_its_type_with_its_icon() {
        let types = "Host {\n    hostname: Text\n    icon: Icon = server\n}\nIcon server {\n    shape = body\n    Rect2 body { x = 4, y = 4, width = 16, height = 16 }\n}\nIcon laptop {\n    shape = lid\n    Rect2 lid { x = 2, y = 6, width = 20, height = 10 }\n}\nDestination\nDestination Boxes {\n    Host = '<b>$icon $name</b> <small>$hostname</small>$children'\n}\nshow Host = Boxes\n";
        let hosts = "import { Host, laptop } from \"./types.axiom\"\n\nHost node_a {\n    hostname = \"node-a\"\n    Host inner\n}\nHost node_c {\n    hostname = \"node-c\"\n    icon = laptop\n}\n";
        let a = analyze(vec![
            source("types.axiom", types),
            source("hosts.axiom", hosts),
        ]);
        let h = hierarchy(&a, "file:///m/hosts.axiom");
        let (pc, book) = (&h.parts[0], &h.parts[1]);
        // The default of the type, and the icon the instance writes.
        assert!(pc
            .icon
            .as_deref()
            .is_some_and(|s| s.contains("<svg") && s.contains("width=\"16\"")));
        assert!(book
            .icon
            .as_deref()
            .is_some_and(|s| s.contains("width=\"20\"")));
        let face = pc.face.as_ref().and_then(|f| f.shown.as_deref()).unwrap();
        assert!(face.starts_with("<b><svg"), "{face}");
        assert!(face.contains("node_a</b> <small>node-a</small>"), "{face}");
        // What stands inside is drawn by the diagram, not by the face.
        assert!(!face.contains("inner"), "{face}");
        assert_eq!(pc.parts[0].name, "inner");
        assert!(h.links.is_empty(), "{:?}", h.links);
        // A type without a `show` line keeps the face of the page.
        let plain = analyze(vec![source("a.axiom", "Zone\nZone infra\n")]);
        assert!(hierarchy(&plain, "file:///m/a.axiom").parts[0]
            .face
            .is_none());
    }

    #[test]
    fn a_file_without_instances_has_no_boxes() {
        let a = analyze(model());
        let h = hierarchy(&a, "file:///m/types.axiom");
        assert!(h.parts.is_empty() && h.links.is_empty());
        let none = hierarchy(&a, "file:///m/missing.axiom");
        assert!(none.parts.is_empty());
    }
}
