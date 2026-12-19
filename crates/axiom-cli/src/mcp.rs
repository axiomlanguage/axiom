//! `axiom mcp`: the checker as a server of the Model Context Protocol, so a
//! model in another program (Claude, ChatGPT, an editor) can write Axiom, have
//! it checked and show it to the person it talks to.
//!
//! Started as it is, it works on a text it is handed and on nothing else: it
//! opens no file, writes nothing and reaches no network. What it gives:
//!
//! - `axiom_guide`: both skills, their references and examples;
//! - `axiom_check`: what the checker says about a text;
//! - `axiom_show`: the same, and the text drawn for the person: a host that
//!   shows views (MCP Apps) is pointed at `ui://axiom/view.html`;
//! - `axiom_format`: the text as `axiom fmt` writes it;
//! - `axiom_generate`: the text as source code of another language, as
//!   `axiom gen` writes it.
//!
//! With `--folder <folder>` it also works in that folder, the way a model
//! works in a checkout: it lists the Axiom files below it, reads one, changes
//! one, makes a new one and searches them (workspace.rs). Nothing checks who
//! asks, so with `--port` that is for the machine itself or a private network.
//!
//! Two ways to reach it. Without `--port` it reads one message per line from
//! its input and answers on its output, which is how a program on the same
//! machine starts it (a plugin, `claude mcp add axiom -- axiom mcp`). With
//! `--port` it answers `POST /mcp`, which is how a program elsewhere reaches
//! it. It keeps nothing between two messages, so it needs no session.
//!
//! The protocol has two forms and this serves both: the revisions up to
//! 2025-11-25, where a client opens with `initialize`, and 2026-07-28, where
//! every request stands alone and says its revision itself.
use crate::guide;
use crate::serve::{self, Folder, Request, Response};
use crate::workspace;
use axiom_core::{
    analysis::{analyze_documents, analyze_documents_strict},
    configuration::inspect_project_configuration,
    format::format_source,
    generate::{generate, languages},
    marks::marks,
    model::{Finding, Source},
    parser::{parse_source, parse_source_strict},
    settings,
};
use serde_json::{json, Value};
use std::{
    io::{self, BufRead, Write},
    net::TcpStream,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, OnceLock,
    },
    thread,
    time::Duration,
};

const USAGE: &str = "Usage: axiom mcp [--folder FOLDER] [--port N] [--bind ADDRESS] \
    [--allow-host NAME]... [--allow-origin ORIGIN]...";
/// The folder of `--folder`, for as long as the program runs. Without one the
/// server opens no file.
static FOLDER: OnceLock<Folder> = OnceLock::new();
const MAX_CONNECTIONS: usize = 64;
/// The longest text a tool takes, in bytes.
pub(crate) const MAX_TEXT: usize = 256 * 1024;
/// The name the one text is checked under; it is in no folder.
const URI: &str = "file:///text.axiom";
/// The view of `axiom_show`, and what a host has to know to draw it.
pub const VIEW: &str = "ui://axiom/view.html";
const VIEW_KIND: &str = "text/html;profile=mcp-app";
const VIEW_PAGE: &str = "mcp-view.html";
/// What the view says when the binary was built without the page.
const VIEW_MISSING: &str = "<!doctype html><meta charset=\"utf-8\"><title>Axiom</title>\
<p style=\"font: 13px ui-monospace, monospace\">This axiom was built without its page, \
so the text cannot be drawn here. The findings are in the answer.</p>";
/// The revisions that open with `initialize`, newest first.
const OPENED: &[&str] = &["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
/// The revision where every request stands alone.
const ALONE: &str = "2026-07-28";
/// How long a client may keep a list or the view, in milliseconds: they change only with the binary.
const KEPT: u64 = 60 * 60 * 1000;

const INSTRUCTIONS: &str = "Axiom is a language for describing a system: its sets, its \
contracts, its parts, its configuration and its plans. Read axiom_guide before you write it. The problem-model part describes how to model a task. \
Check what you wrote with axiom_check and correct it until nothing is wrong. When the folder \
you write for has an axiom.axiom, hand its text to axiom_check as `settings`, so the text is \
held to the folder's rules for names, language and file names. Use axiom_show \
when the person should see the text, and axiom_generate for its types and functions as \
TypeScript or Rust. Every tool works on the text it is handed; none opens or writes a file.";

/// How a client speaks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Form {
    /// It opened with `initialize`.
    Opened,
    /// Every request stands alone.
    Alone,
}

impl Form {
    /// The form a revision is spoken in; a revision this does not know is none.
    fn of(revision: &str) -> Option<Self> {
        if revision == ALONE {
            Some(Self::Alone)
        } else if OPENED.contains(&revision) {
            Some(Self::Opened)
        } else {
            None
        }
    }
}

fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

fn server_info() -> Value {
    // The commit rides along as SemVer build metadata (0.6.0+1a2b3c4d5e6f), and the title
    // carries the label every surface shows, so a client sees exactly which Axiom answers.
    let version = match axiom_core::COMMIT {
        "unknown" => version().to_string(),
        commit => format!(
            "{}+{}",
            version(),
            commit.chars().take(12).collect::<String>()
        ),
    };
    json!({ "name": "axiom", "title": format!("Axiom {}", axiom_core::version_label()), "version": version })
}

fn capabilities() -> Value {
    json!({ "tools": { "listChanged": false }, "resources": { "listChanged": false, "subscribe": false } })
}

/// The page of the view, or a page that says it is missing.
fn view_page() -> &'static str {
    serve::held(VIEW_PAGE)
        .and_then(|bytes| std::str::from_utf8(bytes).ok())
        .unwrap_or(VIEW_MISSING)
}

