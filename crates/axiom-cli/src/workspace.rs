//! The folder tools of `axiom mcp --folder <folder>`: the Axiom files of one
//! folder for a model that works in it the way it works in a checkout. It
//! lists them, reads one, writes one whole or changes one place in it, makes
//! a new one and searches all of them. It also finds a point by its name and
//! what is around one, and `axiom find` does the same from the command line.
//!
//! Every tool goes through [`Folder`], the file side of `axiom serve`, so the
//! same rules hold as in the editor: only `.axiom` and `.ax` files
//! below the folder, never through a symbolic link, never a hidden name; a
//! write needs the version that was read and is refused when the file has
//! changed since; a text that does not read is not stored (a `@draft` is
//! stored as it is written); what is stored is the form the folder keeps its
//! files in. An editor that looks at the same folder sees a change within
//! seconds, and what a person saves there is what the next read gives.
//!
//! Nothing here checks who asks. With `--port` the server has to stay on the
//! machine or on a private network.
use crate::{
    mcp::{check, lines, refused, said, Held, MAX_TEXT},
    serve::{Folder, Response},
};
use axiom_core::{find_reader as rules, settings::FILES};
use serde_json::{json, Value};
use std::{
    cell::{Cell, RefCell},
    io::{self, Read, Write},
    path::Path,
};

/// The most places a search lists.
const MAX_MATCHES: usize = 200;
/// The most characters of a line a search shows.
const MAX_LINE: usize = 200;
/// The longest word that is searched for, in bytes.
const MAX_QUERY: usize = 200;

/// What the server adds to its instructions when it has a folder.
pub const INSTRUCTIONS: &str = " This server also works in one folder of Axiom files: \
    axiom_files lists them, axiom_read gives one with its version, axiom_edit changes one place \
    in a file and axiom_write stores a whole text or makes a new file; axiom_search finds a word \
    in all of them, axiom_find finds a point by its name and axiom_around lists what is around one. Read a file before you change it and hand its version back: a write is \
    refused when the file has changed since, so nothing a person wrote in between is lost.";

pub fn tools() -> Vec<Value> {
    let text = |what: &str| json!({ "type": "string", "description": what });
    let reads = json!({
        "readOnlyHint": true, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false
    });
    let writes = json!({
        "readOnlyHint": false, "destructiveHint": true, "idempotentHint": false, "openWorldHint": false
    });
    let path = "The path of the file below the folder, as axiom_files lists it, such as `docs/shop.axiom`.";
    let agent = "The name you work under, at most 40 characters. People who look at the folder in the editor see it beside the change.";
    vec![
        json!({
            "name": "axiom_files",
            "title": "List the folder",
            "description": "Lists every Axiom file (`.axiom`, `.ax`) below the folder this server works in, with its path. Hidden names and build folders are left out.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false },
            "annotations": reads
        }),
        json!({
            "name": "axiom_read",
            "title": "Read a file",
            "description": "Gives the text of one file of the folder and its version. The version names exactly this text: hand it back to axiom_edit or axiom_write, which refuse when the file has changed since.",
            "inputSchema": {
                "type": "object",
                "properties": { "path": text(path) },
                "required": ["path"],
                "additionalProperties": false
            },
            "annotations": reads
        }),
        json!({
            "name": "axiom_write",
            "title": "Write a file",
            "description": "Stores a whole text as one file of the folder. With `version` (from axiom_read) it replaces that file and is refused when the file has changed since. Without `version` it makes a new file, with the folders on the way to it, and is refused when something of that name is there. A text that does not read is not stored; a text that starts with @draft is stored as it is written. The answer gives the new version and what the checker says about the text, checked alone.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": text(path),
                    "text": text("The whole Axiom text of the file."),
                    "version": text("The version axiom_read gave for this file. Leave it out to make a new file."),
                    "agent": text(agent)
                },
                "required": ["path", "text"],
                "additionalProperties": false
            },
            "annotations": writes
        }),
        json!({
            "name": "axiom_edit",
            "title": "Change one place in a file",
            "description": "Replaces one place in a file of the folder: `old` has to stand in the file exactly once, as axiom_read gives the text, with its spaces and line ends; it becomes `new`. Refused when `old` stands there not at all or more than once, when the result does not read, and, if `version` is handed over, when the file has changed since that version. The answer gives the new version and what the checker says about the text, checked alone.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": text(path),
                    "old": text("The text to replace, exactly as it stands in the file."),
                    "new": text("The text that takes its place; empty to take `old` out."),
                    "version": text("The version axiom_read gave, to be sure nothing changed since."),
                    "agent": text(agent)
                },
                "required": ["path", "old", "new"],
                "additionalProperties": false
            },
            "annotations": writes
        }),
        json!({
            "name": "axiom_find",
            "title": "Find a point",
            "description": "Finds the points of the folder that every word is found at, best first: a point whose name is the word, then one whose name starts with it, then one with it inside, then one whose line holds it. A point is a file, a block, a set, a member of a set, a map, a field, a value, an instance, an import or a doc, todo, rule or open text. Each answer is `path:line  Inside.name  kind | line`. At most 60 are listed. Points are read from the shape of a line, not by the checker.",
            "inputSchema": {
                "type": "object",
                "properties": { "query": text("One to eight words, separated by spaces. Every word has to be found, whatever its case.") },
                "required": ["query"],
                "additionalProperties": false
            },
            "annotations": reads
        }),
        json!({
            "name": "axiom_around",
            "title": "What is around a point",
            "description": "Lists the points of exactly that name (`is`), the points directly inside them (`part`) and every line of code in the folder that names them (`use`), each with path:line. Names are compared by their spelling: two points of the same name in different files are listed together.",
            "inputSchema": {
                "type": "object",
                "properties": { "name": text("The name of the point, spelled as it is declared, such as `Shop`.") },
                "required": ["name"],
                "additionalProperties": false
            },
            "annotations": reads
        }),
        json!({
            "name": "axiom_search",
            "title": "Search the folder",
            "description": format!("Finds a word or a piece of a line in every file of the folder, whatever its case, and lists each place as path:line with the line. At most {MAX_MATCHES} places are listed."),
            "inputSchema": {
                "type": "object",
                "properties": { "query": text("What to look for: plain text, no pattern.") },
                "required": ["query"],
                "additionalProperties": false
            },
            "annotations": reads
        }),
    ]
}

