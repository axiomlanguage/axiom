//! The host resolves references and lends the planner seven words per
//! declaration. The Axiom traversal computes components, facts and order.
use super::model::*;
use crate::dependency_plan::{
    dependency_facts, next_union_exit, plan_aliases, plan_dependencies, plan_unions, Open, Storage,
};
use std::cell::Cell;

struct Vertex {
    edges: Vec<usize>,
    slots: [Cell<i64>; 7],
}

struct Graph(Vec<Vertex>);
struct Effects;
impl Storage for Effects {}

impl Open for Graph {
    fn graph_count<E: Storage>(&self, _: i64, _: &mut E) -> i64 {
        self.0.len() as i64
    }

    fn graph_get<E: Storage>(&self, v: i64, field: i64, _: &mut E) -> i64 {
        self.0[v as usize].slots[field as usize].get()
    }

    fn graph_put<E: Storage>(&self, v: i64, field: i64, value: i64, _: &mut E) -> i64 {
        self.0[v as usize].slots[field as usize].set(value);
        0
    }

    fn graph_next<E: Storage>(&self, v: i64, offset: i64, _: &mut E) -> i64 {
        self.0[v as usize]
            .edges
            .get(offset as usize)
            .map_or(-1, |&id| id as i64)
    }
}

fn graph(rows: impl Iterator<Item = (Vec<usize>, i64)>) -> Graph {
    Graph(
        rows.map(|(edges, seed)| {
            let v = Vertex {
                edges,
                slots: Default::default(),
            };
            v.slots[6].set(seed);
            v
        })
        .collect(),
    )
}

fn plan(rows: impl Iterator<Item = (Vec<usize>, i64)>) -> Vec<Vertex> {
    let graph = graph(rows);
    assert!(
        plan_dependencies(0, &mut Effects, &graph),
        "invalid model reference"
    );
    graph.0
}

/// Only finished models have an index. The original edges remain
/// available for spelling and layout, with no mutable access after sealing.
pub(super) struct ResolvedModel {
    model: Model,
    terminals: Vec<TypeId>,
}

impl std::ops::Deref for ResolvedModel {
    type Target = Model;
    fn deref(&self) -> &Model {
        &self.model
    }
}

impl ResolvedModel {
    pub fn terminal(&self, ty: &TypeRef) -> TypeRef {
        let TypeRef::Named(id) = *ty else {
            return ty.clone();
        };
        let root = self.terminals[id];
        match &self.types[root].shape {
            Shape::Alias(value) => value.clone(),
            _ => TypeRef::Named(root),
        }
    }
}

pub(super) fn resolve(mut model: Model) -> (ResolvedModel, Vec<TypeId>) {
    let aliases = graph(model.types.iter().map(|def| {
        let mut edges = vec![];
        if let Shape::Alias(ty) = &def.shape {
            targets(ty, true, &mut edges);
        }
        let direct = match def.shape {
            Shape::Alias(TypeRef::Named(id)) => id as i64 + 1,
            _ => 0,
        };
        (edges, direct)
    }));
    let count =
        usize::try_from(plan_aliases(0, &mut Effects, &aliases)).expect("invalid alias graph");
    let mut cuts = Vec::with_capacity(count);
    for row in &aliases.0[..count] {
        let id = row.slots[2].get() as usize;
        model.types[id].shape = Shape::Open;
        cuts.push(id);
    }
    let terminals = aliases
        .0
        .iter()
        .map(|v| v.slots[4].get() as usize)
        .collect();
    drop(aliases);
    model.runs_each = call_requirements(&mut model.functions);
    (ResolvedModel { model, terminals }, cuts)
}

/// Propagate both requirements over the same function graph.
fn call_requirements(functions: &mut [Function]) -> Vec<bool> {
    let vertices = plan(functions.iter().map(|f| match &f.body {
        None => (vec![], dependency_facts(true, false)),
        Some(body) => {
            let (calls, parallel) = body.references(None);
            (calls, dependency_facts(false, parallel))
        }
    }));
    functions
        .iter_mut()
        .zip(vertices)
        .map(|(f, v)| {
            let bits = v.slots[6].get();
            f.needs_open = f.body.is_some() && bits & 1 != 0;
            bits & 2 != 0
        })
        .collect()
}

