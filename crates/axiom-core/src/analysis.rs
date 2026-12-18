use crate::{
    diagnostic_policy::{
        declaration_notice, definition_issue, definition_step, field_choice, DeclarationIssue,
        FieldChoice,
    },
    doc_scanner::EscapeMode,
    domain_reader::{
        domain_grid, domain_holds, domain_scalar, domain_truth, BuiltinSet, BuiltinSet::*,
    },
    import_policy::{self as policy, ImportIssue},
    imports::*,
    model::*,
    number_grid::{grid_builtin, grid_meet, grid_unavailable, NumberGrid},
    parser::{contract_parts, instance_kind, is_builtin, parse_source},
};
use std::collections::{BTreeMap, HashMap, HashSet};

mod context;
mod domains;
mod names;

// Axiom chooses the wording and which piece of source is relevant.
// These adapters provide the spelling and the original source positions.
fn import_message(notice: policy::ImportNotice, name: &str, specifier: &str) -> String {
    let mut text = notice.lead;
    if matches!(
        notice.part,
        policy::ImportPart::NamePart | policy::ImportPart::ReferencePart
    ) {
        text.push_str(name);
    }
    text.push_str(&notice.tail);
    if notice.show_path {
        text.push_str(specifier);
    }
    text
}

// One immutable document snapshot owns the offsets. Ordinary queries
// retain declaration order. Only physical block queries need the sort.
#[derive(Default)]
struct ChildScope {
    ids: Vec<usize>,
    braces: Vec<crate::nix_writer::BraceRegion>,
    physical: std::sync::OnceLock<(Vec<usize>, Vec<crate::nix_writer::ChildWindow>)>,
}

type ChildIndex = HashMap<Vec<String>, ChildScope>;

fn child_index(doc: &DocumentModel) -> ChildIndex {
    let mut groups = ChildIndex::new();
    for (i, d) in doc.declarations.iter().enumerate() {
        groups.entry(d.scope.clone()).or_default().ids.push(i);
    }
    for r in &doc.regions {
        if let Some(group) = groups.get_mut(&r.scope) {
            group.braces.push(crate::nix_writer::BraceRegion {
                start: r.start as i64,
                stop: r.end as i64,
            });
        }
    }
    groups
}

pub struct Analysis {
    children: Vec<std::sync::OnceLock<ChildIndex>>,
    pub documents: Vec<DocumentModel>,
    pub findings: BTreeMap<String, Vec<Finding>>,
    // Build once per snapshot: lookups must not scan unrelated workspace files.
    models: HashMap<String, usize>,
    files: HashMap<(String, Vec<String>), Vec<Declaration>>,
    legacy: HashMap<(String, Vec<String>), Vec<Declaration>>,
    groups: Vec<Vec<Declaration>>,
}
impl Analysis {
    pub(crate) fn for_resolution(documents: Vec<DocumentModel>) -> Self {
        // The files of the standard library the documents import come with them.
        let documents = crate::library::with_library(documents);
        let mut out = Self {
            children: (0..documents.len()).map(|_| Default::default()).collect(),
            documents,
            findings: BTreeMap::new(),
            models: HashMap::new(),
            files: HashMap::new(),
            legacy: HashMap::new(),
            groups: vec![],
        };
        let mut file_order = vec![];
        let mut legacy_order = vec![];
        for (index, m) in out.documents.iter().enumerate() {
            out.models.insert(canonical_uri_key(&m.source.uri), index);
            for d in &m.declarations {
                let k = (canonical_uri_key(&d.uri), d.path.clone());
                if !out.files.contains_key(&k) {
                    file_order.push(k.clone());
                }
                out.files.entry(k).or_default().push(d.clone());
                if !is_file_scoped(m) {
                    let k = (d.group.clone(), d.path.clone());
                    if !out.legacy.contains_key(&k) {
                        legacy_order.push(k.clone());
                    }
                    out.legacy.entry(k).or_default().push(d.clone());
                }
            }
        }
        let own_keys: HashSet<_> = file_order.iter().cloned().collect();
        let mut continued_order = vec![];
        for (owner, prefix, index) in out.continuations() {
            for d in &out.documents[index].declarations {
                let mut path = prefix.clone();
                path.extend_from_slice(&d.path);
                let k = (canonical_uri_key(&owner), path);
                if !own_keys.contains(&k) && !continued_order.contains(&k) {
                    continued_order.push(k.clone());
                }
                out.files.entry(k).or_default().push(d.clone());
            }
        }
        for k in file_order {
            let ds = &out.files[&k];
            if out.model(&ds[0].uri).is_some_and(is_file_scoped) {
                out.groups.push(ds.clone());
            }
        }
        // A name a folder's files give twice inside one instance is one name
        // declared twice; a name given once is already a group of its file.
        // The same two declarations are seen again at every level above:
        // they are one group.
        let members = |ds: &[Declaration]| {
            let mut m: Vec<_> = ds
                .iter()
                .map(|d| (canonical_uri_key(&d.uri), d.start, d.end))
                .collect();
            m.sort();
            m
        };
        let mut seen: HashSet<_> = out.groups.iter().map(|ds| members(ds)).collect();
        for k in continued_order {
            let ds = &out.files[&k];
            if ds.len() > 1 && seen.insert(members(ds)) {
                out.groups.push(ds.clone());
            }
        }
        for k in legacy_order {
            out.groups.push(out.legacy[&k].clone());
        }
        out
    }
    /// Each set that says what its instances stand in (`in Site, Zone`),
    /// with the sets those names resolve to,
    /// and whether every name resolved to one set.
    pub fn stands_in(&self) -> Vec<(Declaration, Vec<Declaration>, bool)> {
        let mut out = vec![];
        for doc in &self.documents {
            for set in doc.declarations.iter().filter(|d| d.kind == "set") {
                let named: Vec<_> = doc
                    .references
                    .iter()
                    .filter(|r| r.role.as_deref() == Some("in") && r.scope == set.path)
                    .collect();
                if named.is_empty() {
                    continue;
                }
                let mut sets = vec![];
                let mut complete = true;
                for r in named {
                    match self.resolve(r).as_slice() {
                        [d] if d.kind == "set" => sets.push(d.clone()),
                        _ => complete = false,
                    }
                }
                out.push((set.clone(), sets, complete));
            }
        }
        out
    }
    /// The set an instance was written with, when it resolves to one set.
    pub(crate) fn set_of(&self, d: &Declaration) -> Option<Declaration> {
        let path = plain_path(d.annotation.as_ref()?)?;
        match self.named(&path, d).as_slice() {
            [set] if set.kind == "set" => Some(set.clone()),
            _ => None,
        }
    }
    /// An instance of a set with `in` stands directly inside an instance of
    /// one of the sets it names: in its braces, or in a file of the folder
    /// of that instance.
    pub(crate) fn nesting_findings(&self) -> Vec<(String, Finding)> {
        let rules = self.stands_in();
        if rules.is_empty() {
            return vec![];
        }
        // The file and the name a file of a folder stands directly inside.
        let owners: HashMap<String, (String, String)> = self
            .continuations()
            .into_iter()
            .filter(|(_, prefix, _)| prefix.len() == 1)
            .map(|(owner, prefix, index)| {
                (
                    self.documents[index].source.uri.clone(),
                    (owner, prefix[0].clone()),
                )
            })
            .collect();
        let same = |a: &Declaration, b: &Declaration| a.uri == b.uri && a.start == b.start;
        let mut out = vec![];
        for doc in &self.documents {
            for d in doc.declarations.iter().filter(|d| d.kind == "instance") {
                let Some(set) = self.set_of(d) else { continue };
                let Some((_, allowed, complete)) = rules.iter().find(|(s, ..)| same(s, &set))
                else {
                    continue;
                };
                let names = allowed
                    .iter()
                    .map(|s| s.name.as_str())
                    .collect::<Vec<_>>()
                    .join(" or ");
                let parent = if d.scope.is_empty() {
                    owners.get(&doc.source.uri).and_then(|(owner, name)| {
                        self.model(owner)?
                            .declarations
                            .iter()
                            .find(|p| p.scope.is_empty() && p.path == [name.clone()])
                            .cloned()
                    })
                } else {
                    doc.declarations
                        .iter()
                        .rfind(|p| p.path == d.scope)
                        .cloned()
                };
                let finding = |code: &str, message: String, error: bool| Finding {
                    start: d.start,
                    end: d.end,
                    code: code.into(),
                    message,
                    severity: if error { "error" } else { "information" }.into(),
                };
                let Some(parent) = parent else {
                    if *complete && !allowed.is_empty() {
                        out.push((
                            doc.source.uri.clone(),
                            finding(
                                "open-nesting",
                                format!(
                                    "A {} stands in {names}; {} stands in nothing that is read.",
                                    set.name, d.name
                                ),
                                false,
                            ),
                        ));
                    }
                    continue;
                };
                // Inside a namespace or the body of a set nothing is said.
                if !instance_kind(&parent.kind) {
                    continue;
                }
                let Some(around) = self.set_of(&parent) else {
                    continue;
                };
                if allowed.iter().any(|s| same(s, &around)) || !complete {
                    continue;
                }
                out.push((
                    doc.source.uri.clone(),
                    finding(
                        "invalid-nesting",
                        format!(
                            "A {} stands in {names}; {} stands in a {}.",
                            set.name, d.name, around.name
                        ),
                        true,
                    ),
                ));
            }
        }
        out
    }
    /// Where each file of a folder goes on with an instance (2026-12-10):
    /// `lab/pc/node-a.axiom` stands inside `pc` of `lab/pc.axiom`, which
    /// stands inside `lab` of `lab.axiom`, and so on up while a folder has
    /// a file of its own name beside it that declares that name at its top.
    /// Each entry is an owner file, the path inside it, and the file.
    pub(crate) fn continuations(&self) -> Vec<(String, Vec<String>, usize)> {
        let readable =
            |m: &DocumentModel| is_file_scoped(m) && m.document.is_none() && m.draft != Some(true);
        let mut out = vec![];
        for (index, m) in self.documents.iter().enumerate() {
            if !readable(m) {
                continue;
            }
            let group = m.source.group.as_deref().unwrap_or("");
            let mut prefix: Vec<String> = vec![];
            let mut current = m.source.uri.clone();
            for _ in 0..64 {
                let Some((owners, name)) = folder_owners(&current) else {
                    break;
                };
                let owner = owners.iter().find_map(|uri| {
                    self.model(uri).filter(|o| {
                        readable(o)
                            && o.source.group.as_deref().unwrap_or("") == group
                            && o.declarations
                                .iter()
                                .any(|d| d.scope.is_empty() && d.path == [name.clone()])
                    })
                });
                let Some(owner) = owner else {
                    break;
                };
                prefix.insert(0, name);
                out.push((owner.source.uri.clone(), prefix.clone(), index));
                current = owner.source.uri.clone();
            }
        }
        out
    }
    fn child_scope(&self, uri: &str, path: &[String]) -> Option<(&DocumentModel, &ChildScope)> {
        let i = *self.models.get(&canonical_uri_key(uri))?;
        let doc = &self.documents[i];
        let index = self.children[i].get_or_init(|| child_index(doc));
        Some((doc, index.get(path)?))
    }

    pub(crate) fn direct(&self, uri: &str, path: &[String]) -> impl Iterator<Item = &Declaration> {
        self.child_scope(uri, path)
            .into_iter()
            .flat_map(|(doc, scope)| scope.ids.iter().map(|&i| &doc.declarations[i]))
    }

    pub(crate) fn values_in(&self, d: &Declaration) -> impl Iterator<Item = &Declaration> {
        self.direct(&d.uri, &d.path).filter(|c| c.kind == "value")
    }

    pub(crate) fn value_in(&self, d: &Declaration, name: &str) -> Option<&Declaration> {
        self.values_in(d).find(|f| f.name == name)
    }

    pub(crate) fn instances_in(&self, d: &Declaration) -> Vec<&Declaration> {
        let mut parts: Vec<_> = self
            .direct(&d.uri, &d.path)
            .filter(|c| instance_kind(&c.kind))
            .collect();
        parts.sort_by_key(|c| c.start);
        parts
    }

    pub(crate) fn in_block(&self, d: &Declaration) -> Vec<&Declaration> {
        let Some((doc, scope)) = self.child_scope(&d.uri, &d.path) else {
            return vec![];
        };
        let (ids, windows) = scope.physical.get_or_init(|| {
            let mut ids = scope.ids.clone();
            ids.sort_by_key(|&i| doc.declarations[i].start);
            let mut braces = scope.braces.clone();
            braces.sort_by_key(|r| r.start);
            let starts = ids
                .iter()
                .map(|&i| doc.declarations[i].start as i64)
                .collect();
            (ids, crate::nix_writer::child_windows(braces, starts))
        });
        let index = windows.partition_point(|w| w.opening < d.end as i64);
        let Some(w) = windows.get(index) else {
            return vec![];
        };
        ids[w.first as usize..w.after as usize]
            .iter()
            .map(|&i| &doc.declarations[i])
            .filter(|c| crate::nix_writer::inside_window(c.end as i64, w.stop))
            .collect()
    }