/// What a folder tool answers; `None` when there is no folder tool of that name.
pub fn call(folder: &Folder, name: &str, args: &Value) -> Option<Value> {
    Some(match name {
        "axiom_files" => files(folder),
        "axiom_read" => read(folder, args),
        "axiom_write" => write(folder, args),
        "axiom_edit" => edit(folder, args),
        "axiom_search" => search(folder, args),
        "axiom_find" => find(folder, args, "query", 0),
        "axiom_around" => find(folder, args, "name", 1),
        _ => return None,
    })
}

fn told(response: &Response) -> Value {
    serde_json::from_slice(&response.body).unwrap_or(Value::Null)
}

fn reason(value: &Value) -> String {
    value["error"]
        .as_str()
        .unwrap_or("the folder did not answer")
        .to_string()
}

/// A text a tool has to be handed, no longer than any other.
fn word<'a>(args: &'a Value, name: &str) -> Result<&'a str, Value> {
    let Some(text) = args.get(name).and_then(Value::as_str) else {
        return Err(refused(format!("`{name}` is missing.")));
    };
    if text.len() > MAX_TEXT {
        return Err(refused(format!(
            "`{name}` is {} bytes long; at most {MAX_TEXT} are taken.",
            text.len()
        )));
    }
    Ok(text)
}

fn offered<'a>(args: &'a Value, name: &str) -> Result<Option<&'a str>, Value> {
    match args.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(_) => word(args, name).map(Some),
    }
}

/// The name an agent gives itself, when it is one a list can show.
fn agent(args: &Value) -> Option<&str> {
    args.get("agent")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|name| !name.is_empty() && name.len() <= 40 && !name.chars().any(char::is_control))
}

fn listed(folder: &Folder) -> Result<Vec<String>, Value> {
    let response = folder.files();
    let value = told(&response);
    if response.status != 200 {
        return Err(refused(reason(&value)));
    }
    Ok(value["files"]
        .as_array()
        .map(|files| {
            files
                .iter()
                .filter_map(|file| file.as_str().map(String::from))
                .collect()
        })
        .unwrap_or_default())
}

/// The version and the text of one file, or what to answer instead.
fn opened(folder: &Folder, path: &str) -> Result<(String, String), Value> {
    let response = folder.file(path);
    let value = told(&response);
    match (
        response.status,
        value["version"].as_str(),
        value["text"].as_str(),
    ) {
        (200, Some(version), Some(text)) => Ok((version.to_string(), text.to_string())),
        (404, _, _) => Err(refused(format!(
            "There is no file `{path}`. axiom_files lists what is there."
        ))),
        _ => Err(refused(format!("`{path}`: {}", reason(&value)))),
    }
}

/// The text of the folder's settings file, which a text of the folder is held to.
fn settings(folder: &Folder) -> Option<String> {
    FILES
        .iter()
        .find_map(|name| opened(folder, name).ok())
        .map(|(_, text)| text)
}

fn files(folder: &Folder) -> Value {
    match listed(folder) {
        Ok(files) => {
            let text = match files.len() {
                0 => "The folder holds no Axiom file.".to_string(),
                1 => format!("1 file:\n{}", files[0]),
                n => format!("{n} files:\n{}", files.join("\n")),
            };
            let mut out = said(text);
            out["structuredContent"] = json!({ "files": files });
            out
        }
        Err(out) => out,
    }
}

fn read(folder: &Folder, args: &Value) -> Value {
    let path = match word(args, "path") {
        Ok(path) => path,
        Err(out) => return out,
    };
    match opened(folder, path) {
        Ok((version, text)) => json!({
            "content": [
                { "type": "text", "text": format!("{path}, version {version}. Its text follows.") },
                { "type": "text", "text": text }
            ],
            "structuredContent": { "path": path, "version": version, "text": text }
        }),
        Err(out) => out,
    }
}

