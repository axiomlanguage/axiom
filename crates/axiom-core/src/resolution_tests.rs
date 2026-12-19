//! Check lookup through the same public snapshot and editor requests as clients.
use crate::{
    analysis::{analyze, Analysis},
    bridge::dispatch,
    model::{Declaration, Reference, Source},
};
use serde_json::json;

fn source(file: &str, text: &str) -> Source {
    Source {
        uri: format!("file:///lookup/{file}"),
        text: text.into(),
        group: Some("shop".into()),
    }
}

// Always use references recorded by the real parser, including their role.
fn reference<'a>(a: &'a Analysis, scope: &str, path: &str, role: Option<&str>) -> &'a Reference {
    a.documents[0]
        .references
        .iter()
        .find(|r| {
            r.scope.join(".") == scope && r.path.join(".") == path && r.role.as_deref() == role
        })
        .unwrap_or_else(|| panic!("missing parsed reference {scope} / {path} ({role:?})"))
}

fn identity(defs: &[Declaration], file: &str, path: &str, kind: &str) {
    let [d] = defs else {
        panic!("expected one {path}, found {defs:?}")
    };
    assert_eq!(d.uri, format!("file:///lookup/{file}"));
    assert_eq!(d.group, "shop");
    assert_eq!(d.kind, kind);
    assert_eq!(d.path.join("."), path);
    let (scope, name) = path.rsplit_once('.').unwrap_or(("", path));
    assert_eq!(d.scope.join("."), scope);
    assert_eq!(d.name, name);
}

#[test]
fn a_nearer_head_blocks_the_import_even_when_its_tail_is_absent() {
    let target = "// 🐝\nnamespace Api { save: Text }\n";
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import { Api as Service } from './types+name.ax'\n",
                "namespace Panel {\n",
                "    namespace Service { local: Text }\n",
                "    namespace Inner { uses Service.local; uses Service.save }\n",
                "}\n",
                "uses Service.save\n",
            ),
        ),
        source("types%2bname.ax", target),
    ]);
    let local = reference(&a, "Panel.Inner", "Service.local", None);
    let blocked = reference(&a, "Panel.Inner", "Service.save", None);
    identity(&a.resolve(local), "app.ax", "Panel.Service.local", "value");
    assert!(a.resolve(blocked).is_empty());
    assert!(!a.unvalidated_reference(blocked));
    let candidates = a.candidates(blocked, &["Service".into()]);
    assert_eq!(candidates.len(), 1);
    assert_eq!(candidates[0].name, "local");
    identity(
        &candidates[0].definitions,
        "app.ax",
        "Panel.Service.local",
        "value",
    );

    let outer = reference(&a, "", "Service.save", None);
    let defs = a.resolve(outer);
    identity(&defs, "types%2bname.ax", "Api.save", "value");
    let start = target.split_once("save").unwrap().0.encode_utf16().count();
    assert_eq!((defs[0].start, defs[0].end), (start, start + 4));
    let aliases = a.candidates(outer, &[]);
    assert!(!aliases.iter().any(|c| c.name == "Api"));
    let service = aliases.iter().find(|c| c.name == "Service").unwrap();
    identity(&service.definitions, "types%2bname.ax", "Api", "namespace");
}

