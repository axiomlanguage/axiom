//! `axiom say`: an agent tells a running editor what it is doing
//! (docs/sketch/38-activity.axiom).
//!
//! The editor shows it beside the files, under the person the agent says it
//! works for. It is a statement and nothing more: the editor checks only that
//! it is short and that a file it names is a file of the folder. Said again,
//! it replaces what was said before; an agent that is not heard from for ten
//! minutes is taken off the list, and `--leave` takes it off at once.
//!
//! The request is plain HTTP on one connection, written here: the command
//! speaks to an editor on this machine or in a private network. An editor
//! behind TLS is not reached by this verb.
//!
//! `--hook` is for the harness an agent runs in: it reads what the harness
//! tells a hook (a JSON object on the input, as Claude Code writes it) and
//! says it for the agent, so a session is seen without being told to speak.
//! It reads the name of the tool and the file the tool was given, never a
//! command, a prompt or what a tool answered. It never stops the harness:
//! no editor, or an editor that serves another folder, is no error.
use crate::commands::{self, SpeechPart};
use serde_json::{Map, Value};
use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::time::Duration;

const USAGE: &str = "Usage: axiom say <what you do> --as <id> [--name NAME] [--for PERSON] [--on FILE[:LINE]] [--to ADDRESS]\n       axiom say --leave --as <id> [--to ADDRESS]\n       axiom say --hook [--name NAME] [--for PERSON] [--as <id>] [--root FOLDER] [--to ADDRESS]   (reads what a harness tells its hook)";
/// Where `axiom serve` listens when nothing else is said.
const DEFAULT: &str = "http://127.0.0.1:4870";
/// The name of the variable that says where the editor is.
const VARIABLE: &str = "AXIOM_EDITOR";
const WAIT: Duration = Duration::from_secs(5);
/// A hook runs with every step of an agent: it does not wait long for an editor.
const HOOK_WAIT: Duration = Duration::from_millis(400);
/// What a harness writes to a hook is read up to here; a hook is told the whole text a tool wrote.
const HOOK_INPUT: u64 = 16 * 1024 * 1024;

#[derive(Debug, PartialEq)]
struct Address {
    host: String,
    port: u16,
    /// The path the editor is served under, without a slash at its end.
    base: String,
}

#[derive(Debug, PartialEq)]
struct Said {
    id: String,
    leave: bool,
    body: Value,
    to: Address,
    /// How long the editor is waited for.
    wait: Duration,
}

/// What an id may be written with.
fn in_id(c: char) -> bool {
    commands::id_character(c as i64)
}

fn address(text: &str) -> Result<Address, String> {
    let rest = text.strip_prefix("http://").ok_or_else(|| {
        format!("{text}: the address of the editor starts with http:// (an editor behind TLS is not reached by this command)")
    })?;
    let (authority, path) = rest.split_once('/').unwrap_or((rest, ""));
    let (host, port) = match authority.rsplit_once(':') {
        Some((host, port)) if !port.contains(']') => (
            host,
            port.parse::<u16>()
                .map_err(|_| format!("{text}: {port} is no port"))?,
        ),
        _ => (authority, 80),
    };
    let plain = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | ':' | '[' | ']');
    if host.is_empty() || !host.chars().all(plain) {
        return Err(format!("{text}: no host is named"));
    }
    let path = path.trim_matches('/');
    if !path
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | '/'))
    {
        return Err(format!(
            "{text}: the path has a sign that is not written in a path"
        ));
    }
    Ok(Address {
        host: host.to_string(),
        port,
        base: if path.is_empty() {
            String::new()
        } else {
            format!("/{path}")
        },
    })
}

#[derive(Default)]
struct Fields<'a> {
    id: Option<&'a str>,
    to: Option<&'a str>,
    name: Option<&'a str>,
    owner: Option<&'a str>,
    root: Option<&'a str>,
    on: Option<&'a str>,
    leave: bool,
    words: Vec<&'a str>,
}

