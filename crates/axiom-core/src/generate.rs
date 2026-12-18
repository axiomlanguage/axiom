//! Generating: the types, values and functions of an Axiom file as source
//! code of another programming language.
//!
//! This is not rendering (render.rs). A
//! destination is a file of texts an author writes, one per type, and
//! `render` puts a tree of instances through them. Here no text is written
//! by the author: what the language itself says (a set, a record, a
//! contract, a body of cases) is given the form the target language has for
//! it.
//!
//! Generation takes two steps:
//!
//! 1. `lower.rs` reads the file into a small model without any target's
//!    words (`model.rs`): types, values, effects, functions with a body tree;
//! 2. one emitter runs the file plan from `compiler/name-policy.ax`.
//!
//! What is generated for what:
//!
//! - a set that is listed: its members, as the target writes a closed choice;
//! - a set of numbers (`10..120 by 2`): a number with a check of the ends
//!   and the step, counted exactly as the checker counts them;
//! - a record, a union, a list: the same in the target;
//! - a value with a type: a constant (a pointer `-> other.value` is followed);
//! - a contract: a typed signature; a body: a `switch`/`match` with one arm
//!   for every member;
//! - a grid (`Grid(Number)`): a table of values read and written at a column
//!   and a row; a body counts with `for i in 1..n by 2` and `while`, and
//!   calls `sqrt`, `abs`, `min`, `max`, `width` and `height`.
//!
//! Nothing is guessed. A name with nothing behind it is open: it is
//! generated as a type nothing can be said about, and noted. A step of a
//! body that is no `match`, no `return` and no member keeps its text in a
//! comment and fails when it is run, and is noted. The generated file
//! compiles all the same. The same text gives the same bytes.
use crate::analysis::Analysis;

mod cpp;
mod definitions;
mod dependencies;
mod lower;
pub mod model;
mod names;
mod nix;
mod rust;
mod statements;
mod typescript;

axiom_records!(generate);

use crate::name_policy::{
    self as policy,
    NameTarget::{self, *},
};
use dependencies::ResolvedModel;
use model::{TypeRef, CPP_TYPES, RUST_TYPES, SCRIPT_TYPES};
use names::{Declarations, Parts};

const EMITTERS: &[(&str, NameTarget)] = &[
    ("typescript", ScriptNames),
    ("rust", RustNames),
    ("cpp", CppNames),
];

impl NameTarget {
    fn quoted(self, text: &str) -> String {
        if self == RustNames {
            return rust::quoted(text);
        }
        let language = self.list_target();
        let mut out = Vec::with_capacity(text.len() + 2);
        out.push(b'"');
        for byte in text.bytes() {
            for i in 0..6 {
                let c = crate::body_reader::quoted_byte(language, byte.into(), i);
                if c < 0 {
                    break;
                }
                out.push(c as u8);
            }
        }
        out.push(b'"');
        String::from_utf8(out).expect("literal spelling preserves UTF-8")
    }
}

struct Emitter<'a> {
    target: NameTarget,
    model: &'a ResolvedModel,
    notes: &'a mut Vec<Note>,
    names: Declarations,
    helpers: policy::HelperWords,
    parts: Parts,
    space: Option<String>,
    layout: Option<dependencies::Layout<'a>>,
    uses_unreachable: bool,
    out: String,
}

impl<'a> Emitter<'a> {
    fn new(target: NameTarget, model: &'a ResolvedModel, notes: &'a mut Vec<Note>) -> Self {
        let mut names = target.declarations(model, notes);
        let mut helpers = policy::helper_words(target);
        for word in [
            &mut helpers.contract,
            &mut helpers.effects,
            &mut helpers.host,
            &mut helpers.unreachable,
            &mut helpers.grid_name,
            &mut helpers.make_grid,
            &mut helpers.copy_grid,
        ] {
            if !word.is_empty() {
                *word = names.taken.numbered(word);
            }
        }
        let parts = match target {
            RustNames => target.parts(model, notes, |_, ty| ty.variant(&names.types)),
            CppNames => target.parts(model, notes, |i, _| format!("Option{}", i + 1)),
            ScriptNames => Parts::default(),
        };
        Self {
            target,
            model,
            notes,
            names,
            helpers,
            parts,
            space: (target == CppNames).then(|| cpp::namespace(&model.file)),
            layout: (target != ScriptNames).then(|| dependencies::Layout::new(model)),
            uses_unreachable: false,
            out: String::new(),
        }
    }

    fn grid_name(&self) -> &str {
        if self.target == CppNames {
            "Grid"
        } else {
            &self.helpers.grid_name
        }
    }

    fn ty(&self, ty: &TypeRef) -> String {
        let words = match self.target {
            RustNames => &RUST_TYPES,
            CppNames => &CPP_TYPES,
            ScriptNames => &SCRIPT_TYPES,
        };
        words.render(ty, self.grid_name(), &|id| &self.names.types[id])
    }

    fn grid_runtime(&mut self) {
        let mut code = crate::body_reader::grid_projection(self.target.list_target()).concat();
        for (symbol, name) in [
            ("Grid", self.helpers.grid_name.as_str()),
            ("gridOf", &self.helpers.make_grid),
            ("gridCopy", &self.helpers.copy_grid),
        ] {
            if !name.is_empty() && name != symbol {
                code = code.replace(&format!("{symbol}<"), &format!("{name}<"));
            }
        }
        self.out.push_str(&code);
    }

    fn emit(mut self) -> String {
        use policy::FilePass::*;
        let model = self.model;
        let list = self.target.list_target();
        let needs = model.file_needs();
        for pass in policy::file_passes(self.target, needs.clone()) {
            match pass {
                FileHeader => {
                    for line in policy::file_opening(
                        self.target,
                        model.file.clone(),
                        model.hash.clone(),
                        needs.parallel,
                    ) {
                        self.line(0, &line);
                    }
                }
                BeginNamespace | EndNamespace => {
                    let space = self.space.clone().expect("C++ namespace");
                    self.line(0, "");
                    self.line(0, &policy::namespace_line(space, pass == EndNamespace));
                }
                SelectionSupport => self
                    .out
                    .push_str(&crate::body_reader::selection_runtime(list)),
                RangeSupport => self.out.extend(crate::body_reader::range_runtime(list)),
                GridSupport => self.grid_runtime(),
                ParallelSupport => self.each_helpers(needs.grids),
                ForwardTypes => self.forward_types(),
                DependencyTypes => {
                    for id in self.layout.as_ref().expect("C++ type layout").order() {
                        self.definition(id, String::new(), None);
                    }
                }
                SourceTypes => {
                    for id in 0..model.types.len() {
                        self.definition(id, String::new(), None);
                    }
                }
                UntaggedTypes => {
                    let unions = dependencies::Unions::new(model);
                    for id in 0..model.types.len() {
                        self.script_type(id, &unions);
                    }
                }
                FileItems => self.items(model),
                ExhaustiveCases => {
                    if self.uses_unreachable {
                        for line in policy::exhaustive_helper(self.helpers.unreachable.clone()) {
                            self.line(0, &line);
                        }
                    }
                }
            }
        }
        self.out
    }
}

const LANGUAGES: &[&str] = &["typescript", "rust", "cpp", "nix"];

/// The languages `generate` knows.
pub fn languages() -> &'static [&'static str] {
    LANGUAGES
}

/// The file `uri` of an analysis as source code of `language`.
///
/// An error when nothing can be generated: the language is not known, the
/// file is not part of the analysis, it is a `@draft` (its contents are not
/// checked), or its text does not read (the checker reports an error in it).
pub fn generate(analysis: &Analysis, uri: &str, language: &str) -> Result<Generated, String> {
    generate_named(analysis, uri, language, None)
}

