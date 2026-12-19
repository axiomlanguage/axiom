//! Embeds: the value of a name, drawn as its type says
//! (docs/sketch/37-embeds.axiom, docs/sketch/56-hover.axiom).
//!
//! The editor shows the value of a name while the pointer rests on it
//! (`value_at`): on the name where it is given a value, on a name that
//! points at it, and on a name in the body of a function. Nothing in the
//! text asks for it; `show(name)`, `@show` and `show Type = Name` asked and
//! are retired (2026-12-10). What is shown is only a value: a text, a number, a
//! name, a formula, or an instance with what is written inside it. How it is
//! drawn is written for its type and named nowhere:
//!
//! - a function on the type, `dial: Angle -> Gauge ! {}`, whose result a
//!   destination of its file writes (crates/axiom-core/src/render.rs), or a
//!   component of a `.jsx` file the editor draws it with, or `html` of
//!   axiom:languages;
//! - else a destination with a text for the type: that text is the
//!   visualiser of the type;
//! - else what the editor has for a value of that shape (a colour, an
//!   address, a formula, anything else as it is written).
//!
//! The core only says what is drawn and what the destination writes; it
//! shows nothing and runs nothing that has an effect.
use crate::analysis::{plain_path, Analysis, Bounds};
use crate::imports::{import_uri, is_renderer};
use crate::model::{Declaration, DocumentModel, Span, Token};
use crate::parser::instance_kind;
use crate::render;
use crate::structure::text_of;

axiom_records!(embed);

/// The declaration with the same place as `found`, as the analysis holds it.
fn held<'a>(analysis: &'a Analysis, found: &Declaration) -> Option<&'a Declaration> {
    analysis.model(&found.uri).and_then(|m| {
        m.declarations
            .iter()
            .find(|d| d.start == found.start && d.path == found.path)
    })
}

/// The lines of a token list: each without its line break.
fn lines(tokens: &[Token]) -> Vec<&[Token]> {
    tokens
        .split(|t| t.kind == "newline")
        .filter(|line| !line.is_empty())
        .collect()
}

fn describe(analysis: &Analysis, d: &Declaration, at: Span) -> Embed {
    describe_as(analysis, d, d, at)
}

/// What `d` holds, shown as a value of the set `typed` is annotated with: the
/// same declaration, or the field of a type that `d` fills in an instance.
fn describe_as(analysis: &Analysis, d: &Declaration, typed: &Declaration, at: Span) -> Embed {
    let holds: Vec<_> = d
        .value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline")
        .collect();
    let (value, value_at, quoted) = match holds.as_slice() {
        [t] if t.kind == "string" => (
            render::text_of(t),
            Some(Span {
                start: t.start,
                end: t.end,
            }),
            true,
        ),
        [t] if t.kind == "id" || t.kind == "number" => (
            Some(t.text.clone()),
            Some(Span {
                start: t.start,
                end: t.end,
            }),
            false,
        ),
        // A number below zero is two words and one value.
        [sign, t] if sign.text == "-" && t.kind == "number" && t.start == sign.end => (
            Some(format!("-{}", t.text)),
            Some(Span {
                start: sign.start,
                end: t.end,
            }),
            false,
        ),
        _ => (None, None, false),
    };
    let math = match holds.as_slice() {
        [t] => crate::foreign::parts(t)
            .filter(|(tag, _)| *tag == "latex")
            .map(|(_, body)| body.to_owned()),
        _ => None,
    };
    // A value of a body depends on what the function is given: it is shown as
    // its source and not worked out.
    let local = d.kind == "local" || d.scope.iter().any(|s| s.starts_with('@'));
    let expression = if (d.kind == "value" || d.kind == "local")
        && value.is_none()
        && math.is_none()
        && !holds.is_empty()
    {
        let source = text_of(d.value.as_deref().unwrap_or_default());
        let mut chars = source.chars();
        let mut concise = chars.by_ref().take(160).collect::<String>();
        if chars.next().is_some() {
            concise.push('…');
        }
        Some(concise)
    } else {
        None
    };
    // A value that is arithmetic or a call of a function without effects is
    // worked out (docs/sketch/43-show.axiom, point 4); what is worked out is
    // shown and has no place to be written to.
    let (mut value, mut quoted) = (value, quoted);
    let mut worked_out = false;
    let mut notes = vec![];
    if expression.is_some() && !local {
        use crate::evaluate::{work_out, Outcome, Value};
        match work_out(analysis, d) {
            Outcome::Worked(v) => {
                quoted = matches!(v, Value::Text(_));
                value = Some(v.said());
                worked_out = true;
            }
            Outcome::Stopped(why) => notes.push(why),
            Outcome::NotWorked => {}
        }
    }
    Embed {
        name: d.name.clone(),
        path: d.path.join("."),
        at,
        start: d.start,
        end: d.end,
        ty: text_of(typed.annotation.as_deref().unwrap_or_default()),
        value,
        value_at,
        quoted,
        choices: typed
            .annotation
            .as_deref()
            .and_then(|annotation| analysis.finite_values(annotation, typed))
            .unwrap_or_default(),
        bounds: typed
            .annotation
            .as_deref()
            .and_then(|annotation| analysis.bounds(annotation, typed)),
        through: None,
        renderer: None,
        renderer_from: None,
        shown: None,
        expression,
        math,
        fields: vec![],
        worked_out,
        notes,
    }
}

/// An instance that no destination or component shows is shown by its fields.
fn with_fields(analysis: &Analysis, d: &Declaration, embed: &mut Embed) {
    if embed.through.is_none() && embed.renderer.is_none() {
        embed.fields = fields(analysis, d, &embed.at);
    }
}

/// The fields of the type an instance is one of, each shown as an embed of its
/// own: what the instance writes for it, where it is written and can be
/// changed, or else the default of the type, which is shown and is not
/// written from here (a change would belong to every instance).
fn fields(analysis: &Analysis, d: &Declaration, at: &Span) -> Vec<Embed> {
    if !instance_kind(&d.kind) {
        return vec![];
    }
    let (Some(model), Some(path)) = (
        analysis.model(&d.uri),
        d.annotation.as_deref().and_then(plain_path),
    ) else {
        return vec![];
    };
    let found = analysis.named(&path, d);
    let [ty] = found.as_slice() else {
        return vec![];
    };
    let Some(types) = analysis.model(&ty.uri) else {
        return vec![];
    };
    types
        .declarations
        .iter()
        .filter(|f| f.kind == "value" && f.scope == ty.path)
        .map(|f| {
            let written = model
                .declarations
                .iter()
                .find(|w| w.kind == "value" && w.scope == d.path && w.name == f.name);
            let mut field = describe_as(analysis, written.unwrap_or(f), f, at.clone());
            field.path = format!("{}.{}", d.path.join("."), f.name);
            if written.is_none() {
                field.value_at = None;
                field.notes.push(format!("From {}.", ty.name));
            }
            field
        })
        .collect()
}

/// The renderer the type of `d` has, from a line `show Type = Renderer` of
/// the file that can be seen from `d` (docs/sketch/43-show.axiom). The rule
/// in the deepest scope wins, as a name does; two in that scope say nothing
/// and the row says why. Rules said in another file are not read yet.
fn by_type(analysis: &Analysis, uri: &str, d: &Declaration, embed: &mut Embed) {
    by_type_as(analysis, uri, d, embed, false, None);
    // A text written `markdown"…"` says its language itself: without a type
    // that says who shows it, it is shown as Markdown is
    // (docs/sketch/53-languages.axiom).
    if embed.through.is_none() && embed.renderer.is_none() && embed.notes.is_empty() {
        if let Some(("markdown", body)) = literal(d) {
            embed.through = Some("html".into());
            embed.shown = Some(as_html(&body));
            embed.expression = None;
        }
    }
}