fn fields(args: &[String], hook: bool) -> Result<Fields<'_>, String> {
    let mut fields = Fields::default();
    let mut rest = args.iter().map(String::as_str);
    while let Some(word) = rest.next() {
        let mut value = || rest.next().ok_or_else(|| format!("{word} needs a value"));
        match commands::speech_part(word.into(), hook) {
            SpeechPart::HookFlag => {}
            SpeechPart::SpeakerId => fields.id = Some(value()?),
            SpeechPart::EditorAddress => fields.to = Some(value()?),
            SpeechPart::SpeakerName => fields.name = Some(value()?),
            SpeechPart::OwnerName => fields.owner = Some(value()?),
            SpeechPart::RootPath => fields.root = Some(value()?),
            SpeechPart::FileLine => fields.on = Some(value()?),
            SpeechPart::LeaveFlag => fields.leave = true,
            SpeechPart::SpokenWord => fields.words.push(word),
            SpeechPart::BadSpeech if hook => {
                return Err(format!(
                    "{word} is not said with --hook: what the agent does is read from the input"
                ))
            }
            SpeechPart::BadSpeech => return Err(format!("{word} is no option")),
        }
    }
    Ok(fields)
}

fn checked_id(id: &str) -> Result<String, String> {
    if commands::agent_id(id.into()) {
        Ok(id.into())
    } else {
        Err(format!(
            "{id}: an id is 1 to 64 letters, digits, '.', '_' or '-'"
        ))
    }
}

fn parse(args: &[String], editor: Option<String>) -> Result<Said, String> {
    let fields = fields(args, false)?;
    let id = checked_id(fields.id.ok_or("--as <id> says which agent speaks")?)?;
    let mut body = Map::new();
    if let Some(name) = fields.name {
        body.insert("name".into(), name.into());
    }
    if let Some(owner) = fields.owner {
        body.insert("for".into(), owner.into());
    }
    if let Some(on) = fields.on {
        let (file, line) = on
            .rsplit_once(':')
            .and_then(|(file, line)| Some((file, Value::from(line.parse::<u64>().ok()?))))
            .unwrap_or((on, Value::Null));
        body.insert("on".into(), file.into());
        body.insert("line".into(), line);
    }
    if !fields.words.is_empty() {
        body.insert("doing".into(), fields.words.join(" ").into());
    }
    let leave = fields.leave;
    let error = commands::speech_error(leave, body.is_empty());
    if !error.is_empty() {
        return Err(error);
    }
    Ok(Said {
        id,
        leave,
        body: Value::Object(body),
        to: address(fields.to.or(editor.as_deref()).unwrap_or(DEFAULT))?,
        wait: WAIT,
    })
}

/// What an agent is said to do, from the moment its harness names and the
/// tool it used. Only the name of the tool is read: a command, a prompt and
/// what a tool answered are never said.
fn doing(event: &str, tool: &str) -> Option<String> {
    let said = commands::hook_activity(event.into(), tool.into());
    if !said.is_empty() {
        return Some(said);
    }
    let name: String = tool
        .chars()
        .filter(|c| in_id(*c) || *c == ':')
        .take(60)
        .collect();
    (!name.is_empty()).then(|| format!("Uses {name}"))
}

/// The path as the file system has it: the folder a file is in is resolved,
/// so a file that is gone or not written yet still has its place.
fn real(path: &Path) -> PathBuf {
    if let Ok(whole) = std::fs::canonicalize(path) {
        return whole;
    }
    match (path.parent(), path.file_name()) {
        (Some(folder), Some(name)) => std::fs::canonicalize(folder)
            .map(|folder| folder.join(name))
            .unwrap_or_else(|_| path.to_path_buf()),
        _ => path.to_path_buf(),
    }
}

