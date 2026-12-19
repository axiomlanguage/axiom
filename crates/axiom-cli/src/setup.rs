//! `axiom setup`, `axiom update` and `axiom uninstall`: the parts of Axiom on this machine
//! besides the command itself (docs/sketch/58-terminal.axiom). The install command
//! (get.sh) puts the `axiom` command in place and hands over to `axiom setup`, which
//! installs the authoring skill and the VS Code extension and keeps the choice, so that
//! `axiom update` installs the same parts again.
//!
//! The screens are written in Axiom: setup.axiom, in the words of `axiom:terminal`, drawn
//! through its destination Terminal. This file holds what changes while a screen is shown
//! (which part is taken, where the cursor stands, how far a task is, what was found) and
//! gives it to the render; it writes no text of a screen itself. Without a terminal, or
//! with `--yes`, nothing is asked and each step is one line, as get.sh writes them.
//!
//! The run is written in Axiom too: setup.spec.axiom says the keys, the choice and the
//! order of the steps, and `axiom gen --to rust` writes it as setup_flow.rs (`mod flow`).
//! What touches the machine is left open there as the trait `flow::Open`; this file does
//! that trait (`Run`), reads the arguments and gives the exit code.

use crate::commands::{install_action, setup_plan, Command as Request, InstallAction};
use crate::guide::{PROBLEM_MODEL, SKILL};
use axiom_core::analysis::{analyze, Analysis};
use axiom_core::model::Source;
use axiom_core::render::{render_given, Given};
use axiom_core::stamp::sha256;
use flow::{Answer, Exit, Mark, PartId, Status};
use std::{
    cell::RefCell,
    env,
    fs::{self, File, OpenOptions},
    io::{self, IsTerminal, Read, Write},
    os::unix::io::AsRawFd,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{SystemTime, UNIX_EPOCH},
};

mod packages;
mod session;
mod terminal;
#[cfg(test)]
mod tests;

use packages::{
    downloads, install_extension, plain_address, update_from_downloads, update_from_github,
};
#[cfg(test)]
use session::given;
use session::{answer, Doing, Effects, Run};
use terminal::{Screens, Tty};

const SETUP_USAGE: &str =
    "Usage: axiom setup [--yes] [--no-skill] [--no-extension] [--skill on|off] [--extension on|off|FILE.vsix] [--code CLI] [--command DIR]\n       axiom setup --local-editor [off]";
const UPDATE_USAGE: &str = "Usage: axiom update [--skill]";
/// `axiom update --skill`: get.sh is run for the skill alone.
static ONLY_SKILL: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
fn only_skill() -> bool {
    ONLY_SKILL.load(std::sync::atomic::Ordering::Relaxed)
}
const UNINSTALL_USAGE: &str = "Usage: axiom uninstall [--yes]";

/// The run as setup.spec.axiom says it, written by `axiom gen` (see the head of that
/// file to write it again); a test fails when it no longer matches.
#[allow(unused_variables, unused_mut, clippy::all)]
#[path = "setup_flow.rs"]
#[rustfmt::skip]
mod flow;

const SCREENS: &str = include_str!("setup.axiom");
const SCREENS_URI: &str = "file:///axiom-setup/setup.axiom";
const REPOSITORY: &str = "DotNaos/axiom";
const EXTENSION_ID: &str = "DotNaos.axiom";
/// Report an older extension that handles the same files. Leave it installed.
const FORMER_EXTENSIONS: &[&str] = &["DotNaos.pseudocode"];

/// Every skill the part "skill" installs, by the name of its folder (2026-12-11). The first names the part: where its folder is, the part is there.
const SKILLS: &[(&str, &[(&str, &str)])] = &[("axiom", SKILL), ("problem-model", PROBLEM_MODEL)];

// What was found on this machine.

#[derive(Clone)]
struct Machine {
    home: PathBuf,
    /// The command that runs now.
    command: PathBuf,
    on_path: bool,
    code: Option<String>,
    npx: bool,
}

