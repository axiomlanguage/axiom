#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn notation_context_matches_the_reader() {
        let mut en = Notation::named("en").unwrap();
        en.words.insert("invalid".into(), "123456789".into());
        for (text, expected) in [
            ("r. /* gap */\nplus plus 1", "r. /* gap */\nplus + 1"),
            ("n gives plus plus 1", "n => plus + 1"),
            ("a invalid b", "a invalid b"),
            ("a...to B", "a...to B"),
            ("a. .to B", "a. .to B"),
            ("a..to B", "a..-> B"),
        ] {
            assert_eq!(translate(text, &en, &Notation::default()), expected);
            let spellings = |read: Lexed| {
                read.tokens
                    .into_iter()
                    .map(|t| (t.kind, t.text))
                    .collect::<Vec<_>>()
            };
            assert_eq!(spellings(tokenize_in(text, &en)), spellings(tokenize(expected)));
        }
    }

    #[test]
    fn a_word_of_the_notation_is_read_as_its_sign() {
        // docs/sketch/60-notation.axiom
        let en = Notation::named("en").unwrap();
        let text =
            "bill: Order to Set(Invoice) does {Files}\nSize = 0 through 9 union 20 through 29\n";
        let read = tokenize_in(text, &en);
        let signs: Vec<(&str, &str)> = read
            .tokens
            .iter()
            .filter(|t| t.kind != "newline")
            .map(|t| (t.text.as_str(), &text[t.start..t.end]))
            .filter(|(sign, written)| sign != written)
            .collect();
        assert_eq!(
            signs,
            [
                ("->", "to"),
                ("!", "does"),
                (".", "t"),
                (".", "hrough"),
                ("|", "union"),
                (".", "t"),
                (".", "hrough"),
            ]
        );
        assert!(read.findings.is_empty(), "{:?}", read.findings);
        // The same text without a notation: every word stays a name.
        assert!(tokenize(text).tokens.iter().all(|t| t.text != "->"));
        // One spelling may serve as a field, an access or an operator.
        let named = tokenize_in("Route {\n    to: Text\n}\nwhere = r.to\n", &en);
        assert!(named.findings.is_empty());
        assert!(named.tokens.iter().filter(|t| t.text == "to").count() == 2);
        assert_eq!(
            Notation::named("signs"),
            Some(Notation {
                words: BTreeMap::new(),
                name: "signs".into(),
                spelled: BTreeMap::new(),
            })
        );
        assert_eq!(Notation::named("fr"), None);
    }
    #[test]
    fn astral_offsets() {
        let l = tokenize("𐐀: Text = \"😀\"\n]");
        assert_eq!((l.tokens[0].start, l.tokens[0].end), (0, 2));
        assert_eq!(l.tokens.last().unwrap().start, 16);
        assert_eq!(doc_references("😀 $𐐀.Name", 10)[0].start, 14);
    }
    #[test]
    fn opaque_docs() {
        let r = doc_references("$A ` $B ` [x]($C) <a x='$D'>$E</a>\n```\n$F\n```\n$G", 0);
        assert_eq!(
            r.iter().map(|r| r.path[0].as_str()).collect::<Vec<_>>(),
            vec!["A", "E", "G"]
        );
    }
    #[test]
    fn fence_whitespace_matches_source_contract() {
        assert_eq!(
            doc_references("~~~\u{feff}\n$A\n~~~\u{feff}\n$B", 0)[0].path,
            vec!["B"]
        );
        assert!(doc_references("~~~\u{85}\n$A\n~~~\u{85}\n$B", 0).is_empty());
        assert_eq!(doc_references("~~~\r\n$A\n~~~\r\n$B", 0).len(), 2);
    }
    #[test]
    #[cfg(not(target_arch = "wasm32"))]
    fn native_private_use_scalars_are_not_transport_markers() {
        for text in ["\u{f0000}", "\u{f07ff}", "\u{f0800}"] {
            let tokens = tokenize(text).tokens;
            assert_eq!(tokens.len(), 1);
            assert_eq!((tokens[0].start, tokens[0].end), (0, 2));
            assert_eq!(tokens[0].text, text);
            assert_eq!(utf16_len(text), 2);
            assert_eq!(utf16_slice(text, 0, 2), text);
        }
    }
}

#[cfg(test)]
mod translate_tests {
    use super::*;
    use std::path::{Path, PathBuf};

