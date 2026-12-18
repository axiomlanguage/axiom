//! A target supplies allocated names, rendered values and the recursive layout.
//! Axiom plans and emits each complete declaration in source order.
use super::{
    dependencies::{Layout, Unions},
    model::*,
    names::{is_identifier, one_line},
};
use crate::name_policy::{
    self as policy,
    NameTarget::{self, *},
};

pub(super) struct Definition<'a> {
    pub target: NameTarget,
    pub id: TypeId,
    pub def: &'a TypeDef,
    pub name: String,
    pub fields: &'a [String],
    pub tags: &'a [String],
    pub layout: Option<&'a Layout<'a>>,
    pub companion: String,
    pub ty: &'a dyn Fn(&TypeRef) -> String,
    pub value: &'a dyn Fn(&Value) -> String,
}

impl Definition<'_> {
    pub fn render(self, unions: Option<&Unions>) -> Vec<String> {
        let target = self.target;
        let columns = match &self.def.shape {
            Shape::Members(items) => self.listed(items),
            Shape::Numbers(numbers) => {
                use crate::number_grid::GridDialect::*;
                let written = one_line(&self.def.written);
                let set = written.split_once(" = ").map_or(written.as_str(), |w| w.1);
                let (dialect, detail) = match target {
                    ScriptNames => (ScriptPredicate, self.companion),
                    RustNames => (RustPredicate, super::rust::part_of_format(set)),
                    CppNames => (
                        CppPredicate,
                        target.quoted(&format!(" is not in {}: {set}", self.name)),
                    ),
                };
                return crate::number_grid::grid_declaration(
                    dialect,
                    numbers.clone(),
                    self.name,
                    detail,
                );
            }
            Shape::Record(fields) => self.record(fields),
            Shape::Union(items) => match unions {
                None => self.union(items.iter()),
                Some(plan) => {
                    let root = plan.root(self.id);
                    if root != self.id {
                        return policy::alias_text(
                            target,
                            self.name,
                            (self.ty)(&TypeRef::Named(root)),
                        );
                    }
                    self.union(plan.exits(root))
                }
            },
            Shape::Alias(ty) => return policy::alias_text(target, self.name, (self.ty)(ty)),
            Shape::Open => {
                return policy::open_text(target, self.name, target.quoted(&self.def.name.axiom))
            }
        };
        columns.into_iter().flatten().collect()
    }

    fn tag(&self, i: usize) -> String {
        if self.target == ScriptNames {
            String::new()
        } else {
            self.tags[i].clone()
        }
    }

    fn listed(self, items: &[Member]) -> Vec<Vec<String>> {
        let members = items
            .iter()
            .enumerate()
            .map(|(i, m)| policy::MemberInput {
                kind: m.kind,
                tag: self.tag(i),
                literal: if m.kind == MemberKind::Name {
                    self.target.quoted(&m.text)
                } else {
                    m.text.clone()
                },
                size: m.text.len().to_string(),
                zero: m.text.contains('\0'),
                decimal: m.text.contains('.'),
            })
            .collect();
        policy::listed_text(
            self.target,
            self.name,
            self.companion,
            items.len().to_string(),
            members,
        )
    }

    fn record(self, fields: &[Field]) -> Vec<Vec<String>> {
        let inputs = fields
            .iter()
            .enumerate()
            .map(|(i, f)| {
                let key = match self.target {
                    ScriptNames if is_identifier(&f.name) => f.name.clone(),
                    ScriptNames => self.target.quoted(&f.name),
                    _ => self.fields[i].clone(),
                };
                policy::FieldSpec {
                    accessor: key.trim_end_matches('_').into(),
                    original: f.name.clone(),
                    key,
                    kind: (self.ty)(&f.ty),
                    indirect: self.layout.is_some_and(|l| l.indirect(self.id, i)),
                    supplied: f.default.is_some(),
                    value: f.default.as_ref().map(self.value).unwrap_or_default(),
                }
            })
            .collect();
        policy::record_text(
            self.target,
            self.name,
            self.def.name.axiom.clone(),
            self.companion,
            inputs,
        )
    }

    fn union<'a>(self, items: impl Iterator<Item = &'a Variant>) -> Vec<Vec<String>> {
        let options = items
            .enumerate()
            .map(|(i, v)| {
                let mut comment = String::new();
                let value = match v {
                    Variant::Member(m) if self.target == ScriptNames => {
                        super::typescript::literal(m)
                    }
                    Variant::Member(m) => {
                        if self.target == CppNames {
                            for line in format!("The member `{}`.", m.text).lines() {
                                comment.push_str("  ");
                                comment.push_str(&super::cpp::comment_line(line));
                                comment.push('\n');
                            }
                        }
                        String::new()
                    }
                    Variant::Type(t) => (self.ty)(t),
                };
                policy::UnionInput {
                    tag: self.tag(i),
                    value,
                    comment,
                    member: matches!(v, Variant::Member(_)),
                    indirect: self.layout.is_some_and(|l| l.indirect(self.id, i)),
                }
            })
            .collect();
        policy::union_text(self.target, self.name, options)
    }
}
