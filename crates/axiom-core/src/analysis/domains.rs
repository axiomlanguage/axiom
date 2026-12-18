//! Snapshot and value storage for compiler/domain-reader.ax. One-based
//! handles belong to a single field. Only resolving a name enters another
//! field, with the same query budget and spelling table.
use super::{scalar, Analysis, Declaration, Domain, Exact, Numbers, Reference, Token};
use crate::domain_reader::{domain_read, Open, Storage, Terminal};
use std::borrow::Cow;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashSet};

struct Read;
impl Terminal for Read {}
impl Storage for Read {}

struct Query<'a> {
    analysis: &'a Analysis,
    display: RefCell<&'a mut BTreeMap<String, String>>,
    active: RefCell<HashSet<(String, Vec<String>)>>,
    remaining: Cell<usize>,
}

#[derive(Default)]
struct Arena {
    frames: Vec<[i64; 3]>,
    values: Vec<Option<Domain>>,
}

struct Input<'a, 'q> {
    query: &'a Query<'q>,
    owner: &'a Declaration,
    ts: Cow<'a, [Token]>,
    arena: RefCell<Arena>,
}

pub(super) fn read(
    analysis: &Analysis,
    tokens: &[Token],
    owner: &Declaration,
    display: &mut BTreeMap<String, String>,
) -> Option<Domain> {
    Query {
        analysis,
        display: RefCell::new(display),
        active: RefCell::default(),
        remaining: Cell::new(4096),
    }
    .field(tokens, owner, 0)
}

impl Query<'_> {
    fn field(&self, tokens: &[Token], owner: &Declaration, depth: i64) -> Option<Domain> {
        let ts = if tokens.iter().any(|t| t.kind == "newline") {
            Cow::Owned(
                tokens
                    .iter()
                    .filter(|t| t.kind != "newline")
                    .cloned()
                    .collect(),
            )
        } else {
            Cow::Borrowed(tokens)
        };
        let input = Input {
            query: self,
            owner,
            ts,
            arena: RefCell::default(),
        };
        input.take(domain_read(0, depth, 1, &mut Read, &input))
    }
}

impl Input<'_, '_> {
    fn save(&self, value: Option<Domain>) -> i64 {
        let Some(d) = value else { return 0 };
        let mut arena = self.arena.borrow_mut();
        arena.values.push(Some(d));
        arena.values.len() as i64
    }
    fn take(&self, id: i64) -> Option<Domain> {
        self.arena
            .borrow_mut()
            .values
            .get_mut((id - 1) as usize)?
            .take()
    }
    fn span(&self, first: i64, end: i64) -> &[Token] {
        self.ts
            .get((first - 1) as usize..(end - 1) as usize)
            .unwrap_or_default()
    }
    fn alias(&self, first: i64, end: i64, depth: i64) -> Option<Domain> {
        if let Some(rule) = crate::pattern::Pattern::text_set(self.span(first, end)) {
            return rule.ok().map(Domain::Shape);
        }
        if end > first + 1 && self.span(first, end).get(1)?.text == "(" {
            return None;
        }
        let path: Vec<_> = self
            .span(first, end)
            .iter()
            .step_by(2)
            .map(|t| t.text.clone())
            .collect();
        if let [name] = path.as_slice() {
            if let Some(family) = crate::parser::builtin_family(name) {
                return Some(Domain::Builtin(family));
            }
        }
        let defs = self.query.analysis.resolve(&Reference {
            path,
            scope: self.owner.scope.clone(),
            uri: self.owner.uri.clone(),
            group: self.owner.group.clone(),
            start: self.owner.start,
            end: self.owner.end,
            role: None,
        });
        let [d] = defs.as_slice() else { return None };
        let Some(tokens) = d.value.as_ref() else {
            return (d.kind == "set").then_some(Domain::Opaque);
        };
        let id = (d.uri.clone(), d.path.clone());
        if !self.query.active.borrow_mut().insert(id.clone()) {
            return None;
        }
        let result = self.query.field(tokens, d, depth + 1);
        self.query.active.borrow_mut().remove(&id);
        result
    }
    fn amount(&self, first: i64, end: i64) -> Option<Exact> {
        Exact::of(&scalar(self.span(first, end))?)
    }
    fn range(&self, first: i64, dots: i64, end: i64) -> Option<Domain> {
        let low = if first < dots {
            Some(self.amount(first, dots)?)
        } else {
            None
        };
        let high = if dots + 2 < end {
            Some(self.amount(dots + 2, end)?)
        } else {
            None
        };
        let numbers = Numbers {
            low,
            high,
            step: None,
        };
        if let Some(x) = low {
            if !numbers.holds(x)? {
                return None;
            }
        }
        Some(Domain::Numbers(numbers))
    }
}

