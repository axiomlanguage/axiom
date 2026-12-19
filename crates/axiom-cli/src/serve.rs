//! `axiom serve`: the editor page and a small HTTP interface to the `.axiom` and
//! `.ax` files below one folder, with the standard library only.
//!
//! Every file is reached from the folder's directory handle, one component at
//! a time and never through a symbolic link, like `axiom fmt`. A write goes
//! through the same publication as `fmt` (temporary file, directory lock,
//! compare, rename) and only happens when the text reads as a tree; what is
//! written is its stored form. The server answers only to host names it was
//! told about, so a web page elsewhere cannot reach it by renaming itself
//! (DNS rebinding), and a write needs a header a plain form cannot send.
use crate::activity::{agent_id, version, Activity};
use crate::fmt::{open_at, open_source, text, walk, walk_kept, write_atomically};
use crate::paths::{formattable, policy, valid_name, BUDGET};
use crate::view::position;
use axiom_core::imports::{FileEdit, FileRead};
use axiom_core::surface::{self, parse_braces, Surface};
use serde_json::{json, Value};
use std::{
    ffi::{OsStr, OsString},
    fs::File,
    io::{self, BufRead, BufReader, Read, Write},
    net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, TcpStream},
    path::{Component, Path, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex, MutexGuard,
    },
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

include!(concat!(env!("OUT_DIR"), "/assets.rs"));

const USAGE: &str =
    "Usage: axiom serve [folder] [--port N] [--bind ADDRESS] [--allow-host NAME]... \
    [--allow-frame ORIGIN]...";
/// A 2 MiB text escaped as JSON may grow; 8 MiB covers every escape.
const MAX_BODY: usize = 8 * 1024 * 1024;
const MAX_HEAD: u64 = 32 * 1024;
const MAX_CONNECTIONS: usize = 64;
/// A folder with more files than this is not looked at for changes: every
/// look opens each file once.
const MAX_WATCHED: usize = 2000;
/// The folder is looked at when a page asks, and not more often than this.
const LOOK_EVERY: Duration = Duration::from_millis(900);
/// A picture may come from a `data:` address too: the page draws an SVG it
/// holds (an icon of axiom:icons, a file in SVG, web/src/filedrawn.ts) only
/// through an `<img>`, where nothing in it runs, loads or links.
const CSP: &str = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; \
    connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
/// What `axiom serve` puts into the page it sends: the page learns that this
/// server answers a file by its path (`/docs/a.axiom`), and its own files are
/// found from the root whatever path it was asked for.
const ROUTES_MARK: &str = "<meta name=\"axiom-routes\" content=\"/\">\n<base href=\"/\">\n";
/// The part of `CSP` the routed page loosens: its `<base>` names this server.
const NO_BASE: &str = "base-uri 'none'";
const OWN_BASE: &str = "base-uri 'self'";
/// The part of `CSP` that `--allow-frame` replaces.
const NO_FRAME: &str = "frame-ancestors 'none'";
/// The page that hosts one embed (web/embed.html, web/src/embeds.ts). It shows
/// a text a file holds, so it is given nothing: `sandbox` takes its origin, so
/// it cannot read the editor or call `/api/`; no request leaves it, not even
/// for a picture; only the editor itself may frame it.
const EMBED_PAGE: &str = "embed.html";
const CSP_EMBED: &str =
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; \
    img-src data: blob:; base-uri 'none'; form-action 'none'; sandbox allow-scripts; \
    frame-ancestors 'self'";
/// The part of `CSP_EMBED` that `--allow-frame` adds to: a page that frames
/// the editor is an ancestor of every embed in it.
const OWN_FRAME: &str = "frame-ancestors 'self'";

/// Where the page finds the files of the standard library (lib/,
/// crates/axiom-core/src/library.rs): `axiom:/ui.axiom` is the file a text
/// imports as `axiom:ui`. They are listed beside the folder's files and read
/// like them, and never written.
const LIBRARY: &str = "axiom:/";

/// The paths of the files of the standard library, as the page lists them.
fn library_files() -> Vec<String> {
    axiom_core::library::names()
        .iter()
        .filter_map(|name| name.strip_prefix("axiom:"))
        .map(|name| format!("{LIBRARY}{name}.axiom"))
        .collect()
}

/// `GET api/file` of a file of the standard library: its text, as the core
/// that serves it has it built in, and that it is read only.
fn library_file(path: &str) -> Response {
    let text = path
        .strip_prefix(LIBRARY)
        .and_then(|name| name.strip_suffix(".axiom"))
        .filter(|name| !name.contains('/'))
        .and_then(|name| axiom_core::library::text_of(&format!("axiom:///{name}.axiom")));
    match text {
        Some(text) => Response::json(
            200,
            json!({ "path": path, "version": version(text), "text": text, "library": true }),
        ),
        None => Response::error(404, format!("{path} is no file of the standard library")),
    }
}

const MISSING_PAGE: &str = "<!doctype html><meta charset=utf-8><title>Axiom editor</title>\
<p>This <code>axiom</code> binary was built without the editor page. Run <code>npm run build</code> \
in the repository and build the binary again; the HTTP interface under <code>/api/</code> works without it.";

/// The file side of the editor: the page, `api/files` and `api/file` for one
/// folder, as a function of method, path, query and body. `axiom serve` puts
/// it behind HTTP with its host and origin checks; the desktop app answers its
/// own URL scheme with it, where nothing listens.
pub struct Folder {
    /// None when no folder is open: the list is empty and the page opens the playground.
    root: Option<File>,
    root_name: String,
    /// What happens in the folder (activity.rs), and when it was last looked at.
    watch: Mutex<Watch>,
}

struct Watch {
    activity: Activity,
    looked: Option<Instant>,
    /// The folder has more files than are looked at.
    too_many: bool,
}

impl Watch {
    fn new() -> Mutex<Self> {
        Mutex::new(Self {
            activity: Activity::new(now_ms()),
            looked: None,
            too_many: false,
        })
    }
}

/// The time, in milliseconds since 1970.
fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as u64)
}

struct Server {
    folder: Folder,
    hosts: Vec<String>,
    /// Pages that may show the editor in a frame (`--allow-frame`); none by default.
    frames: Vec<String>,
}

pub(crate) struct Request {
    pub(crate) method: String,
    pub(crate) path: String,
    pub(crate) query: String,
    pub(crate) headers: Vec<(String, String)>,
    pub(crate) body: Vec<u8>,
}

impl Request {
    pub(crate) fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(n, _)| n.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }
}

