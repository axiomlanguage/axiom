//! Axiom Dev: the editor page of `axiom serve` in a window of its own, on one
//! folder of this machine.
//!
//! The page (out/web, embedded in axiom-cli at build time) and its file side
//! (`api/files`, `api/file`, writes with a version) come from
//! `axiom_cli::serve::Folder`, the same code `axiom serve` runs. They are
//! answered through the app's own URL scheme, `axiom://localhost/`, so
//! nothing listens on a port and the origin stays the same between starts:
//! local storage keeps the playground and the view.
//!
//! Usage: `axiom-desktop [folder] [#play=…]`. Without a folder the app opens
//! the last one; without any, the page opens the playground. Another folder
//! is opened while the app runs (`api/open-folder`, the folder dialog). A
//! `#play=` link, alone or as the end of a full address, opens that
//! playground text.
//!
//! A file of the language opens too: named in place of the folder, or handed
//! over by the system when it is opened in the Finder (`bundle.fileAssociations`
//! in tauri.conf.json makes the app the editor of `.axiom` and `.ax`). The app
//! opens the folder the file belongs to (`place`) and the page shows the file.
use axiom_cli::serve::Folder;
use std::{
    fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, RwLock},
};
use tauri::{http, AppHandle, Manager, WebviewUrl, WebviewWindowBuilder};

const SCHEME: &str = "axiom";
/// Where the last folder is kept, in the app's data folder.
const LAST: &str = "last-folder";
/// The folders opened before, most recent first, one per line, beside it.
const RECENT: &str = "recent-folders";
/// How many of them are kept.
const KEEP: usize = 8;

/// What the command line asks for: a folder and an address fragment.
#[derive(Debug, Default, PartialEq)]
struct Asked {
    folder: Option<PathBuf>,
    fragment: Option<String>,
}

fn asked(args: impl IntoIterator<Item = String>) -> Asked {
    let mut result = Asked::default();
    for arg in args {
        // Finder used to add a process serial number; it is no folder.
        if arg.starts_with("-psn_") {
            continue;
        }
        if let Some(at) = arg.find("#play") {
            result.fragment = Some(arg[at..].to_string());
        } else if result.folder.is_none() {
            result.folder = Some(PathBuf::from(arg));
        }
    }
    result
}

/// The open dialog for a folder, starting at `start`; None when cancelled or
/// not on macOS. It is a panel of the app itself: an `osascript` dialog
/// belonged to a process without a window, which macOS does not let come to
/// the front, so it opened behind other windows and the app waited for it
/// without a window (2026-12-10). A panel of
/// the app comes with it when the app is brought to the front, also by a
/// click on its icon in the Dock.
#[cfg(target_os = "macos")]
fn dialog(start: Option<&Path>) -> Option<PathBuf> {
    use objc2::MainThreadMarker;
    use objc2_app_kit::{NSModalResponseOK, NSOpenPanel};
    use objc2_foundation::{NSString, NSURL};
    let mtm = MainThreadMarker::new()?;
    let panel = NSOpenPanel::openPanel(mtm);
    panel.setCanChooseDirectories(true);
    panel.setCanChooseFiles(false);
    panel.setAllowsMultipleSelection(false);
    // A new, empty folder is made in the panel itself.
    panel.setCanCreateDirectories(true);
    panel.setMessage(Some(&NSString::from_str("Open a folder in Axiom")));
    panel.setPrompt(Some(&NSString::from_str("Open")));
    if let Some(start) = start.and_then(Path::to_str) {
        panel.setDirectoryURL(Some(&NSURL::fileURLWithPath(&NSString::from_str(start))));
    }
    if panel.runModal() != NSModalResponseOK {
        return None;
    }
    let path = panel.URL()?.path()?;
    Some(PathBuf::from(path.to_string()))
}

#[cfg(not(target_os = "macos"))]
fn dialog(_start: Option<&Path>) -> Option<PathBuf> {
    None
}