    pub(crate) fn model(&self, uri: &str) -> Option<&DocumentModel> {
        self.models
            .get(&canonical_uri_key(uri))
            .map(|i| &self.documents[*i])
    }
    pub fn import_target(
        &self,
        model: &DocumentModel,
        item: &ImportDeclaration,
    ) -> Option<DocumentModel> {
        self.import_target_ref(model, item).cloned()
    }
    fn import_target_ref(
        &self,
        model: &DocumentModel,
        item: &ImportDeclaration,
    ) -> Option<&DocumentModel> {
        if !item.complete {
            return None;
        }
        self.import_source(model, &import_uri(model, item)?)
    }
    fn import_source(&self, model: &DocumentModel, uri: &str) -> Option<&DocumentModel> {
        // The standard library is one for every group.
        self.model(uri).filter(|m| {
            crate::library::is_library(uri)
                || m.source.group.as_deref().unwrap_or("")
                    == model.source.group.as_deref().unwrap_or("")
        })
    }
    pub fn exports_of(&self, model: &DocumentModel) -> Vec<Declaration> {
        if model.document.is_some() || model.draft == Some(true) {
            vec![]
        } else {
            model
                .declarations
                .iter()
                .filter(|d| d.scope.is_empty())
                .cloned()
                .collect()
        }
    }
    fn local_import_issue(
        &self,
        model: &DocumentModel,
        item: &ImportDeclaration,
        binding: &ImportBinding,
        other_import: bool,
    ) -> ImportIssue {
        policy::local_decision(policy::LocalFacts {
            file_level: item.scope.is_empty(),
            other_import,
            own_declaration: self.files.contains_key(&(
                canonical_uri_key(&model.source.uri),
                vec![binding.local.clone()],
            )),
        })
    }
    pub fn candidates(&self, r: &Reference, parent: &[String]) -> Vec<Candidate> {
        let Some(m) = self.model(&r.uri) else {
            return vec![];
        };
        let mut names = vec![];
        let mut add = |name: &String| {
            if !names.contains(name) {
                names.push(name.clone());
            }
        };
        if !parent.is_empty() {
            let mut rr = r.clone();
            rr.path = parent.to_vec();
            let target = self.resolve(&rr);
            if target.len() != 1 {
                return vec![];
            }
            let Some(source) = self.model(&target[0].uri) else {
                return vec![];
            };
            for d in &source.declarations {
                if d.scope == target[0].path {
                    add(&d.name);
                }
            }
        } else {
            for source in &self.documents {
                if (is_file_scoped(m) && source.source.uri == m.source.uri)
                    || (!is_file_scoped(m)
                        && !is_file_scoped(source)
                        && source.source.group.as_deref().unwrap_or("") == r.group)
                {
                    for d in &source.declarations {
                        add(&d.name);
                    }
                }
            }
            for item in &m.imports {
                if item.scope.is_empty() {
                    for b in &item.bindings {
                        add(&b.local);
                    }
                }
            }
        }
        names
            .into_iter()
            .filter_map(|name| {
                let mut rr = r.clone();
                rr.path = parent.to_vec();
                rr.path.push(name.clone());
                let definitions = self.resolve(&rr);
                if definitions.is_empty() {
                    None
                } else {
                    Some(Candidate { name, definitions })
                }
            })
            .collect()
    }
    pub fn import_findings(&self, m: &DocumentModel) -> Vec<Finding> {
        let mut out = vec![];
        let mut info = |span: &Span, issue, message| {
            out.push(Finding {
                start: span.start,
                end: span.end,
                code: policy::import_code(issue),
                message,
                severity: "information".into(),
            })
        };
        let mut aliases = HashMap::<&str, usize>::new();
        for i in &m.imports {
            if i.scope.is_empty() {
                for b in &i.bindings {
                    *aliases.entry(&b.local).or_default() += 1;
                }
            }
            let uri = import_uri(m, i);
            let target = uri.as_deref().and_then(|uri| self.import_source(m, uri));
            let whole = Span {
                start: i.start,
                end: i.end,
            };
            let path = i.specifier_span.as_ref().unwrap_or(&whole);
            let specifier = i.specifier.as_deref().unwrap_or("");
            let issue = policy::import_decision(policy::ImportFacts {
                file_level: i.scope.is_empty(),
                complete: i.complete,
                supported: uri.is_some(),
                available: target.is_some(),
                draft: target.is_some_and(|t| t.draft == Some(true)),
                document: target.is_some_and(|t| t.document.is_some()),
                one_whole: matches!(i.bindings.as_slice(), [b] if b.kind == "document"),
                any_whole: i.bindings.iter().any(|b| b.kind == "document"),
            });
            match issue {
                ImportIssue::ImportOk => {}
                ImportIssue::InspectExports => {
                    for b in &i.bindings {
                        let Some(name) = &b.imported else { continue };
                        let export = policy::export_decision(policy::ExportFacts {
                            decision: issue,
                            named: b.kind == "named",
                            supplied: target.is_some_and(|t| {
                                !self.own(t, std::slice::from_ref(name)).is_empty()
                            }),
                        });
                        if export == ImportIssue::AbsentExport {
                            info(
                                &b.imported_span,
                                export,
                                import_message(policy::import_notice(export), name, specifier),
                            );
                        }
                    }
                }
                other => {
                    let notice = policy::import_notice(other);
                    let span = if notice.part == policy::ImportPart::PathPart {
                        path
                    } else {
                        &whole
                    };
                    info(span, other, import_message(notice, "", specifier));
                }
            }
        }
        // Preserve source order and report collisions independently, even
        // for imports that could not supply a checked name.
        for i in &m.imports {
            for b in &i.bindings {
                let repeated = aliases.get(b.local.as_str()).is_some_and(|&n| n > 1);
                let issue = self.local_import_issue(m, i, b, repeated);
                if issue == ImportIssue::LocalCollision {
                    info(
                        &b.local_span,
                        issue,
                        import_message(policy::import_notice(issue), &b.local, ""),
                    );
                }
            }
        }
        out
    }
    pub fn declaration_groups(&self) -> Vec<Vec<Declaration>> {
        self.groups.clone()
    }
    fn domain(
        &self,
        tokens: &[Token],
        owner: &Declaration,
        display: &mut BTreeMap<String, String>,
    ) -> Option<Domain> {
        domains::read(self, tokens, owner, display)
    }
    /// Resolve the output domain once. Only direct literals qualify.
    pub(crate) fn literal_outputs<'a>(
        &self,
        output: &[Token],
        owner: &Declaration,
        actions: impl Iterator<Item = &'a [Token]>,
    ) -> Option<Vec<String>> {
        let domain = self.domain(output, owner, &mut BTreeMap::new())?;
        actions
            .map(|action| {
                let tokens = match action {
                    [t, rest @ ..] if t.text == "return" => rest,
                    rest => rest,
                };
                let tokens = &tokens[..=tokens.iter().rposition(|t| t.kind != "newline")?];
                match tokens {
                    [t] if matches!(t.kind.as_str(), "string" | "number" | "id") => {}
                    [sign, n] if matches!(sign.text.as_str(), "-" | "+") && n.kind == "number" => {}
                    _ => return None,
                }
                let value = scalar(tokens)?;
                contains(&domain, &value)?.then_some(value.key)
            })
            .collect()
    }

    // A single pattern can exhaust a product of singleton domains.
    // Use the defining scope for aliases in both evaluation and generation.
    pub(crate) fn input_labels(
        &self,
        names: &[String],
        domains: &[&[Token]],
        owner: &Declaration,
    ) -> bool {
        names.iter().zip(domains).all(|(name, ty)| {
            if name == "_" && domains.len() > 1 {
                return true;
            }
            let Some(domain) = self.domain(ty, owner, &mut BTreeMap::new()) else {
                return false;
            };
            if name == "_" {
                return matches!(domain, Domain::Finite(_));
            }
            listed(&domain, &format!("symbol:{name}"))
        })
    }

    /// The members of a finite set: the key each is compared by, and how it is written.
    pub(crate) fn finite_members(
        &self,
        tokens: &[Token],
        owner: &Declaration,
    ) -> Option<Vec<(String, String)>> {
        let mut display = BTreeMap::new();
        match self.domain(tokens, owner, &mut display)? {
            Domain::Finite(m) => Some(
                m.order
                    .into_iter()
                    .map(|k| {
                        let name = display[&k].clone();
                        (k, name)
                    })
                    .collect(),
            ),
            _ => None,
        }
    }
    pub fn finite_values(&self, tokens: &[Token], owner: &Declaration) -> Option<Vec<String>> {
        let mut display = BTreeMap::new();
        match self.domain(tokens, owner, &mut display)? {
            Domain::Finite(m) => Some(m.order.iter().map(|k| display[k].clone()).collect()),
            _ => None,
        }
    }
    /// Where the numbers of a set lie, when it is a set of numbers that are
    /// not listed one by one: what a control for one of them needs.
    pub fn bounds(&self, tokens: &[Token], owner: &Declaration) -> Option<Bounds> {
        bounds_of(&self.domain(tokens, owner, &mut BTreeMap::new())?)
    }
    pub(crate) fn number_grid(
        &self,
        tokens: &[Token],
        owner: &Declaration,
    ) -> Option<(NumberGrid, bool)> {
        self.domain(tokens, owner, &mut BTreeMap::new())?.grid()
    }
    /// The expression names a domain, including a declared opaque set.
    pub(crate) fn says_set(&self, tokens: &[Token], owner: &Declaration) -> bool {
        self.domain(tokens, owner, &mut BTreeMap::new()).is_some()
    }
}
/// A number as it is written, exactly: `m` times ten to the power `e`.
#[derive(Clone, Copy, Debug)]
struct Exact {
    m: i128,
    e: i32,
}
impl Exact {
    const ZERO: Exact = Exact { m: 0, e: 0 };
    fn of(s: &Scalar) -> Option<Exact> {
        let (m, e) = s.key.strip_prefix("number:")?.split_once('e')?;
        Some(Exact {
            m: m.parse().ok()?,
            e: e.parse().ok()?,
        })
    }
    /// The number counted in units of ten to the power `e`.
    fn at(self, e: i32) -> Option<i128> {
        let by = u32::try_from(self.e.checked_sub(e)?).ok()?;
        if by > 30 {
            return None;
        }
        self.m.checked_mul(10i128.checked_pow(by)?)
    }
    fn float(self) -> f64 {
        format!("{}e{}", self.m, self.e).parse().unwrap_or(f64::NAN)
    }
    fn plus(self, other: Exact) -> Option<Exact> {
        let e = self.e.min(other.e);
        Some(Exact {
            m: self.at(e)?.checked_add(other.at(e)?)?,
            e,
        })
    }
    fn times(self, other: Exact) -> Option<Exact> {
        Some(Exact {
            m: self.m.checked_mul(other.m)?,
            e: self.e.checked_add(other.e)?,
        })
    }
    /// The key of the member this number is, as `scalar` writes it.
    fn key(self) -> String {
        let (mut m, mut e) = (self.m, i64::from(self.e));
        if m == 0 {
            return "number:0e0".into();
        }
        while m % 10 == 0 {
            m /= 10;
            e += 1;
        }
        format!("number:{m}e{e}")
    }
    /// The number in decimal digits, as a member is shown.
    fn text(self) -> String {
        if self.e.unsigned_abs() > 36 {
            return format!("{}e{}", self.m, self.e);
        }
        if self.e >= 0 {
            return format!("{}{}", self.m, "0".repeat(self.e as usize));
        }
        let digits = self.m.unsigned_abs().to_string();
        let places = self.e.unsigned_abs() as usize;
        let padded = format!("{digits:0>width$}", width = places + 1);
        let (whole, part) = padded.split_at(padded.len() - places);
        let sign = if self.m < 0 { "-" } else { "" };
        format!("{sign}{whole}.{}", part.trim_end_matches('0'))
            .trim_end_matches('.')
            .to_string()
    }
}
/// Numbers from `low` to `high`, both among them; with a step, only every
/// `step`th one, counted from `low` (from zero where nothing is lowest).
#[derive(Clone, Debug)]
struct Numbers {
    low: Option<Exact>,
    high: Option<Exact>,
    step: Option<Exact>,
}
impl Numbers {
    fn align_last(&mut self) -> Option<()> {
        let Some(stride) = self.step else {
            return Some(());
        };
        let upper = self.high?;
        let e = self.low.map_or(upper.e, |n| n.e.min(upper.e)).min(stride.e);
        let lo = match self.low {
            Some(n) => n.at(e)?,
            None => 0,
        };
        let hi = upper.at(e)?;
        let step = stride.at(e)?;
        if step <= 0 {
            return None;
        }
        let gap = match (i64::try_from(lo), i64::try_from(hi), i64::try_from(step)) {
            (Ok(a), Ok(b), Ok(s)) => i128::from(crate::number_grid::domain_gap(a, b, s)),
            _ => (hi.rem_euclid(step) - lo.rem_euclid(step)).rem_euclid(step),
        };
        self.high = Some(Exact {
            m: hi.checked_sub(gap)?,
            e,
        });
        Some(())
    }
    fn holds(&self, x: Exact) -> Option<bool> {
        let from = self.low.unwrap_or(Exact::ZERO);
        let e = [Some(x), self.low, self.high, self.step, Some(from)]
            .iter()
            .flatten()
            .map(|n| n.e)
            .min()?;
        let x = x.at(e)?;
        if let Some(low) = self.low {
            if x < low.at(e)? {
                return Some(false);
            }
        }
        if let Some(high) = self.high {
            if x > high.at(e)? {
                return Some(false);
            }
        }
        if let Some(step) = self.step {
            let step = step.at(e)?;
            if step <= 0 {
                return None;
            }
            return Some(x.rem_euclid(step) == from.at(e)?.rem_euclid(step));
        }
        Some(true)
    }
}
axiom_records!(analysis);
// Keep decimal geometry exact through checking and generation. Only the
// display adapter below converts scaled integers to binary64.
impl Numbers {
    fn grid(&self) -> Option<NumberGrid> {
        let e = [self.low, self.high, self.step]
            .into_iter()
            .flatten()
            .map(|x| x.e)
            .fold(0, i32::min);
        if e < -18 {
            return None;
        }
        let at = |field: Option<Exact>| match field {
            None => Some(0),
            Some(x) => i64::try_from(x.at(e)?).ok(),
        };
        let low = at(self.low)?;
        Some(NumberGrid {
            edges: i64::from(self.low.is_some()) + 2 * i64::from(self.high.is_some()),
            low,
            high: at(self.high)?,
            stride: at(self.step)?,
            origin: low,
            unit: 10i64.pow(e.unsigned_abs()),
        })
    }
}

