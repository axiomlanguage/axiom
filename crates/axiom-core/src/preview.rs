//! The UI preview of an editor: a
//! file that arranges components is shown drawn beside its text.
//!
//! What is drawn is decided by what is already there, not by a word of the
//! preview: an instance at the top of the file whose type something draws (a
//! function on the type, or a destination with a text for it)
//! is drawn by it, with everything written inside
//! it, as the editor draws it on hover. The destination Html of `axiom:ui`
//! has a text for each of its components, so a structure of them is drawn
//! without a line more; a file that writes its own function for a type draws
//! it its own way.
//!
//! Passive like the rest of rendering: what a destination writes is text.
//! The editor puts it into a frame without an origin and without a network.
use crate::analysis::{plain_path, Analysis};
use crate::embed::{drawn, drawn_by, ways_of, Embed};
use crate::parser::instance_kind;
use crate::render::{Note, Rendered};

axiom_records!(preview);

/// The preview of the file `uri` with the caret at `at` (an offset in UTF-16
/// units, as every span of the core).
pub fn preview(analysis: &Analysis, uri: &str, at: usize) -> Preview {
    let mut empty = Preview {
        roots: vec![],
        chosen: None,
        embed: None,
    };
    let Some(model) = analysis.model(uri) else {
        return empty;
    };
    let mut tops: Vec<_> = model
        .declarations
        .iter()
        .filter(|d| instance_kind(&d.kind) && d.scope.is_empty())
        .collect();
    tops.sort_by_key(|d| d.start);
    let mut embeds = vec![];
    for d in tops {
        let Some(embed) = drawn(analysis, d) else {
            continue;
        };
        empty.roots.push(Root {
            name: d.name.clone(),
            type_name: embed.ty.clone(),
            start: d.start,
            end: d.end,
        });
        embeds.push(embed);
    }
    let chosen = empty
        .roots
        .iter()
        .position(|r| at <= r.end)
        .or_else(|| empty.roots.len().checked_sub(1));
    if let Some(index) = chosen {
        empty.chosen = Some(index);
        empty.embed = Some(embeds.swap_remove(index));
    }
    empty
}

/// The declaration at the top of the file that the caret at `at` is in, or
/// the first that ends after it; after the last one, the last.
fn part_at<'a>(
    analysis: &'a Analysis,
    uri: &str,
    at: usize,
) -> Option<&'a crate::model::Declaration> {
    let model = analysis.model(uri)?;
    let mut tops: Vec<_> = model
        .declarations
        .iter()
        .filter(|d| d.scope.is_empty() && d.kind != "import")
        .collect();
    tops.sort_by_key(|d| d.start);
    tops.iter().find(|d| at <= d.end).or(tops.last()).copied()
}

pub(crate) fn root_of(d: &crate::model::Declaration) -> Root {
    let written = d
        .annotation
        .as_deref()
        .map(|a| {
            a.iter()
                .map(|t| t.text.as_str())
                .collect::<Vec<_>>()
                .join("")
        })
        .unwrap_or_else(|| d.kind.clone());
    Root {
        name: d.name.clone(),
        type_name: written,
        start: d.start,
        end: d.end,
    }
}

/// The views the editor has built in, as `axiom:views` declares them: each
/// function without a body, and the set it takes.
fn editor_views() -> Vec<(String, String)> {
    let Some(text) = crate::library::text_of("axiom:///views.axiom") else {
        return vec![];
    };
    let model = crate::parser::parse_source(crate::model::Source {
        uri: "axiom:///views.axiom".into(),
        text: text.into(),
        group: None,
    });
    model
        .declarations
        .iter()
        .filter(|f| f.kind == "function" && f.value.is_none())
        .map(|f| {
            let input = crate::flow::contract(f).input;
            let named = plain_path(&input).and_then(|p| p.last().cloned());
            (f.name.clone(), named.unwrap_or_default())
        })
        .collect()
}

/// Every part at the top of the file `uri`, in the order of the text, with
/// every way that draws it: first what draws its type, then the views of the
/// editor whose input it is. The editor takes the part at its caret as
/// `part_at` does.
pub fn ways(analysis: &Analysis, uri: &str) -> Vec<Ways> {
    let Some(model) = analysis.model(uri) else {
        return vec![];
    };
    let mut tops: Vec<_> = model
        .declarations
        .iter()
        .filter(|d| d.scope.is_empty() && d.kind != "import")
        .collect();
    tops.sort_by_key(|d| d.start);
    let views = editor_views();
    let solids: Vec<usize> = crate::solid::solids(analysis, uri)
        .solids
        .iter()
        .map(|s| s.start)
        .collect();
    tops.into_iter()
        .map(|d| {
            let mut ways: Vec<Way> = ways_of(analysis, d)
                .into_iter()
                .map(|(name, function)| Way {
                    name,
                    by: if function { "function" } else { "destination" },
                })
                .collect();
            for (name, input) in &views {
                let takes = match input.as_str() {
                    "Part" => true,
                    "Instance" => instance_kind(&d.kind),
                    "Routine" => d.kind == "function",
                    "Solid" => solids.contains(&d.start),
                    _ => false,
                };
                if takes && !ways.iter().any(|w| &w.name == name) {
                    ways.push(Way {
                        name: name.clone(),
                        by: "editor",
                    });
                }
            }
            Ways {
                part: Some(root_of(d)),
                ways,
            }
        })
        .collect()
}

