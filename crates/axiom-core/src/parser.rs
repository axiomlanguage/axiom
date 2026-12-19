use crate::{
    foreign,
    model::*,
    syntax::{tokenize_in, utf16_len, Notation},
};
pub const BUILTIN_NAMES: &[&str] = include!(concat!(env!("OUT_DIR"), "/builtin_names.rs"));

pub(crate) fn builtin_family(s: &str) -> Option<crate::domain_reader::BuiltinSet> {
    let index = BUILTIN_NAMES.iter().position(|name| *name == s)?;
    Some(crate::domain_reader::domain_builtin(index as i64 + 1))
}
pub(crate) fn set_symbol(s: &str) -> Option<i64> {
    if s.len() != 3 {
        return None;
    }
    let code = crate::declaration_shapes::set_symbol(s.chars().next()? as i64);
    (code != 0).then_some(code)
}

pub fn is_builtin(s: &str) -> bool {
    BUILTIN_NAMES.contains(&s)
}
/// The code of the finding at a `type` that stands in front of a name.
pub const TYPE_WORD: &str = "type-word";
/// The kinds of declaration that are one state of a type: an instance, the
/// state that is (`now Type`) and a state to reach (`target Type name`).
pub fn instance_kind(kind: &str) -> bool {
    ["instance", "target", "now"].contains(&kind)
}
mod shapes;
pub(crate) use shapes::{contract_parts, label_parts_end};

/// The text of a `doc`: in quotes, or written `markdown"…"`. A `doc` is
/// Markdown either way (docs/sketch/53-languages.axiom).
pub(crate) fn doc_text(t: &Token) -> bool {
    t.kind == "string"
        || t.kind == "foreign" && foreign::parts(t).is_some_and(|(tag, _)| tag == "markdown")
}
fn empty(source: Source) -> DocumentModel {
    DocumentModel {
        source,
        declarations: vec![],
        references: vec![],
        findings: vec![],
        tokens: vec![],
        comments: vec![],
        regions: vec![],
        imports: vec![],
        document: None,
        draft: None,
    }
}
pub fn document_module(source: Source, format: &str) -> DocumentModel {
    let end = utf16_len(&source.text);
    let mut m = empty(source);
    m.regions.push(ScopeRegion {
        start: 0,
        end,
        scope: vec![],
    });
    m.document = Some(DocumentFormat {
        format: format.into(),
    });
    m
}
pub fn parse_source(source: Source) -> DocumentModel {
    parse_source_in(source, &Notation::default())
}
pub fn parse(source: Source) -> DocumentModel {
    parse_mode(source, false, &Notation::default())
}
pub fn parse_source_in(source: Source, notation: &Notation) -> DocumentModel {
    read_module(source, false, notation)
}
pub fn parse_source_strict_in(source: Source, notation: &Notation) -> DocumentModel {
    read_module(source, true, notation)
}
pub fn parse_source_strict(source: Source) -> DocumentModel {
    parse_source_strict_in(source, &Notation::default())
}

