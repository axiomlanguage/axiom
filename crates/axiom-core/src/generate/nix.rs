//! `axiom gen --to nix`: one instance as a NixOS module.
//!
//! Map values to Nix attribute sets, lists and scalars. The model defines
//! NixOS option names such as `networking` and `users.users`.
//!
//! - an instance is an attribute set: the values it writes, then the values
//!   its set gives the fields it leaves out, then the instances written in it,
//!   each under its name; a field its set gives no value is not written, so
//!   the module that declares the option keeps its own default;
//! - a name is an attribute: `snake_case` becomes `camelCase`, as NixOS names
//!   its options, and a name in quotes stays as it is written; a dot separates
//!   attributes (`"example.rebuild"`), and the same set written twice is one;
//! - a set with a field `under` puts its instances there, counted from the top
//!   of the module, under their own names (`User sam` is `users.users.sam`);
//!   `under` itself is not written;
//! - a text is a Nix string; a text in three quotes is a block of lines, each
//!   ending in a newline, as Nix's `''` writes it; a number, `true`, `false`
//!   and `null` are themselves; a member or another name is its name as a
//!   text; `[a, b]` is a list; `Key(name: "a")` is an attribute set;
//! - a field whose set is `Nix` holds a Nix expression (`pkgs.bash`,
//!   `lib.mkDefault "node-a"`), written as it stands and checked by nobody but
//!   Nix.
//!
//! What cannot be written is noted and left out, never guessed: a pointer, a
//! value that is no text, number, name or list, a set declared inside the
//! instance, an attribute given twice.
use super::{lower::file_name, Generated, Note};
use crate::analysis::Analysis;
use crate::model::{Declaration, DocumentModel, Token};
use crate::nix_writer as target;
use crate::parser::instance_kind;
use crate::render::text_of;
use std::{cell::RefCell, collections::HashMap};

/// Maximum nesting for instances, attribute paths and field values.
const DEPTH: usize = 64;

/// A Nix value as it is built, before it is printed.
#[derive(Clone, Debug)]
enum Value {
    /// Written as it stands: a number, a string, an expression.
    Raw(String),
    Quoted(String),
    Block(String),
    List(Vec<Value>),
    /// Attributes in the order they were first given.
    Set(Vec<(String, Value)>),
}

/// The instance `name` of the file `doc` (a dotted path inside the file, such
/// as `node_a.nixos`), or the only instance at its top, as a NixOS module.
pub(super) fn generate(
    analysis: &Analysis,
    doc: &DocumentModel,
    name: Option<&str>,
) -> Result<Generated, String> {
    let file = file_name(&doc.source.uri);
    let root = pick(doc, name, &file)?;
    let mut writer = Writer {
        analysis,
        notes: vec![],
        placed: vec![],
    };
    let (mut body, _) = writer.instance(root, 0);
    // What a set puts `under` attributes of its own, from the top of the module.
    for (path, value, at) in std::mem::take(&mut writer.placed) {
        if let Err(why) = insert(&mut body, &path, value) {
            writer.note(&at, why);
        }
    }
    let mut input = Input::default();
    input.index("", &body);
    if !target::module_text(
        file,
        root.path.join("."),
        input.nodes.len() as i64,
        &mut Effects,
        &input,
    ) {
        return Err("Cannot render the Nix value tree".into());
    }
    let text = input.finish();
    let mut notes = writer.notes;
    notes.sort_by(|a, b| (a.start, a.end, &a.message).cmp(&(b.start, b.end, &b.message)));
    notes.dedup();
    Ok(Generated {
        language: "nix".into(),
        text,
        notes,
    })
}