/// An answer to the page: status, content type, body and further headers.
pub struct Response {
    pub status: u16,
    pub kind: &'static str,
    pub body: Vec<u8>,
    pub headers: Vec<(&'static str, String)>,
}

impl Response {
    pub(crate) fn json(status: u16, value: Value) -> Self {
        Self {
            status,
            kind: "application/json",
            body: serde_json::to_vec(&value).expect("JSON value"),
            headers: Vec::new(),
        }
    }
    pub(crate) fn error(status: u16, message: impl Into<String>) -> Self {
        Self::json(status, json!({ "error": message.into() }))
    }
}

/// The value of `name` in a query (`a=1&b=2`), decoded.
fn param(query: &str, name: &str) -> Option<String> {
    query.split('&').find_map(|pair| {
        let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
        (key == name).then(|| decode(value)).flatten()
    })
}

/// Percent-decoding for a query value; `None` when it is not UTF-8.
fn decode(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' {
            let hex = text.get(i + 1..i + 3)?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// A path below the folder as the client names it: relative, `/`-separated,
/// no part that starts with a dot (`.`, `..`, `.agents`, `.hidden.axiom`), no
/// excluded directory, ending in `.axiom` or `.ax`.
fn relative(path: &str) -> Option<PathBuf> {
    let path = below(path)?;
    formattable(&path).then_some(path)
}

// The editor reads and writes the same set of ordinary files.
// Only the dedicated renderer route may open a JSX module.
fn writable(path: &str) -> Option<PathBuf> {
    let path = below(path)?;
    (policy(&path).editing != FileEdit::NoWrite).then_some(path)
}

fn is_code(path: &Path) -> bool {
    policy(path).editing == FileEdit::UnchangedText
}

fn renderer(path: &str) -> Option<PathBuf> {
    let path = below(path)?;
    (policy(&path).reading == FileRead::AnchorsAndModule).then_some(path)
}

/// `GET api/version`: which Axiom serves this folder, `{version, commit, label}`,
/// the same answer as the core's `version` call.
fn axiom_version() -> Response {
    Response::json(
        200,
        json!({
            "version": axiom_core::VERSION,
            "commit": axiom_core::COMMIT,
            "label": axiom_core::version_label()
        }),
    )
}

/// `GET api/notation`: the notation of the person the editor runs for, and
/// their own words, from their own settings (crates/axiom-cli/src/folder.rs
/// `personal`; docs/sketch/60-notation.axiom, point 5). Only these two are
/// given, not the file. Without the file both are empty.
fn notation() -> Response {
    let own = crate::folder::personal().unwrap_or_default();
    Response::json(200, json!({ "notation": own.notation, "signs": own.signs }))
}

/// A path below the folder, whatever kind of file it names.
fn below(path: &str) -> Option<PathBuf> {
    valid_name(path, false).then(|| PathBuf::from(path))
}

// Activity names never grant file access.
fn named(path: &str) -> bool {
    valid_name(path, true)
}

pub(crate) fn host_name(host: &str) -> String {
    let host = host.trim().to_ascii_lowercase();
    if let Some(rest) = host.strip_prefix('[') {
        return rest.split(']').next().unwrap_or("").to_string();
    }
    match host.rsplit_once(':') {
        Some((name, port)) if port.bytes().all(|b| b.is_ascii_digit()) => name.to_string(),
        _ => host,
    }
}

impl Folder {
    /// The folder at `path`, opened once; every later file is reached from it.
    pub fn open(path: &Path) -> io::Result<Self> {
        let opened = if path == Path::new(".") {
            File::open(".")?
        } else {
            crate::fmt::open_target(path)?.2
        };
        if !opened.metadata()?.is_dir() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "not a directory",
            ));
        }
        let root_name = std::fs::canonicalize(path)
            .map(|p| p.display().to_string())
            .unwrap_or_else(|_| path.display().to_string());
        Ok(Self {
            root: Some(opened),
            root_name,
            watch: Watch::new(),
        })
    }

    /// No folder: no files, so the page opens the playground.
    pub fn none() -> Self {
        Self {
            root: None,
            root_name: String::new(),
            watch: Watch::new(),
        }
    }

    /// The folder as an absolute path, or empty when there is none.
    pub fn name(&self) -> &str {
        &self.root_name
    }

    /// What the page gets for a request: `GET api/files`, `GET api/file?path=`,
    /// `PUT api/file` with {text, version}, `POST api/file?path=` with {text}
    /// for a new file, `GET api/renderer?path=` for the
    /// text of a `.jsx` file a function draws a type with (`dial: Angle -> Dial ! {}`), what happens in the folder
    /// (`GET api/activity?after=`, `PUT api/agent?id=` with what an agent says
    /// it does, `DELETE api/agent?id=`), and the files of the page itself.
    /// `path` starts with `/`; `query` is the part after `?`, still encoded.
    pub fn answer(&self, method: &str, path: &str, query: &str, body: &[u8]) -> Response {
        match (method, path) {
            ("GET", "/api/files") => self.list(),
            ("GET", "/api/file") => self.read(query),
            ("PUT", "/api/file") => self.write(query, body),
            ("POST", "/api/file") => self.make(query, body),
            ("DELETE", "/api/file") => self.delete(query),
            ("POST", "/api/rename") => self.rename(query),
            ("GET", "/api/renderer") => self.renderer(query),
            ("GET", "/api/activity") => self.activity(query),
            ("GET", "/api/notation") => notation(),
            ("GET", "/api/version") => axiom_version(),
            ("PUT", "/api/agent") => self.say(query, body),
            ("DELETE", "/api/agent") => self.leave(query),
            (
                _,
                "/api/files" | "/api/file" | "/api/renderer" | "/api/activity" | "/api/agent"
                | "/api/notation" | "/api/version" | "/healthz",
            ) => Response::error(405, "method not allowed"),
            ("GET", path) => asset(path.trim_start_matches('/')),
            _ => Response::error(404, "not found"),
        }
    }

    /// The parent directory, the name and the open file, reached from the root.
    fn open_file(&self, path: &Path) -> io::Result<(File, OsString, File)> {
        let root = self
            .root
            .as_ref()
            .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "no folder is open"))?;
        let mut parts: Vec<&OsStr> = Vec::new();
        for component in path.components() {
            match component {
                Component::Normal(name) => parts.push(name),
                _ => return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid path")),
            }
        }
        let name = parts
            .pop()
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "empty path"))?;
        let mut dir = root.try_clone()?;
        for part in parts {
            dir = open_at(&dir, part, libc::O_RDONLY | libc::O_DIRECTORY, 0)?;
        }
        let file = open_source(&dir, name)?;
        if !file.metadata()?.is_file() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "not a regular file",
            ));
        }
        Ok((dir, name.to_os_string(), file))
    }

    fn list(&self) -> Response {
        let Some(root) = &self.root else {
            return Response::json(
                200,
                json!({ "root": "", "files": [], "library": library_files() }),
            );
        };
        let mut files = Vec::new();
        // Hidden folders and files (a name that starts with a dot, such as
        // `.agents` or `.vscode`) are tooling, not the person's files: the page
        // neither lists them nor opens them.
        // The files in another language come apart (`code`): the page checks,
        // orders and reads beside each other only the files of the language.
        let mut code = Vec::new();
        let walked = walk_kept(
            root,
            Path::new(""),
            0,
            &mut 0,
            // What a build wrote (`build/`) is code no one writes by hand: it is not listed.
            &|path| formattable(path) || (is_code(path) && !path.iter().any(|p| p == "build")),
            &mut |_, _, _, path| {
                if let Some(text) = path.to_str() {
                    if relative(text).is_some() {
                        files.push(text.to_string());
                    } else if below(text).is_some() {
                        code.push(text.to_string());
                    }
                }
            },
        );
        // The form the folder gives its files (`surface` in its axiom.axiom):
        // the view the page opens in for someone who has chosen none.
        let settings = self.folder_settings();
        let surface = settings.as_ref().and_then(|s| s.surface.as_deref());
        let stored = settings.as_ref().and_then(|s| s.stored.as_deref());
        // What the folder calls its system (`system` in its axiom.axiom): the file list keeps it apart.
        let system: Vec<&str> = settings
            .as_ref()
            .map(|s| s.system.iter().map(String::as_str).collect())
            .unwrap_or_default();
        match walked {
            Ok(()) => Response::json(
                200,
                json!({ "root": self.root_name, "project": self.project_name(), "branch": crate::folder::branch(Path::new(&self.root_name)), "files": files, "code": code, "library": library_files(), "surface": surface, "stored": stored, "system": system }),
            ),
            Err(e) => Response::error(500, e.to_string()),
        }
    }

    fn folder_settings(&self) -> Option<axiom_core::settings::Settings> {
        axiom_core::settings::FILES.iter().find_map(|name| {
            let (_, _, file) = self.open_file(Path::new(name)).ok()?;
            crate::folder::said(&text(&file).ok()?)
        })
    }

    /// The name the folder gives its project: the first `project Name` of its
    /// README.axiom, else of its axiom.axiom. The file list shows it instead of
    /// the name of the folder on disk.
    fn project_name(&self) -> Option<String> {
        ["README.axiom", "axiom.axiom"].iter().find_map(|name| {
            let (_, _, file) = self.open_file(Path::new(name)).ok()?;
            crate::folder::project_named(&text(&file).ok()?)
        })
    }

    fn stored_surface(&self, path: &Path) -> Surface {
        if path.components().count() == 1
            && path
                .file_name()
                .and_then(|n| n.to_str())
                .is_some_and(axiom_core::settings::is_settings)
        {
            return Surface::Braces;
        }
        self.folder_settings()
            .and_then(|s| s.stored)
            .and_then(|name| Surface::from_name(&name))
            .unwrap_or(Surface::Braces)
    }

    fn target(query: &str) -> Result<PathBuf, Response> {
        Self::file_named(param(query, "path").as_deref())
    }

    /// The path of a file of the language below the folder, or what to answer
    /// instead: what the tools for agents read and write (workspace.rs).
    fn language_named(path: Option<&str>) -> Result<PathBuf, Response> {
        path.and_then(relative).ok_or_else(|| {
            Response::error(400, "path must name an .axiom or .ax file below the folder")
        })
    }

    /// The path of a file below the folder the page may write (`writable`):
    /// one of the language or one in another language, or what to answer instead.
    fn file_named(path: Option<&str>) -> Result<PathBuf, Response> {
        path.and_then(writable).ok_or_else(|| {
            Response::error(
                400,
                "path must name an .axiom or .ax file, or a file of code, below the folder",
            )
        })
    }

    /// `GET api/file`: a file of the language, one it may import (the
    /// Markdown a README imports, a `.pseudo` file), or a file in another
    /// language (`is_code`); the last two are read as they are.
    fn read(&self, query: &str) -> Response {
        if let Some(path) = param(query, "path").filter(|p| p.starts_with(LIBRARY)) {
            return library_file(&path);
        }
        match param(query, "path").as_deref().and_then(writable) {
            Some(path) => self.read_at(&path),
            None => Response::error(
                400,
                "path must name an .axiom or .ax file, a file it imports or a file of code below the folder",
            ),
        }
    }

    /// The files of the folder, as `GET api/files` lists them.
    pub fn files(&self) -> Response {
        self.list()
    }

    /// One file of the language by its path below the folder, as `GET
    /// api/file` gives it: {path, version, text}, the text in the form the
    /// page shows. Only a file of the language (the MCP tool `axiom_read`).
    pub fn file(&self, path: &str) -> Response {
        match Self::language_named(Some(path)) {
            Ok(path) => self.read_at(&path),
            Err(refused) => refused,
        }
    }

    fn read_at(&self, path: &Path) -> Response {
        let opened = self
            .open_file(path)
            .and_then(|(_, _, file)| Ok((on_read_only_mount(&file), text(&file)?)));
        match opened {
            Ok((read_only, content)) => {
                let version = version(&content);
                let surface = self.stored_surface(path);
                let shown = if surface == Surface::Braces || !formattable(path) {
                    content
                } else {
                    match surface::parse(surface, &content) {
                        Ok(p) => p.stored,
                        Err(e) if e.code == "draft" => content,
                        Err(e) => return Response::error(422, e.to_string()),
                    }
                };
                let mut answer = json!({ "path": path, "version": version, "text": shown });
                if read_only {
                    answer["readOnly"] = json!(READ_ONLY_NOTE);
                }
                Response::json(200, answer)
            }
            Err(e) => io_error(e),
        }
    }

    /// The text of a renderer. The server runs nothing of it and never
    /// writes it: the page hands the text to a frame that has no origin.
    fn renderer(&self, query: &str) -> Response {
        let Some(path) = param(query, "path").and_then(|p| renderer(&p)) else {
            return Response::error(400, "path must name a .jsx file below the folder");
        };
        match self.open_file(&path).and_then(|(_, _, file)| text(&file)) {
            Ok(content) => Response::json(200, json!({ "path": path, "text": content })),
            Err(e) => io_error(e),
        }
    }

    fn write(&self, query: &str, body: &[u8]) -> Response {
        if param(query, "path").is_some_and(|p| p.starts_with(LIBRARY)) {
            return Response::error(
                403,
                "the standard library comes with the core: it is read here, not written",
            );
        }
        let path = match Self::target(query) {
            Ok(p) => p,
            Err(r) => return r,
        };
        match serde_json::from_slice(body) {
            Ok(body) => self.write_at(&path, &body),
            Err(_) => Response::error(400, "expected JSON {text, version}"),
        }
    }

    /// `POST api/file?path=` with {text}: a new file from the page (New file,
    /// web/src/app.ts); one that is there is not replaced (409).
    fn make(&self, query: &str, body: &[u8]) -> Response {
        let Some(path) = param(query, "path").filter(|p| !p.starts_with(LIBRARY)) else {
            return Response::error(
                400,
                "path must name an .axiom or .ax file, or a file of code, below the folder",
            );
        };
        let text = serde_json::from_slice::<Value>(body)
            .ok()
            .and_then(|body| body["text"].as_str().map(str::to_string));
        let path = match Self::file_named(Some(&path)) {
            Ok(path) => path,
            Err(refused) => return refused,
        };
        match text {
            Some(text) => self.create_at(path, &text, None),
            None => Response::error(400, "expected JSON {text}"),
        }
    }

    /// Saves one file by its path below the folder, as `PUT api/file` does:
    /// `body` is {text, version} and may name the `agent` that writes.
    pub fn save(&self, path: &str, body: &Value) -> Response {
        match Self::language_named(Some(path)) {
            Ok(path) => self.write_at(&path, body),
            Err(refused) => refused,
        }
    }

    /// The text as the folder stores this file, or why it is not stored.
    /// A draft is kept as it was written: it is neither read nor formatted
    /// (it may use syntax the language does not have yet), only stored. So
    /// is a file in another language (`is_code`).
    fn stored_form(&self, path: &Path, new: &str) -> Result<String, Response> {
        if !formattable(path) {
            if new.len() > BUDGET.file_bytes as usize {
                return Err(Response::error(413, "the text exceeds 2 MiB"));
            }
            return Ok(new.to_string());
        }
        let stored = match parse_braces(new) {
            Ok(p) => {
                let target = self.stored_surface(path);
                let output = surface::print(target, &p.tree);
                if target != Surface::Braces
                    && surface::parse(target, &output).map(|again| again.tree).ok() != Some(p.tree)
                {
                    return Err(Response::error(
                        422,
                        "the configured stored surface cannot represent this document losslessly",
                    ));
                }
                output
            }
            Err(error) if error.code == "draft" => new.to_string(),
            Err(error) => {
                let (line, column) = position(new, error.start);
                return Err(Response::json(
                    422,
                    json!({ "error": format!("{}:{}: {}", line, column, error.message), "finding": error.finding() }),
                ));
            }
        };
        if stored.len() > BUDGET.file_bytes as usize {
            return Err(Response::error(413, "the text exceeds 2 MiB"));
        }
        Ok(stored)
    }

    /// Who looks at the folder sees the change at once, and as one that came
    /// through the editor: from a page, or from an agent that names itself.
    fn seen(&self, path: &Path, stored: &str, agent: Option<&str>) {
        eprintln!("saved {}", path.display());
        if let Some(path) = path.to_str() {
            self.watching()
                .activity
                .file(path, (0, 0), stored, now_ms(), "editor", agent);
        }
    }

    fn write_at(&self, path: &Path, body: &Value) -> Response {
        let (Some(new), Some(expected)) = (body["text"].as_str(), body["version"].as_str()) else {
            return Response::error(400, "expected JSON {text, version}");
        };
        let stored = match self.stored_form(path, new) {
            Ok(stored) => stored,
            Err(refused) => return refused,
        };
        let (dir, name, file) = match self.open_file(path) {
            Ok(x) => x,
            Err(e) => return io_error(e),
        };
        let before = match text(&file) {
            Ok(t) => t,
            Err(e) => return io_error(e),
        };
        let current = version(&before);
        if current != expected {
            return Response::json(
                409,
                json!({ "error": "the file changed on disk", "version": current }),
            );
        }
        if stored != before {
            if let Err(e) = write_atomically(&dir, &name, &file, &before, &stored) {
                return if e.to_string().contains("changed") {
                    Response::error(409, e.to_string())
                } else {
                    io_error(e)
                };
            }
            self.seen(path, &stored, body["agent"].as_str());
        }
        Response::json(200, json!({ "version": version(&stored) }))
    }

    /// A new file below the folder with this text; the folders on the way to
    /// it are made. Nothing that is there is replaced: a path that names
    /// something is answered with 409.
    pub fn create(&self, path: &str, new: &str, agent: Option<&str>) -> Response {
        match Self::language_named(Some(path)) {
            Ok(path) => self.create_at(path, new, agent),
            Err(refused) => refused,
        }
    }

    /// Makes the file at `path`, a path `language_named` or `file_named` gave.
    fn create_at(&self, path: PathBuf, new: &str, agent: Option<&str>) -> Response {
        let stored = match self.stored_form(&path, new) {
            Ok(stored) => stored,
            Err(refused) => return refused,
        };
        let Some(root) = &self.root else {
            return Response::error(404, "no folder is open");
        };
        let mut parts: Vec<&OsStr> = path.iter().collect();
        let Some(name) = parts.pop() else {
            return Response::error(400, "empty path");
        };
        let made = (|| {
            let mut dir = root.try_clone()?;
            for part in parts {
                let flags = libc::O_RDONLY | libc::O_DIRECTORY;
                dir = match open_at(&dir, part, flags, 0) {
                    Err(e) if e.kind() == io::ErrorKind::NotFound => {
                        make_dir(&dir, part)?;
                        open_at(&dir, part, flags, 0)?
                    }
                    other => other?,
                };
            }
            let mut file = open_at(
                &dir,
                name,
                libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL,
                0o644,
            )?;
            file.write_all(stored.as_bytes())?;
            file.sync_all()
        })();
        match made {
            Ok(()) => {
                self.seen(&path, &stored, agent);
                Response::json(201, json!({ "version": version(&stored) }))
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
                Response::error(409, "a file of that name is there")
            }
            Err(e) => io_error(e),
        }
    }

    /// `POST api/rename?path=&to=`: a file of the language given another
    /// name below the folder, with the same ending (the ending says how it is
    /// stored); the folders on the way are made. Nothing that is there is
    /// replaced (409), and neither name may be in the standard library. The
    /// context menu of the files (web/src/app.ts) asks for it.
    fn rename(&self, query: &str) -> Response {
        let from = param(query, "path");
        let to = param(query, "to");
        if [&from, &to]
            .iter()
            .any(|p| p.as_deref().is_some_and(|p| p.starts_with(LIBRARY)))
        {
            return Response::error(403, "the standard library comes with the core");
        }
        let (from, to) = match (
            Self::file_named(from.as_deref()),
            Self::file_named(to.as_deref()),
        ) {
            (Ok(from), Ok(to)) => (from, to),
            (Err(refused), _) | (_, Err(refused)) => return refused,
        };
        let ending = |p: &Path| p.extension().map(|x| x.to_ascii_lowercase());
        if ending(&from) != ending(&to) {
            return Response::error(400, "a renamed file keeps its ending");
        }
        let Some(root) = &self.root else {
            return Response::error(404, "no folder is open");
        };
        let mut parts: Vec<&OsStr> = to.iter().collect();
        let Some(new) = parts.pop() else {
            return Response::error(400, "empty path");
        };
        let moved = (|| {
            let (dir, name, _) = self.open_file(&from)?;
            let mut into = root.try_clone()?;
            for part in parts {
                let flags = libc::O_RDONLY | libc::O_DIRECTORY;
                into = match open_at(&into, part, flags, 0) {
                    Err(e) if e.kind() == io::ErrorKind::NotFound => {
                        make_dir(&into, part)?;
                        open_at(&into, part, flags, 0)?
                    }
                    other => other?,
                };
            }
            rename_new(&dir, &name, &into, new)
        })();
        match moved {
            Ok(()) => {
                eprintln!("renamed {} to {}", from.display(), to.display());
                Response::json(200, json!({ "path": to }))
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
                Response::error(409, "a file of that name is there")
            }
            Err(e) => io_error(e),
        }
    }

    /// The file a query's `path` names, below the folder, if it is a file
    /// of the language or one it imports that is there (no link is
    /// followed): the desktop app shows it in the Finder
    /// (desktop/src-tauri/src/main.rs, `api/reveal`).
    pub fn file_below(&self, query: &str) -> Option<PathBuf> {
        let path = param(query, "path").as_deref().and_then(writable)?;
        self.open_file(&path).ok().map(|_| path)
    }

    /// `DELETE api/file?path=`: a file of the language deleted. The page has
    /// asked the person first (web/src/app.ts); the standard library and any
    /// other kind of file are refused.
    fn delete(&self, query: &str) -> Response {
        let path = param(query, "path");
        if path.as_deref().is_some_and(|p| p.starts_with(LIBRARY)) {
            return Response::error(403, "the standard library comes with the core");
        }
        let path = match Self::file_named(path.as_deref()) {
            Ok(path) => path,
            Err(refused) => return refused,
        };
        match self
            .open_file(&path)
            .and_then(|(dir, name, _)| unlink_at(&dir, &name))
        {
            Ok(()) => {
                eprintln!("deleted {}", path.display());
                Response::json(200, json!({ "path": path }))
            }
            Err(e) => io_error(e),
        }
    }

    fn watching(&self) -> MutexGuard<'_, Watch> {
        // The state is replaced whole or not at all, so a lock a thread died with still holds a usable one.
        self.watch.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Looks at every file of the folder once and tells the activity what is
    /// there. A file is read only when its time or its length is another one
    /// than at the last look.
    fn look(&self, watch: &mut Watch) {
        let Some(root) = &self.root else { return };
        if watch.looked.is_some_and(|at| at.elapsed() < LOOK_EVERY) {
            return;
        }
        let now = now_ms();
        let mut present = std::collections::HashSet::new();
        let activity = &mut watch.activity;
        // Each file is done with before the next one is opened.
        let walked = walk(root, Path::new(""), 0, &mut 0, &mut |_, _, file, path| {
            let Some(path) = path.to_str().filter(|p| relative(p).is_some()) else {
                return;
            };
            if present.len() >= MAX_WATCHED {
                return;
            }
            // A file that cannot be read now is neither changed nor gone.
            present.insert(path.to_string());
            let Ok(meta) = file.metadata() else { return };
            let modified = meta
                .modified()
                .ok()
                .and_then(|at| at.duration_since(UNIX_EPOCH).ok())
                .map_or(0, |d| d.as_millis() as u64);
            let stamp = (modified, meta.len());
            if activity.stamp(path) == Some(stamp) {
                return;
            }
            if let Ok(content) = text(&file) {
                // The time of a change is when the file was written, not when it was found.
                let at = if modified > 0 { modified.min(now) } else { now };
                activity.file(path, stamp, &content, at, "disk", None);
            }
        });
        watch.looked = Some(Instant::now());
        // Of a folder with more files, the first ones are looked at, and the page is told.
        watch.too_many = present.len() >= MAX_WATCHED;
        if walked.is_ok() {
            watch.activity.looked(&present, now);
        }
    }

    fn activity(&self, query: &str) -> Response {
        let after = param(query, "after")
            .and_then(|n| n.parse().ok())
            .unwrap_or(0);
        let mut watch = self.watching();
        self.look(&mut watch);
        let mut report = watch.activity.report(after, now_ms());
        report["watched"] = json!(!watch.too_many);
        Response::json(200, report)
    }

    fn say(&self, query: &str, body: &[u8]) -> Response {
        let Some(id) = param(query, "id").filter(|id| agent_id(id)) else {
            return Response::error(400, "id must be 1 to 64 letters, digits, '.', '_' or '-'");
        };
        let body: Value = match serde_json::from_slice(body) {
            Ok(v) => v,
            Err(_) => return Response::error(400, "expected JSON {name, for, doing, on, line}"),
        };
        // A harness that speaks for an agent says where the agent works (`in`)
        // and names a file with its whole path. An agent that works in another
        // folder and is on no file of this one is not listed here.
        let place = match body.get("in") {
            None | Some(Value::Null) => None,
            Some(Value::String(place)) => Some(place.as_str()),
            Some(_) => {
                return Response::error(400, "in must be the folder the agent works in, as a path")
            }
        };
        if let Some(place) = place {
            let written = body.get("on").and_then(Value::as_str);
            if self.below(place).is_none() && written.and_then(|on| self.below(on)).is_none() {
                return Response::json(200, json!({ "heard": null, "elsewhere": true }));
            }
        }
        // The file an agent names is a place below the folder; it need not be a file the editor shows.
        let on = match body.get("on") {
            None => None,
            Some(Value::Null) => Some(None),
            Some(Value::String(path)) if named(path) => Some(Some(path.clone())),
            Some(Value::String(path)) if path.starts_with('/') => {
                match self.below(path).filter(|inside| named(inside)) {
                    Some(inside) => Some(Some(inside)),
                    // An agent that works here and is on a file of another folder has no place here.
                    None if place.is_some() => Some(None),
                    None => {
                        return Response::error(
                            400,
                            "on must name a file below the folder, as a path from the folder",
                        )
                    }
                }
            }
            Some(_) => {
                return Response::error(
                    400,
                    "on must name a file below the folder, as a path from the folder",
                )
            }
        };
        match self.watching().activity.say(&id, &body, on, now_ms()) {
            Ok(()) => Response::json(200, json!({ "heard": id })),
            Err(message) => Response::error(400, message),
        }
    }

    /// A whole path as a path from the folder: `Some("")` for the folder
    /// itself, `None` for a place outside it. The names are compared as
    /// written; nothing is looked up.
    fn below(&self, path: &str) -> Option<String> {
        self.root.as_ref()?;
        let rest = path.strip_prefix(self.root_name.trim_end_matches('/'))?;
        if rest.is_empty() {
            return Some(String::new());
        }
        rest.strip_prefix('/')
            .map(|rest| rest.trim_end_matches('/').to_string())
    }

    fn leave(&self, query: &str) -> Response {
        let Some(id) = param(query, "id") else {
            return Response::error(400, "id is missing");
        };
        let left = self.watching().activity.leave(&id);
        Response::json(200, json!({ "left": left }))
    }
}

