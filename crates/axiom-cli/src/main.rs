// Bounded filesystem adapter for the platform-independent Axiom core.
#[cfg(axiom_driver)]
mod compiler;
use axiom_cli::{
    commands::{self, Command},
    deltas, fmt, gen, guide,
    paths::{self, language, policy, BUDGET},
    say, view,
};
#[cfg(unix)]
use axiom_cli::{invite, mcp, serve, setup, workspace};
use axiom_core::{
    analysis::{analyze_documents, analyze_documents_strict},
    configuration::inspect_project_configuration,
    imports::{relative_import, source_endings, FileEdit, FileRead},
    model::{DocumentModel, Finding, Source},
    parser::{parse_source, parse_source_in, parse_source_strict_in},
    settings, spelling,
    surface::{self, Shown, Surface},
    syntax::Notation,
    traceability::{
        analyze_implementation_anchors, implementation_target_uri, parse_implementation_anchors,
        ImplementationSource,
    },
};
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet, VecDeque},
    env, fs,
    io::{self, Read, Write},
    path::{Component, Path, PathBuf},
    process::ExitCode,
};
#[derive(Serialize)]
struct Error {
    path: String,
    code: String,
    message: String,
}
#[derive(Serialize)]
struct LocatedFinding {
    uri: String,
    #[serde(flatten)]
    finding: Finding,
}
#[derive(Serialize)]
struct Report {
    version: u8,
    findings: Vec<LocatedFinding>,
    errors: Vec<Error>,
    #[serde(skip)]
    locations: BTreeMap<String, SourceLocations>,
    #[serde(skip)]
    drafts: Vec<String>,
}
struct SourceLocations {
    path: PathBuf,
    line_starts: Vec<usize>,
    length: usize,
}
impl SourceLocations {
    fn new(path: PathBuf, text: &str) -> Self {
        let mut line_starts = vec![0];
        let mut length = 0;
        for c in text.chars() {
            length += c.len_utf16();
            if c == '\n' {
                line_starts.push(length);
            }
        }
        Self {
            path,
            line_starts,
            length,
        }
    }
    fn position(&self, offset: usize) -> (usize, usize) {
        let offset = offset.min(self.length);
        let line = self.line_starts.partition_point(|start| *start <= offset) - 1;
        (line + 1, offset - self.line_starts[line] + 1)
    }
}
impl Report {
    fn empty() -> Self {
        Self {
            version: 1,
            findings: vec![],
            errors: vec![],
            locations: BTreeMap::new(),
            drafts: Vec::new(),
        }
    }
    fn status(&self, strict: bool) -> u8 {
        let error = self
            .findings
            .iter()
            .any(|item| item.finding.severity == "error");
        let incomplete = strict
            && self
                .findings
                .iter()
                .any(|item| commands::unverified_code(item.finding.code.clone()));
        commands::check_exit(
            strict,
            !self.errors.is_empty(),
            error,
            incomplete,
            !self.drafts.is_empty(),
        ) as u8
    }
    fn error(&mut self, path: &Path, code: &str, message: impl Into<String>) {
        self.errors.push(Error {
            path: path.to_string_lossy().into(),
            code: code.into(),
            message: message.into(),
        });
    }
}
fn uri(path: &Path) -> String {
    url::Url::from_file_path(path)
        .expect("absolute filesystem path")
        .into()
}
fn normalized(path: &Path) -> PathBuf {
    let mut p = PathBuf::new();
    for c in path.components() {
        match c {
            Component::ParentDir => {
                p.pop();
            }
            Component::CurDir => {}
            other => p.push(other.as_os_str()),
        }
    }
    p
}
fn reject_symlink(path: &Path) -> io::Result<()> {
    let mut current = PathBuf::new();
    let mut components = path.components();
    while let Some(c) = components.next() {
        current.push(c.as_os_str());
        let metadata = fs::symlink_metadata(&current).map_err(|error| {
            if error.kind() == io::ErrorKind::NotFound
                && components.clone().any(|c| c == Component::ParentDir)
            {
                io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "cannot traverse a missing path component before '..'",
                )
            } else {
                error
            }
        })?;
        if metadata.file_type().is_symlink() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "symbolic links are not followed",
            ));
        }
    }
    Ok(())
}
// Nonblocking opens prevent a concurrently replaced FIFO from hanging the checker.
fn open_source(path: &Path) -> io::Result<fs::File> {
    let mut options = fs::OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let file = options.open(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "source must be a regular file",
        ));
    }
    Ok(file)
}
struct Loader {
    strict: bool,
    root: PathBuf,
    group: String,
    queue: VecDeque<(PathBuf, bool)>,
    seen: BTreeSet<PathBuf>,
    scheduled: BTreeSet<PathBuf>,
    walked: BTreeSet<PathBuf>,
    total: usize,
    documents: Vec<DocumentModel>,
    implementations: Vec<ImplementationSource>,
    stored_surface: Surface,
    /// The words the folder writes for signs.
    notation: Notation,
    source_maps: BTreeMap<String, (SourceLocations, Vec<Option<Shown>>)>,
    report: Report,
}
impl Loader {
    fn new(root: PathBuf, strict: bool, stored_surface: Surface) -> Self {
        Self {
            strict,
            group: uri(&root),
            notation: folder_notation(&root),
            root,
            queue: VecDeque::new(),
            seen: BTreeSet::new(),
            scheduled: BTreeSet::new(),
            walked: BTreeSet::new(),
            total: 0,
            documents: vec![],
            implementations: vec![],
            stored_surface,
            source_maps: BTreeMap::new(),
            report: Report::empty(),
        }
    }

