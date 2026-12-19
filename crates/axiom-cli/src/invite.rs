//! Invitations: a person gets the published files of Axiom without the repository.
//! `axiom invite` makes, lists and ends codes; `axiom give` serves one folder of published
//! files to whoever sends a code that is in force. Design: docs/sketch/39-invite.axiom.
//!
//! A code is 100 bits from the system, written in 20 letters and digits. The file of codes
//! keeps the SHA-256 of a code and never the code, so reading that file lets nobody install.
//! A code travels in the `authorization` header only, never in an address.

use crate::serve::{read_request, send, Request, Response};
use axiom_core::stamp::sha256;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{
    collections::HashMap,
    env,
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    net::TcpStream,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const INVITE_USAGE: &str = "Usage: axiom invite new <name> [--codes FILE]\n       \
     axiom invite list [--codes FILE]\n       \
     axiom invite end <name> [--codes FILE]";
const GIVE_USAGE: &str = "Usage: axiom give <folder> --codes FILE [--port N] [--bind ADDRESS]";
const DEFAULT_CODES: &str = "invites.json";
/// The letters and digits of a code: 32 signs, none that is read as another (no I, L, O, U).
const SIGNS: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const CODE_SIGNS: usize = 20;
const MAX_NAME: usize = 64;
const MAX_FILE: u64 = 64 * 1024 * 1024;
const MAX_CONNECTIONS: usize = 32;
/// Wrong or missing codes answered within one minute before the rest get 429. A code that
/// is in force is always served: the limit cannot lock an invited person out.
const MAX_REFUSED: usize = 30;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Invite {
    pub name: String,
    /// The day it was made, UTC (`2026-12-08`).
    pub made: String,
    /// SHA-256 of the code as it is compared, in hex.
    pub hash: String,
    /// The day it was ended; an ended code installs nothing.
    #[serde(default)]
    pub ended: Option<String>,
}

#[derive(Serialize, Deserialize, Default, Debug)]
struct Codes {
    invites: Vec<Invite>,
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// A code as it is compared: upper case, without the leading `AX`, hyphens and spaces, and
/// with the signs a person mistypes read as the ones meant. None when it is no code.
pub fn normal(code: &str) -> Option<String> {
    let mut signs: String = code
        .chars()
        .filter(|c| !matches!(c, '-' | ' ' | '\t' | '\r' | '\n'))
        .map(|c| match c.to_ascii_uppercase() {
            'I' | 'L' => '1',
            'O' => '0',
            other => other,
        })
        .collect();
    if signs.len() == CODE_SIGNS + 2 && signs.starts_with("AX") {
        signs.drain(..2);
    }
    (signs.len() == CODE_SIGNS && signs.bytes().all(|b| SIGNS.contains(&b))).then_some(signs)
}

fn hash_of(normal: &str) -> String {
    hex(&sha256(normal.as_bytes()))
}

/// A code as it is handed over: `AX-XXXXX-XXXXX-XXXXX-XXXXX`.
fn written(normal: &str) -> String {
    let groups: Vec<&str> = (0..CODE_SIGNS / 5)
        .map(|i| &normal[i * 5..i * 5 + 5])
        .collect();
    format!("AX-{}", groups.join("-"))
}

/// A new code from the system's random bytes: 13 bytes, of which 100 bits are used.
fn fresh() -> io::Result<String> {
    let mut bytes = [0u8; 13];
    File::open("/dev/urandom")?.read_exact(&mut bytes)?;
    let bits = bytes
        .iter()
        .fold(0u128, |all, b| (all << 8) | u128::from(*b));
    Ok((0..CODE_SIGNS)
        .map(|i| SIGNS[((bits >> (i * 5)) & 31) as usize] as char)
        .collect())
}

/// The day and the time of `seconds` since 1970, UTC.
fn civil(seconds: u64) -> (String, String) {
    let days = (seconds / 86_400) as i64;
    let rest = seconds % 86_400;
    // Days to a date of the Gregorian calendar, counted in eras of 400 years from 0000-03-01.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    (
        format!("{year:04}-{month:02}-{day:02}"),
        format!(
            "{:02}:{:02}:{:02}",
            rest / 3_600,
            rest % 3_600 / 60,
            rest % 60
        ),
    )
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

fn read_codes(path: &Path) -> io::Result<Codes> {
    match fs::read(path) {
        Ok(bytes) => serde_json::from_slice(&bytes).map_err(|e| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                format!("not a file of codes: {e}"),
            )
        }),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Codes::default()),
        Err(e) => Err(e),
    }
}

