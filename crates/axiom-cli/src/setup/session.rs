use super::*;

// The runs. Their order, the keys and the choice are setup.spec.axiom, generated as
// setup_flow.rs (`mod flow`); what follows is only what that file leaves open: the
// contracts that touch the machine (`flow::Open`) and the effects they name.

/// What a run may touch. The generated runs only pass it on; `Run` does the touching.
pub(super) struct Effects;
impl flow::Files for Effects {}
impl flow::Network for Effects {}
impl flow::Process for Effects {}
impl flow::Terminal for Effects {}

/// Which of the runs is going on, for the screens it draws.
#[derive(Clone, Copy, PartialEq)]
pub(super) enum Doing {
    Setup,
    Uninstall,
}

/// One run of setup or uninstall: the machine it found, the terminal once a screen is
/// shown, and what each task has said so far.
pub(super) struct Run {
    doing: Doing,
    screens: Screens,
    code: Option<String>,
    package: Option<PathBuf>,
    machine: RefCell<Option<Machine>>,
    tty: RefCell<Option<Tty>>,
    /// The last line a step gave for its part (a path, or why it failed).
    details: RefCell<Vec<(PartId, String)>>,
    /// How far each task is, in the order of its screen.
    pub(super) progress: RefCell<Vec<(PartId, Status)>>,
}

impl Run {
    pub(super) fn new(doing: Doing, code: Option<String>, package: Option<PathBuf>) -> Run {
        Run {
            doing,
            screens: Screens::new(),
            code,
            package,
            machine: RefCell::new(None),
            tty: RefCell::new(None),
            details: RefCell::new(vec![]),
            progress: RefCell::new(vec![]),
        }
    }
    pub(super) fn machine(&self) -> Machine {
        self.machine
            .borrow()
            .clone()
            .unwrap_or_else(|| Machine::find(self.code.clone()))
    }
    fn detail(&self, part: PartId) -> String {
        self.details
            .borrow()
            .iter()
            .rev()
            .find(|(p, _)| *p == part)
            .map(|(_, d)| d.clone())
            .unwrap_or_default()
    }
    fn said(&self, part: PartId, detail: String) {
        self.details.borrow_mut().push((part, detail));
    }
    fn header(&self, screen: &str) -> Given {
        Given::text(&format!("{screen}.top"), "detail", &self.machine().header())
    }
    /// The parts of a screen in their order, with how far each is.
    fn tasks(&self, screen: &str, order: &[PartId]) -> Vec<Given> {
        let progress = self.progress.borrow();
        let mut given = vec![self.header(screen)];
        for part in order {
            let status = progress
                .iter()
                .rev()
                .find(|(p, _)| p == part)
                .map_or(Status::Waiting, |(_, s)| *s);
            let at = format!("{screen}.{}", part.as_str());
            given.push(Given::member(&at, "progress", status.as_str()));
            given.push(Given::text(&at, "detail", &self.detail(*part)));
        }
        given
    }
    /// A step that went or did not: its line kept, and `done` or `failed`.
    fn step(&self, part: PartId, result: Result<String, String>) -> bool {
        let ok = result.is_ok();
        self.said(part, result.unwrap_or_else(|why| why));
        ok
    }
}

/// What a generated choice gives a screen: each part's mark, whether the cursor is on
/// it, and its detail.
pub(super) fn given(choice: &flow::Choice) -> Vec<Given> {
    let mut given = vec![];
    for (i, part) in choice.parts.iter().enumerate() {
        let at = format!("{}.{}", choice.screen, part.id.as_str());
        given.push(Given::member(&at, "mark", part.mark.as_str()));
        let here = i as f64 == choice.here && flow::open(part.mark) == Answer::Yes;
        given.push(Given::member(&at, "here", if here { "yes" } else { "no" }));
        // The extension of `offer` names the CLI it goes into; a text has no operator in
        // Axiom, so the words around it are put here.
        let detail = if choice.screen == "choose"
            && part.id == PartId::Extension
            && part.mark != Mark::Missing
        {
            format!("into {}", part.detail)
        } else {
            part.detail.clone()
        };
        if !detail.is_empty() {
            given.push(Given::text(&at, "detail", &detail));
        }
    }
    given
}