impl Open for Input<'_, '_> {
    fn domain_kind<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        let Some(t) = self.ts.get((p - 1) as usize) else {
            return 0;
        };
        match t.kind.as_str() {
            "id" => 256,
            "number" => 259,
            "foreign" => 261,
            "string" => 257,
            _ => match t.text.as_str() {
                s if s.len() == 3 => match crate::parser::set_symbol(s) {
                    Some(8709) => 264,
                    Some(op) => op,
                    None => 262,
                },
                s if s.len() == 1 && s.as_bytes()[0] != 0 => i64::from(s.as_bytes()[0]),
                _ => 262,
            },
        }
    }
    fn domain_by<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> bool {
        self.ts
            .get((p - 1) as usize)
            .is_some_and(|t| t.text == "by")
    }
    fn domain_tight<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        i64::from(matches!(self.span(p-1,p+1),[a,b] if a.end==b.start))
    }
    fn domain_credit<E: Terminal + Storage>(&self, _: i64, _: &mut E) -> bool {
        let n = self.query.remaining.get();
        self.query.remaining.set(n.saturating_sub(1));
        n > 0
    }
    fn domain_save<E: Terminal + Storage>(
        &self,
        parent: i64,
        op: i64,
        left: i64,
        _: &mut E,
    ) -> i64 {
        let mut arena = self.arena.borrow_mut();
        arena.frames.push([parent, op, left]);
        arena.frames.len() as i64
    }
    fn domain_slot<E: Terminal + Storage>(&self, frame: i64, k: i64, _: &mut E) -> i64 {
        self.arena.borrow().frames[(frame - 1) as usize][k as usize]
    }
    fn domain_list<E: Terminal + Storage>(&self, _: i64, _: &mut E) -> i64 {
        self.save(Some(Domain::Finite(Default::default())))
    }
    fn domain_item<E: Terminal + Storage>(&self, id: i64, first: i64, end: i64, _: &mut E) -> i64 {
        let item = self.span(first, end);
        let Some(s) = scalar(item) else { return 0 };
        self.query.display.borrow_mut().insert(
            s.key.clone(),
            item.iter().map(|t| t.text.as_str()).collect(),
        );
        let mut arena = self.arena.borrow_mut();
        let Some(Domain::Finite(list)) = &mut arena.values[(id - 1) as usize] else {
            return 0;
        };
        list.insert(s.key);
        id
    }
    fn domain_alias<E: Terminal + Storage>(
        &self,
        _: i64,
        depth: i64,
        first: i64,
        end: i64,
        _: &mut E,
    ) -> i64 {
        self.save(self.alias(first, end, depth))
    }
    fn domain_foreign<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> i64 {
        let t = &self.ts[(p - 1) as usize];
        self.save(match crate::foreign::parts(t) {
            Some(("regex", body)) => super::inline_domain(body, false),
            Some(("language", body)) => {
                crate::foreign::language(body).map(|s| Domain::Language(s.into()))
            }
            _ => None,
        })
    }
    fn domain_range<E: Terminal + Storage>(
        &self,
        first: i64,
        dots: i64,
        end: i64,
        _: &mut E,
    ) -> i64 {
        self.save(self.range(first, dots, end))
    }
    fn domain_apply<E: Terminal + Storage>(
        &self,
        id: i64,
        op: i64,
        first: i64,
        end: i64,
        _: &mut E,
    ) -> i64 {
        let (Some(d), Some(n)) = (self.take(id), self.amount(first, end)) else {
            return 0;
        };
        if op == 256 {
            return self.save(d.stepped(n));
        }
        let Some(meaning) =
            crate::operators::operators().means("member", &self.ts[(first - 2) as usize].text)
        else {
            return 0;
        };
        self.save(d.each(meaning, n, &mut self.query.display.borrow_mut()))
    }
    fn domain_pair<E: Terminal + Storage>(&self, left: i64, right: i64, op: i64, _: &mut E) -> i64 {
        self.save(Domain::combine(self.take(left), self.take(right), op))
    }
}