/// Writes the file whole beside itself and puts it in place, so a reader never sees half.
fn write_codes(path: &Path, codes: &Codes) -> io::Result<()> {
    let mut text = serde_json::to_string_pretty(codes).expect("codes as JSON");
    text.push('\n');
    let mut beside = path.as_os_str().to_owned();
    beside.push(format!(".{}.new", std::process::id()));
    let beside = PathBuf::from(beside);
    let written = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&beside)?;
        file.write_all(text.as_bytes())?;
        file.sync_all()?;
        fs::rename(&beside, path)
    })();
    if written.is_err() {
        let _ = fs::remove_file(&beside);
    }
    written
}

fn name_ok(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= MAX_NAME
        && name == name.trim()
        && name
            .chars()
            .all(|c| c.is_alphanumeric() || matches!(c, ' ' | '.' | '_' | '-' | '@'))
}

/// Makes a code for `name` and returns it as it is handed over. It is in no file afterwards.
pub fn make(path: &Path, name: &str, day: &str) -> Result<String, String> {
    if !name_ok(name) {
        return Err(format!(
            "'{name}' is no name: letters, digits, spaces and . _ - @, at most {MAX_NAME}"
        ));
    }
    let mut codes = read_codes(path).map_err(|e| format!("{}: {e}", path.display()))?;
    if codes
        .invites
        .iter()
        .any(|i| i.name == name && i.ended.is_none())
    {
        return Err(format!(
            "{name} has a code in force; end it first (`axiom invite end`)"
        ));
    }
    let code = fresh().map_err(|e| format!("no random bytes: {e}"))?;
    codes.invites.push(Invite {
        name: name.to_string(),
        made: day.to_string(),
        hash: hash_of(&code),
        ended: None,
    });
    write_codes(path, &codes).map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(written(&code))
}

