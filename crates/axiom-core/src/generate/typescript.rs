//! The model as TypeScript.
//!
//! - a listed set: a union of its members as literals, and an array of them;
//! - a set of numbers: `number`, and a guard `isName` that checks the ends
//!   and the step;
//! - a record: an interface, and the values it gives its fields;
//! - a union: a union; an open type: a branded type nothing can make;
//! - an effect: an object of functions, which a function that names it is
//!   given; a contract without a body: a method of the interface `Open`,
//!   which a function that calls it is given;
//! - a body: a `switch` with one case for every member.
use super::{model::*, names::lower_camel, Emitter};
use crate::name_policy::NameTarget::ScriptNames;

pub(super) fn literal(member: &Member) -> String {
    match member.kind {
        MemberKind::Name => ScriptNames.quoted(&member.text),
        MemberKind::Number | MemberKind::Bool | MemberKind::Null => member.text.clone(),
    }
}

pub(super) fn member_literal(model: &Model, ty: TypeId, index: usize) -> Option<String> {
    match &model.types[ty].shape {
        Shape::Members(members) => members.get(index).map(literal),
        Shape::Union(variants) => match variants.get(index) {
            Some(Variant::Member(m)) => Some(literal(m)),
            _ => None,
        },
        _ => None,
    }
}

impl Emitter<'_> {
    pub(super) fn script_type(&mut self, id: TypeId, unions: &super::dependencies::Unions) {
        let def = &self.model.types[id];
        let name = self.names.types[id].clone();
        let companion = match &def.shape {
            Shape::Members(_) => self
                .names
                .taken
                .numbered(&ScriptNames.generated_value(&[name.clone(), "Members".into()])),
            Shape::Numbers(_) => self
                .names
                .taken
                .numbered(&lower_camel(&["is".into(), name.clone()])),
            Shape::Record(fields) if fields.iter().any(|f| f.default.is_some()) => self
                .names
                .taken
                .numbered(&ScriptNames.generated_value(&[name.clone(), "Defaults".into()])),
            _ => String::new(),
        };
        self.definition(id, companion, Some(unions));
    }
}