fn pick<'a>(
    doc: &'a DocumentModel,
    name: Option<&str>,
    file: &str,
) -> Result<&'a Declaration, String> {
    let found: Vec<_> = doc
        .declarations
        .iter()
        .filter(|d| {
            instance_kind(&d.kind)
                && match name {
                    None => d.scope.is_empty(),
                    Some(path) => d.path.iter().map(String::as_str).eq(path.split('.')),
                }
        })
        .collect();
    let issue = target::instance_issue(
        file.into(),
        name.unwrap_or_default().into(),
        name.is_some(),
        found.iter().map(|d| d.name.clone()).collect(),
    );
    if issue.is_empty() {
        Ok(found[0])
    } else {
        Err(issue.concat())
    }
}

struct Writer<'a> {
    analysis: &'a Analysis,
    notes: Vec<Note>,
    /// Instances whose set says `under` which attributes they go: the
    /// whole path from the top of the module, and where they were written.
    placed: Vec<(Vec<String>, Value, Declaration)>,
}

/// The field a set says under which attributes its instances go with.
const UNDER: &str = "under";

fn field_tokens(d: &Declaration) -> Vec<&Token> {
    d.value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline")
        .collect()
}

impl<'a> Writer<'a> {
    fn note(&mut self, at: &Declaration, message: String) {
        self.notes.push(Note {
            start: at.start,
            end: at.end,
            message,
        });
    }

    fn instance(&mut self, d: &Declaration, depth: usize) -> (Value, Option<String>) {
        use target::FieldForm::*;
        let mut out = Value::Set(vec![]);
        let parts = self.analysis.in_block(d);
        let mut fields: Vec<_> = parts
            .iter()
            .copied()
            .filter(|p| p.kind == "value")
            .collect();
        let split = fields.len();
        if let Some(set) = self.analysis.set_of(d) {
            fields.extend(
                self.analysis
                    .in_block(&set)
                    .into_iter()
                    .filter(|f| f.kind == "value"),
            );
        }

        // Intern original spellings, before camel case or path expansion.
        let mut names = HashMap::from([(UNDER, 0)]);
        let facts = fields
            .iter()
            .map(|f| {
                let next = names.len() as i64;
                let form = match &f.annotation {
                    None => InheritForm,
                    Some(a) if a.iter().any(|t| t.kind == "id" && t.text == "Nix") => {
                        ExpressionForm
                    }
                    Some(_) => LiteralForm,
                };
                target::FieldInput {
                    symbol: *names.entry(f.name.as_str()).or_insert(next),
                    assigned: f.value.is_some(),
                    form,
                }
            })
            .collect();
        let plan = target::field_plan(facts, split as i64);
        if !plan.valid {
            self.note(d, format!("{} has too many fields", d.name));
            return (out, None);
        }
        let under = usize::try_from(plan.placement).ok().and_then(|i| {
            match field_tokens(fields[i]).as_slice() {
                [t] => text_of(t),
                _ => None,
            }
        });
        if depth >= DEPTH {
            self.note(
                d,
                format!("{} nests too deep; what is inside it is left out", d.name),
            );
            return (out, under);
        }
        for choice in plan.choices {
            let i = choice.source as usize;
            let field = fields[i];
            if let Some(value) = self.field(field, choice.raw) {
                self.put(&mut out, if i < split { field } else { d }, field, value);
            }
        }
        // The instances written in it, each under its name.
        for part in parts {
            if instance_kind(&part.kind) {
                // An instance comes before what it places of its own.
                let first = self.placed.len();
                let (value, placement) = self.instance(part, depth + 1);
                match placement {
                    Some(under) => {
                        let mut path: Vec<String> = under
                            .split('.')
                            .filter(|s| !s.is_empty())
                            .map(str::to_string)
                            .collect();
                        path.extend(self.path_of(part));
                        self.placed.insert(first, (path, value, part.clone()));
                    }
                    None => self.put(&mut out, part, part, value),
                }
            } else if part.kind == "set" {
                self.note(
                    part,
                    format!(
                        "{} is a set declared inside {}, not a value of it; write it as an instance (`Settings {} {{ … }}`) to have it generated",
                        part.name, d.name, part.name
                    ),
                );
            }
        }
        (out, under)
    }

