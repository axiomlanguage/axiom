//! A target supplies allocated names, rendered values and the recursive layout.
//! Axiom emits each field and variant. Append columns once in source order.
use super::{
    dependencies::Layout,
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
    pub quote: fn(&str) -> String,
    pub ty: &'a dyn Fn(&TypeRef) -> String,
    pub value: &'a dyn Fn(&Value) -> String,
}

impl Definition<'_> {
    pub fn render(self) -> Vec<String> {
        let target = self.target;
        match &self.def.shape {
            Shape::Members(items) => {
                target.listed(self.name, items, self.tags, self.companion, self.quote)
            }
            Shape::Numbers(numbers) => {
                use crate::number_grid::GridDialect::*;
                let written = one_line(&self.def.written);
                let set = written.split_once(" = ").map_or(written.as_str(), |w| w.1);
                let (dialect, detail) = match target {
                    ScriptNames => (ScriptPredicate, self.companion),
                    RustNames => (RustPredicate, super::rust::part_of_format(set)),
                    CppNames => (
                        CppPredicate,
                        (self.quote)(&format!(" is not in {}: {set}", self.name)),
                    ),
                };
                numbers.declaration(dialect, self.name, detail)
            }
            Shape::Record(fields) => self.record(fields),
            Shape::Union(items) => self.union(items),
            Shape::Alias(ty) => policy::alias_text(target, self.name, (self.ty)(ty)),
            Shape::Open => policy::open_text(target, self.name, (self.quote)(&self.def.name.axiom)),
        }
    }

    fn record(self, fields: &[Field]) -> Vec<String> {
        use policy::{default_form, field_lines, record_text, FieldLines, FieldSpec};
        let supplied = fields.iter().filter(|f| f.default.is_some()).count();
        let form = default_form(self.target, fields.len() as i64, supplied as i64);
        let mut rows = FieldLines {
            declaration: String::new(),
            kept: String::new(),
            defaults: String::new(),
        };
        for (i, f) in fields.iter().enumerate() {
            let key = match self.target {
                ScriptNames if is_identifier(&f.name) => f.name.clone(),
                ScriptNames => (self.quote)(&f.name),
                _ => self.fields[i].clone(),
            };
            let partial = self.target == RustNames
                && form == policy::DefaultForm::SomeDefaults
                && f.default.is_some();
            let row = field_lines(
                self.target,
                form,
                FieldSpec {
                    accessor: if partial {
                        key.trim_end_matches('_').into()
                    } else {
                        String::new()
                    },
                    doc_text: if partial {
                        format!(
                            "    /// The value `{}` gives `{}`.\n",
                            self.def.name.axiom, f.name
                        )
                    } else {
                        String::new()
                    },
                    key,
                    kind: (self.ty)(&f.ty),
                    indirect: self.layout.is_some_and(|l| l.indirect(self.id, i)),
                    supplied: f.default.is_some(),
                    value: f.default.as_ref().map(self.value).unwrap_or_default(),
                    first: rows.defaults.is_empty(),
                },
            );
            rows.declaration.push_str(&row.declaration);
            rows.kept.push_str(&row.kept);
            rows.defaults.push_str(&row.defaults);
        }
        record_text(
            self.target,
            form,
            self.name,
            self.def.name.axiom.clone(),
            self.companion,
            rows,
        )
    }

    fn union(self, items: &[Variant]) -> Vec<String> {
        let mut declarations = String::new();
        let mut choices = Vec::with_capacity(items.len());
        for (i, v) in items.iter().enumerate() {
            let tag = if self.target == ScriptNames {
                String::new()
            } else {
                self.tags[i].clone()
            };
            let value = match v {
                Variant::Member(m) if self.target == ScriptNames => super::typescript::literal(m),
                Variant::Member(m) => {
                    if self.target == CppNames {
                        for line in format!("The member `{}`.", m.text).lines() {
                            declarations.push_str("  ");
                            declarations.push_str(&super::cpp::comment_line(line));
                            declarations.push('\n');
                        }
                        declarations.extend(policy::cpp_member_tag(tag.clone()));
                    }
                    String::new()
                }
                Variant::Type(t) => (self.ty)(t),
            };
            choices.push(policy::union_item(
                self.target,
                tag,
                value,
                matches!(v, Variant::Member(_)),
                self.layout.is_some_and(|l| l.indirect(self.id, i)),
            ));
        }
        let separator = match self.target {
            RustNames => "",
            CppNames => ", ",
            ScriptNames => " | ",
        };
        policy::union_text(
            self.target,
            self.name,
            declarations,
            choices.join(separator),
        )
    }
}