impl Domain {
    // A difference preserves only an outer bound. Never infer a
    // witness or a complete membership predicate from that bound.
    fn grid(&self) -> Option<(NumberGrid, bool)> {
        match self {
            Domain::Builtin(family) => {
                let kind = domain_grid(*family);
                (kind != 0).then(|| (grid_builtin(kind), false))
            }
            Domain::Numbers(n) => Some((n.grid().unwrap_or_else(|| grid_unavailable(0)), false)),
            Domain::Pair(38, a, b) => {
                let (a, missing_a) = a.grid()?;
                let (b, missing_b) = b.grid()?;
                let shared = grid_meet(a, b);
                let gaps = shared.edges >= 4 || missing_a || missing_b;
                Some((shared, gaps))
            }
            Domain::Pair(92, a, _) => Some((a.grid()?.0, true)),
            _ => None,
        }
    }
}

fn bounds_of(d: &Domain) -> Option<Bounds> {
    if let Domain::Numbers(n) = d {
        return Some(Bounds {
            low: n.low.map(Exact::float),
            high: n.high.map(Exact::float),
            step: n.step.map(Exact::float),
            from: n.low.map_or(0.0, Exact::float),
            gaps: false,
        });
    }
    let (g, gaps) = d.grid()?;
    if g.unit == 0 {
        return None;
    }
    let real = |x| x as f64 / g.unit as f64;
    Some(Bounds {
        low: (g.edges & 1 != 0).then(|| real(g.low)),
        high: (g.edges & 2 != 0).then(|| real(g.high)),
        step: (g.stride != 0).then(|| real(g.stride)),
        from: real(g.origin),
        gaps,
    })
}
/// A finite part of the set lists this member by name.
fn listed(d: &Domain, key: &str) -> bool {
    match d {
        Domain::Finite(m) => m.index.contains(key),
        Domain::Pair(124, a, b) => listed(a, key) || listed(b, key),
        Domain::Pair(38, a, b) => listed(a, key) && listed(b, key),
        Domain::Pair(92, a, _) => listed(a, key),
        _ => false,
    }
}
#[derive(Clone)]
pub(crate) struct Scalar {
    pub(crate) key: String,
    kind: &'static str,
    nonnegative: bool,
    integer: bool,
}
// JavaScript string scalars are sequences of UTF-16 units. JSON permits escaped
// lone surrogates; preserve their identity even though Rust strings cannot hold them.
pub(crate) fn canonical_json_string(raw: &str) -> Option<String> {
    let inner = raw.strip_prefix('"')?.strip_suffix('"')?;
    let mut units = Vec::new();
    crate::syntax::quoted_parts(inner, EscapeMode::JsonText, |plain, code| {
        #[cfg(target_arch = "wasm32")]
        crate::wasm::append_units(plain, &mut units);
        #[cfg(not(target_arch = "wasm32"))]
        units.extend(plain.encode_utf16());
        if code > 0xffff {
            units.extend_from_slice(char::from_u32(code as u32)?.encode_utf16(&mut [0; 2]));
        } else if code >= 0 {
            units.push(code as u16);
        }
        Some(())
    })?;
    #[cfg(target_arch = "wasm32")]
    return serde_json::to_string(&crate::wasm::from_utf16(units)).ok();
    #[cfg(not(target_arch = "wasm32"))]
    canonical_native_units(units)
}
#[cfg(not(target_arch = "wasm32"))]
fn canonical_native_units(units: Vec<u16>) -> Option<String> {
    if let Ok(text) = String::from_utf16(&units) {
        return serde_json::to_string(&text).ok();
    }
    let mut quoted = String::from("\"");
    for item in char::decode_utf16(units) {
        match item {
            Ok(c) => {
                let escaped = serde_json::to_string(&c.to_string()).ok()?;
                quoted.push_str(&escaped[1..escaped.len() - 1]);
            }
            Err(e) => quoted.push_str(&format!("\\u{:04x}", e.unpaired_surrogate())),
        }
    }
    quoted.push('"');
    Some(quoted)
}
pub(crate) fn scalar(tokens: &[Token]) -> Option<Scalar> {
    let ts: Vec<_> = tokens.iter().filter(|t| t.kind != "newline").collect();
    let make = |key, kind| Scalar {
        key,
        kind,
        nonnegative: false,
        integer: false,
    };
    if let [t] = ts.as_slice() {
        if let Some((tag, body)) = crate::foreign::parts(t) {
            // A pattern and a language are sets of texts, not one text.
            if tag == "regex" || tag == "language" {
                return None;
            }
            return Some(make(
                format!("snippet:{tag}:{body}"),
                if tag == "json" { "json" } else { "snippet" },
            ));
        }
    }
    if let Some((find, input, regex)) = crate::foreign::query(tokens) {
        let input = scalar(std::slice::from_ref(input))?;
        let result = contains(&inline_domain(regex, find)?, &input)?;
        return Some(make(format!("symbol:{result}"), "symbol"));
    }
    if ts.len() == 1 && ts[0].kind == "string" {
        let raw = &ts[0].text;
        if raw.starts_with("\"\"\"") || raw.starts_with("'''") {
            return None;
        }
        let quoted = if raw.starts_with('"') {
            canonical_json_string(raw)?
        } else {
            serde_json::to_string(&crate::syntax::unescape(
                raw.get(1..raw.len().saturating_sub(1))?,
                EscapeMode::SingleValue,
            )?)
            .ok()?
        };
        // A name in quotes is the name (2026-12-08):
        // `"black"` and `black` are one member. It stays a text as well, so
        // it belongs to Text. The words true, false and null are values of
        // the language and no names; in quotes they are only texts.
        // A text that is no valid Unicode (a lone surrogate) is no name either.
        let key = match serde_json::from_str::<String>(&quoted) {
            Ok(name) if !["true", "false", "null"].contains(&name.as_str()) => {
                format!("symbol:{name}")
            }
            _ => format!("string:{quoted}"),
        };
        return Some(make(key, "string"));
    }
    if ts.len() == 1 && ts[0].kind == "id" {
        return Some(make(format!("symbol:{}", ts[0].text), "symbol"));
    }
    if !(ts.len() == 1 && ts[0].kind == "number"
        || ts.len() == 2 && ["-", "+"].contains(&ts[0].text.as_str()) && ts[1].kind == "number")
    {
        return None;
    }
    let raw = ts.last()?.text.as_str();
    let span = crate::syntax::decimal_span(raw, false)?;
    let exponent = span.power;
    let negative = ts[0].text == "-" && span.digits != 0;
    let digits = if span.digits == 0 {
        "0".to_owned()
    } else {
        raw.get(span.first as usize..=span.last as usize)?
            .replace('.', "")
    };
    Some(Scalar {
        key: format!(
            "number:{}{}e{}",
            if negative { "-" } else { "" },
            digits,
            exponent
        ),
        kind: "number",
        nonnegative: !negative,
        integer: exponent >= 0,
    })
}
fn scalar_text(s: &Scalar) -> Option<String> {
    if s.kind != "string" {
        return None;
    }
    if let Some(text) = s.key.strip_prefix("symbol:") {
        return Some(text.into());
    }
    serde_json::from_str(s.key.strip_prefix("string:")?).ok()
}
fn inline_domain(body: &str, find: bool) -> Option<Domain> {
    crate::foreign::compile(body, find).ok().map(Domain::Shape)
}

// The same two views as navigation-sets.ax. Each key occurs once
// in order, independently of the spelling stored by the query.
#[derive(Default)]
struct Members {
    order: Vec<String>,
    index: HashSet<String>,
}

impl Members {
    fn insert(&mut self, key: String) {
        if self.index.insert(key.clone()) {
            self.order.push(key);
        }
    }

    fn retain(&mut self, mut keep: impl FnMut(&str) -> bool) {
        self.order.retain(|key| {
            let retained = keep(key);
            if !retained {
                self.index.remove(key);
            }
            retained
        });
    }
}

enum Domain {
    /// A declared set with no definition has no scalar membership test.
    Opaque,
    Shape(crate::pattern::Pattern),
    /// Every text written in one language, `language"markdown"`: what is
    /// written `markdown"…"`, and a text in quotes, which says no language.
    Language(String),
    Finite(Members),
    Builtin(BuiltinSet),
    /// A range of numbers, or every nth one: `1..9`, `0..`, `Natural by 2`.
    Numbers(Numbers),
    /// Two sets joined, what two sets share, a set without another: kept as
    /// said where the members cannot be listed.
    Pair(i64, Box<Domain>, Box<Domain>),
}
/// The member behind a key, when it is a number.
fn number_keyed(key: &str) -> Option<Scalar> {
    let raw = key.strip_prefix("number:")?;
    let (m, e) = raw.split_once('e')?;
    Some(Scalar {
        key: key.into(),
        kind: "number",
        nonnegative: !m.starts_with('-'),
        integer: e.parse::<i64>().ok()? >= 0,
    })
}
impl Domain {
    fn stepped(self, step: Exact) -> Option<Domain> {
        if step.m <= 0 {
            return None;
        }
        let numbers = match self {
            Domain::Numbers(n) if n.step.is_none() => n,
            Domain::Builtin(family) => {
                let kind = domain_grid(family);
                if kind == 0 || (kind != 3 && step.e < 0) {
                    return None;
                }
                Numbers {
                    low: (family == NaturalSet).then_some(Exact::ZERO),
                    high: None,
                    step: None,
                }
            }
            _ => return None,
        };
        Some(Domain::Numbers(Numbers {
            step: Some(step),
            ..numbers
        }))
    }
    fn combine(left: Option<Domain>, right: Option<Domain>, op: i64) -> Option<Domain> {
        use crate::domain_reader::{domain_plan, domain_rank, domain_scan, PairPlan};

        let (left, right) = (left?, right?);
        if domain_rank(op) == 0 {
            return None;
        }
        let plan = domain_plan(
            op,
            matches!(left, Self::Finite(_)),
            matches!(right, Self::Finite(_)),
        );
        let pair = |a, b| Some(Self::Pair(op, Box::new(a), Box::new(b)));
        if plan == PairPlan::SymbolicPair {
            return pair(left, right);
        }
        let scan = domain_scan(plan);
        let (input, other) = if scan.right {
            (right, left)
        } else {
            (left, right)
        };
        let Self::Finite(mut items) = input else {
            return None;
        };
        if let Self::Finite(mut keys) = other {
            if scan.prefix {
                for key in items.order {
                    keys.insert(key);
                }
                return Some(Self::Finite(keys));
            }
            items.retain(|k| keys.index.contains(k) == scan.keep);
        } else {
            // An undecided key preserves both operands in their original order.
            let answers: Option<Vec<_>> = items.order.iter().map(|k| other.test_key(k)).collect();
            let Some(answers) = answers else {
                let input = Self::Finite(items);
                return if scan.right {
                    pair(other, input)
                } else {
                    pair(input, other)
                };
            };
            let mut answers = answers.into_iter();
            items.retain(|_| answers.next() == Some(scan.keep));
        }
        Some(Self::Finite(items))
    }

    fn test_key(&self, key: &str) -> Option<bool> {
        if let Some(n) = number_keyed(key) {
            return contains(self, &n);
        }
        match self {
            Self::Numbers(_) => Some(false),
            Self::Builtin(family @ (IntegerSet | NaturalSet | NumberSet | BoolSet)) => {
                let boolean = matches!(key, "symbol:true" | "symbol:false");
                Some(domain_holds(*family, domain_scalar(false, false, boolean), false) == 1)
            }
            _ => None,
        }
    }
    fn each(
        self,
        meaning: &str,
        n: Exact,
        display: &mut BTreeMap<String, String>,
    ) -> Option<Domain> {
        let apply = |x: Exact| -> Option<Exact> {
            match meaning {
                "plus" => x.plus(n),
                "minus" => x.plus(Exact {
                    m: n.m.checked_neg()?,
                    e: n.e,
                }),
                "times" => x.times(n),
                _ => None,
            }
        };
        let negative = meaning == "times" && n.m < 0;
        Some(match self {
            Domain::Finite(keys) => {
                let mut out = Members::default();
                for key in keys.order {
                    let x = apply(Exact::of(&number_keyed(&key)?)?)?;
                    let k = x.key();
                    display.insert(k.clone(), x.text());
                    out.insert(k);
                }
                Domain::Finite(out)
            }
            d if meaning == "times" && n.m == 0 => {
                // A symbolic difference or intersection can be empty.
                if let Domain::Pair(124, a, b) = d {
                    return Domain::combine(
                        a.each(meaning, n, display),
                        b.each(meaning, n, display),
                        124,
                    );
                }
                let (g, gaps) = d.grid()?;
                if g.edges >= 4 {
                    return Some(Domain::Finite(Members::default()));
                }
                if gaps || (g.unit == 0 && !matches!(d, Domain::Numbers(_))) {
                    return None;
                }
                display.insert(Exact::ZERO.key(), "0".into());
                let mut zero = Members::default();
                zero.insert(Exact::ZERO.key());
                Domain::Finite(zero)
            }
            Domain::Numbers(mut numbers) => {
                if negative {
                    numbers.align_last()?;
                }
                // A step counted from zero moves with the set only when it has a lowest number.
                if numbers.step.is_some() && numbers.low.is_none() && meaning != "times" {
                    return None;
                }
                let moved = |end: Option<Exact>| -> Option<Option<Exact>> {
                    match end {
                        Some(x) => Some(Some(apply(x)?)),
                        None => Some(None),
                    }
                };
                let (low, high) = (moved(numbers.low)?, moved(numbers.high)?);
                let step = match (meaning, numbers.step) {
                    ("times", Some(step)) => Some(step.times(Exact {
                        m: n.m.checked_abs()?,
                        e: n.e,
                    })?),
                    (_, step) => step,
                };
                let (low, high) = if negative { (high, low) } else { (low, high) };
                Domain::Numbers(Numbers { low, high, step })
            }
            Domain::Builtin(name) => match (name, meaning) {
                // A whole number added to a whole number is one.
                (IntegerSet, "plus" | "minus") if n.e >= 0 => Domain::Builtin(name),
                (NumberSet, _) => Domain::Builtin(name),
                (NaturalSet, _) => Domain::Numbers(Numbers {
                    low: Some(Exact::ZERO),
                    high: None,
                    step: Some(Exact { m: 1, e: 0 }),
                })
                .each(meaning, n, display)?,
                (IntegerSet, "times") if n.e >= 0 => Domain::Numbers(Numbers {
                    low: None,
                    high: None,
                    step: Some(Exact {
                        m: n.m.checked_abs()?,
                        e: n.e,
                    }),
                }),
                _ => return None,
            },
            // Adding and multiplying by a number that is not zero keeps
            // apart what was apart: joined, shared and taken away alike.
            Domain::Pair(op, a, b) => Domain::Pair(
                op,
                Box::new(a.each(meaning, n, display)?),
                Box::new(b.each(meaning, n, display)?),
            ),
            Domain::Opaque | Domain::Shape(_) | Domain::Language(_) => return None,
        })
    }
}
fn contains(d: &Domain, s: &Scalar) -> Option<bool> {
    match membership(d, s) {
        1 => Some(true),
        -1 => Some(false),
        _ => None,
    }
}

