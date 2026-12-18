//! JSON transport for the synchronous editor API. All language decisions live
//! in the same modules used by the native CLI.
use crate::{
    analysis::{self, Analysis},
    configuration, deltas, embed, flow, generate, imports, marks,
    model::*,
    parser, render, routes, settings, solid, stamp, structure, surface, syntax, traceability,
};
use serde::de::DeserializeOwned;
use serde_json::{json, Value};
use std::{cell::RefCell, collections::BTreeMap, rc::Rc};
thread_local! {static ANALYSES:RefCell<(u32,BTreeMap<u32,Rc<Analysis>>)>=const{RefCell::new((0,BTreeMap::new()))};}
fn arg<T: DeserializeOwned>(v: &Value, key: &str) -> Result<T, String> {
    serde_json::from_value(v[key].clone()).map_err(|e| format!("{key}: {e}"))
}
fn encode<T: serde::Serialize>(v: T) -> Result<Value, String> {
    serde_json::to_value(v).map_err(|e| e.to_string())
}
fn analysis(v: &Value) -> Result<Rc<Analysis>, String> {
    if let Some(handle) = v["handle"].as_u64() {
        return ANALYSES
            .with(|s| s.borrow().1.get(&(handle as u32)).cloned())
            .ok_or_else(|| "Unknown analysis handle".into());
    }
    Ok(Rc::new(analysis::analyze_documents(arg(v, "documents")?)))
}
fn retain(a: Rc<Analysis>) -> u32 {
    ANALYSES.with(|s| {
        let mut s = s.borrow_mut();
        s.0 = s.0.checked_add(1).expect("analysis handle limit");
        let id = s.0;
        s.1.insert(id, a);
        id
    })
}
/// The notation of the settings file `v["settings"]`, for the file `v["source"]`;
/// none without settings, and none for the settings file itself.
fn notation_of(v: &Value) -> Result<syntax::Notation, String> {
    if v["settings"].is_null() {
        return Ok(syntax::Notation::default());
    }
    let held: Source = arg(v, "settings")?;
    if v["source"]["uri"].as_str() == Some(held.uri.as_str()) {
        return Ok(syntax::Notation::default());
    }
    Ok(settings::read(&parser::parse_source(held))
        .map(|read| read.settings.notation())
        .unwrap_or_default())
}
pub fn dispatch(v: Value) -> Result<Value, String> {
    match v["op"].as_str().unwrap_or("") {
        "builtinNames" => encode(parser::BUILTIN_NAMES),
        "version" => Ok(json!({
            "version": crate::VERSION,
            "commit": crate::COMMIT,
            "label": crate::version_label()
        })),
        "surfaceTranslate" => {
            let surface = |key: &str| {
                surface::Surface::from_name(v[key].as_str().unwrap_or(""))
                    .ok_or_else(|| format!("{key}: expected braces, indent, or lines"))
            };
            let (from, to) = (surface("from")?, surface("to")?);
            match surface::translate(from, &arg::<String>(&v, "text")?, to) {
                Ok(translation) => encode(translation),
                Err(error) => Ok(json!({"error": error.finding()})),
            }
        }
        "tokenize" => {
            let l = syntax::tokenize(&arg::<String>(&v, "text")?);
            Ok(
                json!({"tokens":l.tokens,"findings":l.findings,"comments":l.comments,"pairs":l.pairs.into_iter().collect::<Vec<_>>()}),
            )
        }
        "docReferences" => encode(syntax::doc_references(
            &arg::<String>(&v, "text")?,
            arg(&v, "base")?,
        )),
        "parse" => encode(parser::parse(arg(&v, "source")?)),
        // `settings`, when given, is the settings file of the folder: the file
        // is read in the notation it names.
        "parseSource" => encode(parser::parse_source_in(
            arg(&v, "source")?,
            &notation_of(&v)?,
        )),
        // A text from one notation into another. `from` and `to` are each a notation's name or a settings
        // file as a source, whose notation and own words count.
        "notationTranslate" => {
            let exact = v["exact"] == true;
            let named = |key: &str| -> Result<syntax::Notation, String> {
                match &v[key] {
                    Value::String(name) => syntax::Notation::named(name)
                        .ok_or_else(|| format!("{key}: no notation is called {name}")),
                    Value::Null => Ok(syntax::Notation::default()),
                    _ => {
                        let held: Source = arg(&v, key)?;
                        let model = parser::parse_source(held);
                        let Some(read) = settings::read(&model) else {
                            return if exact {
                                Err("Missing Axiom notation settings".into())
                            } else {
                                Ok(syntax::Notation::default())
                            };
                        };
                        if exact {
                            if let Some(f) = model
                                .findings
                                .iter()
                                .chain(&read.findings)
                                .find(|f| f.severity == "error")
                            {
                                return Err(f.message.clone());
                            }
                            if read.settings.signs.values().any(|words| words.len() != 1) {
                                return Err("Choose one word per sign in your notation.".into());
                            }
                        }
                        Ok(read.settings.notation())
                    }
                }
            };
            let input = arg::<String>(&v, "text")?;
            let (from, to) = (named("from")?, named("to")?);
            if exact && from.is_empty() && to.is_empty() {
                return Ok(json!({"text": input, "moves": []}));
            }
            let (text, moves) = syntax::translate_moves(&input, &from, &to);
            if exact && syntax::translate(&text, &to, &from) != input {
                return Err("This spelling would change when reopened. Use your configured words or switch to Signs.".into());
            }
            Ok(json!({"text": text, "moves": moves}))
        }
        "parseSourceStrict" => encode(parser::parse_source_strict_in(
            arg(&v, "source")?,
            &notation_of(&v)?,
        )),
        "documentModule" => encode(parser::document_module(
            arg(&v, "source")?,
            &arg::<String>(&v, "format")?,
        )),
        "parseImport" => encode(imports::parse_import(
            &arg::<Vec<Token>>(&v, "tokens")?,
            arg(&v, "start")?,
            arg(&v, "end")?,
            &arg::<Vec<String>>(&v, "scope")?,
        )),
        "isFileScoped" => encode(imports::is_file_scoped(&arg(&v, "model")?)),
        "importUri" => encode(imports::import_uri(&arg(&v, "model")?, &arg(&v, "item")?)),
        "relativeFilePath" => encode(imports::relative_file_path(
            &arg::<String>(&v, "from")?,
            &arg::<String>(&v, "to")?,
        )),
        "analyzeDocuments" => {
            let a = Rc::new(analysis::analyze_documents(arg(&v, "documents")?));
            let handle = retain(a.clone());
            let findings = a
                .documents
                .iter()
                .map(|d| (&d.source.uri, a.findings.get(&d.source.uri)))
                .collect::<Vec<_>>();
            Ok(json!({"handle":handle,"documents":a.documents,"findings":findings}))
        }
        "createNameResolver" => {
            let a = Rc::new(Analysis::for_resolution(arg(&v, "documents")?));
            let handle = retain(a.clone());
            Ok(json!({"handle": handle, "documents": a.documents}))
        }
        "analysisCount" => Ok(ANALYSES.with(|s| json!(s.borrow().1.len()))),
        "release" => {
            let handle = arg::<u32>(&v, "handle")?;
            ANALYSES.with(|s| s.borrow_mut().1.remove(&handle));
            Ok(Value::Null)
        }
        // Which set stands in which, for the
        // editor's file list.
        "standsIn" => Ok(json!(analysis(&v)?
            .stands_in()
            .into_iter()
            .map(|(set, sets, complete)| json!({"set": set, "in": sets, "complete": complete}))
            .collect::<Vec<_>>())),
        "resolve" | "resolverResolve" => encode(analysis(&v)?.resolve(&arg(&v, "reference")?)),
        "candidates" | "resolverCandidates" => encode(
            analysis(&v)?.candidates(&arg(&v, "reference")?, &arg::<Vec<String>>(&v, "parent")?),
        ),
        "finiteValues" => encode(
            analysis(&v)?.finite_values(&arg::<Vec<Token>>(&v, "tokens")?, &arg(&v, "owner")?),
        ),
        "importTarget" | "resolverImportTarget" => {
            encode(analysis(&v)?.import_target(&arg(&v, "model")?, &arg(&v, "item")?))
        }
        "exportsOf" => {
            let model: DocumentModel = arg(&v, "model")?;
            let a = Analysis::for_resolution(vec![]);
            encode(a.exports_of(&model))
        }
        "importFindings" => encode(analysis(&v)?.import_findings(&arg(&v, "model")?)),
        "unvalidatedReference" => {
            encode(analysis(&v)?.unvalidated_reference(&arg(&v, "reference")?))
        }
        "declarationGroups" => encode(analysis(&v)?.declaration_groups()),
        "iconSvg" => {
            let a = analysis(&v)?;
            encode(crate::icon::svg(
                &a,
                &arg::<String>(&v, "uri")?,
                v["name"].as_str(),
            )?)
        }
        "routes" => encode(routes::routes(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        "deltas" => encode(deltas::deltas(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        "flows" => encode(flow::flows(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // The instances of a file as boxes inside boxes, and the fields that
        // name other instances (crates/axiom-core/src/hierarchy.rs).
        "hierarchy" => encode(crate::hierarchy::hierarchy(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // What one file does not keep of the settings of its folder
        // (crates/axiom-core/src/settings.rs). `settings` is the folder's
        // settings file as a source; for that file itself the answer is what
        // is wrong in the settings. Spelling is left out: it needs lists of
        // words that only the command reads.
        "settingsFindings" => {
            let analysis = analysis(&v)?;
            let uri: String = arg(&v, "uri")?;
            let held = parser::parse_source(arg(&v, "settings")?);
            let Some(read) = settings::read(&held) else {
                return encode(Vec::<Finding>::new());
            };
            if held.source.uri == uri {
                return encode(read.findings);
            }
            let name = uri.rsplit('/').next().unwrap_or(&uri);
            let mut found: Vec<Finding> = settings::file_name(&read.settings, name)
                .into_iter()
                .collect();
            found.extend(settings::check(&read.settings, &analysis, &uri));
            encode(found)
        }
        "marks" => {
            let read = if v["includeFiles"] == false {
                marks::token_marks
            } else {
                marks::marks
            };
            encode(read(analysis(&v)?.as_ref(), &arg::<String>(&v, "uri")?))
        }
        "solids" => encode(solid::solids(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // The documentation of a file as HTML: every `doc` text and every
        // text in Markdown (crates/axiom-core/src/docs.rs).
        "docs" => encode(crate::docs::docs(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // Markdown as HTML (crates/axiom-core/src/markdown.rs).
        "markdown" => encode(crate::markdown::html(&arg::<String>(&v, "text")?)),
        // Every value of a file drawn as its type says, for a page without a
        // pointer to rest on a name (the site): crates/axiom-core/src/embed.rs.
        "values" => encode(embed::values(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // What the name at a place stands for, drawn as its type says: what
        // the editor shows on hover.
        "valueAt" => encode(embed::value_at(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
            arg::<usize>(&v, "at")?,
        )),
        // The instance at the caret drawn by the `show` line of its type: the
        // UI preview of the editor (crates/axiom-core/src/preview.rs).
        // With `state`, the values the events pressed so far left
        // (crates/axiom-core/src/events.rs).
        "preview" => {
            let state = arg::<Option<Vec<crate::events::Held>>>(&v, "state")?.unwrap_or_default();
            let analysis = analysis(&v)?;
            let uri = arg::<String>(&v, "uri")?;
            let at = arg::<usize>(&v, "at")?;
            let way = arg::<Option<String>>(&v, "way")?;
            encode(crate::events::with_state(&state, || match way.as_deref() {
                Some(way) => crate::preview::preview_by(analysis.as_ref(), &uri, at, way),
                None => crate::preview::preview(analysis.as_ref(), &uri, at),
            }))
        }
        // The values of a file that something draws, each with a sign at its
        // line that opens the drawing.
        "signs" => encode(crate::embed::signs(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // The part at the caret and every way that draws it: the tabs of the
        // editor's picture.
        "artifactTargets" => encode(crate::artifact::targets(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        "buildArtifact" => {
            let state = arg::<Option<Vec<crate::events::Held>>>(&v, "state")?.unwrap_or_default();
            let a = analysis(&v)?;
            let uri = arg::<String>(&v, "uri")?;
            let at = arg::<usize>(&v, "at")?;
            encode(crate::events::with_state(&state, || {
                crate::artifact::at(a.as_ref(), &uri, at)
            })?)
        }
        "ways" => encode(crate::preview::ways(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
        )),
        // A part of a structure pressed in the preview: the values after the
        // event, or what kept it from being worked out.
        "press" => match crate::events::press_with(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
            &arg::<String>(&v, "at")?,
            &arg::<String>(&v, "event")?,
            arg::<Option<String>>(&v, "given")?.as_deref(),
            &arg::<Option<Vec<crate::events::Held>>>(&v, "state")?.unwrap_or_default(),
        ) {
            Ok(state) => Ok(json!({ "state": state })),
            Err(error) => Ok(json!({ "error": error })),
        },
        // A structure written out by the `show` line of its type, as
        // `axiom render <file>` writes it without `--to`.
        "renderShown" => match crate::preview::render_shown(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
            arg::<Option<String>>(&v, "view")?.as_deref(),
        ) {
            Ok(rendered) => encode(rendered),
            Err(error) => Ok(json!({ "error": error })),
        },
        // A structure written out through a destination; a name that is left
        // out is the only instance at the top of its file.
        "render" => {
            let uri = arg::<String>(&v, "uri")?;
            let to_uri = arg::<Option<String>>(&v, "toUri")?.unwrap_or_else(|| uri.clone());
            let view = arg::<Option<String>>(&v, "view")?;
            let to = arg::<Option<String>>(&v, "to")?;
            match render::render(
                analysis(&v)?.as_ref(),
                &uri,
                view.as_deref(),
                &to_uri,
                to.as_deref(),
            ) {
                Ok(rendered) => encode(rendered),
                Err(error) => Ok(json!({ "error": error })),
            }
        }
        // One file as source code of another language; what stops it (a
        // draft, a text that does not read) is an error of the answer, not
        // of the request.
        "generate" => match generate::generate(
            analysis(&v)?.as_ref(),
            &arg::<String>(&v, "uri")?,
            &arg::<String>(&v, "language")?,
        ) {
            Ok(generated) => encode(generated),
            Err(error) => Ok(json!({ "error": error })),
        },
        "generateLanguages" => encode(generate::languages()),
        "stamp" => encode(stamp::stamp(&arg::<String>(&v, "text")?)),
        "structure" => encode(structure::structure(arg(&v, "source")?)),
        "parseImplementationAnchors" => encode(traceability::parse_implementation_anchors(&arg(
            &v, "source",
        )?)),
        "implementationTargetUri" => encode(traceability::implementation_target_uri(
            &arg(&v, "source")?,
            &arg(&v, "anchor")?,
        )),
        "analyzeImplementationAnchors" => {
            let sources: Vec<traceability::ImplementationSource> = arg(&v, "sources")?;
            let a = analysis(&v)?;
            let t = traceability::analyze_implementation_anchors(sources.clone(), &a);
            let findings = sources
                .iter()
                .map(|s| (&s.uri, t.findings.get(&s.uri)))
                .collect::<Vec<_>>();
            Ok(json!({"links":t.links,"findings":findings}))
        }
        "inspectProjectConfiguration" => {
            let snapshot = configuration::inspect_project_configuration(
                analysis(&v)?.as_ref(),
                v["sourceUri"].as_str(),
            );
            encode(serde_json::to_string(&snapshot).map_err(|e| e.to_string())?)
        }
        _ => Err("Unknown core operation".into()),
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_file_is_parsed_in_the_notation_of_its_settings() {
        // The editors pass the settings file.
        let settings = json!({"uri": "file:///w/axiom.axiom", "text": "Axiom {\n    notation = en\n}\n", "group": "editor"});
        let source =
            json!({"uri": "file:///w/a.axiom", "text": "f: A to B does {}\n", "group": "editor"});
        let texts = |v: Value| -> Vec<String> {
            v["tokens"]
                .as_array()
                .unwrap()
                .iter()
                .map(|t| t["text"].as_str().unwrap().to_string())
                .collect()
        };
        let read =
            dispatch(json!({"op": "parseSource", "source": source, "settings": settings})).unwrap();
        assert!(texts(read).contains(&"->".to_string()));
        let plain = dispatch(json!({"op": "parseSource", "source": source})).unwrap();
        assert!(texts(plain).contains(&"to".to_string()));
        // The settings file itself is read in signs.
        let own = dispatch(json!({"op": "parseSource", "source": settings, "settings": settings}))
            .unwrap();
        assert!(texts(own).contains(&"notation".to_string()));
    }
    #[test]
    fn a_text_goes_from_one_notation_to_another() {
        let mine = json!({"uri": "file:///me/axiom.axiom", "text": "Axiom {\n    notation = en\n    signs {\n        \"->\" = \"nach\"\n    }\n}\n"});
        let shown = dispatch(json!({"op": "notationTranslate", "text": "f: A -> B ! {}\n", "from": "signs", "to": mine})).unwrap();
        assert_eq!(shown["text"], json!("f: A nach B does {}\n"));
        assert_eq!(
            shown["moves"][0],
            json!({"fromStart": 5, "fromEnd": 7, "toStart": 5, "toEnd": 9})
        );
        let back = dispatch(
            json!({"op": "notationTranslate", "text": shown["text"], "from": mine, "to": "signs"}),
        )
        .unwrap();
        assert_eq!(back["text"], json!("f: A -> B ! {}\n"));
        assert!(dispatch(
            json!({"op": "notationTranslate", "text": "", "from": "fr", "to": "signs"})
        )
        .is_err());
    }
    #[test]
    fn personal_signs_cannot_be_redefined_in_separate_entries() {
        let profile = json!({"uri": "file:///axiom.axiom",
            "text": "Axiom {\n signs {\n  \"|\" = \"either\"\n  \"|\" = \"merge\"\n }\n}\n"});
        for (from, to) in [(Value::Null, profile.clone()), (profile, Value::Null)] {
            let result = dispatch(json!({"op": "notationTranslate", "exact": true,
                "text": "X = 1\n", "from": from, "to": to}));
            assert!(result.is_err(), "{result:?}");
        }
    }
    #[test]
    fn bridge_reports_bad_requests() {
        assert!(dispatch(json!({"op":"parse"})).is_err());
    }
}