/// The text `d` holds, when it is one literal: its language (the word before
/// its quotes, empty for a plain text) and its text.
fn literal(d: &Declaration) -> Option<(&str, String)> {
    let holds: Vec<_> = d
        .value
        .iter()
        .flatten()
        .filter(|t| t.kind != "newline")
        .collect();
    match holds.as_slice() {
        [t] if t.kind == "foreign" => {
            crate::foreign::parts(t).map(|(tag, body)| (tag, body.to_owned()))
        }
        [t] if t.kind == "string" => render::text_of(t).map(|text| ("", text)),
        _ => None,
    }
}

/// Markdown written out as HTML, in one element, so that an editor knows it
/// for a document (crates/axiom-core/src/markdown.rs).
fn as_html(markdown: &str) -> String {
    format!(
        "<div class=\"markdown\">\n{}</div>",
        crate::markdown::html(markdown)
    )
}

/// The translation the core has built in: `html` of axiom:languages, with no body.
fn built_in(f: &Declaration) -> bool {
    f.uri == "axiom:///languages.axiom" && f.name == "html" && f.value.is_none()
}

/// A function of the standard library that turns one language into another
/// and has no body: the core has it built in (docs/sketch/53-languages.axiom).
/// The translation of what `d` holds, or why there is none.
fn translated(d: &Declaration, f: &Declaration) -> Option<Result<String, String>> {
    if !built_in(f) {
        return None;
    }
    Some(match literal(d) {
        Some(("" | "markdown", text)) => Ok(as_html(&text)),
        Some((tag, _)) => Err(format!(
            "html reads Markdown; this text is written in {tag}."
        )),
        None => Err("html reads a text that is written here, in quotes.".into()),
    })
}

/// `by_type`, for one instance alone when `alone` (the face of a box of a
/// diagram, docs/sketch/45-hierarchy.axiom): `$children` writes nothing.
///
/// A type is drawn by what is written for it, found and named nowhere
/// (docs/sketch/56-hover.axiom, 2026-12-10): a function
/// on the type, else a destination with a text for it. This file is asked
/// first, then the file that writes the type. A set that is another by name,
/// `Doc = Markdown`, is drawn as that one is.
fn by_type_as(
    analysis: &Analysis,
    uri: &str,
    d: &Declaration,
    embed: &mut Embed,
    alone: bool,
    way: Option<&str>,
) {
    let Some(path) = d.annotation.as_deref().and_then(plain_path) else {
        return;
    };
    let found = analysis.named(&path, d);
    let [ty] = found.as_slice() else {
        return;
    };
    let mut ty = ty.clone();
    for _ in 0..8 {
        match drawer(analysis, uri, d, &ty, way) {
            Ok(Some(Drawer::Function(f))) => return draw_with(analysis, d, &f, embed),
            Ok(Some(Drawer::Destination(to))) => {
                let name = to.name.clone();
                return render_destination(analysis, d, embed, name, &[to], alone);
            }
            Err(names) => {
                return embed.notes.push(format!(
                    "{} each draw {}; none is used.",
                    names.join(" and "),
                    ty.name
                ))
            }
            Ok(None) => {}
        }
        let Some(other) = ty.value.as_deref().and_then(plain_path) else {
            return;
        };
        match analysis.named(&other, &ty).as_slice() {
            [next] => ty = next.clone(),
            _ => return,
        }
    }
}

/// What draws a type: a function on it, or a destination with a text for it.
enum Drawer {
    Function(Declaration),
    Destination(Declaration),
}

/// The function or the destination that draws `ty`, seen from the file of
/// `uri` (where `from` is written), then from the file that writes `ty`;
/// the names of all of them when one file has more than one. A destination a
/// file imports is one of its own.
fn drawer(
    analysis: &Analysis,
    uri: &str,
    from: &Declaration,
    ty: &Declaration,
    way: Option<&str>,
) -> Result<Option<Drawer>, Vec<String>> {
    // One way chosen by its name: the tab of the editor's picture.
    if let Some(way) = way {
        return Ok(drawers(analysis, uri, from, ty)
            .into_iter()
            .find(|drawer| match drawer {
                Drawer::Function(f) => f.name == way,
                Drawer::Destination(to) => to.name == way,
            }));
    }
    let mut files = vec![(uri, from)];
    if ty.uri != uri {
        files.push((ty.uri.as_str(), ty));
    }
    for (file, seen_from) in files {
        let Some(model) = analysis.model(file) else {
            continue;
        };
        let destinations: Vec<Declaration> = seen(analysis, model, seen_from)
            .into_iter()
            .filter(|to| writes_type(analysis, uri, ty, to))
            .collect();
        let functions: Vec<&Declaration> = model
            .declarations
            .iter()
            .filter(|f| f.kind == "function" && draws(analysis, f, ty))
            .filter(|f| !mapping(analysis, uri, f, &destinations))
            .collect();
        match functions.as_slice() {
            [] => {}
            [one] => return Ok(Some(Drawer::Function((*one).clone()))),
            several => return Err(several.iter().map(|f| f.name.clone()).collect()),
        }
        match destinations.as_slice() {
            [] => {}
            [one] => return Ok(Some(Drawer::Destination(one.clone()))),
            several => return Err(several.iter().map(|to| to.name.clone()).collect()),
        }
    }
    Ok(None)
}

/// Whether the destination `to` writes `ty`, seen from the file `uri`: it
/// has a text for it, or it writes whole pages (it has a `frame`) and `ty`
/// is a type of a library that is mapped onto `to` by a function
/// (docs/sketch/70-library.axiom), in the file of the type or in the file
/// of the destination (docs/sketch/75-swiftui.axiom).
fn writes_type(analysis: &Analysis, uri: &str, ty: &Declaration, to: &Declaration) -> bool {
    if has_text(analysis, to, &ty.name) {
        return true;
    }
    ty.uri != uri
        && has_text(analysis, to, "frame")
        && [ty.uri.as_str(), to.uri.as_str()].iter().any(|file| {
            analysis.model(file).is_some_and(|m| {
                m.declarations.iter().any(|f| {
                    f.kind == "function"
                        && f.value.is_some()
                        && draws(analysis, f, ty)
                        && reaches(analysis, f, to, 0)
                })
            })
        })
}

/// Whether `f` is how a library maps a type of its own onto one of
/// `destinations` that writes whole pages: then the destination draws the
/// type, with the values of the file and what its events do, and the
/// function is no way of its own. A function in the file that uses the
/// type stays one, and so does one whose result a destination without a
/// frame writes.
fn mapping(analysis: &Analysis, uri: &str, f: &Declaration, destinations: &[Declaration]) -> bool {
    f.uri != uri
        && f.value.is_some()
        && destinations
            .iter()
            .any(|to| has_text(analysis, to, "frame") && reaches(analysis, f, to, 0))
}

/// Whether `to` has a text for what `f` gives, or for what the function on
/// that gives in turn.
fn reaches(analysis: &Analysis, f: &Declaration, to: &Declaration, depth: usize) -> bool {
    let Some(output) = plain_path(&crate::flow::contract(f).output) else {
        return false;
    };
    let found = analysis.named(&output, f);
    let [made] = found.as_slice() else {
        return false;
    };
    if has_text(analysis, to, &made.name) {
        return true;
    }
    depth < 8
        && [f.uri.as_str(), made.uri.as_str(), to.uri.as_str()]
            .iter()
            .any(|file| {
                analysis.model(file).is_some_and(|m| {
                    m.declarations.iter().any(|g| {
                        g.kind == "function"
                            && g.value.is_some()
                            && draws(analysis, g, made)
                            && reaches(analysis, g, to, depth + 1)
                    })
                })
            })
}