/// Ends the code of `name` that is in force.
pub fn end(path: &Path, name: &str, day: &str) -> Result<(), String> {
    let mut codes = read_codes(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let Some(invite) = codes
        .invites
        .iter_mut()
        .find(|i| i.name == name && i.ended.is_none())
    else {
        return Err(format!("{name} has no code in force"));
    };
    invite.ended = Some(day.to_string());
    write_codes(path, &codes).map_err(|e| format!("{}: {e}", path.display()))
}

/// Whose code this is, when it is in force.
pub fn holder(path: &Path, code: &str) -> io::Result<Option<String>> {
    let Some(code) = normal(code) else {
        return Ok(None);
    };
    let hash = hash_of(&code);
    Ok(read_codes(path)?
        .invites
        .into_iter()
        .find(|i| i.ended.is_none() && i.hash == hash)
        .map(|i| i.name))
}

fn codes_path(given: Option<&str>) -> PathBuf {
    given
        .map(PathBuf::from)
        .or_else(|| env::var_os("AXIOM_INVITES").map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from(DEFAULT_CODES))
}

/// `axiom invite new|list|end`.
pub fn run(args: &[String]) -> u8 {
    use crate::commands::{invitation_plan, InvitationAction};
    let plan = invitation_plan(args.to_vec());
    let path = codes_path(crate::argument(args, plan.codes));
    let day = civil(now()).0;
    let name = &plan.name;
    match plan.action {
        InvitationAction::CreateCode => match make(&path, name, &day) {
            Ok(code) => {
                println!("{code}");
                eprintln!(
                    "The code of {name}. It is shown this once: {} keeps only its hash.",
                    path.display()
                );
                0
            }
            Err(message) => {
                eprintln!("{message}");
                1
            }
        },
        InvitationAction::EndCode => match end(&path, name, &day) {
            Ok(()) => {
                eprintln!("The code of {name} is ended.");
                0
            }
            Err(message) => {
                eprintln!("{message}");
                1
            }
        },
        InvitationAction::ListCodes => match read_codes(&path) {
            Ok(codes) => {
                for invite in &codes.invites {
                    match &invite.ended {
                        Some(day) => println!("{}\tmade {}\tended {day}", invite.name, invite.made),
                        None => println!("{}\tmade {}\tin force", invite.name, invite.made),
                    }
                }
                0
            }
            Err(e) => {
                eprintln!("{}: {e}", path.display());
                2
            }
        },
        InvitationAction::BadInvitation => {
            eprintln!("{INVITE_USAGE}");
            2
        }
    }
}

/// What `axiom give` serves: one folder, to the holders of the codes in one file.
pub(crate) struct Gate {
    folder: PathBuf,
    codes: PathBuf,
    /// The SHA-256 of a file, kept while its size and time of change stay.
    sums: Mutex<HashMap<String, (u64, SystemTime, String)>>,
    /// When a request without a code in force was answered, in seconds.
    refused: Mutex<Vec<u64>>,
}

/// A name the gate gives out: a plain file name, no folder, nothing hidden.
fn plain(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 128
        && !name.starts_with('.')
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

impl Gate {
    pub(crate) fn new(folder: PathBuf, codes: PathBuf) -> Self {
        Self {
            folder,
            codes,
            sums: Mutex::new(HashMap::new()),
            refused: Mutex::new(Vec::new()),
        }
    }

    /// The files of the folder that are given out: regular files with a plain name.
    fn files(&self) -> io::Result<Vec<(String, u64, SystemTime)>> {
        let mut files = Vec::new();
        for entry in fs::read_dir(&self.folder)? {
            let entry = entry?;
            let Some(name) = entry.file_name().to_str().map(str::to_string) else {
                continue;
            };
            // Not followed: a link in the folder gives nothing out.
            let meta = fs::symlink_metadata(entry.path())?;
            if plain(&name) && meta.is_file() && meta.len() <= MAX_FILE {
                files.push((name, meta.len(), meta.modified().unwrap_or(UNIX_EPOCH)));
            }
        }
        files.sort();
        Ok(files)
    }

    fn sum(&self, name: &str, size: u64, changed: SystemTime) -> io::Result<String> {
        if let Some((s, c, sum)) = self.sums.lock().expect("sums").get(name) {
            if *s == size && *c == changed {
                return Ok(sum.clone());
            }
        }
        let sum = hex(&sha256(&fs::read(self.folder.join(name))?));
        self.sums
            .lock()
            .expect("sums")
            .insert(name.to_string(), (size, changed, sum.clone()));
        Ok(sum)
    }

    /// Whether one more request without a code may still be told why.
    fn refuse(&self, at: u64) -> bool {
        let mut refused = self.refused.lock().expect("refused");
        refused.retain(|t| at.saturating_sub(*t) < 60);
        if refused.len() >= MAX_REFUSED {
            return false;
        }
        refused.push(at);
        true
    }

    /// The answer to one request, and whose code asked (for the line that is logged).
    pub(crate) fn answer(&self, request: &Request, at: u64) -> (Response, Option<String>) {
        if request.method != "GET" && request.method != "HEAD" {
            return (Response::error(405, "this only gives files out"), None);
        }
        if request.path == "/healthz" {
            return (
                Response {
                    status: 200,
                    kind: "text/plain; charset=utf-8",
                    body: b"ok\n".to_vec(),
                    headers: Vec::new(),
                },
                None,
            );
        }
        let code = request.header("authorization").and_then(|value| {
            value
                .strip_prefix("Bearer ")
                .or_else(|| value.strip_prefix("bearer "))
        });
        let who = match code.map(|code| holder(&self.codes, code)) {
            Some(Ok(Some(name))) => name,
            Some(Err(_)) => return (Response::error(503, "the codes cannot be read"), None),
            _ => {
                let mut response = if self.refuse(at) {
                    Response::error(401, "this needs an invitation code that is in force")
                } else {
                    Response::error(
                        429,
                        "too many requests without a code; try again in a minute",
                    )
                };
                response.headers.push(("www-authenticate", "Bearer".into()));
                return (response, None);
            }
        };
        let response = self.give(&request.path).unwrap_or_else(|e| {
            Response::error(500, format!("the folder cannot be read: {}", e.kind()))
        });
        (response, Some(who))
    }

    fn give(&self, path: &str) -> io::Result<Response> {
        let files = self.files()?;
        if path == "/v1/list" {
            let mut listed = Vec::new();
            for (name, size, changed) in &files {
                listed.push(json!({ "name": name, "size": size, "sha256": self.sum(name, *size, *changed)? }));
            }
            return Ok(Response::json(200, json!({ "files": listed })));
        }
        let Some(name) = path.strip_prefix("/v1/file/") else {
            return Ok(Response::error(
                404,
                "there is /v1/list and /v1/file/<name>",
            ));
        };
        if !files.iter().any(|(listed, _, _)| listed == name) {
            return Ok(Response::error(404, "no such file"));
        }
        Ok(Response {
            status: 200,
            kind: "application/octet-stream",
            body: fs::read(self.folder.join(name))?,
            headers: Vec::new(),
        })
    }
}

fn connection(gate: &Gate, stream: TcpStream) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(15)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(120)));
    let at = now();
    let (response, line) = match read_request(&stream) {
        Ok(request) => {
            let (response, who) = gate.answer(&request, at);
            // The code is never written down: the name it belongs to is.
            let line = format!(
                "{} {} {} {}",
                who.as_deref().unwrap_or("-"),
                response.status,
                request.method,
                request.path
            );
            (response, line)
        }
        Err(response) => {
            let line = format!("- {} ? ?", response.status);
            (response, line)
        }
    };
    if !line.ends_with("/healthz") {
        let (day, time) = civil(at);
        eprintln!("{day}T{time}Z {line}");
    }
    let _ = send(&stream, &response);
}

