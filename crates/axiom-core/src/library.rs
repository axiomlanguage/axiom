//! The standard library: Axiom files that come with the core.
//! A file imports one by a name that
//! starts with `axiom:`, not by a path:
//!
//! ```axiom
//! import { Column, Row, Button, Chip } from "axiom:ui"
//! ```
//!
//! The files live in `lib/` of the repository and are built into the core, so
//! the command line, the editor in the browser and the VS Code extension read
//! the same library, of the same version as the core that checks against it.
//! Nothing is fetched: an import of a name the core does not have is
//! `missing-import`, as a file that is not there.
use crate::model::{DocumentModel, Source};

/// The files of the library: the name a file imports it by, and its text.
const FILES: &[(&str, &str)] = &[
    ("ui", include_str!("../../../lib/ui.axiom")),
    ("swiftui", include_str!("../../../lib/swiftui.axiom")),
    ("values", include_str!("../../../lib/values.axiom")),
    ("geometry", include_str!("../../../lib/geometry.axiom")),
    ("languages", include_str!("../../../lib/languages.axiom")),
    ("css", include_str!("../../../lib/css.axiom")),
    ("ui-sheet", include_str!("../../../lib/ui-sheet.axiom")),
    ("ui-script", include_str!("../../../lib/ui-script.axiom")),
    ("icons", include_str!("../../../lib/icons.axiom")),
    ("terminal", include_str!("../../../lib/terminal.axiom")),
    ("render", include_str!("../../../lib/render.axiom")),
    ("effects", include_str!("../../../lib/effects.axiom")),
    ("project", include_str!("../../../lib/project.axiom")),
    ("net", include_str!("../../../lib/net.axiom")),
    ("operators", include_str!("../../../lib/operators.axiom")),
    ("views", include_str!("../../../lib/views.axiom")),
];

/// Where the file a library name stands for is held: `axiom:ui` is
/// `axiom:///ui.axiom`. A file of the library imports another by a relative
/// path, as any file does, and that resolves among these addresses.
/// A name the core has no file for still has an address, so that its import
/// is `missing-import` and not a path that is not supported.
pub fn uri_of(specifier: &str) -> Option<String> {
    let name = specifier.strip_prefix("axiom:")?;
    let plain = !name.is_empty()
        && name
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-');
    plain.then(|| format!("axiom:///{name}.axiom"))
}

/// The text of the library file at `uri`, an address `uri_of` gives.
pub fn text_of(uri: &str) -> Option<&'static str> {
    let name = uri.strip_prefix("axiom:///")?.strip_suffix(".axiom")?;
    FILES
        .iter()
        .find(|(n, _)| *n == name)
        .map(|(_, text)| *text)
}

/// Whether a file is one of the library.
pub fn is_library(uri: &str) -> bool {
    text_of(uri).is_some()
}

/// The names a file can import the library by: `axiom:ui`, `axiom:swiftui`.
pub fn names() -> Vec<String> {
    FILES.iter().map(|(n, _)| format!("axiom:{n}")).collect()
}

