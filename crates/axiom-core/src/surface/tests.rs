use super::*;
use std::path::{Path, PathBuf};

/// Every law of docs/surfaces.md for one text that reads in braces.
fn laws(text: &str) -> Option<Tree> {
    let parsed = parse_braces(text).ok()?;
    let formatted = format_source(text).expect("a text that reads also formats");
    // The stored text is what `axiom fmt` writes, and it is already formatted.
    assert_eq!(parsed.stored, formatted, "stored form of {text:?}");
    assert_eq!(print_braces(&parsed.tree), formatted);
    assert_eq!(format_source(&parsed.stored).unwrap(), parsed.stored);
    for surface in [Surface::Braces, Surface::Lines, Surface::Indent] {
        let printed = print(surface, &parsed.tree);
        let again = parse(surface, &printed).unwrap_or_else(|e| {
            panic!(
                "{} of {text:?} does not read back: {e}\n{printed}",
                surface.name()
            )
        });
        assert_eq!(
            again.tree,
            parsed.tree,
            "{} round trip of {text:?}\n{printed}",
            surface.name()
        );
        // To the surface and back gives the bytes of `axiom fmt`.
        assert_eq!(
            again.stored,
            formatted,
            "{} bytes of {text:?}",
            surface.name()
        );
        assert_eq!(print(surface, &again.tree), printed);
        if surface != Surface::Braces {
            let (text, map) = show(surface, &parsed);
            assert_eq!(text, printed);
            assert_eq!(map, again.map, "direct map for {surface:?} of {text:.150}");
        }
        // Every stored line that is not blank and not a closing brace is shown somewhere.
        let shown: Vec<&str> = printed.split('\n').collect();
        for (n, (line, place)) in again.stored.split('\n').zip(&again.map).enumerate() {
            let content = line.trim_start_matches([' ', '\t']);
            if content.is_empty() || content == "}" {
                continue;
            }
            let place = place
                .as_ref()
                .unwrap_or_else(|| panic!("stored line {n} of {text:?} has no place"));
            let target: String = shown[place.line]
                .encode_utf16()
                .skip(place.shown_indent)
                .map(|u| char::from_u32(u as u32).unwrap_or('?'))
                .collect::<String>();
            let expected: String = line
                .encode_utf16()
                .skip(place.stored_indent)
                .map(|u| char::from_u32(u as u32).unwrap_or('?'))
                .collect::<String>();
            if !(place.stored_indent == 0 && place.shown_indent == 0 && line.starts_with(' ')) {
                assert!(
                    target.starts_with(expected.trim_end_matches(" {")),
                    "line {n} of {text:?} maps to {target:?}, expected {expected:?}"
                );
            }
        }
    }
    Some(parsed.tree)
}

#[test]
fn a_bad_cursor_never_emits_a_partial_document() {
    for (suffix, code) in [
        ("at missing.", "cursor"),
        ("at missing.#0", "cursor"),
        ("at #001.missing", "cursor-target"),
        ("at A.B // comment", "cursor"),
    ] {
        let text = format!("A\nat A\nB\nat A.B\nx\n{suffix}\n");
        let lexed = tokenize(&text);
        let lines = physical(&text, &lexed);
        let mut input = Rows::new(&lines);
        input.nodes.resize_with(lines.len() + 1, Default::default);
        let result = plan::read_lines(lines.len() as i64, &mut SourceEffects, &input);
        assert_eq!(result.code, code, "{suffix}");
        assert_eq!(result.row, 5);
        assert!(input.events.into_inner().is_empty());
        if suffix == "at #001.missing" {
            assert_eq!(result.message, "Nothing named missing under #1.");
        }
    }
}

#[test]
fn a_deep_event_walk_returns_through_the_original_heads() {
    // Exercise the planner independently of formatting and indentation size.
    let mut input = Rows::new(&[]);
    let depth = 20_000;
    input.nodes.resize_with(depth + 1, Default::default);
    for i in 0..depth as i64 {
        plan::append_row(i, i, i, 3, false, &mut SourceEffects, &input);
    }
    plan::emit_stream(0, &mut SourceEffects, &input);
    let events = input.events.into_inner();
    assert_eq!(events.len(), 2 * depth);
    for i in 0..depth {
        assert_eq!(events[i], (IndentEvent::OpenBody, i, i, i));
        assert_eq!(
            events[events.len() - 1 - i],
            (IndentEvent::CloseBody, i, i, i)
        );
    }
}