/// Every function and destination that draws `ty`, seen from the file of
/// `uri` and from the file that writes `ty`, each once.
fn drawers(analysis: &Analysis, uri: &str, from: &Declaration, ty: &Declaration) -> Vec<Drawer> {
    let mut files = vec![(uri, from)];
    if ty.uri != uri {
        files.push((ty.uri.as_str(), ty));
    }
    let mut out: Vec<Drawer> = vec![];
    let mut names: Vec<String> = vec![];
    for (file, seen_from) in files {
        let Some(model) = analysis.model(file) else {
            continue;
        };
        let destinations: Vec<Declaration> = seen(analysis, model, seen_from)
            .into_iter()
            .filter(|to| writes_type(analysis, uri, ty, to))
            .collect();
        for f in model
            .declarations
            .iter()
            .filter(|f| f.kind == "function" && draws(analysis, f, ty))
            .filter(|f| !mapping(analysis, uri, f, &destinations))
        {
            if !names.contains(&f.name) {
                names.push(f.name.clone());
                out.push(Drawer::Function(f.clone()));
            }
        }
        for to in destinations {
            if !names.contains(&to.name) {
                names.push(to.name.clone());
                out.push(Drawer::Destination(to));
            }
        }
    }
    out
}

/// The names of every function and destination that draws the type of `d`,
/// along the names its type stands for, and whether each is a function.
pub(crate) fn ways_of(analysis: &Analysis, d: &Declaration) -> Vec<(String, bool)> {
    let Some(path) = d.annotation.as_deref().and_then(plain_path) else {
        return vec![];
    };
    let found = analysis.named(&path, d);
    let [ty] = found.as_slice() else {
        return vec![];
    };
    let mut ty = ty.clone();
    for _ in 0..8 {
        let found = drawers(analysis, &d.uri, d, &ty);
        if !found.is_empty() {
            return found
                .into_iter()
                .map(|drawer| match drawer {
                    Drawer::Function(f) => (f.name, true),
                    Drawer::Destination(to) => (to.name, false),
                })
                .collect();
        }
        let Some(other) = ty.value.as_deref().and_then(plain_path) else {
            break;
        };
        match analysis.named(&other, &ty).as_slice() {
            [next] => ty = next.clone(),
            _ => break,
        }
    }
    vec![]
}

/// `d` drawn by the way named `way`, a function or a destination that draws
/// its type (`ways_of`).
pub(crate) fn drawn_by(analysis: &Analysis, d: &Declaration, way: &str) -> Option<Embed> {
    let at = Span {
        start: d.start,
        end: d.end,
    };
    let mut embed = describe(analysis, d, at);
    by_type_as(analysis, &d.uri, d, &mut embed, false, Some(way));
    embed.through.as_ref()?;
    embed.fields = vec![];
    Some(embed)
}

/// The destinations and visualisers at the top of a file.
pub(crate) fn destinations(model: &DocumentModel) -> impl Iterator<Item = &Declaration> {
    model.declarations.iter().filter(|to| {
        instance_kind(&to.kind)
            && to.scope.is_empty()
            && to
                .annotation
                .as_deref()
                .and_then(plain_path)
                .is_some_and(|p| p == ["Destination"] || p == ["Visualiser"])
    })
}

/// The destinations a file can write with, seen from `from` (a declaration
/// of that file): those at its top, and those it imports.
fn seen(analysis: &Analysis, model: &DocumentModel, from: &Declaration) -> Vec<Declaration> {
    let mut out: Vec<Declaration> = destinations(model).cloned().collect();
    for import in &model.imports {
        for binding in import.bindings.iter().filter(|b| b.kind != "document") {
            if let [to] = analysis
                .named(std::slice::from_ref(&binding.local), from)
                .as_slice()
            {
                let known = out.iter().any(|o| o.uri == to.uri && o.start == to.start);
                let destination = analysis.model(&to.uri).is_some_and(|m| {
                    destinations(m).any(|d| d.start == to.start && d.path == to.path)
                });
                if destination && !known {
                    out.push(to.clone());
                }
            }
        }
    }
    out
}

/// Whether the destination `to` has a text for the type named `word`: a
/// block of words named after a set (`Words Paint { … }`) is no text for it.
pub(crate) fn has_text(analysis: &Analysis, to: &Declaration, word: &str) -> bool {
    analysis.model(&to.uri).is_some_and(|m| {
        m.declarations
            .iter()
            .any(|t| t.scope == to.path && t.name == word && !instance_kind(&t.kind))
    })
}

/// The function that draws `ty` where a destination has no text for it
/// (docs/sketch/64-components.axiom): one with a body, seen from the files
/// `from` in their order (the file of the part, then the file of the
/// destination, docs/sketch/75-swiftui.axiom) and then from the file that
/// writes `ty`. All of them when one file has more than one: the
/// destination then says which it can write
/// (docs/sketch/66-mappings.axiom).
pub(crate) fn function_on(
    analysis: &Analysis,
    from: &[&str],
    ty: &Declaration,
) -> Result<Option<Declaration>, Vec<Declaration>> {
    let mut files: Vec<&str> = vec![];
    for file in from.iter().copied().chain([ty.uri.as_str()]) {
        if !files.contains(&file) {
            files.push(file);
        }
    }
    for file in files {
        let Some(model) = analysis.model(file) else {
            continue;
        };
        let functions: Vec<&Declaration> = model
            .declarations
            .iter()
            .filter(|f| f.kind == "function" && f.value.is_some() && draws(analysis, f, ty))
            .filter(|f| {
                let output = plain_path(&crate::flow::contract(f).output).unwrap_or_default();
                renderer(analysis, &f.uri, &f.scope, &output).is_none()
            })
            .collect();
        match functions.as_slice() {
            [] => {}
            [one] => return Ok(Some((*one).clone())),
            several => return Err(several.iter().map(|f| (*f).clone()).collect()),
        }
    }
    Ok(None)
}

/// Whether `f` draws `ty` (docs/sketch/56-hover.axiom): one input of the
/// type, no effects (`! {}`), and a result that is drawn: a type a
/// destination of its file has a text for, a component of a `.jsx` file it
/// imports, a translation the core has built in (`html`), or a type another
/// function draws (docs/sketch/64-components.axiom).
fn draws(analysis: &Analysis, f: &Declaration, ty: &Declaration) -> bool {
    draws_within(analysis, f, ty, 0)
}

fn draws_within(analysis: &Analysis, f: &Declaration, ty: &Declaration, depth: usize) -> bool {
    let same = |t: &Declaration| t.uri == ty.uri && t.start == ty.start && t.path == ty.path;
    let contract = crate::flow::contract(f);
    if !contract.says_effects || !contract.effects.is_empty() {
        return false;
    }
    let (Some(input), Some(output)) = (plain_path(&contract.input), plain_path(&contract.output))
    else {
        return false;
    };
    if !matches!(analysis.named(&input, f).as_slice(), [t] if same(t)) {
        return false;
    }
    if built_in(f)
        || renderer(analysis, &f.uri, &f.scope, &output).is_some()
        || writes(analysis, f, output.last().map_or("", |w| w.as_str()))
    {
        return true;
    }
    // What it gives is itself drawn by a function, in its file or in the
    // file that writes that type.
    let found = analysis.named(&output, f);
    let [made] = found.as_slice() else {
        return false;
    };
    if depth >= 8 || made.kind != "set" || same(made) {
        return false;
    }
    [f.uri.as_str(), made.uri.as_str()].iter().any(|file| {
        analysis.model(file).is_some_and(|m| {
            m.declarations
                .iter()
                .any(|g| g.kind == "function" && draws_within(analysis, g, made, depth + 1))
        })
    })
}

/// `d` drawn by the function `f` that draws its type.
fn draw_with(analysis: &Analysis, d: &Declaration, f: &Declaration, embed: &mut Embed) {
    let contract = crate::flow::contract(f);
    let output = plain_path(&contract.output).unwrap_or_default();
    // A component of a `.jsx` file draws it in the editor.
    if let Some(file) = renderer(analysis, &f.uri, &f.scope, &output) {
        embed.through = Some(output.join("."));
        embed.renderer = Some(file);
        embed.renderer_from = Some(f.uri.clone());
        return;
    }
    match translated(d, f) {
        Some(Ok(html)) => {
            embed.through = Some(f.name.clone());
            embed.shown = Some(html);
            embed.expression = None;
        }
        Some(Err(why)) => {
            embed.through = Some(f.name.clone());
            embed.notes.push(why);
        }
        None => written_show(analysis, &f.uri, d, f, embed, f.name.clone()),
    }
}