/// The preview of the part at `at` drawn by the way `way`, a destination or
/// a function that draws its type.
pub fn preview_by(analysis: &Analysis, uri: &str, at: usize, way: &str) -> Preview {
    let Some(d) = part_at(analysis, uri, at) else {
        return Preview {
            roots: vec![],
            chosen: None,
            embed: None,
        };
    };
    Preview {
        roots: vec![root_of(d)],
        chosen: Some(0),
        embed: drawn_by(analysis, d, way),
    }
}

/// `axiom render <file>` without `--to`: the structure `view` (or the only
/// instance at the top of the file) written out by what draws its
/// type, as the preview draws it. What could not be written out is a note at
/// the structure.
pub fn render_shown(
    analysis: &Analysis,
    uri: &str,
    view: Option<&str>,
) -> Result<Rendered, String> {
    if let Some(result) = crate::artifact::for_cli(analysis, uri, view) {
        return result.map(|product| Rendered {
            text: product.written(),
            notes: vec![],
        });
    }
    let root = crate::render::pick(analysis, uri, view, "structure")?;
    let Some(embed) = drawn(analysis, root) else {
        return Err(format!(
            "Nothing draws the type of {}: write a function on it, or name a destination with --to.",
            root.name
        ));
    };
    if let Some(file) = &embed.renderer {
        return Err(format!(
            "{} is drawn by the component of {file}, which is not run here: name a destination with --to.",
            root.name
        ));
    }
    let mut text = embed.shown.unwrap_or_default();
    text.push('\n');
    let notes = embed
        .notes
        .into_iter()
        .map(|message| Note {
            uri: root.uri.clone(),
            start: root.start,
            end: root.end,
            code: "render",
            message,
        })
        .collect();
    Ok(Rendered { text, notes })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze;
    use crate::model::Source;

    fn preview_of(text: &str, at: usize) -> Preview {
        let analysis = analyze(vec![Source {
            uri: "file:///w/board.axiom".into(),
            text: text.into(),
            group: None,
        }]);
        preview(&analysis, "file:///w/board.axiom", at)
    }

    const BOARD: &str = "import { Column, Row, Title, Button, Chip } from \"axiom:ui\"\n\nColumn Board {\n    gap = lg\n    Row Head {\n        Title \"Machines\"\n        Button \"Check all\" {\n            tone = accent\n        }\n    }\n    Chip \"reachable\" {\n        tone = good\n    }\n}\n\nRow Second {\n    Button \"<Go>\" {\n        enabled = off\n    }\n}\n";

    #[test]
    fn a_structure_of_components_is_drawn_by_the_library() {
        let shown = preview_of(BOARD, 0);
        let names: Vec<_> = shown.roots.iter().map(|r| r.name.as_str()).collect();
        assert_eq!(names, ["Board", "Second"]);
        assert_eq!(shown.chosen, Some(0));
        let embed = shown.embed.unwrap();
        assert_eq!(embed.through.as_deref(), Some("Html"));
        assert!(embed.notes.is_empty(), "{:?}", embed.notes);
        let html = embed.shown.unwrap();
        assert!(html.starts_with("<!doctype html>"), "{html}");
        assert!(html.contains("<title>Board</title>"), "{html}");
        assert!(
            html.contains("<h2 class=\"ax-title ax-size-md\">Machines</h2>"),
            "{html}"
        );
        assert!(
            html.contains("class=\"ax-button ax-solid ax-tone-accent ax-size-md ax-width-fit\">Check all</button>"),
            "{html}"
        );
        assert!(html.contains("ax-chip ax-soft ax-tone-good"), "{html}");
        assert!(html.contains("gap: 20px"), "{html}");
    }

    #[test]
    fn every_way_that_draws_a_part_is_a_tab() {
        let text = "import { Column, Button } from \"axiom:ui\"\nimport { Destination } from \"axiom:render\"\n\nColumn Board {\n    Button Go\n}\n\nDestination Plain {\n    Column = \"[$children]\"\n    Button = \"<$name>\"\n}\n\ndouble: Number -> Number ! {}\n";
        let uri = "file:///w/ways.axiom";
        let analysis = analyze(vec![Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        }]);
        let all = ways(&analysis, uri);
        let named = |part: &str| -> Vec<(String, &'static str)> {
            all.iter()
                .find(|w| w.part.as_ref().is_some_and(|p| p.name == part))
                .map(|w| w.ways.iter().map(|w| (w.name.clone(), w.by)).collect())
                .unwrap_or_default()
        };
        // What draws its type first, its own file before the type's, then the
        // views of the editor that take it.
        assert_eq!(
            named("Board"),
            [
                ("Plain".to_string(), "destination"),
                ("Html".to_string(), "destination"),
                ("boxes".to_string(), "editor"),
                ("architecture".to_string(), "editor"),
                ("docs".to_string(), "editor"),
            ]
        );
        assert_eq!(
            named("double"),
            [
                ("boxes".to_string(), "editor"),
                ("workflow".to_string(), "editor"),
                ("docs".to_string(), "editor"),
            ]
        );
        // A tab draws the part by its way.
        let at = text.find("Column Board").unwrap();
        let plain = preview_by(&analysis, uri, at, "Plain").embed.unwrap();
        assert_eq!(plain.through.as_deref(), Some("Plain"));
        assert!(
            plain.shown.as_deref().unwrap_or("").contains("<Go>"),
            "{plain:?}"
        );
        let html = preview_by(&analysis, uri, at, "Html").embed.unwrap();
        assert_eq!(html.through.as_deref(), Some("Html"));
        assert!(preview_by(&analysis, uri, at, "Nothing").embed.is_none());
    }

    #[test]
    fn the_instance_at_the_caret_is_drawn() {
        let at = BOARD.find("Row Second").unwrap() + 5;
        let shown = preview_of(BOARD, at);
        assert_eq!(shown.chosen, Some(1));
        let html = shown.embed.unwrap().shown.unwrap();
        assert!(
            html.contains("ax-width-fit\" disabled=\"\">&lt;Go&gt;</button>"),
            "{html}"
        );
    }

    #[test]
    fn an_icon_is_drawn_before_the_text_and_none_is_nothing() {
        let text = "import { Row, Button, Chip, plus, check } from \"axiom:ui\"\nRow Bar {\n    padding = none\n    Button Add {\n        icon = plus\n    }\n    Chip Done {\n        icon = check\n    }\n    Button Plain\n}\n";
        let embed = preview_of(text, 0).embed.unwrap();
        assert!(embed.notes.is_empty(), "{:?}", embed.notes);
        let html = embed.shown.unwrap();
        // Each icon names its shapes after itself, so both stand in one page.
        assert!(html.contains("<g id=\"ax-plus-s0\">"), "{html}");
        assert!(html.contains("<g id=\"ax-check-s0\">"), "{html}");
        assert!(!html.contains("id=\"ax-s0\""), "{html}");
        // `none` is written as nothing, and `padding = none` stays a member of Space.
        assert!(html.contains("ax-width-fit\">Plain</button>"), "{html}");
        assert!(html.contains("ax-pad-none"), "{html}");
        assert_eq!(html.matches("<svg").count(), 2, "{html}");
    }

    #[test]
    fn ui_icons_render_in_both_destinations() {
        let uri = "file:///w/icons.axiom";
        let source = r#"import { UiIcon, Row, Button, Chip, Alert, plus, none } from "axiom:ui"
import { Icons } from "axiom:icons"
import { SwiftUI } from "axiom:swiftui"
packed: UiIcon = -> Icons.plus
empty: UiIcon = -> none
Row Tools {
    Button Add { icon = Icons.plus }
    Button Geometric { icon = plus }
    Button Again { icon = plus }
    Button Plain { icon = empty }
    Chip Alias { icon = packed }
    Alert Direct { icon = svg"<circle cx='12' cy='12' r='3'/>" }
}"#;
        let a = analyze(vec![Source {
            uri: uri.into(),
            text: source.into(),
            group: None,
        }]);
        assert!(
            a.findings.values().flatten().all(|f| f.severity != "error"),
            "{:?}",
            a.findings
        );
        let render = |target, name| {
            let out = crate::render::render(&a, uri, Some("Tools"), target, Some(name)).unwrap();
            assert!(out.notes.is_empty(), "{:?}", out.notes);
            out.text
        };
        let html = render("axiom:///ui.axiom", "Html");
        let swift = render("axiom:///swiftui.axiom", "SwiftUI");
        assert_eq!(html.matches("<svg").count(), 5);
        assert_eq!(swift.matches("AxiomIcon(encoded:").count(), 5);
        for output in [&html, &swift] {
            assert_eq!(output.matches("M12%205v14M5%2012h14").count(), 2);
        }
        let ids: Vec<_> = html
            .split("id=\"")
            .skip(1)
            .filter_map(|s| s.split_once('"'))
            .map(|(id, _)| id)
            .filter(|id| id.starts_with("ax-"))
            .collect();
        assert!(!ids.is_empty());
        assert_eq!(
            ids.len(),
            ids.iter().collect::<std::collections::HashSet<_>>().len()
        );
    }

    #[test]
    fn ui_icons_reject_values_without_drawing_provenance() {
        let uri = "file:///w/icons.axiom";
        for invalid in [
            "42",
            "true",
            r#""<path/>""#,
            r#"html"<p>x</p>""#,
            "wrong",
            r#"svg"<script/>""#,
        ] {
            let text = format!("import {{ Button }} from \"axiom:ui\"\nwrong: Text = \"hello\"\nButton Add {{ icon = {invalid} }}");
            let a = analyze(vec![Source {
                uri: uri.into(),
                text,
                group: None,
            }]);
            assert!(
                a.findings[uri].iter().any(|f| f.code == "invalid-value"),
                "{invalid}: {:?}",
                a.findings
            );
            let out =
                crate::render::render(&a, uri, Some("Add"), "axiom:///ui.axiom", Some("Html"))
                    .unwrap();
            assert!(
                out.notes.iter().any(|n| n.code == "render-value"),
                "{invalid}"
            );
            assert!(!out.text.contains("<svg"), "{invalid}");
        }
    }

    #[test]
    fn a_colour_and_an_address_of_the_library_are_drawn_as_they_are_written() {
        let text = "import { Column, Swatch, Link } from \"axiom:ui\"\nColumn Palette {\n    Swatch Sky {\n        color = \"#86d9ea\"\n    }\n    Swatch Leaf {\n        color = teal\n    }\n    Swatch Plain\n    Link Docs {\n        href = \"https://example.org/docs\"\n    }\n    Link Nowhere\n}\n";
        let embed = preview_of(text, 0).embed.unwrap();
        let html = embed.shown.unwrap();
        assert!(
            html.contains("<i style=\"background: #86d9ea\"></i>") && html.contains("Sky</span>"),
            "{html}"
        );
        assert!(
            html.contains("<i style=\"background: teal\"></i>") && html.contains("Leaf</span>"),
            "{html}"
        );
        // The default of a swatch is a colour of the set.
        assert!(
            html.contains("<i style=\"background: gray\"></i>") && html.contains("Plain</span>"),
            "{html}"
        );
        assert!(html.contains("href=\"https://example.org/docs\""), "{html}");
        // A link without an address says so; it is not made up.
        let notes: Vec<_> = embed.notes.iter().map(String::as_str).collect();
        assert_eq!(notes, ["Nowhere leaves href open."]);
    }

    #[test]
    fn the_same_colours_are_written_as_swiftui() {
        let text = "import { Column, Swatch } from \"axiom:ui\"\nimport { SwiftUI } from \"axiom:swiftui\"\nshow Column = SwiftUI\nshow Swatch = SwiftUI\nColumn Palette {\n    Swatch Sky {\n        color = \"#86d9ea\"\n    }\n    Swatch Leaf {\n        color = teal\n    }\n}\n";
        let embed = preview_of(text, 0).embed.unwrap();
        let swift = embed.shown.unwrap();
        assert!(
            swift.contains(".fill(Color(axiom: \"#86d9ea\"))"),
            "{swift}"
        );
        assert!(swift.contains(".fill(Color(axiom: \"teal\"))"), "{swift}");
        // The frame says what a Color of axiom:values is in SwiftUI.
        assert!(swift.contains("case \"teal\": self = .teal"), "{swift}");
        assert!(
            swift.contains("digits.map { c in \"\\(c)\\(c)\" }"),
            "{swift}"
        );
    }

    #[test]
    fn a_file_without_a_show_line_has_nothing_to_draw() {
        let shown = preview_of("Box\nBox One\n", 0);
        assert!(shown.roots.is_empty());
        assert!(shown.embed.is_none());
    }

    #[test]
    fn a_show_line_of_the_file_draws_a_component_its_own_way() {
        let text = "import { Button, Destination } from \"axiom:ui\"\nDestination Plain {\n    Button = '[$name]'\n}\nshow Button = Plain\nButton Go\n";
        let shown = preview_of(text, 0);
        let embed = shown.embed.unwrap();
        assert_eq!(embed.through.as_deref(), Some("Plain"));
        assert_eq!(embed.shown.as_deref(), Some("[Go]"));
    }
}