/// What a harness tells a hook, as a statement of the agent. `None`: there is
/// nothing to say (an input that is no object, no session, no folder, a
/// moment that says nothing). `place` gives a path as the file system has it.
fn hook(
    args: &[String],
    input: &str,
    editor: Option<String>,
    place: &dyn Fn(&Path) -> PathBuf,
) -> Result<Option<Said>, String> {
    let fields = fields(args, true)?;
    let to = address(fields.to.or(editor.as_deref()).unwrap_or(DEFAULT))?;
    let id = fields.id.map(checked_id).transpose()?;
    let Ok(Value::Object(told)) = serde_json::from_str::<Value>(input) else {
        return Ok(None);
    };
    let text = |key: &str| told.get(key).and_then(Value::as_str).unwrap_or("");
    // The session is the agent: every hook of one session speaks as the same one.
    let id: String = id.unwrap_or_else(|| {
        text("session_id")
            .chars()
            .map(|c| if in_id(c) { c } else { '-' })
            .take(64)
            .collect()
    });
    if id.is_empty() {
        return Ok(None);
    }
    let said = |leave: bool, body: Value| Said {
        id: id.clone(),
        leave,
        body,
        to: Address {
            host: to.host.clone(),
            port: to.port,
            base: to.base.clone(),
        },
        wait: HOOK_WAIT,
    };
    let event = text("hook_event_name");
    if event == "SessionEnd" {
        return Ok(Some(said(true, Value::Null)));
    }
    // Where the agent works: the editor lists it only when that is the folder it serves.
    let folder = text("cwd");
    if folder.is_empty() || !Path::new(folder).is_absolute() {
        return Ok(None);
    }
    let tool = text("tool_name");
    let Some(doing) = doing(event, tool) else {
        return Ok(None);
    };
    // Two sessions of one name are told apart by the start of their id.
    let short: String = id
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .take(4)
        .collect();
    let mut body = Map::new();
    body.insert(
        "name".into(),
        format!("{} {short}", fields.name.unwrap_or("Agent")).into(),
    );
    if let Some(owner) = fields.owner {
        body.insert("for".into(), owner.into());
    }
    body.insert("doing".into(), doing.into());
    let folder = place(Path::new(folder));
    let file = ["file_path", "notebook_path"]
        .iter()
        .find_map(|key| told.get("tool_input")?.get(key)?.as_str())
        .filter(|file| !file.is_empty())
        .map(|file| place(&folder.join(file)));
    match fields.root {
        // The editor serves this folder under the same name: it decides what is below it.
        None => {
            body.insert("in".into(), folder.display().to_string().into());
            if let Some(file) = file {
                body.insert("on".into(), file.display().to_string().into());
                body.insert("line".into(), Value::Null);
            }
        }
        // The editor serves a copy of `root` under another name, on another
        // machine: what is below `root` is decided here, and a file is named
        // by its path from there.
        Some(root) => {
            let root = place(Path::new(root));
            let inside = file.as_ref().and_then(|file| file.strip_prefix(&root).ok());
            if !folder.starts_with(&root) && inside.is_none() {
                return Ok(None);
            }
            if file.is_some() {
                let from = inside
                    .map(|path| path.to_string_lossy().replace('\\', "/"))
                    .filter(|path| !path.is_empty());
                body.insert("on".into(), from.map_or(Value::Null, Value::from));
                body.insert("line".into(), Value::Null);
            }
        }
    }
    Ok(Some(said(false, Value::Object(body))))
}

/// The request as it goes over the connection.
fn request(said: &Said) -> String {
    let body = if said.leave {
        String::new()
    } else {
        said.body.to_string()
    };
    format!(
        "{} {}/api/agent?id={} HTTP/1.1\r\nhost: {}:{}\r\nx-axiom-editor: 1\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{}",
        if said.leave { "DELETE" } else { "PUT" },
        said.to.base,
        said.id,
        said.to.host,
        said.to.port,
        body.len(),
        body
    )
}

/// Sends it and reads the answer: its status, and what it says.
fn send(said: &Said) -> Result<(u16, String), String> {
    let Address { host, port, .. } = &said.to;
    let nobody = |error: &dyn std::fmt::Display| {
        format!("No editor answers at http://{host}:{port} ({error}). Start one with `axiom serve`, or name it with --to or {VARIABLE}.")
    };
    let name = host.trim_matches(|c| c == '[' || c == ']');
    // A name can have more than one address (`localhost` has two): the first that answers is taken.
    let mut stream = Err(nobody(&"the name has no address"));
    for found in (name, *port).to_socket_addrs().map_err(|e| nobody(&e))? {
        stream = TcpStream::connect_timeout(&found, said.wait).map_err(|e| nobody(&e));
        if stream.is_ok() {
            break;
        }
    }
    let mut stream = stream?;
    stream
        .set_read_timeout(Some(said.wait))
        .map_err(|e| nobody(&e))?;
    stream
        .set_write_timeout(Some(said.wait))
        .map_err(|e| nobody(&e))?;
    stream
        .write_all(request(said).as_bytes())
        .map_err(|e| nobody(&e))?;
    let mut answer = Vec::new();
    stream.read_to_end(&mut answer).map_err(|e| nobody(&e))?;
    let answer = String::from_utf8_lossy(&answer);
    let (head, body) = answer.split_once("\r\n\r\n").unwrap_or((&answer, ""));
    let status = head
        .split_whitespace()
        .nth(1)
        .and_then(|status| status.parse::<u16>().ok())
        .ok_or_else(|| nobody(&"what answers there is no editor"))?;
    Ok((status, body.to_string()))
}