pub(super) fn answer(yes: bool) -> Answer {
    if yes {
        Answer::Yes
    } else {
        Answer::No
    }
}

fn to_flow(kept: &Kept) -> flow::Kept {
    flow::Kept {
        skill: answer(kept.skill),
        extension: answer(kept.extension),
        code: kept.code.clone().unwrap_or_default(),
        downloads: kept.downloads.clone().unwrap_or_default(),
    }
}

fn from_flow(kept: &flow::Kept) -> Kept {
    Kept {
        skill: kept.skill == Answer::Yes,
        extension: kept.extension == Answer::Yes,
        code: Some(kept.code.clone()).filter(|c| !c.is_empty()),
        downloads: plain_address(&kept.downloads),
    }
}

/// The tasks of the screens work and removing.
const TASKS: [PartId; 4] = [
    PartId::Command,
    PartId::Skill,
    PartId::Extension,
    PartId::Kept,
];

impl flow::Open for Run {
    fn show<E: flow::Terminal>(&self, input: flow::Choice, _: &mut E) -> flow::ShowOutput {
        let mut tty = self.tty.borrow_mut();
        if tty.is_none() {
            match Tty::open() {
                Ok(t) => *tty = Some(t),
                Err(e) => eprintln!("axiom: no terminal to ask in ({e})"),
            }
        }
        let mut given = given(&input);
        given.push(self.header(&input.screen));
        if input.screen == "choose" {
            let machine = self.machine();
            let bin = machine
                .command
                .parent()
                .map(|d| machine.short(d))
                .unwrap_or_default();
            let (text, tone) = if machine.on_path {
                (format!("{bin} is on PATH"), "good")
            } else {
                (format!("add {bin} to PATH to run axiom"), "warn")
            };
            given.push(Given::text("choose.path", "text", &text));
            given.push(Given::member("choose.path", "tone", tone));
        }
        if let Some(t) = tty.as_mut() {
            t.show(&self.screens.draw(&input.screen, &given));
        }
        flow::ShowOutput::Shown
    }

    fn read<E: flow::Terminal>(&self, _: flow::Next, _: &mut E) -> String {
        match self.tty.borrow_mut().as_mut() {
            Some(t) => t.read(),
            // No terminal to read from: the same as Ctrl-D.
            None => "\u{4}".into(),
        }
    }

