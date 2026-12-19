//! What happens in the folder `axiom serve` serves, for the people who look
//! at it (docs/sketch/38-activity.axiom): which files changed, where, and
//! which agents say they are at work, on what.
//!
//! Two things are kept apart, because only one of them is known:
//!
//! - A change is seen: the folder is looked at, and a file whose text is
//!   another one than at the last look is a change, with the lines it
//!   touched. Nothing here knows who wrote it.
//! - What an agent does is said: an agent tells the editor its name, whom it
//!   works for, what it is doing and the file it is on. Nothing checks it.
//!
//! A change names the agents that said they were on that file around that
//! time. That is a hint, and the page shows it as one.
//!
//! This module holds the state and decides; it reads no file and no clock.
//! `serve.rs` looks at the folder and hands in what it finds.
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet, VecDeque};

/// The changes that are kept; older ones are forgotten.
const KEPT: usize = 200;
/// The agents that are listed at once.
const AGENTS: usize = 64;
/// An agent that said nothing for this long is no longer listed.
const QUIET_MS: u64 = 10 * 60 * 1000;
/// An agent that spoke within this time of a change, about that file, is named with it.
const NEAR_MS: u64 = 2 * 60 * 1000;

/// When a file was last written and how long it is: what a look compares
/// before it reads the file.
pub(crate) type Stamp = (u64, u64);

struct Seen {
    stamp: Stamp,
    version: String,
    /// One number per line: enough to say where two texts differ.
    lines: Vec<u64>,
}

struct Agent {
    id: String,
    name: String,
    owner: String,
    doing: String,
    on: Option<String>,
    line: Option<u64>,
    /// Since when it does what it says now.
    since: u64,
    heard: u64,
}

struct Change {
    seq: u64,
    path: String,
    kind: &'static str,
    at: u64,
    /// `disk`: found when the folder was looked at. `editor`: saved from a
    /// page of the editor. `agent`: written through the editor by an agent
    /// that named itself.
    via: &'static str,
    by: Vec<String>,
    version: String,
    first: usize,
    last: usize,
    added: usize,
    removed: usize,
}

pub(crate) struct Activity {
    /// Names this run: a page that knows another one starts over.
    run: u64,
    seq: u64,
    /// The folder was looked at once: what was there then is no change.
    looked: bool,
    seen: HashMap<String, Seen>,
    changes: VecDeque<Change>,
    agents: Vec<Agent>,
}

fn hash(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    hash
}

/// FNV-1a: a version for optimistic concurrency, not a security hash.
pub(crate) fn version(text: &str) -> String {
    format!("{:016x}-{}", hash(text.as_bytes()), text.len())
}

fn lines(text: &str) -> Vec<u64> {
    text.lines().map(|line| hash(line.as_bytes())).collect()
}

/// Where two texts differ, as one block: the first and the last line of it in
/// the new text (counted from 1), the lines it added and the lines it took
/// out. What both texts start and end with is left out; two changes far apart
/// are one block that holds what is between them.
fn block(old: &[u64], new: &[u64]) -> (usize, usize, usize, usize) {
    let start = old.iter().zip(new).take_while(|(a, b)| a == b).count();
    let end = old[start..]
        .iter()
        .rev()
        .zip(new[start..].iter().rev())
        .take_while(|(a, b)| a == b)
        .count();
    let (removed, added) = (old.len() - start - end, new.len() - start - end);
    let first = (start + 1).min(new.len().max(1));
    (first, (start + added).max(first), added, removed)
}

/// One short text of a statement: no line break, nothing unseen, not too long.
fn word(body: &Value, name: &str, max: usize) -> Result<Option<String>, String> {
    match &body[name] {
        Value::Null => Ok(None),
        Value::String(text) => {
            let text: String = text
                .chars()
                .map(|c| if c.is_control() { ' ' } else { c })
                .collect();
            let text = text.trim();
            if text.chars().count() > max {
                return Err(format!("{name} is longer than {max} characters"));
            }
            Ok(Some(text.to_string()))
        }
        _ => Err(format!("{name} must be a text")),
    }
}

/// The name an agent is known by: letters, digits, `.`, `_` and `-`.
pub(crate) fn agent_id(id: &str) -> bool {
    crate::commands::agent_id(id.to_owned())
}

impl Activity {
    pub(crate) fn new(run: u64) -> Self {
        Self {
            run,
            seq: 0,
            looked: false,
            seen: HashMap::new(),
            changes: VecDeque::new(),
            agents: Vec::new(),
        }
    }

    pub(crate) fn stamp(&self, path: &str) -> Option<Stamp> {
        self.seen.get(path).map(|seen| seen.stamp)
    }

