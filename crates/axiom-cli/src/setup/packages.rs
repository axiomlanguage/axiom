use super::*;

/// The address of the downloads get.sh took the command from: https://, or
/// file:/// to try a copy; without a slash at the end.
pub(super) fn downloads() -> Option<String> {
    env::var("INSTALL_BASE")
        .ok()
        .and_then(|b| plain_address(&b))
}

pub(super) fn plain_address(text: &str) -> Option<String> {
    let text = text.trim_end_matches('/');
    let rest = text
        .strip_prefix("https://")
        .or_else(|| text.strip_prefix("file:///"))?;
    (!rest.is_empty()
        && rest
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "._~/:%-".contains(c)))
    .then(|| text.to_string())
}

/// One file of the downloads into `dir`, with curl.
fn download(base: &str, name: &str, dir: &Path) -> Result<PathBuf, String> {
    found("curl").ok_or("curl was not found")?;
    let file = dir.join(name);
    quiet(
        Command::new("curl")
            .args(["-fsSL", &format!("{base}/{name}"), "-o"])
            .arg(&file),
    )
    .map_err(|_| format!("{base}/{name} could not be fetched"))?;
    Ok(file)
}

/// Whether `file` is the one its `file.sha256` names.
fn matches_checksum(file: &Path) -> Result<bool, String> {
    let bytes = fs::read(file).map_err(|e| e.to_string())?;
    let mut sum = file.as_os_str().to_owned();
    sum.push(".sha256");
    let want = fs::read_to_string(PathBuf::from(sum)).map_err(|e| e.to_string())?;
    let have: String = sha256(&bytes).iter().map(|b| format!("{b:02x}")).collect();
    Ok(want.split_whitespace().next() == Some(have.as_str()))
}

/// The published extension package, fetched with the GitHub CLI as get.sh fetches it:
/// the one of the commit the install command runs for, else the newest.
fn fetch_extension(dir: &Path) -> Result<(PathBuf, String), String> {
    if let Some(base) = downloads() {
        let file = download(&base, "axiom.vsix", dir)?;
        download(&base, "axiom.vsix.sha256", dir)?;
        if !matches_checksum(&file)? {
            return Err(format!(
                "the extension at {base} does not match its checksum"
            ));
        }
        let build = env::var("INSTALL_COMMIT").unwrap_or_default();
        return Ok((file, format!("build {}", build.get(..12).unwrap_or("?"))));
    }
    found("gh").ok_or("the GitHub CLI was not found")?;
    let repository = env::var("INSTALL_REPOSITORY").unwrap_or_else(|_| REPOSITORY.into());
    let plain_name = |s: &str| {
        !s.is_empty()
            && s.chars()
                .all(|c| c.is_ascii_alphanumeric() || "_.-".contains(c))
    };
    match repository.split_once('/') {
        Some((owner, name)) if plain_name(owner) && plain_name(name) => {}
        _ => return Err(format!("'{repository}' is not owner/name")),
    }
    let exact = env::var("INSTALL_COMMIT")
        .ok()
        .filter(|c| c.len() >= 12 && c.chars().all(|c| c.is_ascii_hexdigit()))
        .map(|c| format!("build-{}", &c[..12]))
        .unwrap_or_default();
    let filter = format!(
        "[.[] | select(.tag_name | startswith(\"build-\")) | select(any(.assets[]; .name == \"axiom.vsix\"))] | sort_by([.created_at, .published_at]) | reverse | (map(select(.tag_name == \"{exact}\")) + .) | .[0].tag_name // \"\""
    );
    let tag = quiet(Command::new("gh").args([
        "api",
        &format!("repos/{repository}/releases?per_page=50"),
        "--jq",
        &filter,
    ]))?;
    if tag.is_empty() {
        return Err("no VS Code extension is published yet".into());
    }
    quiet(
        Command::new("gh")
            .args(["release", "download", &tag, "--repo", &repository, "--dir"])
            .arg(dir)
            .args(["--pattern", "axiom.vsix", "--pattern", "axiom.vsix.sha256"]),
    )?;
    let file = dir.join("axiom.vsix");
    if !matches_checksum(&file)? {
        return Err(format!(
            "the extension of {tag} does not match its checksum"
        ));
    }
    Ok((file, tag))
}

/// The extension into the VS Code that was found; one under a former id is left and named.
pub(super) fn install_extension(
    machine: &Machine,
    package: Option<&Path>,
) -> Result<String, String> {
    let code = machine
        .code
        .as_deref()
        .ok_or("VS Code was not found (no code-insiders, no code)")?;
    let dir = scratch("extension").map_err(|e| e.to_string())?;
    let result = (|| {
        let (file, from) = match package {
            Some(file) => (file.to_path_buf(), machine.short(file)),
            None => fetch_extension(&dir)?,
        };
        quiet(
            Command::new(code)
                .arg("--install-extension")
                .arg(&file)
                .arg("--force"),
        )?;
        // Nothing is removed unasked (2026-12-11): an extension under a former id
        // is left and named, with the command that removes it.
        let listed = quiet(Command::new(code).arg("--list-extensions")).unwrap_or_default();
        let left: Vec<_> = FORMER_EXTENSIONS
            .iter()
            .filter(|old| listed.lines().any(|l| l.eq_ignore_ascii_case(old)))
            .map(|old| format!("{code} --uninstall-extension {old}"))
            .collect();
        let left = if left.is_empty() {
            String::new()
        } else {
            format!(
                "; a former extension answers for the same files, remove it with: {}",
                left.join(" && ")
            )
        };
        Ok(format!("{EXTENSION_ID} into {code} ({from}){left}"))
    })();
    let _ = fs::remove_dir_all(&dir);
    result
}