    fn find<E: flow::Files + flow::Process>(
        &self,
        input: flow::Options,
        _: &mut E,
    ) -> flow::Machine {
        let code = Some(input.code)
            .filter(|c| !c.is_empty())
            .or(self.code.clone());
        let mut machine = Machine::find(code);
        // With --command the command will be in that folder: say it as it will be.
        let place =
            Some(input.place)
                .filter(|p| !p.is_empty())
                .map(|p| match p.strip_prefix("~/") {
                    Some(rest) => machine.home.join(rest),
                    None => PathBuf::from(p),
                });
        if let Some(dir) = &place {
            machine.command = dir.join("axiom");
            machine.on_path =
                env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|p| &p == dir);
        }
        let found = flow::Machine {
            command: machine.short(&machine.command),
            on_path: answer(machine.on_path),
            agents: machine.skill_detail(),
            code: machine.code.clone().unwrap_or_default(),
            npx: answer(machine.npx),
            // A terminal to ask in: the input is one, and /dev/tty opens.
            terminal: answer(
                io::stdin().is_terminal()
                    && OpenOptions::new()
                        .read(true)
                        .write(true)
                        .open("/dev/tty")
                        .is_ok(),
            ),
            downloads: downloads().unwrap_or_default(),
            place: place.map(|d| d.display().to_string()).unwrap_or_default(),
        };
        *self.machine.borrow_mut() = Some(machine);
        found
    }

    fn install_skill<E: flow::Files + flow::Process>(
        &self,
        _: flow::Machine,
        _: &mut E,
    ) -> flow::InstallSkillOutput {
        if self.step(PartId::Skill, install_skill(&self.machine())) {
            flow::InstallSkillOutput::Done
        } else {
            flow::InstallSkillOutput::Failed
        }
    }

    fn place_command<E: flow::Files>(
        &self,
        _: flow::Machine,
        _: &mut E,
    ) -> flow::PlaceCommandOutput {
        let machine = self.machine();
        let result = place_command(&machine.command).map(|f| {
            format!(
                "{} (axiom {})",
                machine.short(&f),
                env!("CARGO_PKG_VERSION")
            )
        });
        if self.step(PartId::Command, result) {
            flow::PlaceCommandOutput::Done
        } else {
            flow::PlaceCommandOutput::Failed
        }
    }

    fn install_extension<E: flow::Files + flow::Network + flow::Process>(
        &self,
        _: flow::Machine,
        _: &mut E,
    ) -> flow::InstallExtensionOutput {
        let result = install_extension(&self.machine(), self.package.as_deref());
        if self.step(PartId::Extension, result) {
            flow::InstallExtensionOutput::Done
        } else {
            flow::InstallExtensionOutput::Failed
        }
    }

    fn keep<E: flow::Files>(&self, input: flow::Kept, _: &mut E) -> flow::KeepOutput {
        let machine = self.machine();
        let result = keep(&from_flow(&input)).map(|f| machine.short(&f));
        if self.step(PartId::Kept, result) {
            flow::KeepOutput::Done
        } else {
            flow::KeepOutput::Failed
        }
    }

    fn tell<E: flow::Terminal>(&self, input: flow::Report, _: &mut E) -> flow::TellOutput {
        let part = input.part;
        if part == PartId::Command && input.progress == Status::Done {
            let machine = self.machine();
            self.said(
                part,
                format!(
                    "{} (axiom {})",
                    machine.short(&machine.command),
                    env!("CARGO_PKG_VERSION")
                ),
            );
        }
        if input.progress == Status::Skipped {
            self.said(part, "left out".into());
        }
        self.progress.borrow_mut().push((part, input.progress));
        let mut tty = self.tty.borrow_mut();
        match tty.as_mut() {
            Some(t) => t.show(&self.screens.draw("work", &self.tasks("work", &TASKS))),
            None => {
                let detail = self.detail(part);
                match input.progress {
                    Status::Done => eprintln!("axiom: {}: {detail}", part.as_str()),
                    Status::Failed => {
                        eprintln!("axiom: {} was not installed: {detail}", part.as_str())
                    }
                    Status::Skipped => eprintln!("axiom: {}: left out", part.as_str()),
                    Status::Waiting | Status::Running => {}
                }
            }
        }
        flow::TellOutput::Shown
    }

    fn finish<E: flow::Terminal>(&self, input: flow::Exit, _: &mut E) -> flow::FinishOutput {
        let (text, tone) = match (self.doing, input) {
            (Doing::Setup, Exit::Installed) => ("Axiom is installed.", "good"),
            (Doing::Setup, _) => ("Axiom is installed; a part was not, see above.", "warn"),
            (Doing::Uninstall, Exit::Installed) => ("Removed.", "good"),
            (Doing::Uninstall, _) => ("Some parts were not removed.", "warn"),
        };
        let mut tty = self.tty.borrow_mut();
        match (tty.as_mut(), self.doing) {
            (Some(t), Doing::Setup) => {
                // The tasks stay on the screen; the end is drawn under them.
                t.drawn = 0;
                t.show(&self.screens.draw(
                    "done",
                    &[
                        Given::text("done.result", "text", text),
                        Given::member("done.result", "tone", tone),
                    ],
                ));
            }
            (Some(t), Doing::Uninstall) => {
                // A part that was not taken was left.
                for part in TASKS {
                    if !self.progress.borrow().iter().any(|(p, _)| *p == part) {
                        self.progress.borrow_mut().push((part, Status::Skipped));
                        self.said(part, "left".into());
                    }
                }
                let mut given = self.tasks("removing", &TASKS);
                given.push(Given::text("removing.result", "text", text));
                given.push(Given::member("removing.result", "tone", tone));
                t.show(&self.screens.draw("removing", &given));
            }
            (None, _) => eprintln!("axiom: {text}"),
        }
        flow::FinishOutput::Shown
    }

    fn again<E: flow::Files + flow::Network + flow::Process>(
        &self,
        input: flow::Again,
        _: &mut E,
    ) -> Exit {
        let kept = from_flow(&input.kept);
        let dir = match scratch("update") {
            Ok(d) => d,
            Err(e) => {
                eprintln!("axiom: {e}");
                return Exit::Partly;
            }
        };
        let status = match (input.from, kept.downloads.clone()) {
            (flow::Source::Downloads, Some(base)) => update_from_downloads(&kept, &base, &dir),
            _ => update_from_github(&kept, &dir),
        };
        let _ = fs::remove_dir_all(&dir);
        if status == 0 {
            Exit::Installed
        } else {
            Exit::Partly
        }
    }

    fn remembered<E: flow::Files>(&self, _: flow::Next, _: &mut E) -> flow::Kept {
        to_flow(
            &kept_file()
                .and_then(|f| fs::read_to_string(f).ok())
                .map(|t| read_kept(&t))
                .unwrap_or(Kept {
                    skill: true,
                    extension: true,
                    code: None,
                    downloads: None,
                }),
        )
    }

    fn present<E: flow::Files + flow::Process>(&self, _: flow::Machine, _: &mut E) -> flow::Choice {
        let machine = self.machine();
        let kept = kept_file().filter(|f| f.is_file());
        let skill = machine.skill_dir();
        let has_extension = machine.code.as_deref().is_some_and(|code| {
            quiet(Command::new(code).arg("--list-extensions"))
                .is_ok_and(|l| l.lines().any(|l| l.eq_ignore_ascii_case(EXTENSION_ID)))
        });
        let part = |id, there: bool, detail: String| flow::Part {
            id,
            mark: if there { Mark::On } else { Mark::Missing },
            detail: if there {
                detail
            } else {
                "not installed".into()
            },
        };
        let parts = vec![
            part(PartId::Command, true, machine.short(&machine.command)),
            part(
                PartId::Skill,
                fs::symlink_metadata(&skill).is_ok(),
                machine.short(&skill),
            ),
            part(
                PartId::Extension,
                has_extension,
                format!(
                    "{EXTENSION_ID} in {}",
                    machine.code.clone().unwrap_or_default()
                ),
            ),
            part(
                PartId::Kept,
                kept.is_some(),
                kept.as_deref()
                    .map(|f| machine.short(f))
                    .unwrap_or_default(),
            ),
        ];
        flow::Choice {
            screen: "leave".into(),
            here: flow::first(parts.clone()),
            parts,
        }
    }

    fn remove<E: flow::Files + flow::Process>(
        &self,
        input: flow::Removal,
        _: &mut E,
    ) -> flow::RemoveOutput {
        let machine = self.machine();
        let part = input.part;
        let result = remove(&machine, part);
        self.progress.borrow_mut().push((
            part,
            if result.is_ok() {
                Status::Done
            } else {
                Status::Failed
            },
        ));
        if self.tty.borrow().is_none() {
            match &result {
                Ok(detail) => eprintln!("axiom: removed {detail}"),
                Err(why) => eprintln!("axiom: {} was not removed: {why}", part.as_str()),
            }
        }
        if self.step(part, result) {
            flow::RemoveOutput::Done
        } else {
            flow::RemoveOutput::Failed
        }
    }
}