// The Axiom reader distinguishes an undecided predicate (-2) from
// a malformed expression (0). Rust already rejects malformed domains.
fn membership(d: &Domain, s: &Scalar) -> i64 {
    let holds = match d {
        Domain::Opaque => return -2,
        Domain::Finite(m) => m.index.contains(&s.key),
        Domain::Shape(shape) if s.kind == "string" => {
            let Some(text) = scalar_text(s) else {
                return -2;
            };
            let Some(hit) = shape.try_matches(&text) else {
                return -2;
            };
            hit
        }
        Domain::Shape(_) => false,
        Domain::Language(tag) => match s.kind {
            "string" => true,
            "json" => tag == "json",
            "snippet" => s.key.starts_with(&format!("snippet:{tag}:")),
            _ => false,
        },
        Domain::Builtin(family) => {
            let kind = match s.kind {
                "number" => domain_scalar(true, s.integer, false),
                "symbol" => domain_scalar(
                    false,
                    false,
                    matches!(s.key.as_str(), "symbol:true" | "symbol:false"),
                ),
                "string" => 4,
                "json" => 7,
                "snippet" => 8,
                _ => 5,
            };
            return domain_holds(*family, kind, s.nonnegative);
        }
        Domain::Numbers(n) if s.kind == "number" => {
            let Some(answer) = Exact::of(s).and_then(|x| n.holds(x)) else {
                return -2;
            };
            answer
        }
        Domain::Numbers(_) => false,
        Domain::Pair(op, a, b) => {
            let left = membership(a, s);
            let partial = domain_truth(*op, left, -2);
            return if partial == -2 {
                domain_truth(*op, left, membership(b, s))
            } else {
                partial
            };
        }
    };
    if holds {
        1
    } else {
        -1
    }
}
fn report(
    out: &mut BTreeMap<String, Vec<Finding>>,
    uri: &str,
    start: usize,
    end: usize,
    code: &str,
    message: String,
    error: bool,
) {
    out.get_mut(uri).unwrap().push(Finding {
        start,
        end,
        code: code.into(),
        message,
        severity: if error { "error" } else { "information" }.into(),
    });
}
pub fn analyze(sources: Vec<Source>) -> Analysis {
    analyze_documents(sources.into_iter().map(parse_source).collect())
}
pub fn analyze_documents(documents: Vec<DocumentModel>) -> Analysis {
    analyze_mode(documents, false)
}
/// `analyze_documents`, and in addition one `unverified-*` finding for every typed
/// value, set and contract whose check was not decided. `axiom verify` uses this,
/// so that a clean result means the checks ran, not that they were skipped.
pub fn analyze_documents_strict(documents: Vec<DocumentModel>) -> Analysis {
    analyze_mode(documents, true)
}
use crate::structure::{named_paths, path_names, path_tokens};
// A value written as members joined by `+`: `white + black`, or one member alone.
fn combination_written(tokens: &[Token]) -> bool {
    let ts: Vec<Token> = tokens
        .iter()
        .filter(|t| t.kind != "newline")
        .cloned()
        .collect();
    ts.split(|t| t.text == "+")
        .all(|item| scalar(item).is_some())
}
// A value written as a pointer to another value: `-> Shape.gap`.
pub(crate) fn value_path(tokens: &[Token]) -> Option<Vec<String>> {
    path_tokens(tokens, crate::body_reader::PathRule::PointerPath).map(path_names)
}

// One dotted name, with or without the pointer arrow in front of it.
pub(crate) fn plain_path(tokens: &[Token]) -> Option<Vec<String>> {
    path_tokens(tokens, crate::body_reader::PathRule::EitherPath).map(path_names)
}
// A field is selected by the file and path of the instance plus the
// name of the assignment. Borrow the declaration from this snapshot.
// Absence from the map is undecided. A stored None is a missing field.
type Fields<'a> = HashMap<(&'a str, &'a [String], &'a str), Option<&'a Declaration>>;

fn field_for<'a>(fields: &'a Fields<'a>, d: &'a Declaration) -> Option<Option<&'a Declaration>> {
    if d.kind != "value" || d.annotation.is_some() {
        return None;
    }
    fields
        .get(&(d.uri.as_str(), d.scope.as_slice(), d.name.as_str()))
        .copied()
}

fn constraint<'a>(
    fields: &'a Fields<'a>,
    d: &'a Declaration,
) -> Option<(&'a [Token], &'a Declaration)> {
    let owner = if d.annotation.is_some() {
        d
    } else {
        field_for(fields, d)??
    };
    Some((owner.annotation.as_ref()?, owner))
}

impl Analysis {
    // Group both the fields of each type and the assignments of each
    // instance once. Resolve a type once per instance, in its own scope.
    fn fields(&self) -> Fields<'_> {
        let mut out = Fields::new();
        let mut values = HashMap::<(&str, &[String]), HashMap<&str, Vec<&Declaration>>>::new();
        for doc in &self.documents {
            for d in &doc.declarations {
                if d.kind == "value" && !d.scope.is_empty() {
                    values
                        .entry((&d.uri, &d.scope))
                        .or_default()
                        .entry(&d.name)
                        .or_default()
                        .push(d);
                }
            }
        }
        for doc in &self.documents {
            let mut instances: HashMap<&[String], Vec<&Declaration>> = HashMap::new();
            for i in doc.declarations.iter().filter(|i| instance_kind(&i.kind)) {
                instances.entry(&i.path).or_default().push(i);
            }
            for (scope, parts) in instances {
                let [part] = parts.as_slice() else { continue };
                let Some(assigned) = values.get(&(part.uri.as_str(), scope)) else {
                    continue;
                };
                let Some(ty) = self.set_of(part).filter(|ty| ty.value.is_none()) else {
                    continue;
                };
                let declared = values.get(&(ty.uri.as_str(), ty.path.as_slice()));
                for &name in assigned.keys() {
                    let hits = declared
                        .and_then(|m| m.get(name))
                        .map_or(&[][..], Vec::as_slice);
                    let field = match field_choice(declared.is_some(), hits.len() as i64) {
                        FieldChoice::MissingField => None,
                        FieldChoice::OneField => hits.first().copied(),
                        _ => continue,
                    };
                    out.insert((part.uri.as_str(), scope, name), field);
                }
            }
        }
        out
    }
    // Whether a value names an instance of the type its annotation names:
    // `pet: Cat = tom` beside `Cat tom`. `None` when the annotation is not one
    // type that stands without a definition, or the value is not one instance.
    fn instance_of(
        &self,
        annotation: &[Token],
        typed: &Declaration,
        value: &[Token],
        owner: &Declaration,
    ) -> Option<bool> {
        let wanted = self.named(&plain_path(annotation)?, typed);
        let [wanted] = wanted.as_slice() else {
            return None;
        };
        if wanted.kind != "set" || wanted.value.is_some() {
            return None;
        }
        let named = self.named(&plain_path(value)?, owner);
        let [instance] = named.as_slice() else {
            return None;
        };
        if !instance_kind(&instance.kind) {
            return None;
        }
        let actual = self.named(&plain_path(instance.annotation.as_ref()?)?, instance);
        let [actual] = actual.as_slice() else {
            return None;
        };
        Some(actual.uri == wanted.uri && actual.start == wanted.start)
    }
    pub(crate) fn named(&self, path: &[String], owner: &Declaration) -> Vec<Declaration> {
        self.resolve(&Reference {
            path: path.to_vec(),
            scope: owner.scope.clone(),
            uri: owner.uri.clone(),
            group: owner.group.clone(),
            start: owner.start,
            end: owner.end,
            role: None,
        })
    }
    // The scalar a value stands for when it names another value: the reference is
    // followed, also through further references, to the one declaration it means.
    // `None` when it is not a path, does not resolve to exactly one value or loops.
    fn referred(&self, tokens: &[Token], owner: &Declaration, depth: usize) -> Option<Scalar> {
        let path = value_path(tokens)?;
        let found = self.named(&path, owner);
        let [d] = found.as_slice() else {
            return None;
        };
        if d.kind == "function" || depth > 16 {
            return None;
        }
        let value = d.value.as_ref()?;
        // A literal or a member name ends the chain; another pointer is followed.
        scalar(value).or_else(|| self.referred(value, d, depth + 1))
    }
    // Whether a name stands for a set: a builtin, an opaque type, or a declaration
    // whose value evaluates to a set. `None` while the name does not resolve; that
    // stays an open reference.
    fn names_set(&self, path: &[String], owner: &Declaration) -> Option<bool> {
        if path.len() == 1 && is_builtin(&path[0]) {
            return Some(true);
        }
        match self.named(path, owner).as_slice() {
            [] => None,
            [d] => Some(match &d.value {
                None => d.kind == "set",
                Some(v) => {
                    ["set", "value"].contains(&d.kind.as_str())
                        && (self.domain(v, d, &mut BTreeMap::new()).is_some()
                            || self.bag(v, d).is_some())
                }
            }),
            _ => Some(false),
        }
    }
    fn pure_body(&self, doc: &DocumentModel, d: &Declaration, body: &[Token]) -> Option<bool> {
        use crate::parser::PureRule;
        use crate::structure::{arms, between, input_parts, table_columns, table_labels};
        let contract = contract_parts(d.annotation.as_deref()?)?;
        let rule = crate::parser::pure_rule(doc, contract.input, body);
        if let Some(PureRule::Guards { fields, results }) = rule {
            for (name, field) in fields {
                let found = self.named(std::slice::from_ref(name), d);
                let [record] = found.as_slice() else {
                    return None;
                };
                if record.kind != "set" || record.value.is_some() {
                    return None;
                }
                let mut fields = self
                    .direct(&record.uri, &record.path)
                    .filter(|f| f.name == field);
                let f = fields.next()?;
                if fields.next().is_some()
                    || f.kind != "value"
                    || !matches!(f.annotation.as_deref(), Some([t]) if t.text == "Bool")
                {
                    return None;
                }
            }
            self.literal_outputs(contract.output, d, results.into_iter())?;
            return Some(true);
        }
        if let Some(PureRule::Affine(rule)) = rule {
            let (source, false) = self.number_grid(contract.input, d)? else {
                return None;
            };
            let (target, false) = self.number_grid(contract.output, d)? else {
                return None;
            };
            return Some(crate::number_grid::grid_affine(
                source,
                target,
                rule.base,
                rule.factor,
                rule.subtract,
            ));
        }
        let [open, inside @ .., close] = between(doc, body) else {
            return None;
        };
        if open.text != "{" || close.text != "}" {
            return None;
        }
        let cases = arms(inside, true)?;
        let columns = table_columns(self, d, &input_parts(contract.input)?)?;
        if !crate::body_reader::complete_table(columns, table_labels(&cases)?) {
            return Some(false);
        }
        self.literal_outputs(contract.output, d, cases.iter().map(|c| c.action))?;
        Some(true)
    }

    fn undecided(&self, fields: &Fields<'_>, out: &mut BTreeMap<String, Vec<Finding>>) {
        let mut note = |d: &Declaration, start: usize, end: usize, code: &str, message: String| {
            report(out, &d.uri, start, end, code, message, false);
        };
        for d in self.documents.iter().flat_map(|doc| &doc.declarations) {
            let sets = |tokens: &[Token], note: &mut dyn FnMut(usize, usize, String)| {
                for (path, start, end) in named_paths(tokens) {
                    if self.names_set(&path, d) == Some(false) {
                        note(
                            start,
                            end,
                            format!("{} does not name a set.", path.join(".")),
                        );
                    }
                }
            };
            let mut annotation =
                |start, end, message| note(d, start, end, "unverified-annotation", message);
            // A value inside an instance is held against the field it fills.
            let (set, owner) = match constraint(fields, d) {
                Some((set, owner)) => (Some(set), owner),
                None => (None, d),
            };
            match (set, &d.value) {
                (Some(a), _) if d.kind == "function" => {
                    let Some(contract) = contract_parts(a) else {
                        continue;
                    };
                    sets(contract.input, &mut annotation);
                    sets(contract.output, &mut annotation);
                    let effects = contract.effects.map_or(&[][..], |e| &e[1.min(e.len())..]);
                    for (path, start, end) in named_paths(effects) {
                        let defs = self.named(&path, d);
                        if !defs.is_empty() && (defs.len() > 1 || defs[0].kind != "effect") {
                            annotation(
                                start,
                                end,
                                format!("{} does not name an effect.", path.join(".")),
                            );
                        }
                    }
                }
                (Some(a), None) => sets(a, &mut annotation),
                (Some(a), Some(v)) if !v.is_empty() => {
                    let domain = self.domain(a, owner, &mut BTreeMap::new());
                    // A value that names another value is decided through it.
                    let through = match (self.referred(v, d, 0), &domain) {
                        (Some(s), Some(domain)) => contains(domain, &s).is_some(),
                        _ => false,
                    };
                    // A value of `N of Set` is decided by the ordinary check when it
                    // is written as a combination.
                    let combination = self.bag(a, owner).is_some() && combination_written(v);
                    let decided = through
                        || combination
                        || self.instance_of(a, owner, v, d).is_some()
                        || match (scalar(v), &domain) {
                            // A text block is text whatever it contains.
                            (None, Some(Domain::Builtin(n)))
                                if v.len() == 1 && v[0].kind == "string" && *n == TextSet =>
                            {
                                true
                            }
                            (Some(s), Some(domain)) => {
                                // A bare name is a value only as a member of a finite set;
                                // anywhere else it may be a reference, and nothing was decided.
                                let literal = s.kind != "symbol"
                                    || ["symbol:true", "symbol:false", "symbol:null"]
                                        .contains(&s.key.as_str())
                                    || listed(domain, &s.key);
                                literal && contains(domain, &s).is_some()
                            }
                            _ => false,
                        };
                    if !decided {
                        note(
                            d,
                            v[0].start,
                            v[v.len() - 1].end,
                            "unverified-value",
                            format!(
                                "Whether this value belongs to the declared set for {} was not decided.",
                                d.name
                            ),
                        );
                    }
                }
                (None, Some(v))
                    if v.len() > 1
                        && scalar(v).is_none()
                        && self.referred(v, d, 0).is_none()
                        && self.domain(v, d, &mut BTreeMap::new()).is_none()
                        && self.bag(v, d).is_none() =>
                {
                    note(
                        d,
                        v[0].start,
                        v[v.len() - 1].end,
                        "unverified-value",
                        format!("The set expression for {} cannot be evaluated.", d.name),
                    );
                }
                _ => {}
            }
        }
    }
}
fn declaration_finding(
    findings: &mut BTreeMap<String, Vec<Finding>>,
    d: &Declaration,
    span: (usize, usize),
    issue: DeclarationIssue,
    name: &str,
) {
    let notice = declaration_notice(issue);
    report(
        findings,
        &d.uri,
        span.0,
        span.1,
        &notice.code,
        notice.lead + name + &notice.tail,
        notice.error,
    );
}