/// The folder to open at the start: the one asked for, else the last one,
/// else none. It never asks with the dialog: a modal panel during the
/// launch held the app (started behind other windows, the panel was not
/// seen) and AppKit keeps a Quit back while a panel is open, so the app did
/// not quit (2026-12-10, seen by the agent manager on `osascript … quit`
/// and Cmd+Q). The dialog comes when the person asks for another folder.
fn choose(
    asked: Option<&Path>,
    last: Option<PathBuf>,
) -> Result<(Folder, Option<PathBuf>), String> {
    if let Some(path) = asked {
        return Folder::open(path)
            .map(|f| (f, Some(path.to_path_buf())))
            .map_err(|e| format!("{}: {e}", path.display()));
    }
    Ok(match last.as_deref().map(|p| (p, Folder::open(p))) {
        Some((path, Ok(folder))) => (folder, Some(path.to_path_buf())),
        _ => (Folder::none(), None),
    })
}

/// Where a file that is handed to the app opens: the folder and the file's path
/// below it, with `/` between its parts. `file` is absolute and resolved. The
/// folder that is open stays when the file is in it. Else it is the nearest
/// folder above the file that holds `axiom.axiom` or `.git`. The home folder
/// and the folders above it are never taken, so that a repository kept in the
/// home folder itself does not open all of it; a project on another volume is
/// found. Else it is the folder the file lies in.
fn place(file: &Path, open: Option<&Path>, home: Option<&Path>) -> Option<(PathBuf, String)> {
    let parent = file.parent()?;
    let project = || {
        parent
            .ancestors()
            .take_while(|folder| home.is_none_or(|home| !home.starts_with(folder)))
            .find(|folder| folder.join("axiom.axiom").is_file() || folder.join(".git").exists())
    };
    let root = match open {
        Some(open) if file.starts_with(open) => open,
        _ => project().unwrap_or(parent),
    };
    let below: Vec<String> = file
        .strip_prefix(root)
        .ok()?
        .components()
        .map(|part| part.as_os_str().to_string_lossy().into_owned())
        .collect();
    Some((root.to_path_buf(), below.join("/")))
}

/// A path as the page names a file after `#` (web/src/app.ts, `fileAddress`):
/// every byte but letters, digits and `-_.~` as `%XX`.
fn fragment(path: &str) -> String {
    let mut text = String::from("#");
    for byte in path.bytes() {
        if byte.is_ascii_alphanumeric() || b"-_.~".contains(&byte) {
            text.push(byte as char);
        } else {
            text.push_str(&format!("%{byte:02X}"));
        }
    }
    text
}

/// The home folder, which is no project folder, nor is one above it (`place`).
fn home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .and_then(|home| fs::canonicalize(home).ok())
}

/// The folder the app is open on: what answers the page, and where it is.
struct Opened {
    folder: Folder,
    path: Option<PathBuf>,
}

/// The folders kept in `RECENT`: one path per line, empty lines left out.
fn recent_in(text: &str) -> Vec<PathBuf> {
    text.lines()
        .map(str::trim_end)
        .filter(|line| !line.is_empty())
        .map(PathBuf::from)
        .collect()
}

/// `path` first, the others after it in their order, at most `KEEP`.
fn remember(recent: &[PathBuf], path: &Path) -> Vec<PathBuf> {
    let mut kept = vec![path.to_path_buf()];
    kept.extend(recent.iter().filter(|p| p.as_path() != path).cloned());
    kept.truncate(KEEP);
    kept
}

/// The open folder, which the page can change while the app runs (2026-12-10), and the app's data folder, where the
/// last and the recent folders are kept. Each request takes the folder that
/// is open when it comes; one that changes it does not wait for others.
struct Shared {
    opened: RwLock<Arc<Opened>>,
    data: PathBuf,
    /// A file or folder the system handed over while the app runs, until the
    /// page takes it (`POST api/open-file`).
    handed: Mutex<Option<PathBuf>>,
}