/// `documents` with every file of the library they import, directly or
/// through another file of the library. A library file is read in the group
/// of the first file that imports it; it is found from every group.
pub(crate) fn with_library(mut documents: Vec<DocumentModel>) -> Vec<DocumentModel> {
    let mut next = 0;
    while next < documents.len() {
        let wanted: Vec<(String, Option<String>)> = documents[next]
            .imports
            .iter()
            .filter_map(|item| crate::imports::import_uri(&documents[next], item))
            .filter(|uri| is_library(uri))
            .map(|uri| (uri, documents[next].source.group.clone()))
            .collect();
        for (uri, group) in wanted {
            if documents.iter().any(|d| d.source.uri == uri) {
                continue;
            }
            let text = text_of(&uri).unwrap_or_default().to_string();
            documents.push(crate::parser::parse_source(Source { uri, text, group }));
        }
        next += 1;
    }
    documents
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;

    #[test]
    fn library_domains_never_depend_on_the_regex_reader() {
        for &(name, source) in super::FILES {
            for token in crate::syntax::tokenize(source).tokens {
                if let Some(("regex", _)) = crate::foreign::parts(&token) {
                    panic!("axiom:{name} uses an inline regex at {}", token.start);
                }
            }
        }
    }

    #[test]
    fn a_file_imports_the_library_by_its_name() {
        let analysis = analyze(vec![Source {
            uri: "file:///w/board.axiom".into(),
            text: "import { Column, Button } from \"axiom:ui\"\nColumn Board {\n    Button Go\n}\n"
                .into(),
            group: Some("w".into()),
        }]);
        assert!(analysis.model("axiom:///ui.axiom").is_some());
        let findings: Vec<_> = analysis.findings.values().flatten().collect();
        assert!(findings.is_empty(), "{findings:?}");
        // A name the core has no file for is missing, as a file that is not there.
        let analysis = analyze(vec![Source {
            uri: "file:///w/board.axiom".into(),
            text: "import { Column } from \"axiom:nothing\"\n".into(),
            group: None,
        }]);
        let codes: Vec<_> = analysis
            .findings
            .values()
            .flatten()
            .map(|f| f.code.as_str())
            .collect();
        assert_eq!(codes, ["missing-import"]);
    }

    #[test]
    fn geometry_blends_fields_and_samples_the_disk_rail_joint() {
        let uri = "file:///w/joint.axiom";
        let example = include_str!("../../../examples/geometry/smooth-union.axiom");
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: format!(
                "{example}\n\
                forward: Number = smoothUnion(Blend {{ a = 1, b = 3, radius = 4 }})\n\
                reverse: Number = smoothUnion(Blend {{ a = 3, b = 1, radius = 4 }})\n\
                outside: Number = smoothUnion(Blend {{ a = 3, b = -1, radius = 2 }})\n\
                edge: Number = smoothUnion(Blend {{ a = 1, b = 3, radius = 2 }})\n\
                negative: Number = smoothUnion(Blend {{ a = 1, b = 3, radius = -1 }})\n"
            ),
            group: None,
        }]);
        let findings: Vec<_> = analysis.findings.values().flatten().collect();
        assert!(findings.is_empty(), "{findings:?}");
        let values = crate::embed::values(&analysis, uri);
        for (name, expected) in [
            ("hard", "2"),
            ("soft", "0"),
            ("forward", "0.75"),
            ("reverse", "0.75"),
            ("outside", "-1"),
            ("edge", "1"),
            ("negative", "1"),
            ("xSquared", "399.75"),
            ("height", "8.875"),
        ] {
            let item = values.iter().find(|v| v.name == name).unwrap();
            assert_eq!(item.value.as_deref(), Some(expected), "{name}: {item:?}");
        }
    }

    #[test]
    fn a_language_is_the_set_of_the_texts_written_in_it() {
        let text = "import { Markdown, Doc, Html } from \"axiom:languages\"\n\
            notes: Markdown = markdown\"# Notes\"\nplain: Doc = \"Plain *text*\"\n\
            page: Html = html\"<p>x</p>\"\nwrong: Markdown = json\"{}\"\n\
            other: Doc = html\"<p>x</p>\"\nnumber: Markdown = 3\n\
            Odd = language\"Not a name\"\n";
        let analysis = analyze(vec![Source {
            uri: "file:///w/notes.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        let errors: Vec<_> = analysis.findings["file:///w/notes.axiom"]
            .iter()
            .filter(|f| f.severity == "error")
            .map(|f| (f.code.as_str(), text[f.start..f.end].to_string()))
            .collect();
        assert_eq!(
            errors,
            [
                ("invalid-language", "Not a name".to_string()),
                ("invalid-value", "json\"{}\"".to_string()),
                ("invalid-value", "html\"<p>x</p>\"".to_string()),
                ("invalid-value", "3".to_string()),
            ]
        );
    }

    #[test]
    fn the_values_of_the_library_are_checked_as_any_set() {
        let text =
            "import { Color, Url, Email, Length, Duration, Percent } from \"axiom:values\"\n\
            accent: Color = \"#86d9ea\"\nshort: Color = \"#fff\"\nglass: Color = \"#86d9ea80\"\n\
            leaf: Color = teal\nhome: Url = \"https://example.org/x\"\nmail: Email = \"a@example.org\"\n\
            gap: Length = \"1.5rem\"\nwait: Duration = \"250ms\"\nshare: Percent = 40\n\
            badHex: Color = \"#zzz\"\nbadName: Color = \"magenta\"\nbadUrl: Url = \"example.org\"\n\
            badLength: Length = \"12\"\nbadShare: Percent = 140\n\
            odd: Color = magenta\n";
        let analysis = analyze(vec![Source {
            uri: "file:///w/palette.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        let findings = &analysis.findings["file:///w/palette.axiom"];
        // The line a finding is on, from its first byte.
        let at = |f: &crate::model::Finding| {
            let from = text[..f.start].rfind('\n').map_or(0, |n| n + 1);
            text[from..].lines().next().unwrap_or("").to_string()
        };
        let errors: Vec<_> = findings
            .iter()
            .filter(|f| f.severity == "error")
            .map(|f| (f.code.as_str(), at(f)))
            .collect();
        let bad: Vec<_> = errors
            .iter()
            .map(|(_, line)| line.split(':').next().unwrap())
            .collect();
        assert_eq!(
            bad,
            ["badHex", "badName", "badUrl", "badLength", "badShare"],
            "{errors:?}"
        );
        assert!(
            errors.iter().all(|(code, _)| *code == "invalid-value"),
            "{errors:?}"
        );
        // A bare name the set does not list is a missing reference: information,
        // as every missing reference is (AGENTS.md).
        let odd: Vec<_> = findings
            .iter()
            .filter(|f| at(f).starts_with("odd"))
            .map(|f| (f.code.as_str(), f.severity.as_str()))
            .collect();
        assert_eq!(odd, [("missing-reference", "information")]);
    }

    /// The names of the lines of a file that have an error, in order.
    fn lines_with_errors(text: &str) -> Vec<String> {
        let uri = "file:///w/net.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        analysis.findings[uri]
            .iter()
            .filter(|f| f.severity == "error")
            .map(|f| {
                let from = text[..f.start].rfind('\n').map_or(0, |n| n + 1);
                text[from..].split(':').next().unwrap_or("").to_string()
            })
            .collect()
    }

    #[test]
    fn network_project_and_system_values_are_checked_as_any_set() {
        let text = "import { Hostname, Domain, IPv4, IPv6, IP, Cidr, Port, Endpoint, Protocol } from \"axiom:net\"\n\
            import { Path, Bytes, FileMode, Version, Revision, Status } from \"axiom:values\"\n\
            import { State, Lifecycle, License } from \"axiom:project\"\n\
            host: Hostname = \"node-a\"\nzone: Domain = \"app.node-a.vpn.example.net\"\n\
            four: IPv4 = \"192.168.1.10\"\nsix: IPv6 = \"2001:db8::1\"\neither: IP = \"10.0.0.1\"\n\
            overlay: Cidr = \"10.64.0.0/10\"\nlocal: Cidr = \"fd00::/8\"\nssh: Port = 22\n\
            at: Endpoint = \"[fd00::1]:443\"\nby: Protocol = tcp\nhome: Path = \"~/work\"\n\
            disk: Bytes = \"1.5GiB\"\nmode: FileMode = \"0400\"\nversion: Version = \"1.2.0-beta.3\"\n\
            commit: Revision = \"1b2fca9\"\ntask: Status = running\nstage: State = active\n\
            part: Lifecycle = retiring\nlicense: License = \"MIT OR Apache-2.0\"\n\
            badHost: Hostname = \"node_a\"\nbadDomain: Domain = \"localhost\"\nbadFour: IPv4 = \"256.1.1.1\"\n\
            badPrefix: Cidr = \"10.0.0.0/33\"\nbadStart: Cidr = \"x10.0.0.0/8\"\nbadEnd: Cidr = \"fd00::/8x\"\n\
            badPort: Port = 70000\nbadBytes: Bytes = \"2 GB\"\nbadMode: FileMode = \"0999\"\n\
            badVersion: Version = \"v1.2\"\nbadCommit: Revision = \"XYZ\"\nbadLicense: License = \"MIT or\"\n";
        assert_eq!(
            lines_with_errors(text),
            [
                "badHost",
                "badDomain",
                "badFour",
                "badPrefix",
                "badStart",
                "badEnd",
                "badPort",
                "badBytes",
                "badMode",
                "badVersion",
                "badCommit",
                "badLicense"
            ]
        );
    }

    #[test]
    fn a_client_ships_a_server_and_keeps_writes_on_the_selected_server() {
        let uri = "file:///w/client.axiom";
        let check = |text: &str| {
            analyze(vec![Source {
                uri: uri.into(),
                text: text.into(),
                group: None,
            }])
        };
        let example = include_str!("../../../examples/client-server.axiom");
        let valid = check(example);
        let findings: Vec<_> = valid.findings.values().flatten().collect();
        assert!(findings.is_empty(), "{findings:?}");

        // A bare unknown word is a missing reference. Use literal values
        // to exercise membership of each declared field.
        for (field, value) in [
            ("bundledServer", "false"),
            ("standalone", "false"),
            ("defaultServer", "\"remote\""),
            ("remote", "\"required\""),
            ("fallback", "\"onAuthFailure\""),
            ("fallback", "\"duringWrite\""),
            ("replayWrites", "true"),
            ("data", "\"shared\""),
        ] {
            let text = format!(
                "import {{ ClientServer }} from \"axiom:project\"\nClientServer mobile {{\n    {field} = {value}\n}}\n"
            );
            let invalid = check(&text);
            let errors: Vec<_> = invalid.findings[uri]
                .iter()
                .filter(|f| f.severity == "error")
                .map(|f| (f.code.as_str(), &text[f.start..f.end]))
                .collect();
            assert_eq!(errors, [("invalid-value", value)], "{field}");
        }
    }

    #[test]
    fn an_effect_of_the_library_is_imported_as_a_name() {
        let text =
            "import { Files } from \"axiom:effects\"\nimport { Path } from \"axiom:values\"\n\
            read: Path -> Text ! {Files}\nsend: Text -> Text ! {Network}\n";
        let uri = "file:///w/effects.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        let missing: Vec<_> = analysis.findings[uri]
            .iter()
            .map(|f| (f.code.as_str(), &text[f.start..f.end]))
            .collect();
        // Files is imported; Network is not, so it is a missing reference.
        assert_eq!(missing, [("missing-reference", "Network")]);
    }

    #[test]
    fn the_terminal_draws_the_tone_of_the_ui() {
        // A file that draws both says one Tone, and the terminal's tasks
        // say how far they are with the Status of axiom:values.
        let text = "import { Tone } from \"axiom:ui\"\nimport { Line, Task } from \"axiom:terminal\"\n\
            Line Ready {\n    tone = good\n}\nTask Build {\n    label = \"build\"\n    progress = running\n}\n\
            Line Loud {\n    tone = strong\n}\n";
        assert_eq!(lines_with_errors(text), Vec::<String>::new());
        let uri = "file:///w/net.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        // `strong` was a tone of the terminal; now it is a name the set does not list.
        assert!(
            analysis.findings[uri]
                .iter()
                .any(|f| f.code == "missing-reference" && &text[f.start..f.end] == "strong"),
            "{:?}",
            analysis.findings[uri]
        );
    }

    #[test]
    fn a_body_writes_a_part_for_each_of_a_list_and_a_field_only_when_it_holds() {
        // `for` inside a part a body builds writes its inside once for each
        // part of a list, and `if` a field or a part only when it holds.
        let uri = "file:///w/steps.axiom";
        let text = "import { Row, Label, Box, Html } from \"axiom:ui\"\nSteps {\n    at: Text = \"\"\n}\nStep\nsteps: Steps -> Row ! {} = {\n    s in Steps => {\n        return Row {\n            gap = sm\n            for step in s.children {\n                Box {\n                    padding = sm\n                    if step.name == s.at {\n                        fill = accent\n                    }\n                    else {\n                        fill = raised\n                    }\n                    Label step.name\n                }\n            }\n            if count(s.children) > 2 {\n                Label \"long\"\n            } else {\n                Label \"short\"\n            }\n        }\n    }\n}\nwhere: Text = \"Pay\"\nSteps Path {\n    at = where\n    Step \"Plan\"\n    Step \"Pay\"\n    Step \"Done\"\n}\n";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let ui = uri_of("axiom:ui").unwrap();
        let render = || crate::render::render(&analysis, uri, None, &ui, Some("Html"));
        // The editor's preview holds the values of the file.
        let drawn = crate::events::with_state(&[], render).unwrap();
        assert_eq!(drawn.notes, []);
        let count = |text: &str, what: &str| text.matches(what).count();
        assert_eq!(count(&drawn.text, "class=\"ax-box"), 3, "{}", drawn.text);
        assert_eq!(count(&drawn.text, " ax-fill-accent ax-"), 1);
        assert_eq!(count(&drawn.text, " ax-fill-raised ax-"), 2);
        for name in ["Plan", "Pay", "Done", "long"] {
            assert!(drawn.text.contains(&format!(">{name}</")), "{name}");
        }
        assert!(!drawn.text.contains(">short</"));
        // Another value of the file, another part filled.
        let moved = [crate::events::Held {
            name: "where".into(),
            value: "\"Done\"".into(),
        }];
        let after = crate::events::with_state(&moved, render).unwrap();
        assert_eq!(count(&after.text, " ax-fill-accent ax-"), 1);
        let done = after.text.find(">Done</").unwrap();
        let accent = after.text.find(" ax-fill-accent ax-").unwrap();
        let pay = after.text.find(">Pay</").unwrap();
        assert!(pay < accent && accent < done, "{}", after.text);
    }

    #[test]
    fn a_key_is_written_by_a_function_onto_an_element_of_html() {
        // Kbd has no text in Html: `kbd` maps it onto an Element, whose text
        // is the one place HTML is written.
        // SwiftUI maps it onto views of its own, by a function in its file.
        let uri = "file:///w/keys.axiom";
        let text = "import { Row, Kbd, Html } from \"axiom:ui\"\nimport { SwiftUI } from \"axiom:swiftui\"\nRow Keys {\n    Kbd \"Ctrl\"\n    Kbd \"K\" {\n        size = lg\n    }\n    Kbd \"<\"\n}\n";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let ui = uri_of("axiom:ui").unwrap();
        let page = crate::render::render(&analysis, uri, None, &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        assert!(
            page.text
                .contains("<kbd class=\"ax-kbd ax-size-md\"><span class=\"ax-label"),
            "{}",
            page.text
        );
        assert!(page.text.contains("<kbd class=\"ax-kbd ax-size-lg\">"));
        assert!(page.text.contains(">K</span></kbd>"));
        assert!(page.text.contains(">&lt;</span></kbd>"));
        let swift = uri_of("axiom:swiftui").unwrap();
        let view = crate::render::render(&analysis, uri, None, &swift, None).unwrap();
        assert_eq!(view.notes, []);
        assert!(
            view.text.contains(
                "Text(\"Ctrl\")\n            .font(.system(.caption, design: .monospaced))\n"
            ),
            "{}",
            view.text
        );
    }

    /// A page with a part of each kind the functions of axiom:ui write: an
    /// icon, a text that holds a value of the file, an element without
    /// content, a flag of the file on a part.
    const PARTS: &str = "import { Column, Button, Alert, Input, Divider, Progress, Link, Flag, plus } from \"axiom:ui\"\ncount: Number = 0\nbusy: Flag = off\nColumn Page {\n    Button Save {\n        icon = plus\n        loading = busy\n        press {\n            busy = on\n        }\n    }\n    Alert Kept {\n        description = \"All $count changes are kept.\"\n    }\n    Input Name {\n        placeholder = \"Your name\"\n        invalid = on\n    }\n    Divider Rule\n    Progress Done {\n        value = 40\n    }\n}\n";

    #[test]
    fn a_component_of_the_library_is_a_function_onto_a_view_of_swiftui() {
        // SwiftUI is a structure in the file of its destination: a view is
        // a set with a short text, and each component of axiom:ui is a
        // function onto them. Nine
        // components keep a text of their own.
        let swiftui = uri_of("axiom:swiftui").unwrap();
        let text = text_of(&swiftui).unwrap();
        let to = text.split("Destination SwiftUI {").nth(1).unwrap();
        for view in ["View = '", "VStack = \"\"\"", "Padding = '", "TextView = '"] {
            assert!(to.contains(&format!("\n    {view}")), "{view}");
        }
        for component in [
            "Column", "Button", "Input", "Chip", "Card", "Tooltip", "Tab",
        ] {
            assert!(
                !to.contains(&format!("\n    {component} = ")),
                "{component}"
            );
            let function = format!(": {component} -> ");
            assert!(text.contains(&function), "{component}");
        }
        for kept in [
            "Spacer", "Divider", "NavItem", "Split", "Gallery", "Process", "Window", "Steps",
            "Step",
        ] {
            assert!(to.contains(&format!("\n    {kept} = ")), "{kept}");
        }
        let uri = "file:///w/parts.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: format!("import {{ SwiftUI }} from \"axiom:swiftui\"\n{PARTS}"),
            group: None,
        }]);
        let app = crate::render::render(&analysis, uri, None, &swiftui, None).unwrap();
        assert_eq!(app.notes, []);
        let text = app.text;
        // What is said about a view stands after it, each on its line.
        assert!(
            text.contains("Button(action: { app.busy = \"on\" })"),
            "{text}"
        );
        assert!(text.contains("AxiomIcon(encoded:"), "{text}");
        assert!(text.contains("Text(\"Save\")"), "{text}");
        assert!(text.contains(".axButton(variant: .solid, tone: Color.primary, size: 13)\n            .disabled(false)"), "{text}");
        assert!(
            text.contains("        VStack(alignment: .leading, spacing: 12) {\n"),
            "{text}"
        );
        assert!(
            text.contains("                Text(\"All \\(shown(app.count)) changes are kept.\")\n                .foregroundStyle(.secondary)\n"),
            "{text}"
        );
        assert!(
            text.contains("            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))\n"),
            "{text}"
        );
        assert!(text.contains("            Divider()\n"), "{text}");
        assert!(
            text.contains("            ProgressView(\"Done\", value: 40, total: 100)\n            .tint(Color.accentColor)\n"),
            "{text}"
        );
    }

    #[test]
    fn a_component_of_the_library_is_a_function_onto_an_element() {
        // The destination Html writes three texts, an element, one without
        // content and a field of either; every component of the library is
        // a function onto one of the two.
        let ui = uri_of("axiom:ui").unwrap();
        let html = text_of(&ui)
            .unwrap()
            .split("Destination Html {")
            .nth(1)
            .unwrap();
        for text in ["Element = '", "Void = '", "Field = '"] {
            assert!(html.contains(&format!("\n    {text}")), "{text}");
        }
        for component in ["Column", "Button", "Input", "Tabs", "Tooltip", "Divider"] {
            assert!(
                !html.contains(&format!("\n    {component} = ")),
                "{component}"
            );
        }
        let uri = "file:///w/parts.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: PARTS.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let page = crate::render::render(&analysis, uri, None, &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        let body = page.text.split("<body>").nth(1).unwrap();
        // A word of a set is a class of the sheet, an event stands where
        // the text of the element asks for it.
        assert!(
            body.contains("<div class=\"ax-column ax-align-stretch ax-justify-start ax-width-fit ax-gap-md ax-pad-none\">"),
            "{body}"
        );
        assert!(
            body.contains("<button type=\"button\" class=\"ax-button ax-solid ax-tone-neutral ax-size-md ax-width-fit\" data-ax-press=\"Page.Save\">"),
            "{body}"
        );
        // The icon is a value the function hands on; it is written as its picture.
        assert!(body.contains("<g id=\"ax-plus-s0\">"), "{body}");
        // A text of the part holds the value of the file as it starts.
        assert!(body.contains("<p>All 0 changes are kept.</p>"), "{body}");
        // An element without content is not closed, and a field whose name
        // is no word of Axiom is written in quotes in the function.
        assert!(
            body.contains("<input class=\"ax-input ax-size-md\" type=\"text\" placeholder=\"Your name\" value=\"\" aria-invalid=\"true\">"),
            "{body}"
        );
        assert!(
            !body.contains("</input>") && !body.contains("</hr>"),
            "{body}"
        );
        assert!(
            body.contains("<hr class=\"ax-divider ax-horizontal\">"),
            "{body}"
        );
        assert!(
            body.contains("aria-valuenow=\"40\"") && body.contains("style=\"width: 40%\""),
            "{body}"
        );
        // The page keeps what a press does, as it did when Html had a text
        // for every component.
        assert!(body.contains("<script>"), "{body}");
        assert!(page.text.contains("\"state\":{"), "{}", page.text);
    }

    #[test]
    fn a_flag_of_the_file_on_a_part_is_written_for_each_of_its_members() {
        // `loading = busy`: the function on Button asks whether it is on,
        // so the page holds the button once for each member of Flag, and
        // the preview, which holds the value, writes the one that stands.
        let ui = uri_of("axiom:ui").unwrap();
        let uri = "file:///w/parts.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: PARTS.into(),
            group: None,
        }]);
        let render = || crate::render::render(&analysis, uri, None, &ui, Some("Html"));
        let page = render().unwrap();
        assert_eq!(page.notes, []);
        let drawn = |text: &str| text.split("<body>").nth(1).unwrap().to_string();
        let (body, script) = page.text.split_once("<script>").unwrap();
        let body = drawn(body);
        assert!(!body.contains("aria-busy"), "{body}");
        assert!(
            script.contains(
                "aria-busy=\\\"true\\\" disabled=\\\"\\\" data-ax-press=\\\"Page.Save\\\""
            ),
            "{script}"
        );
        let held = |value: &str| {
            [crate::events::Held {
                name: "busy".into(),
                value: value.into(),
            }]
        };
        let on = crate::events::with_state(&held("on"), render).unwrap();
        assert_eq!(on.notes, []);
        assert!(
            on.text.contains(
                "ax-width-fit\" aria-busy=\"true\" disabled=\"\" data-ax-press=\"Page.Save\">"
            ),
            "{}",
            on.text
        );
        let off = crate::events::with_state(&held("off"), render).unwrap();
        assert!(!drawn(&off.text).contains("aria-busy"), "{}", off.text);
    }

    #[test]
    fn a_field_that_cannot_be_written_leaves_the_rest_of_the_page_standing() {
        let ui = uri_of("axiom:ui").unwrap();
        let uri = "file:///w/open.axiom";
        let text = "import { Column, Link, Label } from \"axiom:ui\"\nnow: Text -> Text ! {Clock}\nColumn Page {\n    Link Nowhere\n    Label Late {\n        size = now(\"x\")\n    }\n    Label Kept\n}\n";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        let page = crate::render::render(&analysis, uri, None, &ui, Some("Html")).unwrap();
        // The type gives `href` no value and the part writes none: the
        // render says so once, writes the address empty and goes on.
        let notes: Vec<_> = page.notes.iter().map(|n| n.message.as_str()).collect();
        // A field that is not worked out, here by a function with an
        // effect, is said too; the part is written without it.
        assert_eq!(
            notes,
            [
                "Nowhere leaves href open.",
                "size of Late: now has effects ({ Clock }) and is not run."
            ]
        );
        assert!(
            page.text
                .contains("href=\"\" target=\"_blank\" rel=\"noreferrer\">Nowhere</a>"),
            "{}",
            page.text
        );
        assert!(page.text.contains(">Late</span>"), "{}", page.text);
        assert!(page.text.contains(">Kept</span>"), "{}", page.text);
        assert!(!page.text.contains('\u{E004}') && !page.text.contains('\u{E005}'));
    }

    #[test]
    fn a_field_a_program_gives_reaches_the_function_that_draws_the_part() {
        use crate::render::{render_given, Given};
        let ui = uri_of("axiom:ui").unwrap();
        let uri = "file:///w/given.axiom";
        let text = "import { Column, Button, Alert } from \"axiom:ui\"\nColumn Page {\n    Button Go\n    Alert Note {\n        description = \"written\"\n    }\n}\n";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        let render = |given: &[Given]| {
            let page = render_given(&analysis, uri, None, &ui, Some("Html"), given).unwrap();
            assert_eq!(page.notes, []);
            page.text.split("<body>").nth(1).unwrap().to_string()
        };
        let plain = render(&[]);
        assert!(plain.contains("ax-width-fit\">Go</button>"), "{plain}");
        assert!(plain.contains("<p>written</p>"), "{plain}");
        // A member the function asks about, a member it hands on and a
        // text: each goes before what the part writes.
        let given = render(&[
            Given::member("Page.Go", "enabled", "off"),
            Given::member("Page.Go", "tone", "danger"),
            Given::text("Page.Note", "description", "given <now>"),
        ]);
        assert!(
            given.contains("ax-tone-danger ax-size-md ax-width-fit\" disabled=\"\">Go</button>"),
            "{given}"
        );
        assert!(given.contains("<p>given &lt;now&gt;</p>"), "{given}");
    }

    #[test]
    fn the_page_of_the_library_is_a_structure() {
        // Html says how a page begins and that the part `Document` stands
        // around the structure; the head, the sheet, the body and the
        // script are elements a function writes.
        let ui = uri_of("axiom:ui").unwrap();
        let html = text_of(&ui)
            .unwrap()
            .split("Destination Html {")
            .nth(1)
            .unwrap();
        assert!(html.contains("<!doctype html>\n    $Document\n"), "{html}");
        for gone in ["<style>", "<body>", "<script>", "Script = ", ".ax-"] {
            assert!(!html.contains(gone), "{gone}");
        }
        let uri = "file:///w/parts.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: PARTS.into(),
            group: None,
        }]);
        let page = crate::render::render(&analysis, uri, None, &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        let text = page.text;
        assert!(
            text.starts_with(
                "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>Page</title>\n<style>:root {\n  color-scheme: light dark;\n"
            ),
            "{text}"
        );
        // The sheet is written by axiom:css, a rule to a block, and stands
        // in the page as it is written.
        assert!(
            text.contains("\n.ax-row {\n  display: flex;\n  flex-direction: row;\n}\n"),
            "{text}"
        );
        assert!(
            text.contains("font: 14px/1.45 ui-sans-serif, system-ui, -apple-system, \"Segoe UI\", sans-serif;"),
            "{text}"
        );
        assert!(
            text.contains("}</style></head>\n<body><div class=\"ax-column "),
            "{text}"
        );
        // The script is the last part of the body: an element around the
        // program axiom:ui-script writes, which holds what the page works
        // with as it is, not escaped.
        assert!(
            text.contains("\n<script>(() => {\n  const page = {\"escape\":[["),
            "{text}"
        );
        assert!(
            text.contains("\"events\":{\"Page.Save\":{\"press\":"),
            "{text}"
        );
        assert!(text.ends_with("})();</script></body></html>\n"), "{text}");
        assert_eq!(text.matches("<script>").count(), 1);
        // A page without an event carries no script.
        let still = analyze(vec![Source {
            uri: uri.into(),
            text: "import { Column, Label } from \"axiom:ui\"\nColumn Page {\n    Label Hello\n}\n"
                .into(),
            group: None,
        }]);
        let page = crate::render::render(&still, uri, None, &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        assert!(!page.text.contains("<script>"), "{}", page.text);
        assert!(
            page.text.ends_with("</div></body></html>\n"),
            "{}",
            page.text
        );
    }

    #[test]
    fn the_sheet_of_the_library_is_written_out_as_css() {
        // lib/ui-sheet.axiom is a sheet of axiom:css: a file writes it out
        // on its own, and every class a function of axiom:ui writes with a
        // word of a set has a rule in it.
        let sheet = uri_of("axiom:ui-sheet").unwrap();
        let css = uri_of("axiom:css").unwrap();
        let uri = "file:///w/use.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: "import { look } from \"axiom:ui-sheet\"\n".into(),
            group: None,
        }]);
        let written = crate::render::render(&analysis, &sheet, Some("look"), &css, None).unwrap();
        assert_eq!(written.notes, []);
        for rule in [
            ":root {\n  color-scheme: light dark;",
            ".ax-gap-md {",
            ".ax-tone-accent {",
            ".ax-button[aria-busy=\"true\"]::before {",
            "@keyframes ax-turn {",
        ] {
            assert!(written.text.contains(rule), "{rule}");
        }
    }

    #[test]
    fn a_part_without_a_name_is_drawn_and_says_no_name() {
        // `Divider` and `Button { … }` alone on a line inside a structure
        // are parts: each is drawn, the
        // button shows no text, and its press is told from the next one's.
        let ui = uri_of("axiom:ui").unwrap();
        let uri = "file:///w/bare.axiom";
        let text = "import { Column, Row, Divider, Button, plus, minus } from \"axiom:ui\"\ncount: Number = 0\nColumn Page {\n    Row {\n        Button {\n            icon = minus\n            press {\n                count = count - 1\n            }\n        }\n        Button {\n            icon = plus\n            press {\n                count = count + 1\n            }\n        }\n    }\n    Divider\n    Divider Rule\n}\n";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        assert!(
            analysis.findings[uri]
                .iter()
                .all(|f| !f.code.starts_with("ambiguous") && f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let page = crate::render::render(&analysis, uri, None, &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        let body = page.text.split("<body>").nth(1).unwrap();
        assert_eq!(
            body.matches("<hr class=\"ax-divider ax-horizontal\">")
                .count(),
            2
        );
        for press in ["Page.Row 1.Button 1", "Page.Row 1.Button 2"] {
            assert!(
                body.contains(&format!("data-ax-press=\"{press}\">")),
                "{body}"
            );
        }
        assert!(body.contains("<g id=\"ax-minus-s0\">") && body.contains("<g id=\"ax-plus-s0\">"));
        // Nothing stands after the picture of the icon: the part has no name.
        assert!(body.contains("</svg></button>"), "{body}");
    }

    #[test]
    fn a_radio_is_written_from_the_parts_of_the_library() {
        // No destination has a text for RadioGroup or Radio: the functions
        // on them in axiom:ui build each from a Row, a Column, Labels and
        // Boxes.
        let uri = "file:///w/plans.axiom";
        let plans = include_str!("../../../examples/ui/plans.axiom");
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: format!("import {{ SwiftUI }} from \"axiom:swiftui\"\n{plans}"),
            group: None,
        }]);
        assert!(
            analysis.findings[uri].iter().all(|f| f.severity != "error"),
            "{:?}",
            analysis.findings[uri]
        );
        let ui = uri_of("axiom:ui").unwrap();
        let page = crate::render::render(&analysis, uri, Some("Plans"), &ui, Some("Html")).unwrap();
        assert_eq!(page.notes, []);
        // The body of the page, before its script: each Radio is a Row that
        // says the press of its own part, a ring and a dot in it.
        let body = page.text.split("<script>").next().unwrap();
        let radio = |name: &str| {
            let press = format!("data-ax-press=\"Plans.Plan selection.{name}\"");
            let after = body.split(&press).nth(1).unwrap_or_default();
            after.split("data-ax-press").next().unwrap().to_string()
        };
        let ring = "ax-border-accent ax-stroke-thick ax-radius-full";
        let dot = "ax-fill-accent ax-border-none";
        let premium = radio("Premium Plan");
        assert!(premium.contains(ring) && premium.contains(dot), "{premium}");
        let basic = radio("Basic Plan");
        assert!(basic.contains("ax-border-quiet ax-stroke-thick"), "{basic}");
        assert!(!basic.contains("-accent"), "{basic}");
        assert!(page
            .text
            .contains(">Includes 200 messages per month</span>"));
        assert!(page.text.contains("\"state\":{\"plan\":\"Premium Plan\"}"));
        // The same structure through SwiftUI, which has a text for the Box.
        let swift = uri_of("axiom:swiftui").unwrap();
        let view = crate::render::render(&analysis, uri, Some("Plans"), &swift, None).unwrap();
        assert_eq!(view.notes, []);
        assert!(
            view.text.contains("Text(\"Business Plan\")"),
            "{}",
            view.text
        );
    }

    #[test]
    fn the_library_has_no_finding_of_its_own() {
        for name in names() {
            let uri = uri_of(&name).unwrap();
            let analysis = analyze(vec![Source {
                uri: "file:///w/use.axiom".into(),
                text: format!("import {{ Destination }} from \"{name}\"\n"),
                group: None,
            }]);
            let own = &analysis.findings[&uri];
            assert!(own.iter().all(|f| f.severity != "error"), "{name}: {own:?}");
        }
    }
}