/// Direct containment crosses tuple boundaries. Lists and grids are
/// indirect, but C++ still orders a container after its element types.
fn targets(ty: &TypeRef, containers: bool, out: &mut Vec<TypeId>) {
    ty.scan(containers, &mut |event| {
        if let TypeEvent::Reference(id) = event {
            out.push(id);
        }
        false
    });
}

fn types(model: &Model, order: Option<&Layout>) -> Vec<Vertex> {
    plan(model.types.iter().enumerate().map(|(owner, def)| {
        let mut edges = vec![];
        def.shape.any_type(&mut |ty, field| {
            if !field || !order.is_some_and(|layout| layout.boxed(owner, ty)) {
                targets(ty, order.is_some(), &mut edges);
            }
            false
        });
        (edges, 0)
    }))
}

pub(super) struct Layout<'a> {
    model: &'a Model,
    groups: Vec<usize>,
}

impl<'a> Layout<'a> {
    pub fn new(model: &'a Model) -> Self {
        let groups = types(model, None)
            .iter()
            .map(|v| v.slots[1].get() as usize)
            .collect();
        Self { model, groups }
    }

    // owner -> child is already an edge. A return path exists exactly
    // when the two vertices belong to the same component.
    pub fn boxed(&self, owner: TypeId, ty: &TypeRef) -> bool {
        ty.scan(false, &mut |event| {
            matches!(event, TypeEvent::Reference(id) if self.groups[id] == self.groups[owner])
        })
    }

    pub fn indirect(&self, owner: TypeId, index: usize) -> bool {
        match &self.model.types[owner].shape {
            Shape::Record(fields) => self.boxed(owner, &fields[index].ty),
            Shape::Union(variants) => {
                matches!(&variants[index], Variant::Type(ty) if self.boxed(owner,ty))
            }
            _ => false,
        }
    }

    pub fn order(&self) -> Vec<TypeId> {
        types(self.model, Some(self))
            .iter()
            .map(|v| v.slots[5].get() as usize)
            .collect()
    }
}

#[derive(PartialEq, Eq, Hash)]
pub(super) enum Alternative {
    Member(String),
    Payload(TypeRef),
}

impl Alternative {
    pub fn resolved(model: &Model, option: &Variant) -> Self {
        match option {
            Variant::Member(m) => Self::Member(m.key.clone()),
            Variant::Type(t) => Self::Payload(model.settled(t)),
        }
    }
}

/// The index owns its keys so lowering a case body may extend the model.
pub(super) fn alternatives(
    model: &Model,
    options: &[Variant],
    consume: bool,
) -> impl FnMut(Alternative) -> i64 {
    use crate::dependency_plan::{index_alternative, select_alternative};
    let mut slots = std::collections::HashMap::with_capacity(options.len());
    for (i, option) in options.iter().enumerate() {
        let slot = slots
            .entry(Alternative::resolved(model, option))
            .or_default();
        *slot = index_alternative(*slot, i as i64);
    }
    move |key| {
        let Some(slot) = slots.get_mut(&key) else {
            return -1;
        };
        let selection = select_alternative(*slot, consume);
        *slot = selection.next;
        selection.ordinal
    }
}

fn union_id(model: &Model, resolved: TypeRef) -> Option<TypeId> {
    let TypeRef::Named(id) = resolved else {
        return None;
    };
    matches!(model.types[id].shape, Shape::Union(_)).then_some(id)
}

/// Each edge has exactly the ordinal of its source variant. The last
/// vertex stands for every alternative other than a direct union.
pub(super) struct Unions<'a> {
    model: &'a Model,
    graph: Graph,
}

impl<'a> Unions<'a> {
    pub fn new(model: &'a ResolvedModel) -> Self {
        let sink = model.types.len();
        let rows = model.types.iter().map(|def| {
            let edges = match &def.shape {
                Shape::Union(items) => items
                    .iter()
                    .map(|v| match v {
                        Variant::Type(TypeRef::Named(id)) => {
                            let root = model.terminals[*id];
                            union_id(model, TypeRef::Named(root)).unwrap_or(sink)
                        }
                        _ => sink,
                    })
                    .collect(),
                _ => vec![],
            };
            (edges, 0)
        });
        let graph = graph(rows.chain([(vec![], 0)]));
        assert!(plan_unions(0, &mut Effects, &graph));
        Self { model, graph }
    }