impl Shared {
    fn current(&self) -> Arc<Opened> {
        self.opened
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    fn recent(&self) -> Vec<PathBuf> {
        let kept = fs::read_to_string(self.data.join(RECENT)).unwrap_or_default();
        let mut recent = recent_in(&kept);
        // An app that kept only the last folder before has that one.
        if recent.is_empty() {
            recent = recent_in(&fs::read_to_string(self.data.join(LAST)).unwrap_or_default());
        }
        recent
    }

    /// Keeps `path` as the last folder and the first of the recent ones.
    fn keep(&self, path: &Path) -> std::io::Result<()> {
        fs::create_dir_all(&self.data)?;
        fs::write(self.data.join(LAST), format!("{}\n", path.display()))?;
        let lines: Vec<String> = remember(&self.recent(), path)
            .iter()
            .map(|p| p.display().to_string())
            .collect();
        fs::write(self.data.join(RECENT), lines.join("\n") + "\n")
    }

    /// Opens `path` in place of the folder that is open.
    fn switch(&self, path: &Path) -> Result<(), String> {
        let path = fs::canonicalize(path).map_err(|e| format!("{}: {e}", path.display()))?;
        let folder = Folder::open(&path).map_err(|e| format!("{}: {e}", path.display()))?;
        self.keep(&path).map_err(|e| e.to_string())?;
        *self.opened.write().unwrap_or_else(|e| e.into_inner()) = Arc::new(Opened {
            folder,
            path: Some(path),
        });
        Ok(())
    }

    /// Opens what the system handed over: a folder in place of the open one,
    /// a file in the folder `place` gives it. Says whether the folder changed
    /// and the file's path below it.
    fn take(&self, handed: &Path) -> Result<(bool, Option<String>), String> {
        let handed = fs::canonicalize(handed).map_err(|e| format!("{}: {e}", handed.display()))?;
        if handed.is_dir() {
            self.switch(&handed)?;
            return Ok((true, None));
        }
        let current = self.current();
        let (root, below) = place(&handed, current.path.as_deref(), home().as_deref())
            .ok_or_else(|| format!("{}: no folder", handed.display()))?;
        let switched = current.path.as_deref() != Some(root.as_path());
        if switched {
            self.switch(&root)?;
        }
        Ok((switched, Some(below)))
    }
}

/// Keeps what the system handed over and tells the page, which saves what is
/// typed and then takes it (web/src/app.ts, `takeHanded`). A page that is not
/// loaded yet asks once when it starts.
#[cfg(target_os = "macos")]
fn hand(app: &AppHandle, shared: &Shared, path: PathBuf) {
    *shared.handed.lock().unwrap_or_else(|e| e.into_inner()) = Some(path);
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.eval("window.dispatchEvent(new Event('axiom-open'))");
        // macOS brings the app to the front itself, unless it was asked not to (`open -g`).
        let _ = window.unminimize();
    }
}

/// The refusal of a request that does not come from the editor page, which
/// says so in a header a plain link or form cannot send.
fn refusal(request: &http::Request<Vec<u8>>) -> Option<http::Response<Vec<u8>>> {
    let said = request
        .headers()
        .get("x-axiom-editor")
        .and_then(|v| v.to_str().ok());
    (said != Some("1")).then(|| {
        json(
            403,
            serde_json::json!({ "error": "needs the header x-axiom-editor: 1" }),
        )
    })
}

/// A JSON answer of the app's own.
fn json(status: u16, value: serde_json::Value) -> http::Response<Vec<u8>> {
    let mut response = http::Response::new(value.to_string().into_bytes());
    *response.status_mut() = http::StatusCode::from_u16(status).unwrap_or_default();
    response.headers_mut().insert(
        "content-type",
        http::HeaderValue::from_static("application/json"),
    );
    response
}

/// The folder dialog, shown by the main thread, which AppKit asks for; the
/// request waits for it on its own thread.
fn pick(app: &AppHandle, start: Option<PathBuf>) -> Option<PathBuf> {
    let (send, receive) = std::sync::mpsc::channel();
    app.run_on_main_thread(move || {
        let _ = send.send(dialog(start.as_deref()));
    })
    .ok()?;
    receive.recv().ok().flatten()
}