impl Machine {
    fn find(code: Option<String>) -> Machine {
        let home = env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
        let command = env::current_exe()
            .and_then(|p| p.canonicalize())
            .unwrap_or_else(|_| PathBuf::from("axiom"));
        let on_path = command.parent().is_some_and(|dir| {
            env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|p| p == dir)
        });
        let code = code
            .or_else(|| env::var("AXIOM_CODE").ok().filter(|c| !c.is_empty()))
            .or_else(|| {
                ["code-insiders", "code"]
                    .iter()
                    .find(|c| found(c).is_some())
                    .map(|c| c.to_string())
            })
            .filter(|c| found(c).is_some());
        Machine {
            home,
            command,
            on_path,
            code,
            npx: found("npx").is_some(),
        }
    }
    /// A path as a person reads it: the home folder as `~`.
    fn short(&self, path: &Path) -> String {
        match path.strip_prefix(&self.home) {
            Ok(rest) if !self.home.as_os_str().is_empty() => format!("~/{}", rest.display()),
            _ => path.display().to_string(),
        }
    }
    fn skill_dir(&self) -> PathBuf {
        self.skill_dir_of(SKILLS[0].0)
    }
    /// The folder of one of the skills setup installs.
    fn skill_dir_of(&self, name: &str) -> PathBuf {
        self.home.join(".agents/skills").join(name)
    }
    /// Where the skill is, and the agents whose skill folder holds it: only what is
    /// there, not what skills.sh may have meant to link.
    fn skill_detail(&self) -> String {
        let linked: Vec<_> = [
            (".claude", "Claude Code"),
            (".codex", "Codex"),
            (".cursor", "Cursor"),
        ]
        .into_iter()
        .filter(|(dir, _)| fs::symlink_metadata(self.home.join(dir).join("skills/axiom")).is_ok())
        .map(|(_, name)| name)
        .collect();
        let to = if linked.is_empty() {
            String::new()
        } else {
            format!(" → {}", linked.join(", "))
        };
        let more: String = SKILLS[1..]
            .iter()
            .map(|(name, _)| format!(", {name}"))
            .collect();
        format!("{}{more}{to}", self.short(&self.skill_dir()))
    }
    fn header(&self) -> String {
        format!("{} · axiom {}", platform(), env!("CARGO_PKG_VERSION"))
    }
}

/// This machine as get.sh names the published binaries: `darwin-arm64`, `linux-x86_64`.
fn platform() -> String {
    let os = match env::consts::OS {
        "macos" => "darwin",
        other => other,
    };
    let arch = match (os, env::consts::ARCH) {
        ("darwin", "aarch64") => "arm64",
        (_, other) => other,
    };
    format!("{os}-{arch}")
}

/// The file of a command on PATH.
fn found(name: &str) -> Option<PathBuf> {
    if name.contains('/') {
        return Path::new(name).is_file().then(|| PathBuf::from(name));
    }
    env::split_paths(&env::var_os("PATH")?)
        .map(|dir| dir.join(name))
        .find(|p| p.is_file())
}

/// Runs a command without showing its output; a failure says the last line it wrote.
fn quiet(command: &mut Command) -> Result<String, String> {
    let output = command
        .stdin(Stdio::null())
        .output()
        .map_err(|e| e.to_string())?;
    let said = |bytes: &[u8]| {
        String::from_utf8_lossy(bytes)
            .lines()
            .rev()
            .find(|l| !l.trim().is_empty())
            .unwrap_or("")
            .trim()
            .to_string()
    };
    if output.status.success() {
        Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
    } else {
        let why = said(&output.stderr);
        Err(if why.is_empty() {
            said(&output.stdout)
        } else {
            why
        })
    }
}

/// A folder of this run under the system's temporary folder, made new.
fn scratch(what: &str) -> io::Result<PathBuf> {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or_default();
    let dir = env::temp_dir().join(format!("axiom-{what}.{}.{stamp}", std::process::id()));
    fs::create_dir(&dir)?;
    Ok(dir)
}

// The kept choice: what `axiom setup` installed, so `axiom update` installs the same.

#[derive(Debug, PartialEq)]
struct Kept {
    skill: bool,
    extension: bool,
    code: Option<String>,
    /// The address of the downloads it came from (INSTALL_BASE), so an
    /// update takes them again; none for an install through the GitHub CLI.
    downloads: Option<String>,
}

fn kept_file() -> Option<PathBuf> {
    let config = env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))?;
    Some(config.join("axiom/setup.axiom"))
}