/// Stores `text` as `path`: over the file at `version`, or as a new file without one.
fn store(
    folder: &Folder,
    path: &str,
    text: &str,
    version: Option<&str>,
    by: Option<&str>,
) -> Value {
    let response = match version {
        Some(version) => {
            let mut body = json!({ "text": text, "version": version });
            if let Some(by) = by {
                body["agent"] = json!(by);
            }
            folder.save(path, &body)
        }
        None => folder.create(path, text, by),
    };
    let value = told(&response);
    match (response.status, version) {
        (200 | 201, _) => {
            let now = value["version"].as_str().unwrap_or("");
            let rules = settings(folder);
            let name = path.rsplit('/').next();
            let checked = check(
                text,
                true,
                Held {
                    settings: rules.as_deref(),
                    name,
                },
            );
            let done = if response.status == 201 {
                "Made"
            } else {
                "Stored"
            };
            let mut out = said(format!(
                "{done} {path}, now at version {now}. The folder may have written it in its own form: read it again before you change a place in it.\nChecked alone (what it imports from another file is not seen):\n{}",
                lines(&checked)
            ));
            out["structuredContent"] = json!({
                "path": path, "version": now, "made": response.status == 201,
                "draft": checked.draft, "errors": checked.errors, "findings": checked.findings
            });
            out
        }
        (409, Some(version)) => match value["version"].as_str() {
            Some(now) => refused(format!(
                "`{path}` has changed since version {version} was read; it is now at version {now}. Read it again and make the change on that text."
            )),
            None => refused(format!(
                "`{path}` changed while it was written. Read it again and make the change on that text."
            )),
        },
        (409, None) => refused(format!(
            "`{path}` is there already. To change it, read it and hand its version over."
        )),
        (404, Some(_)) => refused(format!(
            "There is no file `{path}`. Leave `version` out to make a new file."
        )),
        _ => refused(format!("`{path}`: {}", reason(&value))),
    }
}

fn write(folder: &Folder, args: &Value) -> Value {
    let handed = word(args, "path")
        .and_then(|path| Ok((path, word(args, "text")?, offered(args, "version")?)));
    match handed {
        Ok((path, text, version)) => store(folder, path, text, version, agent(args)),
        Err(out) => out,
    }
}

fn edit(folder: &Folder, args: &Value) -> Value {
    let handed = word(args, "path").and_then(|path| {
        Ok((
            path,
            word(args, "old")?,
            word(args, "new")?,
            offered(args, "version")?,
        ))
    });
    let (path, old, new, version) = match handed {
        Ok(handed) => handed,
        Err(out) => return out,
    };
    if old.is_empty() {
        return refused("`old` is empty: hand over the text to replace.");
    }
    let (now, text) = match opened(folder, path) {
        Ok(opened) => opened,
        Err(out) => return out,
    };
    if version.is_some_and(|version| version != now) {
        return refused(format!(
            "`{path}` has changed since version {} was read; it is now at version {now}. Read it again and make the change on that text.",
            version.unwrap_or("")
        ));
    }
    match text.matches(old).count() {
        0 => refused(format!(
            "`old` does not stand in `{path}`. It has to match the text axiom_read gives exactly, with its spaces and line ends."
        )),
        1 => store(folder, path, &text.replacen(old, new, 1), Some(&now), agent(args)),
        n => refused(format!(
            "`old` stands {n} times in `{path}`. Hand over more of what surrounds the place, so it names one."
        )),
    }
}

fn search(folder: &Folder, args: &Value) -> Value {
    let query = match word(args, "query") {
        Ok(query) if query.trim().is_empty() => {
            return refused("`query` is empty: hand over what to look for.")
        }
        Ok(query) if query.len() > MAX_QUERY => {
            return refused(format!(
                "`query` is {} bytes long; at most {MAX_QUERY} are taken.",
                query.len()
            ))
        }
        Ok(query) => query,
        Err(out) => return out,
    };
    let files = match listed(folder) {
        Ok(files) => files,
        Err(out) => return out,
    };
    let needle = query.to_lowercase();
    let mut found = Vec::new();
    let mut more = false;
    'files: for path in &files {
        // A file that cannot be read (too large, not text) holds nothing to find.
        let Ok((_, text)) = opened(folder, path) else {
            continue;
        };
        for (index, line) in text.lines().enumerate() {
            if !line.to_lowercase().contains(&needle) {
                continue;
            }
            if found.len() == MAX_MATCHES {
                more = true;
                break 'files;
            }
            let shown: String = line.trim().chars().take(MAX_LINE).collect();
            found.push(json!({ "path": path, "line": index + 1, "text": shown }));
        }
    }
    let mut text = match found.len() {
        0 => format!("Nothing in the folder holds `{query}`."),
        1 => "1 place:".to_string(),
        n => format!("{n} places:"),
    };
    for place in &found {
        text.push_str(&format!(
            "\n{}:{}: {}",
            place["path"].as_str().unwrap_or(""),
            place["line"],
            place["text"].as_str().unwrap_or("")
        ));
    }
    if more {
        text.push_str(&format!(
            "\nThere are more; only the first {MAX_MATCHES} are listed."
        ));
    }
    let mut out = said(text);
    out["structuredContent"] = json!({ "places": found, "more": more });
    out
}

/// The cells the rules of the search work in and the bytes they wrote
/// (compiler/find-rules.ax says what each cell holds).
struct Cells {
    cells: Vec<Cell<i64>>,
    written: RefCell<Vec<u8>>,
}

struct Effects;
impl rules::Storage for Effects {}
impl rules::Terminal for Effects {}

/// Where the rules keep the text of the file they read.
const CONTENT: usize = 400_000;
/// The longest file the rules read, in bytes.
const MAX_FILE: usize = 600_000;

