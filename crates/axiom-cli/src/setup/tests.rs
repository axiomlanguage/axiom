use super::terminal::plain;
use super::*;

fn screens() -> Screens {
    let mut s = Screens::new();
    s.colour = false;
    s
}

#[test]
fn the_screens_are_written_in_axiom_without_findings() {
    let s = Screens::new();
    let errors: Vec<_> = s
        .analysis
        .findings
        .values()
        .flatten()
        .filter(|f| f.severity == "error" || f.severity == "warning")
        .collect();
    assert!(errors.is_empty(), "{errors:?}");
    for name in ["choose", "work", "done", "leave", "removing"] {
        let rendered = render_given(
            &s.analysis,
            SCREENS_URI,
            Some(name),
            "axiom:///terminal.axiom",
            Some("Terminal"),
            &[Given::text(&format!("{name}.top"), "detail", "here")],
        )
        .unwrap();
        assert!(rendered.notes.is_empty(), "{name}: {:?}", rendered.notes);
    }
}

#[test]
fn the_run_is_what_axiom_gen_writes_from_setup_spec_axiom() {
    // setup_flow.rs is not written by hand: after a change of setup.spec.axiom, run
    // `axiom gen crates/axiom-cli/src/setup.spec.axiom --to rust > crates/axiom-cli/src/setup_flow.rs`.
    let uri = "file:///axiom-setup/setup.spec.axiom";
    let analysis = analyze(vec![Source {
        uri: uri.into(),
        text: include_str!("../setup.spec.axiom").into(),
        group: None,
    }]);
    let generated = axiom_core::generate::generate(&analysis, uri, "rust").unwrap();
    assert!(
        generated.text == include_str!("../setup_flow.rs"),
        "setup_flow.rs is not what axiom gen writes from setup.spec.axiom; generate it again"
    );
}

#[test]
fn a_choice_moves_and_toggles_only_what_can_be_taken() {
    use flow::{press, Choice, Key, Part, Pick, Press, PressOutput};
    let part = |id, mark| Part {
        id,
        mark,
        detail: String::new(),
    };
    let parts = vec![
        part(PartId::Command, Mark::Fixed),
        part(PartId::Skill, Mark::On),
        part(PartId::Extension, Mark::Off),
        part(PartId::App, Mark::Missing),
    ];
    let mut c = Choice {
        screen: "choose".into(),
        here: flow::first(parts.clone()),
        parts,
    };
    let key = |c: &mut Choice, key: Key| match press(Press {
        choice: c.clone(),
        key,
    }) {
        PressOutput::Choice(next) => {
            *c = next;
            None
        }
        PressOutput::Go => Some(true),
        PressOutput::Stop => Some(false),
    };
    let taken = |c: &Choice, part| {
        flow::picked(Pick {
            choice: c.clone(),
            part,
        }) == Answer::Yes
    };
    assert_eq!(c.here, 1.0);
    key(&mut c, Key::Up);
    assert_eq!(c.here, 1.0, "the fixed part takes no cursor");
    key(&mut c, Key::Down);
    key(&mut c, Key::Down);
    assert_eq!(c.here, 2.0, "nor does the missing one");
    key(&mut c, Key::Toggle);
    assert!(taken(&c, PartId::Extension));
    key(&mut c, Key::All);
    assert!(
        !taken(&c, PartId::Skill) && !taken(&c, PartId::Extension) && taken(&c, PartId::Command)
    );
    key(&mut c, Key::All);
    assert!(taken(&c, PartId::Skill) && taken(&c, PartId::Extension) && !taken(&c, PartId::App));
    assert_eq!(key(&mut c, Key::Enter), Some(true));
    assert_eq!(key(&mut c, Key::Quit), Some(false));

    let text = screens().draw("choose", &given(&c));
    assert!(text.contains("› [x] VS Code extension"), "{text}");
    assert!(text.contains("  [x] axiom command"), "{text}");
    assert!(text.contains("  [-] Desktop app"), "{text}");
}

#[test]
fn keys_are_read_from_what_the_terminal_sends() {
    use flow::{key, Key};
    let key = |text: &str| key(text.to_string());
    assert_eq!(key("\x1b[A"), Key::Up);
    assert_eq!(key("\x1bOB"), Key::Down);
    assert_eq!(key("j"), Key::Down);
    assert_eq!(key(" "), Key::Toggle);
    assert_eq!(key("a"), Key::All);
    assert_eq!(key("\r"), Key::Enter);
    assert_eq!(key("\x1b"), Key::Quit);
    assert_eq!(key("\x03"), Key::Quit);
    assert_eq!(key("\u{4}"), Key::Quit);
    assert_eq!(key("z"), Key::Other);
}