fn concrete_key(d: &Declaration) -> Option<String> {
    let value = scalar(d.value.as_ref()?)?;
    (value.kind != "symbol"
        || matches!(
            value.key.as_str(),
            "symbol:true" | "symbol:false" | "symbol:null"
        ))
    .then_some(value.key)
}

fn analyze_mode(documents: Vec<DocumentModel>, strict: bool) -> Analysis {
    let documents = crate::library::with_library(documents);
    let mut findings = documents
        .iter()
        .map(|d| (d.source.uri.clone(), d.findings.clone()))
        .collect::<BTreeMap<_, _>>();
    let mut a = Analysis::for_resolution(documents);
    let groups = a.declaration_groups();
    let fields = a.fields();
    for m in &a.documents {
        let target = findings.get_mut(&m.source.uri).unwrap();
        target.extend(a.import_findings(m));
        target.extend(crate::probability::findings(m));
    }
    for ds in groups.iter().filter(|ds| ds.len() > 1) {
        let first = concrete_key(&ds[0]);
        let state = ds[1..].iter().fold(0, |state, d| {
            let next = concrete_key(d);
            definition_step(state, first.is_some() && next.is_some(), first == next)
        });
        for d in ds {
            declaration_finding(
                &mut findings,
                d,
                (d.start, d.end),
                definition_issue(state),
                &d.path.join("."),
            );
        }
    }
    for doc in &a.documents {
        let mut seen = HashSet::new();
        let members = std::cell::OnceCell::new();
        for r in &doc.references {
            let state = doc.declarations.iter().any(|d| {
                // Where the reference stands is asked first: a file asks
                // this of every value for every reference, and the set of a
                // value is only worked out for the one it stands in.
                let Some(value) = &d.value else {
                    return false;
                };
                if d.kind == "function"
                    || value.is_empty()
                    || r.start < value[0].start
                    || r.end > value.last().unwrap().end
                {
                    return false;
                }
                let Some((annotation, owner)) = constraint(&fields, d) else {
                    return false;
                };
                if a.bag(annotation, owner)
                    .is_some_and(|bag| bag.exact(value).is_some())
                {
                    return true;
                }
                let s = scalar(value);
                let domain = a.domain(annotation, owner, &mut BTreeMap::new());
                matches!((s,domain),(Some(s),Some(d)) if listed(&d,&s.key))
            });
            if seen.contains(&(r.start, r.end)) || state {
                continue;
            }
            seen.insert((r.start, r.end));
            let (defs, from_draft) = a.lookup(r);
            // UI components are implicit only as the result of a render map.
            if defs.is_empty()
                && r.path.len() == 1
                && doc.declarations.iter().any(|f| {
                    if f.kind != "function" || !crate::artifact::entry_name(&f.name) {
                        return false;
                    }
                    let output = crate::flow::contract(f).output;
                    output.first().is_some_and(|t| t.start == r.start)
                        && crate::artifact::ui_type(&r.path[0])
                })
            {
                continue;
            }
            // Built-in calls are available without a library. An ordinary
            // field, an unrelated free name and an unknown receiver are
            // still checked by the normal resolver.
            if defs.is_empty()
                && r.path
                    .last()
                    .is_some_and(|n| crate::artifact::entry_name(n))
                && doc
                    .tokens
                    .iter()
                    .find(|t| t.start >= r.end && t.kind != "newline" && t.kind != "comment")
                    .is_some_and(|t| t.text == "(")
                && (r.path.len() == 1 || {
                    let mut receiver = r.clone();
                    receiver.path.pop();
                    a.resolve(&receiver).len() == 1
                })
            {
                continue;
            }
            // The names of solids are known where the text declares nothing
            // under them (crate::solid): `Box plate` misses no reference.
            if defs.is_empty()
                && r.path.len() == 1
                && (crate::solid::known(&r.path[0]) || crate::icon::known(&r.path[0]))
            {
                continue;
            }
            // Nor does the axis a solid names: the `y` of `along = y`.
            if defs.is_empty() && crate::solid::axis_named(&doc.declarations, r) {
                continue;
            }
            // Nor does the component of a `.jsx` file a function draws with
            // (`dial: Angle -> Dial ! {}`, embed.rs): it is no Axiom, and
            // while it is missing the import says that already.
            if defs.is_empty()
                && r.path.len() == 1
                && doc.imports.iter().any(|i| {
                    r.scope.starts_with(&i.scope)
                        && i.specifier
                            .as_deref()
                            .is_some_and(crate::imports::is_renderer)
                        && i.bindings
                            .iter()
                            .any(|b| b.kind == "document" && b.local == r.path[0])
                })
            {
                continue;
            }
            let constraint_draft = defs.is_empty()
                && !from_draft
                && doc.declarations.iter().any(|d| {
                    let (Some(an), Some(v)) = (&d.annotation, &d.value) else {
                        return false;
                    };
                    if an.is_empty()
                        || v.is_empty()
                        || d.kind == "function"
                        || r.start < v[0].start
                        || r.end > v.last().unwrap().end
                    {
                        return false;
                    }
                    doc.references.iter().any(|rr| {
                        rr.start >= an[0].start
                            && rr.end <= an.last().unwrap().end
                            && a.unvalidated_reference(rr)
                    })
                });
            if defs.is_empty()
                && !from_draft
                && !constraint_draft
                && r.role.is_none()
                && r.path.len() == 1
                && members
                    .get_or_init(|| context::members(&a, doc))
                    .contains(&(r.start, r.end))
            {
                continue;
            }
            let issue = policy::reference_decision(policy::ReferenceFacts {
                present: !defs.is_empty(),
                many: defs.len() > 1,
                from_draft,
                constraint_draft,
            });
            if issue == ImportIssue::ImportOk {
                continue;
            }
            let message = import_message(policy::import_notice(issue), &r.path.join("."), "");
            report(
                &mut findings,
                &r.uri,
                r.start,
                r.end,
                &policy::import_code(issue),
                message,
                false,
            );
        }
        for d in &doc.declarations {
            // An instance is one state of its type: what it sets has to be a
            // field of that type.
            if let Some(None) = field_for(&fields, d) {
                declaration_finding(
                    &mut findings,
                    d,
                    (d.start, d.end),
                    DeclarationIssue::WrongField,
                    &d.name,
                );
                continue;
            }
            let (Some((annotation, owner)), Some(value)) = (constraint(&fields, d), &d.value)
            else {
                continue;
            };
            if d.kind == "function" || value.is_empty() {
                continue;
            }
            if crate::icon::ui_slot(&a, annotation, owner) {
                if let Err(why) = crate::icon::drawing(&a, value, d, 0) {
                    report(
                        &mut findings,
                        &d.uri,
                        value[0].start,
                        value.last().unwrap().end,
                        "invalid-value",
                        why,
                        true,
                    );
                }
                continue;
            }
            // An instance belongs to the type it was written with, and to no other.
            match a.instance_of(annotation, owner, value, d) {
                Some(true) => continue,
                Some(false) => {
                    declaration_finding(
                        &mut findings,
                        d,
                        (value[0].start, value.last().unwrap().end),
                        DeclarationIssue::WrongInstance,
                        &d.name,
                    );
                    continue;
                }
                None => {}
            }
            // A value of `N of Set` is one combination of it: `white + black`.
            if let Some(bag) = a.bag(annotation, owner) {
                // Only what is written as members joined by `+` is decided here;
                // any other expression stays open.
                if combination_written(value) && bag.exact(value).is_none() {
                    report(
                        &mut findings,
                        &d.uri,
                        value[0].start,
                        value.last().unwrap().end,
                        "invalid-value",
                        format!(
                            "Value is not a combination of {} of the declared set for {}.",
                            bag.size, d.name
                        ),
                        true,
                    );
                }
                continue;
            }
            let Some(domain) = a.domain(annotation, owner, &mut BTreeMap::new()) else {
                continue;
            };
            // The value itself, or the value it names: `gap: Space = Shape.gap`
            // has to belong to Space as much as a literal does.
            let s = match scalar(value) {
                Some(s)
                    if s.kind != "symbol"
                        || ["symbol:true", "symbol:false", "symbol:null"]
                            .contains(&s.key.as_str())
                        || listed(&domain, &s.key) =>
                {
                    s
                }
                _ => match a.referred(value, d, 0) {
                    Some(s) => s,
                    None => continue,
                },
            };
            if contains(&domain, &s) == Some(false) {
                declaration_finding(
                    &mut findings,
                    d,
                    (value[0].start, value.last().unwrap().end),
                    DeclarationIssue::WrongValue,
                    &d.name,
                );
            }
        }
    }
    // A target that is split has to be the sum of its parts (deltas.rs).
    for doc in &a.documents {
        if !doc.declarations.iter().any(|d| d.kind == "target") {
            continue;
        }
        let uri = &doc.source.uri;
        for (start, end, code, message) in crate::deltas::notes(&crate::deltas::deltas(&a, uri)) {
            report(&mut findings, uri, start, end, code, message, false);
        }
    }
    if strict {
        // Resolve pure tables, guards and affine rules after imports,
        // signatures and scopes are available.
        for doc in &a.documents {
            let outside: HashSet<_> = doc
                .findings
                .iter()
                .filter(|f| f.code == "unverified-expression")
                .map(|f| f.start)
                .collect();
            for d in &doc.declarations {
                if d.kind != "function" || outside.contains(&d.start) {
                    continue;
                }
                if let Some(body) = &d.value {
                    if a.pure_body(doc, d, body) != Some(true) {
                        report(&mut findings, &d.uri, d.start, d.end, "unverified-function-body",
                            "Cannot verify complete input coverage, safe arithmetic and result membership for this function.".into(), false);
                    }
                }
            }
        }
        a.undecided(&fields, &mut findings);
    }
    for (uri, finding) in a.nesting_findings() {
        findings.get_mut(&uri).unwrap().push(finding);
    }
    a.findings = findings;
    a
}

#[cfg(test)]
mod tests {
    use super::*;
    fn source(name: &str, text: &str) -> Source {
        Source {
            uri: format!("file:///workspace/{name}"),
            text: text.into(),
            group: Some("workspace".into()),
        }
    }
    #[test]
    fn repeated_paths_keep_distinct_physical_blocks_and_one_logical_scope() {
        let text =
            "Settings\nSettings root {\n Settings item { a = 1 }\n Settings item { b = 2 }\n}\n";
        let mut first = parse_source(source("first.ax", text));
        first.declarations.reverse();
        first.regions.reverse();
        let second = parse_source(source("second.ax", &text.replace("a = 1", "c = 3")));
        let a = Analysis::for_resolution(vec![first, second]);
        for (doc, expected) in a.documents.iter().zip(["a", "c"]) {
            let owner = doc.declarations.iter().find(|d| d.name == "root").unwrap();
            let children = a.instances_in(owner);
            assert_eq!(children.len(), 2);
            assert!(children[0].start < children[1].start);
            for (child, name) in children.iter().zip([expected, "b"]) {
                let found = a.in_block(child);
                assert_eq!(found.len(), 1);
                assert_eq!(found[0].name, name);
                let indexed: Vec<_> = a.values_in(child).map(|c| c.start).collect();
                let scanned: Vec<_> = doc
                    .declarations
                    .iter()
                    .filter(|c| c.scope == child.path && c.kind == "value")
                    .map(|c| c.start)
                    .collect();
                assert_eq!(indexed, scanned);
            }
        }
    }

    fn strict_codes(text: &str) -> Vec<String> {
        let uri = "file:///workspace/model.axiom";
        let a = analyze_documents_strict(vec![crate::parser::parse_source_strict(source(
            "model.axiom",
            text,
        ))]);
        a.findings[uri].iter().map(|f| f.code.clone()).collect()
    }
    #[test]
    fn partial_membership_agrees_with_all_boolean_completions() {
        let domains = [
            ("Unit", vec![false, true]),
            ("Text", vec![false]),
            ("Integer", vec![true]),
        ];
        for (left, a) in &domains {
            for (right, b) in &domains {
                for op in ["|", "∪", "&", "∩", "\\", "∖"] {
                    let mut answers = HashSet::new();
                    for &x in a {
                        for &y in b {
                            answers.insert(match op {
                                "|" | "∪" => x || y,
                                "&" | "∩" => x && y,
                                _ => x && !y,
                            });
                        }
                    }
                    let input = format!("value: {left} {op} {right} = 3\n");
                    let codes = strict_codes(&input);
                    assert_eq!(
                        codes.iter().any(|s| s == "invalid-value"),
                        !answers.contains(&true),
                        "{input}"
                    );
                    assert_eq!(
                        codes.iter().any(|s| s == "unverified-value"),
                        answers.len() == 2,
                        "{input}"
                    );
                    assert!(
                        !codes.iter().any(|s| s == "unverified-expression"),
                        "{input}"
                    );
                }
            }
        }
        assert_eq!(strict_codes("a: 0..1 ∖ Number = 1e50\n"), ["invalid-value"]);
        assert!(strict_codes("a: 0..1 ∖ Text = 1e50\n")
            .iter()
            .any(|s| s == "unverified-value"));
    }