impl Server {
    fn handle(&self, request: &Request) -> Response {
        // Probes reach the server by its address, not by a name; health says nothing.
        if request.method == "GET" && request.path == "/healthz" {
            return Response {
                status: 200,
                kind: "text/plain; charset=utf-8",
                body: b"ok\n".to_vec(),
                headers: Vec::new(),
            };
        }
        let host = request.header("host").map(host_name).unwrap_or_default();
        if !self.hosts.contains(&host) {
            return Response::error(
                403,
                format!("Host '{host}' is not allowed; start axiom serve with --allow-host {host}"),
            );
        }
        // Everything that changes something: a file, or what an agent is said to do.
        let changes = matches!(request.method.as_str(), "PUT" | "DELETE" | "POST" | "PATCH")
            && request.path.starts_with("/api/");
        if changes {
            if request.header("x-axiom-editor") != Some("1") {
                return Response::error(403, "a write needs the header x-axiom-editor: 1");
            }
            if let Some(origin) = request.header("origin") {
                let host = request.header("host").unwrap_or("").to_ascii_lowercase();
                let origin = origin.to_ascii_lowercase();
                let bare = origin
                    .strip_prefix("http://")
                    .or_else(|| origin.strip_prefix("https://"));
                if bare != Some(host.as_str()) {
                    return Response::error(403, "cross-origin writes are refused");
                }
            }
        }
        // The address of a file is its path: a browser that goes there gets the
        // page, and the page opens what the path names. What the page itself
        // fetches (`editor.axiom`) asks for no HTML and gets the file.
        let page = request.method == "GET"
            && (matches!(request.path.as_str(), "/" | "/index.html")
                || (names_file(&request.path)
                    && request
                        .header("accept")
                        .is_some_and(|accept| accept.contains("text/html"))));
        let mut response = page
            .then(|| routed_page(&self.frames))
            .flatten()
            .unwrap_or_else(|| {
                self.folder.answer(
                    &request.method,
                    &request.path,
                    &request.query,
                    &request.body,
                )
            });
        // A file of the page the browser has already: its tag is the version of the bytes.
        let tag = response
            .headers
            .iter()
            .find(|(name, _)| *name == "etag")
            .map(|(_, value)| value.as_str());
        if response.status == 200 && tag.is_some() && request.header("if-none-match") == tag {
            response.status = 304;
            response.body.clear();
            response.headers.retain(|(name, _)| *name == "etag");
        }
        // Another page may frame the editor only when it was named at the start.
        if !self.frames.is_empty() {
            let named = self.frames.join(" ");
            let ancestors = format!("frame-ancestors {named}");
            let around = format!("{OWN_FRAME} {named}");
            for (name, value) in &mut response.headers {
                if *name == "content-security-policy" {
                    *value = if value.contains(NO_FRAME) {
                        value.replace(NO_FRAME, &ancestors)
                    } else {
                        value.replace(OWN_FRAME, &around)
                    };
                }
            }
        }
        response
    }
}