#[test]
fn a_text_the_program_gives_moves_no_cursor() {
    let s = screens();
    let mut colour = Screens::new();
    colour.colour = true;
    let text = colour.draw(
        "done",
        &[Given::text("done.result", "text", "ok\u{1b}[2Jgone")],
    );
    assert!(text.contains("ok[2Jgone"), "{text:?}");
    assert!(!s.draw("done", &[]).contains('\u{1b}'));
    assert_eq!(plain("\u{1b}[1mbold\u{1b}[0m x"), "bold x");
}

#[test]
fn the_kept_choice_is_an_axiom_file_that_reads_back() {
    let kept = Kept {
        skill: true,
        extension: false,
        code: Some("code-insiders".into()),
        downloads: Some("https://axlang.dev/get".into()),
    };
    let text = kept_text(&kept);
    assert_eq!(read_kept(&text), kept);
    // A file that says nothing keeps every part.
    assert_eq!(
        read_kept(""),
        Kept {
            skill: true,
            extension: true,
            code: None,
            downloads: None
        }
    );
    // An address that is not https:// or file:/// is not kept.
    assert_eq!(read_kept("downloads = \"http://x\"").downloads, None);
    assert_eq!(read_kept("downloads = \"https://a/b c\"").downloads, None);
}

#[test]
fn the_skill_in_the_binary_is_every_file_of_skills_axiom() {
    for &(name, files) in SKILLS {
        every_file_is_in_the_binary(name, files);
    }
    let names: Vec<_> = SKILLS.iter().map(|(name, _)| *name).collect();
    assert_eq!(names, ["axiom", "problem-model"]);
}

fn every_file_is_in_the_binary(name: &str, files: &[(&str, &str)]) {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../skills")
        .join(name);
    let mut on_disk = vec![];
    let mut queue = vec![root.clone()];
    while let Some(dir) = queue.pop() {
        for entry in fs::read_dir(&dir).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                queue.push(path);
            } else {
                on_disk.push(
                    path.strip_prefix(&root)
                        .unwrap()
                        .to_string_lossy()
                        .into_owned(),
                );
            }
        }
    }
    on_disk.sort();
    let mut embedded: Vec<_> = files.iter().map(|(p, _)| p.to_string()).collect();
    embedded.sort();
    assert_eq!(embedded, on_disk, "{name}");
    for (path, text) in files {
        assert_eq!(
            fs::read_to_string(root.join(path)).unwrap(),
            *text,
            "{path}"
        );
    }
}

#[test]
fn what_a_person_put_into_the_skill_folder_comes_back_after_the_folder_was_replaced() {
    let dir = scratch("own").unwrap();
    let skill = dir.join("axiom");
    fs::create_dir_all(skill.join("references")).unwrap();
    fs::create_dir_all(skill.join("mine/deep")).unwrap();
    fs::write(skill.join("SKILL.md"), "the skill").unwrap();
    fs::write(skill.join("references/model.md"), "the model").unwrap();
    fs::write(skill.join("notes.md"), "keep me").unwrap();
    fs::write(skill.join("mine/deep/list.txt"), "and me").unwrap();
    std::os::unix::fs::symlink("notes.md", skill.join("link")).unwrap();

    let own = own_in(&skill, SKILL);
    let names: Vec<_> = own
        .iter()
        .map(|(p, _)| p.to_string_lossy().into_owned())
        .collect();
    assert_eq!(names, ["link", "mine/deep/list.txt", "notes.md"]);

    // As skills.sh leaves it: the folder made anew with the files of the skill.
    fs::remove_dir_all(&skill).unwrap();
    fs::create_dir_all(&skill).unwrap();
    fs::write(skill.join("SKILL.md"), "the newer skill").unwrap();
    assert_eq!(put_back(&skill, &own), 3);
    assert_eq!(
        fs::read_to_string(skill.join("notes.md")).unwrap(),
        "keep me"
    );
    assert_eq!(
        fs::read_to_string(skill.join("mine/deep/list.txt")).unwrap(),
        "and me"
    );
    assert_eq!(
        fs::read_link(skill.join("link")).unwrap(),
        Path::new("notes.md")
    );
    assert_eq!(
        fs::read_to_string(skill.join("SKILL.md")).unwrap(),
        "the newer skill"
    );
    // Again, nothing is there to put back, and nothing is written twice.
    assert_eq!(put_back(&skill, &own), 0);
    assert!(own_in(&dir.join("nothing here"), SKILL).is_empty());
    let _ = fs::remove_dir_all(&dir);
}
