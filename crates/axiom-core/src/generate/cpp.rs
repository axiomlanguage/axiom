//! The model as C++: one header, C++20, inside a namespace named after the
//! file.
//!
//! - a listed set: an `enum class`, with `to_text` and `from_text` when its
//!   members are names;
//! - a set of numbers: a struct around a `double` (a whole set: an
//!   `std::int64_t`) with `of`, which checks the ends and the step;
//! - a record: a struct, with the values it gives its fields;
//! - a union: a struct around an `std::variant`, a member of it an empty
//!   struct inside it;
//! - a grid: `Grid<T>`, its cells one row after the other;
//! - an open type: an empty struct; an effect: a template parameter that a
//!   function that names it is given; a contract without a body: a method
//!   of a template parameter `open`, which a function that calls it is given;
//! - a body: statements, and a `switch` with one case for every member.
//!
//! The types come in the order their fields need them; a type that holds
//! itself holds it through an `std::shared_ptr`.
use super::{
    model::*,
    names::is_identifier,
    statements::{Rounds, Site},
    Emitter,
};
use crate::name_policy::{self as policy, NameTarget::CppNames};

pub(super) fn comment_line(line: &str) -> String {
    let mut line = format!("// {}", line.trim_end()).trim_end().to_string();
    // A backslash at the end would carry the comment into the next line.
    if line.ends_with('\\') {
        line.push('.');
    }
    line
}

pub(super) fn namespace(file: &str) -> String {
    let stem = file
        .rsplit('/')
        .next()
        .unwrap_or(file)
        .split('.')
        .next()
        .unwrap_or("axiom");
    let space = CppNames.generated_value(&[stem.to_string()]);
    if is_identifier(&space) {
        space
    } else {
        "axiom_file".to_owned()
    }
}

impl Emitter<'_> {
    pub(super) fn forward_types(&mut self) {
        let mut first = true;
        for (def, name) in self.model.types.iter().zip(&self.names.types) {
            let line = policy::forward_type(
                name.clone(),
                matches!(def.shape, Shape::Alias(_)),
                matches!(def.shape, Shape::Members(_)),
            );
            if !line.is_empty() {
                if first {
                    self.out.push('\n');
                    first = false;
                }
                self.out.push_str(&line);
                self.out.push('\n');
            }
        }
    }

    /// What the rounds of an `each` need: the block of rounds a process
    /// takes, and the exchange of the cells they wrote.
    pub(super) fn each_helpers(&mut self, grids: bool) {
        self.line(0, "");
        self.line(0, "namespace axiom_each {");
        // The enclosing header already supplies the includes. Make the
        // generated functions inline so several translation units can use it.
        for line in include_str!("../parallel.cpp")
            .lines()
            .skip_while(|line| !line.starts_with("namespace axiom {"))
        {
            if line.starts_with("auto ") {
                self.out.push_str("inline ");
            }
            self.line(0, line);
        }
        self.out.extend(crate::name_policy::parallel_runtime(false));
        if grids {
            self.out.extend(crate::name_policy::parallel_runtime(true));
        }
        self.line(0, "");
        self.line(0, "}  // namespace axiom_each");
    }
    pub(super) fn each(&mut self, rounds: Rounds<'_>, parallel: &Parallel, site: Site<'_>) {
        use crate::round_access::{parallel_head, parallel_item, parallel_tail};
        if rounds.body.calls().into_iter().any(|id| {
            let f = &self.model.functions[id];
            f.body.is_none() || f.needs_open || !f.effects.is_empty() || self.model.runs_each[id]
        }) {
            return self.serial(rounds, site);
        }
        let Site { depth, locals, .. } = site;
        let mut outputs = parallel.clone();
        for result in &mut outputs {
            result.name = locals.name(&result.name);
        }
        let step = rounds
            .step
            .map_or("1".to_string(), |s| self.expr(s, locals));
        let lines = parallel_head(
            self.expr(rounds.from, locals),
            self.expr(rounds.to, locals),
            step,
            outputs.clone(),
        );
        self.line(depth, "{");
        let inner = depth + 1;
        for line in lines {
            self.line(if line.starts_with('#') { 0 } else { inner }, &line);
        }
        self.line(inner + 1, &parallel_item(locals.name(rounds.item)));
        self.step(rounds.body, site.nested(2));
        self.line(inner, "}");
        for line in parallel_tail(outputs) {
            self.line(if line.starts_with('#') { 0 } else { inner }, &line);
        }
        self.line(depth, "}");
    }
}