#[test]
fn modules_and_whole_documents_have_different_visibility() {
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import * as Shop from './catalog.ax'\n",
                "import Guide from './guide.md'\n",
                "uses Shop\nuses Shop.Price\nuses Guide\n",
                "doc \"🐝 $Guide $Guide.Hidden\"\n",
            ),
        ),
        source("catalog.ax", "Price = {low, high}\n"),
        source("guide.md", "Hidden\n"),
    ]);
    let module = reference(&a, "", "Shop", None);
    let guide = reference(&a, "", "Guide", Some("doc"));
    for (r, file, kind, alias) in [
        (module, "catalog.ax", "module", "Shop"),
        (guide, "guide.md", "document", "Guide"),
    ] {
        let defs = a.resolve(r);
        let [d] = defs.as_slice() else {
            panic!("{defs:?}")
        };
        assert_eq!(d.kind, kind);
        assert_eq!(d.uri, format!("file:///lookup/{file}"));
        assert_eq!(d.group, "shop");
        assert_eq!(d.name, alias);
        assert_eq!((d.start, d.end), (0, 0));
        assert!(d.path.is_empty() && d.scope.is_empty());
        assert!(d.annotation.is_none() && d.value.is_none());
        assert!(!a.unvalidated_reference(r));
    }
    let item = reference(&a, "", "Shop.Price", None);
    identity(&a.resolve(item), "catalog.ax", "Price", "value");
    let wire = dispatch(json!({
        "op": "resolverCandidates", "documents": a.documents, "reference": item, "parent": ["Shop"]
    }))
    .unwrap();
    assert_eq!(wire.as_array().unwrap().len(), 1);
    assert_eq!(wire[0]["name"], "Price");
    assert_eq!(
        wire[0]["definitions"][0]["uri"],
        "file:///lookup/catalog.ax"
    );
    assert_eq!(wire[0]["definitions"][0]["path"], json!(["Price"]));
    let plain = reference(&a, "", "Guide", None);
    assert!(a.resolve(plain).is_empty());
    assert!(a
        .resolve(reference(&a, "", "Guide.Hidden", Some("doc")))
        .is_empty());
    assert!(a.candidates(guide, &["Guide".into()]).is_empty());
    assert!(a.candidates(guide, &[]).iter().any(|c| c.name == "Guide"));
    assert!(!a.candidates(plain, &[]).iter().any(|c| c.name == "Guide"));
    let wire = dispatch(json!({
        "op": "resolverResolve", "documents": a.documents, "reference": guide
    }))
    .unwrap();
    assert_eq!(
        wire,
        json!([{
            "name": "Guide", "kind": "document", "uri": "file:///lookup/guide.md",
            "path": [], "scope": [], "group": "shop", "start": 0, "end": 0
        }])
    );
}

#[test]
fn a_visible_draft_survives_collisions_but_not_lexical_shadowing() {
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import { A as Both, B as Own, C as Future } from './draft.ax'\n",
                "import { Real as Both } from './ready.ax'\n",
                "Own\nuses Both\nuses Both.Child\nuses Own\nuses Future.Child\n",
                "namespace Here {\n",
                "    namespace Future { Local }\n",
                "    uses Future.Local\n    uses Future.Child\n",
                "}\n",
            ),
        ),
        source("draft.ax", "@draft\nA\nB\nC\n"),
        source("ready.ax", "Real\n"),
    ]);
    for path in ["Both", "Both.Child", "Own", "Future.Child"] {
        let r = reference(&a, "", path, None);
        assert!(a.resolve(r).is_empty(), "{path}");
        assert!(a.unvalidated_reference(r), "{path}");
    }
    let inner = reference(&a, "Here", "Future.Local", None);
    let missing = reference(&a, "Here", "Future.Child", None);
    identity(&a.resolve(inner), "app.ax", "Here.Future.Local", "set");
    assert!(a.resolve(missing).is_empty());
    assert!(!a.unvalidated_reference(inner));
    assert!(!a.unvalidated_reference(missing));
    let root = reference(&a, "", "Both", None);
    let visible = a.candidates(root, &[]);
    assert_eq!(visible.len(), 1);
    assert_eq!(visible[0].name, "Here");
    identity(&visible[0].definitions, "app.ax", "Here", "namespace");
    assert_eq!(
        dispatch(json!({
            "op": "unvalidatedReference", "documents": a.documents, "reference": root
        }))
        .unwrap(),
        json!(true)
    );
}