    fn push(&mut self, mut change: Change) {
        self.seq += 1;
        change.seq = self.seq;
        self.changes.push_back(change);
        while self.changes.len() > KEPT {
            self.changes.pop_front();
        }
    }

    /// The agents that said they were on `path` around `at`.
    fn near(&self, path: &str, at: u64) -> Vec<String> {
        self.agents
            .iter()
            .filter(|a| a.on.as_deref() == Some(path) && a.heard.abs_diff(at) <= NEAR_MS)
            .map(|a| a.name.clone())
            .collect()
    }

    /// A file as it is now. `via` says how that is known; `agent` is the one
    /// that wrote it through the editor and named itself.
    pub(crate) fn file(
        &mut self,
        path: &str,
        stamp: Stamp,
        text: &str,
        at: u64,
        via: &'static str,
        agent: Option<&str>,
    ) {
        let (version, now) = (version(text), lines(text));
        let found = match self.seen.get(path) {
            Some(old) if old.version == version => None,
            Some(old) => Some(("changed", block(&old.lines, &now))),
            // A file the folder did not have at the last look. One that is
            // written through the editor was there, only not looked at yet.
            None if via == "disk" => Some(("new", (1, now.len().max(1), now.len(), 0))),
            None => Some(("changed", (1, 1, 0, 0))),
        };
        if let (Some((kind, (first, last, added, removed))), true) = (found, self.looked) {
            let said = agent.and_then(|id| self.agents.iter().find(|a| a.id == id));
            let (via, by) = match said {
                Some(agent) => ("agent", vec![agent.name.clone()]),
                // What was found on disk has no writer: the agents that said
                // they were on the file are a hint. A page of the editor is a person.
                None if via == "disk" => (via, self.near(path, at)),
                None => (via, Vec::new()),
            };
            self.push(Change {
                seq: 0,
                path: path.to_string(),
                kind,
                at,
                via,
                by,
                version: version.clone(),
                first,
                last,
                added,
                removed,
            });
        }
        self.seen.insert(
            path.to_string(),
            Seen {
                stamp,
                version,
                lines: now,
            },
        );
    }

    /// The end of a look: `present` is every file that was found. A file that
    /// was there before and is not any more is gone.
    pub(crate) fn looked(&mut self, present: &HashSet<String>, at: u64) {
        let mut gone: Vec<String> = self
            .seen
            .keys()
            .filter(|path| !present.contains(*path))
            .cloned()
            .collect();
        gone.sort();
        for path in gone {
            let old = self.seen.remove(&path).expect("a seen file");
            if self.looked {
                let by = self.near(&path, at);
                self.push(Change {
                    seq: 0,
                    path,
                    kind: "gone",
                    at,
                    via: "disk",
                    by,
                    version: String::new(),
                    first: 1,
                    last: 1,
                    added: 0,
                    removed: old.lines.len(),
                });
            }
        }
        self.looked = true;
    }

    /// An agent says what it does. `on` is the file it names, already held
    /// against the folder. A text that is left out keeps what was said before.
    pub(crate) fn say(
        &mut self,
        id: &str,
        body: &Value,
        on: Option<Option<String>>,
        now: u64,
    ) -> Result<(), String> {
        if !agent_id(id) {
            return Err("id must be 1 to 64 letters, digits, '.', '_' or '-'".into());
        }
        if !body.is_object() {
            return Err("expected JSON {name, for, doing, on, line}".into());
        }
        let (name, owner, doing) = (
            word(body, "name", 80)?,
            word(body, "for", 80)?,
            word(body, "doing", 280)?,
        );
        let line = match &body["line"] {
            Value::Null => None,
            value => Some(
                value
                    .as_u64()
                    .filter(|n| *n >= 1)
                    .ok_or("line must be a number from 1")?,
            ),
        };
        self.forget(now);
        let at = match self.agents.iter().position(|a| a.id == id) {
            Some(at) => at,
            None if self.agents.len() >= AGENTS => {
                return Err("too many agents are listed; one has to leave first".into());
            }
            None => {
                self.agents.push(Agent {
                    id: id.to_string(),
                    name: id.to_string(),
                    owner: String::new(),
                    doing: String::new(),
                    on: None,
                    line: None,
                    since: now,
                    heard: now,
                });
                self.agents.len() - 1
            }
        };
        let agent = &mut self.agents[at];
        if let Some(name) = name.filter(|n| !n.is_empty()) {
            agent.name = name;
        }
        if let Some(owner) = owner {
            agent.owner = owner;
        }
        if let Some(doing) = doing {
            if doing != agent.doing {
                agent.since = now;
            }
            agent.doing = doing;
        }
        if let Some(on) = on {
            // Another file: the line said before was a line of the old one.
            if on != agent.on {
                agent.line = None;
            }
            agent.on = on;
        }
        if line.is_some() {
            agent.line = line;
        }
        agent.heard = now;
        Ok(())
    }