/// A hook never stops the harness that runs it. Exit 0 whatever the editor
/// says or whether one answers; 1 when the hook itself is written wrong
/// (never 2, which a harness reads as "stop this step").
fn run_hook(args: &[String]) -> u8 {
    let mut input = Vec::new();
    let _ = std::io::stdin().take(HOOK_INPUT).read_to_end(&mut input);
    match hook(
        args,
        &String::from_utf8_lossy(&input),
        std::env::var(VARIABLE).ok(),
        &real,
    ) {
        Err(error) => {
            eprintln!("{error}\n{USAGE}");
            1
        }
        Ok(None) => 0,
        Ok(Some(said)) => {
            let _ = send(&said);
            0
        }
    }
}

/// Exit 0: the editor heard it. 1: it refused. 2: usage, or no editor answers.
pub fn run(args: &[String]) -> u8 {
    if commands::hook_request(args.to_vec()) {
        return run_hook(args);
    }
    let said = match parse(args, std::env::var(VARIABLE).ok()) {
        Ok(said) => said,
        Err(error) => {
            eprintln!("{error}\n{USAGE}");
            return 2;
        }
    };
    match send(&said) {
        Err(error) => {
            eprintln!("{error}");
            2
        }
        Ok((200, _)) => 0,
        Ok((status, body)) => {
            let message = serde_json::from_str::<Value>(&body)
                .ok()
                .and_then(|answer| answer["error"].as_str().map(String::from))
                .unwrap_or(body);
            eprintln!("The editor did not take it ({status}): {message}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::net::TcpListener;

    fn args(words: &[&str]) -> Vec<String> {
        words.iter().map(|word| word.to_string()).collect()
    }

    #[test]
    fn what_is_said_is_read_from_the_arguments() {
        let said = parse(
            &args(&[
                "Writes",
                "the",
                "docs",
                "--as",
                "echo",
                "--for",
                "Sam",
                "--name",
                "Echo",
                "--on",
                "docs/a.axiom:12",
            ]),
            None,
        )
        .unwrap();
        assert_eq!(said.id, "echo");
        assert_eq!(
            said.body,
            json!({ "doing": "Writes the docs", "for": "Sam", "name": "Echo", "on": "docs/a.axiom", "line": 12 })
        );
        assert_eq!(
            said.to,
            Address {
                host: "127.0.0.1".into(),
                port: 4870,
                base: String::new()
            }
        );
        // A file without a line takes the line away that was said before.
        let on = parse(&args(&["--as", "echo", "--on", "a.axiom"]), None).unwrap();
        assert_eq!(on.body, json!({ "on": "a.axiom", "line": null }));
        let leave = parse(&args(&["--leave", "--as", "echo"]), None).unwrap();
        assert!(leave.leave);
        for wrong in [
            &["Writes"][..],
            &["--as", "echo"],
            &["x", "--as", "a b"],
            &["x", "--as"],
            &["x", "--as", "echo", "--loud"],
            &["x", "--leave", "--as", "echo"],
            &["x", "--as", "echo", "--to", "https://example.org"],
        ] {
            assert!(parse(&args(wrong), None).is_err(), "{wrong:?}");
        }
    }

    #[test]
    fn a_hook_says_the_tool_and_the_file_and_nothing_else() {
        let as_written = |path: &Path| path.to_path_buf();
        let read = |options: &[&str], input: Value| {
            let mut words = vec!["--hook"];
            words.extend(options);
            hook(&args(&words), &input.to_string(), None, &as_written).unwrap()
        };
        let edit = json!({
            "session_id": "3f2a91c0-aaaa-bbbb-cccc-000000000000",
            "transcript_path": "/home/someone/.claude/projects/x/3f2a.jsonl",
            "cwd": "/work/axiom",
            "hook_event_name": "PostToolUse",
            "tool_name": "Edit",
            "tool_input": { "file_path": "/work/axiom/docs/a.axiom", "old_string": "a secret", "new_string": "another" },
            "tool_response": { "filePath": "/work/axiom/docs/a.axiom" }
        });
        let said = read(&["--name", "Claude", "--for", "Sam"], edit.clone()).unwrap();
        assert_eq!(said.id, "3f2a91c0-aaaa-bbbb-cccc-000000000000");
        assert_eq!(said.wait, HOOK_WAIT);
        assert_eq!(
            said.body,
            json!({ "name": "Claude 3f2a", "for": "Sam", "doing": "Edits", "in": "/work/axiom", "on": "/work/axiom/docs/a.axiom", "line": null })
        );
        // A command is run: that is said, the command is not, and the place stays what it was.
        let mut bash = edit.clone();
        bash["tool_name"] = json!("Bash");
        bash["tool_input"] =
            json!({ "command": "curl -H 'authorization: Bearer abc' https://example.org" });
        let ran = read(&[], bash).unwrap();
        assert_eq!(
            ran.body,
            json!({ "name": "Agent 3f2a", "doing": "Runs a command", "in": "/work/axiom" })
        );
        // A tool this does not know is named, with the signs a name has.
        let mut other = edit.clone();
        other["tool_name"] = json!("mcp__memory__recall <b>");
        assert_eq!(
            read(&[], other).unwrap().body["doing"],
            json!("Uses mcp__memory__recallb")
        );
        // A file named from the folder the agent works in.
        let mut relative = edit.clone();
        relative["tool_name"] = json!("Read");
        relative["tool_input"] = json!({ "file_path": "work.axiom" });
        let reads = read(&[], relative).unwrap();
        assert_eq!(reads.body["doing"], json!("Reads"));
        assert_eq!(reads.body["on"], json!("/work/axiom/work.axiom"));
        // The end of a turn, a prompt (never its text) and the end of the session.
        let moment = |event: &str| {
            read(
                &[],
                json!({ "session_id": "s 1", "cwd": "/work/axiom", "hook_event_name": event, "prompt": "do the thing" }),
            )
        };
        assert_eq!(
            moment("Stop").unwrap().body["doing"],
            json!("Finished its turn")
        );
        assert_eq!(
            moment("UserPromptSubmit").unwrap().body,
            json!({ "name": "Agent s1", "doing": "Works", "in": "/work/axiom" })
        );
        let end = moment("SessionEnd").unwrap();
        assert!(end.leave);
        assert_eq!(end.id, "s-1");
        assert!(request(&end).starts_with("DELETE /api/agent?id=s-1 HTTP/1.1\r\n"));
        // Nothing to say: a moment without a tool, no session, no folder, no object.
        assert!(moment("PreCompact").is_none());
        assert!(read(
            &[],
            json!({ "cwd": "/work/axiom", "hook_event_name": "Stop" })
        )
        .is_none());
        assert!(read(&[], json!({ "session_id": "s", "hook_event_name": "Stop" })).is_none());
        assert!(read(
            &[],
            json!({ "session_id": "s", "cwd": "axiom", "hook_event_name": "Stop" })
        )
        .is_none());
        assert!(hook(&args(&["--hook"]), "not json", None, &as_written)
            .unwrap()
            .is_none());
        assert!(hook(&args(&["--hook"]), "", None, &as_written)
            .unwrap()
            .is_none());
        // A hook that is written wrong says so.
        for wrong in [
            &["--hook", "Edits"][..],
            &["--hook", "--on", "a.axiom"],
            &["--hook", "--leave"],
            &["--hook", "--as", "a b"],
            &["--hook", "--to", "https://example.org"],
        ] {
            assert!(
                hook(&args(wrong), "{}", None, &as_written).is_err(),
                "{wrong:?}"
            );
        }
        // An editor that serves a copy of the folder under another name: the hook says
        // which folder that is, and names a file by its path from there.
        let copy = read(&["--root", "/work/axiom"], edit.clone()).unwrap();
        assert_eq!(
            copy.body,
            json!({ "name": "Agent 3f2a", "doing": "Edits", "on": "docs/a.axiom", "line": null })
        );
        let mut outside = edit.clone();
        outside["tool_input"] = json!({ "file_path": "/etc/hosts" });
        assert_eq!(
            read(&["--root", "/work/axiom"], outside).unwrap().body["on"],
            json!(null)
        );
        // A session that works in another folder says nothing to that editor.
        assert!(read(&["--root", "/work/other"], edit.clone()).is_none());
        assert!(read(&["--root", "/work/axi"], edit.clone()).is_none());
        // The id a hook is given replaces the session.
        let named = hook(
            &args(&["--hook", "--as", "echo"]),
            &edit.to_string(),
            None,
            &as_written,
        );
        assert_eq!(named.unwrap().unwrap().id, "echo");
    }

    #[test]
    fn a_path_is_said_as_the_file_system_has_it() {
        let dir = std::env::temp_dir().join(format!("axiom-say-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let whole = std::fs::canonicalize(&dir).unwrap();
        assert_eq!(real(&dir), whole);
        // A file that is not there has the place of its folder.
        assert_eq!(real(&dir.join("gone.axiom")), whole.join("gone.axiom"));
        let nowhere = Path::new("/no-such-folder-of-axiom/a/b.axiom");
        assert_eq!(real(nowhere), nowhere);
        std::fs::remove_dir(&dir).unwrap();
    }

    #[test]
    fn the_editor_is_where_the_option_or_the_variable_says() {
        let from = |to: Option<&str>, editor: Option<&str>| {
            let mut words = vec!["x", "--as", "a"];
            if let Some(to) = to {
                words.extend(["--to", to]);
            }
            parse(&args(&words), editor.map(String::from)).map(|said| said.to)
        };
        let at = |host: &str, port: u16, base: &str| Address {
            host: host.into(),
            port,
            base: base.into(),
        };
        assert_eq!(
            from(None, Some("http://localhost:4180")),
            Ok(at("localhost", 4180, ""))
        );
        assert_eq!(
            from(Some("http://[::1]:9/axiom/"), Some("http://localhost:4180")),
            Ok(at("[::1]", 9, "/axiom"))
        );
        assert_eq!(
            from(Some("http://editor.internal"), None),
            Ok(at("editor.internal", 80, ""))
        );
        for wrong in [
            "localhost:4870",
            "http://",
            "http://a b",
            "http://a:port",
            "http://a/b c",
            "http://a\r\nx: y",
        ] {
            assert!(from(Some(wrong), None).is_err(), "{wrong}");
        }
    }

    #[test]
    fn a_statement_goes_out_as_one_request_and_the_answer_is_read() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let heard = std::thread::spawn(move || {
            let mut all = Vec::new();
            for answer in [
                "HTTP/1.1 200 OK\r\ncontent-length: 15\r\nconnection: close\r\n\r\n{\"heard\":\"echo\"}",
                "HTTP/1.1 400 Bad Request\r\nconnection: close\r\n\r\n{\"error\":\"on is no file of the folder\"}",
            ] {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = Vec::new();
                let mut buffer = [0u8; 1024];
                // The head, then as many bytes as it says.
                loop {
                    let read = stream.read(&mut buffer).unwrap();
                    request.extend_from_slice(&buffer[..read]);
                    let text = String::from_utf8_lossy(&request).to_string();
                    if let Some((head, body)) = text.split_once("\r\n\r\n") {
                        let length = head
                            .lines()
                            .find_map(|line| line.strip_prefix("content-length: "))
                            .and_then(|length| length.parse::<usize>().ok())
                            .unwrap_or(0);
                        if body.len() >= length || read == 0 {
                            break;
                        }
                    }
                }
                stream.write_all(answer.as_bytes()).unwrap();
                all.push(String::from_utf8(request).unwrap());
            }
            all
        });
        let to = format!("http://127.0.0.1:{port}/base");
        let said = parse(
            &args(&["Reads", "--as", "echo", "--on", "a.axiom:3", "--to", &to]),
            None,
        )
        .unwrap();
        assert_eq!(send(&said).unwrap().0, 200);
        let refused = send(&said).unwrap();
        assert_eq!(refused.0, 400);
        assert!(refused.1.contains("no file of the folder"));
        let requests = heard.join().unwrap();
        assert!(
            requests[0].starts_with("PUT /base/api/agent?id=echo HTTP/1.1\r\n"),
            "{}",
            requests[0]
        );
        assert!(requests[0].contains("\r\nx-axiom-editor: 1\r\n"));
        assert!(requests[0].ends_with("{\"doing\":\"Reads\",\"line\":3,\"on\":\"a.axiom\"}"));
        // Nobody listens there any more.
        let nobody = send(&said).unwrap_err();
        assert!(nobody.contains("No editor answers"), "{nobody}");
    }
}