    #[test]
    fn builtin_positions_and_families_are_stable() {
        let expected = [
            TextSet, TextSet, BoolSet, NumberSet, IntegerSet, NaturalSet, NaturalSet, IntegerSet,
            NumberSet, NumberSet, OpaqueSet, OpaqueSet, OpaqueSet, UnitSet, SnippetSet, JsonSet,
            OpaqueSet,
        ];
        let names = crate::parser::BUILTIN_NAMES;
        assert_eq!(
            names.join(" "),
            "Text String Bool Number Integer Natural ℕ ℤ ℚ ℝ Dist List Set Unit Snippet Json Artifact"
        );
        for (name, family) in names.iter().zip(expected) {
            assert_eq!(crate::parser::builtin_family(name), Some(family));
        }
    }

    #[test]
    fn tagged_source_regex_constraints_and_queries() {
        let text = r##"Color = regex"#[0-9a-fA-F]{6}"
accent: Color = "#86d9ea"
bad: Color = "prefix#86d9ea"
whole: {false} = matches("x42", regex"\d+")
part: {true} = find("x42", regex"\d+")
wrong: {true} = matches("x42", regex"\d+")
data: Json = json'{"n": 1}'
shader: Snippet = glsl"""void main() { /* kept */ }"""
notText: Text = sql"select 1"
"##;
        let result = findings(text);
        assert_eq!(result.len(), 3, "{result:?}");
        assert!(
            result.iter().all(|(_, severity)| severity == "error"),
            "{result:?}"
        );
        assert!(findings("data: Json = json'{oops}'\n")
            .iter()
            .any(|(code, level)| code == "invalid-json" && level == "error"));
        assert!(findings("Bad = regex\"[\"\n")
            .iter()
            .any(|(code, level)| code == "invalid-regex" && level == "error"));
    }
    const SETS: &str = "Path\neffect Files\nExit = {0, 1, 2}\nKind = {a, b}\n";
    fn findings(text: &str) -> Vec<(String, String)> {
        let uri = "file:///workspace/model.axiom";
        let a = analyze_documents_strict(vec![crate::parser::parse_source_strict(source(
            "model.axiom",
            text,
        ))]);
        a.findings
            .get(uri)
            .into_iter()
            .flatten()
            .map(|f| (f.code.clone(), f.severity.clone()))
            .collect()
    }
    #[test]
    fn grid_reversal_rejects_the_unreachable_endpoint() {
        let cases = "Mirror = 1..6 by 2 * -1\n";
        for (x, belongs) in [(-6, false), (-5, true), (-4, false), (-3, true), (-1, true)] {
            let errors = findings(&format!("{cases}member: Mirror = {x}\n"));
            assert_eq!(errors.iter().any(|(k, _)| k == "invalid-value"), !belongs);
            assert!(!errors.iter().any(|(k, _)| k.starts_with("unverified")));
        }
    }
    #[test]
    fn exact_limits_do_not_wrap_or_allocate_by_exponent() {
        let max = Exact { m: i128::MAX, e: 0 };
        let min = Exact { m: i128::MIN, e: 0 };
        let mut grid = Numbers {
            low: Some(min),
            high: Some(max),
            step: Some(Exact { m: 2, e: 0 }),
        };
        assert_eq!(grid.holds(max), Some(false));
        grid.align_last().unwrap();
        assert_eq!(grid.high.unwrap().m, i128::MAX - 1);
        assert!(Domain::Numbers(grid)
            .each("times", min, &mut BTreeMap::new())
            .is_none());
        for e in [i32::MIN, i32::MAX] {
            let n = Exact { m: 10, e };
            assert_eq!(n.text(), format!("10e{e}"));
            assert_eq!(n.key(), format!("number:1e{}", i64::from(e) + 1));
        }
    }
    #[test]
    fn an_operator_on_numbers_works_on_each_member_of_a_set() {
        let sets = "Size = 0..10\nShifted = Size + 10\nPair = {1, 2} * 3\nBoth = (0..9 | 20..29) + 1\nOdd = Natural * 2 + 1\nHalf = 0..10 by 2 * 0.5\nDown = 1..3 * -1\n";
        for (value, holds) in [
            ("Shifted = 15", true),
            ("Shifted = 9", false),
            ("Pair = 6", true),
            ("Pair = 2", false),
            ("Both = 25", true),
            ("Both = 15", false),
            ("Odd = 7", true),
            ("Odd = 8", false),
            ("Half = 3", true),
            ("Half = 2.5", false),
            ("Down = -2", true),
            ("Down = 2", false),
        ] {
            let text = format!("{sets}x: {value}\n");
            let found = findings(&text);
            let wrong = found.iter().any(|(code, _)| code == "invalid-value");
            assert_eq!(!wrong, holds, "{value}: {found:?}");
            assert!(
                !found.iter().any(|(code, _)| code.starts_with("unverified")),
                "{value}: {found:?}"
            );
        }
    }
    #[test]
    fn a_range_written_in_words_is_a_range() {
        // `through` is the two dots of `..`.
        let en = crate::syntax::Notation::named("en").unwrap();
        let codes = |value: &str| -> Vec<String> {
            let text =
                format!("Size = (0 through 9 union 20 through 29) plus 1\nx: Size = {value}\n");
            let a = analyze_documents_strict(vec![crate::parser::parse_source_strict_in(
                source("model.axiom", &text),
                &en,
            )]);
            a.findings
                .get("file:///workspace/model.axiom")
                .into_iter()
                .flatten()
                .map(|f| f.code.clone())
                .collect()
        };
        assert_eq!(codes("25"), Vec::<String>::new());
        assert_eq!(codes("15"), ["invalid-value"]);
    }
    #[test]
    fn a_name_in_quotes_is_the_name() {
        // `"a"` and `a` are one member, whichever way the set or the value
        // is written; in quotes it is a text as well.
        for body in [
            "x: Kind = \"a\"",
            "x: {\"a\", \"b\"} = a",
            "x: {\"two words\", b} = \"two words\"",
            "x: Kind | {\"c\"} = c",
            "x: Text = \"a\"",
            "Cat {\n    color: Kind\n}\nCat tom {\n    color = \"a\"\n}",
        ] {
            assert_eq!(findings(&format!("{SETS}{body}\n")), [], "{body}");
        }
        // A set does not hold a member twice because it is written twice.
        let a = analyze(vec![source(
            "model.axiom",
            "x: {a, \"a\"} = a\nx: {a} = \"a\"\n",
        )]);
        assert!(a.findings.values().flatten().all(|f| f.severity != "error"));
        for (body, code) in [
            ("x: Kind = \"c\"", "invalid-value"),
            // A number and the words true, false and null are no names.
            ("x: Exit = \"1\"", "invalid-value"),
            ("x: Bool = \"true\"", "invalid-value"),
            ("x: {\"true\"} = true", "invalid-value"),
        ] {
            let found = findings(&format!("{SETS}{body}\n"));
            assert!(
                found.contains(&(code.to_string(), "error".to_string())),
                "{body}: {found:?}"
            );
        }
    }
    #[test]
    fn an_instance_is_one_state_of_its_type() {
        let cat = "Cat {\n    name: Text, color: Kind\n    lives: Natural\n    describe: Cat -> Text ! {}\n}\n";
        // Every field it sets belongs to the set the type gives that field;
        // a field it leaves out stays open and is no finding.
        for body in [
            "Cat tom {\n    name = \"Leo\", color = a\n}",
            "Cat tom {\n    color = b\n    lives = 9\n}",
            "Cat tom",
            "Path here {\n    anything = 1\n}",
            "namespace Home {\n    Cat tom {\n        color = a\n    }\n}",
        ] {
            assert_eq!(findings(&format!("{SETS}{cat}{body}\n")), [], "{body}");
        }
        for (body, code) in [
            ("Cat tom {\n    color = \"c\"\n}", "invalid-value"),
            ("Cat tom {\n    lives = -1\n}", "invalid-value"),
            ("Cat tom {\n    name = 3\n}", "invalid-value"),
            ("Cat tom {\n    age = 3\n}", "unknown-field"),
        ] {
            assert_eq!(
                findings(&format!("{SETS}{cat}{body}\n")),
                [(code.to_string(), "error".to_string())],
                "{body}"
            );
        }
        // A name outside the set is not decided, as for a typed value.
        let open = findings(&format!("{SETS}{cat}Cat tom {{\n    color = c\n}}\n"));
        assert_eq!(
            open,
            [
                ("missing-reference".to_string(), "information".to_string()),
                ("unverified-value".to_string(), "information".to_string())
            ]
        );
    }
    #[test]
    fn an_instance_is_a_value_of_its_type_and_of_no_other() {
        let types = "Cat {\n    paw: Kind\n    Tail\n}\nDog\nCat tom\nDog rex\nCat.Tail stub\n";
        for body in [
            "pet: Cat = tom",
            "pet: Cat = -> tom",
            "tail: Cat.Tail = stub",
            "config Home {\n    Cat inner\n    pet: Cat = inner\n}",
            "Number length",
        ] {
            let found = findings(&format!("{SETS}{types}{body}\n"));
            assert_eq!(found, [], "{body}");
        }
        for body in ["pet: Cat = rex", "tail: Cat.Tail = tom"] {
            let found = findings(&format!("{SETS}{types}{body}\n"));
            assert_eq!(
                found,
                [("invalid-value".to_string(), "error".to_string())],
                "{body}"
            );
        }
        // What is not a type cannot be the type of an instance, and an
        // instance is not a set.
        for body in ["namespace Web {\n}\nWeb site", "x: tom"] {
            let found = findings(&format!("{SETS}{types}{body}\n"));
            assert_eq!(
                found,
                [(
                    "unverified-annotation".to_string(),
                    "information".to_string()
                )],
                "{body}"
            );
        }
        // A type that is not there stays an open reference.
        let found = findings(&format!("{SETS}Ghost boo\n"));
        assert_eq!(
            found,
            [("missing-reference".to_string(), "information".to_string())]
        );
    }
    #[test]
    fn guards_require_total_branches_typed_fields_and_admitted_outputs() {
        let verify = |domain: &str, body: &str| {
            let src = format!(
                "R {{ ok: Bool, n: Integer }}\nD = {{yes, no}}\nf: {domain} -> D ! {{}} = {{ {body} }}\n"
            );
            strict_codes(&src)
        };
        for (domain, body) in [
            ("Bool", "x => { if x { return yes } return no }"),
            ("R", "x in R => { if not x.ok { return no } return yes }"),
            (
                "(Integer, Integer)",
                "(x, y) => { if x > y { return yes } return no }",
            ),
        ] {
            assert!(verify(domain, body).is_empty(), "{body}");
        }
        for body in [
            "x => { if x.n { return yes } return no }",
            "x => { if x.unknown { return yes } return no }",
            "x => { if x.ok { return yes } return missing }",
            "x => { if x.ok { return yes } if x.ok { return missing } return no }",
            "x => { if x.ok { return yes } }",
            "x => { if x.ok { return yes } return no + 1 }",
            "x => { if x.ok { return yes } return no return yes }",
            "x => { if call(x) { return yes } return no }",
            "x => { if other.ok { return yes } return no }",
            "yes => { if yes.ok { return yes } return no }",
        ] {
            let codes = verify("R", body);
            assert!(codes.iter().any(|c| c.starts_with("unverified")), "{body}");
        }
    }
    #[test]
    fn affine_rules_check_the_input_grid_and_intermediate_overflow() {
        let proved = |source: &str, target: &str, row: &str| {
            let src = format!("A = {source}\nB = {target}\nf: A -> B ! {{}} = {{ {row} }}\n");
            let codes = strict_codes(&src);
            !codes.iter().any(|code| code.starts_with("unverified"))
        };
        let a = "-2..4 by 2";
        for (target, row) in [
            ("1..19 by 6", "x in A => 7 + 3 * x"),
            ("1..19 by 6", "x in A => 13 - x * 3"),
            ("-6..12 by 6", "x in A => x * 3"),
            ("Natural", "x in A => 2 + x"),
            ("1..2 by 2", "x in A => 1 + 0 * x"),
        ] {
            assert!(proved(a, target, row), "{target} {row}");
        }
        for (source, target, row) in [
            (a, "1..19 by 9", "x in A => 7 + 3 * x"),
            (a, "0..20 by 2", "x in A => 7 + 3 * x"),
            (a, "1..18", "x in A => 7 + 3 * x"),
            (a, "1..19 \\ {7}", "x in A => 7 + 3 * x"),
            ("-2..4", "Integer", "x in A => 7 + 3 * x"),
            (a, "Integer", "x in A => 7 + 3 * y"),
            (a, "Integer", "x in B => 7 + 3 * x"),
            (a, "Integer", "x in A => 1.5 * x"),
            (a, "Integer", "x in A => 9223372036854775808 * x"),
            (a, "Integer", "x in A => 9223372036854775807 - x"),
            (a, "Integer", "x in A => 9223372036854775807 + x"),
            (
                "2..3 by 1",
                "Integer",
                "x in A => 9223372036854775807 - 4611686018427387904 * x",
            ),
        ] {
            assert!(!proved(source, target, row), "{source} {target} {row}");
        }
    }