    fn field(&mut self, d: &Declaration, raw: bool) -> Option<Value> {
        let tokens = field_tokens(d);
        if tokens.is_empty() {
            return None;
        }
        match value(&tokens, raw) {
            Ok(v) => Some(v),
            Err(why) => {
                self.note(d, format!("{} is not generated: {why}", d.name));
                None
            }
        }
    }

    /// The attributes the name of `d` stands for. A name in quotes is kept as
    /// it is written; any other is turned to `camelCase` part by part. A dot
    /// separates attributes in both.
    fn path_of(&self, d: &Declaration) -> Vec<String> {
        let quoted = self.analysis.model(&d.uri).is_some_and(|m| {
            let pos = m.tokens.partition_point(|t| t.start < d.start);
            m.tokens
                .get(pos)
                .is_some_and(|t| t.start == d.start && t.kind == "string")
        });
        if quoted {
            d.name.split('.').map(str::to_string).collect()
        } else {
            attribute_path(&d.name)
        }
    }

    /// Puts `value` at the attribute path the name of `named` stands for.
    fn put(&mut self, out: &mut Value, at: &Declaration, named: &Declaration, value: Value) {
        let path = self.path_of(named);
        if let Err(why) = insert(out, &path, value) {
            self.note(at, why);
        }
    }
}

/// The attributes a name stands for: a dot separates them, and each
/// `snake_case` part is written `camelCase`.
fn attribute_path(name: &str) -> Vec<String> {
    name.split('.').map(camel).collect()
}

// Borrow the resolved tree in preorder. Each end is the first index
// after a subtree, so skipping a nested sibling takes constant time.
struct Node<'a> {
    key: &'a str,
    value: &'a Value,
    end: usize,
}

#[derive(Default)]
struct Input<'a> {
    nodes: Vec<Node<'a>>,
    output: RefCell<Vec<u8>>,
}

struct Effects;
impl target::Storage for Effects {}
impl target::Terminal for Effects {}

impl<'a> Input<'a> {
    fn index(&mut self, key: &'a str, value: &'a Value) {
        let i = self.nodes.len();
        self.nodes.push(Node { key, value, end: 0 });
        match value {
            Value::List(items) => items.iter().for_each(|v| self.index("", v)),
            Value::Set(entries) => entries.iter().for_each(|(k, v)| self.index(k, v)),
            _ => {}
        }
        self.nodes[i].end = self.nodes.len();
    }

    fn finish(self) -> String {
        String::from_utf8(self.output.into_inner()).expect("Nix writer preserves UTF-8")
    }
}

impl target::Open for Input<'_> {
    fn nix_kind<E: target::Storage>(&self, i: i64, _: &mut E) -> i64 {
        match self.nodes[i as usize].value {
            Value::Raw(_) => 0,
            Value::Quoted(_) => 1,
            Value::Block(_) => 2,
            Value::List(_) => 3,
            Value::Set(_) => 4,
        }
    }

    fn nix_after<E: target::Storage>(&self, i: i64, _: &mut E) -> i64 {
        self.nodes[i as usize].end as i64
    }

    fn nix_at<E: target::Storage>(&self, i: i64, key: bool, p: i64, _: &mut E) -> i64 {
        let node = &self.nodes[i as usize];
        let text = match (key, node.value) {
            (true, _) => node.key,
            (_, Value::Raw(s) | Value::Quoted(s) | Value::Block(s)) => s,
            _ => return -1,
        };
        text.as_bytes()
            .get(p as usize)
            .map_or(-1, |&c| i64::from(c))
    }

    fn nix_byte<E: target::Terminal>(&self, c: i64, _: &mut E) -> i64 {
        self.output.borrow_mut().push(c as u8);
        0
    }

    fn nix_text<E: target::Terminal>(&self, text: String, _: &mut E) -> i64 {
        self.output.borrow_mut().extend_from_slice(text.as_bytes());
        0
    }
}

