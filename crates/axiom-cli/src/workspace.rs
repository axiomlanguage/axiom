//! The folder tools of `axiom mcp --folder <folder>`: the Axiom files of one
//! folder for a model that works in it the way it works in a checkout. It
//! lists them, reads one, writes one whole or changes one place in it, makes
//! a new one and searches all of them.
//!
//! Every tool goes through [`Folder`], the file side of `axiom serve`, so the
//! same rules hold as in the editor: only `.axiom`, `.ax` and `.nao` files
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
use axiom_core::settings::FILES;
use serde_json::{json, Value};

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
    in all of them. Read a file before you change it and hand its version back: a write is \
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
            "description": "Lists every Axiom file (`.axiom`, `.ax`, `.nao`) below the folder this server works in, with its path. Hidden names and build folders are left out.",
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