/// What a client is told when it opens: what the server is for, and that it
/// works in a folder when it does.
fn instructions() -> String {
    match FOLDER.get() {
        Some(_) => format!("{INSTRUCTIONS}{}", workspace::INSTRUCTIONS),
        None => INSTRUCTIONS.to_string(),
    }
}

/// Every tool there is: those on a text, and those on the folder when there is one.
fn offered_tools() -> Value {
    let mut list = tools();
    if let (Some(_), Some(list)) = (FOLDER.get(), list.as_array_mut()) {
        list.extend(workspace::tools());
    }
    list
}

fn tools() -> Value {
    let text = |what: &str| json!({ "type": "string", "description": what });
    let reads = json!({
        "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false
    });
    json!([
        {
            "name": "axiom_guide",
            "title": "Axiom and problem-model guides",
            "description": "Read the bundled Axiom skills. Start with overview, model and syntax for authoring. Use problem-model for the problem-solving method and problem-model.axiom for its decision model. Assets are addressed by their listed names.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "part": {
                        "type": "string",
                        "enum": guide::parts().map(|(name, _)| name).chain(["axiom"]).collect::<Vec<_>>(),
                        "description": "The part to read; the overview when left out."
                    }
                },
                "additionalProperties": false
            },
            "annotations": reads
        },
        {
            "name": "axiom_check",
            "title": "Check Axiom",
            "description": "Checks one Axiom text and lists what is wrong, missing or not decided, each with its line and column. The text is checked alone: what it imports from another file is reported as missing. A text that starts with @draft is not checked. When the text is for a folder that has an `axiom.axiom`, hand that file over as `settings`: the text is then held to the folder's rules for names and language, and with `name` to its rule for file names.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": text("The Axiom text."),
                    "settings": text("The text of the folder's settings file (`axiom.axiom`), when the text is written for a folder that has one."),
                    "name": text("The file name the text has or will have, such as `shop.axiom`; held against the folder's pattern for file names."),
                    "verify": {
                        "type": "boolean",
                        "description": "Also list every typed value, set and contract whose check was not decided, as `axiom verify` does. On when left out."
                    }
                },
                "required": ["text"],
                "additionalProperties": false
            },
            "annotations": reads
        },
        {
            "name": "axiom_show",
            "title": "Show Axiom",
            "description": "Shows one Axiom text to the person: drawn in colour with what the checker found, where the program can show a view, and as findings otherwise. Use it for a text the person should read; the answer holds the same findings as axiom_check.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": text("The Axiom text."),
                    "title": text("A few words that name the text, shown above it."),
                    "settings": text("The text of the folder's settings file (`axiom.axiom`), when the text is written for a folder that has one.")
                },
                "required": ["text"],
                "additionalProperties": false
            },
            "annotations": reads,
            "_meta": { "ui": { "resourceUri": VIEW } }
        },
        {
            "name": "axiom_format",
            "title": "Format Axiom",
            "description": "Gives one Axiom text back as `axiom fmt` writes it: four spaces a level, one declaration a line. A text that is a @draft or not complete is given back as it is, with the reason.",
            "inputSchema": {
                "type": "object",
                "properties": { "text": text("The Axiom text.") },
                "required": ["text"],
                "additionalProperties": false
            },
            "annotations": reads
        },
        {
            "name": "axiom_generate",
            "title": "Generate code from Axiom",
            "description": "Gives the sets, records, unions, values and functions of one Axiom text as source code of another programming language, as `axiom gen` writes it. What the text leaves open (a name nothing says more about, a contract without a body, a step that is no match and no return) stays open in the code and is listed as a note with its line. Nothing is written to a file.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": text("The Axiom text."),
                    "to": {
                        "type": "string",
                        "enum": languages(),
                        "description": "The language to write."
                    }
                },
                "required": ["text", "to"],
                "additionalProperties": false
            },
            "annotations": reads
        }
    ])
}

fn resources() -> Value {
    json!([{
        "uri": VIEW,
        "name": "axiom-view",
        "title": "Axiom text",
        "description": "Draws the text of axiom_show with what the checker found.",
        "mimeType": VIEW_KIND
    }])
}

/// One finding with the line and column it stands on (both from 1, the column in UTF-16 units).
fn located(text: &str, finding: &Finding) -> Value {
    let (line, column) = crate::view::position(text, finding.start);
    let (end_line, end_column) = crate::view::position(text, finding.end);
    json!({
        "line": line, "column": column, "endLine": end_line, "endColumn": end_column,
        "start": finding.start, "end": finding.end,
        "severity": finding.severity, "code": finding.code, "message": finding.message
    })
}

/// What the checker says about one text.
pub struct Checked {
    /// The text starts with `@draft`: nothing in it was checked.
    pub draft: bool,
    pub findings: Vec<Value>,
    pub errors: usize,
    /// The colours of the text: `[start, end, kind]` in UTF-16 units.
    pub marks: Vec<Value>,
    /// What the text declares: path, kind and line.
    pub outline: Vec<Value>,
}

/// The settings of a folder a text is checked for: the text of its settings
/// file and the name the checked file has there.
#[derive(Clone, Copy, Default)]
pub struct Held<'a> {
    pub settings: Option<&'a str>,
    pub name: Option<&'a str>,
}