// Documents and renderers never enter the language parser, even in
// strict mode or when the folder selects a personal notation.
fn read_module(source: Source, strict: bool, notation: &Notation) -> DocumentModel {
    match crate::imports::document_format(&source.uri) {
        Some(format) => document_module(source, format),
        None => parse_mode(source, strict, notation),
    }
}
fn parse_mode(source: Source, strict: bool, notation: &Notation) -> DocumentModel {
    if crate::syntax::is_draft(&source.text, false) {
        let mut m = empty(source);
        m.draft = Some(true);
        return m;
    }
    let lex = tokenize_in(&source.text, notation);
    let mut model = empty(source);
    model.tokens = lex.tokens;
    model.findings = lex.findings;
    model
        .findings
        .extend(model.tokens.iter().filter_map(foreign::check));
    model.comments = lex.comments;
    shapes::read(model, lex.pairs, strict)
}
/// Whether `d` is a part written without a name, `Divider` alone on a line
/// inside a structure: its name is the word of its set and a number, which
/// nothing says (`render::said`).
pub fn unnamed(d: &Declaration) -> bool {
    instance_kind(&d.kind)
        && matches!(d.annotation.as_deref(), Some([of]) if of.start == d.start && of.end == d.end && of.text != d.name)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn source(text: &str) -> Source {
        Source {
            uri: "file:///test.axiom".into(),
            text: text.into(),
            group: None,
        }
    }
    fn strict_codes(text: &str) -> Vec<String> {
        let mut s = source(text);
        s.uri = "file:///test.axiom".into();
        parse_source_strict(s)
            .findings
            .into_iter()
            .map(|f| f.code)
            .collect()
    }
    #[test]
    fn strict_subset_accepts_blocks_sets_fields_and_contracts() {
        for text in [
            "namespace N { module M { service S { config { a = 1 } } } }",
            "Path\neffect Files",
            "Exit = {0, 1, 2}\nEmpty = {}\nNone = ∅",
            "Both = (A | B.C) & {x, \"y\", -1,} \\ D",
            "x: A | {1} = 1\ny: Text\nz = -2",
            "f: A -> B ! {E, F.G}\ng: A | B -> {1} ! {}",
            "Paws = 2 of Color\nTrio = 3 of {a, b}\npaws: 2 of Color = white + black\nf: 2 of Color -> B ! {}",
        ] {
            assert_eq!(strict_codes(text), Vec::<String>::new(), "{text}");
        }
    }
    #[test]
    fn a_retired_request_to_show_is_known_and_another_decorator_is_not() {
        let text = "Colour\n@show\na: Colour\nproject P {\n    @show Cards\n    b: Colour\n}";
        assert_eq!(strict_codes(text), ["retired-show", "retired-show"]);
        for text in ["@later\na: A", "@ show\na: A", "@shown\na: A"] {
            assert_eq!(strict_codes(text), ["unverified-syntax"], "{text}");
        }
    }
    #[test]
    fn a_line_that_asked_to_show_is_retired() {
        assert_eq!(strict_codes("show(Palette.accent)"), ["retired-show"]);
        assert_eq!(strict_codes("show Angle = Dial"), ["retired-show"]);
        assert_eq!(
            strict_codes("show Palette.Angle = Cards.Round"),
            ["retired-show"]
        );
        assert_eq!(
            strict_codes("show Angle = Dial Cards"),
            ["unverified-syntax"]
        );
        assert_eq!(strict_codes("show(a, Cards.b)"), ["retired-show"]);
        assert_eq!(strict_codes("show(a, b, c)"), ["unverified-syntax"]);
        assert_eq!(strict_codes("show(a,)"), ["unverified-syntax"]);
        assert_eq!(strict_codes("show(a) = a"), ["unverified-function-body"]);
    }

    #[test]
    fn a_set_made_of_sets_is_written_with_round_brackets() {
        let text = "Many = Set<Order>\nall: List<Order> -> Set<Invoice> ! {}\nok: List(Order) -> Set(Invoice) ! {}\nThing {\n    items: List<Bubble | Card>\n}\nless: Natural -> Bool ! {} = {\n    n in Natural => {\n        return n < 3\n    }\n}\n";
        let model = parse(Source {
            uri: "file:///w/a.axiom".into(),
            text: text.into(),
            group: None,
        });
        let angled: Vec<_> = model
            .findings
            .iter()
            .filter(|f| f.code == "angle-brackets")
            .map(|f| {
                (
                    &text[f.start..f.end],
                    f.severity.as_str(),
                    f.message.as_str(),
                )
            })
            .collect();
        assert_eq!(
            angled,
            [
                ("Set<Order>", "error", "Axiom writes a set made of sets with round brackets: Set(Order), not Set<Order>."),
                ("List<Order>", "error", "Axiom writes a set made of sets with round brackets: List(Order), not List<Order>."),
                ("Set<Invoice>", "error", "Axiom writes a set made of sets with round brackets: Set(Invoice), not Set<Invoice>."),
                ("List<Bubble | Card>", "error", "Axiom writes a set made of sets with round brackets: List(Bubble | Card), not List<Bubble | Card>."),
            ]
        );
    }

    #[test]
    fn strict_subset_still_reports_other_shapes() {
        for (text, code) in [
            ("A = 1 + 2", "unverified-expression"),
            ("effect E = {a}", "unverified-declaration"),
            ("const C = 1", "unverified-declaration"),
            ("A = {a, {b}}", "unverified-expression"),
            ("A = {a b}", "unverified-expression"),
            ("A = B |", "unverified-expression"),
            ("A = (B", "unverified-expression"),
            ("x: A = {1}", "unverified-expression"),
            ("x: A + B = 1", "unverified-expression"),
            ("x: A = f(1)", "unverified-expression"),
            ("f: A -> B = body", "unverified-expression"),
            ("f: A -> B -> C", "unverified-expression"),
            ("f: A -> B ! E", "unverified-expression"),
            ("f: A -> B ! {E,}", "unverified-expression"),
            ("f: A -> B ! {{E}}", "unverified-expression"),
            ("f: ! {E} -> B", "unverified-expression"),
            ("f: -> B", "unverified-expression"),
            ("A = 2 of", "unverified-expression"),
            ("A = 2 Color", "unverified-expression"),
            ("x: 2 of A = a +", "unverified-expression"),
            ("x = a + b", "unverified-expression"),
        ] {
            assert!(
                strict_codes(text).iter().any(|c| c == code),
                "{text}: {:?}",
                strict_codes(text)
            );
        }
    }
    #[test]
    fn the_word_of_after_a_number_is_no_reference() {
        let m = parse(source("Paws = 2 of Color\nf: 2 of Color -> B ! {}\n"));
        let names: Vec<_> = m.references.iter().map(|r| r.path.join(".")).collect();
        assert_eq!(names, ["Color", "Color", "B"]);
    }
    fn declared(text: &str) -> Vec<(String, String)> {
        parse(source(text))
            .declarations
            .iter()
            .map(|d| (d.path.join("."), d.kind.clone()))
            .collect()
    }
    fn pairs(expected: &[(&str, &str)]) -> Vec<(String, String)> {
        expected
            .iter()
            .map(|(path, kind)| (path.to_string(), kind.to_string()))
            .collect()
    }
    #[test]
    fn a_name_alone_is_a_type() {
        assert_eq!(
            declared("Path\n\"Odd name\"\nnamespace N {\n    Inner\n}\n"),
            pairs(&[
                ("Path", "set"),
                ("Odd name", "set"),
                ("N", "namespace"),
                ("N.Inner", "set")
            ])
        );
    }
    #[test]
    fn a_name_with_a_block_is_a_type_that_holds_fields_and_types() {
        let text =
            "Cat {\n    paw: Color\n    Tail {\n        length: Number\n    }\n}\ntail: Cat.Tail\n";
        assert_eq!(
            declared(text),
            pairs(&[
                ("Cat", "set"),
                ("Cat.paw", "value"),
                ("Cat.Tail", "set"),
                ("Cat.Tail.length", "value"),
                ("tail", "value"),
            ])
        );
        // With `type` in front, which is read past, it is the same block.
        assert_eq!(
            declared("type Cat {\n    paw: Color\n}\n"),
            pairs(&[("Cat", "set"), ("Cat.paw", "value")])
        );
    }
    #[test]
    fn a_type_followed_by_a_name_is_an_instance() {
        let text = "Cat tom\nCat felix {\n    paw = white\n}\nCat \"Mr Whiskers\"\n\"Odd name\" odd\nLook.Cat far\nNumber length\n";
        let m = parse(source(text));
        let found: Vec<_> = m
            .declarations
            .iter()
            .map(|d| {
                let of: Vec<_> = d
                    .annotation
                    .iter()
                    .flatten()
                    .map(|t| t.text.as_str())
                    .collect();
                (d.path.join("."), d.kind.as_str(), of.concat())
            })
            .collect();
        assert_eq!(
            found,
            [
                ("tom".to_string(), "instance", "Cat".to_string()),
                ("felix".to_string(), "instance", "Cat".to_string()),
                ("felix.paw".to_string(), "value", String::new()),
                ("Mr Whiskers".to_string(), "instance", "Cat".to_string()),
                ("odd".to_string(), "instance", "\"Odd name\"".to_string()),
                ("far".to_string(), "instance", "Look.Cat".to_string()),
                ("length".to_string(), "instance", "Number".to_string()),
            ]
        );
        // Each instance refers to its type, so a type that is missing shows;
        // a builtin set needs no reference.
        let types: Vec<_> = m.references.iter().map(|r| r.path.join(".")).collect();
        assert_eq!(
            types,
            ["Cat", "Cat", "white", "Cat", "Odd name", "Look.Cat"]
        );
    }
    #[test]
    fn a_set_alone_on_a_line_inside_a_structure_is_a_part_without_a_name() {
        // `Divider` is imported, `Mark` is declared at the top: inside the
        // structure each alone on a line is a part, told from the next of
        // its set by a number. `Other` is known nowhere and stays a set,
        // and so does a name alone inside a set.
        let text = "import { Column, Divider } from \"axiom:ui\"\nMark {\n    Inner\n}\nColumn Page {\n    Divider\n    Mark {\n        Divider\n    }\n    Divider\n    Divider Rule\n    Other\n}\n";
        let m = parse(source(text));
        let found: Vec<_> = m
            .declarations
            .iter()
            .map(|d| (d.path.join("."), d.kind.as_str(), unnamed(d)))
            .collect();
        assert_eq!(
            found,
            [
                ("Mark".to_string(), "set", false),
                ("Mark.Inner".to_string(), "set", false),
                ("Page".to_string(), "instance", false),
                ("Page.Divider 1".to_string(), "instance", true),
                ("Page.Mark 1".to_string(), "instance", true),
                ("Page.Mark 1.Divider 1".to_string(), "instance", true),
                ("Page.Divider 2".to_string(), "instance", true),
                ("Page.Rule".to_string(), "instance", false),
                ("Page.Other".to_string(), "set", false),
            ]
        );
        // The part is one of the set its word names, and refers to it.
        let second = &m.declarations[6];
        assert_eq!(
            second.annotation.as_deref().map(|a| a[0].text.as_str()),
            Some("Divider")
        );
        assert_eq!(&text[second.start..second.end], "Divider");
        let types: Vec<_> = m.references.iter().map(|r| r.path.join(".")).collect();
        assert_eq!(
            types,
            ["Column", "Divider", "Mark", "Divider", "Divider", "Divider"]
        );
    }
    #[test]
    fn a_comma_ends_a_field_like_a_line_break() {
        let text = "Cat {\n    name: Text, color: Color\n    describe: Cat -> Text ! {}\n}\nCat tom {\n    name = \"Leo\", color = black\n}\n";
        assert_eq!(
            declared(text),
            pairs(&[
                ("Cat", "set"),
                ("Cat.name", "value"),
                ("Cat.color", "value"),
                ("Cat.describe", "function"),
                ("tom", "instance"),
                ("tom.name", "value"),
                ("tom.color", "value"),
            ])
        );
        assert_eq!(strict_codes(text), Vec::<String>::new());
        // Inside a set, a contract and a function body a comma is what it was.
        let other = "Color = {white, black}\nf: Color -> Color ! {A, B} = {\n    white, black => white\n}\n";
        assert_eq!(
            declared(other),
            pairs(&[("Color", "value"), ("f", "function")])
        );
    }
    #[test]
    fn an_instance_can_say_that_it_is_now_or_a_target() {
        let text = "Editor {\n    find: Text\n}\nnow Editor {\n    find = \"a\"\n}\nnow Editor today\ntarget Editor Shipped {\n    Editor Part\n    target Look.Editor \"Far part\"\n}\n";
        let m = parse(source(text));
        let found: Vec<_> = m
            .declarations
            .iter()
            .filter(|d| instance_kind(&d.kind))
            .map(|d| {
                let of: String = d
                    .annotation
                    .iter()
                    .flatten()
                    .map(|t| t.text.as_str())
                    .collect();
                (d.path.join("."), d.kind.as_str(), of)
            })
            .collect();
        assert_eq!(
            found,
            [
                ("now".to_string(), "now", "Editor".to_string()),
                ("today".to_string(), "now", "Editor".to_string()),
                ("Shipped".to_string(), "target", "Editor".to_string()),
                ("Shipped.Part".to_string(), "instance", "Editor".to_string()),
                (
                    "Shipped.Far part".to_string(),
                    "target",
                    "Look.Editor".to_string()
                ),
            ]
        );
        assert_eq!(
            strict_codes(text)
                .iter()
                .filter(|c| c.starts_with("unverified"))
                .count(),
            0
        );
        // The two words stay names wherever these shapes are not written.
        assert_eq!(
            declared("target: Text\nnow = 1\ntarget {\n    now\n}\ntarget Editor\nconfig C {\n    target = 2\n}\n"),
            pairs(&[
                ("target", "value"),
                ("now", "value"),
                ("target", "set"),
                ("target.now", "set"),
                ("Editor", "instance"),
                ("C", "config"),
                ("C.target", "value"),
            ])
        );
    }
    #[test]
    fn a_value_can_be_named_in_quotes() {
        let text = "Words\nWords escape {\n    \"&\" = \"&amp;\", \"<\" = \"&lt;\"\n}\n\"two words\" = 1\n";
        assert_eq!(
            declared(text),
            pairs(&[
                ("Words", "set"),
                ("escape", "instance"),
                ("escape.&", "value"),
                ("escape.<", "value"),
                ("two words", "value"),
            ])
        );
        assert_eq!(strict_codes(text), Vec::<String>::new());
        // Also with a colon, as a field of a type (`"font-size": Text`,
        // lib/css.axiom); only at the start of a statement: the label of a
        // case and an empty name declare nothing.
        assert_eq!(
            declared("\"a\": Text\n\"\" = 1\n"),
            pairs(&[("a", "value")])
        );
        let cased = declared("f: Text -> Text ! {} = {\n    \"a\" => \"b\"\n}\n");
        assert!(
            cased.iter().all(|(path, _)| path != "a" && path != "f.a"),
            "{cased:?}"
        );
    }
    #[test]
    fn a_keyword_takes_a_quoted_name() {
        assert_eq!(
            declared("project \"My app\" {\n    component \"Web site\"\n}\ntype \"Odd name\"\n"),
            pairs(&[
                ("My app", "project"),
                ("My app.Web site", "component"),
                ("Odd name", "set")
            ])
        );
    }
    #[test]
    fn words_of_the_language_and_bodies_declare_nothing() {
        // A builtin set or a word that opens a statement is not a type of its own.
        for text in ["Text\n", "Number\n", "return\n", "match x\n", "true\n"] {
            assert_eq!(declared(text), pairs(&[]), "{text}");
        }
        // Inside a function a line is a step, not a declaration.
        let body = declared("f: Kind -> Kind ! {} = {\n    Cat tom\n    lone\n}\ng(x) = {\n    Cat tom\n    lone\n}\n");
        assert!(
            body.iter()
                .all(|(_, kind)| ["function", "parameter"].contains(&kind.as_str())),
            "{body:?}"
        );
        assert_eq!(body[0], ("f".to_string(), "function".to_string()));
    }
    #[test]
    fn strict_subset_accepts_types_and_instances_without_a_keyword() {
        for text in [
            "Path",
            "\"Odd name\"",
            "Cat {\n    paw: Text\n    Tail {\n        length: Number\n    }\n}",
            "Cat\nCat tom\nCat \"Mr Whiskers\" {\n    paw = \"white\"\n}",
            "Number length",
        ] {
            assert_eq!(strict_codes(text), Vec::<String>::new(), "{text}");
        }
    }
    #[test]
    fn type_in_front_of_a_name_is_named_and_read_past() {
        // The word says nothing, so the line declares what it declares without it.
        for (with, without) in [
            ("type Path", "Path"),
            ("type \"Odd name\"", "\"Odd name\""),
            ("type Cat {\n    paw: Text\n}", "Cat {\n    paw: Text\n}"),
            ("type Exit = {0, 1, 2}", "Exit = {0, 1, 2}"),
            (
                "namespace N {\n    type Inner\n}",
                "namespace N {\n    Inner\n}",
            ),
        ] {
            assert_eq!(strict_codes(with), [TYPE_WORD], "{with}");
            assert_eq!(declared(with), declared(without), "{with}");
        }
        let model = parse_source_strict(source("type Path"));
        let word = &model.findings[0];
        assert_eq!(
            (word.start, word.end, word.severity.as_str()),
            (0, 4, "warning")
        );
        // A field, a member or a value may still be called `type`.
        for text in [
            "type: Text",
            "type = 1",
            "Kind = {type, other}",
            "Cat {\n    type: Text\n}",
        ] {
            assert!(!strict_codes(text).iter().any(|c| c == TYPE_WORD), "{text}");
        }
        for text in ["Cat tom felix", "Cat tom = 1", "Cat { } tail", "a.b"] {
            assert!(
                strict_codes(text)
                    .iter()
                    .any(|c| c.starts_with("unverified")),
                "{text}: {:?}",
                strict_codes(text)
            );
        }
    }
    #[test]
    fn draft_opaque() {
        let m = parse(source("@draft\n ] \""));
        assert_eq!(m.draft, Some(true));
        assert!(m.findings.is_empty());
    }
    #[test]
    fn astral_and_scopes() {
        let m = parse(source("namespace 𐐀 {\n x: Text\n doc \"😀 $x\"\n}"));
        assert_eq!(m.declarations[0].end - m.declarations[0].start, 2);
        assert_eq!(m.references[0].scope, vec!["𐐀"]);
        assert_eq!(m.references[0].end - m.references[0].start, 1);
    }
    #[test]
    fn markdown_opaque() {
        let mut s = source("]");
        s.uri = "file:///test.md".into();
        assert!(parse_source(s).findings.is_empty());
    }
    #[test]
    fn incomplete_random_input_remains_bounded() {
        let parts = [
            "type", "𐐀", "{", "}", "(", ")", "[", "]", "=", ":", "!", "\n", "import", "doc",
            "todo", "😀", "\"", "/*", "*/", " ",
        ];
        let mut state = 12345u32;
        for _ in 0..300 {
            let mut text = String::new();
            for _ in 0..80 {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                text.push_str(parts[(state as usize) % parts.len()]);
            }
            let model = parse(source(&text));
            let len = utf16_len(&text);
            assert!(model
                .tokens
                .iter()
                .all(|t| t.start <= t.end && t.end <= len));
            assert!(model
                .references
                .iter()
                .all(|r| r.start <= r.end && r.end <= len));
        }
    }
    #[test]
    fn nested_regions_have_informational_limit() {
        let text = format!("{}{}", "namespace N {".repeat(180), "}".repeat(180));
        let model = parse(source(&text));
        assert!(model
            .findings
            .iter()
            .any(|f| f.code == "analysis-limit" && f.severity == "information"));
    }
}