    pub fn root(&self, id: TypeId) -> TypeId {
        self.graph.0[id].slots[1].get() as usize
    }

    pub fn exits(&self, root: TypeId) -> impl Iterator<Item = &'a Variant> + '_ {
        std::iter::from_fn(move || {
            let owner =
                usize::try_from(next_union_exit(root as i64, &mut Effects, &self.graph)).ok()?;
            let Shape::Union(items) = &self.model.types[owner].shape else {
                unreachable!()
            };
            Some(&items[self.graph.0[root].slots[2].get() as usize - 1])
        })
    }
}

/// A literal sees only reachable unions. Borrow their declared edges and
/// allocate scratch words on first write, even in a large unrelated model.
struct Literal<'a> {
    model: &'a Model,
    key: &'a str,
    leaf: &'a dyn Fn(&TypeRef) -> Option<Value>,
    slots: std::cell::RefCell<std::collections::HashMap<(i64, i64), i64>>,
}

impl Literal<'_> {
    fn options(&self, v: i64) -> &[Variant] {
        let Shape::Union(options) = &self.model.types[v as usize].shape else {
            unreachable!()
        };
        options
    }
}

impl Open for Literal<'_> {
    fn graph_count<E: Storage>(&self, _: i64, _: &mut E) -> i64 {
        self.model.types.len() as i64
    }

    fn graph_get<E: Storage>(&self, v: i64, field: i64, _: &mut E) -> i64 {
        if field == 6 {
            return self
                .options(v)
                .iter()
                .position(|o| matches!(o, Variant::Member(m) if m.key == self.key))
                .map_or(0, |i| i as i64 + 1);
        }
        self.slots.borrow().get(&(v, field)).copied().unwrap_or(0)
    }

    fn graph_put<E: Storage>(&self, v: i64, field: i64, value: i64, _: &mut E) -> i64 {
        self.slots.borrow_mut().insert((v, field), value);
        0
    }

    fn graph_next<E: Storage>(&self, v: i64, offset: i64, _: &mut E) -> i64 {
        match self.options(v).get(offset as usize) {
            None => -1,
            Some(Variant::Member(_)) => -3,
            Some(Variant::Type(t)) => match union_id(self.model, self.model.settled(t)) {
                Some(id) => id as i64,
                _ if (self.leaf)(t).is_some() => -2,
                _ => -3,
            },
        }
    }
}