fn spell(part: &str, quoted: bool) -> String {
    let empty = Value::Set(vec![]);
    let mut input = Input::default();
    input.index(part, &empty);
    if quoted {
        target::attribute(0, &mut Effects, &input);
    } else {
        target::camel(0, &mut Effects, &input);
    }
    input.finish()
}

fn camel(part: &str) -> String {
    spell(part, false)
}

#[cfg(test)]
fn key(name: &str) -> String {
    spell(name, true)
}

fn insert(out: &mut Value, path: &[String], value: Value) -> Result<(), String> {
    insert_at(out, &[], path, value)
}

/// `above`: the attributes `out` stands under, for a message.
fn insert_at(
    out: &mut Value,
    above: &[String],
    path: &[String],
    value: Value,
) -> Result<(), String> {
    if above.len() + path.len() > DEPTH {
        return Err("the attribute path nests too deep".into());
    }
    let twice = || format!("{} is given twice", [above, path].concat().join("."));
    let deeper = |first: &String| [above, std::slice::from_ref(first)].concat();
    let Value::Set(entries) = out else {
        return Err("a value is given where an attribute set already stands".into());
    };
    let Some((first, rest)) = path.split_first() else {
        return Err("a name without an attribute".into());
    };
    let existing = entries.iter_mut().find(|(k, _)| k == first);
    match (existing, rest.is_empty()) {
        (None, true) => entries.push((first.clone(), value)),
        (None, false) => {
            let mut inner = Value::Set(vec![]);
            insert_at(&mut inner, &deeper(first), rest, value)?;
            entries.push((first.clone(), inner));
        }
        (Some((_, Value::Set(_))), false) => {
            let (_, slot) = entries.iter_mut().find(|(k, _)| k == first).expect("found");
            insert_at(slot, &deeper(first), rest, value)?;
        }
        (Some((_, slot @ Value::Set(_))), true) => {
            // Two sets under one name are one: their attributes are joined.
            let Value::Set(more) = value else {
                return Err(twice());
            };
            for (k, v) in more {
                insert_at(slot, &deeper(first), &[k], v)?;
            }
        }
        (Some(_), _) => return Err(twice()),
    }
    Ok(())
}

/// Axiom supplies a checked postfix plan. The adapter decodes host
/// strings and packs owned values in the existing declaration tree.
fn value(tokens: &[&Token], raw: bool) -> Result<Value, String> {
    use target::ValueForm::*;
    let input = tokens
        .iter()
        .map(|t| {
            let decoded = text_of(t);
            target::ValueToken {
                kind: t.kind.clone(),
                spelling: t.text.clone(),
                word: t.text.chars().all(|c| c.is_alphanumeric() || c == '_'),
                readable: decoded.is_some(),
                decoded: decoded.unwrap_or_default(),
            }
        })
        .collect();
    let plan = target::value_plan(input, raw);
    if !plan.issue.is_empty() {
        return Err(plan.issue);
    }
    let mut stack: Vec<(String, Value)> = Vec::new();
    for step in plan.steps {
        let item = match step.form {
            RawValue => Value::Raw(step.body),
            QuotedValue => Value::Quoted(step.body),
            BlockValue => Value::Block(step.body),
            ListValue | SetValue => {
                let count = usize::try_from(step.size).map_err(|_| "invalid Nix value plan")?;
                let start = stack
                    .len()
                    .checked_sub(count)
                    .ok_or("invalid Nix value plan")?;
                let children = stack.split_off(start).into_iter();
                if step.form == ListValue {
                    Value::List(children.map(|(_, v)| v).collect())
                } else {
                    Value::Set(children.map(|(k, v)| (camel(&k), v)).collect())
                }
            }
        };
        stack.push((step.key, item));
    }
    if stack.len() != 1 {
        return Err("invalid Nix value plan".into());
    }
    Ok(stack.remove(0).1)
}

#[cfg(test)]
mod tests {
    use super::super::generate_named;
    use crate::analysis::analyze;
    use crate::model::Source;