#[test]
fn escaped_heads_and_empty_sections_retain_their_origins() {
    let text = "    \\at A\n\nat A\nB\nat A.B\nat\nC\nat #1\nx\n";
    let parsed = parse_lines(text).unwrap();
    assert_eq!(parsed.stored, "at A {\n    B {\n    }\n    x\n}\nC\n");
    let head = parsed.map[0].as_ref().unwrap();
    assert_eq!((head.line, head.shown_indent), (0, 5));
    let original = parsed.map[3].as_ref().unwrap().line;
    assert_eq!(text.lines().nth(original), Some("x"));
    assert_eq!(
        parse_lines(&print_lines(&parsed.tree)).unwrap().tree,
        parsed.tree
    );
}

#[test]
fn section_coordinates_follow_heads_escapes_and_empty_blocks() {
    let text = "A {\n    at B\n    C {\n    }\n    text = \"\"\"\n\n  z\n\"\"\"\n}\nD\n";
    let parsed = parse_braces(text).unwrap();
    let (stream, positions) = show(Surface::Lines, &parsed);
    assert_eq!(
        stream,
        "A\nD\n\nat A\n\\at B\nC\ntext = \"\"\"\n\n  z\n\"\"\"\n\nat A.C\n"
    );
    assert_eq!(positions, parse_lines(&stream).unwrap().map);
    assert_eq!(positions[0], positions[8]);
    assert_eq!(positions[2], positions[3]);
    assert_eq!(
        positions[1],
        Some(Shown {
            line: 4,
            stored_indent: 4,
            shown_indent: 1
        })
    );
    assert_eq!(
        positions[5],
        Some(Shown {
            line: 7,
            stored_indent: 0,
            shown_indent: 0
        })
    );
    let (nested, positions) = show(Surface::Indent, &parsed);
    assert_eq!(positions, parse_indent(&nested).unwrap().map);
    assert_eq!(positions[3].as_ref().unwrap().line, 3);
    assert_eq!(positions[8], None);
}

#[test]
fn the_sketch_example() {
    let braces = "project \"shop\" {\n    channel \"web\" {\n        replicas 2\n    }\n    uses \"cart\"\n}\n";
    let lines = "project \"shop\"\n\nat \"shop\"\nchannel \"web\"\nuses \"cart\"\n\nat \"shop\".\"web\"\nreplicas 2\n";
    let tree = laws(braces).unwrap();
    assert_eq!(print_lines(&tree), lines);
    assert_eq!(parse_lines(lines).unwrap().stored, braces);
    // Blank lines before a cursor only separate; any order that names existing nodes works.
    let other = "project \"shop\"\nat \"shop\"\nchannel \"web\"\nat \"shop\".\"web\"\nreplicas 2\nat \"shop\"\nuses \"cart\"\n";
    assert_eq!(parse_lines(other).unwrap().stored, braces);
}

#[test]
fn comments_blank_lines_and_text_blocks_survive() {
    let text = "// head\n\nproject A {\n\n    doc \"\"\"\n  keep   \n    this\n\"\"\"\n    /* a\n       b */\n    x: Natural = 1 // note\n\n    component B {}\n    list = [\n        1,\n        2\n    ]\n    f: A -> B = {\n        a => {\n            pass\n        }\n    }\n}\n";
    let tree = laws(text).unwrap();
    let lines = print_lines(&tree);
    assert!(
        lines.contains("doc \"\"\"\n  keep   \n    this\n\"\"\"\n"),
        "{lines}"
    );
    assert!(lines.contains("at A.f.a\npass\n"), "{lines}");
}

#[test]
fn statements_that_look_like_cursors_are_escaped() {
    let text = "at: Node\nat Foo\n\\x\nproject at {\n    at\n}\n";
    let tree = laws(text).unwrap();
    let lines = print_lines(&tree);
    assert_eq!(
        lines,
        "\\at: Node\n\\at Foo\n\\\\x\nproject at\n\nat #4\n\\at\n"
    );
}