#[test]
fn a_repeated_leaf_keeps_both_locations_but_a_repeated_prefix_has_no_children() {
    let target = concat!(
        "namespace Twice { Only }\nnamespace Twice { Other }\n",
        "namespace Parent { Leaf; Leaf }\n",
    );
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import { Twice as Many, Parent as One } from './types.ax'\n",
                "import * as All from './types.ax'\n",
                "uses Many\nuses Many.Only\nuses All.Twice.Other\n",
                "uses One.Leaf\nuses All.Parent.Leaf\n",
            ),
        ),
        source("types.ax", target),
    ]);
    let many = reference(&a, "", "Many", None);
    assert_eq!(a.resolve(many).len(), 2);
    assert!(a.candidates(many, &["Many".into()]).is_empty());
    for path in ["Many.Only", "All.Twice.Other"] {
        let r = reference(&a, "", path, None);
        assert!(a.resolve(r).is_empty());
        assert!(!a.unvalidated_reference(r));
    }
    let offsets: Vec<_> = target.match_indices("Leaf").map(|(i, _)| i).collect();
    for path in ["One.Leaf", "All.Parent.Leaf"] {
        let r = reference(&a, "", path, None);
        let children = a.candidates(r, &r.path[..r.path.len() - 1]);
        assert_eq!(children.len(), 1);
        assert_eq!(children[0].name, "Leaf");
        for defs in [&a.resolve(r), &children[0].definitions] {
            assert_eq!(defs.iter().map(|d| d.start).collect::<Vec<_>>(), offsets);
            for d in defs {
                identity(std::slice::from_ref(d), "types.ax", "Parent.Leaf", "set");
                assert_eq!(d.end, d.start + 4);
            }
        }
    }
}

#[test]
fn imported_names_stay_private_and_unsupported_bindings_still_collide() {
    let mut foreign = source("foreign.ax", "Elsewhere\n");
    foreign.group = Some("other".into());
    let a = analyze(vec![
        source(
            "app.ax",
            concat!(
                "import * as Front from './facade.ax'\n",
                "import { Through } from './facade.ax'\n",
                "import { X as Blocked, Y as Absent } from 'package'\n",
                "import { Real as Blocked } from './origin.ax'\n",
                "import { Elsewhere } from './foreign.ax'\n",
                "uses Through\nuses Front.Through\nuses Front.Other.Real\n",
                "uses Front.Own\nuses Absent\nuses Blocked\nuses Elsewhere\n",
            ),
        ),
        source(
            "facade.ax",
            concat!(
                "import { Real as Through } from './origin.ax'\n",
                "import * as Other from './origin.ax'\nOwn\n",
            ),
        ),
        source("origin.ax", "Real\n"),
        foreign,
    ]);
    for path in [
        "Through",
        "Front.Through",
        "Front.Other.Real",
        "Absent",
        "Blocked",
        "Elsewhere",
    ] {
        let r = reference(&a, "", path, None);
        assert!(a.resolve(r).is_empty(), "{path}");
        assert!(!a.unvalidated_reference(r), "{path}");
    }
    let own = reference(&a, "", "Front.Own", None);
    let candidates = a.candidates(own, &["Front".into()]);
    assert_eq!(candidates.len(), 1);
    assert_eq!(candidates[0].name, "Own");
    identity(&candidates[0].definitions, "facade.ax", "Own", "set");
    identity(&a.resolve(own), "facade.ax", "Own", "set");
}

#[test]
fn a_continued_folder_preserves_the_declaring_files_identity() {
    let a = analyze(vec![
        source(
            "app.ax",
            "import { Rack as Net } from './Rack.ax'\nuses Net.Edge.Node\n",
        ),
        source("Rack.ax", "namespace Rack {}\n"),
        source("Rack/Edge.axiom", "namespace Edge {}\n"),
        source("Rack/Edge/leaf.ax", "Node\n"),
    ]);
    let r = reference(&a, "", "Net.Edge.Node", None);
    identity(&a.resolve(r), "Rack/Edge/leaf.ax", "Node", "set");
}

#[test]
fn legacy_files_share_names_only_inside_their_group() {
    let mut separate = source("elsewhere.pseudo", "namespace Peer { Local; Hidden }\n");
    separate.group = Some("other".into());
    let a = analyze(vec![
        source("main.pseudo", "uses Peer.Local\nuses Peer.Hidden\n"),
        source("peer.pseudo", "namespace Peer { Local }\n"),
        source("isolated.ax", "namespace Peer { Local; Hidden }\n"),
        separate,
    ]);
    let r = reference(&a, "", "Peer.Local", None);
    identity(&a.resolve(r), "peer.pseudo", "Peer.Local", "set");
    assert!(a.resolve(reference(&a, "", "Peer.Hidden", None)).is_empty());
    let children = a.candidates(r, &["Peer".into()]);
    assert_eq!(children.len(), 1);
    identity(&children[0].definitions, "peer.pseudo", "Peer.Local", "set");
}