impl rules::Open for Cells {
    fn cell<E: rules::Storage>(&self, address: i64, _: &mut E) -> i64 {
        usize::try_from(address)
            .ok()
            .and_then(|at| self.cells.get(at))
            .map_or(0, Cell::get)
    }

    fn set_cell<E: rules::Storage>(&self, address: i64, value: i64, _: &mut E) -> i64 {
        if let Some(cell) = usize::try_from(address)
            .ok()
            .and_then(|at| self.cells.get(at))
        {
            cell.set(value);
        }
        0
    }

    fn write<E: rules::Terminal>(&self, byte: i64, _: &mut E) -> i64 {
        self.written.borrow_mut().push(byte as u8);
        0
    }
}

/// What the rules of the search write for the files of some folders, and
/// whether anything was found. `mode` is 0 for a search, 1 for what is around
/// a name, 2 for every point and 3 for the export; `words` are separated by
/// spaces. With `records` an answer is a line of the export, which
/// `axiom find` reads again as a point. A path is written after the text its folder is listed with.
pub fn found(
    folders: &[(String, &Folder)],
    mode: i64,
    words: &str,
    records: bool,
) -> Result<(String, bool), String> {
    let cells = Cells {
        cells: vec![Cell::new(0); CONTENT + MAX_FILE + 1],
        written: RefCell::default(),
    };
    let effects = &mut Effects;
    rules::fresh(mode, effects, &cells);
    // An answer as a line of the export (compiler/find-rules.ax, cell 1131).
    cells.cells[1131].set(records.into());
    rules::ask(words.to_string(), effects, &cells);
    for (before, folder) in folders {
        let files = listed(folder).map_err(|out| reason_of(&out))?;
        for path in &files {
            if !(path.ends_with(".axiom") || path.ends_with(".ax")) {
                continue;
            }
            // A file that cannot be read holds no point.
            let Ok((_, text)) = opened(folder, path) else {
                continue;
            };
            if text.len() > MAX_FILE {
                rules::bump(1107, effects, &cells);
                continue;
            }
            let shown = format!("{before}{path}");
            if shown.len() > 500 {
                continue;
            }
            rules::set_path(shown, effects, &cells);
            for (at, byte) in text.bytes().enumerate() {
                cells.cells[CONTENT + at].set(byte.into());
            }
            rules::scan_file(text.len() as i64, effects, &cells);
        }
    }
    let nothing = rules::summary(0, effects, &cells) != 0;
    let text = String::from_utf8_lossy(&cells.written.borrow()).into_owned();
    Ok((text, !nothing))
}

/// The text of what a tool refused with.
fn reason_of(out: &Value) -> String {
    out["content"][0]["text"]
        .as_str()
        .unwrap_or("The folder could not be read.")
        .to_string()
}

const FIND_USAGE: &str = "Usage: axiom find [--in FOLDER]... <word>... [--json]\n       \
    axiom find [--in FOLDER]... --around NAME [--json]\n       \
    axiom find [--in FOLDER]... --points|--export\n       \
    axiom find [--in FOLDER]... --parts|--inside|--uses|--kind KIND [--json] < points\n       \
    axiom find [--in FOLDER]... --or|--and|--without FILE [--json] < points\n\
    Points are the lines `--json` and `--export` write.";

/// What is made of the points that are read from the standard input.
enum Step {
    /// The points directly inside them.
    Parts,
    /// The points they stand in.
    Inside,
    /// The points whose code mentions the name of one of them.
    Uses,
    /// Those of one kind.
    Kind(String),
    /// Those and the points of a file, those that are also in it, those that are not.
    Or(String),
    And(String),
    Without(String),
}

/// The lines of the export as points. A line that is none is an error: a
/// step cannot go on from a text it does not know.
fn points(text: &str, from: &str) -> Result<Vec<Value>, String> {
    let mut out = Vec::new();
    for line in text.lines().filter(|line| !line.trim().is_empty()) {
        match serde_json::from_str::<Value>(line) {
            Ok(point) if point["id"].is_i64() && point["name"].is_string() => out.push(point),
            _ => {
                return Err(format!(
                    "{from} holds a line that is no point; `axiom find --json` and `--export` write points."
                ))
            }
        }
    }
    Ok(out)
}

/// The numbers of some points, each checked against the files as they are
/// read now: a number is the count of points before it, so it names the
/// same point only while the same folders hold the same text.
fn numbers(given: &[Value], all: &[Value]) -> Result<Vec<i64>, String> {
    let mut out = Vec::new();
    for point in given {
        let id = point["id"].as_i64().unwrap_or(0);
        let now = usize::try_from(id - 1).ok().and_then(|at| all.get(at));
        let same = now.is_some_and(|now| {
            now["id"] == point["id"]
                && now["path"] == point["path"]
                && now["line"] == point["line"]
                && now["name"] == point["name"]
        });
        if !same {
            return Err(format!(
                "The point `{}` ({}:{}) is not where it was read: read the points again, with the same folders.",
                point["name"].as_str().unwrap_or(""),
                point["path"].as_str().unwrap_or(""),
                point["line"]
            ));
        }
        out.push(id);
    }
    Ok(out)
}