    const URI: &str = "file:///gen/host.axiom";

    fn nix(text: &str, name: Option<&str>) -> super::Generated {
        let analysis = analyze(vec![Source {
            uri: URI.into(),
            text: text.into(),
            group: None,
        }]);
        generate_named(&analysis, URI, "nix", name).expect("generated")
    }

    const HOST: &str = r#"Nix
Settings
Key
User {
    under: Text = "users.users"
    uid: Natural
    extra_groups: List(Text)
    is_normal_user: Bool = true
    shell: Nix
}
NixOS {
    imports: List(Nix)
    host_name: Text
    packages: List(Nix)
}
Group {
    under: Text = "users.groups"
    gid: Natural
}
Host {
    hostname: Text
}
Host pc {
    hostname = "node-a"
    NixOS nixos {
        imports = ["./hardware.nix", "../../modules/base.nix"]
        packages = ["pkgs.tmux", "pkgs.jq"]
        Settings networking {
            host_name = "node-a"
            extra = """
            search_domains_append="tail.ts.net"
            path=${x}
            """
        }
        User sam {
            uid = 1001
            extra_groups = ["kvm"]
            shell = "pkgs.zsh"
            Group sam {
                gid = 1001
            }
        }
        Settings "example.rebuild" {
            target: Nix = "lib.mkDefault \"node-a\""
            source = "systems-config"
        }
        Settings "example.rebuild" {
            enable = true
        }
        Settings "boot.loader.systemd-boot" {
            configuration_limit = 10
            "keep_this" = true
            keys = [Key(name: "a", public_key: "b")]
            label = "a \"b\" ${c}"
        }
    }
}
"#;

    #[test]
    fn an_instance_is_an_attribute_set_and_its_names_are_camel_case() {
        let made = nix(HOST, Some("pc.nixos"));
        assert_eq!(made.notes, vec![], "{}", made.text);
        assert_eq!(
            made.text,
            r#"# Generated by `axiom gen --to nix` from host.axiom, instance pc.nixos.
# Edit the Axiom file and generate again; a change made here is lost.
{ config, lib, pkgs, ... }:
{
  imports = [ ./hardware.nix ../../modules/base.nix ];
  packages = [ pkgs.tmux pkgs.jq ];
  networking = {
    hostName = "node-a";
    extra = ''
      search_domains_append="tail.ts.net"
      path=''${x}
    '';
  };
  example.rebuild = {
    target = lib.mkDefault "node-a";
    source = "systems-config";
    enable = true;
  };
  boot.loader.systemd-boot = {
    configurationLimit = 10;
    keep_this = true;
    keys = [
      {
        name = "a";
        publicKey = "b";
      }
    ];
    label = "a \"b\" \${c}";
  };
  users = {
    users.sam = {
      uid = 1001;
      extraGroups = [ "kvm" ];
      shell = pkgs.zsh;
      isNormalUser = true;
    };
    groups.sam.gid = 1001;
  };
}
"#
        );
    }

