//! Combinations: `N of Set` is the set of every choice of N members of a
//! finite set where the order does not count (docs/sketch/31-combinations.axiom).
//!
//! ```text
//! Color = {white, black, red}
//! look: 2 of Color -> {plain, mixed, loud} ! {} = {
//!     red => loud
//!     same, not red => plain
//!     white, black => mixed
//! }
//! ```
//!
//! A case of such a set names a property instead of listing combinations:
//! a member (`red`: it is among them), `same` (all are one member),
//! `a + b` (exactly this combination), `not` before any of them, and a comma
//! for "and". This module lists the combinations and says which a property
//! takes; routes.rs counts with it, analysis.rs checks a value against it.
use crate::analysis::{scalar, Analysis};
use crate::combination_plan::{
    combination_count, combination_rows, combination_takes, CombinationTerm,
};
use crate::model::{Declaration, Reference, Token};

/// `N of Set`, with the set evaluated.
#[derive(Clone, Debug)]
pub struct Bag {
    pub size: usize,
    /// The members of the set: the key they are compared by, and how they are written.
    pub members: Vec<(String, String)>,
}

/// Resolved case label. Axiom defines both the row order and the predicate.
#[derive(Clone, Debug)]
pub struct Property(Vec<CombinationTerm>);

impl Property {
    pub fn takes(&self, combination: &[usize]) -> bool {
        combination_takes(
            self.0.clone(),
            combination.iter().map(|&i| i as i64).collect(),
        )
    }
}

impl Bag {
    /// How many combinations there are, when they are few enough to list.
    fn count(&self) -> Option<usize> {
        usize::try_from(combination_count(
            self.members.len() as i64,
            self.size as i64,
        ))
        .ok()
    }

    /// Rows are nondecreasing. Validate even a directly constructed Bag
    /// before allocating a row or reserving the output.
    pub fn combinations(&self) -> Vec<Vec<usize>> {
        let table = combination_rows(self.members.len() as i64, self.size as i64);
        if table.cells[0] < 0 {
            return vec![];
        }
        table
            .cells
            .chunks_exact(table.width as usize)
            .map(|row| row.iter().map(|&i| i as usize).collect())
            .collect()
    }

    /// A combination as it is written: `white + black`.
    pub fn name(&self, combination: &[usize]) -> String {
        combination
            .iter()
            .map(|&i| self.members[i].1.as_str())
            .collect::<Vec<_>>()
            .join(" + ")
    }

    fn member(&self, tokens: &[Token]) -> Option<usize> {
        let key = scalar(tokens)?.key;
        self.members.iter().position(|(k, _)| *k == key)
    }

    /// `a + b` read as one combination of this set; None when it is not one.
    pub fn exact(&self, tokens: &[Token]) -> Option<Vec<usize>> {
        let ts: Vec<_> = tokens
            .iter()
            .filter(|t| t.kind != "newline")
            .cloned()
            .collect();
        self.exact_items(&ts)
    }

    fn exact_items(&self, tokens: &[Token]) -> Option<Vec<usize>> {
        let mut combination = tokens
            .split(|t| t.text == "+")
            .map(|item| self.member(item))
            .collect::<Option<Vec<_>>>()?;
        if combination.len() != self.size {
            return None;
        }
        combination.sort_unstable();
        Some(combination)
    }

    /// A case label read as a property; None when it is not one of this set.
    pub fn property(&self, label: &[Token]) -> Option<Property> {
        let ts: Vec<_> = label
            .iter()
            .filter(|t| t.kind != "newline")
            .cloned()
            .collect();
        let mut terms = vec![];
        for term in ts.split(|t| t.text == ",") {
            let negated = term
                .first()
                .is_some_and(|t| t.kind == "id" && t.text == "not")
                && term.len() > 1;
            let term = &term[usize::from(negated)..];
            let items = if term.iter().any(|t| t.text == "+") {
                self.exact_items(term)?
                    .into_iter()
                    .map(|i| i as i64)
                    .collect()
            } else if let Some(member) = self.member(term) {
                // A member named `same` is the member.
                vec![member as i64]
            } else if term.len() == 1 && term[0].kind == "id" && term[0].text == "same" {
                vec![]
            } else {
                return None;
            };
            terms.push(CombinationTerm { negated, items });
        }
        Some(Property(terms))
    }
}

impl Analysis {
    /// The combinations a set expression stands for: `N of Set` written in
    /// place, or a name for it. None for every other set, for a set that is
    /// not finite and for more combinations than can be listed.
    pub fn bag(&self, tokens: &[Token], owner: &Declaration) -> Option<Bag> {
        self.bag_at(tokens, owner, 0)
    }