/// The kept choice as an Axiom file.
fn kept_text(kept: &Kept) -> String {
    let flag = |on: bool| if on { "on" } else { "off" };
    let mut text = format!(
        "// What `axiom setup` installed on this machine; `axiom update` installs the\n// same parts again, and `axiom uninstall` removes this file.\nskill = {}\nextension = {}\n",
        flag(kept.skill),
        flag(kept.extension)
    );
    if let Some(code) = &kept.code {
        text.push_str(&format!(
            "code = {}\n",
            serde_json::to_string(code).unwrap_or_default()
        ));
    }
    if let Some(base) = &kept.downloads {
        text.push_str(&format!(
            "downloads = {}\n",
            serde_json::to_string(base).unwrap_or_default()
        ));
    }
    text
}

/// The kept choice, read as Axiom: the values at the top of the file.
fn read_kept(text: &str) -> Kept {
    let model = axiom_core::parser::parse_source(Source {
        uri: "file:///axiom-setup/kept.axiom".into(),
        text: text.into(),
        group: None,
    });
    let value = |name: &str| {
        model
            .declarations
            .iter()
            .find(|d| d.kind == "value" && d.scope.is_empty() && d.name == name)
            .and_then(|d| d.value.as_ref())
            .and_then(|tokens| tokens.iter().find(|t| t.kind != "newline"))
            .map(|t| {
                if t.kind == "string" {
                    serde_json::from_str::<String>(&t.text).unwrap_or_default()
                } else {
                    t.text.clone()
                }
            })
    };
    Kept {
        skill: value("skill").as_deref() != Some("off"),
        extension: value("extension").as_deref() != Some("off"),
        code: value("code").filter(|c| !c.is_empty()),
        downloads: value("downloads").and_then(|b| plain_address(&b)),
    }
}

fn keep(kept: &Kept) -> Result<PathBuf, String> {
    let file = kept_file().ok_or("no home folder")?;
    let dir = file.parent().ok_or("no folder")?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let stage = dir.join(format!(".setup.axiom.{}", std::process::id()));
    fs::write(&stage, kept_text(kept)).map_err(|e| e.to_string())?;
    fs::rename(&stage, &file).map_err(|e| e.to_string())?;
    Ok(file)
}

// Installing.

/// What stands in the installed skill folder and is no file of the skill: a person's own.
enum Own {
    File(Vec<u8>),
    Link(PathBuf),
}