/// The page's request in the app. The app answers two of its own:
/// `GET api/folders` (the open folder and the recent ones) and
/// `POST api/open-folder` (`?recent=N` one of those, else the folder dialog,
/// where a new folder can be made too), which opens the folder in place of
/// the one that is open; the page then starts over on it (web/src/app.ts).
/// `POST api/open-file` opens what the system handed over (`Shared::take`).
/// `POST api/window/drag` and `api/window/zoom` move and zoom the window from
/// the page's bar, which is its title bar. Everything else is the open folder's.
fn desktop(app: &AppHandle, request: &http::Request<Vec<u8>>) -> http::Response<Vec<u8>> {
    let shared = app.state::<Shared>();
    let uri = request.uri();
    let query = uri.query().unwrap_or("");
    match (request.method().as_str(), uri.path()) {
        ("GET", "/api/folders") => {
            let current = shared.current();
            let recent: Vec<serde_json::Value> = shared
                .recent()
                .iter()
                .map(|p| {
                    let name = p.file_name().map(|n| n.to_string_lossy().into_owned());
                    serde_json::json!({ "path": p, "name": name.unwrap_or_else(|| p.display().to_string()) })
                })
                .collect();
            json(
                200,
                serde_json::json!({ "current": current.path, "recent": recent }),
            )
        }
        ("POST", "/api/open-folder") => {
            if let Some(refused) = refusal(request) {
                return refused;
            }
            let asked = query
                .split('&')
                .find_map(|pair| pair.strip_prefix("recent="))
                .and_then(|n| n.parse::<usize>().ok());
            let chosen = match asked {
                Some(n) => shared.recent().get(n).cloned(),
                None => pick(app, shared.current().path.clone()),
            };
            let Some(path) = chosen else {
                return json(200, serde_json::json!({ "opened": false }));
            };
            match shared.switch(&path) {
                Ok(()) => json(200, serde_json::json!({ "opened": true })),
                Err(e) => json(404, serde_json::json!({ "error": e })),
            }
        }
        // What the system handed over (a file opened in the Finder): the page
        // asks for it after it saved what is typed. Only the system names the
        // path; the page cannot ask for one.
        ("POST", "/api/open-file") => {
            if let Some(refused) = refusal(request) {
                return refused;
            }
            let handed = shared
                .handed
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .take();
            let Some(handed) = handed else {
                return json(200, serde_json::json!({ "opened": false }));
            };
            match shared.take(&handed) {
                Ok((switched, path)) => json(
                    200,
                    serde_json::json!({ "opened": true, "switched": switched, "path": path }),
                ),
                Err(e) => json(404, serde_json::json!({ "error": e })),
            }
        }
        // The page's bar is the title bar (web/src/app.ts, wireWindowBar):
        // a press on it moves the window, a double press zooms it.
        ("POST", "/api/window/drag") | ("POST", "/api/window/zoom") => {
            if let Some(refused) = refusal(request) {
                return refused;
            }
            let Some(window) = app.get_webview_window("main") else {
                return json(404, serde_json::json!({ "error": "no window" }));
            };
            let done = if uri.path().ends_with("drag") {
                window.start_dragging()
            } else {
                match window.is_maximized() {
                    Ok(true) => window.unmaximize(),
                    _ => window.maximize(),
                }
            };
            match done {
                Ok(()) => json(200, serde_json::json!({ "done": true })),
                Err(e) => json(500, serde_json::json!({ "error": e.to_string() })),
            }
        }
        _ => answer(&shared.current(), request),
    }
}

/// The page's request answered by the folder, as the scheme handler returns it.
/// `POST api/reveal?path=` is the app's own: the file is shown in the Finder
/// (the context menu of the files, web/src/app.ts), if it is one of the folder.
fn answer(opened: &Opened, request: &http::Request<Vec<u8>>) -> http::Response<Vec<u8>> {
    let uri = request.uri();
    let query = uri.query().unwrap_or("");
    if request.method() == http::Method::POST && uri.path() == "/api/reveal" {
        let (status, said) = reveal(opened, query);
        let mut response = http::Response::new(format!("{{\"said\":\"{said}\"}}").into_bytes());
        *response.status_mut() = http::StatusCode::from_u16(status).unwrap_or_default();
        response.headers_mut().insert(
            "content-type",
            http::HeaderValue::from_static("application/json"),
        );
        return response;
    }
    let answer = opened
        .folder
        .answer(request.method().as_str(), uri.path(), query, request.body());
    let mut response = http::Response::builder()
        .status(answer.status)
        .header("content-type", answer.kind)
        .header("cache-control", "no-cache")
        .header("x-content-type-options", "nosniff");
    for (name, value) in &answer.headers {
        response = response.header(*name, value);
    }
    response.body(answer.body).unwrap_or_else(|_| {
        let mut broken = http::Response::new(b"the answer could not be built".to_vec());
        *broken.status_mut() = http::StatusCode::INTERNAL_SERVER_ERROR;
        broken
    })
}