    fn bag_at(&self, tokens: &[Token], owner: &Declaration, depth: usize) -> Option<Bag> {
        if depth > 16 {
            return None;
        }
        let ts: Vec<Token> = tokens
            .iter()
            .filter(|t| t.kind != "newline")
            .cloned()
            .collect();
        if let [number, of, set @ ..] = ts.as_slice() {
            if number.kind == "number" && of.kind == "id" && of.text == "of" && !set.is_empty() {
                let size = number.text.parse::<usize>().ok().filter(|n| *n >= 1)?;
                let bag = Bag {
                    size,
                    members: self.finite_members(set, owner)?,
                };
                return bag.count().map(|_| bag);
            }
        }
        // A name for it: `Paws = 2 of Color`.
        let defs = self.resolve(&Reference {
            path: crate::structure::dotted(&ts)?,
            scope: owner.scope.clone(),
            uri: owner.uri.clone(),
            group: owner.group.clone(),
            start: owner.start,
            end: owner.end,
            role: None,
        });
        match defs.as_slice() {
            [d] if ["value", "set"].contains(&d.kind.as_str()) && d.annotation.is_none() => {
                self.bag_at(d.value.as_ref()?, d, depth + 1)
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;
    use crate::syntax::tokenize;

    fn bag(text: &str, expression: &str) -> Option<Bag> {
        let model = parse_source(Source {
            uri: "file:///a.axiom".into(),
            text: text.into(),
            group: None,
        });
        let analysis = analyze_documents(vec![model]);
        let owner = analysis.documents[0].declarations[0].clone();
        analysis.bag(&tokenize(expression).tokens, &owner)
    }

    fn colours() -> Bag {
        bag("Color = {white, black, red}\n", "2 of Color").unwrap()
    }

    fn taken(bag: &Bag, label: &str) -> Vec<String> {
        let property = bag.property(&tokenize(label).tokens).unwrap();
        bag.combinations()
            .iter()
            .filter(|c| property.takes(c))
            .map(|c| bag.name(c))
            .collect()
    }

    #[test]
    fn a_set_of_combinations_lists_each_once_whatever_the_order() {
        let two = colours();
        assert_eq!(
            two.combinations()
                .iter()
                .map(|c| two.name(c))
                .collect::<Vec<_>>(),
            [
                "white + white",
                "white + black",
                "white + red",
                "black + black",
                "black + red",
                "red + red"
            ]
        );
        let three = bag("Color = {white, black, red}\n", "3 of Color").unwrap();
        assert_eq!(three.combinations().len(), 10);
        assert_eq!(
            bag("Color = {a, b}\nPair = 2 of Color\n", "Pair")
                .unwrap()
                .combinations()
                .len(),
            3
        );
        assert_eq!(
            bag("Color = {a, b}\n", "1 of {x, y, z}")
                .unwrap()
                .combinations()
                .len(),
            3
        );
    }

    #[test]
    fn what_is_no_set_of_combinations_reads_as_none() {
        for expression in [
            "Color",
            "0 of Color",
            "2 of Text",
            "2 of Missing",
            "2 of",
            "two of Color",
        ] {
            assert!(
                bag("Color = {white, black}\n", expression).is_none(),
                "{expression}"
            );
        }
        // 2002 combinations are more than are listed.
        assert!(bag("D = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9}\n", "5 of D").is_none());
    }

    #[test]
    fn row_count_and_row_width_are_bounded_independently() {
        let single = "One = {a}\n";
        assert_eq!(
            bag(single, "512 of One").unwrap().combinations()[0].len(),
            512
        );
        assert!(bag(single, "513 of One").is_none());
        assert!(bag(single, "18446744073709551615 of One").is_none());
        let mut untrusted = colours();
        untrusted.size = usize::MAX;
        assert!(untrusted.combinations().is_empty());
        assert_eq!(combination_count(2, 511), 512);
        assert_eq!(combination_count(2, 512), -1);
        assert_eq!(combination_count(i64::MAX, 1), -1);
    }

    #[test]
    fn a_property_takes_the_combinations_it_names() {
        let two = colours();
        assert_eq!(
            taken(&two, "red"),
            ["white + red", "black + red", "red + red"]
        );
        assert_eq!(
            taken(&two, "same"),
            ["white + white", "black + black", "red + red"]
        );
        assert_eq!(
            taken(&two, "same, not red"),
            ["white + white", "black + black"]
        );
        assert_eq!(taken(&two, "white, black"), ["white + black"]);
        assert_eq!(taken(&two, "black + white"), ["white + black"]);
        assert_eq!(taken(&two, "red + red"), ["red + red"]);
        assert_eq!(
            taken(&two, "not same, not red"),
            ["white + black"],
            "two different ones without red"
        );
        assert_eq!(taken(&two, "not white + black").len(), 5);
    }

    #[test]
    fn a_label_that_is_no_property_of_the_set_does_not_read() {
        let two = colours();
        for label in [
            "green",
            "white + green",
            "white + black + red",
            "x in Color",
            "not",
            "white,",
            "f(white)",
        ] {
            assert!(two.property(&tokenize(label).tokens).is_none(), "{label}");
        }
        assert_eq!(
            two.exact(&tokenize("black + white").tokens),
            Some(vec![0, 1])
        );
        assert_eq!(two.exact(&tokenize("white").tokens), None);
    }

    #[test]
    fn a_member_named_same_is_the_member() {
        let odd = bag("Word = {same, other}\n", "2 of Word").unwrap();
        assert_eq!(taken(&odd, "same"), ["same + same", "same + other"]);
    }
}