/// A path that names a file of the folder: `/work.axiom`, `/docs/a.ax`, or a
/// file of code (`/src/main.rs`) that is none of the page's own files.
fn names_file(path: &str) -> bool {
    let name = path.rsplit('/').next().unwrap_or("");
    [".axiom", ".ax"]
        .iter()
        .any(|end| name.len() > end.len() && name.ends_with(end))
        || (is_code(Path::new(path)) && held(path.trim_start_matches('/')).is_none())
}

/// The page as `axiom serve` sends it, for `/` and for the path of a file:
/// with `ROUTES_MARK` in its head. None when the binary holds no page.
fn routed_page(frames: &[String]) -> Option<Response> {
    let page = std::str::from_utf8(held("index.html")?).ok()?;
    let at = page.find("<head>")? + "<head>".len();
    let origins = frames
        .iter()
        .filter_map(|frame| frame_origin(frame))
        .filter(|frame| !frame.contains('*'))
        .collect::<Vec<_>>()
        .join(" ");
    let meta = if origins.is_empty() {
        String::new()
    } else {
        format!("<meta name=\"axiom-host-origins\" content=\"{origins}\">\n")
    };
    let body = format!(
        "{}\n{ROUTES_MARK}{meta}{}",
        &page[..at],
        page[at..].trim_start()
    );
    Some(Response {
        status: 200,
        kind: "text/html; charset=utf-8",
        headers: vec![
            ("etag", format!("\"{}\"", version(&body))),
            ("content-security-policy", CSP.replace(NO_BASE, OWN_BASE)),
        ],
        body: body.into_bytes(),
    })
}

/// An origin as `frame-ancestors` takes it: `https://host[:port]` or
/// `http://host[:port]`, where the host may start with `*.`, or
/// `tauri://host` for desktop windows. Reject other forms to prevent
/// additional directives in the policy.
fn frame_origin(text: &str) -> Option<String> {
    let origin = text.trim_end_matches('/').to_ascii_lowercase();
    let host = origin
        .strip_prefix("https://")
        .or_else(|| origin.strip_prefix("http://"))
        .or_else(|| origin.strip_prefix("tauri://"))?;
    let name = host.strip_prefix("*.").unwrap_or(host);
    let plain = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | ':');
    (!name.is_empty() && name.chars().all(plain)).then_some(origin)
}

/// A directory of this name below `dir`. One that is there already is left as it is.
fn make_dir(dir: &File, name: &OsStr) -> io::Result<()> {
    use std::os::{fd::AsRawFd, unix::ffi::OsStrExt};
    let name = std::ffi::CString::new(name.as_bytes())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "invalid path"))?;
    // SAFETY: dir stays open for the call and name is a terminated string.
    if unsafe { libc::mkdirat(dir.as_raw_fd(), name.as_ptr(), 0o755) } == 0 {
        return Ok(());
    }
    match io::Error::last_os_error() {
        e if e.kind() == io::ErrorKind::AlreadyExists => Ok(()),
        e => Err(e),
    }
}

fn name_of(name: &OsStr) -> io::Result<std::ffi::CString> {
    use std::os::unix::ffi::OsStrExt;
    std::ffi::CString::new(name.as_bytes())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "invalid path"))
}

/// `name` in `dir` unlinked; a symbolic link or folder there is not a file of
/// the language and was refused before (`open_file` follows none).
fn unlink_at(dir: &File, name: &OsStr) -> io::Result<()> {
    use std::os::fd::AsRawFd;
    let name = name_of(name)?;
    // SAFETY: dir stays open for the call and name is a terminated string.
    if unsafe { libc::unlinkat(dir.as_raw_fd(), name.as_ptr(), 0) } == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

/// `name` in `dir` moved to `new` in `into`, only if nothing is there: the
/// system refuses in the same step, so nothing is replaced in between.
fn rename_new(dir: &File, name: &OsStr, into: &File, new: &OsStr) -> io::Result<()> {
    use std::os::fd::AsRawFd;
    let (name, new) = (name_of(name)?, name_of(new)?);
    #[cfg(target_vendor = "apple")]
    // SAFETY: both folders stay open for the call; the names are terminated strings.
    let done = unsafe {
        libc::renameatx_np(
            dir.as_raw_fd(),
            name.as_ptr(),
            into.as_raw_fd(),
            new.as_ptr(),
            libc::RENAME_EXCL,
        )
    };
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    // SAFETY: as above.
    let done = unsafe {
        libc::renameat2(
            dir.as_raw_fd(),
            name.as_ptr(),
            into.as_raw_fd(),
            new.as_ptr(),
            libc::RENAME_NOREPLACE,
        )
    };
    #[cfg(not(any(target_vendor = "apple", all(target_os = "linux", target_env = "gnu"))))]
    // SAFETY: as above. A link fails where the new name is taken; the old one goes after.
    let done = unsafe {
        match libc::linkat(
            dir.as_raw_fd(),
            name.as_ptr(),
            into.as_raw_fd(),
            new.as_ptr(),
            0,
        ) {
            0 => libc::unlinkat(dir.as_raw_fd(), name.as_ptr(), 0),
            failed => failed,
        }
    };
    if done == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

/// Reject writes on a read-only repository mount. A sync would overwrite
/// local changes, so direct the user to the source repository.
const READ_ONLY_NOTE: &str = "this folder is read only here: it is a synced copy of a repository, \
    so the file is changed with a commit to that repository, and this copy follows";

/// Whether the file system that holds this file is mounted read only.
fn on_read_only_mount(file: &File) -> bool {
    use std::os::fd::AsRawFd;
    // SAFETY: fstatvfs only writes into the struct we hand it, for an open descriptor.
    let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
    let done = unsafe { libc::fstatvfs(file.as_raw_fd(), &mut stat) };
    done == 0 && (stat.f_flag & libc::ST_RDONLY) != 0
}

fn io_error(e: io::Error) -> Response {
    match e.kind() {
        io::ErrorKind::NotFound => Response::error(404, "no such file"),
        io::ErrorKind::InvalidData => Response::error(422, e.to_string()),
        _ if e.raw_os_error() == Some(libc::EROFS) => Response::error(403, READ_ONLY_NOTE),
        _ if e.raw_os_error() == Some(libc::ELOOP) => {
            Response::error(403, "symbolic links are not followed")
        }
        io::ErrorKind::InvalidInput | io::ErrorKind::PermissionDenied => {
            Response::error(403, e.to_string())
        }
        _ => Response::error(500, e.to_string()),
    }
}

/// A file of the page this binary was built with, by its name.
pub(crate) fn held(name: &str) -> Option<&'static [u8]> {
    ASSETS
        .iter()
        .find(|(n, _)| *n == name)
        .map(|(_, bytes)| *bytes)
}

fn asset(name: &str) -> Response {
    let name = if name.is_empty() { "index.html" } else { name };
    let Some((_, bytes)) = ASSETS.iter().find(|(n, _)| *n == name) else {
        return if name == "index.html" {
            Response {
                status: 200,
                kind: "text/html; charset=utf-8",
                body: MISSING_PAGE.as_bytes().to_vec(),
                headers: vec![("content-security-policy", CSP.into())],
            }
        } else {
            Response::error(404, "not found")
        };
    };
    let kind = match name.rsplit('.').next() {
        Some("html") => "text/html; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("js") => "text/javascript; charset=utf-8",
        Some("wasm") => "application/wasm",
        Some("woff2") => "font/woff2",
        Some("txt" | "axiom") => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    };
    let tag = format!("\"{}\"", version(&String::from_utf8_lossy(bytes)));
    let policy = if name == EMBED_PAGE { CSP_EMBED } else { CSP };
    Response {
        status: 200,
        kind,
        body: bytes.to_vec(),
        headers: vec![("etag", tag), ("content-security-policy", policy.into())],
    }
}

pub(crate) fn read_request(stream: &TcpStream) -> Result<Request, Response> {
    let bad = |message: &str| Response::error(400, message);
    let mut reader = BufReader::new(stream);
    let mut head = Vec::new();
    loop {
        let mut line = Vec::new();
        let limit = MAX_HEAD.saturating_sub(head.iter().map(|l: &String| l.len() as u64).sum());
        let read = (&mut reader)
            .take(limit)
            .read_until(b'\n', &mut line)
            .map_err(|_| bad("could not read the request"))?;
        if read == 0 || !line.ends_with(b"\n") {
            return Err(Response::error(431, "request head too large or incomplete"));
        }
        let line = String::from_utf8(line).map_err(|_| bad("request head is not UTF-8"))?;
        let line = line.trim_end_matches(['\r', '\n']).to_string();
        if line.is_empty() {
            break;
        }
        head.push(line);
    }
    let first = head.first().ok_or_else(|| bad("empty request"))?;
    let mut parts = first.split(' ');
    let (Some(method), Some(target), Some(_version)) = (parts.next(), parts.next(), parts.next())
    else {
        return Err(bad("malformed request line"));
    };
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let headers: Vec<(String, String)> = head[1..]
        .iter()
        .filter_map(|h| h.split_once(':'))
        .map(|(n, v)| (n.trim().to_string(), v.trim().to_string()))
        .collect();
    let mut request = Request {
        method: method.to_string(),
        path: path.to_string(),
        query: query.to_string(),
        headers,
        body: Vec::new(),
    };
    if request.header("transfer-encoding").is_some() {
        return Err(Response::error(411, "send a content-length"));
    }
    if let Some(length) = request.header("content-length") {
        let length: usize = length.parse().map_err(|_| bad("invalid content-length"))?;
        if length > MAX_BODY {
            return Err(Response::error(413, "the request body is too large"));
        }
        let mut body = vec![0; length];
        reader
            .read_exact(&mut body)
            .map_err(|_| bad("the request body is incomplete"))?;
        request.body = body;
    }
    Ok(request)
}

fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        202 => "Accepted",
        304 => "Not Modified",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        411 => "Length Required",
        413 => "Content Too Large",
        422 => "Unprocessable Content",
        429 => "Too Many Requests",
        431 => "Request Header Fields Too Large",
        503 => "Service Unavailable",
        _ => "Internal Server Error",
    }
}