struct Slot(Arc<AtomicUsize>);
impl Drop for Slot {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// `axiom give <folder> --codes FILE`.
pub fn give(args: &[String]) -> u8 {
    let Ok(options) = crate::serve::options(args, crate::commands::Command::ShareFiles, GIVE_USAGE)
    else {
        return 2;
    };
    let (Some(folder), Some(codes)) = (options.folder, options.codes) else {
        return 2;
    };
    let gate = Gate::new(PathBuf::from(folder), PathBuf::from(codes));
    let files = match gate.files() {
        Ok(files) => files,
        Err(e) => {
            eprintln!("{folder}: {e}");
            return 2;
        }
    };
    if let Err(e) = read_codes(&gate.codes) {
        eprintln!("{codes}: {e}");
        return 2;
    }
    let Some((listener, address)) = options.listen() else {
        return 2;
    };
    println!(
        "Axiom gives out {folder} ({}) on http://{address}/ to the codes of {codes}",
        if files.len() == 1 {
            "1 file".to_string()
        } else {
            format!("{} files", files.len())
        }
    );
    let _ = io::stdout().flush();
    let gate = Arc::new(gate);
    let active = Arc::new(AtomicUsize::new(0));
    for stream in listener.incoming() {
        let Ok(stream) = stream else { continue };
        if active.fetch_add(1, Ordering::SeqCst) >= MAX_CONNECTIONS {
            active.fetch_sub(1, Ordering::SeqCst);
            let _ = send(&stream, &Response::error(503, "too many connections"));
            continue;
        }
        let slot = Slot(active.clone());
        let gate = gate.clone();
        thread::spawn(move || {
            let _slot = slot;
            connection(&gate, stream);
        });
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn place(name: &str) -> PathBuf {
        let mut bytes = [0u8; 8];
        File::open("/dev/urandom")
            .unwrap()
            .read_exact(&mut bytes)
            .unwrap();
        let dir = env::temp_dir().join(format!("axiom-invite-{name}-{}", hex(&bytes)));
        fs::create_dir_all(dir.join("files")).unwrap();
        dir
    }

    fn ask(path: &str, code: Option<&str>) -> Request {
        Request {
            method: "GET".into(),
            path: path.into(),
            query: String::new(),
            headers: code
                .map(|code| vec![("Authorization".to_string(), format!("Bearer {code}"))])
                .unwrap_or_default(),
            body: Vec::new(),
        }
    }

    #[test]
    fn a_code_is_twenty_signs_and_is_read_as_it_is_typed() {
        let code = fresh().unwrap();
        assert_eq!(code.len(), 20);
        assert_ne!(code, fresh().unwrap());
        let handed = written(&code);
        assert_eq!(handed.len(), 26);
        assert_eq!(normal(&handed).as_deref(), Some(code.as_str()));
        assert_eq!(
            normal(&handed.to_lowercase()).as_deref(),
            Some(code.as_str())
        );
        assert_eq!(
            normal(&format!(" {} \n", handed.replace('-', " "))).as_deref(),
            Some(code.as_str())
        );
        assert_eq!(
            normal("AX-OIL00-00000-00000-00000").as_deref(),
            Some("01100000000000000000")
        );
        assert_eq!(normal("AX-00000"), None);
        assert_eq!(normal("AX-00000-00000-00000-0000U"), None);
        assert_eq!(normal(""), None);
    }

    #[test]
    fn the_day_of_a_moment() {
        assert_eq!(civil(0), ("1970-01-01".into(), "00:00:00".into()));
        assert_eq!(civil(951_782_400).0, "2000-02-29");
        assert_eq!(
            civil(1_796_717_245),
            ("2026-12-08".into(), "08:07:25".into())
        );
    }

    #[test]
    fn the_file_keeps_the_hash_and_never_the_code() {
        let dir = place("file");
        let codes = dir.join("invites.json");
        let code = make(&codes, "Ada", "2026-12-08").unwrap();
        let text = fs::read_to_string(&codes).unwrap();
        assert!(!text.contains(&code) && !text.contains(&normal(&code).unwrap()));
        assert!(text.contains(&hash_of(&normal(&code).unwrap())));
        assert_eq!(
            fs::metadata(&codes).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert_eq!(holder(&codes, &code).unwrap().as_deref(), Some("Ada"));
        assert_eq!(holder(&codes, "AX-00000-00000-00000-00000").unwrap(), None);
        assert!(make(&codes, "Ada", "2026-12-08")
            .unwrap_err()
            .contains("in force"));
        assert!(make(&codes, "../x", "2026-12-08").is_err());
        end(&codes, "Ada", "2026-12-09").unwrap();
        assert_eq!(holder(&codes, &code).unwrap(), None);
        assert!(end(&codes, "Ada", "2026-12-09").is_err());
        let again = make(&codes, "Ada", "2026-12-10").unwrap();
        assert_ne!(again, code);
        assert_eq!(holder(&codes, &again).unwrap().as_deref(), Some("Ada"));
        assert_eq!(read_codes(&codes).unwrap().invites.len(), 2);
    }

    #[test]
    fn the_gate_gives_files_to_a_code_in_force_and_to_nobody_else() {
        let dir = place("gate");
        let codes = dir.join("invites.json");
        let files = dir.join("files");
        fs::write(files.join("axiom-linux-x86_64"), b"abc").unwrap();
        fs::write(files.join(".hidden"), b"no").unwrap();
        fs::create_dir(files.join("inside")).unwrap();
        fs::write(dir.join("outside"), b"secret").unwrap();
        std::os::unix::fs::symlink(dir.join("outside"), files.join("link")).unwrap();
        let code = make(&codes, "Ada", "2026-12-08").unwrap();
        let gate = Gate::new(files, codes.clone());

        let (health, who) = gate.answer(&ask("/healthz", None), 0);
        assert_eq!((health.status, who), (200, None));
        for request in [
            ask("/v1/list", None),
            ask("/v1/list", Some("AX-00000-00000-00000-00000")),
            ask("/v1/file/axiom-linux-x86_64", Some("nonsense")),
        ] {
            let (refused, who) = gate.answer(&request, 0);
            assert_eq!((refused.status, who), (401, None));
            assert!(!String::from_utf8_lossy(&refused.body).contains("abc"));
        }

        let (list, who) = gate.answer(&ask("/v1/list", Some(&code)), 0);
        assert_eq!((list.status, who.as_deref()), (200, Some("Ada")));
        let list: Value = serde_json::from_slice(&list.body).unwrap();
        assert_eq!(
            list,
            json!({ "files": [{ "name": "axiom-linux-x86_64", "size": 3,
                "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" }] })
        );
        let (file, _) = gate.answer(
            &ask("/v1/file/axiom-linux-x86_64", Some(&code.to_lowercase())),
            0,
        );
        assert_eq!(
            (file.status, file.body.as_slice()),
            (200, b"abc".as_slice())
        );
        for name in [
            "link",
            ".hidden",
            "inside",
            "../outside",
            "..%2Foutside",
            "missing",
            "",
        ] {
            let (none, _) = gate.answer(&ask(&format!("/v1/file/{name}"), Some(&code)), 0);
            assert_eq!(none.status, 404, "{name}");
        }
        let (other, _) = gate.answer(&ask("/", Some(&code)), 0);
        assert_eq!(other.status, 404);
        let mut post = ask("/v1/list", Some(&code));
        post.method = "POST".into();
        assert_eq!(gate.answer(&post, 0).0.status, 405);

        end(&codes, "Ada", "2026-12-09").unwrap();
        assert_eq!(gate.answer(&ask("/v1/list", Some(&code)), 0).0.status, 401);
    }

    #[test]
    fn many_wrong_codes_are_slowed_and_a_right_one_is_still_served() {
        let dir = place("slow");
        let codes = dir.join("invites.json");
        let code = make(&codes, "Ada", "2026-12-08").unwrap();
        let gate = Gate::new(dir.join("files"), codes);
        let statuses: Vec<u16> = (0..MAX_REFUSED + 2)
            .map(|_| gate.answer(&ask("/v1/list", None), 100).0.status)
            .collect();
        assert!(statuses[..MAX_REFUSED].iter().all(|s| *s == 401));
        assert!(statuses[MAX_REFUSED..].iter().all(|s| *s == 429));
        assert_eq!(
            gate.answer(&ask("/v1/list", Some(&code)), 100).0.status,
            200
        );
        assert_eq!(gate.answer(&ask("/v1/list", None), 161).0.status, 401);
    }

    use std::os::unix::fs::PermissionsExt;
}
