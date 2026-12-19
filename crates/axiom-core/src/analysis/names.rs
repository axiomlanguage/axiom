//! Snapshot adapter for compiler/resolution.ax. Paths use one-based
//! component positions and lexical depths. The imported target belongs to
//! one query. Only the final key returned by Axiom selects definitions.
use super::{canonical_uri_key, is_file_scoped, Analysis};
use crate::{
    model::{Declaration, DocumentModel, ImportBinding, Reference},
    resolution::{self, NameKind, NameLink, NameResult, Storage, Terminal},
};
use std::cell::Cell;

struct Index<'a> {
    analysis: &'a Analysis,
    model: &'a DocumentModel,
    scope: &'a [String],
    path: &'a [String],
    file: bool,
    owner: String,
    linked: Cell<Option<(&'a DocumentModel, &'a ImportBinding)>>,
}

struct Read;
impl Terminal for Read {}
impl Storage for Read {}

// A distinct key above every lexical depth identifies the imported
// root. A named import substitutes its original name at position one.
// A namespace starts at position two. Only Axiom chooses that start.
impl Index<'_> {
    fn root(&self) -> i64 {
        self.scope.len() as i64 + 2
    }

    fn key(&self, scope: i64, at: i64) -> Option<(String, Vec<String>)> {
        let path = self.path.get(..usize::try_from(at).ok()?)?;
        if scope == self.root() {
            let (target, binding) = self.linked.get()?;
            let names = binding
                .imported
                .iter()
                .chain(path.get(1..)?)
                .cloned()
                .collect();
            Some((canonical_uri_key(&target.source.uri), names))
        } else {
            let parent = self
                .scope
                .get(..usize::try_from(scope.checked_sub(1)?).ok()?)?;
            Some((
                self.owner.clone(),
                parent.iter().chain(path).cloned().collect(),
            ))
        }
    }

    fn bucket(&self, scope: i64, at: i64) -> &[Declaration] {
        let index = if self.file {
            &self.analysis.files
        } else {
            &self.analysis.legacy
        };
        self.key(scope, at)
            .and_then(|key| index.get(&key))
            .map(Vec::as_slice)
            .unwrap_or_default()
    }

    fn declarations(&self, result: NameResult) -> Vec<Declaration> {
        if result.hits <= 0 {
            return vec![];
        }
        let matches = self.bucket(result.owner, result.name);
        debug_assert_eq!(result.hits, matches.len() as i64);
        matches.to_vec()
    }

    fn synthetic(&self, kind: &str) -> Vec<Declaration> {
        let Some((target, binding)) = self.linked.get() else {
            return vec![];
        };
        vec![Declaration {
            name: binding.local.clone(),
            kind: kind.into(),
            path: vec![],
            scope: vec![],
            uri: target.source.uri.clone(),
            group: target.source.group.clone().unwrap_or_default(),
            start: 0,
            end: 0,
            annotation: None,
            value: None,
        }]
    }
}

impl resolution::Open for Index<'_> {
    fn lookup_rank<E: Terminal + Storage>(&self, scope: i64, _: &mut E) -> i64 {
        // The editor index already uses lexical depth.
        scope
    }

    fn lookup_parent<E: Terminal + Storage>(&self, scope: i64, _: &mut E) -> i64 {
        scope.saturating_sub(1)
    }

    fn lookup_next<E: Terminal + Storage>(&self, at: i64, _: i64, _: &mut E) -> i64 {
        at.saturating_add(1)
    }

    fn lookup_count<E: Terminal + Storage>(&self, scope: i64, at: i64, _: &mut E) -> i64 {
        self.bucket(scope, at).len() as i64
    }

    fn lookup_owner<E: Terminal + Storage>(&self, scope: i64, _: i64, _: &mut E) -> i64 {
        // The flat index stores the whole prefix. Advancing the component
        // position extends the key under the same lexical or imported root.
        scope
    }

    fn lookup_binding<E: Terminal + Storage>(&self, _: i64, _: i64, _: &mut E) -> NameLink {
        let mut info = NameLink {
            imports: 0,
            draft: false,
            whole: false,
            status: 0,
            target: 0,
            requested: 0,
        };
        for item in &self.model.imports {
            if !item.scope.is_empty() {
                continue;
            }
            for binding in item
                .bindings
                .iter()
                .filter(|b| self.path.first() == Some(&b.local))
            {
                info.imports += 1;
                let Some(target) = self.analysis.import_target_ref(self.model, item) else {
                    continue;
                };
                info.draft |= target.draft == Some(true);
                match binding.kind.as_str() {
                    "document" => info.whole = true,
                    "named" if binding.imported.is_some() => info.requested = 1,
                    "namespace" => (),
                    _ => continue,
                }
                info.status = if target.document.is_some() { 4 } else { 2 };
                info.target = self.root();
                self.linked.set(Some((target, binding)));
            }
        }
        info
    }
}

impl Analysis {
    fn name_index<'a>(
        &'a self,
        model: &'a DocumentModel,
        scope: &'a [String],
        path: &'a [String],
        group: Option<&str>,
    ) -> Index<'a> {
        Index {
            analysis: self,
            model,
            scope,
            path,
            file: group.is_none(),
            owner: group
                .map(str::to_owned)
                .unwrap_or_else(|| canonical_uri_key(&model.source.uri)),
            linked: Cell::new(None),
        }
    }

    pub(super) fn own(&self, model: &DocumentModel, path: &[String]) -> Vec<Declaration> {
        let index = self.name_index(model, &[], path, None);
        index.declarations(resolution::direct_names(
            1,
            1,
            path.len() as i64 + 1,
            &mut Read,
            &index,
        ))
    }

    pub(super) fn lookup(&self, r: &Reference) -> (Vec<Declaration>, bool) {
        let Some(model) = self.model(&r.uri) else {
            return (vec![], false);
        };
        let group = (!is_file_scoped(model)).then_some(r.group.as_str());
        let index = self.name_index(model, &r.scope, &r.path, group);
        let result = resolution::resolve_name(
            r.scope.len() as i64 + 1,
            1,
            r.path.len() as i64 + 1,
            r.role.as_deref() == Some("doc"),
            &mut Read,
            &index,
        );
        let defs = match result.kind {
            NameKind::DraftName => return (vec![], true),
            NameKind::DeclarationNames => index.declarations(result),
            NameKind::ModuleName => index.synthetic("module"),
            NameKind::DocumentName => index.synthetic("document"),
        };
        (defs, false)
    }

    pub fn resolve(&self, r: &Reference) -> Vec<Declaration> {
        self.lookup(r).0
    }

    pub fn unvalidated_reference(&self, r: &Reference) -> bool {
        self.lookup(r).1
    }
}