    // Bound the queue before append. A raw path with ".." still needs
    // its own link checks even when its normalized name was seen.
    fn schedule(&mut self, path: PathBuf, optional: bool) {
        if self.scheduled.len() > BUDGET.entries as usize || !self.scheduled.insert(path.clone()) {
            return;
        }
        if self.scheduled.len() > BUDGET.entries as usize {
            self.report
                .error(&path, "limit", "dependency count exceeds 10000");
            return;
        }
        self.queue.push_back((path, optional));
    }

    fn discover(&mut self, dir: &Path, depth: usize, count: &mut usize) {
        if depth > BUDGET.levels as usize {
            self.report
                .error(dir, "limit", "directory depth exceeds 64");
            return;
        }
        // A continuation directory may already be part of the initial walk.
        if !self.walked.insert(dir.to_owned()) {
            return;
        }
        let entries = match fs::read_dir(dir) {
            Ok(e) => e,
            Err(e) => {
                self.report.error(dir, "io", e.to_string());
                return;
            }
        };
        let mut paths = vec![];
        for entry in entries {
            *count += 1;
            if *count > BUDGET.entries as usize {
                self.report
                    .error(dir, "limit", "workspace exceeds 10000 directory entries");
                return;
            }
            match entry {
                Ok(e) => paths.push(e.path()),
                Err(e) => self.report.error(dir, "io", e.to_string()),
            }
        }
        paths.sort();
        for path in paths {
            if path.file_name().is_some_and(paths::excluded) {
                continue;
            }
            let metadata = match fs::symlink_metadata(&path) {
                Ok(m) => m,
                Err(e) => {
                    self.report.error(&path, "io", e.to_string());
                    continue;
                }
            };
            if metadata.is_dir() {
                self.discover(&path, depth + 1, count);
                if *count > BUDGET.entries as usize {
                    return;
                }
            } else if matches!(
                policy(&path).reading,
                FileRead::CheckBody | FileRead::AnchorsOnly | FileRead::AnchorsAndModule
            ) {
                if metadata.file_type().is_symlink() || !metadata.is_file() {
                    self.report.error(
                        &path,
                        "unsupported-file",
                        "source must be a regular non-symlink file",
                    );
                } else {
                    self.schedule(path, false);
                }
            }
        }
    }
    fn enqueue_import(&mut self, source: &Path, specifier: &str) {
        if !relative_import(specifier) || Path::new(specifier).extension().is_none() {
            return;
        }
        // Keep the original components until checked. Collapsing link/.. would
        // erase a symlink and could select a different physical input.
        let path = source.parent().unwrap().join(specifier);
        if !normalized(&path).starts_with(&self.root) {
            self.report.error(
                &path,
                "outside-root",
                "relative dependency leaves the selected workspace root",
            );
            return;
        }
        self.schedule(path, true);
    }
    fn load(&mut self) {
        while let Some((path, optional)) = self.queue.pop_front() {
            if let Err(e) = reject_symlink(&path) {
                if optional && e.kind() == io::ErrorKind::NotFound {
                    continue;
                }
                self.report.error(&path, "io", e.to_string());
                continue;
            }
            let path = normalized(&path);
            if !self.seen.insert(path.clone()) {
                continue;
            }
            let metadata = match fs::metadata(&path) {
                Ok(m) => m,
                Err(e) => {
                    if !optional || e.kind() != io::ErrorKind::NotFound {
                        self.report.error(&path, "io", e.to_string());
                    }
                    continue;
                }
            };
            if !metadata.is_file() {
                self.report
                    .error(&path, "unsupported-file", "source must be a regular file");
                continue;
            }
            if metadata.len() > BUDGET.file_bytes as u64 {
                self.report.error(&path, "limit", "source exceeds 2 MiB");
                continue;
            }
            let file = match open_source(&path) {
                Ok(f) => f,
                Err(e) => {
                    self.report.error(&path, "io", e.to_string());
                    continue;
                }
            };
            let mut bytes = vec![];
            if let Err(e) = file
                .take(BUDGET.file_bytes as u64 + 1)
                .read_to_end(&mut bytes)
            {
                self.report.error(&path, "io", e.to_string());
                continue;
            }
            self.total += bytes.len();
            if !commands::fits_read(bytes.len() as i64, self.total as i64) {
                self.report.error(
                    &path,
                    "limit",
                    "read exceeds file or 64 MiB workspace limit",
                );
                break;
            }
            let text = match String::from_utf8(bytes) {
                Ok(t) => t,
                Err(_) => {
                    self.report
                        .error(&path, "encoding", "source is not valid UTF-8");
                    continue;
                }
            };
            self.report
                .locations
                .insert(uri(&path), SourceLocations::new(path.clone(), &text));
            let use_file = policy(&path);
            if matches!(
                use_file.reading,
                FileRead::AnchorsOnly | FileRead::AnchorsAndModule
            ) {
                // A `.jsx` file can be imported as a renderer: besides being
                // code, it is one module nothing is read of, so that its
                // import is not reported as missing.
                if use_file.reading == FileRead::AnchorsAndModule {
                    self.documents.push(parse_source(Source {
                        uri: uri(&path),
                        text: text.clone(),
                        group: Some(self.group.clone()),
                    }));
                }
                let source = ImplementationSource {
                    uri: uri(&path),
                    text,
                    group: self.group.clone(),
                };
                for anchor in parse_implementation_anchors(&source) {
                    if implementation_target_uri(&source, &anchor).is_some() {
                        self.enqueue_import(&path, anchor.specifier.as_ref().unwrap());
                    }
                }
                self.implementations.push(source);
            } else {
                let file_uri = uri(&path);
                let is_settings = path.parent() == Some(self.root.as_path())
                    && path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .is_some_and(settings::is_settings);
                let ordinary = use_file.reading == FileRead::CheckBody && !is_settings;
                let text = if ordinary && self.stored_surface != Surface::Braces {
                    match surface::parse(self.stored_surface, &text) {
                        Ok(parsed) => {
                            self.source_maps.insert(
                                file_uri.clone(),
                                (
                                    SourceLocations::new(path.clone(), &parsed.stored),
                                    parsed.map,
                                ),
                            );
                            parsed.stored
                        }
                        Err(error) if error.code == "draft" => text,
                        Err(error) => {
                            self.report.findings.push(LocatedFinding {
                                uri: file_uri,
                                finding: error.finding(),
                            });
                            continue;
                        }
                    }
                } else {
                    text
                };
                let source = Source {
                    uri: file_uri,
                    text,
                    group: Some(self.group.clone()),
                };
                // The settings file is written in the signs of the language.
                let notation = if !ordinary {
                    Notation::default()
                } else {
                    self.notation.clone()
                };
                let document = if self.strict {
                    parse_source_strict_in(source, &notation)
                } else {
                    parse_source_in(source, &notation)
                };
                for import in &document.imports {
                    if import.complete {
                        if let Some(specifier) = &import.specifier {
                            self.enqueue_import(&path, specifier);
                        }
                    }
                }
                self.documents.push(document);
                // A folder of the file's own name goes on with what the file
                // declares (`home/` with `home.axiom`), so it is read too.
                if use_file.editing == FileEdit::StoredForm {
                    let folder = path.with_extension("");
                    if fs::symlink_metadata(&folder).is_ok_and(|m| m.is_dir()) {
                        let mut count = 0;
                        self.discover(&folder, 0, &mut count);
                    }
                    // And the file whose instance the file's own folder goes
                    // on with (`private.axiom` for `private/home.axiom`), so
                    // what a file stands in is read too (sketch 44).
                    if let Some(dir) = path.parent().filter(|d| *d != self.root.as_path()) {
                        if let (Some(above), Some(name)) =
                            (dir.parent(), dir.file_name().and_then(|n| n.to_str()))
                        {
                            for ext in source_endings() {
                                let owner = above.join(format!("{name}{ext}"));
                                if owner.starts_with(&self.root)
                                    && fs::symlink_metadata(&owner).is_ok_and(|m| m.is_file())
                                {
                                    self.schedule(owner, true);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
fn run(args: Vec<String>, strict: bool, json: bool) -> (Report, bool) {
    let mut report = Report::empty();
    let plan = commands::check_plan(args, strict);
    if !plan.valid {
        report.error(
            Path::new(""),
            "usage",
            "Usage: axiom check <directory|file.axiom|file.ax|file.pseudo> [--json]",
        );
        return (report, json);
    }
    let cwd = match env::current_dir() {
        Ok(p) => p,
        Err(e) => {
            report.error(Path::new("."), "io", e.to_string());
            return (report, json);
        }
    };
    let target = cwd.join(&plan.path);
    if let Err(e) = reject_symlink(&target) {
        report.error(&target, "io", e.to_string());
        return (report, json);
    }
    let target = normalized(&target);
    let metadata = match fs::metadata(&target) {
        Ok(m) => m,
        Err(e) => {
            report.error(&target, "io", e.to_string());
            return (report, json);
        }
    };
    if !metadata.is_dir() && !language(&target) {
        report.error(
            &target,
            "usage",
            "target must be a directory, .axiom, .ax or .pseudo file",
        );
        return (report, json);
    }
    let root = if metadata.is_dir() {
        target.clone()
    } else if target.starts_with(&cwd) {
        cwd
    } else {
        target.parent().unwrap().to_path_buf()
    };
    let stored_surface = axiom_cli::folder::settings(&root)
        .and_then(|settings| settings.stored)
        .and_then(|name| Surface::from_name(&name))
        .unwrap_or(Surface::Braces);
    let mut loader = Loader::new(root, strict, stored_surface);
    if metadata.is_dir() {
        loader.discover(&target, 0, &mut 0);
    } else {
        loader.schedule(target, false);
        // One file is held to the settings of its folder too.
        for name in settings::FILES {
            loader.schedule(loader.root.join(name), true);
        }
    }
    loader.load();
    loader
        .documents
        .sort_by(|a, b| a.source.uri.cmp(&b.source.uri));
    let analysis = if strict {
        analyze_documents_strict(loader.documents)
    } else {
        analyze_documents(loader.documents)
    };
    loader.report.drafts = analysis
        .documents
        .iter()
        .filter(|d| d.draft == Some(true))
        .map(|d| d.source.uri.clone())
        .collect();
    // Match the IDE publication path: the snapshot includes core findings once
    // alongside profile warnings, and draft-file diagnostics remain suppressed.
    let configuration = inspect_project_configuration(&analysis, None);
    let checked_uris: BTreeSet<_> = analysis
        .documents
        .iter()
        .filter(|d| d.draft != Some(true))
        .map(|d| d.source.uri.as_str())
        .collect();
    for finding in configuration.findings() {
        if checked_uris.contains(finding.uri.as_str()) {
            loader.report.findings.push(LocatedFinding {
                uri: finding.uri,
                finding: finding.finding,
            });
        }
    }
    // The settings of the folder (crates/axiom-core/src/settings.rs): what its
    // `axiom.axiom` says about names, texts and file names holds for every
    // file of the language that was read, except for the settings themselves.
    let held = settings::FILES.iter().find_map(|name| {
        let at = uri(&loader.root.join(name));
        let read = settings::read(analysis.documents.iter().find(|d| d.source.uri == at)?)?;
        Some((at, read))
    });
    if let Some((at, read)) = held {
        let mut found: Vec<(String, Finding)> = read
            .findings
            .into_iter()
            .map(|finding| (at.clone(), finding))
            .collect();
        let dictionary = if read.settings.spelling {
            let language = read.settings.language.as_deref().unwrap_or("en");
            let file = loader.root.join(format!("axiom.{language}.words"));
            match view::read(&file.to_string_lossy()).map(|text| spelling::dictionary(&text)) {
                Ok(words) if !words.is_empty() => Some(words),
                _ => {
                    found.push((
                        at.clone(),
                        Finding {
                            start: 0,
                            end: 0,
                            code: "spelling-dictionary".into(),
                            severity: "warning".into(),
                            message: format!(
                                "Spelling is on; add a UTF-8 word list at axiom.{language}.words"
                            ),
                        },
                    ));
                    None
                }
            }
        } else {
            None
        };
        for (file, location) in &loader.report.locations {
            if *file == at || !checked_uris.contains(file.as_str()) || !language(&location.path) {
                continue;
            }
            let name = location
                .path
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            found.extend(
                settings::file_name(&read.settings, &name)
                    .into_iter()
                    .chain(settings::check(&read.settings, &analysis, file))
                    .map(|finding| (file.clone(), finding)),
            );
            if let Some(dictionary) = &dictionary {
                found.extend(
                    spelling::check(&analysis, file, dictionary, &read.settings.words)
                        .into_iter()
                        .map(|finding| (file.clone(), finding)),
                );
            }
        }
        for (uri, finding) in found {
            loader.report.findings.push(LocatedFinding { uri, finding });
        }
    }
    let trace = analyze_implementation_anchors(loader.implementations, &analysis);
    for (uri, findings) in trace.findings {
        for finding in findings {
            loader.report.findings.push(LocatedFinding {
                uri: uri.clone(),
                finding,
            });
        }
    }
    for entry in &mut loader.report.findings {
        if let (Some((canonical, map)), Some(original)) = (
            loader.source_maps.get(&entry.uri),
            loader.report.locations.get(&entry.uri),
        ) {
            let translate = |offset| {
                let (row, column) = canonical.position(offset);
                let mapped = map
                    .get(row - 1)
                    .and_then(Option::as_ref)
                    .or_else(|| map.iter().take(row).rev().flatten().next());
                mapped.map_or(0, |line| {
                    let start = original.line_starts[line.line];
                    let end = original
                        .line_starts
                        .get(line.line + 1)
                        .map_or(original.length, |n| n - 1);
                    commands::source_offset(
                        start as i64,
                        end as i64,
                        line.shown_indent as i64,
                        line.stored_indent as i64,
                        (column - 1) as i64,
                    ) as usize
                })
            };
            entry.finding.start = translate(entry.finding.start);
            entry.finding.end = translate(entry.finding.end).max(entry.finding.start);
        }
    }
    loader.report.findings.sort_by(|a, b| {
        (
            &a.uri,
            a.finding.start,
            a.finding.end,
            &a.finding.code,
            &a.finding.message,
        )
            .cmp(&(
                &b.uri,
                b.finding.start,
                b.finding.end,
                &b.finding.code,
                &b.finding.message,
            ))
    });
    loader
        .report
        .errors
        .sort_by(|a, b| (&a.path, &a.code, &a.message).cmp(&(&b.path, &b.code, &b.message)));
    loader
        .report
        .errors
        .dedup_by(|a, b| a.path == b.path && a.code == b.code && a.message == b.message);
    (loader.report, json)
}
const RENDER_USAGE: &str =
    "Usage: axiom render <file> [structure] [--to <file>|axiom:<name> [destination]]\n       axiom render <file.md>";
/// The folder that holds every one of `paths`.
fn common(paths: &[PathBuf]) -> PathBuf {
    let mut shared: Vec<Component> = paths[0].parent().unwrap().components().collect();
    for path in &paths[1..] {
        let other: Vec<Component> = path.parent().unwrap().components().collect();
        let same = shared
            .iter()
            .zip(&other)
            .take_while(|(a, b)| a == b)
            .count();
        shared.truncate(same);
    }
    shared.iter().collect()
}
/// `axiom render`: a structure of one file written out through a destination
/// of another (crates/axiom-core/src/render.rs). Both are read with what they
/// import. The result goes to standard output, what could not be written out
/// to standard error. Exit 0 = rendered, 1 = rendered with something left
/// out or nothing to render, 2 = usage or input error.
fn render(args: &[String]) -> u8 {
    use commands::Drawing;
    let plan = commands::drawing_plan(args.to_vec(), false);
    if plan.drawing == Drawing::BadDrawing {
        eprintln!("{RENDER_USAGE}");
        return 2;
    }
    let Some((from, rest)) = usize::try_from(plan.split)
        .ok()
        .and_then(|at| args.split_at_checked(at))
    else {
        return 2;
    };
    let to = rest.get(1..).unwrap_or_default();
    let library = if plan.drawing == Drawing::LibraryDrawing {
        let name = &to[0];
        let Some(uri) =
            axiom_core::library::uri_of(name).filter(|uri| axiom_core::library::is_library(uri))
        else {
            eprintln!(
                "{name}: the standard library has no such file; it has {}",
                axiom_core::library::names().join(", ")
            );
            return 2;
        };
        Some(uri)
    } else {
        None
    };
    let cwd = match env::current_dir() {
        Ok(p) => p,
        Err(e) => {
            eprintln!(".: {e}");
            return 2;
        }
    };
    // A Markdown file is written out as HTML.
    if plan.drawing == Drawing::MarkdownPage {
        let target = cwd.join(&from[0]);
        if let Err(e) = reject_symlink(&target) {
            eprintln!("{}: {e}", from[0]);
            return 2;
        }
        return match fs::read_to_string(&target) {
            Ok(text) => {
                print!("{}", axiom_core::markdown::html(&text));
                0
            }
            Err(e) => {
                eprintln!("{}: {e}", from[0]);
                2
            }
        };
    }
    let mut targets = vec![];
    let files = if plan.drawing != Drawing::FileDrawing {
        vec![&from[0]]
    } else {
        vec![&from[0], &to[0]]
    };
    for name in files {
        let target = cwd.join(name);
        if let Err(e) = reject_symlink(&target) {
            eprintln!("{name}: {e}");
            return 2;
        }
        let target = normalized(&target);
        match fs::metadata(&target) {
            Ok(m) if m.is_file() && language(&target) => targets.push(target),
            Ok(_) => {
                eprintln!("{name}: must be an .axiom or .ax file");
                return 2;
            }
            Err(e) => {
                eprintln!("{name}: {e}");
                return 2;
            }
        }
    }
    let root = if targets.iter().all(|t| t.starts_with(&cwd)) {
        cwd
    } else {
        common(&targets)
    };
    let mut loader = Loader::new(root, false, Surface::Braces);
    for target in &targets {
        loader.schedule(target.clone(), false);
    }
    loader.load();
    if !loader.report.errors.is_empty() {
        for error in &loader.report.errors {
            eprintln!("{}: [{}] {}", error.path, error.code, error.message);
        }
        return 2;
    }
    if let Some(library) = &library {
        let text = axiom_core::library::text_of(library).unwrap_or_default();
        loader
            .documents
            .push(parse_source(axiom_core::model::Source {
                uri: library.clone(),
                text: text.into(),
                group: Some(loader.group.clone()),
            }));
    }
    loader
        .documents
        .sort_by(|a, b| a.source.uri.cmp(&b.source.uri));
    let analysis = analyze_documents(loader.documents);
    let structure = uri(&targets[0]);
    let view = from.get(1).map(String::as_str);
    let destination = to.get(1).map(String::as_str);
    let result = match (&library, targets.get(1)) {
        (Some(library), _) => {
            axiom_core::render::render(&analysis, &structure, view, library, destination)
        }
        (None, Some(file)) => {
            axiom_core::render::render(&analysis, &structure, view, &uri(file), destination)
        }
        (None, None) => axiom_core::preview::render_shown(&analysis, &structure, view),
    };
    let rendered = match result {
        Ok(rendered) => rendered,
        Err(message) => {
            eprintln!("{message}");
            return 1;
        }
    };
    let mut stdout = io::stdout().lock();
    if write!(stdout, "{}", rendered.text)
        .and_then(|()| stdout.flush())
        .is_err()
    {
        return 2;
    }
    for note in &rendered.notes {
        match loader.report.locations.get(&note.uri) {
            Some(location) => {
                let (line, column) = location.position(note.start);
                eprintln!(
                    "{}:{line}:{column}: [{}] {}",
                    location.path.display(),
                    note.code,
                    note.message
                );
            }
            None => eprintln!("[{}] {}", note.code, note.message),
        }
    }
    u8::from(!rendered.notes.is_empty())
}
/// `axiom gen`: one file as source code of another programming language
/// (crates/axiom-cli/src/gen.rs). The file is read with what it imports, so
/// a type of another Axiom file is generated with it.
/// The notation of the folder at `root`, from its `axiom.axiom`; none without one.
fn folder_notation(root: &Path) -> Notation {
    axiom_cli::folder::settings(root)
        .map(|settings| settings.notation())
        .unwrap_or_default()
}

fn generate(args: &[String]) -> u8 {
    let request = match gen::parse(args) {
        Some(gen::Asked::List) => return gen::list(),
        Some(gen::Asked::File(request)) => request,
        None => {
            eprintln!("{}", gen::USAGE);
            return 2;
        }
    };
    let (analysis, uri, location) = match export_source(&request.file) {
        Ok(input) => input,
        Err(status) => return status,
    };
    gen::write(
        &analysis,
        &uri,
        &request,
        &location.path.display().to_string(),
        &|offset| location.position(offset),
    )
}
/// Read a single export root and its imports through the bounded loader.
fn export_source(
    name: &str,
) -> Result<(axiom_core::analysis::Analysis, String, SourceLocations), u8> {
    let cwd = match env::current_dir() {
        Ok(p) => p,
        Err(e) => {
            eprintln!(".: {e}");
            return Err(2);
        }
    };
    let target = cwd.join(name);
    if let Err(e) = reject_symlink(&target) {
        eprintln!("{name}: {e}");
        return Err(2);
    }
    let target = normalized(&target);
    match fs::metadata(&target) {
        Ok(m) if m.is_file() && language(&target) => {}
        Ok(_) => {
            eprintln!("{name}: must be an .axiom or .ax file");
            return Err(2);
        }
        Err(e) => {
            eprintln!("{name}: {e}");
            return Err(2);
        }
    }
    let root = if target.starts_with(&cwd) {
        cwd
    } else {
        target.parent().unwrap().to_path_buf()
    };
    let mut loader = Loader::new(root, false, Surface::Braces);
    loader.schedule(target.clone(), false);
    loader.load();
    if !loader.report.errors.is_empty() {
        for error in &loader.report.errors {
            eprintln!("{}: [{}] {}", error.path, error.code, error.message);
        }
        return Err(2);
    }
    loader
        .documents
        .sort_by(|a, b| a.source.uri.cmp(&b.source.uri));
    let analysis = analyze_documents(loader.documents);
    let uri = uri(&target);
    let Some(location) = loader.report.locations.remove(&uri) else {
        eprintln!("{name}: not read");
        return Err(2);
    };
    Ok((analysis, uri, location))
}

fn svg(args: &[String]) -> u8 {
    if commands::drawing_plan(args.to_vec(), true).drawing == commands::Drawing::BadDrawing {
        eprintln!("Usage: axiom svg <file> [icon]");
        return 2;
    }
    let (analysis, uri, _) = match export_source(&args[0]) {
        Ok(input) => input,
        Err(status) => return status,
    };
    match axiom_core::icon::svg(&analysis, &uri, args.get(1).map(String::as_str)) {
        Ok(svg) => {
            let mut out = io::stdout().lock();
            if out
                .write_all(svg.as_bytes())
                .and_then(|()| out.flush())
                .is_err()
            {
                2
            } else {
                0
            }
        }
        Err(message) => {
            eprintln!("{message}");
            1
        }
    }
}

fn output(text: std::fmt::Arguments<'_>) -> ExitCode {
    if writeln!(io::stdout().lock(), "{text}").is_ok() {
        ExitCode::SUCCESS
    } else {
        ExitCode::from(2)
    }
}

fn main() -> ExitCode {
    let program = env::args_os()
        .next()
        .and_then(|s| {
            PathBuf::from(s)
                .file_stem()
                .map(|n| n.to_string_lossy().into_owned())
        })
        .unwrap_or_else(|| "axiom".into());
    let raw: Vec<_> = env::args_os().skip(1).collect();
    let commands::Invocation {
        action,
        json: json_requested,
    } = commands::invocation(
        raw.iter()
            .map(|s| s.to_str().unwrap_or_default().to_owned())
            .collect(),
        cfg!(unix),
        cfg!(axiom_driver),
    );
    let verify = action == Command::StrictCheck;
    let args = raw
        .into_iter()
        .map(|s| s.into_string())
        .collect::<Result<Vec<_>, _>>();
    let (report, json) = match args {
        Ok(args) => {
            let rest = args.get(1..).unwrap_or_default();
            match action {
                Command::VersionInfo => {
                    return output(format_args!(
                        "{} {} ({})",
                        program,
                        env!("CARGO_PKG_VERSION"),
                        axiom_core::COMMIT
                    ));
                }
                Command::HelpPage => {
                    let usage = if program == "axiom" {
                        commands::usage_lines(cfg!(unix), cfg!(axiom_driver))
                            .join("\n       axiom ")
                    } else {
                        "check <directory|file.axiom|file.ax|file.pseudo> [--json]".into()
                    };
                    return output(format_args!("Usage: {program} {usage}"));
                }
                #[cfg(axiom_driver)]
                Command::NativeCommand => return compiler::run(&args),
                #[cfg(axiom_driver)]
                Command::NativePrefix => return compiler::run(rest),
                #[cfg(axiom_driver)]
                Command::NativeHelp => return compiler::run(&["--help".into()]),
                #[cfg(not(axiom_driver))]
                Command::NativeCommand | Command::NativePrefix | Command::NativeHelp => {
                    return ExitCode::from(2)
                }
                Command::FormatFile => return fmt::run(rest).into(),
                Command::ShowView | Command::LegacyView => {
                    if action == Command::LegacyView {
                        eprintln!("`axiom show` is now `axiom view`; the old name still works for a while.");
                    }
                    return view::run(rest).into();
                }
                Command::ReportDeltas => return deltas::run(rest).into(),
                Command::RenderFile => return render(rest).into(),
                Command::ExportSvg => return svg(rest).into(),
                Command::WriteCode => return generate(rest).into(),
                Command::ReadGuide => return guide::run(rest).into(),
                Command::Announce => return say::run(rest).into(),
                #[cfg(unix)]
                Command::ServeFiles => return serve::run(rest).into(),
                #[cfg(unix)]
                Command::RunMcp => return mcp::run(rest).into(),
                #[cfg(unix)]
                Command::FindPoints => return workspace::run(rest).into(),
                #[cfg(unix)]
                Command::Invitation => return invite::run(rest).into(),
                #[cfg(unix)]
                Command::ShareFiles => return invite::give(rest).into(),
                #[cfg(unix)]
                Command::Install => return setup::run(rest).into(),
                #[cfg(unix)]
                Command::Upgrade => return setup::update(rest).into(),
                #[cfg(unix)]
                Command::RemoveInstall => return setup::uninstall(rest).into(),
                #[cfg(not(unix))]
                Command::ServeFiles
                | Command::RunMcp
                | Command::FindPoints
                | Command::Invitation
                | Command::ShareFiles
                | Command::Install
                | Command::Upgrade
                | Command::RemoveInstall => return ExitCode::from(2),
                Command::FileCheck | Command::StrictCheck => run(args, verify, json_requested),
            }
        }
        Err(_) => {
            let mut report = Report::empty();
            report.error(Path::new(""), "usage", "arguments must be valid Unicode");
            (report, json_requested)
        }
    };
    let status = report.status(verify);
    let written = (|| -> io::Result<()> {
        let mut stdout = io::stdout().lock();
        let mut stderr = io::stderr().lock();
        if json && verify {
            let mut diagnostics: Vec<serde_json::Value> = Vec::new();
            for item in &report.findings {
                let loc = report
                    .locations
                    .get(&item.uri)
                    .expect("finding source is loaded");
                let (line, column) = loc.position(item.finding.start);
                let state = commands::finding_status(
                    item.finding.severity == "error",
                    commands::unverified_code(item.finding.code.clone()),
                );
                diagnostics.push(
                    serde_json::json!({"code": item.finding.code, "status": state,
                    "file": loc.path.to_string_lossy(), "line": line, "column": column,
                    "message": item.finding.message}),
                );
            }
            for uri in &report.drafts {
                let loc = report.locations.get(uri).expect("draft source is loaded");
                diagnostics.push(
                    serde_json::json!({"code":"draft-unverified", "status":"unverified",
                    "file":loc.path.to_string_lossy(), "line":1, "column":1,
                    "message":"Draft contents are not checked."}),
                );
            }
            for error in &report.errors {
                diagnostics.push(
                    serde_json::json!({"code":error.code, "status":"unverified", "file":error.path,
                    "line":null, "column":null, "message":error.message}),
                );
            }
            diagnostics.sort_by(|a, b| {
                (
                    a["file"].as_str(),
                    a["line"].as_u64(),
                    a["column"].as_u64(),
                    a["code"].as_str(),
                    a["message"].as_str(),
                )
                    .cmp(&(
                        b["file"].as_str(),
                        b["line"].as_u64(),
                        b["column"].as_u64(),
                        b["code"].as_str(),
                        b["message"].as_str(),
                    ))
            });
            writeln!(stdout, "{}", serde_json::to_string(&diagnostics).unwrap())?;
        } else if json {
            writeln!(stdout, "{}", serde_json::to_string(&report).unwrap())?;
        } else {
            for item in &report.findings {
                let location = report
                    .locations
                    .get(&item.uri)
                    .expect("findings refer to loaded source text");
                let (line, column) = location.position(item.finding.start);
                writeln!(
                    stdout,
                    "{}:{}:{}: {} [{}] {}",
                    location.path.display(),
                    line,
                    column,
                    item.finding.severity,
                    item.finding.code,
                    item.finding.message
                )?;
            }
            for error in &report.errors {
                writeln!(stderr, "{}: {} [{}]", error.path, error.message, error.code)?;
            }
            if verify {
                for uri in &report.drafts {
                    let loc = report.locations.get(uri).expect("draft source is loaded");
                    writeln!(
                        stdout,
                        "{}:1:1: unverified [draft-unverified] Draft contents are not checked.",
                        loc.path.display()
                    )?;
                }
            }
            if report.findings.is_empty()
                && report.errors.is_empty()
                && (!verify || report.drafts.is_empty())
            {
                writeln!(stdout, "No language errors.")?;
            }
        }
        stdout.flush()?;
        stderr.flush()
    })();
    ExitCode::from(if written.is_err() { 2 } else { status })
}