    #[test]
    fn field_selection_preserves_order_and_resolves_overrides_before_placement() {
        let input = r#"Nix
Settings
Service {
    under: Text = "services"
    name: Text = "default"
    shell: Nix = "pkgs.bash"
    literal: Nix = "pkgs.sh"
    port: Integer = 80
}
Settings root {
    Service one {
        under = "moved.here"
        name: Text
        shell = "pkgs.zsh"
        literal: Text = "pkgs.git"
    }
    Service two {
        port = 9090
    }
}"#;
        let made = nix(input, None);
        assert!(made.notes.is_empty());
        assert!(made.text.ends_with(
            r#"{
  moved.here.one = {
    shell = pkgs.zsh;
    literal = "pkgs.git";
    port = 80;
  };
  services.two = {
    port = 9090;
    name = "default";
    shell = pkgs.bash;
    literal = pkgs.sh;
  };
}
"#
        ));
    }

    #[test]
    fn the_only_instance_at_the_top_is_taken_and_a_wrong_name_is_an_error() {
        let made = nix("Settings\nSettings a {\n    x = 1\n}\n", None);
        assert!(made.text.ends_with("{\n  x = 1;\n}\n"), "{}", made.text);
        let analysis = analyze(vec![Source {
            uri: URI.into(),
            text: HOST.into(),
            group: None,
        }]);
        let err = generate_named(&analysis, URI, "nix", Some("pc.other")).unwrap_err();
        assert_eq!(err, "pc.other names no instance of host.axiom");
        let err = generate_named(&analysis, URI, "typescript", Some("pc")).unwrap_err();
        assert!(err.contains("only with --to nix"), "{err}");
    }

    #[test]
    fn what_cannot_be_written_is_noted_and_left_out() {
        let made = nix(
            "Settings\nSettings a {\n    x = 1\n    Settings \"b.c\" {\n        d = 1\n    }\n    Settings b {\n        c = 2\n    }\n    p = -> a.x\n    inner {\n        y = 1\n    }\n}\n",
            None,
        );
        let messages: Vec<_> = made.notes.iter().map(|n| n.message.as_str()).collect();
        assert_eq!(
            messages,
            [
                "b.c is given twice",
                "p is not generated: a pointer to another value is not followed yet",
                "inner is a set declared inside a, not a value of it; write it as an instance (`Settings inner { … }`) to have it generated",
            ],
            "{}",
            made.text
        );
        assert!(
            made.text.contains("  x = 1;\n  b.c.d = 1;\n}"),
            "{}",
            made.text
        );
    }

    #[test]
    fn block_text_is_literal_even_next_to_an_apostrophe() {
        let input = r#"Settings
Settings pc {
    block = """
    a '${x}
    """
}"#;
        let made = nix(input, None);
        assert!(made.notes.is_empty());
        assert!(made.text.contains(r#"a ''\'''${x}"#));
    }

    #[test]
    fn negative_numbers_stay_one_item_in_both_list_layouts() {
        let made = nix(
            "Settings\nSettings pc {\n    xs = [-11, 0.25]\n    ys = [[1], -2.5]\n}\n",
            None,
        );
        assert!(made.notes.is_empty());
        assert!(made.text.contains("xs = [ (-11) 0.25 ];"));
        assert!(made.text.contains("ys = [\n    [ 1 ]\n    (-2.5)\n  ];"));
    }

    #[test]
    fn short_lists_measure_the_escaped_bytes() {
        for (size, single) in [(69, true), (70, false)] {
            let value = "a".repeat(size);
            let input = format!("Settings\nSettings pc {{\n    data = [\"{value}\"]\n}}\n");
            let made = nix(&input, None);
            assert!(made.notes.is_empty());
            assert_eq!(made.text.contains("data = [ "), single);
        }
    }

    #[test]
    fn quoted_paths_after_non_bmp_text_use_the_name_token() {
        let input = r#"Settings
Settings pc {
    prefix = "🐝"
    "keep_this.path_name" = 1
    'single_key' = 2
    plain_key = 3
}"#;
        let made = nix(input, None);
        assert!(made.notes.is_empty());
        assert!(made.text.contains("keep_this.path_name = 1;"));
        assert!(made.text.contains("single_key = 2;"));
        assert!(made.text.contains("plainKey = 3;"));
    }

    #[test]
    fn names_and_keys() {
        assert_eq!(super::camel("extra_groups"), "extraGroups");
        assert_eq!(super::camel("node_a2_x"), "nodeA2X");
        assert_eq!(super::camel("enp37s0"), "enp37s0");
        assert_eq!(super::camel("Already_Big"), "Already_Big");
        assert_eq!(super::camel("trusted-users"), "trusted-users");
        assert_eq!(super::key("trusted-users"), "trusted-users");
        assert_eq!(super::key("with"), "\"with\"");
        assert_eq!(super::key("a b"), "\"a b\"");
    }
}