#[test]
fn duplicate_and_anonymous_blocks_use_positions() {
    let text = "a {\n    x\n}\na {\n    y\n}\n== {\n    z\n}\n";
    let tree = laws(text).unwrap();
    let lines = print_lines(&tree);
    assert!(
        lines.contains("at #1\nx\n")
            && lines.contains("at #2\ny\n")
            && lines.contains("at #3\nz\n"),
        "{lines}"
    );
}

#[test]
fn cursor_findings_point_at_the_cursor() {
    let error = parse_lines("a\nat b\n").unwrap_err();
    assert_eq!(
        (error.code.as_str(), error.start, error.end),
        ("cursor-target", 2, 6)
    );
    let error = parse_lines("a\na\nat a\n").unwrap_err();
    assert!(error.message.contains("#1"), "{}", error.message);
    let error = parse_lines("a // c\nat a\n").unwrap_err();
    assert!(
        error.message.contains("cannot hold lines"),
        "{}",
        error.message
    );
    let error = parse_lines("a\nat a.\n").unwrap_err();
    assert_eq!(error.code, "cursor");
    let error = parse_lines("project A {\n").unwrap_err();
    assert_eq!(error.code, "open-bracket");
    let error = parse_lines("a\n\"x\n").unwrap_err();
    assert_eq!((error.code.as_str(), error.start), ("open-string", 2));
    // A cursor may come back to a block and add to it.
    let parsed = parse_lines("a\nat a\nx\nat\nb\nat a\ny\n").unwrap();
    assert_eq!(parsed.stored, "a {\n    x\n    y\n}\nb\n");
}

#[test]
fn a_later_name_collision_preserves_the_first_position_in_its_section() {
    let rows = "A\nB\nat A\nfirst\n\nentry\n\nat A.entry\none\nat B\nentry\nat A\n\nentry\n";
    let error = parse_lines(&format!("{rows}at A.entry\n")).unwrap_err();
    assert_eq!(error.code, "cursor-target");
    assert!(error.message.contains("#2"), "{}", error.message);

    let parsed = parse_lines(&format!(
        "{rows}at A.#3\ntwo\nat B.entry\nthree\nat A.#2\nfour\n"
    ))
    .unwrap();
    let printed = print_lines(&parsed.tree);
    assert!(printed.contains("at A.#2\none\nfour\n"));
    assert!(printed.contains("at A.#3\ntwo\n"));
    assert!(printed.contains("at B.entry\nthree\n"));
    assert_eq!(parse_lines(&printed).unwrap().tree, parsed.tree);
}

#[test]
fn drafts_and_carriage_returns_are_refused() {
    assert_eq!(parse_braces("@draft\nx {\n").unwrap_err().code, "draft");
    assert_eq!(parse_braces("a\r\n").unwrap_err().code, "carriage-return");
    assert_eq!(parse_lines("@draft\nx\n").unwrap_err().code, "draft");
    assert_eq!(parse_braces("}\n").unwrap_err().code, "unexpected-close");
}

#[test]
fn the_map_follows_typed_text() {
    // Typed in lines with extra indentation and a section added later.
    let typed = "project A\n  at A\n   uses B\n";
    let parsed = parse_lines(typed).unwrap();
    assert_eq!(parsed.stored, "project A {\n    uses B\n}\n");
    assert_eq!(
        parsed.map[1],
        Some(Shown {
            line: 2,
            stored_indent: 4,
            shown_indent: 3
        })
    );
    let parsed = parse_braces("project A {\nuses B\n}\n").unwrap();
    assert_eq!(
        parsed.map[1],
        Some(Shown {
            line: 1,
            stored_indent: 4,
            shown_indent: 0
        })
    );
}

fn repository() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn sources(dir: &Path, out: &mut Vec<PathBuf>) {
    let mut entries: Vec<_> = std::fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().path())
        .collect();
    entries.sort();
    for path in entries {
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        if [
            ".git",
            "node_modules",
            "out",
            "target",
            "dist",
            ".vscode-test",
        ]
        .contains(&name.as_str())
        {
            continue;
        }
        if path.is_dir() {
            sources(&path, out);
        } else if name.ends_with(".axiom") || name.ends_with(".ax") || name.ends_with(".pseudo") {
            out.push(path);
        }
    }
}