/// Whether a destination the file of `f` can write with has a text for
/// the type named `word`: what a visualisation gives is written by it.
fn writes(analysis: &Analysis, f: &Declaration, word: &str) -> bool {
    let Some(model) = analysis.model(&f.uri) else {
        return false;
    };
    seen(analysis, model, f)
        .iter()
        .any(|to| has_text(analysis, to, word))
}

/// A field deeper in an instance, `place.x` of `place = Point { x = 3 }`,
/// shown as a field of its own when the text writes it as one value; its
/// place is the value inside the braces. Nothing when the text does not
/// write it, or writes it as more than one value.
fn deeper(analysis: &Analysis, d: &Declaration, path: &str, at: &Span) -> Option<Embed> {
    let model = analysis.model(&d.uri)?;
    let steps: Vec<&str> = path.split('.').collect();
    let written = model
        .declarations
        .iter()
        .find(|w| w.kind == "value" && w.scope == d.path && w.name == steps[0])?;
    let held = written.value.as_ref()?;
    let (from, to) = (held.first()?.start, held.last()?.end);
    // The tokens of the text, with the ends of lines that part the fields.
    let mut tokens: Vec<&Token> = model
        .tokens
        .iter()
        .filter(|t| t.start >= from && t.end <= to)
        .collect();
    // The field of the type at each step says what the next step is in.
    let mut typed = field_of(analysis, d, d.annotation.as_deref()?, steps[0])?;
    for step in &steps[1..] {
        let open = tokens.iter().position(|t| t.text == "{")?;
        let mut depth = 0usize;
        let mut close = None;
        for (i, t) in tokens.iter().enumerate().skip(open) {
            match t.text.as_str() {
                "{" => depth += 1,
                "}" => {
                    depth -= 1;
                    if depth == 0 {
                        close = Some(i);
                        break;
                    }
                }
                _ => {}
            }
        }
        let inside = &tokens[open + 1..close?];
        let mut parts = vec![];
        let (mut depth, mut start) = (0usize, 0);
        for (i, t) in inside.iter().enumerate() {
            match t.text.as_str() {
                "{" | "(" | "[" => depth += 1,
                "}" | ")" | "]" => depth = depth.saturating_sub(1),
                _ if depth == 0 && (t.kind == "newline" || t.text == ",") => {
                    parts.push(&inside[start..i]);
                    start = i + 1;
                }
                _ => {}
            }
        }
        parts.push(&inside[start..]);
        let part = parts
            .into_iter()
            .find(|p| p.len() > 2 && p[0].text == *step && p[1].text == "=")?;
        tokens = part[2..].to_vec();
        typed = field_of(analysis, &typed, typed.annotation.as_deref()?, step)?;
    }
    let mut value = typed.clone();
    value.value = Some(tokens.into_iter().cloned().collect());
    let mut field = describe_as(analysis, &value, &typed, at.clone());
    field.value_at.as_ref()?;
    field.name = path.to_string();
    field.path = format!("{}.{path}", d.path.join("."));
    Some(field)
}

/// The field `name` of the type that `annotation` names, as seen from `from`.
fn field_of(
    analysis: &Analysis,
    from: &Declaration,
    annotation: &[Token],
    name: &str,
) -> Option<Declaration> {
    let found = analysis.named(&plain_path(annotation)?, from);
    let [ty] = found.as_slice() else {
        return None;
    };
    analysis
        .model(&ty.uri)?
        .declarations
        .iter()
        .find(|f| f.kind == "value" && f.scope == ty.path && f.name == name)
        .cloned()
}

/// A `show` written in Axiom: a function from the value to a structure
/// (docs/sketch/43-show.axiom, point 5). The structure is written out
/// through the one destination of the file (an instance of `Destination` or
/// `Visualiser` at its top), or as Axiom text when there is
/// none or more than one. What it gives is looked at and not changed; a
/// field of the value that it names as it is (`r.level`) is offered below
/// it, written to its own place in the text.
fn written_show(
    analysis: &Analysis,
    uri: &str,
    d: &Declaration,
    f: &Declaration,
    embed: &mut Embed,
    name: String,
) {
    use crate::evaluate::{shown_by, Outcome, Value};
    embed.through = Some(name.clone());
    embed.value_at = None;
    embed.worked_out = true;
    let (outcome, named) = shown_by(analysis, f, d);
    // The fields the structure names as they are can be written back, each
    // to its own place in the text (point 5); what is computed cannot.
    let mut top = fields(analysis, d, &embed.at);
    embed.fields = named
        .iter()
        .filter_map(|path| match path.split_once('.') {
            None => top
                .iter()
                .position(|field| field.name == *path)
                .map(|i| top.remove(i)),
            Some(_) => deeper(analysis, d, path, &embed.at),
        })
        .collect();
    let value = match outcome {
        Outcome::Worked(value) => value,
        Outcome::Stopped(why) => return embed.notes.push(why),
        Outcome::NotWorked => {
            return embed.notes.push(format!(
                "{name} is written in a way that is not worked out yet."
            ))
        }
    };
    if !matches!(value, Value::Instance { .. }) {
        embed.shown = Some(value.said());
        return;
    }
    // The destinations of the file of the function, and those it imports.
    let seen_here: Vec<Declaration> = analysis
        .model(uri)
        .map(|m| seen(analysis, m, f))
        .unwrap_or_default();
    let destinations: Vec<&Declaration> = seen_here.iter().collect();
    // With more than one, the one that has a text for the type of the
    // structure writes it; two or more such say so and write nothing.
    let Value::Instance { ty, .. } = &value else {
        return;
    };
    let word = ty.rsplit('.').next().unwrap_or(ty);
    let speaking: Vec<_> = destinations
        .iter()
        .copied()
        .filter(|to| {
            analysis.model(&to.uri).is_some_and(|m| {
                m.declarations
                    .iter()
                    .any(|t| t.scope == to.path && t.name == word)
            })
        })
        .collect();
    let to = match (destinations.as_slice(), speaking.as_slice()) {
        (_, [to]) | ([to], _) => *to,
        (_, []) => {
            embed.shown = Some(value.said());
            return;
        }
        (_, several) => {
            let names: Vec<_> = several.iter().map(|to| to.name.as_str()).collect();
            embed.notes.push(format!(
                "{} have a text for {word}; none is chosen.",
                names.join(" and ")
            ));
            embed.shown = Some(value.said());
            return;
        }
    };
    match render::through_value(analysis, &value, d, to) {
        Ok(rendered) => {
            embed
                .notes
                .extend(rendered.notes.into_iter().map(|n| n.message));
            embed.shown = Some(without_terminator(rendered.text));
        }
        Err(why) => {
            embed.notes.push(why);
            embed.shown = Some(value.said());
        }
    }
}

// Renderer::done contributes one newline. The preview may add it
// back, so preserve every space and empty position preceding it.
fn without_terminator(mut text: String) -> String {
    if text.ends_with('\n') {
        text.pop();
    }
    text
}

/// How an instance is drawn as a box of a diagram (docs/sketch/45-hierarchy.axiom,
/// point 7): what the `show` line of its type gives for it alone, as under
/// `show(name)`. `None` when no `show` line names its type.
pub(crate) fn face(analysis: &Analysis, d: &Declaration) -> Option<Embed> {
    let at = Span {
        start: d.start,
        end: d.end,
    };
    let mut embed = describe(analysis, d, at);
    by_type_as(analysis, &d.uri, d, &mut embed, true, None);
    embed.through.as_ref()?;
    // A face is looked at in the diagram; its fields are written in the text.
    embed.fields = vec![];
    Some(embed)
}