pub fn check(text: &str, verify: bool, held: Held) -> Checked {
    let source = Source {
        uri: URI.into(),
        text: text.into(),
        group: None,
    };
    let analysis = if verify {
        analyze_documents_strict(vec![parse_source_strict(source)])
    } else {
        analyze_documents(vec![parse_source(source)])
    };
    let draft = analysis
        .documents
        .first()
        .is_some_and(|d| d.draft == Some(true));
    let mut found: Vec<Finding> = if draft {
        Vec::new()
    } else {
        // As `axiom check` does: the findings of the core once, with what the configuration adds.
        inspect_project_configuration(&analysis, None)
            .findings()
            .into_iter()
            .filter(|f| f.uri == URI)
            .map(|f| f.finding)
            .collect()
    };
    // What the folder the text is written for asks of it (crates/axiom-core/src/settings.rs).
    let said = held.settings.and_then(|settings| {
        settings::read(&parse_source(Source {
            uri: "file:///axiom.axiom".into(),
            text: settings.into(),
            group: None,
        }))
    });
    if let (false, Some(said)) = (draft, said) {
        found.extend(
            held.name
                .and_then(|name| settings::file_name(&said.settings, name)),
        );
        found.extend(settings::check(&said.settings, &analysis, URI));
    }
    found.sort_by(|a, b| (a.start, a.end, &a.code).cmp(&(b.start, b.end, &b.code)));
    let errors = found.iter().filter(|f| f.severity == "error").count();
    let shown = marks(&analysis, URI);
    Checked {
        draft,
        findings: found.iter().map(|f| located(text, f)).collect(),
        errors,
        marks: shown
            .marks
            .iter()
            .map(|m| json!([m.start, m.end, m.kind]))
            .collect(),
        outline: shown
            .names
            .iter()
            .filter(|n| n.uri.is_none())
            .map(|n| json!({ "path": n.path, "kind": n.kind, "line": crate::view::position(text, n.start).0 }))
            .collect(),
    }
}

/// The findings as lines, the way `axiom check` prints them without the file.
pub(crate) fn lines(checked: &Checked) -> String {
    if checked.draft {
        return "The text starts with @draft: its contents are not checked.".into();
    }
    if checked.findings.is_empty() {
        return "No findings.".into();
    }
    let mut out = String::new();
    for f in &checked.findings {
        out.push_str(&format!(
            "{}:{}: {} [{}] {}\n",
            f["line"],
            f["column"],
            f["severity"].as_str().unwrap_or(""),
            f["code"].as_str().unwrap_or(""),
            f["message"].as_str().unwrap_or("")
        ));
    }
    let rest = checked.findings.len() - checked.errors;
    out.push_str(&format!(
        "{} {}, {} other {}.",
        checked.errors,
        if checked.errors == 1 {
            "error"
        } else {
            "errors"
        },
        rest,
        if rest == 1 { "finding" } else { "findings" }
    ));
    out
}

pub(crate) fn said(text: impl Into<String>) -> Value {
    json!({ "content": [{ "type": "text", "text": text.into() }] })
}

pub(crate) fn refused(text: impl Into<String>) -> Value {
    json!({ "content": [{ "type": "text", "text": text.into() }], "isError": true })
}

/// The text a tool was handed, or what to answer instead.
fn handed<'a>(args: &'a Value, name: &str) -> Result<&'a str, Value> {
    let Some(text) = args.get(name).and_then(Value::as_str) else {
        return Err(refused(format!(
            "`{name}` is missing: hand over the Axiom text."
        )));
    };
    if text.len() > MAX_TEXT {
        return Err(refused(format!(
            "The text is {} bytes long; at most {MAX_TEXT} are taken.",
            text.len()
        )));
    }
    Ok(text)
}

/// A text that may be left out; one that is there is no longer than any other.
fn offered<'a>(args: &'a Value, name: &str) -> Result<Option<&'a str>, Value> {
    match args.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(_) => handed(args, name).map(Some),
    }
}

/// The settings a call hands over with its text.
fn held(args: &Value) -> Result<Held<'_>, Value> {
    Ok(Held {
        settings: offered(args, "settings")?,
        name: offered(args, "name")?,
    })
}