pub(super) fn union_literal(
    model: &Model,
    root: TypeId,
    key: &str,
    limit: usize,
    leaf: impl Fn(&TypeRef) -> Option<Value>,
) -> Option<Value> {
    let graph = Literal {
        model,
        key,
        leaf: &leaf,
        slots: Default::default(),
    };
    let depth =
        crate::dependency_plan::literal_path(root as i64, limit as i64, &mut Effects, &graph);
    let mut result = None;
    for level in (0..depth).rev() {
        let v = graph.graph_get(level, 0, &mut Effects);
        let index = graph.graph_get(level, 1, &mut Effects) as usize;
        if result.is_none() {
            if let Variant::Type(t) = graph.options(v).get(index)? {
                result = Some(leaf(t)?);
            }
        }
        result = Some(Value::Variant {
            ty: v as usize,
            index,
            inner: result.map(Box::new),
        });
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dependency_plan::{on_cycle, resolve_aliases};

    #[test]
    fn alias_cuts_agree_with_sequential_walks() {
        // Every partial function on five names, including tails into cycles.
        for mut code in 0..6_usize.pow(5) {
            let mut table = [0; 5];
            for target in &mut table {
                *target = code % 6;
                code /= 6;
            }
            let aliases = graph(table.iter().map(|&t| (vec![], t as i64)));
            assert!(resolve_aliases(0, &mut Effects, &aliases));
            for (i, v) in aliases.0.iter().enumerate() {
                let mut at = i + 1;
                for _ in 0..=table.len() {
                    if at == 0 {
                        break;
                    }
                    at = table[at - 1];
                }
                assert_eq!(
                    v.slots[3].get(),
                    if at == 0 { 1 } else { 2 },
                    "{table:?} row {i}"
                );
                if at != 0 {
                    table[i] = 0;
                }
            }
        }
        for t in [-1, 2] {
            let bad = graph(std::iter::once((vec![], t)));
            assert!(!resolve_aliases(0, &mut Effects, &bad));
        }
    }

    #[test]
    fn every_three_vertex_graph_agrees_with_transitive_closure() {
        for mask in 0..512 {
            let edge = |i: usize, j: usize| mask & (1 << (3 * i + j)) != 0;
            let seeds = [1, 0, 2];
            let result = plan((0..3).map(|i| ((0..3).filter(|&j| edge(i, j)).collect(), seeds[i])));
            let mut paths = [[false; 3]; 3];
            for (i, row) in paths.iter_mut().enumerate() {
                for (j, reached) in row.iter_mut().enumerate() {
                    *reached = i == j || edge(i, j);
                }
            }
            for k in 0..3 {
                for i in 0..3 {
                    for j in 0..3 {
                        paths[i][j] |= paths[i][k] && paths[k][j];
                    }
                }
            }
            let mut order = result.iter().map(|v| v.slots[5].get()).collect::<Vec<_>>();
            order.sort();
            assert_eq!(order, [0, 1, 2]);
            for i in 0..3 {
                let mut bits = 0;
                for j in 0..3 {
                    if paths[i][j] {
                        bits |= seeds[j];
                    }
                    assert_eq!(
                        result[i].slots[1].get() == result[j].slots[1].get(),
                        paths[i][j] && paths[j][i],
                        "graph {mask}, pair {i}, {j}"
                    );
                }
                assert_eq!(result[i].slots[6].get(), bits, "graph {mask}, vertex {i}");
            }
            // Missing edges become literal exits. Each option keeps its
            // original ordinal, even when several lead to the same sink.
            let rows = (0..3).map(|i| {
                let options = (0..3).map(|j| if edge(i, j) { j } else { 3 }).collect();
                (options, 0)
            });
            let unions = graph(rows.chain([(vec![], 0)]));
            assert!(plan_unions(0, &mut Effects, &unions));
            for root in 0..3 {
                let same = |i: usize| paths[root][i] && paths[i][root];
                let representative = unions.0[root].slots[1].get() as usize;
                assert!(same(representative));
                if root == representative {
                    for owner in (0..3).filter(|&v| same(v)) {
                        for option in (0..3).filter(|&v| !edge(owner, v) || !same(v)) {
                            assert_eq!(
                                next_union_exit(root as i64, &mut Effects, &unions),
                                owner as i64
                            );
                            assert_eq!(unions.0[root].slots[2].get(), option as i64 + 1);
                        }
                    }
                }
                assert_eq!(next_union_exit(root as i64, &mut Effects, &unions), -1);
            }
            let graph = Graph(result);
            for (i, _) in graph.0.iter().enumerate() {
                assert_eq!(
                    on_cycle(i as i64, &mut Effects, &graph),
                    (0..3).any(|j| edge(i, j) && paths[j][i]),
                    "graph {mask}, vertex {i}"
                );
            }
        }
    }

    #[test]
    fn literal_paths_do_not_publish_partial_values() {
        use crate::dependency_plan::literal_path;
        for n in [1, 64, 65, 50_000] {
            let chain = graph((0..n).map(|i| (vec![(i + 1) % n], i64::from(i + 1 == n))));
            let depth = literal_path(0, 64, &mut Effects, &chain);
            assert_eq!(depth, if n <= 64 { n as i64 } else { 0 });
        }
        let cycle = graph((0..50_000).map(|i| (vec![(i + 1) % 50_000], 0)));
        assert_eq!(literal_path(0, 64, &mut Effects, &cycle), 0);
        let invalid = graph(std::iter::once((vec![1], 0)));
        assert_eq!(literal_path(0, 64, &mut Effects, &invalid), 0);
    }

    #[test]
    fn deep_cycle_uses_explicit_stacks() {
        let n = 50_000;
        let result = plan((0..n).map(|i| (vec![(i + 1) % n], if i == n - 1 { 3 } else { 0 })));
        for (i, vertex) in result.iter().enumerate() {
            assert_eq!(vertex.slots[1].get(), 0);
            assert_eq!(vertex.slots[5].get(), (n - 1 - i) as i64);
            assert_eq!(vertex.slots[6].get(), 3);
        }
    }
}