/// Shows a file of the folder in the Finder, selected; without a path the
/// folder itself, opened.
fn reveal(opened: &Opened, query: &str) -> (u16, &'static str) {
    let Some(root) = &opened.path else {
        return (404, "no folder is open");
    };
    let mut open = std::process::Command::new("/usr/bin/open");
    if query.split('&').any(|pair| pair.starts_with("path=")) {
        let Some(file) = opened.folder.file_below(query) else {
            return (404, "no such file");
        };
        open.arg("-R").arg(root.join(file));
    } else {
        open.arg(root);
    }
    let shown = open.status();
    match shown {
        Ok(status) if status.success() => (200, "shown"),
        _ => (500, "the Finder did not show it"),
    }
}

/// The menu item that closes the window, on Shift+Cmd+W (see `main`).
#[cfg(target_os = "macos")]
const CLOSE_WINDOW: &str = "close-window";

fn live_site(url: &tauri::Url) -> bool {
    url.scheme() == "https"
        && url.port().is_none()
        && url.username().is_empty()
        && url.password().is_none()
        && url
            .host_str()
            .is_some_and(|host| host.ends_with(".chatgpt.site"))
}

fn main() {
    let asked = asked(std::env::args().skip(1));
    // A file opened in the Finder starts the app without naming it on the
    // command line: macOS hands it over as an event, which can come before
    // the setup below. It waits here until then.
    let early: Arc<Mutex<Option<PathBuf>>> = Arc::default();
    #[cfg(target_os = "macos")]
    let waiting = early.clone();
    let builder = tauri::Builder::default();
    // Started in the background (`open -g`), the app stays behind: at launch it
    // activates only when no other app is active. A start from the Dock or
    // Finder is activated by macOS itself.
    #[cfg(target_os = "macos")]
    let builder = builder.activate_ignoring_other_apps(false);
    // Tauri's menu of the Mac gives Cmd+W to Close Window. The editor keeps it
    // to close the open file's tab (web/src/app.ts, as web/features.axiom
    // says); the window closes with Shift+Cmd+W.
    #[cfg(target_os = "macos")]
    let builder = builder
        .menu(|app| {
            let menu = tauri::menu::Menu::default(app)?;
            for item in menu.items()? {
                let Some(file) = item.as_submenu() else {
                    continue;
                };
                if file.text()? != "File" {
                    continue;
                }
                while file.remove_at(0)?.is_some() {}
                file.append(&tauri::menu::MenuItem::with_id(
                    app,
                    CLOSE_WINDOW,
                    "Close Window",
                    true,
                    Some("Shift+CmdOrCtrl+W"),
                )?)?;
            }
            Ok(menu)
        })
        .on_menu_event(|app, event| {
            if event.id() == CLOSE_WINDOW {
                if let Some(window) = app.get_webview_window("main") {
                    let _ = window.close();
                }
            }
        });
    builder
        .register_asynchronous_uri_scheme_protocol(SCHEME, |context, request, responder| {
            // The site approval window must never read the local folder.
            if context.webview_label() != "main" {
                responder.respond(
                    http::Response::builder()
                        .status(403)
                        .body(Vec::<u8>::new())
                        .unwrap(),
                );
                return;
            }
            let app = context.app_handle().clone();
            // Listing a large folder, or the folder dialog, must not hold up the window.
            std::thread::spawn(move || responder.respond(desktop(&app, &request)));
        })
        .setup(move |app| {
            let data = app.path().app_data_dir()?;
            let kept = data.join(LAST);
            let last = fs::read_to_string(&kept)
                .ok()
                .map(|p| PathBuf::from(p.trim_end()));
            // A file in place of the folder: its folder, and the file after `#`.
            let first = early
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .take()
                .or(asked.folder);
            let file = first
                .as_deref()
                .and_then(|p| fs::canonicalize(p).ok())
                .filter(|p| p.is_file())
                .and_then(|file| {
                    let last = last.as_deref().and_then(|p| fs::canonicalize(p).ok());
                    place(&file, last.as_deref(), home().as_deref())
                });
            let (first, named) = match file {
                Some((root, below)) => (Some(root), Some(fragment(&below))),
                None => (first, asked.fragment),
            };
            let (folder, path) = choose(first.as_deref(), last)?;
            let path = path.as_ref().and_then(|p| fs::canonicalize(p).ok());
            let shared = Shared {
                opened: RwLock::new(Arc::new(Opened {
                    folder,
                    path: path.clone(),
                })),
                data,
                handed: Mutex::new(None),
            };
            if let Some(path) = &path {
                shared.keep(path)?;
            }
            app.manage(shared);
            let address = format!("{SCHEME}://localhost/{}", named.as_deref().unwrap_or(""));
            let handle = app.handle().clone();
            let window = WebviewWindowBuilder::new(
                app,
                "main",
                WebviewUrl::CustomProtocol(address.parse()?),
            )
            .on_navigation(|url| url.scheme() == SCHEME && url.host_str() == Some("localhost"))
            .on_new_window(move |url, features| {
                use tauri::webview::NewWindowResponse;
                if !live_site(&url) || url.path() != "/live-connect" {
                    return NewWindowResponse::Deny;
                }
                let approval = WebviewWindowBuilder::new(
                    &handle,
                    "live-access",
                    WebviewUrl::External("about:blank".parse().unwrap()),
                )
                .window_features(features)
                .title("Axiom · Live access")
                .inner_size(470.0, 345.0)
                .on_navigation(|url| url.scheme() == "https" || url.as_str() == "about:blank")
                .on_new_window(|_, _| NewWindowResponse::Deny)
                .build();
                match approval {
                    Ok(window) => NewWindowResponse::Create { window },
                    Err(_) => NewWindowResponse::Deny,
                }
            })
            .title("Axiom")
            .inner_size(1280.0, 820.0)
            .min_inner_size(720.0, 480.0);
            // One bar on top: the page's bar is the title bar, with the
            // window's buttons in it, centred in its 48 points (web/style.axiom,
            // `body.desktop header`); the page moves the window from it.
            #[cfg(target_os = "macos")]
            let window = window
                .title_bar_style(tauri::TitleBarStyle::Overlay)
                .hidden_title(true)
                .traffic_light_position(tauri::LogicalPosition::new(16.0, 18.0));
            window.build()?;
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("Axiom Dev could not start")
        .run(move |_app, _event| {
            // A file or folder opened with the app (Finder, `open`, the Dock).
            #[cfg(target_os = "macos")]
            if let tauri::RunEvent::Opened { urls } = _event {
                let Some(path) = urls.iter().find_map(|url| url.to_file_path().ok()) else {
                    return;
                };
                match _app.try_state::<Shared>() {
                    Some(shared) => hand(_app, &shared, path),
                    None => *waiting.lock().unwrap_or_else(|e| e.into_inner()) = Some(path),
                }
            }
        });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn approval_windows_belong_to_the_private_site() {
        let allowed = |s: &str| live_site(&s.parse().unwrap());
        assert!(allowed("https://example.chatgpt.site/live-connect"));
        assert!(!allowed("http://example.chatgpt.site/live-connect"));
        assert!(!allowed(
            "https://example.chatgpt.site.invalid/live-connect"
        ));
        assert!(!allowed("axiom://localhost/api/file"));
    }

    fn args(list: &[&str]) -> Asked {
        asked(list.iter().map(|a| a.to_string()))
    }

    #[test]
    fn the_command_line_names_a_folder_and_a_playground() {
        assert_eq!(args(&[]), Asked::default());
        assert_eq!(
            args(&["-psn_0_12345", "/srv/notes"]),
            Asked {
                folder: Some("/srv/notes".into()),
                fragment: None
            }
        );
        assert_eq!(
            args(&["https://node-b.example.net:4870/#play=cHJvamVjdA", "notes"]),
            Asked {
                folder: Some("notes".into()),
                fragment: Some("#play=cHJvamVjdA".into())
            }
        );
    }

    #[test]
    fn the_page_is_answered_through_the_scheme() {
        let folder = Opened {
            folder: Folder::none(),
            path: None,
        };
        let get = |path: &str| {
            let request = http::Request::builder()
                .uri(format!("axiom://localhost{path}"))
                .body(Vec::new())
                .unwrap();
            answer(&folder, &request)
        };
        let list = get("/api/files");
        assert_eq!(list.status(), 200);
        let body = String::from_utf8(list.body().clone()).unwrap();
        assert!(
            body.contains(r#""files":[]"#) && body.contains(r#""root":"""#),
            "{body}"
        );
        let page = get("/");
        assert_eq!(page.headers()["content-type"], "text/html; charset=utf-8");
        assert!(page.headers().contains_key("content-security-policy"));
        assert_eq!(get("/api/file?path=a.axiom").status(), 404);
        // Only a file of the open folder is shown in the Finder.
        let reveal = http::Request::builder()
            .method("POST")
            .uri("axiom://localhost/api/reveal?path=a.axiom")
            .body(Vec::new())
            .unwrap();
        assert_eq!(answer(&folder, &reveal).status(), 404);
    }

    #[test]
    fn the_recent_folders_keep_the_last_first_without_twins() {
        let kept = recent_in("/a\n\n/b\n/c\n");
        assert_eq!(kept, ["/a", "/b", "/c"].map(PathBuf::from));
        assert_eq!(
            remember(&kept, Path::new("/c")),
            ["/c", "/a", "/b"].map(PathBuf::from)
        );
        let many: Vec<PathBuf> = (0..20).map(|n| PathBuf::from(format!("/{n}"))).collect();
        let kept = remember(&many, Path::new("/new"));
        assert_eq!(kept.len(), KEEP);
        assert_eq!(kept[0], PathBuf::from("/new"));
    }

    #[test]
    fn the_app_switches_to_another_folder_and_keeps_it() {
        let base =
            std::env::temp_dir().join(format!("axiom-desktop-switch-{}", std::process::id()));
        let (one, two, data) = (base.join("one"), base.join("two"), base.join("data"));
        fs::create_dir_all(&one).unwrap();
        fs::create_dir_all(&two).unwrap();
        fs::write(two.join("b.axiom"), "B {\n}\n").unwrap();
        let shared = Shared {
            opened: RwLock::new(Arc::new(Opened {
                folder: Folder::open(&one).unwrap(),
                path: Some(one.clone()),
            })),
            data: data.clone(),
            handed: Mutex::new(None),
        };
        let get = |path: &str| {
            let request = http::Request::builder()
                .uri(format!("axiom://localhost{path}"))
                .body(Vec::new())
                .unwrap();
            answer(&shared.current(), &request).status()
        };
        assert_eq!(get("/api/file?path=b.axiom"), 404);
        shared.switch(&one).unwrap();
        shared.switch(&two).unwrap();
        assert_eq!(get("/api/file?path=b.axiom"), 200);
        let two = fs::canonicalize(&two).unwrap();
        assert_eq!(shared.recent()[0], two);
        assert_eq!(shared.recent().len(), 2);
        assert_eq!(
            fs::read_to_string(data.join(LAST)).unwrap().trim_end(),
            two.display().to_string()
        );
        assert!(shared.switch(&base.join("missing")).is_err());
        assert_eq!(shared.current().path.as_deref(), Some(two.as_path()));
        fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn a_file_opens_in_the_folder_it_belongs_to() {
        let base = std::env::temp_dir().join(format!("axiom-desktop-place-{}", std::process::id()));
        let project = base.join("home/work/project");
        fs::create_dir_all(project.join("scripts/deep")).unwrap();
        fs::create_dir_all(project.join(".git")).unwrap();
        fs::create_dir_all(base.join("home/notes")).unwrap();
        fs::create_dir_all(base.join("home/.git")).unwrap();
        let base = fs::canonicalize(&base).unwrap();
        let (home, project) = (base.join("home"), base.join("home/work/project"));
        let file = project.join("scripts/deep/find it.ax");
        // The project above the file, and the path below it.
        assert_eq!(
            place(&file, None, Some(&home)),
            Some((project.clone(), "scripts/deep/find it.ax".into()))
        );
        // The open folder stays when the file is in it.
        let scripts = project.join("scripts");
        assert_eq!(
            place(&file, Some(&scripts), Some(&home)),
            Some((scripts, "deep/find it.ax".into()))
        );
        // Another open folder does not: the file's own project opens.
        assert_eq!(
            place(&file, Some(&home.join("notes")), Some(&home))
                .unwrap()
                .0,
            project
        );
        // No project below the home folder: the folder the file lies in, not
        // the home folder for its `.git`.
        let note = home.join("notes/a.axiom");
        assert_eq!(
            place(&note, None, Some(&home)),
            Some((home.join("notes"), "a.axiom".into()))
        );
        // A project outside the home folder is found too; a folder above the
        // home folder is not taken for its `.git`.
        fs::create_dir_all(base.join("volume/project/.git")).unwrap();
        fs::create_dir_all(base.join("volume/project/scripts")).unwrap();
        fs::create_dir_all(base.join(".git")).unwrap();
        assert_eq!(
            place(
                &base.join("volume/project/scripts/find.ax"),
                None,
                Some(&home)
            ),
            Some((base.join("volume/project"), "scripts/find.ax".into()))
        );
        assert_eq!(
            place(&base.join("volume/a.ax"), None, Some(&home)),
            Some((base.join("volume"), "a.ax".into()))
        );
        assert_eq!(
            fragment("scripts/deep/find it.ax"),
            "#scripts%2Fdeep%2Ffind%20it.ax"
        );
        fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn what_the_system_hands_over_switches_the_folder_only_when_needed() {
        let base = std::env::temp_dir().join(format!("axiom-desktop-take-{}", std::process::id()));
        let (one, two, data) = (base.join("one"), base.join("two"), base.join("data"));
        fs::create_dir_all(one.join("sub")).unwrap();
        fs::create_dir_all(&two).unwrap();
        fs::write(one.join("sub/a.ax"), "A {\n}\n").unwrap();
        fs::write(two.join("b.axiom"), "B {\n}\n").unwrap();
        let one = fs::canonicalize(&one).unwrap();
        let two = fs::canonicalize(&two).unwrap();
        let shared = Shared {
            opened: RwLock::new(Arc::new(Opened {
                folder: Folder::open(&one).unwrap(),
                path: Some(one.clone()),
            })),
            data,
            handed: Mutex::new(None),
        };
        assert_eq!(
            shared.take(&one.join("sub/a.ax")),
            Ok((false, Some("sub/a.ax".into())))
        );
        assert_eq!(shared.current().path.as_deref(), Some(one.as_path()));
        assert_eq!(
            shared.take(&two.join("b.axiom")),
            Ok((true, Some("b.axiom".into())))
        );
        assert_eq!(shared.current().path.as_deref(), Some(two.as_path()));
        assert_eq!(shared.take(&one), Ok((true, None)));
        assert_eq!(shared.current().path.as_deref(), Some(one.as_path()));
        assert!(shared.take(&base.join("missing.ax")).is_err());
        // The page asks with its header, and nothing waits a second time.
        *shared.handed.lock().unwrap() = Some(two.join("b.axiom"));
        assert_eq!(
            shared.handed.lock().unwrap().take(),
            Some(two.join("b.axiom"))
        );
        assert_eq!(shared.handed.lock().unwrap().take(), None);
        fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn without_a_folder_the_app_takes_the_last_one_and_asks_nothing() {
        let last = std::env::temp_dir().join(format!("axiom-desktop-last-{}", std::process::id()));
        fs::create_dir_all(&last).unwrap();
        let (_, path) = choose(None, Some(last.clone())).unwrap();
        assert_eq!(path.as_deref(), Some(last.as_path()));
        let (_, none) = choose(None, Some(last.join("gone"))).unwrap();
        assert_eq!(none, None);
        assert_eq!(choose(None, None).unwrap().1, None);
        fs::remove_dir_all(&last).unwrap();
    }

    #[test]
    fn a_missing_folder_is_an_error_not_the_playground() {
        let missing = Path::new("/no/such/folder/for/axiom");
        assert!(choose(Some(missing), None).is_err());
    }
}