/// What a tool answers; `None` when there is no tool of that name.
fn call(name: &str, args: &Value) -> Option<Value> {
    Some(match name {
        "axiom_guide" => match guide::for_mcp(args) {
            Ok(text) => said(text),
            Err(reason) => refused(reason),
        },
        "axiom_check" => match handed(args, "text").and_then(|text| Ok((text, held(args)?))) {
            Ok((text, held)) => {
                let verify = args.get("verify").and_then(Value::as_bool).unwrap_or(true);
                let checked = check(text, verify, held);
                let mut out = said(lines(&checked));
                out["structuredContent"] = json!({
                    "draft": checked.draft, "errors": checked.errors, "findings": checked.findings
                });
                out
            }
            Err(out) => out,
        },
        "axiom_show" => match handed(args, "text").and_then(|text| Ok((text, held(args)?))) {
            Ok((text, held)) => {
                let checked = check(text, true, held);
                let title = args.get("title").and_then(Value::as_str).unwrap_or("");
                let mut out = said(format!(
                    "{}\nThe text is shown to the person where this program can show a view.",
                    lines(&checked)
                ));
                // What a model reads stays small; what only the view needs goes beside it.
                out["structuredContent"] = json!({
                    "title": title, "draft": checked.draft, "errors": checked.errors,
                    "findings": checked.findings
                });
                out["_meta"] = json!({ "axiom/view": {
                    "title": title, "text": text, "draft": checked.draft,
                    "marks": checked.marks, "outline": checked.outline, "findings": checked.findings
                } });
                out
            }
            Err(out) => out,
        },
        "axiom_format" => match handed(args, "text") {
            Ok(text) => match format_source(text) {
                Ok(formatted) => {
                    let mut out = said(formatted.clone());
                    out["structuredContent"] =
                        json!({ "text": formatted, "changed": formatted != text });
                    out
                }
                Err(error) => refused(format!("Not formatted: {error}.")),
            },
            Err(out) => out,
        },
        "axiom_generate" => match handed(args, "text") {
            Ok(text) => {
                let to = args.get("to").and_then(Value::as_str).unwrap_or("");
                let source = Source {
                    uri: URI.into(),
                    text: text.into(),
                    group: None,
                };
                let analysis = analyze_documents(vec![parse_source(source)]);
                match generate(&analysis, URI, to) {
                    Ok(made) => {
                        let notes: Vec<Value> = made
                            .notes
                            .iter()
                            .map(|n| {
                                let (line, column) = crate::view::position(text, n.start);
                                json!({ "line": line, "column": column, "message": n.message })
                            })
                            .collect();
                        let mut told = made.text.clone();
                        if !notes.is_empty() {
                            told.push_str("\n\nLeft open:\n");
                            for n in &notes {
                                told.push_str(&format!(
                                    "{}:{}: {}\n",
                                    n["line"],
                                    n["column"],
                                    n["message"].as_str().unwrap_or("")
                                ));
                            }
                        }
                        let mut out = said(told);
                        out["structuredContent"] = json!({
                            "language": made.language, "text": made.text, "notes": notes
                        });
                        out
                    }
                    Err(error) => refused(format!("Not generated: {error}")),
                }
            }
            Err(out) => out,
        },
        _ => return None,
    })
}

fn failure(id: &Value, code: i64, message: impl Into<String>) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message.into() } })
}

/// The answer to one message, or `None` when it asks for none (a notification, an answer).
pub fn answer(message: &Value, form: Form) -> Option<Value> {
    let Some(method) = message.get("method").and_then(Value::as_str) else {
        // An answer to something this never asked, or no message at all.
        return message
            .get("id")
            .filter(|_| message.get("result").is_none() && message.get("error").is_none())
            .map(|id| failure(id, -32600, "a message needs a method"));
    };
    let id = message.get("id")?;
    let none = json!({});
    let params = message.get("params").unwrap_or(&none);
    // What does not change until the binary does may be kept by the client.
    let done = |mut result: Value, kept: bool| {
        if form == Form::Alone {
            result["resultType"] = json!("complete");
            // No `initialize` said who answers, so every result does.
            result["_meta"]["io.modelcontextprotocol/serverInfo"] = server_info();
            if kept {
                result["ttlMs"] = json!(KEPT);
                result["cacheScope"] = json!("public");
            }
        }
        Some(json!({ "jsonrpc": "2.0", "id": id, "result": result }))
    };
    match method {
        // Where every request stands alone there is nothing to open.
        "initialize" if form == Form::Alone => {
            Some(failure(id, -32601, "`initialize` is not answered here"))
        }
        "initialize" => {
            let asked = params
                .get("protocolVersion")
                .and_then(Value::as_str)
                .unwrap_or("");
            // A revision this does not speak is answered with the newest it does.
            let revision = if OPENED.contains(&asked) {
                asked
            } else {
                OPENED[0]
            };
            done(
                json!({
                    "protocolVersion": revision, "capabilities": capabilities(),
                    "serverInfo": server_info(), "instructions": instructions()
                }),
                false,
            )
        }
        "server/discover" => done(
            json!({
                "supportedVersions": [ALONE], "capabilities": capabilities(),
                "instructions": instructions()
            }),
            true,
        ),
        "ping" => done(json!({}), false),
        "tools/list" => done(json!({ "tools": offered_tools() }), true),
        "tools/call" => {
            let name = params.get("name").and_then(Value::as_str).unwrap_or("");
            let args = params.get("arguments").unwrap_or(&none);
            let answered = call(name, args).or_else(|| {
                FOLDER
                    .get()
                    .and_then(|folder| workspace::call(folder, name, args))
            });
            match answered {
                Some(result) => done(result, false),
                None => Some(failure(id, -32602, format!("there is no tool `{name}`"))),
            }
        }
        "resources/list" => done(json!({ "resources": resources() }), true),
        "resources/templates/list" => done(json!({ "resourceTemplates": [] }), true),
        "resources/read" => {
            let uri = params.get("uri").and_then(Value::as_str).unwrap_or("");
            if uri != VIEW {
                // The older revisions have a code of their own for it.
                let code = if form == Form::Alone { -32602 } else { -32002 };
                let mut error = failure(id, code, format!("there is no resource `{uri}`"));
                error["error"]["data"] = json!({ "uri": uri });
                return Some(error);
            }
            done(
                json!({ "contents": [{
                    "uri": VIEW, "mimeType": VIEW_KIND, "text": view_page(),
                    // The view loads nothing: no address is opened to it.
                    "_meta": { "ui": { "prefersBorder": true } }
                }] }),
                true,
            )
        }
        _ => Some(failure(
            id,
            -32601,
            format!("`{method}` is not answered here"),
        )),
    }
}