/// Whether `d` gives a value: a name given one, or an instance. A set
/// written as a value, `Tone = {plain, loud}`, is a type, named with a
/// capital as types are, and gives none.
fn is_value(d: &Declaration) -> bool {
    (d.kind == "value" || instance_kind(&d.kind)) && !d.name.starts_with(|c: char| c.is_uppercase())
}

/// Every value of the file `uri` drawn as its type says, in the order of
/// the text: what a name in a namespace, a project or the top of the file is
/// given, and every instance; not the fields of an instance, a destination or
/// what a function holds. A page that has no pointer to rest on a name shows
/// them as rows (the site's playground); the editor asks `value_at`.
pub fn values(analysis: &Analysis, uri: &str) -> Vec<Embed> {
    let Some(model) = analysis.model(uri) else {
        return vec![];
    };
    given(model)
        .into_iter()
        .map(|(d, at)| {
            let mut embed = describe(analysis, d, at);
            by_type(analysis, uri, d, &mut embed);
            with_fields(analysis, d, &mut embed);
            embed
        })
        .collect()
}

/// The values `values` draws, each with its name where it is given: what a
/// name in a namespace, a project or the top of the file is given, and every
/// instance; not a field of a type or of an instance, nor a destination.
fn given(model: &DocumentModel) -> Vec<(&Declaration, Span)> {
    let top = |d: &Declaration| {
        d.scope.is_empty()
            || model
                .declarations
                .iter()
                .find(|o| o.path == d.scope)
                .is_some_and(|o| o.kind == "namespace" || o.kind == "project")
    };
    let destination = |d: &Declaration| destinations(model).any(|to| std::ptr::eq(to, d));
    model
        .declarations
        .iter()
        .filter(|d| is_value(d) && top(d) && !destination(d))
        .map(|d| {
            let at = model
                .tokens
                .iter()
                .find(|t| t.start >= d.start && t.text == d.name)
                .map_or(
                    Span {
                        start: d.start,
                        end: d.end,
                    },
                    |t| Span {
                        start: t.start,
                        end: t.end,
                    },
                );
            (d, at)
        })
        .collect()
}

/// Every value of the file `uri` that something draws, in the order of the
/// text. Nothing is worked out here: what draws a value is only found, as
/// `by_type` finds it (this file, then the file of the type; a set that is
/// another by name is drawn as that one is). Two that draw one type draw
/// nothing, and the value has no sign.
pub fn signs(analysis: &Analysis, uri: &str) -> Vec<Drawn> {
    let Some(model) = analysis.model(uri) else {
        return vec![];
    };
    given(model)
        .into_iter()
        .filter_map(|(d, at)| {
            let by = drawn_by_name(analysis, uri, d)?;
            Some(Drawn {
                name: d.name.clone(),
                path: d.path.join("."),
                at,
                by,
            })
        })
        .collect()
}

/// The name of what draws `d`, found as `by_type_as` finds it.
fn drawn_by_name(analysis: &Analysis, uri: &str, d: &Declaration) -> Option<String> {
    let path = d.annotation.as_deref().and_then(plain_path)?;
    let found = analysis.named(&path, d);
    let [ty] = found.as_slice() else {
        return None;
    };
    let mut ty = ty.clone();
    for _ in 0..8 {
        match drawer(analysis, uri, d, &ty, None) {
            Ok(Some(Drawer::Function(f))) => return Some(f.name),
            Ok(Some(Drawer::Destination(to))) => return Some(to.name),
            Err(_) => return None,
            Ok(None) => {}
        }
        let other = ty.value.as_deref().and_then(plain_path)?;
        match analysis.named(&other, &ty).as_slice() {
            [next] => ty = next.clone(),
            _ => return None,
        }
    }
    None
}

/// The function whose body `word` stands in, when that body is kept as the
/// value of a function written as a contract.
fn body_around<'m>(model: &'m DocumentModel, word: &Token) -> Option<&'m Declaration> {
    model
        .declarations
        .iter()
        .filter(|d| d.kind == "function")
        .find(|d| {
            let value = d.value.as_deref().unwrap_or_default();
            value.first().is_some_and(|t| t.start <= word.start)
                && value.last().is_some_and(|t| t.end >= word.end)
        })
}

/// The last line of `lines` (the lines up to a place, in order) inside the
/// body around `word` that gives the name `word` a value, as a declaration of
/// that body.
fn given_in_body(model: &DocumentModel, lines: &[&[Token]], word: &Token) -> Option<Declaration> {
    let function = body_around(model, word)?;
    let from = function.value.as_deref()?.first()?.start;
    let given = lines
        .iter()
        .rev()
        .take_while(|l| l[0].start >= from)
        .find(|l| l.len() > 2 && l[0].text == word.text && l[1].text == "=")?;
    Some(Declaration {
        start: given[0].start,
        end: given[given.len() - 1].end,
        name: word.text.clone(),
        path: vec![function.name.clone(), word.text.clone()],
        scope: function.path.clone(),
        kind: "local".into(),
        uri: model.source.uri.clone(),
        group: model.source.group.clone().unwrap_or_default(),
        annotation: None,
        value: Some(given[2..].to_vec()),
    })
}

/// What the name at `offset` of the file `uri` stands for, drawn as its type
/// says: the editor shows it while the pointer rests on the name
/// (docs/sketch/56-hover.axiom). The name where a value is given, a name that
/// points at a value, or a name of the body of a function; `None` for
/// anything else (a type, a function, a word of the language).
pub fn value_at(analysis: &Analysis, uri: &str, offset: usize) -> Option<Embed> {
    let model = analysis.model(uri)?;
    let word = model
        .tokens
        .iter()
        .find(|t| t.kind == "id" && t.start <= offset && offset < t.end)?;
    let at = Span {
        start: word.start,
        end: word.end,
    };
    let shown = is_value;
    // The name a declaration gives.
    let own = model
        .declarations
        .iter()
        .filter(|d| shown(d) && d.name == word.text && d.start <= word.start && word.end <= d.end)
        .filter(|d| {
            model
                .tokens
                .iter()
                .find(|t| t.start >= d.start && t.text == d.name)
                .is_some_and(|t| t.start == word.start)
        })
        .min_by_key(|d| d.end - d.start)
        .cloned();
    // A name that points at one.
    let pointed = || {
        let reference = model
            .references
            .iter()
            .find(|r| r.start <= word.start && word.end <= r.end)?;
        match analysis.resolve(reference).as_slice() {
            [target] if shown(target) => held(analysis, target).cloned(),
            _ => None,
        }
    };
    // A name of the body of a function written as a contract.
    let local = || {
        let lines = lines(&model.tokens);
        let upto: Vec<&[Token]> = lines
            .into_iter()
            .take_while(|l| l[0].start <= word.start)
            .collect();
        given_in_body(model, &upto, word)
    };
    let target = own.or_else(pointed).or_else(local)?;
    let mut embed = describe(analysis, &target, at);
    if target.uri != uri {
        // A value of another file is looked at here, not written.
        embed.value_at = None;
    }
    if target.kind == "local" {
        embed.value_at = None;
    }
    by_type(analysis, &target.uri, &target, &mut embed);
    with_fields(analysis, &target, &mut embed);
    Some(embed)
}

fn render_destination(
    analysis: &Analysis,
    value: &Declaration,
    embed: &mut Embed,
    name: String,
    found: &[Declaration],
    alone: bool,
) {
    let to = match found {
        [one] if instance_kind(&one.kind) => held(analysis, one),
        _ => None,
    };
    match to {
        None => embed
            .notes
            .push(format!("No destination is called {name} here.")),
        Some(to) => match if alone {
            render::through_alone(analysis, value, to)
        } else {
            render::through(analysis, value, to)
        } {
            Ok(rendered) => {
                embed.notes = rendered.notes.into_iter().map(|n| n.message).collect();
                let text = without_terminator(rendered.text);
                embed.shown = (!text.is_empty()).then_some(text);
            }
            Err(error) => embed.notes.push(error),
        },
    }
    embed.through = Some(name);
}

