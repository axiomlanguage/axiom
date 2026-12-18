//! The model as Rust.
//!
//! - a listed set: an `enum` with `ALL`, `as_str` and `FromStr` (members
//!   that are numbers: `value` and `TryFrom<f64>`);
//! - a set of numbers: a newtype with `TryFrom` that checks the ends and
//!   the step;
//! - a record: a `struct`, with `Default` when every field has a value;
//! - a union: an `enum` with one variant for each option;
//! - an open type: an empty `struct`; an effect: an empty `trait`, which a
//!   function that names it is given something of; a contract without a
//!   body: a method of the trait `Open`, which a function that calls it is
//!   given;
//! - a body: a `match` with one arm for every member.
use super::{model::*, names::one_line, Emitter, Note};
use crate::name_policy::NameTarget::RustNames;

pub(super) fn quoted(text: &str) -> String {
    format!("{text:?}")
}

/// A text inside a macro that reads `{` as the start of a value.
pub(super) fn in_format(text: &str) -> String {
    let quoted = quoted(text);
    quoted.replace('{', "{{").replace('}', "}}")
}

/// The same without the quotes around it: a piece of a longer text.
pub(super) fn part_of_format(text: &str) -> String {
    let quoted = in_format(text);
    quoted[1..quoted.len() - 1].to_string()
}

impl Emitter<'_> {
    /// The type of a constant: a text and a list are borrowed.
    fn constant_ty(&self, ty: &TypeRef) -> String {
        match self.model.terminal(ty) {
            TypeRef::Text => "&str".into(),
            TypeRef::List(item) => format!("&[{}]", self.constant_ty(&item)),
            _ => self.ty(ty),
        }
    }

    /// Whether a value can stand in a `const`: a text inside a union is an
    /// owned `String` there, and a box is made when the program runs.
    fn constant(&self, value: &Value, inside: bool) -> bool {
        match value {
            Value::Member { .. } | Value::Number { .. } | Value::Bool(_) => true,
            Value::Text(_) => !inside,
            Value::List(items) => !inside && items.iter().all(|i| self.constant(i, inside)),
            Value::Variant { ty, index, inner } => {
                !self
                    .layout
                    .as_ref()
                    .expect("Rust type layout")
                    .indirect(*ty, *index)
                    && inner.as_ref().is_none_or(|i| self.constant(i, true))
            }
        }
    }

    pub(super) fn constant_type(&mut self, constant: &Constant) -> Option<String> {
        if self.target != RustNames {
            return Some(self.ty(&constant.ty));
        }
        if self.constant(&constant.value, false) {
            return Some(self.constant_ty(&constant.ty));
        }
        let message = format!(
            "not generated in Rust: the value of {} is no constant",
            constant.name.axiom
        );
        self.comment(
            0,
            &format!("{message}: {}", one_line(&constant.written)),
            false,
        );
        self.notes.push(Note {
            start: constant.at.start,
            end: constant.at.end,
            message,
        });
        None
    }
}