    /// An agent says it is done.
    pub(crate) fn leave(&mut self, id: &str) -> bool {
        let before = self.agents.len();
        self.agents.retain(|a| a.id != id);
        self.agents.len() != before
    }

    fn forget(&mut self, now: u64) {
        self.agents
            .retain(|a| now.saturating_sub(a.heard) <= QUIET_MS);
    }

    /// What a page is told: the agents that are listed and every change after
    /// the one numbered `after`.
    pub(crate) fn report(&mut self, after: u64, now: u64) -> Value {
        self.forget(now);
        let agents: Vec<Value> = self
            .agents
            .iter()
            .map(|a| {
                json!({
                    "id": a.id, "name": a.name, "for": a.owner, "doing": a.doing,
                    "on": a.on, "line": a.line, "since": a.since, "heard": a.heard,
                })
            })
            .collect();
        let changes: Vec<Value> = self
            .changes
            .iter()
            .filter(|c| c.seq > after)
            .map(|c| {
                json!({
                    "seq": c.seq, "path": c.path, "kind": c.kind, "at": c.at, "via": c.via,
                    "by": c.by, "version": c.version, "first": c.first, "last": c.last,
                    "added": c.added, "removed": c.removed,
                })
            })
            .collect();
        json!({ "run": self.run, "now": now, "seq": self.seq, "agents": agents, "changes": changes })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn looked(activity: &mut Activity, files: &[&str], at: u64) {
        let present = files.iter().map(|f| f.to_string()).collect();
        activity.looked(&present, at);
    }

    fn changes(activity: &mut Activity, after: u64) -> Vec<Value> {
        activity.report(after, 0)["changes"]
            .as_array()
            .cloned()
            .unwrap()
    }

    #[test]
    fn two_texts_differ_in_one_block() {
        let of = |text: &str| lines(text);
        let block = |old: &str, new: &str| block(&of(old), &of(new));
        assert_eq!(block("a\nb\nc\n", "a\nx\ny\nc\n"), (2, 3, 2, 1));
        assert_eq!(block("a\nb\nc\n", "a\nc\n"), (2, 2, 0, 1));
        assert_eq!(block("a\n", "a\nb\nc\n"), (2, 3, 2, 0));
        assert_eq!(block("a\nb\n", "x\nb\n"), (1, 1, 1, 1));
        assert_eq!(block("", "a\n"), (1, 1, 1, 0));
        assert_eq!(block("a\n", ""), (1, 1, 0, 1));
        // The same line twice is not counted as kept on both sides.
        assert_eq!(block("a\na\n", "a\na\na\n"), (3, 3, 1, 0));
    }

    #[test]
    fn what_is_there_at_the_first_look_is_no_change() {
        let mut activity = Activity::new(7);
        activity.file("a.axiom", (1, 2), "A\n", 100, "disk", None);
        looked(&mut activity, &["a.axiom"], 100);
        assert!(changes(&mut activity, 0).is_empty());

        // The same text with a new stamp is no change; another text is one.
        activity.file("a.axiom", (2, 2), "A\n", 200, "disk", None);
        activity.file("a.axiom", (3, 4), "A\nB\n", 300, "disk", None);
        activity.file("b.axiom", (3, 2), "B\n", 300, "disk", None);
        looked(&mut activity, &["a.axiom", "b.axiom"], 300);
        assert_eq!(activity.stamp("a.axiom"), Some((3, 4)));
        let found = changes(&mut activity, 0);
        let said: Vec<_> = found
            .iter()
            .map(|c| (c["path"].as_str().unwrap(), c["kind"].as_str().unwrap()))
            .collect();
        assert_eq!(said, [("a.axiom", "changed"), ("b.axiom", "new")]);
        assert_eq!(
            (&found[0]["first"], &found[0]["added"], &found[0]["removed"]),
            (&json!(2), &json!(1), &json!(0))
        );

        looked(&mut activity, &["b.axiom"], 400);
        let found = changes(&mut activity, 2);
        assert_eq!(found.len(), 1);
        assert_eq!(
            (&found[0]["path"], &found[0]["kind"], &found[0]["removed"]),
            (&json!("a.axiom"), &json!("gone"), &json!(2))
        );
        assert_eq!(activity.report(0, 0)["run"], json!(7));
    }

    #[test]
    fn an_agent_says_what_it_does_and_is_named_with_a_change_near_it() {
        let mut activity = Activity::new(1);
        activity.file("work.axiom", (1, 2), "A\n", 0, "disk", None);
        looked(&mut activity, &["work.axiom"], 0);
        let on = |path: &str| Some(Some(path.to_string()));
        activity
            .say(
                "echo",
                &json!({ "name": "Echo", "for": "Sam", "doing": "Embeds:\ntests", "line": 3 }),
                on("work.axiom"),
                1_000,
            )
            .unwrap();
        // A second word keeps what was not said again and renews the time.
        activity.say("echo", &json!({}), None, 5_000).unwrap();
        let report = activity.report(0, 6_000);
        let agent = &report["agents"][0];
        assert_eq!(
            (&agent["name"], &agent["for"], &agent["doing"], &agent["on"]),
            (
                &json!("Echo"),
                &json!("Sam"),
                &json!("Embeds: tests"),
                &json!("work.axiom")
            )
        );
        assert_eq!(
            (&agent["line"], &agent["since"], &agent["heard"]),
            (&json!(3), &json!(1_000), &json!(5_000))
        );

        activity.file("work.axiom", (2, 4), "A\nB\n", 6_000, "disk", None);
        activity.file(
            "work.axiom",
            (0, 0),
            "A\nB\nC\n",
            7_000,
            "editor",
            Some("echo"),
        );
        activity.file("work.axiom", (0, 0), "A\nB\n", 8_000, "editor", None);
        // Long after its last word the agent is no longer named.
        activity.file(
            "work.axiom",
            (3, 2),
            "A\n",
            5_000 + NEAR_MS + 1,
            "disk",
            None,
        );
        let found = changes(&mut activity, 0);
        let said: Vec<_> = found
            .iter()
            .map(|c| (c["via"].as_str().unwrap(), c["by"].to_string()))
            .collect();
        assert_eq!(
            said,
            [
                ("disk", "[\"Echo\"]".to_string()),
                ("agent", "[\"Echo\"]".to_string()),
                ("editor", "[]".to_string()),
                ("disk", "[]".to_string()),
            ]
        );

        // Another file: the line of the old one is dropped. Then it leaves.
        activity
            .say("echo", &json!({}), on("roadmap.axiom"), 9_000)
            .unwrap();
        assert_eq!(activity.report(0, 9_000)["agents"][0]["line"], Value::Null);
        assert!(activity.leave("echo") && !activity.leave("echo"));
        assert!(activity.report(0, 9_000)["agents"]
            .as_array()
            .unwrap()
            .is_empty());
    }

    #[test]
    fn a_statement_is_bounded_and_a_quiet_agent_is_forgotten() {
        let mut activity = Activity::new(1);
        for (id, body) in [
            ("", json!({})),
            ("a b", json!({})),
            ("a/b", json!({})),
            ("a", json!([])),
            ("a", json!({ "doing": 1 })),
            ("a", json!({ "doing": "x".repeat(281) })),
            ("a", json!({ "line": 0 })),
            ("a", json!({ "line": "3" })),
        ] {
            assert!(activity.say(id, &body, None, 0).is_err(), "{id} {body}");
        }
        assert!(activity.report(0, 0)["agents"]
            .as_array()
            .unwrap()
            .is_empty());
        for n in 0..AGENTS {
            activity.say(&format!("a{n}"), &json!({}), None, 0).unwrap();
        }
        assert!(activity.say("one-more", &json!({}), None, 1).is_err());
        // An agent that is listed may still speak.
        activity
            .say("a0", &json!({ "doing": "still here" }), None, QUIET_MS)
            .unwrap();
        // The others said nothing for too long: they are gone, and there is room again.
        activity
            .say("one-more", &json!({}), None, QUIET_MS + 1)
            .unwrap();
        let report = activity.report(0, QUIET_MS + 1);
        let ids: Vec<_> = report["agents"]
            .as_array()
            .unwrap()
            .iter()
            .map(|a| a["id"].as_str().unwrap())
            .collect();
        assert_eq!(ids, ["a0", "one-more"]);
    }

    #[test]
    fn only_the_last_changes_are_kept() {
        let mut activity = Activity::new(1);
        looked(&mut activity, &[], 0);
        for n in 0..KEPT + 5 {
            activity.file(
                "a.axiom",
                (n as u64, 1),
                &format!("{n}\n"),
                n as u64,
                "disk",
                None,
            );
        }
        let found = changes(&mut activity, 0);
        assert_eq!(found.len(), KEPT);
        assert_eq!(found[0]["seq"], json!(6));
        assert_eq!(changes(&mut activity, (KEPT + 4) as u64).len(), 1);
    }
}