/// The answer to what one line or one request body holds: a message, or several in a list.
fn answer_text(text: &str, form: impl Fn(&Value) -> Form) -> Option<Value> {
    let message: Value = match serde_json::from_str(text) {
        Ok(message) => message,
        Err(_) => return Some(failure(&Value::Null, -32700, "the message is not JSON")),
    };
    match &message {
        Value::Array(list) if list.is_empty() => {
            Some(failure(&Value::Null, -32600, "an empty list asks nothing"))
        }
        Value::Array(list) => {
            let answers: Vec<Value> = list.iter().filter_map(|m| answer(m, form(m))).collect();
            (!answers.is_empty()).then_some(Value::Array(answers))
        }
        Value::Object(_) => answer(&message, form(&message)),
        _ => Some(failure(&Value::Null, -32600, "a message is an object")),
    }
}

/// The revision a request names in itself, where a client sends each alone.
fn named(message: &Value) -> Option<&str> {
    message
        .get("params")?
        .get("_meta")?
        .get("io.modelcontextprotocol/protocolVersion")?
        .as_str()
}

/// One message a line on the input, one answer a line on the output.
fn lines_loop() -> u8 {
    let stdin = io::stdin();
    let mut stdout = io::stdout().lock();
    let form = |message: &Value| {
        if message.get("method").and_then(Value::as_str) == Some("server/discover") {
            return Form::Alone;
        }
        named(message).and_then(Form::of).unwrap_or(Form::Opened)
    };
    for line in stdin.lock().lines() {
        let Ok(line) = line else { return 2 };
        if line.trim().is_empty() {
            continue;
        }
        if let Some(answer) = answer_text(&line, form) {
            if writeln!(stdout, "{answer}")
                .and_then(|()| stdout.flush())
                .is_err()
            {
                return 2;
            }
        }
    }
    0
}

struct Http {
    hosts: Vec<String>,
    origins: Vec<String>,
}

impl Http {
    fn plain(status: u16, body: &str) -> Response {
        Response {
            status,
            kind: "text/plain; charset=utf-8",
            body: body.as_bytes().to_vec(),
            headers: Vec::new(),
        }
    }

    fn handle(&self, request: &Request) -> Response {
        if request.method == "GET" && request.path == "/healthz" {
            return Self::plain(200, "ok\n");
        }
        let host = request
            .header("host")
            .map(serve::host_name)
            .unwrap_or_default();
        if !self.hosts.contains(&host) {
            return Response::error(
                403,
                format!("Host '{host}' is not allowed; start axiom mcp with --allow-host {host}"),
            );
        }
        // A page of another site must not talk to this through a browser.
        if let Some(origin) = request.header("origin") {
            let origin = origin.trim_end_matches('/').to_ascii_lowercase();
            let own = origin
                .strip_prefix("http://")
                .or_else(|| origin.strip_prefix("https://"))
                .is_some_and(|bare| self.hosts.contains(&serve::host_name(bare)));
            if !own && !self.origins.contains(&origin) {
                return Response::error(403, format!("Origin '{origin}' is not allowed"));
            }
        }
        if request.path != "/mcp" && request.path != "/mcp/" {
            return Self::plain(404, "The Axiom MCP server answers POST /mcp.\n");
        }
        if request.method != "POST" {
            // No stream is kept open and no session is held, so there is nothing to GET or DELETE.
            let mut response = Self::plain(405, "POST a message to /mcp.\n");
            response.headers.push(("allow", "POST".into()));
            return response;
        }
        let Ok(body) = std::str::from_utf8(&request.body) else {
            return Response::json(
                400,
                failure(&Value::Null, -32700, "the message is not UTF-8"),
            );
        };
        let asked = request.header("mcp-protocol-version");
        if let Some(revision) = asked {
            if Form::of(revision).is_none() {
                let mut error = failure(&Value::Null, -32022, "Unsupported protocol version");
                let mut all = vec![ALONE];
                all.extend(OPENED);
                error["error"]["data"] = json!({ "supported": all, "requested": revision });
                return Response::json(400, error);
            }
        }
        // What the head of a request says about its body has to be true of it:
        // something between the client and this may have decided on the head alone.
        if let Ok(message) = serde_json::from_str::<Value>(body) {
            let said = |header: &str, value: Option<&str>| {
                match (request.header(header), value) {
                (Some(head), Some(body)) if head != body => Some(format!(
                    "Header mismatch: {header} header value '{head}' does not match body value '{body}'"
                )),
                _ => None,
            }
            };
            let method = message.get("method").and_then(Value::as_str);
            let name = message.get("params").and_then(|p| {
                p.get("name")
                    .or_else(|| p.get("uri"))
                    .and_then(Value::as_str)
            });
            let wrong = said("mcp-method", method)
                .or_else(|| said("mcp-name", name))
                .or_else(|| said("mcp-protocol-version", named(&message)));
            if let Some(wrong) = wrong {
                let id = message.get("id").unwrap_or(&Value::Null);
                return Response::json(400, failure(id, -32020, wrong));
            }
        }
        let form = |message: &Value| {
            asked
                .or_else(|| named(message))
                .and_then(Form::of)
                .unwrap_or(Form::Opened)
        };
        match answer_text(body, form) {
            Some(answer) => {
                let unknown = answer["error"]["code"] == json!(-32601)
                    && asked.and_then(Form::of) == Some(Form::Alone);
                Response::json(if unknown { 404 } else { 200 }, answer)
            }
            // A notification: taken, and nothing to say.
            None => Response {
                status: 202,
                kind: "application/json",
                body: Vec::new(),
                headers: Vec::new(),
            },
        }
    }
}

fn connection(http: &Http, stream: TcpStream) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(15)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(30)));
    let response = match serve::read_request(&stream) {
        Ok(request) => http.handle(&request),
        Err(response) => response,
    };
    let _ = serve::send(&stream, &response);
}