#[test]
fn every_file_in_the_repository_keeps_the_laws() {
    let mut files = Vec::new();
    sources(&repository(), &mut files);
    let mut read = 0;
    for file in &files {
        let text = std::fs::read_to_string(file).unwrap();
        if laws(&text).is_some() {
            read += 1;
        } else {
            assert!(
                parse_braces(&text).unwrap_err().code == "draft",
                "{} does not read: {:?}",
                file.display(),
                parse_braces(&text).unwrap_err()
            );
        }
    }
    assert!(read >= 10, "only {read} of {} files read", files.len());
}

/// A small deterministic generator; the laws must hold for every text it makes.
struct Random(u64);
impl Random {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn pick<'a>(&mut self, items: &[&'a str]) -> &'a str {
        items[(self.next() % items.len() as u64) as usize]
    }
}

const PIECES: &[&str] = &[
    "a",
    "b",
    "at",
    "\\",
    "x:",
    "Natural",
    "=",
    "1",
    "\"s\"",
    "\"shop\"",
    "'q'",
    "{",
    "}",
    "{",
    "}",
    "[",
    "]",
    "(",
    ")",
    ",",
    ".",
    "#",
    "2",
    "->",
    "=>",
    "// c",
    "/* k */",
    "/* m\n  n */",
    "\"\"\"\n  t  \n\"\"\"",
    " ",
    "  ",
    "\n",
    "\n",
    "\n",
    "\n\n",
    "\n    ",
    "\t",
    "uses",
    "project",
    "😀",
    "\u{a0}",
];

fn generate(random: &mut Random) -> String {
    let length = 1 + random.next() % 40;
    (0..length).map(|_| random.pick(PIECES)).collect()
}

#[test]
fn generated_braces_texts_keep_the_laws() {
    let mut random = Random(0x9e37_79b9_7f4a_7c15);
    let mut read = 0;
    for _ in 0..20_000 {
        let text = generate(&mut random);
        if laws(&text).is_some() {
            read += 1;
        }
    }
    assert!(read > 2_000, "only {read} generated texts read");
}

#[test]
fn generated_lines_texts_read_to_normal_trees() {
    let mut random = Random(0x2545_f491_4f6c_dd1d);
    let mut read = 0;
    for _ in 0..20_000 {
        let text = generate(&mut random);
        if let Ok(parsed) = parse_lines(&text) {
            read += 1;
            // What a lines text reads to is a tree whose stored form keeps every law.
            assert_eq!(
                laws(&parsed.stored).as_ref(),
                Some(&parsed.tree),
                "{text:?}"
            );
        }
    }
    assert!(read > 1_000, "only {read} generated lines texts read");
}

#[test]
fn the_state_that_is_is_named_now_without_a_name() {
    let named = |line: &str| name_of(line).unwrap_or_default();
    assert_eq!(named("now Editor {"), "now");
    assert_eq!(named("now Editor"), "now");
    assert_eq!(named("now Look.Editor {"), "now");
    assert_eq!(named("now Editor today {"), "today");
    assert_eq!(named("now = 1"), "now");
    assert_eq!(named("target Editor Shipped {"), "Shipped");
    assert_eq!(named("Editor {"), "Editor");
    assert_eq!(named("{"), "");
}

#[test]
fn indent_distinguishes_annotations_and_function_bodies() {
    let braces = "module Shop {\n    Order {\n        total: Natural\n    }\n    save: Order -> Result = {\n        Order => saved\n    }\n    Empty {\n    }\n}\n";
    let source = "module Shop:\n    Order:\n        total: Natural\n    save: Order -> Result =\n        Order => saved\n    Empty {\n    }\n";
    let tree = parse(Surface::Braces, braces).unwrap();
    let indented = print(Surface::Indent, &tree.tree);
    assert_eq!(indented, source);
    let parsed = parse(Surface::Indent, &indented).unwrap();
    assert_eq!(parsed.tree, tree.tree);
    assert_eq!(parsed.stored, tree.stored);
    assert_eq!(parsed.map[2].as_ref().unwrap().line, 2);
    assert!(parse(Surface::Indent, "Shop:\nnext = 1\n").is_err());
    assert!(parse(Surface::Indent, "Shop:\n\tvalue = 1\n").is_err());
    assert!(parse(Surface::Indent, "Shop:\n    value = 1\n  other = 2\n").is_err());
}
