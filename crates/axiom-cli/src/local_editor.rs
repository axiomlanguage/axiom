//! One editor per login, independent of a manually started `axiom serve`.
//! Only the service definition belongs to setup. The files belong to the user.
use crate::fmt::{open_at, open_target, text};
use std::{
    ffi::{CStr, CString, OsStr},
    fs::{self, File},
    io::{self, Read, Write},
    net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream},
    os::unix::{ffi::OsStrExt, io::AsRawFd},
    path::{Path, PathBuf},
    process::Command,
    thread,
    time::{Duration, Instant},
};

const PORT: u16 = 4872;
const HOST: &str = "axiom.localhost";
const ADDRESS: SocketAddr = SocketAddr::V4(std::net::SocketAddrV4::new(Ipv4Addr::LOCALHOST, PORT));
const FOLDER: &str = ".local/share/axiom/editor";

fn check_home(home: &Path) -> Result<(), String> {
    // A staged install with an alternate HOME must never control the real session.
    let mut entry = std::mem::MaybeUninit::uninit();
    let mut result = std::ptr::null_mut();
    let mut buf = vec![0; 65536];
    // SAFETY: getpwuid_r initializes entry on success and keeps strings in buf.
    // Read its directory only while both are alive and a result was returned.
    unsafe {
        let uid = libc::geteuid();
        if uid == 0
            || uid != libc::getuid()
            || libc::getpwuid_r(
                uid,
                entry.as_mut_ptr(),
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            ) != 0
            || result.is_null()
            || (*result).pw_dir.is_null()
            || CStr::from_ptr((*result).pw_dir).to_bytes() != home.as_os_str().as_bytes()
        {
            return Err("a regular user session with its own home directory is required".into());
        }
    }
    if !home.is_absolute() || home == Path::new("/") {
        return Err("no home directory".into());
    }
    Ok(())
}

fn path_text(path: &Path) -> Result<&str, String> {
    path.to_str()
        .filter(|s| path.is_absolute() && !s.chars().any(char::is_control))
        .ok_or_else(|| format!("unsupported path: {}", path.display()))
}

// Visit components one by one. Never create the editor inside a linked directory.
fn directory(home: &Path, below: &str) -> io::Result<File> {
    let mut dir = open_target(home)?.2;
    for name in Path::new(below).iter() {
        let open = || open_at(&dir, name, libc::O_RDONLY | libc::O_DIRECTORY, 0);
        dir = match open() {
            Err(e) if e.kind() == io::ErrorKind::NotFound => {
                let part = CString::new(name.as_bytes())?;
                // SAFETY: dir remains open and part is a single terminated name.
                if unsafe { libc::mkdirat(dir.as_raw_fd(), part.as_ptr(), 0o700) } != 0 {
                    return Err(io::Error::last_os_error());
                }
                open()?
            }
            other => other?,
        };
    }
    Ok(dir)
}