    #[test]
    fn direct_tables_require_exact_coverage_and_admitted_results() {
        let check = |input: &str, output: &str, rows: &str| {
            let src = format!("State = {{on, off}}\nAnswer = {{yes, no}}\nf: {input} -> {output} ! {{}} = {{ {rows} }}\n");
            strict_codes(&src)
                .into_iter()
                .filter(|c| c.starts_with("unverified"))
                .collect::<Vec<_>>()
        };
        let table = "(on, true) => yes; (on, false) => no; (off, true) => no; (off, false) => yes";
        for (input, output, rows) in [
            ("State", "Answer", "off => yes; on => yes"),
            ("Bool", "Answer", "true => yes\nfalse => no"),
            ("(State, Bool)", "Answer", table),
        ] {
            assert!(check(input, output, rows).is_empty(), "{rows}");
        }
        for (input, output, rows) in [
            ("State", "Answer", "on => yes"),
            ("State", "Answer", "on => yes; on => no"),
            ("State", "Answer", "on => yes; other => no"),
            ("State", "Answer", "on => yes; off => unknown"),
            ("Integer", "Answer", "zero => yes"),
            ("State", "Missing", "on => yes; off => no"),
            (
                "(State, Bool)",
                "Answer",
                "(on, true) => yes; (off, false) => no",
            ),
            (
                "(State, Bool)",
                "Answer",
                "(on, true) => yes; (on, false) => no; (off, true) => no; (on, true) => yes",
            ),
        ] {
            assert_eq!(
                check(input, output, rows),
                ["unverified-function-body"],
                "{rows}"
            );
        }
    }
    #[test]
    fn opaque_sets_are_domains_without_implied_members() {
        for body in [
            "Choice = Path | Exit\nf: (Choice, List(Path)) -> Choice ! {}",
            "Choice = Path | Exit\nx: Choice = 1",
            "f: List((Path, Exit)) -> (Exit, Path) ! {Files}",
        ] {
            assert_eq!(
                strict_codes(&format!("{SETS}{body}\n")),
                Vec::<String>::new(),
                "{body}"
            );
        }
        for (body, expected) in [
            ("x: Path | Exit = 8", "unverified-value"),
            ("x: Path & Exit = 8", "invalid-value"),
            ("x: Path & Exit = 1", "unverified-value"),
            ("x: Exit \\ Path = 1", "unverified-value"),
            ("x: Exit \\ Path = 8", "invalid-value"),
            ("Bad = Path + 2", "unverified-value"),
            ("Bad = Path | Unknown", "unverified-value"),
            ("Bad = Path | Bad", "unverified-value"),
            ("Bad = Files | Exit", "unverified-value"),
            ("component C {}\nBad = C | Exit", "unverified-value"),
            ("v: Exit\nBad = v | Path", "unverified-value"),
            (
                "f: (Path, List(Files)) -> Exit ! {}",
                "unverified-annotation",
            ),
        ] {
            let codes = strict_codes(&format!("{SETS}{body}\n"));
            assert!(
                codes.iter().any(|code| code == expected),
                "{body}: {codes:?}"
            );
        }
    }
    #[test]
    fn strict_analysis_accepts_what_it_decided() {
        for body in [
            "x: Exit = 2",
            "x: Kind = a",
            "x: Exit | Kind = b",
            "x: (Exit | {5}) & {5, 1} = 5",
            "x: Exit \\ {0} = 1",
            "x: {\"only\"} = \"only\"",
            "x: Integer = -1",
            "x: Text = \"\"\"block\"\"\"",
            "x: Bool = true",
            "x: Path",
            "x: Kind",
            "x = -1",
            "Both = Exit | Kind",
            "Small = Exit & {0, 1}",
            "f: Path -> Exit ! {Files}",
            "f: Path -> Exit | Kind ! {}",
            "f: Text -> Bool",
        ] {
            let codes = strict_codes(&format!("{SETS}{body}\n"));
            assert!(
                codes.iter().all(|c| c == "missing-effects"),
                "{body}: {codes:?}"
            );
        }
    }
    #[test]
    fn strict_analysis_reports_what_it_did_not_decide() {
        for (body, code) in [
            ("x: Kind = c", "unverified-value"),
            ("x: Path = \"a\"", "unverified-value"),
            ("x: Number = other", "unverified-value"),
            ("x: Bool = maybe", "unverified-value"),
            ("x: List = \"a\"", "unverified-value"),
            ("x: Missing = 1", "unverified-value"),
            ("x: Exit = \"\"\"block\"\"\"", "unverified-value"),
            ("Broken = Exit | Missing", "unverified-value"),
            ("Loop = Loop | Exit", "unverified-value"),
            ("component C {}\nx: C", "unverified-annotation"),
            ("component C {}\nf: C -> Exit ! {}", "unverified-annotation"),
            ("f: Path -> Exit ! {Path}", "unverified-annotation"),
            ("x: Exit = 3", "invalid-value"),
        ] {
            let codes = strict_codes(&format!("{SETS}{body}\n"));
            assert!(codes.iter().any(|c| c == code), "{body}: {codes:?}");
        }
    }
    #[test]
    fn a_value_of_a_set_of_combinations_is_checked() {
        let codes = |text: &str| -> Vec<String> {
            let a = analyze(vec![source("a.axiom", text)]);
            a.findings
                .values()
                .flatten()
                .map(|f| f.code.clone())
                .collect()
        };
        let sets = "Color = {white, black}\nPaws = 2 of Color\n";
        // A combination of the set, in any order: nothing to say, its members are no references.
        assert_eq!(
            codes(&format!(
                "{sets}a: Paws = black + white\nb: 2 of Color = white + white\nc: Paws\n"
            )),
            Vec::<String>::new()
        );
        for wrong in ["white", "white + green", "white + black + black"] {
            assert!(
                codes(&format!("{sets}a: Paws = {wrong}\n")).contains(&"invalid-value".to_string()),
                "{wrong}"
            );
        }
        // An expression that is not written as a combination stays open.
        assert!(
            !codes(&format!("{sets}a: Paws = f(white)\n")).contains(&"invalid-value".to_string())
        );
        assert!(strict_codes(&format!(
            "{sets}a: Paws = -> other\nother: Paws = white + white\n"
        ))
        .contains(&"unverified-value".to_string()));
        // Strict: the name of such a set names a set, and its value is decided.
        assert_eq!(
            strict_codes(&format!(
                "{sets}a: Paws = white + black\nf: Paws -> Color ! {{}}\n"
            )),
            Vec::<String>::new()
        );
    }