pub(crate) fn send(mut stream: &TcpStream, response: &Response) -> io::Result<()> {
    let mut head = format!(
        "HTTP/1.1 {} {}\r\ncontent-type: {}\r\ncontent-length: {}\r\nconnection: close\r\n\
         x-content-type-options: nosniff\r\nreferrer-policy: no-referrer\r\ncache-control: no-cache\r\n",
        response.status,
        reason(response.status),
        response.kind,
        response.body.len()
    );
    for (name, value) in &response.headers {
        head.push_str(&format!("{name}: {value}\r\n"));
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes())?;
    stream.write_all(&response.body)?;
    stream.flush()
}

fn connection(server: &Server, stream: TcpStream) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(15)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(30)));
    let response = match read_request(&stream) {
        Ok(request) => server.handle(&request),
        Err(response) => response,
    };
    let _ = send(&stream, &response);
}

struct Slot(Arc<AtomicUsize>);
impl Drop for Slot {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// The policy decides which field to read. Conversions stay here so an
/// invalid earlier port or folder still fails before a later option.
pub(crate) struct Options<'a> {
    pub folder: Option<&'a str>,
    pub codes: Option<&'a str>,
    pub workspace: Option<Folder>,
    pub mode: crate::commands::ServiceMode,
    pub hosts: Vec<String>,
    pub origins: Vec<String>,
    bind: IpAddr,
    port: u16,
}

pub(crate) fn options<'a>(
    args: &'a [String],
    command: crate::commands::Command,
    help: &str,
) -> Result<Options<'a>, u8> {
    use crate::commands::{
        default_port, network_part, service_mode, service_part, ServiceMode, ServicePart,
    };
    let usage = || {
        eprintln!("{help}");
        2u8
    };
    let mut folder = None;
    let mut workspace = None;
    let mut codes = None;
    let mut port = u16::try_from(default_port(command)).map_err(|_| usage())?;
    let mut bind = IpAddr::V4(Ipv4Addr::LOCALHOST);
    let mut allowed = Vec::new();
    let mut origins = Vec::new();
    let mut network = false;
    let mut rest = args.iter().map(String::as_str).peekable();
    while let Some(word) = rest.next() {
        let nonempty = rest.peek().is_some_and(|s| !s.is_empty());
        let part = service_part(command, word.into(), folder.is_some(), nonempty);
        network |= network_part(part);
        let mut value = || rest.next().ok_or_else(usage);
        match part {
            ServicePart::BadServicePart => return Err(usage()),
            ServicePart::FolderName => folder = Some(word),
            ServicePart::WorkspacePath => {
                let path = value()?;
                folder = Some(path);
                match Folder::open(Path::new(path)) {
                    Ok(f) => workspace = Some(f),
                    Err(e) => {
                        eprintln!("cannot open the folder {path}: {e}");
                        return Err(2);
                    }
                }
            }
            ServicePart::CodesPath => codes = Some(value()?),
            ServicePart::PortNumber => port = value()?.parse().map_err(|_| usage())?,
            ServicePart::BindAddress => bind = value()?.parse().map_err(|_| usage())?,
            ServicePart::HostName => allowed.push(host_name(value()?)),
            ServicePart::FrameOrigin => origins.push(frame_origin(value()?).ok_or_else(usage)?),
            ServicePart::AllowedOrigin => {
                origins.push(value()?.trim_end_matches('/').to_ascii_lowercase())
            }
        }
    }
    let mode = service_mode(command, folder.is_some(), codes.is_some(), network);
    if mode == ServiceMode::BadService {
        return Err(usage());
    }
    let mut hosts = vec!["localhost".into(), "127.0.0.1".into(), "::1".into()];
    if !bind.is_unspecified() {
        hosts.push(bind.to_string());
    }
    hosts.extend(allowed);
    Ok(Options {
        folder,
        codes,
        workspace,
        mode,
        hosts,
        origins,
        bind,
        port,
    })
}

impl Options<'_> {
    pub fn listen(&self) -> Option<(TcpListener, String)> {
        let (bind, port) = (self.bind, self.port);
        let listener = TcpListener::bind(SocketAddr::new(bind, port))
            .inspect_err(|e| eprintln!("cannot listen on {bind}:{port}: {e}"))
            .ok()?;
        let address = listener
            .local_addr()
            .map_or(format!("{bind}:{port}"), |a| a.to_string());
        Some((listener, address))
    }
}