struct Slot(Arc<AtomicUsize>);
impl Drop for Slot {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

pub fn run(args: &[String]) -> u8 {
    use crate::commands::{Command, ServiceMode};
    let Ok(mut options) = serve::options(args, Command::RunMcp, USAGE) else {
        return 2;
    };
    // Publish the workspace only after every option has been accepted.
    if let Some(folder) = options.workspace.take() {
        if FOLDER.set(folder).is_err() {
            eprintln!("{USAGE}");
            return 2;
        }
    }
    if options.mode == ServiceMode::StandardInput {
        return lines_loop();
    }
    let Some((listener, address)) = options.listen() else {
        return 2;
    };
    println!("Axiom MCP server on http://{address}/mcp");
    if let Some(folder) = FOLDER.get() {
        println!(
            "It works in {}: whoever reaches this address can write the Axiom files there.",
            folder.name()
        );
    }
    if serve::held(VIEW_PAGE).is_none() {
        println!(
            "This binary has no page built in, so axiom_show draws nothing; see `npm run build`."
        );
    }
    let _ = io::stdout().flush();
    let http = Arc::new(Http {
        hosts: options.hosts,
        origins: options.origins,
    });
    let active = Arc::new(AtomicUsize::new(0));
    for stream in listener.incoming() {
        let Ok(stream) = stream else { continue };
        if active.fetch_add(1, Ordering::SeqCst) >= MAX_CONNECTIONS {
            active.fetch_sub(1, Ordering::SeqCst);
            let _ = serve::send(&stream, &Response::error(503, "too many connections"));
            continue;
        }
        let slot = Slot(active.clone());
        let http = http.clone();
        thread::spawn(move || {
            let _slot = slot;
            connection(&http, stream);
        });
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ask(method: &str, params: Value, form: Form) -> Value {
        answer(
            &json!({ "jsonrpc": "2.0", "id": 7, "method": method, "params": params }),
            form,
        )
        .expect("an answer")
    }

    fn told(result: &Value) -> &str {
        result["result"]["content"][0]["text"]
            .as_str()
            .expect("a text")
    }

    #[test]
    fn a_client_that_opens_is_told_the_revision_it_asked_for() {
        let known = ask(
            "initialize",
            json!({ "protocolVersion": "2025-06-18" }),
            Form::Opened,
        );
        assert_eq!(known["result"]["protocolVersion"], "2025-06-18");
        assert_eq!(known["result"]["serverInfo"]["name"], "axiom");
        assert!(known["result"].get("resultType").is_none());
        let unknown = ask(
            "initialize",
            json!({ "protocolVersion": "1999-01-01" }),
            Form::Opened,
        );
        assert_eq!(unknown["result"]["protocolVersion"], OPENED[0]);
    }

    #[test]
    fn a_request_that_stands_alone_gets_a_complete_result() {
        let found = ask("server/discover", json!({}), Form::Alone);
        assert_eq!(found["result"]["resultType"], "complete");
        assert_eq!(found["result"]["supportedVersions"], json!([ALONE]));
        assert_eq!(found["result"]["cacheScope"], "public");
        assert_eq!(
            found["result"]["_meta"]["io.modelcontextprotocol/serverInfo"]["name"],
            "axiom"
        );
        assert_eq!(
            ask("initialize", json!({}), Form::Alone)["error"]["code"],
            -32601
        );
        let shown = ask(
            "tools/call",
            json!({ "name": "axiom_show", "arguments": { "text": "A = {a}\n" } }),
            Form::Alone,
        );
        assert!(shown["result"]["_meta"].get("axiom/view").is_some());
        assert!(shown["result"]["_meta"]
            .get("io.modelcontextprotocol/serverInfo")
            .is_some());
        let list = ask("tools/list", json!({}), Form::Alone);
        assert_eq!(list["result"]["resultType"], "complete");
        assert!(list["result"]["ttlMs"].as_u64().is_some());
        let called = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": "A = {a}\n" } }),
            Form::Alone,
        );
        assert_eq!(called["result"]["resultType"], "complete");
        assert!(called["result"].get("ttlMs").is_none());
    }

    #[test]
    fn a_notification_gets_no_answer() {
        let message = json!({ "jsonrpc": "2.0", "method": "notifications/initialized" });
        assert!(answer(&message, Form::Opened).is_none());
        assert!(answer(
            &json!({ "jsonrpc": "2.0", "id": 1, "result": {} }),
            Form::Opened
        )
        .is_none());
    }

    #[test]
    fn what_is_not_known_is_said() {
        let method = ask("prompts/list", json!({}), Form::Opened);
        assert_eq!(method["error"]["code"], -32601);
        let tool = ask("tools/call", json!({ "name": "axiom_run" }), Form::Opened);
        assert_eq!(tool["error"]["code"], -32602);
        let resource = ask(
            "resources/read",
            json!({ "uri": "ui://axiom/other" }),
            Form::Opened,
        );
        assert_eq!(resource["error"]["code"], -32002);
        let resource = ask(
            "resources/read",
            json!({ "uri": "ui://axiom/other" }),
            Form::Alone,
        );
        assert_eq!(resource["error"]["code"], -32602);
        let broken = answer_text("{", |_| Form::Opened).expect("an answer");
        assert_eq!(broken["error"]["code"], -32700);
    }

    #[test]
    fn every_tool_only_reads_and_says_what_it_takes() {
        let list = ask("tools/list", json!({}), Form::Opened);
        let tools = list["result"]["tools"].as_array().expect("tools");
        assert_eq!(tools.len(), 5);
        for tool in tools {
            assert_eq!(tool["annotations"]["readOnlyHint"], true, "{tool}");
            assert_eq!(tool["inputSchema"]["type"], "object", "{tool}");
            assert!(
                tool["description"].as_str().is_some_and(|d| d.len() > 40),
                "{tool}"
            );
        }
        let show = tools
            .iter()
            .find(|t| t["name"] == "axiom_show")
            .expect("show");
        assert_eq!(show["_meta"]["ui"]["resourceUri"], VIEW);
        let resources = ask("resources/list", json!({}), Form::Opened);
        assert_eq!(resources["result"]["resources"][0]["uri"], VIEW);
        assert_eq!(resources["result"]["resources"][0]["mimeType"], VIEW_KIND);
        let read = ask("resources/read", json!({ "uri": VIEW }), Form::Opened);
        let page = &read["result"]["contents"][0];
        assert_eq!(page["mimeType"], VIEW_KIND);
        assert!(page["text"]
            .as_str()
            .expect("a page")
            .starts_with("<!doctype html>"));
    }

    #[test]
    fn a_text_is_checked_alone() {
        let wrong = "Size = {small, medium, large}\nsize: Size = huge\n";
        let called = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": wrong } }),
            Form::Opened,
        );
        assert!(told(&called).contains("2:14: "), "{}", told(&called));
        let found = &called["result"]["structuredContent"]["findings"];
        assert!(found.as_array().is_some_and(|f| !f.is_empty()));
        assert_eq!(found[0]["line"], 2);
        let plain = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": wrong, "verify": false } }),
            Form::Opened,
        );
        let fewer = plain["result"]["structuredContent"]["findings"]
            .as_array()
            .expect("findings")
            .len();
        assert!(fewer < found.as_array().expect("findings").len());
        let right = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": "Size = {small, large}\nsize: Size = small\n" } }),
            Form::Opened,
        );
        assert_eq!(told(&right), "No findings.");
        let draft = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": "@draft\n] \"" } }),
            Form::Opened,
        );
        assert!(told(&draft).contains("@draft"));
        assert_eq!(draft["result"]["structuredContent"]["draft"], true);
    }

    #[test]
    fn a_text_is_held_to_the_settings_it_is_handed() {
        let settings = "Axiom {\n    language = de\n    files = \"^[a-z-]+\\\\.axiom$\"\n    names {\n        set = PascalCase\n    }\n}\n";
        let text = "// The desk takes an order and gives it to the kitchen.\norder\n";
        let codes = |arguments: Value| -> Vec<String> {
            let called = ask(
                "tools/call",
                json!({ "name": "axiom_check", "arguments": arguments }),
                Form::Opened,
            );
            called["result"]["structuredContent"]["findings"]
                .as_array()
                .expect("findings")
                .iter()
                .map(|f| f["code"].as_str().unwrap_or("").to_string())
                .collect()
        };
        assert_eq!(codes(json!({ "text": text })), Vec::<String>::new());
        assert_eq!(
            codes(json!({ "text": text, "settings": settings })),
            ["language", "name-case"]
        );
        assert_eq!(
            codes(json!({ "text": text, "settings": settings, "name": "OrderDesk.axiom" })),
            ["file-name", "language", "name-case"]
        );
        // Settings that hold no `Axiom { }` ask for nothing; the view is told the same findings.
        assert_eq!(
            codes(json!({ "text": text, "settings": "Other\n" })),
            Vec::<String>::new()
        );
        let shown = ask(
            "tools/call",
            json!({ "name": "axiom_show", "arguments": { "text": text, "settings": settings } }),
            Form::Opened,
        );
        assert_eq!(
            shown["result"]["_meta"]["axiom/view"]["findings"]
                .as_array()
                .map(Vec::len),
            Some(2)
        );
    }

    #[test]
    fn a_shown_text_carries_what_the_view_draws_beside_what_a_model_reads() {
        let text = "Size = {small, large}\nsize: Size = small\n";
        let called = ask(
            "tools/call",
            json!({ "name": "axiom_show", "arguments": { "text": text, "title": "Sizes" } }),
            Form::Opened,
        );
        let result = &called["result"];
        assert!(result["structuredContent"].get("marks").is_none());
        assert_eq!(result["structuredContent"]["title"], "Sizes");
        let view = &result["_meta"]["axiom/view"];
        assert_eq!(view["text"], text);
        let marks = view["marks"].as_array().expect("marks");
        assert_eq!(marks[0], json!([0, 4, "set"]));
        let outline = view["outline"].as_array().expect("an outline");
        assert!(outline
            .iter()
            .any(|n| n["path"] == "Size" && n["line"] == 1));
        assert!(outline
            .iter()
            .any(|n| n["path"] == "size" && n["line"] == 2));
    }

    #[test]
    fn a_text_is_formatted_or_given_a_reason() {
        let called = ask(
            "tools/call",
            json!({ "name": "axiom_format", "arguments": { "text": "config A {\nb = 1\n}\n" } }),
            Form::Opened,
        );
        assert_eq!(told(&called), "config A {\n    b = 1\n}\n");
        assert_eq!(called["result"]["structuredContent"]["changed"], true);
        let draft = ask(
            "tools/call",
            json!({ "name": "axiom_format", "arguments": { "text": "@draft\nx" } }),
            Form::Opened,
        );
        assert_eq!(draft["result"]["isError"], true);
        let none = ask(
            "tools/call",
            json!({ "name": "axiom_format", "arguments": {} }),
            Form::Opened,
        );
        assert_eq!(none["result"]["isError"], true);
        let long = "a".repeat(MAX_TEXT + 1);
        let refused = ask(
            "tools/call",
            json!({ "name": "axiom_check", "arguments": { "text": long } }),
            Form::Opened,
        );
        assert_eq!(refused["result"]["isError"], true);
    }

    #[test]
    fn a_text_is_given_as_code_with_what_it_leaves_open() {
        let text = "Tone = {plain, loud}\nReceipt\nfirst: Tone = loud\n";
        let made = ask(
            "tools/call",
            json!({ "name": "axiom_generate", "arguments": { "text": text, "to": "typescript" } }),
            Form::Opened,
        );
        let result = &made["result"];
        assert!(
            told(&made).contains("export type Tone = \"plain\" | \"loud\";"),
            "{}",
            told(&made)
        );
        assert_eq!(result["structuredContent"]["language"], "typescript");
        let notes = result["structuredContent"]["notes"]
            .as_array()
            .expect("notes");
        assert!(notes.iter().any(|n| n["line"] == 2), "{notes:?}");
        assert!(told(&made).contains("Left open:"));
        let rust = ask(
            "tools/call",
            json!({ "name": "axiom_generate", "arguments": { "text": text, "to": "rust" } }),
            Form::Opened,
        );
        assert!(told(&rust).contains("pub enum Tone"), "{}", told(&rust));
        let none = ask(
            "tools/call",
            json!({ "name": "axiom_generate", "arguments": { "text": text, "to": "cobol" } }),
            Form::Opened,
        );
        assert_eq!(none["result"]["isError"], true);
    }

    #[test]
    fn the_guide_is_handed_over_in_parts() {
        let overview = ask("tools/call", json!({ "name": "axiom_guide" }), Form::Opened);
        assert!(!told(&overview).contains("\nname: axiom"));
        assert!(told(&overview).contains("axiom_guide"));
        let syntax = ask(
            "tools/call",
            json!({ "name": "axiom_guide", "arguments": { "part": "syntax" } }),
            Form::Opened,
        );
        assert!(told(&syntax).len() > 1000);
        let none = ask(
            "tools/call",
            json!({ "name": "axiom_guide", "arguments": { "part": "magic" } }),
            Form::Opened,
        );
        assert_eq!(none["result"]["isError"], true);
    }

    fn post(http: &Http, headers: &[(&str, &str)], body: &str) -> Response {
        let mut all = vec![("host".to_string(), "localhost:4871".to_string())];
        all.extend(headers.iter().map(|(n, v)| (n.to_string(), v.to_string())));
        http.handle(&Request {
            method: "POST".into(),
            path: "/mcp".into(),
            query: String::new(),
            headers: all,
            body: body.as_bytes().to_vec(),
        })
    }

    #[test]
    fn over_http_a_message_is_posted_and_nothing_else() {
        let http = Http {
            hosts: vec!["localhost".into()],
            origins: vec!["https://chat.example".into()],
        };
        let list = r#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#;
        let opened = post(&http, &[], list);
        assert_eq!(opened.status, 200);
        let body: Value = serde_json::from_slice(&opened.body).expect("JSON");
        assert!(body["result"].get("resultType").is_none());
        let alone = post(&http, &[("MCP-Protocol-Version", ALONE)], list);
        let body: Value = serde_json::from_slice(&alone.body).expect("JSON");
        assert_eq!(body["result"]["resultType"], "complete");
        let unknown = post(
            &http,
            &[("MCP-Protocol-Version", ALONE)],
            r#"{"jsonrpc":"2.0","id":1,"method":"x/y"}"#,
        );
        assert_eq!(unknown.status, 404);
        let old = post(&http, &[("MCP-Protocol-Version", "1999-01-01")], list);
        assert_eq!(old.status, 400);
        let body: Value = serde_json::from_slice(&old.body).expect("JSON");
        assert_eq!(body["error"]["code"], -32022);
        let lied = post(
            &http,
            &[
                ("MCP-Protocol-Version", ALONE),
                ("Mcp-Method", "tools/call"),
            ],
            list,
        );
        assert_eq!(lied.status, 400);
        let body: Value = serde_json::from_slice(&lied.body).expect("JSON");
        assert_eq!(body["error"]["code"], -32020);
        let call =
            r#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"axiom_guide"}}"#;
        let head = [
            ("MCP-Protocol-Version", ALONE),
            ("Mcp-Method", "tools/call"),
        ];
        assert_eq!(
            post(
                &http,
                &[head[0], head[1], ("Mcp-Name", "axiom_guide")],
                call
            )
            .status,
            200
        );
        assert_eq!(
            post(
                &http,
                &[head[0], head[1], ("Mcp-Name", "axiom_check")],
                call
            )
            .status,
            400
        );
        let note = post(
            &http,
            &[],
            r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        );
        assert_eq!((note.status, note.body.len()), (202, 0));
        assert_eq!(
            post(&http, &[("Origin", "https://evil.example")], list).status,
            403
        );
        assert_eq!(
            post(&http, &[("Origin", "https://chat.example")], list).status,
            200
        );
        assert_eq!(
            post(&http, &[("Origin", "http://localhost:4871")], list).status,
            200
        );
        let get = |path: &str, host: &str| {
            http.handle(&Request {
                method: "GET".into(),
                path: path.into(),
                query: String::new(),
                headers: vec![("Host".into(), host.into())],
                body: Vec::new(),
            })
            .status
        };
        assert_eq!(get("/mcp", "localhost"), 405);
        assert_eq!(get("/", "localhost"), 404);
        assert_eq!(get("/healthz", "anything"), 200);
        assert_eq!(get("/mcp", "evil.example"), 403);
    }
}