    fn files(dir: &Path, out: &mut Vec<PathBuf>) {
        let Ok(entries) = std::fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
            if path.is_dir() {
                if !["node_modules", "target", "out", ".git", ".vscode-test"].contains(&name) {
                    files(&path, out);
                }
            } else if name.ends_with(".axiom") {
                out.push(path);
            }
        }
    }

    #[test]
    fn every_file_of_the_repository_goes_to_words_and_back() {
        // docs/sketch/60-notation.axiom, point 5: shown in one notation,
        // stored in another, and nothing else changes.
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let mut all = vec![];
        files(&root, &mut all);
        assert!(all.len() > 50, "{} files", all.len());
        let (signs, en) = (
            Notation::named("signs").unwrap(),
            Notation::named("en").unwrap(),
        );
        let mut kept_apart = 0;
        for path in &all {
            let text = std::fs::read_to_string(path).unwrap();
            // A file that names something with a word of `en` cannot be
            // written in it: the word would be read as its sign.
            if tokenize(&text)
                .tokens
                .iter()
                .any(|t| t.kind == "id" && en.words.contains_key(&t.text))
            {
                kept_apart += 1;
                continue;
            }
            let words = translate(&text, &signs, &en);
            let back = translate(&words, &en, &signs);
            if back != text {
                let line = back
                    .lines()
                    .zip(text.lines())
                    .position(|(a, b)| a != b)
                    .unwrap_or(0);
                panic!(
                    "{}:{}: {:?} came back as {:?}",
                    path.display(),
                    line + 1,
                    text.lines().nth(line),
                    back.lines().nth(line)
                );
            }
            // In words, the file is the same tokens as in signs.
            let read: Vec<String> = tokenize_in(&words, &en)
                .tokens
                .into_iter()
                .filter(|t| t.kind != "newline")
                .map(|t| t.text)
                .collect();
            let plain: Vec<String> = tokenize(&text)
                .tokens
                .into_iter()
                .filter(|t| t.kind != "newline")
                .map(|t| t.text)
                .collect();
            assert_eq!(read, plain, "{}", path.display());
        }
        assert!(kept_apart < all.len() / 2, "{kept_apart} of {}", all.len());
    }

    #[test]
    fn ranges_consume_each_space_once_and_keep_bracket_indices() {
        let words = Notation::named("en").unwrap();
        let signs = Notation::named("signs").unwrap();
        let (text, spans) = translate_moves("through through", &words, &signs);
        assert_eq!(text, "....");
        assert_eq!(translate(&text, &signs, &words), "through through");
        assert_eq!(spans[0].from_end, spans[1].from_start);
        assert_eq!(spans[0].to_end, spans[1].to_start);
        let lexed = tokenize_in("(1 through 2 [a plus b])", &words);
        assert_eq!(lexed.pairs, BTreeMap::from([(0, 10), (5, 9)]));
        let names = "a. /* name */ plus\nminus // name\n = 2\n";
        assert_eq!(translate(names, &words, &signs), names);
        assert!(tokenize_in(names, &words).findings.is_empty());
        let tests = "plus == minus => 2\nreturn -3\n";
        assert_eq!(translate(tests, &words, &signs), tests);
    }

    #[test]
    fn a_sign_is_written_as_the_notation_writes_it() {
        let (signs, en) = (
            Notation::named("signs").unwrap(),
            Notation::named("en").unwrap(),
        );
        let text = "bill: List(Order) -> Set(Invoice) ! {Files}\nSize = -3..9 | 20..29 // a | b\nx = \"a -> b\"\n";
        assert_eq!(
            translate(text, &signs, &en),
            "bill: List(Order) to Set(Invoice) does {Files}\nSize = -3 through 9 union 20 through 29 // a | b\nx = \"a -> b\"\n"
        );
        let mut own = en.clone();
        own.spelled.insert("->".into(), "nach".into());
        own.words.insert("nach".into(), "->".into());
        assert_eq!(
            translate("f: A -> B ! {}\n", &signs, &own),
            "f: A nach B does {}\n"
        );
        assert_eq!(
            translate("f: A nach B does {}\n", &own, &signs),
            "f: A -> B ! {}\n"
        );
        // Written tight, a sign stays: a date, an arrow without spaces.
        assert_eq!(
            translate("by 2026-12-20\nf: A->B\n", &signs, &en),
            "by 2026-12-20\nf: A->B\n"
        );
    }
}