/// The files and links in the skill folder that are no part of the skill. skills.sh
/// replaces the folder when it installs, and nothing of a person's is removed unasked
/// (2026-12-11), so they are read before and put back after.
fn own_in(dir: &Path, files: &[(&str, &str)]) -> Vec<(PathBuf, Own)> {
    fn walk(root: &Path, dir: &Path, files: &[(&str, &str)], out: &mut Vec<(PathBuf, Own)>) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let (Ok(meta), Ok(rel)) = (fs::symlink_metadata(&path), path.strip_prefix(root)) else {
                continue;
            };
            if meta.is_dir() {
                walk(root, &path, files, out);
            } else if meta.file_type().is_symlink() {
                if let Ok(to) = fs::read_link(&path) {
                    out.push((rel.to_path_buf(), Own::Link(to)));
                }
            } else if !files.iter().any(|(part, _)| Path::new(part) == rel) {
                if let Ok(bytes) = fs::read(&path) {
                    out.push((rel.to_path_buf(), Own::File(bytes)));
                }
            }
        }
    }
    let mut out = Vec::new();
    if fs::symlink_metadata(dir).is_ok_and(|m| m.is_dir()) {
        walk(dir, dir, files, &mut out);
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

/// Puts back what `own_in` read, where it is no longer there; how many it put back.
fn put_back(dir: &Path, own: &[(PathBuf, Own)]) -> usize {
    let mut count = 0;
    for (rel, what) in own {
        let target = dir.join(rel);
        if fs::symlink_metadata(&target).is_ok() {
            continue;
        }
        if let Some(parent) = target.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let done = match what {
            Own::File(bytes) => fs::write(&target, bytes).is_ok(),
            Own::Link(to) => std::os::unix::fs::symlink(to, &target).is_ok(),
        };
        count += usize::from(done);
    }
    count
}

/// The skills into ~/.agents/skills (axiom and problem-model): with skills.sh when npx is
/// there, which links each agent's skill folder to that one copy, else written there
/// directly.
fn install_skill(machine: &Machine) -> Result<String, String> {
    let dir = scratch("skill").map_err(|e| e.to_string())?;
    let result = (|| {
        for &(name, files) in SKILLS {
            let skill = dir.join(name);
            for (path, text) in files {
                let target = skill.join(path);
                fs::create_dir_all(target.parent().unwrap_or(&skill)).map_err(|e| e.to_string())?;
                fs::write(&target, text).map_err(|e| e.to_string())?;
            }
        }
        if machine.npx {
            let npx = |args: &[&str]| {
                let mut c = Command::new("npx");
                c.args(["--yes", "skills"]).args(args).current_dir(&dir);
                c.env("DISABLE_TELEMETRY", "1").env("DO_NOT_TRACK", "1");
                c
            };
            for &(name, files) in SKILLS {
                let from = dir.join(name).to_string_lossy().into_owned();
                let installed = machine.skill_dir_of(name);
                let own = own_in(&installed, files);
                let added = quiet(&mut npx(&[
                    "add", &from, "--skill", name, "--global", "--yes", "--quiet",
                ]));
                put_back(&installed, &own);
                added.map_err(|why| format!("skills.sh: {name}: {why}"))?;
            }
            Ok(machine.skill_detail())
        } else {
            for &(name, files) in SKILLS {
                let target = machine.skill_dir_of(name);
                for (path, text) in files {
                    let file = target.join(path);
                    fs::create_dir_all(file.parent().unwrap_or(&target))
                        .map_err(|e| e.to_string())?;
                    fs::write(&file, text).map_err(|e| e.to_string())?;
                }
            }
            Ok(format!(
                "{} (npx was not found, so without skills.sh)",
                machine.skill_detail()
            ))
        }
    })();
    let _ = fs::remove_dir_all(&dir);
    result
}

/// The running command put at `target`, through a copy beside it that is then
/// renamed, so a run of the file that was there goes on. Nothing to do when it
/// runs from there already.
fn place_command(target: &Path) -> Result<PathBuf, String> {
    let from = env::current_exe()
        .and_then(|p| p.canonicalize())
        .map_err(|e| e.to_string())?;
    let dir = target.parent().ok_or("no folder")?;
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    if target.canonicalize().is_ok_and(|t| t == from) {
        return Ok(target.to_path_buf());
    }
    let stage = dir.join(format!(".axiom.{}", std::process::id()));
    fs::copy(&from, &stage).map_err(|e| e.to_string())?;
    let placed = (|| {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&stage, fs::Permissions::from_mode(0o755))?;
        fs::rename(&stage, target)
    })();
    if let Err(e) = placed {
        let _ = fs::remove_file(&stage);
        return Err(e.to_string());
    }
    Ok(target.to_path_buf())
}

/// One part taken off the machine.
fn remove(machine: &Machine, part: PartId) -> Result<String, String> {
    match part {
        PartId::Extension => {
            let code = machine.code.as_deref().ok_or("VS Code was not found")?;
            quiet(Command::new(code).args(["--uninstall-extension", EXTENSION_ID]))?;
            Ok(format!("{EXTENSION_ID} from {code}"))
        }
        PartId::Skill => {
            for &(name, _) in SKILLS {
                let skill = machine.skill_dir_of(name);
                if machine.npx {
                    let _ = quiet(
                        Command::new("npx")
                            .args(["--yes", "skills", "remove", name, "--global", "--yes"])
                            .env("DISABLE_TELEMETRY", "1")
                            .env("DO_NOT_TRACK", "1"),
                    );
                }
                // What skills.sh left, or a copy written without it: a link is removed
                // as a link, never followed.
                match fs::symlink_metadata(&skill) {
                    Ok(m) if m.file_type().is_symlink() => fs::remove_file(&skill),
                    Ok(_) => fs::remove_dir_all(&skill),
                    Err(_) => Ok(()),
                }
                .map_err(|e| e.to_string())?;
            }
            Ok(machine.skill_detail())
        }
        PartId::Kept => {
            let file = kept_file().filter(|f| f.is_file()).ok_or("nothing kept")?;
            fs::remove_file(&file).map_err(|e| e.to_string())?;
            Ok(machine.short(&file))
        }
        PartId::Command => {
            let file = &machine.command;
            if file.file_name().and_then(|n| n.to_str()) != Some("axiom") {
                return Err(format!(
                    "{} is not named axiom; it was left",
                    machine.short(file)
                ));
            }
            crate::local_editor::remove(&machine.home, file)?;
            fs::remove_file(file).map_err(|e| e.to_string())?;
            Ok(machine.short(file))
        }
        PartId::App => Err("the app is not published yet".into()),
    }
}