pub fn run(args: &[String]) -> u8 {
    let Ok(options) = options(args, crate::commands::Command::ServeFiles, USAGE) else {
        return 2;
    };
    let folder = options.folder.unwrap_or(".");
    let folder = match Folder::open(Path::new(folder)) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("{folder}: {e}");
            return 2;
        }
    };
    let Some((listener, address)) = options.listen() else {
        return 2;
    };
    println!("Axiom editor on http://{address}/ for {}", folder.name());
    if ASSETS.is_empty() {
        println!("This binary has no editor page built in; see `npm run build`.");
    }
    let _ = io::stdout().flush();
    let server = Arc::new(Server {
        folder,
        hosts: options.hosts,
        frames: options.origins,
    });
    let active = Arc::new(AtomicUsize::new(0));
    for stream in listener.incoming() {
        let Ok(stream) = stream else { continue };
        if active.fetch_add(1, Ordering::SeqCst) >= MAX_CONNECTIONS {
            active.fetch_sub(1, Ordering::SeqCst);
            let _ = send(&stream, &Response::error(503, "too many connections"));
            continue;
        }
        let slot = Slot(active.clone());
        let server = server.clone();
        thread::spawn(move || {
            let _slot = slot;
            connection(&server, stream);
        });
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_folder_alone_preserves_mcp_stdio_and_every_network_value_is_checked() {
        use crate::commands::{Command::*, ServiceMode};
        let args = |words: &[&str]| words.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let local = args(&["--folder", "."]);
        let request = options(&local, RunMcp, USAGE).unwrap();
        assert!(request.workspace.is_some());
        assert_eq!(request.mode, ServiceMode::StandardInput);
        for bad in [
            &["--folder", ".", "--folder", "."][..],
            &["--port", "65536", "--port", "0"],
            &["--bind", "bad", "--bind", "::1"],
            &["--allow-host"],
        ] {
            assert!(options(&args(bad), RunMcp, USAGE).is_err());
        }
        let remote = args(&[
            "--allow-origin",
            "https://Example.org/",
            "--allow-host",
            "X:80",
            "--allow-host",
            "y",
            "--port",
            "1",
            "--port",
            "0",
        ]);
        let request = options(&remote, RunMcp, USAGE).unwrap();
        assert_eq!(request.mode, ServiceMode::ListenHttp);
        assert_eq!(request.port, 0);
        assert_eq!(request.origins, ["https://example.org"]);
        assert!(request.hosts.ends_with(&["x".into(), "y".into()]));
    }

    #[test]
    fn service_flags_and_empty_values_keep_their_command_specific_meanings() {
        use crate::commands::Command::*;
        let host = ["--allow-host".into(), String::new()];
        assert!(options(&host, ServeFiles, USAGE).is_err());
        assert!(options(&host, RunMcp, USAGE).is_ok());
        let frame = ["--allow-frame".into(), "https://Example.org/".into()];
        assert_eq!(
            options(&frame, ServeFiles, USAGE).unwrap().origins,
            ["https://example.org"]
        );
        assert!(options(&frame, ShareFiles, USAGE).is_err());
        let share = ["docs".into(), "--codes".into(), "--port".into()];
        assert!(options(&share[..1], ShareFiles, USAGE).is_err());
        assert!(options(&share[1..], ShareFiles, USAGE).is_err());
        assert_eq!(
            options(&share, ShareFiles, USAGE).unwrap().codes,
            Some("--port")
        );
    }

    #[test]
    fn a_write_to_a_read_only_mount_says_where_the_file_is_changed() {
        let answer = io_error(io::Error::from_raw_os_error(libc::EROFS));
        assert_eq!(answer.status, 403);
        let body = String::from_utf8(answer.body.clone()).unwrap();
        assert!(body.contains("synced copy of a repository"), "{body}");
        // A file in the temporary folder is written as usual: no note.
        let path = std::env::temp_dir().join(format!("axiom-ro-{}.axiom", std::process::id()));
        std::fs::write(&path, "x").unwrap();
        assert!(!on_read_only_mount(&File::open(&path).unwrap()));
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn paths_stay_below_the_folder() {
        assert!(relative("a.axiom").is_some());
        assert!(relative("docs/a.ax").is_some());
        for bad in [
            "",
            "/etc/x.axiom",
            "../x.axiom",
            "a/../x.axiom",
            "./x.axiom",
            "a//x.axiom",
            "x.txt",
            ".git/x.axiom",
            "node_modules/x.axiom",
            "a\\x.axiom",
            "a\0.axiom",
        ] {
            assert!(relative(bad).is_none(), "{bad:?}");
        }
    }

    #[test]
    fn a_file_of_code_is_written_as_it_is_and_nothing_hidden_is_one() {
        for good in [
            "src/main.rs",
            "app/src/App.tsx",
            "CMakeLists.txt",
            "cases/a.case",
            "x.TXT",
        ] {
            assert!(writable(good).is_some(), "{good:?}");
            assert!(relative(good).is_none(), "{good:?}");
        }
        for bad in [
            ".env",
            "a/.env.local",
            "photo.png",
            "run/f.f32",
            "target/x.rs",
            "../x.rs",
            "id_rsa",
        ] {
            assert!(writable(bad).is_none(), "{bad:?}");
        }
        let dir = std::env::temp_dir().join(format!("axiom-code-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("src")).unwrap();
        std::fs::write(dir.join("src/main.rs"), "fn main() {}\n").unwrap();
        let folder = Folder::open(&dir).unwrap();
        let listed = json(&folder.answer("GET", "/api/files", "", b""));
        assert_eq!(listed["files"], json!([]));
        assert_eq!(listed["code"], json!(["src/main.rs"]));
        let read = json(&folder.answer("GET", "/api/file", "path=src%2Fmain.rs", b""));
        // Not Axiom: no stored form, no check; a text that would not read is kept.
        let body = json!({ "text": "fn main() {\n{", "version": read["version"] }).to_string();
        let written = folder.answer("PUT", "/api/file", "path=src%2Fmain.rs", body.as_bytes());
        assert_eq!(
            written.status,
            200,
            "{}",
            String::from_utf8_lossy(&written.body)
        );
        assert_eq!(
            std::fs::read_to_string(dir.join("src/main.rs")).unwrap(),
            "fn main() {\n{"
        );
        // Made, renamed within its ending and deleted from the page like a file of the language.
        let body = br#"{"text":"export {};\n"}"#;
        let made = folder.answer("POST", "/api/file", "path=src%2Fb.ts", body);
        assert_eq!(made.status, 201, "{}", String::from_utf8_lossy(&made.body));
        let rename = |query: &str| folder.answer("POST", "/api/rename", query, b"").status;
        assert_eq!(rename("path=src%2Fb.ts&to=src%2Fb.axiom"), 400);
        assert_eq!(rename("path=src%2Fb.ts&to=src%2Fc.ts"), 200);
        assert_eq!(
            std::fs::read_to_string(dir.join("src/c.ts")).unwrap(),
            "export {};\n"
        );
        let deleted = folder.answer("DELETE", "/api/file", "path=src%2Fc.ts", b"");
        assert_eq!(deleted.status, 200);
        assert!(!dir.join("src/c.ts").exists());
        // The tools for agents stay with files of the language.
        assert_eq!(folder.file("src/main.rs").status, 400);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn the_server_says_which_axiom_it_is() {
        let answer = Folder::none().answer("GET", "/api/version", "", b"");
        assert_eq!(answer.status, 200);
        let said: Value = serde_json::from_slice(&answer.body).unwrap();
        assert_eq!(said["version"], env!("CARGO_PKG_VERSION"));
        assert_eq!(said["commit"], axiom_core::COMMIT);
        let label = said["label"].as_str().unwrap();
        assert!(label.starts_with(env!("CARGO_PKG_VERSION")));
        let put = Folder::none().answer("PUT", "/api/version", "", b"");
        assert_eq!(put.status, 405);
    }

    #[test]
    fn a_persons_notation_is_given_and_not_their_file() {
        let answer = Folder::none().answer("GET", "/api/notation", "", b"");
        assert_eq!(answer.status, 200);
        let said: Value = serde_json::from_slice(&answer.body).unwrap();
        let keys: Vec<&String> = said.as_object().unwrap().keys().collect();
        assert_eq!(keys, ["notation", "signs"]);
        assert_eq!(
            Folder::none()
                .answer("PUT", "/api/notation", "", b"")
                .status,
            405
        );
    }
    #[test]
    fn the_standard_library_is_listed_and_read_but_never_written() {
        let folder = Folder::none();
        let body = |answer: &Response| String::from_utf8(answer.body.clone()).unwrap();
        let list = folder.answer("GET", "/api/files", "", b"");
        assert!(
            body(&list).contains(r#""axiom:/icons.axiom""#),
            "{}",
            body(&list)
        );
        let ui = folder.answer("GET", "/api/file", "path=axiom%3A%2Fui.axiom", b"");
        assert_eq!(ui.status, 200);
        let read: Value = serde_json::from_slice(&ui.body).unwrap();
        assert_eq!(read["library"], true);
        assert!(read["text"].as_str().unwrap().contains("Destination Html"));
        for missing in ["axiom%3A%2Fnothing.axiom", "axiom%3A%2F..%2Fui.axiom"] {
            let answer = folder.answer("GET", "/api/file", &format!("path={missing}"), b"");
            assert_eq!(answer.status, 404, "{missing}");
        }
        let written = folder.answer(
            "PUT",
            "/api/file",
            "path=axiom%3A%2Fui.axiom",
            br#"{"text":"x","version":"v"}"#,
        );
        assert_eq!(written.status, 403);
    }

    #[test]
    fn hosts_drop_their_port() {
        assert_eq!(host_name("LocalHost:4870"), "localhost");
        assert_eq!(host_name("[::1]:80"), "::1");
        assert_eq!(host_name("qa-book.example.net"), "qa-book.example.net");
    }

    #[test]
    fn frame_origins_are_plain_origins() {
        assert_eq!(
            frame_origin("https://Chat-Dev.qa-web.vpn.example.net/").as_deref(),
            Some("https://chat-dev.qa-web.vpn.example.net")
        );
        assert_eq!(
            frame_origin("http://127.0.0.1:5191").as_deref(),
            Some("http://127.0.0.1:5191")
        );
        assert_eq!(
            frame_origin("https://*.example.net").as_deref(),
            Some("https://*.example.net")
        );
        assert_eq!(
            frame_origin("tauri://localhost").as_deref(),
            Some("tauri://localhost")
        );
        for bad in [
            "",
            "*",
            "chat.example.net",
            "https://",
            "https://a.example/path",
            "https://a.example; script-src *",
            "https://a.example 'unsafe-inline'",
            "javascript:alert(1)",
            "tauri://",
            "file:///etc",
        ] {
            assert!(frame_origin(bad).is_none(), "{bad:?}");
        }
    }

    #[test]
    fn only_named_pages_may_frame_the_editor() {
        let request = Request {
            method: "GET".into(),
            path: "/".into(),
            query: String::new(),
            headers: vec![("host".into(), "localhost:4870".into())],
            body: Vec::new(),
        };
        let policy = |frames: &[&str]| {
            let server = Server {
                folder: Folder::none(),
                hosts: vec!["localhost".into()],
                frames: frames.iter().map(|f| f.to_string()).collect(),
            };
            let response = server.handle(&request);
            assert_eq!(response.status, 200);
            response
                .headers
                .iter()
                .find(|(name, _)| *name == "content-security-policy")
                .map(|(_, value)| value.clone())
                .expect("a policy")
        };
        assert!(policy(&[]).ends_with("frame-ancestors 'none'"));
        let framed = policy(&["https://host.example", "https://host-dev.example"]);
        assert!(framed.ends_with("frame-ancestors https://host.example https://host-dev.example"));
        assert!(!framed.contains(NO_FRAME) && framed.contains("form-action 'none'"));
    }

    #[test]
    fn the_host_of_an_embed_has_no_origin_and_no_network() {
        // The policy is what keeps a text of a file from reaching the editor.
        for part in [
            "default-src 'none'",
            "sandbox allow-scripts;",
            "frame-ancestors 'self'",
            "form-action 'none'",
        ] {
            assert!(CSP_EMBED.contains(part), "{part}");
        }
        for part in ["connect-src", "allow-same-origin", "http"] {
            assert!(!CSP_EMBED.contains(part), "{part}");
        }
        assert!(CSP_EMBED.ends_with(OWN_FRAME));
        if !ASSETS.iter().any(|(name, _)| *name == EMBED_PAGE) {
            return;
        }
        let policy = |path: &str, frames: &[&str]| {
            let server = Server {
                folder: Folder::none(),
                hosts: vec!["localhost".into()],
                frames: frames.iter().map(|f| f.to_string()).collect(),
            };
            let response = server.handle(&Request {
                method: "GET".into(),
                path: path.into(),
                query: String::new(),
                headers: vec![("host".into(), "localhost:4870".into())],
                body: Vec::new(),
            });
            assert_eq!(response.status, 200);
            let found = response
                .headers
                .iter()
                .find(|(header, _)| *header == "content-security-policy");
            found.map(|(_, value)| value.clone()).expect("a policy")
        };
        assert_eq!(policy("/embed.html", &[]), CSP_EMBED);
        // The page names this server as its base, so a file's path can be its address.
        assert_eq!(policy("/", &[]), CSP.replace(NO_BASE, OWN_BASE));
        // A page that frames the editor is around its embeds too.
        let framed = policy("/embed.html", &["https://host.example"]);
        assert!(framed.ends_with("frame-ancestors 'self' https://host.example"));
        assert!(framed.contains("sandbox allow-scripts;"));
    }

    #[test]
    fn the_path_of_a_file_is_its_address() {
        for path in [
            "/work.axiom",
            "/docs/a.ax",
            "/docs/user%20data.axiom",
            "/src/main.rs",
            "/CMakeLists.txt",
        ] {
            assert!(names_file(path), "{path}");
        }
        for path in [
            "/",
            "/docs/",
            "/.axiom",
            "/docs/.ax",
            "/a.axiom/b",
            "/photo.png",
        ] {
            assert!(!names_file(path), "{path}");
        }
        if held("index.html").is_none() {
            return;
        }
        // A file of the page itself is never taken for a file of code.
        assert!(!names_file("/app.js"));
        let ask = |path: &str, accept: Option<&str>| {
            let server = Server {
                folder: Folder::none(),
                hosts: vec!["localhost".into()],
                frames: Vec::new(),
            };
            let mut headers = vec![("host".to_string(), "localhost:4870".to_string())];
            if let Some(accept) = accept {
                headers.push(("accept".into(), accept.into()));
            }
            server.handle(&Request {
                method: "GET".into(),
                path: path.into(),
                query: String::new(),
                headers,
                body: Vec::new(),
            })
        };
        let text = |response: &Response| String::from_utf8_lossy(&response.body).to_string();
        // A browser that goes to the path of a file gets the page, marked.
        let page = ask(
            "/docs/a.axiom",
            Some("text/html,application/xhtml+xml,*/*;q=0.8"),
        );
        assert_eq!((page.status, page.kind), (200, "text/html; charset=utf-8"));
        assert!(text(&page).contains(ROUTES_MARK));
        assert!(text(&page).find("<base").unwrap() < text(&page).find("<link").unwrap());
        assert_eq!(text(&page), text(&ask("/", None)));
        // The page's own fetch of a file it holds gets that file, and a path that names none gets nothing.
        assert_ne!(ask("/docs/a.axiom", Some("*/*")).status, 200);
        assert!(!text(&ask("/app.js", Some("text/html"))).contains(ROUTES_MARK));
        if held("editor.axiom").is_some() {
            let described = ask("/editor.axiom", None);
            assert_eq!(described.kind, "text/plain; charset=utf-8");
        }
        // Without the mark the page is the one every other host gets.
        assert!(!String::from_utf8_lossy(held("index.html").unwrap()).contains("axiom-routes"));
    }

    fn json(response: &Response) -> Value {
        serde_json::from_slice(&response.body).expect("JSON")
    }

    #[test]
    fn a_folder_says_the_surface_its_files_are_shown_in() {
        let dir = std::env::temp_dir().join(format!("axiom-surface-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("a.axiom"), "project A {\n}\n").unwrap();
        let folder = Folder::open(&dir).unwrap();
        let listed = || json(&folder.answer("GET", "/api/files", "", b""));
        assert_eq!(listed()["surface"], Value::Null);
        std::fs::write(dir.join("axiom.axiom"), "Axiom {\n    surface = lines\n}\n").unwrap();
        assert_eq!(listed()["surface"], json!("lines"));
        assert_eq!(listed()["files"], json!(["a.axiom", "axiom.axiom"]));
        // A value that is none says nothing; `axiom check` is where it is told.
        std::fs::write(dir.join("axiom.axiom"), "Axiom {\n    surface = tabs\n}\n").unwrap();
        assert_eq!(listed()["surface"], Value::Null);
        assert_eq!(listed()["system"], json!([]));
        std::fs::write(
            dir.join("axiom.axiom"),
            "Axiom {\n    system = {\"lib\", web}\n}\n",
        )
        .unwrap();
        assert_eq!(listed()["system"], json!(["lib", "web"]));
        // The project is named by README.axiom; the folder is no checkout, so no branch.
        assert_eq!(listed()["project"], Value::Null);
        std::fs::write(dir.join("README.axiom"), "project \"Shop\" {\n}\n").unwrap();
        assert_eq!(listed()["project"], json!("Shop"));
        assert_eq!(listed()["branch"], Value::Null);
        std::fs::create_dir_all(dir.join(".git")).unwrap();
        std::fs::write(dir.join(".git/HEAD"), "ref: refs/heads/main\n").unwrap();
        assert_eq!(listed()["branch"], json!("main"));
        std::fs::write(
            dir.join(".git/HEAD"),
            "0123456789abcdef0123456789abcdef01234567\n",
        )
        .unwrap();
        assert_eq!(listed()["branch"], json!("0123456"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_folder_says_what_changed_in_it_and_what_agents_say() {
        let dir = std::env::temp_dir().join(format!("axiom-activity-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("a.axiom"), "project A {\n}\n").unwrap();
        let folder = Folder::open(&dir).unwrap();
        // A test does not wait between two looks.
        let report = |after: u64| {
            folder.watching().looked = None;
            json(&folder.answer("GET", "/api/activity", &format!("after={after}"), b""))
        };
        let first = report(0);
        assert_eq!(first["changes"], json!([]));
        assert_eq!(first["watched"], json!(true));

        // Written beside the editor, as an agent does it.
        std::fs::write(dir.join("a.axiom"), "project A {\n    doc \"x\"\n}\n").unwrap();
        std::fs::write(dir.join("b.axiom"), "project B {\n}\n").unwrap();
        std::fs::write(dir.join("notes.txt"), "not a file of the folder").unwrap();
        let said = folder.answer(
            "PUT",
            "/api/agent",
            "id=echo",
            json!({ "name": "Echo", "for": "Sam", "doing": "Writes the docs", "on": "a.axiom", "line": 2 })
                .to_string()
                .as_bytes(),
        );
        assert_eq!(said.status, 200, "{}", String::from_utf8_lossy(&said.body));
        let second = report(0);
        let changes = second["changes"].as_array().unwrap();
        let found: Vec<_> = changes
            .iter()
            .map(|c| (c["path"].as_str().unwrap(), c["kind"].as_str().unwrap()))
            .collect();
        assert_eq!(found, [("a.axiom", "changed"), ("b.axiom", "new")]);
        assert_eq!(
            (
                &changes[0]["first"],
                &changes[0]["added"],
                &changes[0]["via"]
            ),
            (&json!(2), &json!(1), &json!("disk"))
        );
        // The version of a change is the version the file is read with.
        let read = json(&folder.answer("GET", "/api/file", "path=a.axiom", b""));
        assert_eq!(changes[0]["version"], read["version"]);
        assert_eq!(second["agents"][0]["doing"], json!("Writes the docs"));

        // A save through the editor is a change at once, without a look, and only once.
        let body =
            json!({ "text": "project A {\n}\n", "version": read["version"], "agent": "echo" });
        let saved = folder.answer(
            "PUT",
            "/api/file",
            "path=a.axiom",
            body.to_string().as_bytes(),
        );
        assert_eq!(saved.status, 200);
        let third = report(second["seq"].as_u64().unwrap());
        let changes = third["changes"].as_array().unwrap();
        assert_eq!(changes.len(), 1, "{changes:?}");
        assert_eq!(
            (
                &changes[0]["via"],
                &changes[0]["by"],
                &changes[0]["removed"]
            ),
            (&json!("agent"), &json!(["Echo"]), &json!(1))
        );

        std::fs::remove_file(dir.join("b.axiom")).unwrap();
        let fourth = report(third["seq"].as_u64().unwrap());
        assert_eq!(fourth["changes"][0]["kind"], json!("gone"));

        // An agent may be on a file the editor does not show: it works on code too.
        let on = json!({ "on": "crates/axiom-cli/src/main.rs", "line": 3 });
        let said = folder.answer("PUT", "/api/agent", "id=echo", on.to_string().as_bytes());
        assert_eq!(said.status, 200);
        assert_eq!(
            report(0)["agents"][0]["on"],
            json!("crates/axiom-cli/src/main.rs")
        );

        // What an agent says is held against the folder and bounded.
        for (query, body) in [
            ("id=a%20b", json!({})),
            ("", json!({})),
            ("id=x", json!({ "on": "../etc/passwd" })),
            ("id=x", json!({ "on": "docs//a.axiom" })),
            ("id=x", json!({ "on": "/etc/passwd" })),
            ("id=x", json!({ "on": "a/./b.axiom" })),
            ("id=x", json!({ "on": 3 })),
            ("id=x", json!({ "doing": "x".repeat(300) })),
        ] {
            let refused = folder.answer("PUT", "/api/agent", query, body.to_string().as_bytes());
            assert_eq!(refused.status, 400, "{query} {body}");
        }
        assert_eq!(
            folder
                .answer("PUT", "/api/agent", "id=x", b"no json")
                .status,
            400
        );
        assert_eq!(
            folder.answer("POST", "/api/agent", "id=x", b"{}").status,
            405
        );
        let left = json(&folder.answer("DELETE", "/api/agent", "id=echo", b""));
        assert_eq!(left["left"], json!(true));
        assert_eq!(report(0)["agents"], json!([]));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_harness_speaks_for_the_agents_that_work_in_the_folder() {
        let dir = std::env::temp_dir().join(format!("axiom-harness-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("docs")).unwrap();
        let folder = Folder::open(&dir).unwrap();
        let root = folder.name().to_string();
        let say = |id: &str, body: Value| {
            let answer = folder.answer(
                "PUT",
                "/api/agent",
                &format!("id={id}"),
                body.to_string().as_bytes(),
            );
            (answer.status, json(&answer))
        };
        let agents = || {
            folder.watching().looked = None;
            json(&folder.answer("GET", "/api/activity", "after=0", b""))["agents"].clone()
        };
        // An agent that works here, on a file named with its whole path.
        let here = say(
            "s1",
            json!({ "name": "Claude s1", "doing": "Edits", "in": root, "on": format!("{root}/docs/a.axiom"), "line": null }),
        );
        assert_eq!(here, (200, json!({ "heard": "s1" })));
        assert_eq!(agents()[0]["on"], json!("docs/a.axiom"));
        // It runs a command: the place stays. It reads a file of another folder: it has no place here.
        say(
            "s1",
            json!({ "doing": "Runs a command", "in": format!("{root}/docs") }),
        );
        assert_eq!(agents()[0]["on"], json!("docs/a.axiom"));
        assert_eq!(agents()[0]["doing"], json!("Runs a command"));
        say(
            "s1",
            json!({ "doing": "Reads", "in": root, "on": "/etc/hosts", "line": null }),
        );
        assert_eq!(agents()[0]["on"], json!(null));
        // An agent that works elsewhere is not listed, and that is no error.
        for body in [
            json!({ "doing": "Edits", "in": "/somewhere/else", "on": "/somewhere/else/a.axiom" }),
            json!({ "doing": "Runs a command", "in": format!("{root}-other") }),
            json!({ "doing": "Reads", "in": "/somewhere/else", "on": "a.axiom" }),
        ] {
            assert_eq!(
                say("s2", body),
                (200, json!({ "heard": null, "elsewhere": true }))
            );
        }
        assert_eq!(agents().as_array().unwrap().len(), 1);
        // An agent in a folder above is listed once it is on a file of this one.
        let above = dir.parent().unwrap().display().to_string();
        assert_eq!(
            say("s3", json!({ "doing": "Runs a command", "in": above })).1["heard"],
            json!(null)
        );
        let on = say(
            "s3",
            json!({ "doing": "Edits", "in": above, "on": format!("{root}/b.axiom") }),
        );
        assert_eq!(on.1, json!({ "heard": "s3" }));
        // Without `in` a whole path below the folder is taken, and one elsewhere is refused as before.
        assert_eq!(
            say("s4", json!({ "on": format!("{root}/docs/a.axiom") })).0,
            200
        );
        assert_eq!(agents()[2]["on"], json!("docs/a.axiom"));
        assert_eq!(say("s4", json!({ "on": "/etc/hosts" })).0, 400);
        assert_eq!(say("s4", json!({ "on": root.clone() })).0, 400);
        assert_eq!(say("s4", json!({ "doing": "x", "in": 4 })).0, 400);
        std::fs::remove_dir(dir.join("docs")).unwrap();
        std::fs::remove_dir(&dir).unwrap();
    }

    #[test]
    fn what_changes_something_needs_the_header_of_the_page() {
        let server = Server {
            folder: Folder::none(),
            hosts: vec!["localhost".into()],
            frames: Vec::new(),
        };
        let ask = |method: &str, path: &str, headers: &[(&str, &str)]| {
            let mut all = vec![("host".to_string(), "localhost:4870".to_string())];
            all.extend(headers.iter().map(|(n, v)| (n.to_string(), v.to_string())));
            let (path, query) = path.split_once('?').unwrap_or((path, ""));
            server
                .handle(&Request {
                    method: method.into(),
                    path: path.into(),
                    query: query.into(),
                    headers: all,
                    body: b"{}".to_vec(),
                })
                .status
        };
        let own = ("x-axiom-editor", "1");
        assert_eq!(ask("PUT", "/api/agent?id=a", &[]), 403);
        assert_eq!(ask("DELETE", "/api/agent?id=a", &[]), 403);
        assert_eq!(ask("PUT", "/api/agent?id=a", &[own]), 200);
        // A page elsewhere cannot say it for an agent.
        let elsewhere = ("origin", "https://example.org");
        assert_eq!(ask("PUT", "/api/agent?id=a", &[own, elsewhere]), 403);
        assert_eq!(
            ask(
                "PUT",
                "/api/agent?id=a",
                &[own, ("origin", "http://localhost:4870")]
            ),
            200
        );
        assert_eq!(ask("GET", "/api/activity", &[]), 200);
        assert_eq!(ask("DELETE", "/api/agent?id=a", &[own]), 200);
    }

    #[test]
    fn the_page_makes_a_new_file_and_never_replaces_one() {
        let dir = std::env::temp_dir().join(format!("axiom-new-file-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        let folder = Folder::open(&dir).unwrap();
        let body = br#"{"text":"Box {\n    a = 1\n}\n"}"#;
        let made = folder.answer("POST", "/api/file", "path=ui%2Fpage.axiom", body);
        assert_eq!(made.status, 201);
        assert_eq!(
            std::fs::read_to_string(dir.join("ui/page.axiom")).unwrap(),
            "Box {\n    a = 1\n}\n"
        );
        let again = folder.answer("POST", "/api/file", "path=ui%2Fpage.axiom", body);
        assert_eq!(again.status, 409);
        let refused = folder.answer("POST", "/api/file", "path=notes.bin", body);
        assert_eq!(refused.status, 400);
        let empty = folder.answer("POST", "/api/file", "path=a.axiom", b"{}");
        assert_eq!(empty.status, 400);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn the_page_renames_and_deletes_a_file_of_the_folder_and_nothing_else() {
        let dir = std::env::temp_dir().join(format!("axiom-rename-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        std::fs::write(dir.join("a.axiom"), "A {\n}\n").unwrap();
        std::fs::write(dir.join("b.axiom"), "B {\n}\n").unwrap();
        std::fs::write(dir.join("notes.bin"), "kept").unwrap();
        let folder = Folder::open(&dir).unwrap();
        let rename = |query: &str| folder.answer("POST", "/api/rename", query, b"").status;
        let delete = |path: &str| {
            let query = format!("path={path}");
            folder.answer("DELETE", "/api/file", &query, b"").status
        };
        let read = |path: &str| std::fs::read_to_string(dir.join(path)).unwrap();
        // A name that is taken is not replaced; the ending stays; nothing leaves the folder.
        assert_eq!(rename("path=a.axiom&to=b.axiom"), 409);
        assert_eq!(rename("path=a.axiom&to=a.ax"), 400);
        assert_eq!(rename("path=a.axiom&to=..%2Fa.axiom"), 400);
        assert_eq!(rename("path=a.axiom&to=axiom%3A%2Fa.axiom"), 403);
        assert_eq!(rename("path=missing.axiom&to=c.axiom"), 404);
        assert_eq!(read("b.axiom"), "B {\n}\n");
        assert_eq!(rename("path=a.axiom&to=ui%2Fc.axiom"), 200);
        assert!(!dir.join("a.axiom").exists());
        assert_eq!(read("ui/c.axiom"), "A {\n}\n");
        // Deleting: a file of the language below the folder, nothing else.
        assert_eq!(delete("notes.bin"), 400);
        assert_eq!(delete("axiom%3A%2Fui.axiom"), 403);
        assert_eq!(delete("..%2Fb.axiom"), 400);
        assert_eq!(delete("ui"), 400);
        assert_eq!(delete("ui%2Fc.axiom"), 200);
        assert!(!dir.join("ui/c.axiom").exists());
        assert_eq!(delete("ui%2Fc.axiom"), 404);
        assert!(dir.join("notes.bin").exists() && dir.join("b.axiom").exists());
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(dir.join("b.axiom"), dir.join("link.axiom")).unwrap();
            assert_eq!(delete("link.axiom"), 403);
            assert!(dir.join("link.axiom").exists());
        }
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn the_folder_editor_saves_the_configured_surface_and_keeps_version_checks() {
        let dir = std::env::temp_dir().join(format!("axiom-stored-surface-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        std::fs::write(
            dir.join("axiom.axiom"),
            "Axiom {
    stored = indent
}
",
        )
        .unwrap();
        std::fs::write(
            dir.join("shop.axiom"),
            "Shop:
    price = 1
",
        )
        .unwrap();
        let folder = Folder::open(&dir).unwrap();
        let read = folder.answer("GET", "/api/file", "path=shop.axiom", b"");
        assert_eq!(read.status, 200);
        let doc = json(&read);
        assert_eq!(
            doc["text"],
            "Shop {
    price = 1
}
"
        );
        let edit = json!({ "text": "Shop {
    price = 2
}
", "version": doc["version"] });
        let save = || {
            folder.answer(
                "PUT",
                "/api/file",
                "path=shop.axiom",
                edit.to_string().as_bytes(),
            )
        };
        assert_eq!(save().status, 200);
        assert_eq!(
            std::fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop:
    price = 2
"
        );
        assert_eq!(save().status, 409);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_folder_answers_the_calls_of_the_page() {
        let dir = std::env::temp_dir().join(format!("axiom-folder-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("docs")).unwrap();
        std::fs::write(dir.join("docs/a.axiom"), "project A {\n}\n").unwrap();
        let folder = Folder::open(&dir).unwrap();

        std::fs::create_dir_all(dir.join(".agents/skills")).unwrap();
        std::fs::write(dir.join(".agents/skills/s.ax"), "s {\n}\n").unwrap();
        std::fs::write(dir.join(".hidden.axiom"), "h {\n}\n").unwrap();
        let list = json(&folder.answer("GET", "/api/files", "", b""));
        assert_eq!(list["files"], json!(["docs/a.axiom"]));
        for hidden in [".agents%2Fskills%2Fs.ax", ".hidden.axiom"] {
            let query = format!("path={hidden}");
            assert_eq!(folder.answer("GET", "/api/file", &query, b"").status, 400);
        }
        let read = folder.answer("GET", "/api/file", "path=docs%2Fa.axiom", b"");
        assert_eq!(read.status, 200);
        let version = json(&read)["version"].as_str().unwrap().to_string();

        let body = json!({ "text": "project A {\n  doc \"x\"\n}\n", "version": version });
        let saved = folder.answer(
            "PUT",
            "/api/file",
            "path=docs/a.axiom",
            body.to_string().as_bytes(),
        );
        assert_eq!(saved.status, 200);
        // The old version no longer matches: the file changed since it was read.
        let stale = folder.answer(
            "PUT",
            "/api/file",
            "path=docs/a.axiom",
            body.to_string().as_bytes(),
        );
        assert_eq!(stale.status, 409);
        assert_eq!(
            folder
                .answer("GET", "/api/file", "path=../x.axiom", b"")
                .status,
            400
        );
        assert_eq!(folder.answer("DELETE", "/api/file", "", b"").status, 400);
        assert_eq!(folder.answer("PATCH", "/api/file", "", b"").status, 405);
        assert_eq!(
            folder.answer("GET", "/no-such-file.js", "", b"").status,
            404
        );
        // A draft is saved as written; it is not formatted.
        std::fs::write(dir.join("docs/d.axiom"), "@draft\nx {\n").unwrap();
        let read = folder.answer("GET", "/api/file", "path=docs/d.axiom", b"");
        let version = json(&read)["version"].as_str().unwrap().to_string();
        let draft = "@draft\nx  {  maybe ]\n";
        let body = json!({ "text": draft, "version": version });
        let saved = folder.answer(
            "PUT",
            "/api/file",
            "path=docs/d.axiom",
            body.to_string().as_bytes(),
        );
        assert_eq!(saved.status, 200);
        assert_eq!(
            std::fs::read_to_string(dir.join("docs/d.axiom")).unwrap(),
            draft
        );
        // Text that is not a draft and does not read is still refused.
        let version = json(&saved)["version"].as_str().unwrap().to_string();
        let body = json!({ "text": "x {\n", "version": version });
        let refused = folder.answer(
            "PUT",
            "/api/file",
            "path=docs/d.axiom",
            body.to_string().as_bytes(),
        );
        assert_eq!(refused.status, 422);
        let page = folder.answer("GET", "/", "", b"");
        assert_eq!((page.status, page.kind), (200, "text/html; charset=utf-8"));

        // A renderer is read and nothing else: no other kind of file, nothing hidden, no write.
        std::fs::write(dir.join("docs/dial.jsx"), "export default () => null\n").unwrap();
        std::fs::write(dir.join("docs/notes.txt"), "no renderer\n").unwrap();
        let dial = folder.answer("GET", "/api/renderer", "path=docs%2Fdial.jsx", b"");
        assert_eq!(dial.status, 200);
        assert_eq!(json(&dial)["text"], json!("export default () => null\n"));
        for bad in [
            "docs/notes.txt",
            "docs/a.axiom",
            "../dial.jsx",
            ".agents/x.jsx",
            "",
        ] {
            let query = format!("path={bad}");
            assert_eq!(
                folder.answer("GET", "/api/renderer", &query, b"").status,
                400,
                "{bad}"
            );
        }
        assert_eq!(
            folder
                .answer("GET", "/api/renderer", "path=docs/none.jsx", b"")
                .status,
            404
        );
        assert_eq!(
            folder
                .answer("PUT", "/api/renderer", "path=docs/dial.jsx", b"{}")
                .status,
            405
        );
        assert_eq!(
            folder
                .answer("GET", "/api/file", "path=docs/dial.jsx", b"")
                .status,
            400
        );
        let list = json(&folder.answer("GET", "/api/files", "", b""));
        assert!(!list["files"].to_string().contains("dial.jsx"));

        // What a file may import is read as it is, so the page checks the
        // file with it (README.axiom imports ./docs/language.md); it is
        // never written, and nothing else is read.
        std::fs::write(
            dir.join("docs/language.md"),
            "# Language\n\n```axiom\nA\n```\n",
        )
        .unwrap();
        std::fs::write(dir.join("docs/steps.pseudo"), "step one\n").unwrap();
        let md = folder.answer("GET", "/api/file", "path=docs%2Flanguage.md", b"");
        assert_eq!(md.status, 200);
        assert_eq!(json(&md)["text"], json!("# Language\n\n```axiom\nA\n```\n"));
        assert!(json(&md)["version"].is_string());
        let pseudo = folder.answer("GET", "/api/file", "path=docs/steps.pseudo", b"");
        assert_eq!(json(&pseudo)["text"], json!("step one\n"));
        for bad in [
            "docs/notes.bin",
            "../language.md",
            ".agents/x.md",
            "docs/none.md",
        ] {
            let status = folder
                .answer("GET", "/api/file", &format!("path={bad}"), b"")
                .status;
            assert!(status == 400 || status == 404, "{bad}: {status}");
        }
        // Markdown is a file of code to the page: written as it is, listed apart.
        let body = json!({ "text": "# Mine\n", "version": json(&md)["version"] });
        let written = folder.answer(
            "PUT",
            "/api/file",
            "path=docs/language.md",
            body.to_string().as_bytes(),
        );
        assert_eq!(written.status, 200);
        assert_eq!(
            std::fs::read_to_string(dir.join("docs/language.md")).unwrap(),
            "# Mine\n"
        );
        let list = json(&folder.answer("GET", "/api/files", "", b""));
        assert!(!list["files"].to_string().contains("language.md"));
        assert!(list["code"].to_string().contains("docs/language.md"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn no_folder_lists_nothing() {
        let folder = Folder::none();
        assert_eq!(
            json(&folder.answer("GET", "/api/files", "", b"")),
            json!({ "root": "", "files": [], "library": library_files() })
        );
        assert_eq!(
            folder
                .answer("GET", "/api/file", "path=a.axiom", b"")
                .status,
            404
        );
    }

    #[test]
    fn query_values_are_decoded() {
        assert_eq!(
            decode("docs%2Fa%20b.axiom").as_deref(),
            Some("docs/a b.axiom")
        );
        assert_eq!(decode("%zz"), None);
    }
}