    #[test]
    fn strict_findings_stay_out_of_the_ordinary_check() {
        let a = analyze(vec![source("model.axiom", "Kind = {a}\nx: Kind = c\n")]);
        assert!(a.findings["file:///workspace/model.axiom"]
            .iter()
            .all(|f| !f.code.starts_with("unverified")));
    }
    #[test]
    fn equivalent_uri_spellings_resolve_without_changing_public_uris() {
        for (filename, loaded) in [
            ("plus+name.axiom", "plus+name.axiom"),
            ("plus+name.axiom", "plus%2bname.axiom"),
            ("percent%name.axiom", "percent%25name.axiom"),
            ("hash#name.axiom", "hash%23name.axiom"),
            ("question?name.axiom", "question%3Fname.axiom"),
            ("escaped%2Bname.axiom", "escaped%252Bname.axiom"),
        ] {
            let target = source(loaded, "Allowed = {1}\n");
            let original_uri = target.uri.clone();
            let a = analyze(vec![
                target,
                source(
                    "entry.axiom",
                    &format!("import {{Allowed}} from './{filename}'\nx: Allowed = 2\n"),
                ),
            ]);
            let findings = &a.findings["file:///workspace/entry.axiom"];
            assert_eq!(findings.len(), 1, "{filename}: {findings:?}");
            assert_eq!(findings[0].code, "invalid-value");
            let entry = &a.documents[1];
            assert_eq!(
                a.import_target(entry, &entry.imports[0])
                    .unwrap()
                    .source
                    .uri,
                original_uri
            );
            assert_eq!(a.resolve(&entry.references[0])[0].uri, original_uri);
            assert!(a.findings.contains_key(&original_uri));
        }
    }
    #[test]
    fn indexed_resolution_at_editor_workspace_limit() {
        // 500 files, 6500 declarations and 6000 cross-file references. Exercise
        // the retained indexed algorithm without a machine-dependent time limit.
        const FILES_PER_KIND: usize = 250;
        const FIELDS: usize = 12;
        let mut sources = vec![];
        let mut targets = HashMap::new();
        for i in 0..FILES_PER_KIND {
            let next = (i + 1) % FILES_PER_KIND;
            let fields = (0..FIELDS)
                .map(|f| format!("field{f}: Natural = {i}\n"))
                .collect::<String>();
            let references = (0..FIELDS)
                .map(|f| format!("uses Peer.field{f}\n"))
                .collect::<String>();
            let name = format!("file{i}.axiom");
            let model = source(&name, &format!(
                "import {{Shared as Peer}} from './file{next}.axiom'\nmodule Shared {{\n{fields}}}\n{references}"
            ));
            targets.insert(
                model.uri.clone(),
                format!("file:///workspace/file{next}.axiom"),
            );
            sources.push(model);

            // The same legacy declaration paths occur in two separate groups.
            // Unlike .axiom files, peers in each group share their namespace.
            let group = i % 2;
            let module = i / 2;
            let next_module = (module + 1) % (FILES_PER_KIND / 2);
            let references = (0..FIELDS)
                .map(|f| format!("uses Legacy{next_module}.field{f}\n"))
                .collect::<String>();
            let uri = format!("file:///legacy{group}/file{module}.pseudo");
            targets.insert(
                uri.clone(),
                format!("file:///legacy{group}/file{next_module}.pseudo"),
            );
            sources.push(Source {
                uri,
                group: Some(format!("legacy{group}")),
                text: format!("module Legacy{module} {{\n{fields}}}\n{references}"),
            });
        }
        let analysis = analyze(sources);
        assert_eq!(analysis.documents.len(), 500);
        assert!(analysis.findings.values().all(Vec::is_empty));
        // Each snapshot keeps one model slot and one bucket per distinct path.
        assert_eq!(analysis.models.len(), 500);
        assert_eq!(analysis.files.len(), 500 * (FIELDS + 1));
        assert_eq!(analysis.legacy.len(), FILES_PER_KIND * (FIELDS + 1));
        assert_eq!(analysis.declaration_groups().len(), 500 * (FIELDS + 1));
        let mut resolved = 0;
        for model in &analysis.documents {
            assert_eq!(model.references.len(), FIELDS);
            for reference in &model.references {
                let definitions = analysis.resolve(reference);
                assert_eq!(definitions.len(), 1);
                assert_eq!(definitions[0].uri, targets[&model.source.uri]);
                assert_eq!(definitions[0].name, reference.path[1]);
                resolved += 1;
            }
            let mut missing = model.references[0].clone();
            missing.path.push("Absent".into());
            assert!(analysis.resolve(&missing).is_empty());
            let candidates =
                analysis.candidates(&model.references[0], &model.references[0].path[..1]);
            assert_eq!(candidates.len(), FIELDS);
            assert!(candidates
                .iter()
                .all(|c| c.definitions.len() == 1
                    && c.definitions[0].uri == targets[&model.source.uri]));
        }
        assert_eq!(resolved, 6000);
    }
    #[test]
    fn escaped_surrogates_are_checked_as_utf16_string_scalars() {
        let a = analyze(vec![source(
            "app.axiom",
            r#"x: Number = "\ud800"
y: Text = "\udfff"
z: {"\ud800"} = "\ud801"
pair: {"😀"} = "\ud83d\ude00"
same: {"\ud800"} = "\uD800"
"#,
        )]);
        let fs = &a.findings["file:///workspace/app.axiom"];
        assert_eq!(fs.len(), 2);
        assert!(fs.iter().all(|f| f.code == "invalid-value"));
        assert_eq!(
            canonical_json_string(r#""\ud800\n\ud83d\ude00\udfff""#),
            Some("\"\\ud800\\n😀\\udfff\"".into())
        );
        assert!(canonical_json_string(r#""\ud800\q""#).is_none());
    }
    #[test]
    fn imported_domains_and_file_isolation() {
        let a=analyze(vec![source("types.axiom","State = {ready, closed}\n"),source("app.axiom","import {State as Status} from './types.axiom'\nstate: Status = ready\ncount: Natural = -1\n"),source("other.axiom","State = {unrelated}\n")]);
        let findings = &a.findings["file:///workspace/app.axiom"];
        assert_eq!(findings.len(), 1);
        assert_eq!(findings[0].code, "invalid-value");
        let d = &a.documents[1].declarations[0];
        assert_eq!(
            a.finite_values(d.annotation.as_ref().unwrap(), d),
            Some(vec!["ready".into(), "closed".into()])
        );
    }
    #[test]
    fn a_folder_goes_on_with_the_instance_of_its_name() {
        let codes = |a: &Analysis, name: &str| -> Vec<String> {
            let mut codes: Vec<String> = a.findings[&format!("file:///workspace/{name}")]
                .iter()
                .map(|f| f.code.clone())
                .collect();
            codes.sort();
            codes
        };
        let types = source(
            "types.axiom",
            "Site\nMachine\nHost\nCluster {\n    server: Host\n}\n",
        );
        let home = source(
            "infra/lab.axiom",
            "import {Site, Machine} from '../types.axiom'\nSite lab {\n    Machine tv\n}\n",
        );
        let pc = source(
            "infra/lab/pc.axiom",
            "import {Machine} from '../../types.axiom'\nMachine pc\n",
        );
        let host = source(
            "infra/lab/pc/node-a.axiom",
            "import {Host} from '../../../types.axiom'\nHost node_a\n",
        );
        let cluster = source(
            "cluster.axiom",
            "import {Cluster} from './types.axiom'\nimport {infra} from './infra.axiom'\nimport {lab} from './infra/lab.axiom'\nCluster a {\n    server = infra.lab.pc.node_a\n}\nCluster b {\n    server = lab.pc.node_a\n}\nCluster c {\n    server = lab.pc\n}\nCluster d {\n    server = lab.tv.node_a\n}\n",
        );
        let zone = source(
            "infra.axiom",
            "import {Site} from './types.axiom'\nSite infra\n",
        );
        let a = analyze(vec![
            types.clone(),
            zone.clone(),
            home.clone(),
            pc.clone(),
            host.clone(),
            cluster.clone(),
        ]);
        // Three levels up, through `infra/` and `infra/lab/`, and from a
        // file that imports only the middle one. A path that leaves the
        // folder (`tv` is in lab.axiom, node_a is not inside it) stays open.
        assert_eq!(
            codes(&a, "cluster.axiom"),
            ["invalid-value", "missing-reference"]
        );
        // A folder without a file of its name, or whose file does not declare
        // that name, is only a folder.
        let other = analyze(vec![
            types.clone(),
            source(
                "infra.axiom",
                "import {Site} from './types.axiom'\nSite elsewhere\n",
            ),
            home.clone(),
            pc.clone(),
            host.clone(),
            cluster.clone(),
        ]);
        assert_eq!(
            codes(&other, "cluster.axiom"),
            [
                "invalid-value",
                "missing-import-name",
                "missing-reference",
                "missing-reference"
            ]
        );
        // The same name given inside the instance and by a file of its folder
        // is one name declared twice, reported once at each place.
        let twice = analyze(vec![
            types,
            zone,
            source(
                "infra/lab.axiom",
                "import {Site, Machine} from '../types.axiom'\nSite lab {\n    Machine pc\n}\n",
            ),
            pc,
            host,
            cluster,
        ]);
        assert_eq!(
            codes(&twice, "infra/lab/pc.axiom"),
            ["ambiguous-definition"]
        );
        assert_eq!(codes(&twice, "infra/lab.axiom"), ["ambiguous-definition"]);
    }
    #[test]
    fn a_set_says_what_its_instances_stand_in() {
        let codes = |a: &Analysis, name: &str| -> Vec<String> {
            let mut codes: Vec<String> = a.findings[&format!("file:///workspace/{name}")]
                .iter()
                .map(|f| f.code.clone())
                .collect();
            codes.sort();
            codes
        };
        let types = source(
            "types.axiom",
            "Zone\nSite {\n    in Zone\n}\nMachine {\n    in Site, Zone\n}\nHost {\n    in Machine\n}\nCluster {\n    in Host\n}\n",
        );
        let a = analyze(vec![
            types.clone(),
            source(
                "inline.axiom",
                "import {Zone, Site, Machine, Host, Cluster} from './types.axiom'\nZone other {\n    Site shop {\n        Machine till {\n            Host os_till {\n                Cluster k3s\n            }\n        }\n        Host stray\n    }\n    Machine loose\n}\n",
            ),
            source(
                "infra.axiom",
                "import {Zone} from './types.axiom'\nZone infra\n",
            ),
            source(
                "infra/lab/pc/node-a.axiom",
                "import {Host, Cluster} from '../../../types.axiom'\nHost node_a2 {\n    Cluster k3s\n}\n",
            ),
            source(
                "infra/lab/pc.axiom",
                "import {Machine} from '../../types.axiom'\nMachine pc\n",
            ),
            source(
                "infra/lab.axiom",
                "import {Site} from '../types.axiom'\nSite lab\n",
            ),
            source("infra/lab/oops.axiom", "import {Cluster} from '../../types.axiom'\nCluster oops\n"),
            source("lone.axiom", "import {Host} from './types.axiom'\nHost lone\n"),
        ]);
        assert_eq!(codes(&a, "types.axiom"), Vec::<String>::new());
        // A Host in a Site is wrong; a Machine straight in the Zone is fine.
        assert_eq!(
            codes(&a, "inline.axiom"),
            ["invalid-nesting"],
            "{:?}",
            a.findings["file:///workspace/inline.axiom"]
        );
        assert_eq!(codes(&a, "infra.axiom"), Vec::<String>::new());
        assert_eq!(codes(&a, "infra/lab.axiom"), Vec::<String>::new());
        let stray = &a.findings["file:///workspace/inline.axiom"][0];
        assert_eq!(
            stray.message,
            "A Host stands in Machine; stray stands in a Site."
        );
        // Through the folders: node_a2 stands in pc, a Machine; oops stands
        // in lab, a Site, and a Cluster stands in a Host.
        assert_eq!(codes(&a, "infra/lab/pc/node-a.axiom"), Vec::<String>::new());
        assert_eq!(codes(&a, "infra/lab/oops.axiom"), ["invalid-nesting"]);
        // At the top of a file no folder continues: nothing can be said.
        assert_eq!(codes(&a, "lone.axiom"), ["open-nesting"]);
        let rules = a.stands_in();
        assert_eq!(rules.len(), 4);
        let machine = rules.iter().find(|(s, ..)| s.name == "Machine").unwrap();
        assert_eq!(
            machine
                .1
                .iter()
                .map(|s| s.name.as_str())
                .collect::<Vec<_>>(),
            ["Site", "Zone"]
        );
        assert!(machine.2);
        // A name after `in` that is not found leaves the set unchecked.
        let open = analyze(vec![source(
            "t.axiom",
            "Host {\n    in Machine\n}\nHost h\n",
        )]);
        assert_eq!(codes(&open, "t.axiom"), ["missing-reference"]);
    }
    #[test]
    fn legacy_namespace_conflict_and_exact_numbers() {
        let a = analyze(vec![
            source("one.pseudo", "count = 1e3\nzero = -0\n"),
            source("two.pseudo", "count = 1000.0\nzero = 0\n"),
            source("three.axiom", "x: {1e3} = 1000.0\ny: Integer = 1e-1\n"),
        ]);
        assert!(a
            .findings
            .values()
            .flatten()
            .all(|f| f.code != "conflicting-value"));
        assert_eq!(
            a.findings["file:///workspace/three.axiom"]
                .iter()
                .filter(|f| f.severity == "error")
                .count(),
            1
        );
    }
    #[test]
    fn draft_imports_and_opaque_document() {
        let a=analyze(vec![source("types.axiom","@draft\nany future ((( syntax"),source("readme.mdx","<Thing execute={danger()} />"),source("app.axiom","import {State} from './types.axiom'\nimport Guide from './readme.mdx'\nstate: State = pending\ndoc Guide\n")]);
        let codes = a.findings["file:///workspace/app.axiom"]
            .iter()
            .map(|f| f.code.as_str())
            .collect::<Vec<_>>();
        assert_eq!(
            codes,
            vec![
                "unvalidated-import",
                "unvalidated-reference",
                "unvalidated-value"
            ]
        );
    }
    const NUMBERS: &str = "Even = Natural by 2\nOdd = 1.. by 2\nWidth = 10..120 by 2\nShare = 0..1\nDepth = Natural & 5..50\nPick = {10, 14, 18, 21} & Even\nAngle = -180..180 by 0.5\nNotZero = Integer \\ {0}\nEdge = Width \\ {12}\nThird = Natural by 3\nSixth = Even & Third\nOff = Even & Odd\n";
    #[test]
    fn a_range_and_a_step_are_sets_of_numbers() {
        let wrong = |value: &str| {
            findings(&format!("{NUMBERS}x: {value}\n"))
                .iter()
                .any(|(code, _)| code == "invalid-value")
        };
        for inside in [
            "Even = 4",
            "Even = 0",
            "Odd = 7",
            "Width = 80",
            "Width = 10",
            "Width = 120",
            "Share = 0.25",
            "Share = 1",
            "Depth = 5",
            "Pick = 14",
            "Angle = -90.5",
            "NotZero = -3",
            "Edge = 14",
            "Sixth = 12",
            "0..100 by 5 = 35",
            "..0 = -7",
            "Number by 0.25 = 1.75",
            "-5..5 = -5",
        ] {
            assert!(!wrong(inside), "{inside}");
        }
        for outside in [
            "Even = 5",
            "Even = -2",
            "Even = 2.5",
            "Odd = 8",
            "Width = 81",
            "Width = 122",
            "Width = 8",
            "Share = 1.5",
            "Depth = 4.5",
            "Depth = 51",
            "Pick = 21",
            "Angle = 0.25",
            "NotZero = 0",
            "Edge = 12",
            "Sixth = 4",
            "Off = 3",
            "Natural by 3 = 7",
            "Even = \"4\"",
        ] {
            assert!(wrong(outside), "{outside}");
        }
        // All of it is decided: the strict check has nothing left to report.
        let left = findings(&format!("{NUMBERS}x: Width = 80\ny: Natural by 3 = 9\n"));
        assert!(left.is_empty(), "{left:?}");
        // The step is no name, a range that ends before it starts is no set,
        // and a number is exact: a tenth three times is three tenths.
        assert!(!wrong("9..1 = 5"));
        assert!(!wrong("0..1 by 0.1 = 0.3"));
        assert!(wrong("0..1 by 0.1 = 0.35"));
    }
    #[test]
    fn a_set_of_numbers_says_what_a_control_needs() {
        let a = analyze(vec![source(
            "app.axiom",
            &format!("{NUMBERS}a: Width = 80\nb: Even = 4\nc: Depth = 5\nd: Share = 0.5\ne: Edge = 14\nf: Sixth = 6\ng: Off = 2\nh: Pick = 14\ni: Number = 1\nj: Integer = 1\nk: Text = \"x\"\n"),
        )]);
        let bounds = |name: &str| {
            let d = a.documents[0]
                .declarations
                .iter()
                .find(|d| d.name == name)
                .unwrap();
            a.bounds(d.annotation.as_ref().unwrap(), d)
        };
        let said = |low: Option<f64>, high: Option<f64>, step: Option<f64>, from: f64, gaps| {
            Some(Bounds {
                low,
                high,
                step,
                from,
                gaps,
            })
        };
        assert_eq!(
            bounds("a"),
            said(Some(10.0), Some(120.0), Some(2.0), 10.0, false)
        );
        assert_eq!(bounds("b"), said(Some(0.0), None, Some(2.0), 0.0, false));
        assert_eq!(
            bounds("c"),
            said(Some(5.0), Some(50.0), Some(1.0), 0.0, false)
        );
        assert_eq!(bounds("d"), said(Some(0.0), Some(1.0), None, 0.0, false));
        // Something was taken away: the bounds hold, the grid has gaps.
        assert_eq!(
            bounds("e"),
            said(Some(10.0), Some(120.0), Some(2.0), 10.0, true)
        );
        // Every second and every third from zero: every sixth.
        assert_eq!(bounds("f"), said(Some(0.0), None, Some(6.0), 0.0, false));
        assert_eq!(bounds("g"), said(Some(1.0), None, None, 0.0, true));
        // A list is offered as a list, a text is no number.
        assert_eq!(bounds("h"), None);
        assert_eq!(bounds("i"), said(None, None, None, 0.0, false));
        assert_eq!(bounds("j"), said(None, None, Some(1.0), 0.0, false));
        assert_eq!(bounds("k"), None);
    }
    #[test]
    fn finite_precedence_alias_cycles_and_scalar_strings() {
        let a=analyze(vec![source("app.axiom","A = {1, 2, 3}\nB = A \\ {2} ∪ {4}\nx: B = 2\nLoop = Loop\ny: Loop = 4\ns: {'hello'} = \"hello\"\n")]);
        assert_eq!(
            a.findings["file:///workspace/app.axiom"]
                .iter()
                .filter(|f| f.severity == "error")
                .count(),
            1
        );
        let d = &a.documents[0].declarations[2];
        assert_eq!(
            a.finite_values(d.annotation.as_ref().unwrap(), d),
            Some(vec!["1".into(), "3".into(), "4".into()])
        );
    }
    #[test]
    fn mixed_finite_filters_preserve_order_and_pending_predicates() {
        let members = |expr: &str| {
            let code = format!(
                "Open\nA = {{true, \"true\", red, 0.5, -2, false, null, 1, 1.0}}\nv: {expr}\n"
            );
            let a = analyze(vec![source("app.ax", &code)]);
            let d = a.documents[0]
                .declarations
                .iter()
                .find(|d| d.name == "v")
                .unwrap();
            a.finite_values(d.annotation.as_ref().unwrap(), d)
        };
        for (expr, want) in [
            ("Integer & A", vec!["-2", "1.0"]),
            ("A & Natural", vec!["1.0"]),
            ("A & Number", vec!["0.5", "-2", "1.0"]),
            ("A & Bool", vec!["true", "false"]),
            ("A & -2..1 by 1.5", vec!["-2", "1.0"]),
            (
                "A \\ Bool",
                vec!["\"true\"", "red", "0.5", "-2", "null", "1.0"],
            ),
            (
                "A \\ Number",
                vec!["true", "\"true\"", "red", "false", "null"],
            ),
            ("(A & Bool) | (A & Natural)", vec!["true", "false", "1.0"]),
            ("({red, blue} \\ {red}) | {red, blue}", vec!["blue", "red"]),
            ("(A & Natural) | {true, 1}", vec!["1", "true"]),
            ("{} & Open", vec![]),
        ] {
            assert_eq!(members(expr).unwrap(), want, "{expr}");
        }
        for expr in [
            "A & Open",
            "A \\ Open",
            "Integer \\ A",
            "Bool by 2",
            "Bool * 0",
        ] {
            assert!(members(expr).is_none(), "{expr}");
        }
    }
    #[test]
    fn namespace_candidates_and_local_shadowing() {
        let a = analyze(vec![
            source("types.axiom", "namespace N {\n State = {ready}\n}\n"),
            source(
                "app.axiom",
                "import * as Types from './types.axiom'\nx: Types.N.State = ready\n",
            ),
        ]);
        assert!(a.findings.values().flatten().next().is_none());
        let r = &a.documents[1].references[0];
        let c = a.candidates(r, &["Types".into(), "N".into()]);
        assert_eq!(c.len(), 1);
        assert_eq!(c[0].name, "State");
    }
    #[test]
    #[cfg(not(target_arch = "wasm32"))]
    fn native_private_use_string_values_remain_distinct_from_surrogates() {
        let text = "x: {\"\\udb80\\udc00\"} = \"\u{f0000}\"\ny: {\"\\ud800\"} = \"\u{f0000}\"";
        let a = analyze(vec![source("app.axiom", text)]);
        assert_eq!(
            a.findings
                .values()
                .flatten()
                .filter(|f| f.code == "invalid-value")
                .count(),
            1
        );
    }
}