/// What the `show` line of its type draws for an instance, with all that is
/// written inside it: the UI preview of an editor
/// (docs/sketch/47-components.axiom). `None` when no `show` line names its
/// type. Its fields are written in the text beside the preview.
pub(crate) fn drawn(analysis: &Analysis, d: &Declaration) -> Option<Embed> {
    let at = Span {
        start: d.start,
        end: d.end,
    };
    let mut embed = describe(analysis, d, at);
    by_type(analysis, &d.uri, d, &mut embed);
    embed.through.as_ref()?;
    embed.fields = vec![];
    Some(embed)
}

/// The file an imported renderer is in, when `path` is the one name such an
/// import gives and the import is said where the declaration can see it.
fn renderer(analysis: &Analysis, uri: &str, scope: &[String], path: &[String]) -> Option<String> {
    let [name] = path else {
        return None;
    };
    let import = analysis
        .model(uri)?
        .imports
        .iter()
        .filter(|i| {
            i.complete
                && scope.starts_with(&i.scope)
                && matches!(i.bindings.as_slice(), [b] if b.kind == "document" && &b.local == name)
        })
        .max_by_key(|i| i.scope.len())?;
    let file = import.specifier.as_ref()?;
    (is_renderer(file) && import_uri(analysis.model(uri)?, import).is_some()).then(|| file.clone())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source;
    use crate::parser::parse_source;

    fn parse(uri: &str, text: &str) -> DocumentModel {
        parse_source(Source {
            uri: uri.into(),
            text: text.into(),
            group: None,
        })
    }

    /// Every value of `text`, drawn as its type says.
    fn of(text: &str) -> Vec<Embed> {
        values(
            &analyze_documents(vec![parse("file:///a.axiom", text)]),
            "file:///a.axiom",
        )
    }

    /// The value called `name` among them.
    fn named<'e>(found: &'e [Embed], name: &str) -> &'e Embed {
        found
            .iter()
            .find(|e| e.name == name)
            .unwrap_or_else(|| panic!("{name} in {found:#?}"))
    }

    /// What the editor shows on hover over the `n`th `word` of `text`.
    fn hovered(text: &str, word: &str, n: usize) -> Option<Embed> {
        let at = text.match_indices(word).nth(n).expect("the word").0;
        value_at(
            &analyze_documents(vec![parse("file:///a.axiom", text)]),
            "file:///a.axiom",
            at + 1,
        )
    }

    const CARDS: &str = "Colour\nSolid = {cube, ball}\nCard {\n    tone: {plain, loud} = plain\n}\nDestination\nWords\nDestination Cards {\n    Colour = '<i data-colour=\"$value\">$name</i>'\n    Solid = '<canvas data-solid=\"$value\"></canvas>'\n    Card = '<b class=\"$tone\">$name</b>'\n    Words Solid {\n        ball = \"sphere\"\n    }\n    Words escape {\n        \"<\" = \"&lt;\"\n    }\n}\n";

    const VIEW: &str = "Angle = 0..360\nVerification {\n    turn: Angle\n    tone: {plain, quiet} = plain\n}\nRow\nTable\nview: Verification -> Table ! {} = {\n    v in Verification => {\n        return Table \"check\" {\n            Row \"turn\" {\n                v.turn\n            }\n            Row \"tone\" {\n                v.tone\n            }\n        }\n    }\n}\nside: Angle -> Text ! {} = {\n    a in Angle => {\n        if a > 180 {\n            return \"back\"\n        }\n        return \"ahead\"\n    }\n}\nVerification first {\n    turn = 45\n}\nheading: Angle = 270\n";

    #[test]
    fn a_value_is_marked_drawn_by_what_draws_its_set_and_nothing_is_worked_out() {
        let text = format!("{VIEW}{HTML}plain: Number = 3\n");
        let a = analyze_documents(vec![parse("file:///a.axiom", &text)]);
        let found = signs(&a, "file:///a.axiom");
        let names: Vec<(&str, &str)> = found
            .iter()
            .map(|d| (d.name.as_str(), d.by.as_str()))
            .collect();
        assert_eq!(names, [("first", "view")], "{found:#?}");
        // The sign stands at the name, where the hover draws it too.
        let first = &found[0];
        assert_eq!(&text[first.at.start..first.at.end], "first");
        let hover = value_at(&a, "file:///a.axiom", first.at.start).expect("drawn");
        assert_eq!(hover.through.as_deref(), Some("view"));
        // Without a destination that writes its result the function draws
        // nothing, and no value has a sign.
        let alone = analyze_documents(vec![parse("file:///a.axiom", VIEW)]);
        assert!(signs(&alone, "file:///a.axiom").is_empty());
    }

    const HTML: &str = "Destination Html {\n    Table = '<table>$children</table>'\n    Row = '<tr><th>$name</th><td>$children</td></tr>'\n}\n";

    #[test]
    fn markdown_is_shown_as_the_html_its_language_writes_it_as() {
        let found = of("import { Markdown, Doc } from \"axiom:languages\"\n\
            notes: Markdown = markdown\"\"\"\n    # Notes\n    Some *text*.\n\"\"\"\n\
            plain: Doc = \"A [link](https://example.org)\"\n\
            loose = markdown\"- one\"\n\
            wrong: Markdown = json\"{}\"\n");
        let notes = named(&found, "notes");
        assert_eq!(notes.through.as_deref(), Some("html"));
        assert_eq!(
            notes.shown.as_deref(),
            Some("<div class=\"markdown\">\n<h1>Notes</h1>\n<p>Some <em>text</em>.</p>\n</div>")
        );
        assert!(notes.notes.is_empty());
        // `Doc = Markdown`: shown as Markdown is.
        assert_eq!(
            named(&found, "plain").shown.as_deref(),
            Some("<div class=\"markdown\">\n<p>A <a href=\"https://example.org\" rel=\"noopener noreferrer\">link</a></p>\n</div>")
        );
        // A text that says its language needs no type.
        assert_eq!(
            named(&found, "loose").shown.as_deref(),
            Some("<div class=\"markdown\">\n<ul>\n<li>one</li>\n</ul>\n</div>")
        );
        let wrong = named(&found, "wrong");
        assert_eq!(wrong.shown, None);
        assert_eq!(
            wrong.notes,
            ["html reads Markdown; this text is written in json."]
        );
    }

    #[test]
    fn a_name_in_the_body_of_a_function_shows_what_the_body_gave_it() {
        let lines = concat!(
            "        pressureSource = latex\"\\frac{\\operatorname{divergence}(predicted)}{timeStep}\"\n",
            "        pressure = solvePressureWithSOR(pressureSource, mesh)\n",
            "        velocity = latex\"predicted - timeStep \\cdot \\operatorname{gradient}(pressure)\"\n",
        );
        let contract = format!(
            "Field\nproject: Field -> Field ! {{}} = {{\n    predicted in Field => {{\n{lines}        return velocity\n    }}\n}}\n"
        );
        let legacy = format!(
            "project(predicted, timeStep, mesh) = {{\n{}}}\n",
            lines.replace("        ", "    ")
        );
        let top = lines.replace("        ", "");
        for text in [contract, legacy, top] {
            let text = text.as_str();
            let velocity = hovered(text, "velocity", 0).expect(text);
            assert_eq!(
                velocity.math.as_deref(),
                Some("predicted - timeStep \\cdot \\operatorname{gradient}(pressure)")
            );
            // A call in a body depends on what the function is given: its
            // source is shown, nothing is worked out.
            let pressure = hovered(text, "pressure =", 0).expect(text);
            assert_eq!(
                pressure.expression.as_deref(),
                Some("solvePressureWithSOR(pressureSource, mesh)"),
                "{text}"
            );
            assert!(!pressure.worked_out);
        }
        // On a name that points at what the body gave, below it.
        let text = "Field\nproject: Field -> Field ! {} = {\n    predicted in Field => {\n        velocity = latex\"p - t \\\\cdot g\"\n        pressure = solve(velocity)\n        return velocity\n    }\n}\n";
        for n in [0, 1, 2] {
            let velocity = hovered(text, "velocity", n).expect("velocity");
            assert_eq!(velocity.math.as_deref(), Some("p - t \\\\cdot g"), "{n}");
            assert!(velocity.value_at.is_none());
        }
    }

    #[test]
    fn a_value_is_shown_at_its_name_with_the_place_it_is_written() {
        let text = "Colour\naccent: Colour = \"#86d9ea\"\nproject P {\n    size: Number = 12\n}\nagain = accent\n";
        let found = of(text);
        let accent = named(&found, "accent");
        assert_eq!(
            (accent.name.as_str(), accent.ty.as_str()),
            ("accent", "Colour")
        );
        assert_eq!(accent.value.as_deref(), Some("#86d9ea"));
        assert!(accent.quoted);
        let at = accent.value_at.as_ref().unwrap();
        assert_eq!(&text[at.start..at.end], "\"#86d9ea\"");
        assert_eq!(&text[accent.at.start..accent.at.end], "accent");
        assert!(accent.through.is_none() && accent.shown.is_none() && accent.notes.is_empty());
        let size = named(&found, "size");
        assert_eq!(
            (size.path.as_str(), size.value.as_deref()),
            ("P.size", Some("12"))
        );
        assert!(!size.quoted && size.choices.is_empty());
        // A name that points at a value shows that value.
        let pointed = hovered(text, "accent", 1).expect("accent");
        assert_eq!(pointed.path, "accent");
        // A type and a word of the language show nothing.
        assert!(hovered(text, "Colour", 0).is_none());
        assert!(hovered(text, "project", 0).is_none());
    }

    #[test]
    fn a_type_whose_values_can_be_listed_offers_them() {
        let found =
            of("Tone = {plain, loud}\ntone: Tone = loud\nsize: {\"s\", \"m\"} = \"m\"\nstep: {1, 2, 3} = 2\n");
        let choices: Vec<_> = found.iter().map(|e| e.choices.join(" ")).collect();
        assert_eq!(choices, ["plain loud", "\"s\" \"m\"", "1 2 3"]);
    }

    #[test]
    fn a_destination_with_a_text_for_a_type_draws_it() {
        let found = of(&format!(
            "{CARDS}Link\naccent: Colour = \"<red>\"\nshape: Solid = ball\nCard hello {{\n    tone = loud\n}}\nhome: Link = \"https://example.org\"\n"
        ));
        let drawn: Vec<_> = ["accent", "shape", "hello"]
            .iter()
            .map(|name| named(&found, name))
            .collect();
        let shown: Vec<_> = drawn.iter().map(|e| e.shown.as_deref()).collect();
        assert_eq!(
            shown,
            [
                Some("<i data-colour=\"&lt;red>\">accent</i>"),
                Some("<canvas data-solid=\"sphere\"></canvas>"),
                Some("<b class=\"loud\">hello</b>"),
            ]
        );
        assert!(drawn.iter().all(|e| e.through.as_deref() == Some("Cards")));
        assert!(drawn.iter().all(|e| e.notes.is_empty()), "{drawn:?}");
        // An instance has no one value to change.
        assert!(drawn[2].value.is_none() && drawn[2].value_at.is_none());
        // Nothing has a text for a link: it is shown by its shape.
        let home = named(&found, "home");
        assert!(home.through.is_none() && home.notes.is_empty());
        // The destination itself is no value of the text.
        assert!(found.iter().all(|e| e.name != "Cards"));
    }

    #[test]
    fn a_destination_comes_with_its_type_from_the_file_that_writes_it() {
        let uri = "file:///a.axiom";
        let analysis = analyze_documents(vec![
            parse(
                uri,
                "from \"./cards.axiom\" import {Colour}\naccent: Colour = \"#86d9ea\"\n",
            ),
            parse("file:///cards.axiom", CARDS),
        ]);
        let found = values(&analysis, uri);
        assert_eq!(found.len(), 1);
        assert_eq!(
            found[0].shown.as_deref(),
            Some("<i data-colour=\"#86d9ea\">accent</i>")
        );
        assert!(found[0].notes.is_empty());
    }

    #[test]
    fn a_function_on_a_type_draws_it_with_a_component_of_a_jsx_file() {
        let text = "import Dial from \"./ui/dial.jsx\"\nimport Guide from \"./guide.md\"\nAngle = 0..360\nSize = {s, m}\ndial: Angle -> Dial ! {}\nguide: Size -> Guide ! {}\nturn: Angle = 90\nsize: Size = s\nproject P {\n    inner: Angle = 5\n}\n";
        let analysis = analyze_documents(vec![parse("file:///a.axiom", text)]);
        let found = values(&analysis, "file:///a.axiom");
        // The file is named as the import writes it; nothing is written out.
        let turn = named(&found, "turn");
        assert_eq!(turn.through.as_deref(), Some("Dial"));
        assert_eq!(turn.renderer.as_deref(), Some("./ui/dial.jsx"));
        assert!(turn.shown.is_none() && turn.notes.is_empty());
        assert_eq!(turn.value.as_deref(), Some("90"));
        assert!(turn.bounds.is_some());
        // A document is no component.
        let size = named(&found, "size");
        assert!(size.renderer.is_none() && size.through.is_none());
        // The import of the file is seen inside its parts.
        assert_eq!(
            named(&found, "inner").renderer.as_deref(),
            Some("./ui/dial.jsx")
        );
        // The component is no missing reference; a document named as a
        // type still is (analysis.rs, only a `.jsx` file gives a component).
        let missing: Vec<_> = analysis
            .findings
            .values()
            .flatten()
            .filter(|f| f.code == "missing-reference")
            .map(|f| f.message.clone())
            .collect();
        assert_eq!(missing, ["Missing reference: Guide"]);
    }

    #[test]
    fn two_that_draw_a_type_draw_nothing_and_say_which() {
        let found = of(&format!(
            "{CARDS}Destination Other {{\n    Colour = '$value'\n}}\naccent: Colour = \"#000000\"\n"
        ));
        let accent = named(&found, "accent");
        assert!(accent.through.is_none() && accent.shown.is_none());
        assert_eq!(
            accent.notes,
            ["Cards and Other each draw Colour; none is used."]
        );
    }

    #[test]
    fn a_function_on_a_type_draws_it_without_a_line_that_names_it() {
        let source = format!("{VIEW}{HTML}again = first\n");
        // On the name where it is given, and on a name that points at it.
        for n in [0, 1] {
            let first = hovered(&source, "first", n).expect("first");
            assert_eq!(first.through.as_deref(), Some("view"), "{n}");
            let shown = first.shown.as_deref().unwrap();
            assert!(
                shown.starts_with("<table><tr><th>turn</th><td>45</td></tr>"),
                "{shown}"
            );
            assert!(
                shown.contains("<tr><th>tone</th><td>plain</td></tr></table>"),
                "{shown}"
            );
            assert!(first.worked_out && first.value_at.is_none());
        }
        // `side` gives a text no destination writes: it is no visualisation,
        // and the angle is drawn by its shape.
        let heading = hovered(&source, "heading", 0).expect("heading");
        assert_eq!(heading.through, None);
        assert_eq!(heading.value.as_deref(), Some("270"));
        assert!(heading.bounds.is_some());
        // Two functions that each draw a type draw nothing and say so.
        let twice = format!("{source}again2: Verification -> Table ! {{}} = {{\n    v in Verification => {{\n        return Table \"x\" {{\n        }}\n    }}\n}}\n");
        let first = hovered(&twice, "first", 0).expect("first");
        assert_eq!(first.through, None);
        assert_eq!(
            first.notes,
            ["view and again2 each draw Verification; none is used."]
        );
        // A type and a function show nothing.
        assert!(hovered(&source, "Verification", 0).is_none());
        assert!(hovered(&source, "view", 0).is_none());
    }

    #[test]
    fn without_a_destination_a_function_draws_nothing_and_the_fields_show() {
        let found = of(VIEW);
        let first = named(&found, "first");
        assert!(first.through.is_none() && first.shown.is_none());
        let names: Vec<_> = first.fields.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(names, ["turn", "tone"]);
        // `turn` is written by the instance: its place is offered for a change.
        let at = first.fields[0].value_at.clone().unwrap();
        assert_eq!(&VIEW[at.start..at.end], "45");
        // `tone` comes from the type: shown, not written from here.
        assert!(first.fields[1].value_at.is_none());
    }

    #[test]
    fn an_instance_is_shown_by_its_fields_and_only_its_own_are_written() {
        let source = "Tone = {plain, loud}\nAngle = 0..360\nCard {\n    tone: Tone = plain\n    turn: Angle = 10\n    label: Text = \"none\"\n}\nCard hello {\n    tone = loud\n}\n";
        let found = of(source);
        let fields = &named(&found, "hello").fields;
        let names: Vec<_> = fields.iter().map(|f| f.path.as_str()).collect();
        assert_eq!(names, ["hello.tone", "hello.turn", "hello.label"]);
        // Written in the instance: its own value, at its own place, with the set of the field.
        let tone = &fields[0];
        assert_eq!(tone.value.as_deref(), Some("loud"));
        let at = tone.value_at.as_ref().unwrap();
        assert_eq!(&source[at.start..at.end], "loud");
        assert_eq!(tone.choices, ["plain", "loud"]);
        assert_eq!(tone.ty, "Tone");
        // Not written: the default of the type, shown and not written from here.
        let turn = &fields[1];
        assert_eq!(turn.value.as_deref(), Some("10"));
        assert!(turn.value_at.is_none() && turn.bounds.is_some());
        assert_eq!(turn.notes, ["From Card."]);
        assert!(fields[2].quoted);
        // The fields of the type are no values of the text.
        assert!(found.iter().all(|e| e.name == "hello"), "{found:?}");
    }

    #[test]
    fn arithmetic_is_worked_out_and_shown_without_a_place_to_write() {
        let found = of("a = 40\nb = a * 2 + 2\nc = 1 / 0\nd = f(2)\n");
        let b = named(&found, "b");
        assert_eq!(b.value.as_deref(), Some("82"));
        assert!(b.worked_out && b.value_at.is_none());
        assert_eq!(b.expression.as_deref(), Some("a * 2 + 2"));
        let c = named(&found, "c");
        assert!(c.value.is_none() && !c.worked_out);
        assert_eq!(c.notes, ["Division by zero."]);
        // A call of a function that is not there says so.
        let d = named(&found, "d");
        assert!(d.value.is_none());
        assert_eq!(d.notes, ["f is not known here."]);
    }

    const GAUGE: &str = "Gauge\nDestination Cards {\n    Gauge = '<b>$children</b>'\n}\n";

    #[test]
    fn only_a_field_named_as_it_is_is_offered_for_a_change() {
        let source = format!("Reading {{\n    level: Number = 0\n    unit: Text = \"bar\"\n}}\n{GAUGE}gauge: Reading -> Gauge ! {{}} = {{\n    r in Reading => {{\n        return Gauge {{\n            r.level * 2\n            note = r.unit\n        }}\n    }}\n}}\nReading boiler {{\n    level = 7\n    unit = \"psi\"\n}}\n");
        let found = of(&source);
        let boiler = named(&found, "boiler");
        assert_eq!(boiler.through.as_deref(), Some("gauge"));
        let names: Vec<_> = boiler.fields.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(names, ["unit"]);
        let at = boiler.fields[0].value_at.clone().unwrap();
        assert_eq!(&source[at.start..at.end], "\"psi\"");
    }

    #[test]
    fn a_deeper_field_is_offered_at_its_place() {
        let source = format!("Point {{\n    x: Number = 0\n    y: Number = 0\n}}\nReading {{\n    level: Number = 0\n    place: Point\n}}\n{GAUGE}spot: Reading -> Gauge ! {{}} = {{\n    r in Reading => {{\n        return Gauge {{\n            r.place.x\n            r.place.y + 1\n        }}\n    }}\n}}\nlevel: Reading -> Number ! {{}} = {{\n    r in Reading => {{\n        return r.level\n    }}\n}}\nReading boiler {{\n    level = 7\n    place = Point {{\n        x = 3\n        y = 4\n    }}\n}}\n");
        let found = of(&source);
        // `level` gives a number no destination writes: only `spot` draws.
        let boiler = named(&found, "boiler");
        assert_eq!(boiler.through.as_deref(), Some("spot"));
        let names: Vec<_> = boiler.fields.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(names, ["place.x"], "{:?}", boiler.notes);
        let at = boiler.fields[0].value_at.clone().unwrap();
        assert_eq!(&source[at.start..at.end], "3");
    }

    #[test]
    fn of_several_destinations_the_one_with_a_text_for_the_structure_writes_it() {
        let html = "Destination Html {\n    Table = '<table>$children</table>'\n    Row = '<tr><td>$children</td></tr>'\n}\n";
        let words = "Destination Words {\n    Badge = '$name'\n}\n";
        let found = of(&format!("{VIEW}{html}{words}"));
        assert!(named(&found, "first")
            .shown
            .as_deref()
            .unwrap()
            .starts_with("<table><tr><td>45</td></tr>"));
        let again = html.replace("Html", "Page");
        let found = of(&format!("{VIEW}{html}{again}"));
        let first = named(&found, "first");
        assert!(first
            .shown
            .as_deref()
            .unwrap()
            .starts_with("Table \"check\" {"));
        assert!(
            first
                .notes
                .contains(&"Html and Page have a text for Table; none is chosen.".to_string()),
            "{:?}",
            first.notes
        );
    }

    #[test]
    fn a_function_comes_with_its_type_from_the_file_that_writes_it() {
        let gauge = format!("Reading {{\n    level: Number = 0\n}}\n{GAUGE}gauge: Reading -> Gauge ! {{}} = {{\n    r in Reading => {{\n        return Gauge {{\n            r.level\n        }}\n    }}\n}}\n");
        let user =
            "import { Reading } from \"./gauge.axiom\"\nReading boiler {\n    level = 7\n}\n";
        let analysis = analyze_documents(vec![
            parse("file:///gauge.axiom", &gauge),
            parse("file:///user.axiom", user),
        ]);
        let found = values(&analysis, "file:///user.axiom");
        let boiler = named(&found, "boiler");
        assert_eq!(
            boiler.shown.as_deref(),
            Some("<b>7</b>"),
            "{:?}",
            boiler.notes
        );
        let at = boiler.fields[0].value_at.clone().unwrap();
        assert_eq!(&user[at.start..at.end], "7");
        // A function of the file itself wins over the one that comes with the type.
        let own = format!("{user}Badge\nDestination Mine {{\n    Badge = 'own'\n}}\nmine: Reading -> Badge ! {{}} = {{\n    r in Reading => {{\n        return Badge {{\n            r.level\n        }}\n    }}\n}}\n");
        let analysis = analyze_documents(vec![
            parse("file:///gauge.axiom", &gauge),
            parse("file:///user.axiom", &own),
        ]);
        let found = values(&analysis, "file:///user.axiom");
        assert_eq!(named(&found, "boiler").shown.as_deref(), Some("own"));
    }
}