/// The points a step gives, as their numbers in the order of the files.
fn stepped(step: &Step, given: &[Value], all: &[Value]) -> Result<Vec<i64>, String> {
    use std::collections::BTreeSet;
    let ids: BTreeSet<i64> = numbers(given, all)?.into_iter().collect();
    let other = |file: &str| -> Result<BTreeSet<i64>, String> {
        let text = std::fs::read_to_string(file).map_err(|error| format!("{file}: {error}"))?;
        Ok(numbers(&points(&text, file)?, all)?.into_iter().collect())
    };
    let chosen = |keep: &dyn Fn(&Value) -> bool| -> Vec<i64> {
        all.iter()
            .filter(|point| keep(point))
            .filter_map(|point| point["id"].as_i64())
            .collect()
    };
    Ok(match step {
        Step::Parts => chosen(&|point| point["in"].as_i64().is_some_and(|id| ids.contains(&id))),
        Step::Inside => {
            let around: BTreeSet<i64> = given
                .iter()
                .filter_map(|point| point["in"].as_i64())
                .collect();
            chosen(&|point| point["id"].as_i64().is_some_and(|id| around.contains(&id)))
        }
        Step::Uses => {
            // A file, an import and a text have no name that code mentions.
            let names: BTreeSet<&str> = given
                .iter()
                .filter(|point| !matches!(point["kind"].as_str(), Some("file" | "import" | "note")))
                .filter_map(|point| point["name"].as_str())
                .collect();
            chosen(&|point| {
                point["names"].as_array().is_some_and(|mentioned| {
                    mentioned
                        .iter()
                        .any(|name| name.as_str().is_some_and(|name| names.contains(name)))
                })
            })
        }
        Step::Kind(kind) => chosen(&|point| {
            point["kind"] == kind.as_str()
                && point["id"].as_i64().is_some_and(|id| ids.contains(&id))
        }),
        Step::Or(file) => ids.union(&other(file)?).copied().collect(),
        Step::And(file) => ids.intersection(&other(file)?).copied().collect(),
        Step::Without(file) => ids.difference(&other(file)?).copied().collect(),
    })
}

/// A point as a person reads it: `path:line  Inside.name  kind | line`.
fn shown(point: &Value, all: &[Value]) -> String {
    let mut names = vec![point["name"].as_str().unwrap_or("")];
    let mut up = point["in"].as_i64().unwrap_or(0);
    while let Some(outer) = usize::try_from(up - 1).ok().and_then(|at| all.get(at)) {
        if outer["kind"] == "file" || names.len() > 64 {
            break;
        }
        names.push(outer["name"].as_str().unwrap_or(""));
        up = outer["in"].as_i64().unwrap_or(0);
    }
    names.reverse();
    let mut line = format!(
        "{}:{}  {}  {}",
        point["path"].as_str().unwrap_or(""),
        point["line"],
        names.join("."),
        point["kind"].as_str().unwrap_or("")
    );
    if point["kind"] != "file" {
        line.push_str(" | ");
        line.push_str(point["text"].as_str().unwrap_or(""));
    }
    line
}

/// `axiom find`: 0 when something was found, 1 when nothing was, 2 when the
/// call, a folder or the points handed in could not be read. Without `--in`
/// the folder is the one the command runs in.
pub fn run(args: &[String]) -> u8 {
    let usage = || {
        eprintln!("{FIND_USAGE}");
        2
    };
    let mut places: Vec<String> = Vec::new();
    let mut words: Vec<&str> = Vec::new();
    let mut mode = 0;
    let mut chosen = 0;
    let mut records = false;
    let mut step = None;
    let mut at = 0;
    while at < args.len() {
        let flag = args[at].as_str();
        match flag {
            "--in" | "--kind" | "--or" | "--and" | "--without" => {
                at += 1;
                let Some(value) = args.get(at).filter(|value| !value.is_empty()) else {
                    return usage();
                };
                if flag == "--in" {
                    places.push(value.clone());
                } else {
                    chosen += 1;
                    step = Some(match flag {
                        "--kind" => Step::Kind(value.clone()),
                        "--or" => Step::Or(value.clone()),
                        "--and" => Step::And(value.clone()),
                        _ => Step::Without(value.clone()),
                    });
                }
            }
            "--parts" => (step, chosen) = (Some(Step::Parts), chosen + 1),
            "--inside" => (step, chosen) = (Some(Step::Inside), chosen + 1),
            "--uses" => (step, chosen) = (Some(Step::Uses), chosen + 1),
            "--around" => (mode, chosen) = (1, chosen + 1),
            "--points" => (mode, chosen) = (2, chosen + 1),
            "--export" => (mode, chosen) = (3, chosen + 1),
            "--json" => records = true,
            word if word.starts_with('-') || word.contains(' ') => return usage(),
            word => words.push(word),
        }
        at += 1;
    }
    let fits = match (&step, mode) {
        (Some(_), _) => words.is_empty(),
        (None, 0) => !words.is_empty() && words.len() <= 8,
        (None, 1) => words.len() == 1,
        // Every point is written one way each: for a person or as the export.
        (None, _) => words.is_empty() && !records,
    };
    if chosen > 1 || !fits || words.iter().any(|word| word.len() > 63) {
        return usage();
    }
    if places.is_empty() {
        places.push(".".into());
    }
    let mut opened = Vec::new();
    for place in &places {
        match Folder::open(Path::new(place)) {
            Ok(folder) => opened.push(folder),
            Err(error) => {
                eprintln!("axiom find: {place}: {error}");
                return 2;
            }
        }
    }
    let folders: Vec<(String, &Folder)> = places
        .iter()
        .zip(&opened)
        .map(|(place, folder)| {
            let before = match place.trim_end_matches('/') {
                "." => String::new(),
                "" => "/".to_string(),
                place => format!("{place}/"),
            };
            (before, folder)
        })
        .collect();
    let answer = match step {
        None => found(&folders, mode, &words.join(" "), records),
        Some(step) => {
            let mut handed = String::new();
            io::stdin()
                .lock()
                .read_to_string(&mut handed)
                .map_err(|error| format!("the points could not be read: {error}"))
                .and_then(|_| {
                    let given = points(&handed, "The input")?;
                    let (export, _) = found(&folders, 3, "", false)?;
                    let all = points(&export, "The export")?;
                    let ids = stepped(&step, &given, &all)?;
                    let mut text = String::new();
                    for point in ids
                        .iter()
                        .filter_map(|id| all.get(usize::try_from(id - 1).ok()?))
                    {
                        if records {
                            text.push_str(&point.to_string());
                        } else {
                            text.push_str(&shown(point, &all));
                        }
                        text.push('\n');
                    }
                    if !records {
                        text.push_str(&format!("found {}\n", ids.len()));
                    }
                    Ok((text, !ids.is_empty()))
                })
        }
    };
    match answer {
        Ok((text, any)) => {
            // A reader that stops early, such as `head`, is no fault of the search.
            let _ = io::stdout().lock().write_all(text.as_bytes());
            u8::from(!any)
        }
        Err(reason) => {
            eprintln!("axiom find: {reason}");
            2
        }
    }
}