/// get.sh of the downloads again, for the build they hold now.
pub(super) fn update_from_downloads(kept: &Kept, base: &str, dir: &Path) -> u8 {
    let commit = download(base, "build", dir)
        .and_then(|f| fs::read_to_string(f).map_err(|e| e.to_string()))
        .map(|t| t.lines().next().unwrap_or_default().trim().to_string());
    let commit = match commit {
        Ok(c) if c.len() == 40 && c.chars().all(|c| c.is_ascii_hexdigit()) => c,
        Ok(_) => {
            eprintln!("axiom: {base}/build names no build");
            return 1;
        }
        Err(why) => {
            eprintln!("axiom: {why}");
            return 1;
        }
    };
    let script = match download(base, "get.sh", dir) {
        Ok(s) => s,
        Err(why) => {
            eprintln!("axiom: {why}");
            return 1;
        }
    };
    if refuses_skill_alone(&script) {
        return 1;
    }
    if !only_skill() {
        eprintln!("axiom: updating from build {} at {base}", &commit[..12]);
    }
    let mut command = get_sh(kept, &script);
    command
        .env("INSTALL_BASE", base)
        .env("INSTALL_COMMIT", &commit);
    finish(command)
}

/// get.sh of the default branch, through the GitHub CLI.
pub(super) fn update_from_github(kept: &Kept, dir: &Path) -> u8 {
    if found("gh").is_none() {
        eprintln!("axiom: the GitHub CLI is needed and was not found: https://cli.github.com");
        return 1;
    }
    let api = |path: &str, jq: &str| quiet(Command::new("gh").args(["api", path, "--jq", jq]));
    let branch = match api(&format!("repos/{REPOSITORY}"), ".default_branch") {
        Ok(b) if !b.is_empty() => b,
        _ => {
            eprintln!("axiom: {REPOSITORY} was not found, or your GitHub sign-in may not read it");
            return 1;
        }
    };
    let commit = match api(&format!("repos/{REPOSITORY}/commits/{branch}"), ".sha") {
        Ok(c) if c.len() == 40 && c.chars().all(|c| c.is_ascii_hexdigit()) => c,
        _ => {
            eprintln!("axiom: {REPOSITORY} gave no commit for {branch}");
            return 1;
        }
    };
    let script = dir.join("get.sh");
    let fetched = quiet(Command::new("gh").args([
        "api",
        "-H",
        "Accept: application/vnd.github.raw",
        &format!("repos/{REPOSITORY}/contents/get.sh?ref={commit}"),
    ]))
    .and_then(|text| fs::write(&script, text).map_err(|e| e.to_string()));
    if let Err(why) = fetched {
        eprintln!("axiom: get.sh could not be fetched: {why}");
        return 1;
    }
    if refuses_skill_alone(&script) {
        return 1;
    }
    if !only_skill() {
        eprintln!(
            "axiom: updating from {REPOSITORY} at {} ({branch})",
            &commit[..12]
        );
    }
    let mut command = get_sh(kept, &script);
    command
        .env("INSTALL_REPOSITORY", REPOSITORY)
        .env("INSTALL_REF", &branch)
        .env("INSTALL_COMMIT", &commit);
    finish(command)
}

/// Whether a fetched get.sh knows the step for the skill alone. One that does not would
/// install everything again, which `axiom update --skill` must not do.
fn refuses_skill_alone(script: &Path) -> bool {
    let knows = fs::read_to_string(script)
        .map(|text| text.contains("AXIOM_ONLY"))
        .unwrap_or(false);
    if only_skill() && !knows {
        eprintln!(
            "axiom: the get.sh that was found is older than this command and cannot bring the skill alone up to date; nothing was changed. 'axiom update' installs the newest build with its skill"
        );
        return true;
    }
    false
}

/// bash running get.sh for the kept parts, into the folder of this command.
fn get_sh(kept: &Kept, script: &Path) -> Command {
    let bin = env::current_exe()
        .ok()
        .and_then(|p| p.canonicalize().ok())
        .and_then(|p| p.parent().map(Path::to_path_buf));
    let flag = |on: bool| if on { "1" } else { "0" };
    let mut command = Command::new("bash");
    command
        .arg(script)
        .env("AXIOM_YES", "1")
        .env("AXIOM_SKILLS", flag(kept.skill))
        .env("AXIOM_EXTENSION", flag(kept.extension))
        .env_remove("INSTALL_BASE")
        .env_remove("AXIOM_ONLY");
    if only_skill() {
        command.env("AXIOM_ONLY", "skill");
    }
    if let Some(bin) = bin {
        command.env("AXIOM_BIN_DIR", bin);
    }
    if let Some(code) = kept.code.clone().filter(|c| found(c).is_some()) {
        command.env("AXIOM_CODE", code);
    }
    command
}

fn finish(mut command: Command) -> u8 {
    match command.status() {
        Ok(s) if s.success() => 0,
        Ok(_) => 1,
        Err(e) => {
            eprintln!("axiom: bash: {e}");
            1
        }
    }
}
