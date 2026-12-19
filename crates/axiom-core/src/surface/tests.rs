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
fn the_sketch_example() {
    let braces = "project \"chat\" {\n    channel \"dev\" {\n        replicas 2\n    }\n    uses \"auth\"\n}\n";
    let lines = "project \"chat\"\n\nat \"chat\"\nchannel \"dev\"\nuses \"auth\"\n\nat \"chat\".\"dev\"\nreplicas 2\n";
    let tree = laws(braces).unwrap();
    assert_eq!(print_lines(&tree), lines);
    assert_eq!(parse_lines(lines).unwrap().stored, braces);
    // Blank lines before a cursor only separate; any order that names existing nodes works.
    let other = "project \"chat\"\nat \"chat\"\nchannel \"dev\"\nat \"chat\".\"dev\"\nreplicas 2\nat \"chat\"\nuses \"auth\"\n";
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
        } else if name.ends_with(".axiom") || name.ends_with(".nao") || name.ends_with(".pseudo") {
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
    "\"chat\"",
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