fn run(program: &str, args: &[&str]) -> Result<(), String> {
    let output = Command::new(program)
        .args(args)
        .output()
        .map_err(|e| format!("{program}: {e}"))?;
    if output.status.success() {
        Ok(())
    } else {
        Err(format!(
            "{program}: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ))
    }
}

#[cfg(target_os = "macos")]
mod manager {
    use super::*;

    pub const DIR: &str = "Library/LaunchAgents";
    pub const NAME: &str = "net.axlang.editor.plist";
    const LABEL: &str = "net.axlang.editor";
    const TOOL: &str = "/bin/launchctl";

    pub fn definition(args: &[&str]) -> String {
        let strings = args
            .iter()
            .map(|s| {
                let s = s
                    .replace('&', "&amp;")
                    .replace('<', "&lt;")
                    .replace('>', "&gt;");
                format!("<string>{s}</string>")
            })
            .collect::<String>();
        format!(
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
            <plist version=\"1.0\"><dict>\n\
            <key>Label</key><string>{LABEL}</string>\n\
            <key>ProgramArguments</key><array>{strings}</array>\n\
            <key>RunAtLoad</key><true/>\n\
            </dict></plist>\n"
        )
    }

    fn domain() -> String {
        // SAFETY: geteuid takes no arguments and has no preconditions.
        format!("gui/{}", unsafe { libc::geteuid() })
    }

    pub fn loaded(path: &str) -> Result<bool, String> {
        let out = Command::new(TOOL)
            .args(["print", &format!("{}/{LABEL}", domain())])
            .output()
            .map_err(|e| e.to_string())?;
        if out.status.code() == Some(113) {
            return Ok(false);
        }
        if !out.status.success()
            || !String::from_utf8_lossy(&out.stdout)
                .lines()
                .any(|s| s.trim().strip_prefix("path = ") == Some(path))
        {
            return Err(format!("cannot confirm ownership of {LABEL}"));
        }
        Ok(true)
    }

    pub fn start(path: &str, active: bool) -> Result<(), String> {
        if active {
            run(TOOL, &["kickstart", "-k", &format!("{}/{LABEL}", domain())])
        } else {
            run(TOOL, &["bootstrap", &domain(), path])
        }
    }

    pub fn stop(path: &str) -> Result<(), String> {
        if loaded(path)? {
            run(TOOL, &["bootout", &domain(), path])?;
        }
        Ok(())
    }
}

#[cfg(not(target_os = "macos"))]
mod manager {
    use super::*;

    pub const DIR: &str = ".config/systemd/user";
    pub const NAME: &str = "axiom-local-editor.service";

    pub fn definition(args: &[&str]) -> String {
        // No shell. The ':' prefix also disables systemd's variable expansion.
        let line = args
            .iter()
            .map(|s| {
                let s = s
                    .replace('\\', "\\\\")
                    .replace('"', "\\\"")
                    .replace('%', "%%");
                format!("\"{s}\"")
            })
            .collect::<Vec<_>>()
            .join(" ");
        format!(
            "[Unit]\nDescription=Axiom local editor\n\n\
             [Service]\nExecStart=:{line}\n\n\
             [Install]\nWantedBy=default.target\n"
        )
    }

    pub fn loaded(path: &str) -> Result<bool, String> {
        let out = Command::new("systemctl")
            .args([
                "--user",
                "show",
                "-p",
                "LoadState,FragmentPath,DropInPaths",
                NAME,
            ])
            .output()
            .map_err(|e| format!("systemctl: {e}"))?;
        let reply = String::from_utf8_lossy(&out.stdout);
        if reply.lines().any(|s| s == "LoadState=not-found") {
            return Ok(false);
        }
        if !out.status.success()
            || !reply
                .lines()
                .any(|s| s.strip_prefix("FragmentPath=") == Some(path))
            || reply
                .lines()
                .any(|s| s.starts_with("DropInPaths=") && s != "DropInPaths=")
        {
            return Err(format!(
                "cannot confirm ownership of {NAME} in the user session"
            ));
        }
        Ok(true)
    }

    pub fn start(_path: &str, _active: bool) -> Result<(), String> {
        run("systemctl", &["--user", "daemon-reload"])?;
        run("systemctl", &["--user", "enable", NAME])?;
        run("systemctl", &["--user", "restart", NAME])
    }

    pub fn stop(path: &str) -> Result<(), String> {
        if loaded(path)? {
            run("systemctl", &["--user", "disable", "--now", NAME])?;
        }
        Ok(())
    }
}

struct Service {
    file: PathBuf,
    folder: PathBuf,
    definition: String,
}

impl Service {
    fn new(home: &Path, command: &Path) -> Result<Self, String> {
        let folder = home.join(FOLDER);
        let definition = manager::definition(&[
            path_text(command)?,
            "serve",
            path_text(&folder)?,
            "--bind",
            "127.0.0.1",
            "--port",
            &PORT.to_string(),
            "--allow-host",
            HOST,
        ]);
        Ok(Self {
            file: home.join(manager::DIR).join(manager::NAME),
            folder,
            definition,
        })
    }

    fn owned(&self) -> Result<bool, String> {
        match open_target(&self.file) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
            Ok((_, _, f)) if text(&f).is_ok_and(|s| s == self.definition) => Ok(true),
            _ => Err(format!(
                "leaving {} unchanged: not this installation's service",
                self.file.display()
            )),
        }
    }

    fn remove(&self) -> Result<(), String> {
        manager::stop(path_text(&self.file)?)?;
        if self.owned()? {
            fs::remove_file(&self.file).map_err(|e| e.to_string())?;
            #[cfg(target_os = "linux")]
            run("systemctl", &["--user", "daemon-reload"])?;
        }
        Ok(())
    }
}

// A health probe alone neither checks the host name nor identifies the folder.
fn ready(folder: &Path) -> io::Result<bool> {
    let timeout = Duration::from_millis(250);
    let mut stream = TcpStream::connect_timeout(&ADDRESS, timeout)?;
    stream.set_read_timeout(Some(timeout))?;
    stream.set_write_timeout(Some(timeout))?;
    write!(
        stream,
        "GET /api/files HTTP/1.1\r\nHost: {HOST}:{PORT}\r\nConnection: close\r\n\r\n"
    )?;
    let mut answer = String::new();
    stream.take(2 * 1024 * 1024).read_to_string(&mut answer)?;
    let Some((headers, body)) = answer.split_once("\r\n\r\n") else {
        return Ok(false);
    };
    Ok(headers.starts_with("HTTP/1.1 200 ")
        && serde_json::from_str::<serde_json::Value>(body)
            .is_ok_and(|v| v["files"].is_array() && v["root"].as_str() == folder.to_str()))
}

pub(crate) fn install(home: &Path, command: &Path) -> Result<String, String> {
    check_home(home)?;
    if !open_target(command).is_ok_and(|(_, _, f)| f.metadata().is_ok_and(|s| s.is_file())) {
        return Err("the installed command is missing or reached through a link".into());
    }
    let service = Service::new(home, command)?;
    let path = path_text(&service.file)?;
    let existing = service.owned()?;
    let loaded = manager::loaded(path)?;
    if loaded && !existing {
        return Err(format!("{} is already registered", manager::NAME));
    }
    if TcpListener::bind(ADDRESS).is_err() && !(loaded && ready(&service.folder).unwrap_or(false)) {
        return Err(format!("{ADDRESS} is already in use"));
    }
    directory(home, FOLDER).map_err(|e| format!("{}: {e}", service.folder.display()))?;
    if !existing {
        let dir = directory(home, manager::DIR).map_err(|e| e.to_string())?;
        open_at(
            &dir,
            OsStr::new(manager::NAME),
            libc::O_CREAT | libc::O_EXCL | libc::O_WRONLY,
            0o600,
        )
        .and_then(|mut f| f.write_all(service.definition.as_bytes()))
        .map_err(|e| format!("{path}: {e}"))?;
    }
    let started = manager::start(path, loaded).and_then(|()| {
        let deadline = Instant::now() + Duration::from_secs(4);
        while Instant::now() < deadline {
            if ready(&service.folder).unwrap_or(false) {
                return Ok(format!("http://{HOST}:{PORT}/"));
            }
            thread::sleep(Duration::from_millis(100));
        }
        Err(format!("the local editor did not answer on {ADDRESS}"))
    });
    if !existing && started.is_err() && service.owned()? {
        service.remove()?;
    }
    started
}

pub(crate) fn remove(home: &Path, command: &Path) -> Result<(), String> {
    let service = Service::new(home, command)?;
    // A second copy of the command may be removed independently. Leave a
    // different definition (including a link or a hand-edited unit) alone.
    if service.owned().unwrap_or(false) {
        check_home(home)?;
        service.remove()?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn the_service_has_its_own_folder_and_only_the_local_host() {
        let home = Path::new("/Users/Test & 50%");
        let service = Service::new(home, &home.join("bin/axiom")).unwrap();
        let spec = service.definition;
        for expected in [
            FOLDER,
            "--bind",
            "127.0.0.1",
            "--port",
            "4872",
            "--allow-host",
            HOST,
        ] {
            assert!(spec.contains(expected), "{expected}");
        }
        assert!(!spec.contains("axiom.example"));
        #[cfg(target_os = "macos")]
        assert!(spec.contains("<string>/Users/Test &amp; 50%/bin/axiom</string>"));
        #[cfg(target_os = "linux")]
        assert!(spec.contains("ExecStart=:\"/Users/Test & 50%%/bin/axiom\""));
        assert!(Service::new(home, Path::new("bin/axiom")).is_err());
        assert!(Service::new(home, Path::new("/bin/axiom\n")).is_err());
    }

    #[test]
    fn a_staged_install_never_touches_the_user_session_or_follows_links() {
        let home = std::env::temp_dir()
            .canonicalize()
            .unwrap()
            .join(format!("axiom-login-{}", std::process::id()));
        fs::create_dir(&home).unwrap();
        let command = home.join("axiom");
        let service = Service::new(&home, &command).unwrap();
        assert!(!service.owned().unwrap());
        assert!(install(&home, &command)
            .unwrap_err()
            .contains("user session"));
        assert!(!service.folder.exists());
        directory(&home, manager::DIR).unwrap();
        fs::write(&service.file, &service.definition).unwrap();
        assert!(service.owned().unwrap());
        remove(&home, &home.join("other/axiom")).unwrap();
        assert!(service.owned().unwrap());
        fs::rename(&service.file, home.join("foreign")).unwrap();
        symlink(home.join("foreign"), &service.file).unwrap();
        assert!(service.owned().is_err());
        remove(&home, &command).unwrap();
        assert!(service.file.is_symlink());
        symlink(&home, home.join(".local")).unwrap();
        assert!(directory(&home, FOLDER).is_err());
        assert!(!home.join("share").exists());
        fs::remove_dir_all(home).unwrap();
    }
}