/// As `generate`; `instance` names the instance of the file that `nix` writes,
/// a dotted path inside the file such as
/// `node_a.nixos`. Left out, `nix` takes the only instance at the top.
pub fn generate_named(
    analysis: &Analysis,
    uri: &str,
    language: &str,
    instance: Option<&str>,
) -> Result<Generated, String> {
    if !LANGUAGES.contains(&language) {
        return Err(format!(
            "unknown language {language}: expected {}",
            LANGUAGES.join(" or ")
        ));
    }
    if instance.is_some() && language != "nix" {
        return Err("an instance is named only with --to nix".into());
    }
    let Some(doc) = analysis.model(uri) else {
        return Err(format!("{uri} is not a file of this analysis"));
    };
    let file = lower::file_name(&doc.source.uri);
    if doc.draft == Some(true) {
        return Err(format!(
            "{file} is a @draft: its contents are not checked, so nothing is generated"
        ));
    }
    let errors: Vec<_> = analysis
        .findings
        .get(&doc.source.uri)
        .into_iter()
        .flatten()
        .filter(|f| f.severity == "error")
        .collect();
    if let Some(first) = errors.first() {
        return Err(format!(
            "{file} does not read, so nothing is generated: {} ({}{})",
            first.message,
            first.code,
            match errors.len() {
                1 => String::new(),
                n => format!(", and {} more", n - 1),
            }
        ));
    }
    if language == "nix" {
        return nix::generate(analysis, doc, instance);
    }
    let Some((name, target)) = EMITTERS.iter().find(|(name, _)| *name == language) else {
        unreachable!("every language but nix has an emitter")
    };
    let (model, mut notes) = lower::lower(analysis, doc);
    let text = Emitter::new(*target, &model, &mut notes).emit();
    notes.sort_by(|a, b| (a.start, a.end, &a.message).cmp(&(b.start, b.end, &b.message)));
    notes.dedup();
    Ok(Generated {
        language: (*name).to_string(),
        text,
        notes,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;
    use crate::syntax::utf16_slice;

    #[test]
    fn projected_text_preserves_controls_digits_and_utf8() {
        let mut original: String = (0..=127).map(char::from).collect();
        original.push_str("é€🐝9");
        let literal = ScriptNames.quoted(&original);
        assert_eq!(serde_json::from_str::<String>(&literal).unwrap(), original);
        assert_eq!(CppNames.quoted("\x007?é9"), r#""\0007\?\303\2519""#);
    }

    #[test]
    fn file_plans_cover_all_helper_combinations() {
        use policy::FilePass::*;
        for target in [RustNames, ScriptNames, CppNames] {
            for mask in 0..16 {
                let needs = policy::FileNeeds {
                    selection: mask & 1 != 0,
                    ranges: mask & 2 != 0,
                    grids: mask & 4 != 0,
                    parallel: mask & 8 != 0,
                };
                let plan = policy::file_passes(target, needs);
                let pos = |pass| plan.iter().position(|p| *p == pass);
                for (i, pass) in plan.iter().enumerate() {
                    assert_eq!(pos(*pass), Some(i));
                }
                assert_eq!(pos(FileHeader), Some(0));
                let items = pos(FileItems).unwrap();
                let cpp = target == CppNames;
                assert_eq!(pos(BeginNamespace), cpp.then_some(1));
                assert_eq!(pos(EndNamespace), cpp.then_some(items + 1));
                assert_eq!(pos(ForwardTypes), cpp.then_some(items - 2));
                assert_eq!(pos(DependencyTypes), cpp.then_some(items - 1));
                assert_eq!(pos(SourceTypes), (target == RustNames).then_some(items - 1));
                assert_eq!(
                    pos(UntaggedTypes),
                    (target == ScriptNames).then_some(items - 1)
                );
                assert_eq!(
                    pos(ExhaustiveCases),
                    (target == ScriptNames).then_some(items + 1)
                );
                assert_eq!(
                    pos(SelectionSupport).is_some(),
                    target != RustNames && mask & 1 != 0
                );
                assert_eq!(pos(RangeSupport).is_some(), mask & 10 != 0);
                assert_eq!(pos(GridSupport).is_some(), mask & 4 != 0);
                assert_eq!(pos(ParallelSupport).is_some(), cpp && mask & 8 != 0);
                if let Some(parallel) = pos(ParallelSupport) {
                    assert!(pos(RangeSupport).unwrap() < parallel && parallel < items);
                }
            }
        }
    }

    #[test]
    fn structural_queries_keep_dead_calls_and_respect_binding_scope() {
        use super::model::{Expr, Step, TypeRef};
        let name = || Expr::Name {
            name: "x".into(),
            copy: true,
        };
        let call = |function| Expr::Call {
            function,
            args: vec![],
        };
        let bind = |value| Step::Let {
            name: "x".into(),
            ty: TypeRef::Integer,
            mutable: false,
            value,
        };
        let block = Step::Block(vec![
            bind(call(1)),
            Step::Return(name()),
            Step::Call(call(2)),
        ]);
        assert!(!block.falls_through());
        assert!(!block.uses("x"));
        assert!(Step::Block(vec![bind(name())]).uses("x"));
        assert_eq!(block.calls(), [1, 2]);
        assert_eq!(block.binds(), ["x"]);
        let branch = Step::If(vec![
            (Some(call(3)), block.clone()),
            (None, Step::Block(vec![])),
        ]);
        assert!(branch.falls_through());
        assert_eq!(branch.calls(), [3, 1, 2]);
        assert!(Step::If(vec![(Some(name()), block.clone())]).falls_through());
        assert!(!Step::If(vec![(Some(name()), block.clone()), (None, block)]).falls_through());
    }

    const URI: &str = "file:///gen/shop.axiom";

    fn source(uri: &str, text: &str) -> Source {
        Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }
    }
    fn made(text: &str, language: &str) -> Generated {
        generate(&analyze(vec![source(URI, text)]), URI, language).expect("generated")
    }
    fn ts(text: &str) -> Generated {
        made(text, "typescript")
    }
    fn rust(text: &str) -> Generated {
        made(text, "rust")
    }
    fn messages(generated: &Generated) -> Vec<&str> {
        generated.notes.iter().map(|n| n.message.as_str()).collect()
    }
    /// Every piece is in the text, in this order.
    fn holds(generated: &Generated, pieces: &[&str]) {
        let mut from = 0;
        for piece in pieces {
            match generated.text[from..].find(piece) {
                Some(at) => from += at + piece.len(),
                None => panic!(
                    "{piece:?} is missing after byte {from} of:\n{}",
                    generated.text
                ),
            }
        }
    }

    #[test]
    fn the_languages_are_listed_and_another_one_is_an_error() {
        assert_eq!(languages(), ["typescript", "rust", "cpp", "nix"]);
        assert_eq!(
            EMITTERS.iter().map(|e| e.0).collect::<Vec<_>>(),
            languages()[..3]
        );
        let analysis = analyze(vec![source(URI, "Tone = {plain}\n")]);
        let error = generate(&analysis, URI, "swift").unwrap_err();
        assert_eq!(
            error,
            "unknown language swift: expected typescript or rust or cpp or nix"
        );
        let error = generate(&analysis, "file:///gen/other.axiom", "rust").unwrap_err();
        assert!(error.contains("is not a file of this analysis"), "{error}");
    }

    #[test]
    fn calls_as_steps_keep_their_host_and_discard_only_the_result() {
        let input = r#"effect Terminal
recordItem: Integer -> Integer ! {Terminal}
visit: Integer -> Integer ! {Terminal} = {
    x in Integer => {
        recordItem(x)
        recordItem(x + 1)
        return x
    }
}"#;
        holds(
            &rust(input),
            &[
                "pub fn visit<E: Terminal, O: Open>",
                "let _ = open.record_item(x, &mut *effects);",
                "let _ = open.record_item(x + 1, &mut *effects);",
                "x\n}",
            ],
        );
        holds(
            &ts(input),
            &[
                "open.recordItem(x, effects);",
                "open.recordItem(x + 1, effects);",
                "return x;",
            ],
        );
        let local = r#"prior: Integer -> Integer ! {} = { x in Integer => return x + 1 }
visit: Integer -> Integer ! {} = {
    x in Integer => {
        prior(x)
        return x
    }
}"#;
        holds(&made(local, "cpp"), &["prior(x);", "return x;"]);
    }

    #[test]
    fn list_receivers_preserve_nested_types_and_avoid_copying_the_outer_list() {
        let source = include_str!("../../../compiler/list-reads.ax");
        for target in ["typescript", "rust", "cpp"] {
            let result = made(source, target);
            assert!(result.notes.is_empty(), "{target} {:?}", result.notes);
            match target {
                "typescript" => {
                    assert_eq!(result.text.matches("function $listAt<").count(), 1);
                    assert!(result.text.contains("$listAt($listAt(rows, row), column)"));
                    assert!(result.text.contains("$listAt(count, i)"));
                }
                "rust" => {
                    assert!(!result.text.contains("rows.clone()"));
                    assert!(result.text.contains(".get(usize::try_from("));
                }
                _ => {
                    assert_eq!(result.text.matches("struct AxiomListRead").count(), 1);
                    assert!(result
                        .text
                        .contains("AxiomListRead{AxiomListRead{rows}.at(row)}.at(column)"));
                }
            }
        }
        for wrong in ["xs()", "xs(0, 1)", "xs(true)", "xs(1.5)", "count(3)"] {
            let text = format!(
                "pick: List(Integer) -> Integer ! {{}} = {{ xs in List(Integer) => {wrong} }}"
            );
            let result = ts(&text);
            assert!(!result.notes.is_empty(), "{wrong}: {}", result.text);
        }
    }

    #[test]
    fn short_parameters_and_singleton_patterns_use_their_input_domain() {
        for target in ["rust", "typescript", "cpp"] {
            let emit = |label: &str| {
                let source = format!(
                    "Mode = {{cold, warm}}\nidentity: Mode -> Mode ! {{}} = {{ {label} => m }}\n"
                );
                let result = made(&source, target);
                assert!(result.notes.is_empty(), "{target}: {:?}", messages(&result));
                result.text.lines().skip(1).collect::<Vec<_>>().join("\n")
            };
            assert_eq!(emit("m"), emit("m in Mode"));
        }
        let union = rust("Item { id: Integer }\nCopy = Item\nU = Copy | {empty}\nf: U -> Integer ! {} = { empty => 0 }\n");
        assert_eq!(messages(&union), ["open: f has no case for Copy"]);
        let ignored = rust("constant: Integer -> Integer ! {} = { _ => 7 }\n");
        assert!(ignored.notes.is_empty(), "{:?}", messages(&ignored));
        let singleton = rust("Only = {solo}\nrank: Only -> Integer ! {} = { solo => 1 }\n");
        assert!(singleton.notes.is_empty(), "{:?}", messages(&singleton));
        holds(&singleton, &["match input {", "Only::Solo =>"]);
        let incomplete = rust("Mode = {cold, warm}\nrank: Mode -> Integer ! {} = { cold => 1 }\n");
        assert!(messages(&incomplete)
            .iter()
            .any(|m| m.contains("no case for warm")));
    }

    #[test]
    fn wrapped_case_expressions_keep_grouping_and_target_spelling() {
        for target in ["rust", "cpp", "typescript"] {
            for expression in [
                "n == 0 or n > 1 and n < 4",
                "n % 3 == 1 and n - (n - 1) == 1",
            ] {
                let render = |body: &str| {
                    let source = format!("test: Integer -> Bool ! {{}} = {{\n    n in Integer =>\n        {body}\n}}");
                    let generated = made(&source, target);
                    assert!(
                        generated.notes.is_empty(),
                        "{target} {source} {:?}",
                        messages(&generated)
                    );
                    generated
                        .text
                        .lines()
                        .skip(1)
                        .collect::<Vec<_>>()
                        .join("\n")
                };
                let wrapped = expression
                    .replace(" or ", " or\n        ")
                    .replace(" and ", " and\n        ");
                assert_eq!(render(expression), render(&wrapped));
            }
        }
    }

    #[test]
    fn local_bindings_never_discard_tokens_before_the_assignment() {
        for target in ["rust", "cpp", "typescript"] {
            for keyword in ["let", "var"] {
                for (middle, valid) in [
                    ("", true),
                    (": Integer", true),
                    ("stray", false),
                    (":", false),
                    ("extra: Integer", false),
                ] {
                    let source = format!("test: Integer -> Integer ! {{}} = {{\n    n => {{\n        {keyword} x {middle} = 7\n        return x\n    }}\n}}");
                    let generated = made(&source, target);
                    let notes = messages(&generated);
                    assert_eq!(notes.is_empty(), valid, "{target} {source} {notes:?}");
                    if !valid {
                        assert!(
                            notes
                                .iter()
                                .any(|n| n.contains("expected `=` or `: Type =`")),
                            "{notes:?}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn a_call_statement_cannot_replace_a_missing_result() {
        let generate_case = |body: &str| {
            format!(
                r#"tick: Integer -> Integer ! {{}} = {{ x in Integer => return x + 1 }}
visit: Integer -> Integer ! {{}} = {{
    x in Integer => {{
        {body}
    }}
}}"#
            )
        };
        for language in ["rust", "typescript", "cpp"] {
            for body in [
                "tick(x)\n        tick(x + 1)",
                "if x > 0 { return x } else { tick(x) }",
                "if x > 0 { return x }",
                "while x > 0 { return x }",
            ] {
                let target = made(&generate_case(body), language);
                assert_eq!(
                    messages(&target),
                    ["not generated: visit can finish without returning a value"],
                    "{language} {body}"
                );
            }
            for body in [
                "if x > 0 { tick(x) }\n        return x",
                "if x > 0 { return x } else { return tick(x) }",
            ] {
                let target = made(&generate_case(body), language);
                assert!(
                    target.notes.is_empty(),
                    "{language} {body} {:?}",
                    messages(&target)
                );
            }
        }
    }

    #[test]
    fn a_file_in_words_generates_what_the_same_file_in_signs_does() {
        use crate::analysis::analyze_documents;
        use crate::parser::parse_source_in;
        use crate::syntax::Notation;
        let signs = "Pair {\n    a: Natural\n    b: Natural\n}\nsum: Pair -> Natural ! {} = {\n    p in Pair => {\n        return p.a + p.b * 2\n    }\n}\nbig: Pair -> Bool ! {} = {\n    p in Pair => {\n        return p.a >= 10 and p.b != 3\n    }\n}\n";
        let words = "Pair {\n    a: Natural\n    b: Natural\n}\nsum: Pair to Natural does {} = {\n    p in Pair gives {\n        return p.a plus p.b times 2\n    }\n}\nbig: Pair to Bool does {} = {\n    p in Pair gives {\n        return p.a atleast 10 and p.b isnt 3\n    }\n}\n";
        let en = Notation::named("en").unwrap();
        let made = generate(
            &analyze_documents(vec![parse_source_in(source(URI, words), &en)]),
            URI,
            "typescript",
        )
        .expect("generated");
        let body = |g: &Generated| g.text.split_once('\n').unwrap().1.to_string();
        assert_eq!(body(&made), body(&ts(signs)));
        assert!(made.text.contains("return p.a + p.b * 2;"), "{}", made.text);
    }

    #[test]
    fn join_requires_two_texts_and_respects_a_local_definition() {
        let shadow = "join: Integer -> Integer ! {} = { x => x + 1 }\nuseJoin: Integer -> Integer ! {} = { n => join(n) }\n";
        for target in ["rust", "cpp", "typescript"] {
            let custom = made(shadow, target);
            assert!(custom.notes.is_empty());
            assert!(custom.text.contains("join(n"));
            for call in ["join(x)", "join(x, 1)", "join(1, x)", "join(x, x, x)"] {
                let file = format!("bad: Text -> Text ! {{}} = {{ x => {call} }}\n");
                let result = made(&file, target);
                assert!(!result.notes.is_empty(), "{target} accepted {call}");
            }
        }
    }

    #[test]
    fn plus_and_minus_are_for_numbers_and_a_text_has_no_operator() {
        let text = "Angle = -180..180 by 0.5\nPair {\n    a: Text\n    b: Text\n}\n\
            join: Pair -> Text ! {} = {\n    p in Pair => {\n        return p.a + p.b\n    }\n}\n\
            cut: Pair -> Text ! {} = {\n    p in Pair => {\n        return p.a - p.b\n    }\n}\n\
            turn: Angle -> Angle ! {} = {\n    a in Angle => {\n        return a + 0.5\n    }\n}\n\
            count: Natural -> Natural ! {} = {\n    n in Natural => {\n        return n - 1\n    }\n}\n";
        let made = ts(text);
        assert_eq!(
            messages(&made),
            [
                "not generated: `+` works on list and number (axiom:operators), and `p.a + p.b` is Text",
                "not generated: `-` works on number (axiom:operators), and `p.a - p.b` is Text",
            ]
        );
        holds(&made, &["return a + 0.5;", "return n - 1;"]);
        assert!(!made.text.contains("p.a - p.b;"), "{}", made.text);
    }

    #[test]
    fn a_listed_set_is_a_closed_choice_with_its_members() {
        let text = "Tone = {plain, loud, \"two words\"}\nExit = {0, 1, -2.5}\nNone = {}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "// Tone = {plain, loud, \"two words\"}",
                "export type Tone = \"plain\" | \"loud\" | \"two words\";",
                "export const toneMembers: readonly Tone[] = [\"plain\", \"loud\", \"two words\"];",
                "export type Exit = 0 | 1 | -2.5;",
                "export const exitMembers: readonly Exit[] = [0, 1, -2.5];",
                "export type None = never;",
            ],
        );
        assert!(made.notes.is_empty(), "{:?}", made.notes);
        let made = rust(text);
        holds(
            &made,
            &[
                "pub enum Tone {\n    Plain,\n    Loud,\n    TwoWords,\n}",
                "pub const ALL: [Tone; 3] = [Tone::Plain, Tone::Loud, Tone::TwoWords];",
                "pub fn as_str(self) -> &'static str {",
                "Tone::TwoWords => \"two words\",",
                "impl std::str::FromStr for Tone {",
                "\"two words\" => Ok(Tone::TwoWords),",
                "pub enum Exit {\n    N0,\n    N1,\n    Neg2_5,\n}",
                "pub fn value(self) -> f64 {",
                "Exit::Neg2_5 => -2.5,",
                "impl std::convert::TryFrom<f64> for Exit {",
                // `None` would hide the `None` of the generated code's own language.
                "pub enum None_ {}",
            ],
        );
    }

    #[test]
    fn a_set_of_numbers_is_a_number_with_a_check_of_its_ends_and_its_step() {
        let text = "Width = 10..120 by 2\nAngle = -180..180 by 0.5\nEven = Natural by 2\nFrom = 0..\nShare = 0..1\nDepth = Natural & 5..50\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export type Width = number;",
                "export function isWidth(n: number): n is Width {",
                "if (!Number.isSafeInteger(n) || n < 10 || n > 120) return false;",
                "return ((n % 2) + 2) % 2 === 0;",
                "export function isAngle(n: number): n is Angle {",
                "if (!Number.isFinite(n) || n < -180 || n > 180) return false;",
                "Math.abs(k) < 4503599627370496 && k / 10 === n",
                "((k % 5) + 5) % 5 === 0)(Math.round(n * 10));",
                "export function isEven(n: number): n is Even {",
                "if (!Number.isSafeInteger(n) || n < 0) return false;",
                "return ((n % 2) + 2) % 2 === 0;",
                "export function isFrom(n: number): n is From {",
                "return Number.isFinite(n) && n >= 0;",
                "return Number.isFinite(n) && n >= 0 && n <= 1;",
                "return Number.isInteger(n) && n >= 5 && n <= 50;",
            ],
        );
        assert!(made.notes.is_empty(), "{:?}", made.notes);
        let made = rust(text);
        holds(
            &made,
            &[
                "pub struct Width(i64);",
                "impl std::convert::TryFrom<i64> for Width {",
                "let outside = || format!(\"{n} is not in Width: 10..120 by 2\");",
                "if n < 10 || n > 120 {",
                "if !(n.rem_euclid(2) == 0) {",
                "Ok(Width(n))",
                "pub struct Angle(f64);",
                "impl std::convert::TryFrom<f64> for Angle {",
                "if !n.is_finite() || n < -180.0 || n > 180.0 {",
                "let k = (n * 10.0).round();",
                "k / 10.0 == n && (k as i64).rem_euclid(5) == 0",
                "pub struct Even(i64);",
                "if n < 0 {",
                "if !(n.rem_euclid(2) == 0) {",
                "pub struct From(f64);",
                "if !n.is_finite() || n < 0.0 {",
                "pub struct Share(f64);",
                "pub struct Depth(i64);",
                "if n < 5 || n > 50 {",
            ],
        );
    }

    #[test]
    fn a_builtin_set_is_the_number_of_the_target_and_gaps_are_a_plain_number_with_a_note() {
        let text = "Width = 10..120 by 2\nAny = Number\nWhole = Integer\nCount = Natural\nStep = Width \\ {12, 14}\nCard {\n    count: Natural\n    ratio: Number\n    offset: Integer\n}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export type Any = number;",
                "export type Whole = number;",
                "export type Count = number;",
                "export type Step = number;",
                "count: number;",
            ],
        );
        assert_eq!(
            messages(&made),
            ["Width \\ {12, 14}: numbers are missing between its ends, which bounds cannot say; generated as a plain number"]
        );
        let note = &made.notes[0];
        assert_eq!(utf16_slice(text, note.start, note.end), "Width \\ {12, 14}");
        let made = rust(text);
        holds(
            &made,
            &[
                "pub type Any = f64;",
                "pub type Whole = i64;",
                "pub type Count = u64;",
                "pub type Step = f64;",
                "pub count: u64,",
                "pub ratio: f64,",
                "pub offset: i64,",
            ],
        );
        assert_eq!(made.notes.len(), 1);
    }

    #[test]
    fn a_finer_literal_does_not_require_wider_endpoints() {
        let mut grid = crate::number_grid::NumberGrid {
            edges: 3,
            low: -4_503_599_627_370_495,
            high: 4_503_599_627_370_495,
            stride: 0,
            origin: 0,
            unit: 1,
        };
        // Neither endpoint can be multiplied by 10^30 in i128.
        let file = "Limit = -4503599627370495..4503599627370495\ntiny: Limit = 1e-30\nnegative: Limit = -1e-30\n";
        for language in ["rust", "cpp", "typescript"] {
            let output = made(file, language);
            assert!(
                output.notes.is_empty(),
                "{language}: {:?}",
                messages(&output)
            );
            holds(
                &output,
                &[
                    "0.000000000000000000000000000001",
                    "-0.000000000000000000000000000001",
                ],
            );
        }
        assert!(grid.holds(1, -30));
        assert!(grid.holds(-1, -30));
        grid.high = -1;
        assert!(!grid.holds(-99, -2));
        assert!(grid.holds(-100, -2));
        assert!(grid.holds(-101, -2));
        grid.stride = 3;
        grid.origin = 2;
        assert!(grid.holds(-100, -2));
        assert!(!grid.holds(-101, -2));
        assert!(!grid.holds(-200, -2));
    }

    /// The generated check and the checker have to agree, so the set that
    /// is read for generating is held against the checker's own answer.
    #[test]
    fn the_numbers_of_a_set_are_the_ones_the_checker_takes() {
        let sets = [
            "10..120 by 2",
            "-180..180 by 0.5",
            "Natural by 2",
            "0..",
            "..0",
            "1.. by 2",
            "0..1 by 0.05",
            "Natural & 5..50",
            "Integer by 3",
            "-1.5..1.5 by 0.25",
        ];
        let values = [
            "0", "1", "2", "3", "4", "5", "9", "10", "11", "12", "50", "51", "119", "120", "121",
            "122", "-1", "-2", "-3", "-180", "-180.5", "-179.5", "180", "180.5", "0.5", "0.25",
            "0.05", "0.1", "0.15", "0.07", "1.5", "-1.5", "1.25", "1.3", "1.75", "22.5", "-22.5",
            "22.25", "1e2", "1.20e2", "5e-1",
        ];
        for set in sets {
            let mut text = format!("Lot = {set}\n");
            for (i, value) in values.iter().enumerate() {
                text.push_str(&format!("x{i}: Lot = {value}\n"));
            }
            let analysis = analyze(vec![source(URI, &text)]);
            let doc = analysis.model(URI).unwrap();
            let (model, _) = lower::lower(&analysis, doc);
            let model::Shape::Numbers(numbers) = &model.types[0].shape else {
                panic!("{set}: {:?}", model.types[0].shape)
            };
            for (i, value) in values.iter().enumerate() {
                let d = doc
                    .declarations
                    .iter()
                    .find(|d| d.name == format!("x{i}"))
                    .unwrap();
                let refused = analysis.findings[URI].iter().any(|f| {
                    f.start == d.value.as_ref().unwrap()[0].start && f.severity == "error"
                });
                let key = crate::analysis::scalar(d.value.as_ref().unwrap())
                    .unwrap()
                    .key;
                let (m, e) = key
                    .strip_prefix("number:")
                    .unwrap()
                    .split_once('e')
                    .unwrap();
                let held = numbers.holds(m.parse().unwrap(), e.parse().unwrap());
                assert_eq!(held, !refused, "{value} in {set}: {numbers:?}");
                // A value the set holds is a constant; one it does not hold is none.
                assert_eq!(
                    model
                        .constants
                        .iter()
                        .any(|c| c.name.axiom == format!("x{i}")),
                    held,
                    "{value} in {set}"
                );
            }
        }
    }

    #[test]
    fn positional_records_use_the_same_typed_fields_as_named_records() {
        let program = |args: &str| {
            format!("Point {{\n    x: Integer\n    y: Integer = 4\n}}\nPair {{\n    a: Point\n    b: Point\n}}\nmake: Integer -> Pair ! {{}} = {{ n => Pair(Point({args}), Point(y: 5, x: n)) }}\n")
        };
        for language in ["cpp", "rust", "typescript"] {
            let named = made(&program("x: n"), language);
            let short = made(&program("n"), language);
            for result in [&named, &short] {
                assert!(
                    result.notes.is_empty(),
                    "{language}: {:?}",
                    messages(result)
                );
                assert!(result.text.contains("make("));
            }
            assert!(
                named.text.lines().skip(1).eq(short.text.lines().skip(1)),
                "{language}"
            );
            for args in ["n, 4, 5", "n, y: 4", "x: n, 4", "true", "", "x: n, x: 4"] {
                assert!(
                    !made(&program(args), language).notes.is_empty(),
                    "{language}: {args}"
                );
            }
        }
    }

    #[test]
    fn a_record_is_a_structure_with_the_values_it_gives_its_fields() {
        let text = "Tone = {plain, loud}\nSize = 1..9\nCard {\n    tone: Tone = plain\n    title: Text\n    maxWidth: Number = 1.5\n}\nPoint {\n    x: Number = 0\n    label: Text = \"origin\"\n    on: Bool = true\n}\nPair = (tone: Tone, size: Size)\nBoth = (Tone, Card)\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export interface Card {\n  tone: Tone;\n  title: string;\n  maxWidth: number;\n}",
                "export const cardDefaults: { tone: Tone; maxWidth: number } = { tone: \"plain\", maxWidth: 1.5 };",
                "export interface Point {\n  x: number;\n  label: string;\n  on: boolean;\n}",
                "export const pointDefaults: Point = { x: 0, label: \"origin\", on: true };",
                "export interface Pair {\n  tone: Tone;\n  size: Size;\n}",
                "export type Both = [Tone, Card];",
            ],
        );
        assert!(made.notes.is_empty(), "{:?}", made.notes);
        let made = rust(text);
        holds(
            &made,
            &[
                "pub struct Card {\n    pub tone: Tone,\n    pub title: String,\n    pub max_width: f64,\n}",
                "impl Card {",
                "pub fn default_tone() -> Tone {\n        Tone::Plain\n    }",
                "pub fn default_max_width() -> f64 {\n        1.5\n    }",
                "pub struct Point {\n    pub x: f64,\n    pub label: String,\n    pub on: bool,\n}",
                "impl std::default::Default for Point {",
                "x: 0.0,",
                "label: String::from(\"origin\"),",
                "on: true,",
                "pub struct Pair {\n    pub tone: Tone,\n    pub size: Size,\n}",
                "pub type Both = (Tone, Card);",
            ],
        );
        // A set that is written inside a tuple is not read: the name stays open.
        let made = ts("Tone = {plain, loud}\nPair = (tone: Tone, size: 1..9)\n");
        holds(
            &made,
            &["export type Pair = { readonly __open: \"Pair\" };"],
        );
        assert_eq!(
            messages(&made),
            ["not generated: (tone: Tone, size: 1..9) is not read as a set; kept open"]
        );
    }

    #[test]
    fn a_union_has_one_option_for_each_of_its_parts() {
        let text = "Draft\nSaved = Draft | {null}\nWidth = 10..20\nSize = Width | {auto, none}\nCard {\n    re: Draft | {null}\n}\nsize: Size = auto\nfixed: Size = 12\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export type Saved = Draft | null;",
                "export type Size = Width | \"auto\" | \"none\";",
                "re: CardRe;",
                "export type CardRe = Draft | null;",
                "export const size: Size = \"auto\";",
                "export const fixed: Size = 12;",
            ],
        );
        assert_eq!(messages(&made), ["open: Draft"]);
        let made = rust(text);
        holds(
            &made,
            &[
                "pub enum Saved {\n    Draft(Draft),\n    Null,\n}",
                "pub enum Size {\n    Width(Width),\n    Auto,\n    None_,\n}",
                "pub re: CardRe,",
                "pub enum CardRe {\n    Draft(Draft),\n    Null,\n}",
                "pub const SIZE: Size = Size::Auto;",
                "pub const FIXED: Size = Size::Width(Width(12.0));",
            ],
        );
    }

    #[test]
    fn a_list_is_a_list_and_another_applied_name_stays_open_with_a_note() {
        let text = "Tone = {plain, loud}\nOutcome = {won, lost}\nThread {\n    tones: List(Tone)\n    odds: Dist(Outcome)\n    pair: 2 of Tone\n}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "tones: Tone[];",
                "odds: ThreadOdds;",
                "pair: Tone[];",
                "export type ThreadOdds = { readonly __open: \"Thread (odds)\" };",
            ],
        );
        assert_eq!(
            messages(&made),
            [
                "not generated: Dist(Outcome) is not read as a set; kept open",
                "2 of Tone: generated as a list; that it holds 2 is not checked",
            ]
        );
        assert_eq!(
            utf16_slice(text, made.notes[0].start, made.notes[0].end),
            "Dist(Outcome)"
        );
        holds(
            &rust(text),
            &[
                "pub tones: Vec<Tone>,",
                "pub odds: ThreadOdds,",
                "pub pair: Vec<Tone>,",
                "pub struct ThreadOdds;",
            ],
        );
    }

    #[test]
    fn a_name_with_nothing_behind_it_is_open() {
        let text =
            "Receipt\nPath\neffect Bank\nCard {\n    proof: Receipt\n    from: Elsewhere\n}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "// open: Receipt. Nothing says what is behind it",
                "export type Receipt = { readonly __open: \"Receipt\" };",
                "export type Path = { readonly __open: \"Path\" };",
                "export type Elsewhere = { readonly __open: \"Elsewhere\" };",
                "export type Bank = { readonly [name: string]: (...args: never[]) => unknown };",
            ],
        );
        assert_eq!(
            messages(&made),
            [
                "open: Receipt",
                "open: Path",
                "open: Bank",
                "open: Elsewhere is not declared",
            ]
        );
        assert_eq!(
            utf16_slice(text, made.notes[0].start, made.notes[0].end),
            "Receipt"
        );
        assert_eq!(
            utf16_slice(text, made.notes[3].start, made.notes[3].end),
            "Elsewhere"
        );
        let made = rust(text);
        holds(
            &made,
            &[
                "/// open: `Receipt`. Nothing says what is behind it.",
                "pub struct Receipt;",
                "pub struct Path;",
                "pub struct Elsewhere;",
                "pub trait Bank {}",
            ],
        );
        assert_eq!(made.notes.len(), 4);
    }

    #[test]
    fn a_value_of_the_file_is_a_constant_and_a_pointer_is_followed() {
        let text = "Tone = {plain, loud}\nWidth = 10..120 by 2\nAngle = -180..180 by 0.5\ncolumns: Number = 3\naccent: Text = \"#86d9ea\"\nwide: Width = 80\nturn: Angle = -22.5\nfirst: Tone = loud\nagain: Tone = -> first\nfar: Tone = -> again\nrows: 1..12 by 1 = 3\npaws: 2 of Tone = plain + loud\nfree = 7\nword = hello\nconfig Shape {\n    gap: Number = 16\n}\npad: Number = -> Shape.gap\nspare: Tone\nwrong: Tone = quiet\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export type Rows = number;",
                "// columns: Number = 3\nexport const columns: number = 3;",
                "export const accent: string = \"#86d9ea\";",
                "export const wide: Width = 80;",
                "export const turn: Angle = -22.5;",
                "export const first: Tone = \"loud\";",
                "// again: Tone = -> first\nexport const again: Tone = \"loud\";",
                "export const far: Tone = \"loud\";",
                "export const rows: Rows = 3;",
                "export const paws: Tone[] = [\"plain\", \"loud\"];",
                "export const free: number = 7;",
                "export const word: string = \"hello\";",
                "export const gap: number = 16;",
                "export const pad: number = 16;",
            ],
        );
        assert_eq!(
            messages(&made),
            [
                "2 of Tone: generated as a list; that it holds 2 is not checked",
                "open: spare has no value",
                "not generated: the value of wrong (quiet)",
            ]
        );
        holds(
            &rust(text),
            &[
                "pub struct Rows(i64);",
                "pub const COLUMNS: f64 = 3.0;",
                "pub const ACCENT: &str = \"#86d9ea\";",
                "pub const WIDE: Width = Width(80);",
                "pub const TURN: Angle = Angle(-22.5);",
                "pub const FIRST: Tone = Tone::Loud;",
                "pub const AGAIN: Tone = Tone::Loud;",
                "pub const ROWS: Rows = Rows(3);",
                "pub const PAWS: &[Tone] = &[Tone::Plain, Tone::Loud];",
                "pub const FREE: f64 = 7.0;",
                "pub const WORD: &str = \"hello\";",
                "pub const PAD: f64 = 16.0;",
            ],
        );
    }

    const SHOP: &str = "Order = {small, large}\nResult = {shipped, refused, waiting}\nReceipt\neffect Bank\neffect Post\ncharge: Order -> Receipt | {declined} ! {Bank}\nship: (Order, Receipt) -> {shipped, waiting} ! {Post}\nprice: Order -> {cheap, dear} ! {} = {\n    small => cheap\n    large => return dear\n}\nhandle: Order -> Result ! {Bank, Post} = {\n    order in Order => match charge(order): Receipt | {declined} {\n        declined => refused\n        receipt in Receipt => match price(order): {cheap, dear} {\n            cheap => return ship(order, receipt)\n            dear => {\n                let limit = ask(receipt)\n                return waiting\n            }\n        }\n    }\n}\n";

    #[test]
    fn a_contract_without_a_body_is_a_signature_and_open() {
        let made = ts(SHOP);
        holds(
            &made,
            &[
                "export type ChargeOutput = Receipt | \"declined\";",
                "export interface Open {",
                "// open: charge: Order -> Receipt | {declined} ! {Bank}",
                "charge(input: Order, effects: { Bank: Bank }): ChargeOutput;",
                "ship(input1: Order, input2: Receipt, effects: { Post: Post }): ShipOutput;",
                "}",
            ],
        );
        let open: Vec<&str> = messages(&made)
            .into_iter()
            .filter(|m| m.starts_with("open:"))
            .collect();
        assert_eq!(
            open,
            [
                "open: Receipt",
                "open: Bank",
                "open: Post",
                "open: charge",
                "open: ship"
            ]
        );
        holds(
            &rust(SHOP),
            &[
                "pub enum ChargeOutput {\n    Receipt(Receipt),\n    Declined,\n}",
                "pub trait Open {",
                "/// open: `charge: Order -> Receipt | {declined} ! {Bank}`",
                "fn charge<E: Bank>(&self, input: Order, effects: &mut E) -> ChargeOutput;",
                "fn ship<E: Post>(&self, input1: Order, input2: Receipt, effects: &mut E) -> ShipOutput;",
                "}",
            ],
        );
    }

    #[test]
    fn a_body_is_a_switch_over_every_member_and_an_unread_step_is_kept_as_text() {
        let made = ts(SHOP);
        holds(
            &made,
            &[
                "export function price(input: Order): PriceOutput {",
                "switch (input) {",
                "case \"small\": {\n      return \"cheap\";",
                "case \"large\": {\n      return \"dear\";",
                "default:\n      return unreachable(input);",
                "export function handle(order: Order, effects: { Bank: Bank; Post: Post }, open: Open): Result {",
                "const matched1 = open.charge(order, effects);",
                "switch (matched1) {",
                "case \"declined\": {\n      return \"refused\";",
                "default: {\n      const receipt = matched1;\n      const matched2 = price(order);",
                "case \"cheap\": {\n          return open.ship(order, receipt, effects);",
                "case \"dear\": {\n          // {\n          //     let limit = ask(receipt)\n          //     return waiting\n          // }\n          throw new Error(\"not generated: ask is no function that is reached from here\");",
                "default:\n          return unreachable(matched2);",
                "function unreachable(value: never): never {",
            ],
        );
        let note = made
            .notes
            .iter()
            .find(|n| n.message.starts_with("not generated:"))
            .unwrap();
        assert_eq!(
            utf16_slice(SHOP, note.start, note.end),
            "{\n                let limit = ask(receipt)\n                return waiting\n            }"
        );
        holds(
            &rust(SHOP),
            &[
                "pub fn price(input: Order) -> PriceOutput {\n    match input {\n        Order::Small => {\n            PriceOutput::Cheap\n        }\n        Order::Large => {\n            PriceOutput::Dear\n        }\n    }\n}",
                "pub fn handle<E: Bank + Post, O: Open>(order: Order, effects: &mut E, open: &O) -> Result {",
                "match open.charge(order, &mut *effects) {",
                "ChargeOutput::Receipt(receipt) => {\n            match price(order) {",
                // What `ship` gives is a smaller set than what `handle` gives.
                "match open.ship(order, receipt.clone(), &mut *effects) { ShipOutput::Shipped => Result::Shipped, ShipOutput::Waiting => Result::Waiting }",
                "PriceOutput::Dear => {\n                    // {\n                    //     let limit = ask(receipt)\n                    //     return waiting\n                    // }\n                    todo!(\"not generated: ask is no function that is reached from here\")",
                "ChargeOutput::Declined => {\n            Result::Refused\n        }",
            ],
        );
    }

    #[test]
    fn a_member_without_a_case_is_an_open_arm_and_what_cannot_be_read_is_not_guessed() {
        let text = "Port = {hdmi, usbC, aux}\neffect Net\nprobe: Port -> {up, down} ! {Net}\nkind: Port -> {picture, sound} ! {} = {\n    hdmi => picture\n    usbC => {\n        match probe(usbC): {up, down} {\n            up => return picture\n            down => return sound\n        }\n    }\n}\nother: Port -> {picture, sound} ! {} = {\n    hdmi => video\n    usbC => return missing(usbC)\n    aux => match kind(aux): {picture, sound} {\n        picture => return sound\n        sound => return sound\n        silent => return sound\n    }\n}\nboth: (Port, Port) -> {picture, sound} ! {} = {\n    hdmi => picture\n    aux => sound\n}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export function kind(input: Port): KindOutput {",
                "case \"usbC\": {\n      // match probe(usbC): {up, down} {",
                "throw new Error(\"not generated: probe needs Net, which kind does not say after `!`\");",
                "case \"aux\": {\n      throw new Error(\"open: kind has no case for aux\");",
                "export function other(input: Port): OtherOutput {",
                "throw new Error(\"not generated: video is not bound and no member of other (Output)\");",
                "throw new Error(\"not generated: missing is no function that is reached from here\");",
                "throw new Error(\"not generated: the case `silent` names no member of kind (Output)\");",
                "export function both(input1: Port, input2: Port): BothOutput {",
                "throw new Error(\"not generated: the cases of both route more than one input\");",
            ],
        );
        let open: Vec<&str> = messages(&made)
            .into_iter()
            .filter(|m| m.contains("no case"))
            .collect();
        assert_eq!(open, ["open: kind has no case for aux"]);
        let made = rust(text);
        holds(
            &made,
            &[
                "pub fn kind(input: Port) -> KindOutput {",
                "Port::Aux => {\n            todo!(\"open: kind has no case for aux\")",
                // A body that reads none of what it is given says so in its names.
                "pub fn both(_input1: Port, _input2: Port) -> BothOutput {",
                "todo!(\"not generated: the cases of both route more than one input\")",
            ],
        );
    }

    #[test]
    fn implicit_host_avoids_only_referenced_functions() {
        let source = r#"open: Integer -> Integer ! {} = { n in Integer => n + 1 }
read: Integer -> Integer ! {}
first: Integer -> Integer ! {} = { n in Integer => read(open(n)) }
second: Integer -> Integer ! {} = { n in Integer => read(n) }
"#;
        holds(&rust(source), &["open_.read(open(n))", "open.read(n)"]);
        holds(&ts(source), &["open_.read(open(n))", "open.read(n)"]);
    }

    #[test]
    fn runtime_names_survive_user_types_and_functions() {
        let declarations = "Iterator = {first, second}\nClone = {high, low}\nIterableIterator = {a, b}\nArray: Integer -> Integer ! {} = { n in Integer => n + 1 }\n";
        let source = format!("{declarations}score: Integer -> Integer ! {{}} = {{\n    n in Integer => {{\n        let q = grid(2, 2, n)\n        var total = 0\n        for i in 1..3 {{ total = total + Array(q[0, 0]) }}\n        return total\n    }}\n}}");
        let script = ts(&source);
        assert!(script.notes.is_empty());
        for fragment in [
            "Array.from(",
            "IterableIterator<number>",
            "type IterableIterator_",
            "function Array_(",
            "Array_($read(",
        ] {
            assert!(
                script.text.contains(fragment),
                "{fragment}: {}",
                script.text
            );
        }
        let native = rust(&source);
        assert!(native.notes.is_empty());
        for fragment in [
            "enum Clone_",
            "enum Iterator_",
            "impl Iterator<Item",
            "impl<T: Clone>",
        ] {
            assert!(
                native.text.contains(fragment),
                "{fragment}: {}",
                native.text
            );
        }
    }

    #[test]
    fn names_follow_the_target_and_a_collision_is_a_note() {
        let text = "usb_port = {usbA, usbC, usb_c}\nclass = {a}\n\"Build output\"\nnamespace A {\n    kind: usb_port -> {x} ! {} = {\n        port in usb_port => x\n    }\n}\nnamespace B {\n    kind: usb_port -> {y} ! {} = {\n        enum in usb_port => y\n    }\n}\nmaxRetries: Number = 3\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "export type usb_port = \"usbA\" | \"usbC\" | \"usb_c\";",
                "export const usbPortMembers: readonly usb_port[]",
                "export type class_ = \"a\";",
                "export type BuildOutput = { readonly __open: \"Build output\" };",
                "export const maxRetries: number = 3;",
                "export function kind(port: usb_port): KindOutput {",
                "export function bKind(enum_: usb_port): BKindOutput {",
            ],
        );
        assert_eq!(
            messages(&made),
            [
                "open: Build output",
                "name collision: B.kind is generated as bKind, kind is taken",
                "name collision: B.kind (Output) is generated as BKindOutput, KindOutput is taken",
            ]
        );
        let made = rust(text);
        holds(
            &made,
            &[
                "pub enum UsbPort {\n    UsbA,\n    UsbC,\n    UsbC2,\n}",
                "pub enum Class {",
                "pub struct BuildOutput;",
                "pub const MAX_RETRIES: f64 = 3.0;",
                "pub fn kind(_port: UsbPort) -> KindOutput {",
                "pub fn b_kind(_enum_: UsbPort) -> BKindOutput {",
            ],
        );
        assert!(
            messages(&made).contains(
                &"name collision: a member of usb_port is generated as UsbC2, UsbC is taken"
            ),
            "{:?}",
            made.notes
        );
    }

    #[test]
    fn the_first_line_names_the_file_and_its_hash_and_the_same_text_gives_the_same_bytes() {
        let made = ts(SHOP);
        let first = made.text.lines().next().unwrap();
        let hash: String = crate::stamp::sha256(SHOP.as_bytes())
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        assert_eq!(
            first,
            format!("// Generated by `axiom gen` from shop.axiom (sha256:{hash}). Do not edit: change the Axiom file and generate again.")
        );
        let made = rust(SHOP);
        assert_eq!(made.text.lines().next().unwrap(), first);
        assert_eq!(
            made.text.lines().nth(1).unwrap(),
            "#![allow(dead_code, unused_parens)]"
        );
        for (language, _) in EMITTERS {
            let (a, b) = (made_twice(language), made_twice(language));
            assert_eq!(a.text, b.text);
            assert_eq!(a.notes, b.notes);
            // C++ ends with the end of its namespace.
            let end = a.text.ends_with("}\n") || a.text.ends_with("}  // namespace shop\n");
            assert!(end && !a.text.contains("\n\n\n"), "{language}");
        }
        // Another text is another hash.
        assert_ne!(ts(&format!("{SHOP}\n")).text.lines().next().unwrap(), first);
    }
    fn made_twice(language: &str) -> Generated {
        made(SHOP, language)
    }

    #[test]
    fn a_draft_and_a_text_that_does_not_read_give_nothing() {
        let analysis = analyze(vec![source(URI, "@draft\nTone = {plain}\n")]);
        assert_eq!(
            generate(&analysis, URI, "rust").unwrap_err(),
            "shop.axiom is a @draft: its contents are not checked, so nothing is generated"
        );
        let analysis = analyze(vec![source(
            URI,
            "Tone = {plain, loud}\ntone: Tone = \"quiet\"\nother: Tone = 3\n",
        )]);
        let error = generate(&analysis, URI, "typescript").unwrap_err();
        assert!(
            error.starts_with("shop.axiom does not read, so nothing is generated: ")
                && error.ends_with("(invalid-value, and 1 more)"),
            "{error}"
        );
    }

    #[test]
    fn a_type_of_another_file_is_generated_with_the_file_that_uses_it() {
        let shared = "Mode = {fast, safe}\nToken\nUnused = {a, b}\npick: Mode -> {quick, slow} ! {} = {\n    fast => quick\n    safe => slow\n}\n";
        let app = "import { Mode, Token, pick } from \"./shared.axiom\"\nimport { Gone } from \"./gone.axiom\"\nJob {\n    mode: Mode = safe\n    token: Token\n    gone: Gone\n}\nrun: Mode -> {done, late} ! {} = {\n    mode in Mode => match pick(mode): {quick, slow} {\n        quick => done\n        slow => late\n    }\n}\n";
        let analysis = analyze(vec![
            source("file:///gen/shared.axiom", shared),
            source(URI, app),
        ]);
        let made = generate(&analysis, URI, "typescript").unwrap();
        holds(
            &made,
            &[
                "export interface Job {\n  mode: Mode;\n  token: Token;\n  gone: Gone;\n}",
                "export const jobDefaults: { mode: Mode } = { mode: \"safe\" };",
                "// Mode = {fast, safe} (from shared.axiom)\nexport type Mode = \"fast\" | \"safe\";",
                "// open: Token (from shared.axiom).",
                "export type Gone = { readonly __open: \"Gone\" };",
                "const matched1 = pick(mode);",
                "// pick: Mode -> {quick, slow} ! {} (from shared.axiom)\nexport function pick(input: Mode): PickOutput {",
            ],
        );
        // What the file does not use is not generated with it.
        assert!(!made.text.contains("Unused"), "{}", made.text);
        assert_eq!(
            messages(&made),
            [
                "open: Token (in shared.axiom)",
                "open: Gone is not declared",
            ]
        );
        // A note about another file stands where this file uses it.
        assert_eq!(
            utf16_slice(app, made.notes[0].start, made.notes[0].end),
            "Job"
        );
        let made = generate(&analysis, URI, "rust").unwrap();
        holds(
            &made,
            &[
                "/// `Mode = {fast, safe}` (from shared.axiom)\n#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]\npub enum Mode {",
                "match pick(mode) {",
                "/// `pick: Mode -> {quick, slow} ! {}` (from shared.axiom)\npub fn pick(input: Mode) -> PickOutput {",
            ],
        );
    }

    #[test]
    fn type_events_preserve_order_and_stop_at_the_first_match() {
        use super::model::{TypeEvent::*, TypeRef::*, RUST_TYPES};
        let ty = Tuple(vec![
            Named(7),
            List(Box::new(Grid(Box::new(Named(3))))),
            Tuple(vec![Named(7)]),
            Tuple(vec![]),
        ]);
        let expected = [
            "(", "7", ", ", "Vec<", "Grid2", "<", "3", ">", ">", ", ", "(", "7", ",)", ", ", "(",
            ")", ")",
        ];
        for limit in 1..=expected.len() + 1 {
            let mut events = vec![];
            let found = ty.scan(true, &mut |event| {
                events.push(match event {
                    Reference(id) => id.to_string(),
                    Word(field) => field(&RUST_TYPES).to_owned(),
                    GridName => "Grid2".into(),
                    Separator => ", ".into(),
                });
                events.len() == limit
            });
            assert_eq!(events, expected[..limit.min(expected.len())]);
            assert_eq!(found, limit <= expected.len());
        }
        let mut direct = vec![];
        ty.scan(false, &mut |event| {
            if let Reference(id) = event {
                direct.push(id);
            }
            false
        });
        assert_eq!(direct, [7, 7]);
    }

    #[test]
    fn nested_type_notation_uses_allocated_names_and_singleton_delimiters() {
        use super::model::*;
        let ty = TypeRef::Tuple(vec![TypeRef::List(Box::new(TypeRef::Grid(Box::new(
            TypeRef::Named(0),
        ))))]);
        let name = |_: usize| "Entry";
        assert_eq!(
            RUST_TYPES.render(&ty, "Grid2", &name),
            "(Vec<Grid2<Entry>>,)"
        );
        assert_eq!(
            CPP_TYPES.render(&ty, "Grid", &name),
            "std::tuple<std::vector<Grid<Entry>>>"
        );
        assert_eq!(SCRIPT_TYPES.render(&ty, "Grid2", &name), "[Grid2<Entry>[]]");
        let nested = TypeRef::List(Box::new(TypeRef::Tuple(vec![
            TypeRef::Text,
            TypeRef::Integer,
        ])));
        assert_eq!(
            model::Model::default().label(&nested),
            "List((Text, Integer))"
        );
    }

    #[test]
    fn alias_expansion_stops_at_records_but_not_at_containers() {
        for target in ["rust", "cpp", "typescript"] {
            for source in [
                "Cycle = List(Cycle)\nbad: Cycle = 1\n",
                "Cycle = Grid(Cycle)\n",
                "Cycle = (Integer, Cycle)\n",
                "Cycle = List(Other)\nOther = Cycle\n",
                "Cycle = List(Other)\nOther = Grid(Cycle)\n",
            ] {
                let generated = made(source, target);
                assert!(
                    messages(&generated).contains(&"open: Cycle names itself"),
                    "{target} {source}"
                );
                if source.contains("bad:") {
                    assert!(messages(&generated)
                        .iter()
                        .any(|s| s.contains("value of bad")));
                }
            }
            let tree = made("Tree { children: List(Tree) }\n", target);
            assert!(tree.notes.is_empty());
        }
    }

    #[test]
    fn a_long_chain_preserves_the_underlying_integer() {
        for n in [32, 33, 128] {
            let mut text = (0..n - 1)
                .map(|i| format!("Link{i} = Link{}\n", i + 1))
                .collect::<String>();
            text.push_str(&format!(
                "Link{} = Integer\ninc: Link0 -> Integer ! {{}} = {{ x => x + 1 }}\n",
                n - 1
            ));
            for target in ["rust", "cpp", "typescript"] {
                let generated = made(&text, target);
                assert!(
                    generated.notes.is_empty(),
                    "{n} {target}: {:?}",
                    messages(&generated)
                );
                assert!(generated.text.contains(" + 1"));
            }
        }
    }

    #[test]
    fn a_type_that_holds_itself_is_boxed_in_rust() {
        let text = "Tree {\n    left: Tree | {null}\n    value: Number = 0\n}\nLoop = Loop\n";
        let made = rust(text);
        holds(
            &made,
            &[
                "pub struct Tree {\n    pub left: Box<TreeLeft>,\n    pub value: f64,\n}",
                "pub enum TreeLeft {\n    Tree(Box<Tree>),\n    Null,\n}",
                "pub struct Loop;",
            ],
        );
        assert_eq!(messages(&made), ["open: Loop names itself"]);
        holds(
            &ts(text),
            &[
                "export interface Tree {\n  left: TreeLeft;\n  value: number;\n}",
                "export type TreeLeft = Tree | null;",
            ],
        );
    }

    #[test]
    fn steps_one_after_the_other_are_generated_and_a_wrong_one_is_named() {
        let text = "Kind = {set, other}\nEntry {\n    path: Text\n    kind: Kind\n    within: List(Text)\n}\nPlaced {\n    path: Text\n    parent: Text\n}\nplace: List(Entry) -> List(Placed) ! {} = {\n    entries in List(Entry) => {\n        var placed: List(Placed) = []\n        for entry in entries {\n            var parent: Text = \"\"\n            if entry.kind == set and not (entry.path == \"\") {\n                parent = entry.path\n            } else {\n                let count = 1 + 2 - 3\n                parent = \"top\"\n            }\n            placed = placed + [Placed(path: entry.path, parent: parent)]\n        }\n        return placed\n    }\n}\n";
        holds(
            &ts(text),
            &[
                "export function place(entries: Entry[]): Placed[] {",
                "let placed: Placed[] = [];",
                "for (const entry of entries) {",
                "let parent: string = \"\";",
                "if (entry.kind === \"set\" && !(entry.path === \"\")) {",
                "parent = entry.path;",
                "} else {",
                "const count: number = 1 + 2 - 3;",
                "placed = [...placed, { path: entry.path, parent: parent }];",
                "return placed;",
            ],
        );
        let made = rust(text);
        holds(
            &made,
            &[
                "pub fn place(entries: Vec<Entry>) -> Vec<Placed> {",
                "let mut placed: Vec<Placed> = vec![];",
                "for entry in entries.clone() {",
                "if entry.kind == Kind::Set && !(entry.path.clone() == String::from(\"\")) {",
                // A whole number alone counts in whole numbers.
                "let count: i64 = 1 + 2 - 3;",
                "placed.push(Placed { path: entry.path.clone(), parent: parent.clone() });",
                "placed.clone()\n}",
            ],
        );
        assert!(messages(&made).is_empty(), "{:?}", messages(&made));
        // What cannot be read is named and not guessed.
        for (body, why) in [
            (
                "x = 1\n        return []",
                "x is given a value and no var binds it",
            ),
            (
                "for e in 3 {\n            return []\n        }",
                "for goes over a list, and 3 is an Integer",
            ),
            (
                "let p = Placed(path: \"a\")\n        return []",
                "parent is not given",
            ),
            ("let p = entries.nope\n        return []", "nope"),
        ] {
            let text = format!("Entry {{\n    path: Text\n}}\nPlaced {{\n    path: Text\n    parent: Text\n}}\nf: List(Entry) -> List(Placed) ! {{}} = {{\n    entries in List(Entry) => {{\n        {body}\n    }}\n}}\n");
            let made = ts(&text);
            assert!(
                messages(&made).iter().any(|m| m.contains(why)),
                "{body}: {:?}",
                messages(&made)
            );
        }
    }
    #[test]
    fn numbers_are_multiplied_and_divided_and_floor_and_round_are_built_in() {
        let text = "Part = {wide, narrow}\nBounds {\n    least: Number\n    share: Number\n}\nbounds: Part -> Bounds ! {} = {\n    part in Part => match part: Part {\n        wide => return Bounds(least: 160, share: 0.5)\n        narrow => return Bounds(least: 48, share: 0.25)\n    }\n}\nfit: Part -> Number ! {} = {\n    part in Part => {\n        let b = bounds(part)\n        return round(floor(800 * b.share) / 2 - b.least)\n    }\n}\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "return { least: 160, share: 0.5 };",
                "const b: Bounds = bounds(part);",
                "return Math.round(Math.floor(800 * b.share) / 2 - b.least);",
            ],
        );
        assert!(messages(&made).is_empty(), "{:?}", messages(&made));
        holds(
            &rust(text),
            &["f64::floor(f64::floor(800.0 * b.share) / 2.0 - b.least + 0.5)"],
        );
        // A match without the type of what it matches is named, not looped over.
        let made = ts("Part = {wide, narrow}\nf: Part -> Number ! {} = {\n    part in Part => {\n        match part {\n            wide => return 1\n            narrow => return 2\n        }\n    }\n}\n");
        assert!(
            messages(&made)
                .iter()
                .any(|m| m.contains("a match names the type of what it matches")),
            "{:?}",
            messages(&made)
        );
    }
    #[test]
    fn an_instance_is_noted_and_what_is_inside_it_is_not_generated() {
        let text = "Color = {white, black}\nCat {\n    paw: Color\n    Tail {\n        length: Number\n    }\n    describe: Cat -> Text ! {}\n}\nCat tom {\n    paw = white\n}\npet: Cat = tom\n";
        let made = ts(text);
        holds(
            &made,
            &[
                "// Cat\nexport interface Cat {\n  paw: Color;\n}",
                "// Cat.Tail\nexport interface Tail {\n  length: number;\n}",
                "describe(input: Cat): string;",
            ],
        );
        assert!(!made.text.contains("tom") && !made.text.contains("white\";\n//"));
        assert_eq!(
            messages(&made),
            [
                "open: Cat.describe",
                "not generated: tom is an instance of Cat",
                "not generated: the value of pet (tom)",
            ]
        );
    }
    #[test]
    fn numbers_on_a_grid_are_read_written_and_counted() {
        let text = "Plate {\n    size: Integer\n    omega: Number\n}\nsweep: (Plate, Grid(Number)) -> Grid(Number) ! {} = {\n    (plate, p) in (Plate, Grid(Number)) => {\n        var t = p\n        var it = 0\n        while it < 2 {\n            it = it + 1\n            for j in 1..plate.size {\n                for i in 1 + (j + it) % 2..plate.size by 2 {\n                    t[i, j] = plate.omega * sqrt(abs(-t[i - 1, j])) + max(0.5, i * 0.25) - min(j, 2) / 4\n                }\n            }\n        }\n        return t\n    }\n}\nfresh: Integer -> Grid(Bool) ! {} = {\n    n in Integer => {\n        var g = grid(n, width(grid(n, 2, 0)) + 1, false)\n        return g\n    }\n}\n";
        // `Grid(Number)` is no missing name; `Grid` alone stays free for axiom:ui.
        let analysis = analyze(vec![source(URI, text)]);
        let codes: Vec<&str> = analysis
            .findings
            .get(URI)
            .into_iter()
            .flatten()
            .map(|f| f.code.as_str())
            .collect();
        assert!(!codes.contains(&"missing-reference"), "{codes:?}");
        let made = made(text, "cpp");
        assert!(messages(&made).is_empty(), "{:?}", messages(&made));
        holds(
            &made,
            &[
                "#pragma once",
                "namespace shop {",
                "template <typename T>\nstruct Grid {",
                "struct Plate {\n  std::int64_t size{};\n  double omega{};",
                "inline Grid<double> sweep(const Plate& plate, const Grid<double>& p) {",
                "Grid<double> t = p;",
                "std::int64_t it = 0;",
                "while (it < 2) {",
                "for ([[maybe_unused]] const auto j : AxiomRange{1, plate.size, 1}) {",
                "for ([[maybe_unused]] const auto i : AxiomRange{1 + ([](std::pair<std::int64_t, std::int64_t> xy)",
                "})({(j + it), 2}), plate.size, 2}) {",
                "t.put(i, j, plate.omega * std::sqrt(std::abs(-(t.at(i - 1, j)))) + std::max<double>(0.5, static_cast<double>(i) * 0.25) - std::min<double>(static_cast<double>(j), 2.0) / 4.0);",
                "return t;",
                "Grid<bool> g = Grid<bool>(n, (Grid<std::int64_t>(n, 2, 0)).width + 1, false);",
                "}  // namespace shop",
            ],
        );
        holds(
            &rust(text),
            &[
                "let mut t: Grid<f64> = p.clone();",
                "for i in __ax_range(1 + i64::rem_euclid((j + it), 2), plate.size, 2) {",
                "t.put(i, j, ",
                "let mut g: Grid<bool> = Grid::<bool>::bounded(n, (Grid::<i64>::bounded(n, 2, 0)).width + 1, false);",
                "pub struct Grid<T> {",
                "fn bounded(width: i64, height: i64, value: T) -> Self {",
            ],
        );
        holds(
            &ts(text),
            &[
                "export interface Grid<T> { width: number; height: number; cells: T[] }",
                "let t: Grid<number> = gridCopy(p);",
                "for (const i of $range(1 + ((a: number, b: number) =>",
                "})((j + it), 2), plate.size, 2)) {",
            ],
        );
    }

    #[test]
    fn short_arguments_keep_choices_and_utf8_indices_distinct() {
        let text = r#"One = {only}
choose: One -> Integer ! {} = { only => 7 }
lengthOf: Text -> Integer ! {} = { word => count(word) }
octet: (Text, Integer) -> Integer ! {} = { (word, i) => byteAt(word, i) }
signed: Integer -> Integer ! {} = { n => { var result = -1; if n > 0 { result = n }; return result } }
"#;
        for language in ["rust", "cpp", "typescript"] {
            let output = made(text, language);
            assert!(
                messages(&output).is_empty(),
                "{language}: {:?}",
                messages(&output)
            );
            assert!(!output.text.contains("not generated"));
        }
        holds(
            &rust(text),
            &["One::Only =>", "word: String", "word).as_bytes().get("],
        );
        holds(
            &ts(text),
            &[
                "new TextEncoder().encode(word).length",
                "let result: number = -1;",
            ],
        );
        for label in ["(x,)", "(x, x)", "(x y)", "x", "(x, y, z)"] {
            let bad = format!("f: (Text, Integer) -> Integer ! {{}} = {{ {label} => 1 }}");
            assert!(!messages(&made(&bad, "rust")).is_empty(), "{label}");
        }
    }

    #[test]
    fn a_wrong_step_on_numbers_is_named() {
        let note = |body: &str| {
            let text = format!("f: Grid(Number) -> Number ! {{}} = {{\n    p in Grid(Number) => {{\n        {body}\n    }}\n}}\n");
            messages(&made(&text, "cpp")).join(" | ")
        };
        assert!(note("return p[1]").contains("a cell is named by a column and a row"));
        assert!(note("return p[1, 2] % 2").contains("`%` takes two whole numbers"));
        assert!(
            note("p[1, 1] = 2\n        return 0").contains("p is given a value"),
            "{}",
            note("p[1, 1] = 2\n        return 0")
        );
        assert!(note("let n = 2\n        return n[0, 0]").contains("no grid"));
        assert!(note("return sqrt(p)").contains("Grid(Number) is given where Number is asked for"));
        // `each`: what a round may touch outside it.
        let each = |inside: &str| {
            note(&format!(
                "var q = p\n        var s = 0.0\n        each j in 1..3 {{\n            {inside}\n        }}\n        return s"
            ))
        };
        assert!(each("s = s + q[1, j]").contains("only `s = max(s, …)` or `min` can fold them"));
        assert!(each("q[1, 2] = 0.0").contains("one index must be `j`"));
        assert!(each("return 1.0").contains("`return` cannot leave the rounds of `each j`"));
        assert!(
            each("each i in 1..2 {\n                q[i, j] = 0.0\n            }")
                .contains("make the inner one a `for`")
        );
        assert!(
            each("s = max(s, q[1, j])\n            q[0, j] = s").contains("read it after the loop")
        );
        assert!(
            each("s = max(s, 1.0)\n            s = min(s, 2.0)").contains("both `max` and `min`")
        );
        assert!(
            note("each x in [1, 2] {\n            pass\n        }\n        return 0")
                .contains("no range")
        );
        assert!(
            each("let r = q[1, j] * 2.0\n            q[2, j] = r\n            s = max(s, r)")
                .is_empty()
        );
        assert!(each("q[j, 1] = 0.0\n            q[1, j] = 0.0").contains("by row and by column"));
        // A function the rounds call must not run an `each` of its own.
        let text = "inner: Grid(Number) -> Number ! {} = {\n    p in Grid(Number) => {\n        var m = 0.0\n        each j in 1..2 {\n            m = max(m, p[1, j])\n        }\n        return m\n    }\n}\nouter: Grid(Number) -> Number ! {} = {\n    p in Grid(Number) => {\n        var m = 0.0\n        each j in 1..2 {\n            m = max(m, inner(p))\n        }\n        return m\n    }\n}\n";
        assert!(messages(&made(text, "cpp")).join(" | ").contains(
            "the rounds of `each j` in outer call inner, which runs an `each` of its own"
        ));
    }

    #[test]
    fn checkerboard_requires_a_round_invariant_write_colour() {
        let source = include_str!("../../../examples/checkerboard.ax");
        for (offset, stride, parallel) in [
            ("a + b + j", "2", true),
            ("a - b + j", "2", true),
            ("2 * a + j", "2", true),
            ("a * a + j", "2", true),
            ("a * b + j", "2", false),
            ("a + b + j", "3", false),
            ("a + b", "2", false),
        ] {
            let text = source
                .replace("a + b + j", offset)
                .replace("by 2", &format!("by {stride}"));
            let output = made(&text, "cpp");
            assert!(messages(&output).is_empty(), "{:?}", messages(&output));
            assert_eq!(
                output.text.contains("#pragma omp parallel for"),
                parallel,
                "{text}"
            );
        }
    }

    #[test]
    fn the_rounds_of_each_run_at_once_in_cpp_and_one_after_the_other_elsewhere() {
        let text = "spread: Grid(Number) -> Number ! {} = {\n    p in Grid(Number) => {\n        var q = p\n        var most = 0.0\n        var least = 9.0\n        each j in 1..height(q) - 2 {\n            for i in 1..width(q) - 2 {\n                q[i, j] = 2.0 * p[i, j]\n                most = max(most, q[i, j])\n            }\n            least = min(least, q[1, j])\n        }\n        return most - least\n    }\n}\n";
        let made = made(text, "cpp");
        assert!(messages(&made).is_empty(), "{:?}", messages(&made));
        holds(
            &made,
            &[
                "#if defined(AXIOM_MPI)\n#include <mpi.h>\n#endif",
                "using Cell = std::conditional_t<std::is_same_v<T, bool>, unsigned char, T>;",
                "inline Rounds rounds_of(std::int64_t count) {",
                "void share([[maybe_unused]] Grid<T>& g,",
                "const std::int64_t each_to = (q).height - 2;",
                "const axiom_each::Rounds each_mine = axiom_each::rounds_of(each_count);\n#if defined(_OPENMP)\n#pragma omp parallel for schedule(static) reduction(max: most) reduction(min: least)\n#endif\n    for (std::int64_t each_k = each_mine.first; each_k < each_mine.last; ++each_k) {\n      [[maybe_unused]] const std::int64_t j = axiom_each::axiom::roundValue(each_from, each_step, each_k);",
                "#if defined(AXIOM_MPI)\n    axiom_each::share(q, true, each_from, each_step, each_count);\n    MPI_Allreduce(MPI_IN_PLACE, &most, 1, MPI_DOUBLE, MPI_MAX, MPI_COMM_WORLD);\n    MPI_Allreduce(MPI_IN_PLACE, &least, 1, MPI_DOUBLE, MPI_MIN, MPI_COMM_WORLD);\n#endif",
            ],
        );
        holds(
            &rust(text),
            &["for j in __ax_range(1, (q).height - 2, 1) {"],
        );
        holds(
            &ts(text),
            &["for (const j of $range(1, (q).height - 2, 1)) {"],
        );
    }
}