/// `axiom_find` and `axiom_around`: the words of `name`, read by the rules.
fn find(folder: &Folder, args: &Value, name: &str, mode: i64) -> Value {
    let asked = match word(args, name) {
        Ok(asked) => asked.trim(),
        Err(out) => return out,
    };
    let words: Vec<&str> = asked.split_whitespace().collect();
    if words.is_empty() {
        return refused(format!("`{name}` is empty: hand over what to look for."));
    }
    if words.len() > 8 || words.iter().any(|word| word.len() > 63) {
        return refused(format!(
            "`{name}` takes at most eight words of at most 63 bytes."
        ));
    }
    if mode == 1 && words.len() != 1 {
        return refused("`name` is one name, without a space.");
    }
    match found(&[(String::new(), folder)], mode, &words.join(" "), false) {
        Ok((text, any)) => {
            let mut out = said(if any {
                text
            } else {
                format!("Nothing in the folder is found for `{asked}`.\n{text}")
            });
            out["structuredContent"] = json!({ "found": any });
            out
        }
        Err(reason) => refused(reason),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, path::PathBuf};

    fn folder(name: &str) -> (PathBuf, Folder) {
        let dir =
            std::env::temp_dir().join(format!("axiom-workspace-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("docs")).unwrap();
        fs::write(dir.join("shop.axiom"), "Shop {\n    price = 1\n}\n").unwrap();
        fs::write(dir.join("docs/notes.axiom"), "Notes {\n    Price = 2\n}\n").unwrap();
        fs::write(dir.join("docs/readme.md"), "price\n").unwrap();
        let folder = Folder::open(&dir).unwrap();
        (dir, folder)
    }

    fn ask(folder: &Folder, name: &str, args: Value) -> Value {
        call(folder, name, &args).expect("a folder tool")
    }

    fn told(out: &Value) -> &str {
        out["content"][0]["text"].as_str().unwrap()
    }

    fn failed(out: &Value) -> bool {
        out["isError"] == json!(true)
    }

    #[test]
    fn every_folder_tool_says_what_it_takes_and_whether_it_writes() {
        let tools = tools();
        let names: Vec<&str> = tools.iter().map(|t| t["name"].as_str().unwrap()).collect();
        assert_eq!(
            names,
            [
                "axiom_files",
                "axiom_read",
                "axiom_write",
                "axiom_edit",
                "axiom_find",
                "axiom_around",
                "axiom_search"
            ]
        );
        let (dir, folder) = folder("names");
        for tool in &tools {
            let name = tool["name"].as_str().unwrap();
            assert_eq!(tool["inputSchema"]["type"], "object", "{name}");
            assert_eq!(tool["inputSchema"]["additionalProperties"], false, "{name}");
            let writes = matches!(name, "axiom_write" | "axiom_edit");
            assert_eq!(tool["annotations"]["readOnlyHint"], !writes, "{name}");
            assert_eq!(tool["annotations"]["openWorldHint"], false, "{name}");
            // Every name that is listed is answered.
            assert!(call(&folder, name, &json!({})).is_some(), "{name}");
        }
        assert!(call(&folder, "axiom_check", &json!({})).is_none());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_folder_is_listed_read_and_searched() {
        let (dir, folder) = folder("reads");
        let files = ask(&folder, "axiom_files", json!({}));
        assert_eq!(
            files["structuredContent"]["files"],
            json!(["docs/notes.axiom", "shop.axiom"])
        );
        assert!(told(&files).starts_with("2 files:"));

        let read = ask(&folder, "axiom_read", json!({ "path": "shop.axiom" }));
        assert_eq!(read["content"][1]["text"], "Shop {\n    price = 1\n}\n");
        assert_eq!(read["structuredContent"]["path"], "shop.axiom");
        assert!(read["structuredContent"]["version"].as_str().unwrap().len() > 16);

        for path in [
            "nope.axiom",
            "../shop.axiom",
            "docs/readme.md",
            ".git/config",
            "/etc/hosts",
        ] {
            assert!(
                failed(&ask(&folder, "axiom_read", json!({ "path": path }))),
                "{path}"
            );
        }
        assert!(failed(&ask(&folder, "axiom_read", json!({}))));

        // Whatever its case, in every file of the language and in no other.
        let found = ask(&folder, "axiom_search", json!({ "query": "PRICE" }));
        assert_eq!(
            found["structuredContent"]["places"],
            json!([
                { "path": "docs/notes.axiom", "line": 2, "text": "Price = 2" },
                { "path": "shop.axiom", "line": 2, "text": "price = 1" }
            ])
        );
        assert_eq!(found["structuredContent"]["more"], false);
        let nothing = ask(&folder, "axiom_search", json!({ "query": "absent" }));
        assert!(!failed(&nothing));
        assert_eq!(nothing["structuredContent"]["places"], json!([]));
        assert!(failed(&ask(
            &folder,
            "axiom_search",
            json!({ "query": " " })
        )));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_point_is_found_by_its_name_and_by_what_is_around_it() {
        let (dir, folder) = folder("points");
        // Whatever its case; the file and the block of that name come first.
        let found = ask(&folder, "axiom_find", json!({ "query": "shop" }));
        assert!(!failed(&found));
        assert_eq!(found["structuredContent"]["found"], true);
        let first: Vec<&str> = told(&found).lines().take(2).collect();
        assert!(
            first
                .iter()
                .any(|line| line.starts_with("shop.axiom:1  Shop  ")),
            "{first:?}"
        );
        assert!(told(&found).contains("\nfound "), "{}", told(&found));
        // Every word has to be found.
        let both = ask(&folder, "axiom_find", json!({ "query": "notes price" }));
        assert!(
            told(&both).contains("docs/notes.axiom:2  Notes.Price  "),
            "{}",
            told(&both)
        );
        let nothing = ask(&folder, "axiom_find", json!({ "query": "absent" }));
        assert!(!failed(&nothing));
        assert_eq!(nothing["structuredContent"]["found"], false);

        // Around a name: the point and what is inside it. The name is spelled as declared.
        let around = ask(&folder, "axiom_around", json!({ "name": "Shop" }));
        assert_eq!(around["structuredContent"]["found"], true);
        assert!(
            told(&around).contains("is    shop.axiom:1  Shop  "),
            "{}",
            told(&around)
        );
        assert!(
            told(&around).contains("part  shop.axiom:2  Shop.price  "),
            "{}",
            told(&around)
        );
        let other = ask(&folder, "axiom_around", json!({ "name": "PRICE" }));
        assert_eq!(other["structuredContent"]["found"], false);

        for (tool, args) in [
            ("axiom_find", json!({})),
            ("axiom_find", json!({ "query": " " })),
            ("axiom_find", json!({ "query": "a b c d e f g h i" })),
            ("axiom_around", json!({ "name": "Shop price" })),
        ] {
            assert!(failed(&ask(&folder, tool, args.clone())), "{tool} {args}");
        }

        // The command line reads the same rules; the export is a line for each point.
        let (text, any) = found_in(&folder, 3, "");
        assert!(any);
        assert!(text.lines().count() >= 6, "{text}");
        for line in text.lines() {
            let point: Value = serde_json::from_str(line).unwrap();
            assert!(
                point["id"].as_i64().unwrap() > point["in"].as_i64().unwrap(),
                "{line}"
            );
        }

        // An answer as a line of the export is the point the export holds.
        let all = points(&text, "export").unwrap();
        let (answers, any) = super::found(&[(String::new(), &folder)], 1, "Shop", true).unwrap();
        assert!(any);
        let shop = points(&answers, "answers").unwrap();
        assert!(shop.iter().all(|point| all.contains(point)), "{answers}");
        let block: Vec<Value> = shop.into_iter().filter(|p| p["kind"] == "block").collect();
        assert_eq!(block.len(), 1);

        // A step goes on from points: what is inside, what it is in, who names it.
        let named = |ids: Vec<i64>| -> Vec<String> {
            ids.iter()
                .map(|id| shown(&all[*id as usize - 1], &all))
                .collect()
        };
        let parts = named(stepped(&Step::Parts, &block, &all).unwrap());
        assert_eq!(parts, ["shop.axiom:2  Shop.price  value | price = 1"]);
        let inside = named(stepped(&Step::Inside, &block, &all).unwrap());
        assert_eq!(inside, ["shop.axiom:1  shop  file"]);
        let files = stepped(&Step::Kind("file".into()), &all, &all).unwrap();
        assert_eq!(files.len(), 2);
        assert!(
            stepped(&Step::Kind("block".into()), &block, &all)
                .unwrap()
                .len()
                == 1
        );
        assert!(stepped(&Step::Uses, &block, &all).unwrap().is_empty());

        // A point of other files is refused instead of read as another point.
        let mut moved = block.clone();
        moved[0]["line"] = json!(7);
        assert!(stepped(&Step::Parts, &moved, &all).is_err());
        assert!(points("not a point\n", "input").is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    fn found_in(folder: &Folder, mode: i64, words: &str) -> (String, bool) {
        found(&[(String::new(), folder)], mode, words, false).unwrap()
    }

    #[test]
    fn a_write_needs_the_version_that_was_read() {
        let (dir, folder) = folder("writes");
        let read = ask(&folder, "axiom_read", json!({ "path": "shop.axiom" }));
        let version = read["structuredContent"]["version"]
            .as_str()
            .unwrap()
            .to_string();

        let stored = ask(
            &folder,
            "axiom_write",
            json!({ "path": "shop.axiom", "text": "Shop {\n    price = 3\n}\n", "version": version, "agent": "tester" }),
        );
        assert!(!failed(&stored), "{}", told(&stored));
        assert_eq!(stored["structuredContent"]["made"], false);
        assert_eq!(stored["structuredContent"]["errors"], 0);
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 3\n}\n"
        );

        // The version that was read names a text that is no longer there.
        let stale = ask(
            &folder,
            "axiom_write",
            json!({ "path": "shop.axiom", "text": "Shop {\n    price = 4\n}\n", "version": version }),
        );
        assert!(failed(&stale));
        assert!(
            told(&stale).contains("has changed since"),
            "{}",
            told(&stale)
        );
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 3\n}\n"
        );

        // Someone else writes the file; the next write with the old version is refused too.
        let now = stored["structuredContent"]["version"]
            .as_str()
            .unwrap()
            .to_string();
        fs::write(dir.join("shop.axiom"), "Shop {\n    price = 5\n}\n").unwrap();
        let late = ask(
            &folder,
            "axiom_edit",
            json!({ "path": "shop.axiom", "old": "price = 5", "new": "price = 6", "version": now }),
        );
        assert!(failed(&late));
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 5\n}\n"
        );

        // A text that does not read is not stored.
        let read = ask(&folder, "axiom_read", json!({ "path": "shop.axiom" }));
        let version = read["structuredContent"]["version"].as_str().unwrap();
        let broken = ask(
            &folder,
            "axiom_write",
            json!({ "path": "shop.axiom", "text": "Shop {\n    price = \n", "version": version }),
        );
        assert!(failed(&broken));
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 5\n}\n"
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn one_place_in_a_file_is_changed() {
        let (dir, folder) = folder("edits");
        let changed = ask(
            &folder,
            "axiom_edit",
            json!({ "path": "shop.axiom", "old": "price = 1", "new": "price = 2\n    stock = 7" }),
        );
        assert!(!failed(&changed), "{}", told(&changed));
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 2\n    stock = 7\n}\n"
        );
        let absent = ask(
            &folder,
            "axiom_edit",
            json!({ "path": "shop.axiom", "old": "price = 1", "new": "x" }),
        );
        assert!(failed(&absent) && told(&absent).contains("does not stand"));
        let twice = ask(
            &folder,
            "axiom_edit",
            json!({ "path": "shop.axiom", "old": " = ", "new": " = 1 + " }),
        );
        assert!(
            failed(&twice) && told(&twice).contains("2 times"),
            "{}",
            told(&twice)
        );
        let empty = ask(
            &folder,
            "axiom_edit",
            json!({ "path": "shop.axiom", "old": "", "new": "x" }),
        );
        assert!(failed(&empty));
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 2\n    stock = 7\n}\n"
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_new_file_is_made_and_nothing_is_replaced() {
        let (dir, folder) = folder("makes");
        let made = ask(
            &folder,
            "axiom_write",
            json!({ "path": "parts/deep/bolt.axiom", "text": "Bolt {\n    length = 8\n}\n" }),
        );
        assert!(!failed(&made), "{}", told(&made));
        assert_eq!(made["structuredContent"]["made"], true);
        assert_eq!(
            fs::read_to_string(dir.join("parts/deep/bolt.axiom")).unwrap(),
            "Bolt {\n    length = 8\n}\n"
        );
        let listed = ask(&folder, "axiom_files", json!({}));
        assert_eq!(
            listed["structuredContent"]["files"],
            json!(["docs/notes.axiom", "parts/deep/bolt.axiom", "shop.axiom"])
        );
        // What is there stays as it is.
        let again = ask(
            &folder,
            "axiom_write",
            json!({ "path": "shop.axiom", "text": "Other {\n}\n" }),
        );
        assert!(
            failed(&again) && told(&again).contains("is there already"),
            "{}",
            told(&again)
        );
        assert_eq!(
            fs::read_to_string(dir.join("shop.axiom")).unwrap(),
            "Shop {\n    price = 1\n}\n"
        );
        // Only files of the language, only below the folder, nothing hidden.
        for path in [
            "notes.md",
            "../out.axiom",
            ".hidden/a.axiom",
            "/tmp/a.axiom",
            "docs/.a.axiom",
        ] {
            let refused = ask(
                &folder,
                "axiom_write",
                json!({ "path": path, "text": "A {\n}\n" }),
            );
            assert!(failed(&refused), "{path}");
        }
        assert!(!dir.join("notes.md").exists());
        // A version for a file that is not there makes nothing.
        let missing = ask(
            &folder,
            "axiom_write",
            json!({ "path": "new.axiom", "text": "A {\n}\n", "version": "0000000000000000-0" }),
        );
        assert!(failed(&missing) && told(&missing).contains("Leave `version` out"));
        assert!(!dir.join("new.axiom").exists());
        fs::remove_dir_all(dir).unwrap();
    }
}