/// The exit code of a run: 0 = done, 1 = a part was not, 2 = usage, 130 = left.
fn code(exit: Exit) -> u8 {
    match exit {
        Exit::Installed => 0,
        Exit::Partly => 1,
        Exit::Usage => 2,
        Exit::Left => 130,
    }
}

/// `axiom setup`: the arguments read, then the run of setup.spec.axiom.
pub fn run(args: &[String]) -> u8 {
    match install_action(Request::Install, args.to_vec()) {
        InstallAction::StartEditor => return editor(&Machine::find(None)),
        InstallAction::StopEditor => {
            let machine = Machine::find(None);
            if let Err(why) = crate::local_editor::remove(&machine.home, &machine.command) {
                eprintln!("axiom: could not stop the local editor ({why})");
                return 1;
            }
            return 0;
        }
        InstallAction::ShowHelp => {
            println!("{SETUP_USAGE}");
            return 0;
        }
        InstallAction::SetUp => {}
        _ => return 2,
    }
    let plan = setup_plan(args.to_vec());
    if !plan.valid {
        eprintln!("{SETUP_USAGE}");
        return 2;
    }
    let package = crate::argument(args, plan.package_file).map(PathBuf::from);
    let options = flow::Options {
        quiet: answer(plan.quiet),
        skill: answer(plan.skill),
        extension: answer(plan.extension),
        code: plan.code,
        place: plan.place,
    };
    if !options.code.is_empty() && found(&options.code).is_none() {
        eprintln!("axiom: the VS Code CLI '{}' was not found", options.code);
        return 2;
    }
    let code_cli = Some(options.code.clone()).filter(|c| !c.is_empty());
    let run = Run::new(Doing::Setup, code_cli, package);
    let exit = flow::setup(options, &mut Effects, &run);
    let placed = run
        .progress
        .borrow()
        .contains(&(PartId::Command, Status::Done));
    let machine = run.machine();
    drop(run);
    if exit == Exit::Left {
        eprintln!("axiom: nothing more was installed");
    } else if placed && env::var_os("AXIOM_LOCAL_EDITOR").as_deref() != Some("0".as_ref()) {
        // The command and the other parts remain usable without a login session.
        editor(&machine);
    }
    code(exit)
}

fn editor(machine: &Machine) -> u8 {
    if crate::serve::held("index.html").is_none() {
        eprintln!("axiom: no editor page in this build. Install a build with the editor to use axiom.localhost.");
        return 1;
    }
    match crate::local_editor::install(&machine.home, &machine.command) {
        Ok(url) => {
            eprintln!("axiom: local editor at {url}");
            0
        }
        Err(why) => {
            eprintln!("axiom: local editor unavailable ({why}). Retry with 'axiom setup --local-editor' or run 'axiom serve <folder> --port 4872 --allow-host axiom.localhost'.");
            1
        }
    }
}

/// `axiom update`: runs the install command again for the parts that were kept, from the
/// downloads it came from or through the GitHub CLI, so the newest build replaces this one.
/// `axiom update --skill` leaves the command and the extension as they are and brings the
/// files of the installed skill to those of the repository: get.sh writes the ones that
/// differ, removes nothing, and writes nothing when run again.
pub fn update(args: &[String]) -> u8 {
    match install_action(Request::Upgrade, args.to_vec()) {
        InstallAction::UpdateAll => {}
        InstallAction::UpdateSkill => {
            ONLY_SKILL.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        _ => {
            eprintln!("{UPDATE_USAGE}");
            return 2;
        }
    }
    let run = Run::new(Doing::Setup, None, None);
    code(flow::update(flow::Next::Next, &mut Effects, &run))
}

/// `axiom uninstall`: removes what `axiom setup` installed, and the command last.
pub fn uninstall(args: &[String]) -> u8 {
    let quiet = match install_action(Request::RemoveInstall, args.to_vec()) {
        InstallAction::AskRemoval => Answer::No,
        InstallAction::RemoveQuietly => Answer::Yes,
        _ => {
            eprintln!("{UNINSTALL_USAGE}");
            return 2;
        }
    };
    let run = Run::new(Doing::Uninstall, None, None);
    let exit = flow::uninstall(flow::Leaving { quiet }, &mut Effects, &run);
    drop(run);
    match exit {
        Exit::Usage => {
            eprintln!("axiom: nothing was removed; without a terminal to ask in, say --yes")
        }
        Exit::Left => eprintln!("axiom: nothing was removed"),
        _ => {}
    }
    code(exit)
}
