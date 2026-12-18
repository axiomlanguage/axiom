pub use crate::import_policy::{file_use, FileEdit, FileRead, FileUse, ModuleForm};
use crate::import_policy::{module_class, module_ending, owns_folder, renderer_form, ModuleEnding};
use crate::import_reader::{
    self as grammar, ClauseFrame, ClauseLeaf, ClauseNames, Open, Storage, Terminal,
};
use crate::model::*;
use std::{cell::RefCell, sync::OnceLock};
use url::Url;

pub fn parse_import(
    tokens: &[Token],
    start: usize,
    end: usize,
    scope: &[String],
) -> ImportDeclaration {
    parse_imports(tokens, start, end, scope)
        .into_iter()
        .next()
        .unwrap()
}

pub fn parse_imports(
    tokens: &[Token],
    start: usize,
    end: usize,
    scope: &[String],
) -> Vec<ImportDeclaration> {
    let slice = tokens.get(start..end).unwrap_or_default();
    let mut significant = slice.iter().filter(|t| t.kind != "newline");
    let first = significant.next();
    let mut input = Input {
        tokens: slice,
        header: ImportDeclaration {
            start: first.map_or(0, |t| t.start),
            end: tokens.get(end).map_or_else(
                || significant.next_back().or(first).map_or(0, |t| t.end),
                |t| t.start,
            ),
            scope: scope.to_vec(),
            bindings: vec![],
            complete: false,
            specifier: None,
            specifier_span: None,
            list_span: None,
            path_prefix: None,
        },
        frames: RefCell::default(),
        prefix: RefCell::default(),
        entries: RefCell::default(),
        decoded: RefCell::default(),
    };
    let limit = slice.len() as i64;
    let first = input.skip_lines(0, limit);
    let valid = first < limit && grammar::read_import(-5, first, limit, &mut Effects, &input);
    let entries = input.entries.get_mut();
    if entries.is_empty() {
        return vec![input.header];
    }
    if valid && scope.is_empty() {
        for item in entries.iter_mut() {
            item.complete = true;
        }
    }
    input.entries.into_inner()
}

// Token indices are local to one statement. The Axiom grammar supplies
// the order of operations. No output can escape before it finishes.
struct Input<'a> {
    tokens: &'a [Token],
    header: ImportDeclaration,
    frames: RefCell<Vec<ClauseFrame>>,
    prefix: RefCell<String>,
    entries: RefCell<Vec<ImportDeclaration>>,
    decoded: RefCell<Option<(i64, String)>>,
}

struct Effects;
impl Storage for Effects {}
impl Terminal for Effects {}

impl Input<'_> {
    fn at(&self, i: i64) -> Option<&Token> {
        self.tokens.get(usize::try_from(i).ok()?)
    }

    fn skip_lines(&self, mut p: i64, end: i64) -> i64 {
        while p < end && self.at(p).is_some_and(|t| t.kind == "newline") {
            p += 1;
        }
        p.min(end)
    }

    fn item(&self, path: i64) -> ImportDeclaration {
        let mut item = self.header.clone();
        if let Some(t) = self.at(path).filter(|t| t.kind == "string") {
            if let (Some(start), Some(end)) = (t.content_start, t.content_end) {
                item.specifier_span = Some(Span { start, end });
                item.specifier = self
                    .decoded
                    .borrow_mut()
                    .take()
                    .filter(|(p, _)| *p == path)
                    .map(|(_, s)| s)
                    .or_else(|| path_text(t));
            }
        }
        item
    }
}

fn path_text(t: &Token) -> Option<String> {
    let closed = t.end > t.content_end?;
    if t.text.starts_with("\"\"\"") || t.text.starts_with("'''") {
        return None;
    }
    if t.text.starts_with('"') && closed {
        crate::analysis::canonical_json_string(&t.text)
            .and_then(|s| serde_json::from_str::<String>(&s).ok())
    } else {
        t.text
            .get(1..t.text.len().saturating_sub(usize::from(closed)))
            .and_then(|raw| {
                crate::syntax::unescape(raw, crate::doc_scanner::EscapeMode::SinglePath)
            })
    }
}

fn path_character(c: char) -> bool {
    c != '\\' && c != ':' && c > '\u{1f}'
}

impl Open for Input<'_> {
    fn clause_kind<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        let Some(t) = self.at(p).filter(|_| p < end) else {
            return 0;
        };
        match t.kind.as_str() {
            "id" => 256,
            "string" => 257,
            _ if t.text.len() == 1 => i64::from(t.text.as_bytes()[0]),
            _ => 0,
        }
    }

    fn clause_word<E: Terminal + Storage>(
        &self,
        p: i64,
        end: i64,
        word: String,
        _: &mut E,
    ) -> bool {
        p < end && self.at(p).is_some_and(|t| t.kind == "id" && t.text == word)
    }

    fn clause_next<E: Terminal + Storage>(&self, p: i64, end: i64, _: &mut E) -> i64 {
        self.skip_lines(p.saturating_add(1), end)
    }

    fn clause_back<E: Terminal + Storage>(&self, first: i64, mut limit: i64, _: &mut E) -> i64 {
        while limit > first {
            limit -= 1;
            if self.tokens[limit as usize].kind != "newline" {
                break;
            }
        }
        limit
    }

    fn clause_close<E: Terminal + Storage>(&self, first: i64, end: i64, _: &mut E) -> i64 {
        let mut depth = 0;
        for p in first..end {
            match self.tokens[p as usize].text.as_str() {
                "{" => depth += 1,
                "}" if depth == 1 => return p,
                "}" => depth -= 1,
                _ => (),
            }
        }
        end
    }

    fn clause_break<E: Terminal + Storage>(&self, path: i64, next: i64, _: &mut E) -> bool {
        path + 1 < next
    }

    fn clause_same<E: Terminal + Storage>(&self, a: i64, b: i64, _: &mut E) -> bool {
        self.tokens[a as usize].text == self.tokens[b as usize].text
    }

    fn clause_save<E: Terminal + Storage>(&self, depth: i64, frame: ClauseFrame, _: &mut E) -> i64 {
        let mut frames = self.frames.borrow_mut();
        debug_assert_eq!(frames.len() + 1, depth as usize);
        frames.push(frame);
        0
    }

    fn clause_load<E: Terminal + Storage>(&self, depth: i64, _: &mut E) -> ClauseFrame {
        let mut frames = self.frames.borrow_mut();
        debug_assert_eq!(frames.len(), depth as usize);
        frames.pop().unwrap()
    }

    fn clause_decode<E: Terminal + Storage>(&self, _: i64, p: i64, end: i64, _: &mut E) -> i64 {
        let Some(t) = self.at(p).filter(|t| p < end && t.kind == "string") else {
            return -1;
        };
        let Some(path) = path_text(t) else { return -1 };
        let len = if t.content_end.is_some_and(|pos| pos < t.end) {
            path.len() as i64
        } else {
            -1
        };
        self.decoded.replace(Some((p, path)));
        len
    }

    fn clause_byte<E: Terminal + Storage>(&self, p: i64, index: i64, _: &mut E) -> i64 {
        self.decoded
            .borrow()
            .as_ref()
            .filter(|(at, _)| *at == p)
            .and_then(|(_, s)| s.as_bytes().get(index as usize))
            .map_or(-1, |b| i64::from(*b))
    }

    fn clause_document<E: Terminal + Storage>(&self, p: i64, _: &mut E) -> bool {
        self.decoded
            .borrow()
            .as_ref()
            .filter(|(at, _)| *at == p)
            .is_some_and(|(_, s)| module_class(path_form(s)) == 2)
    }

    fn clause_directory<E: Terminal + Storage>(
        &self,
        _: i64,
        p: i64,
        base: i64,
        nested: bool,
        front: bool,
        _: &mut E,
    ) -> i64 {
        let Some((_, path)) = self.decoded.borrow_mut().take().filter(|(at, _)| *at == p) else {
            return -1;
        };
        if !nested
            && (!(path.starts_with("./") || path.starts_with("../"))
                || (!front && !path.chars().all(path_character)))
        {
            return -1;
        }
        let mut prefix = self.prefix.borrow_mut();
        prefix.truncate(base as usize);
        prefix.push_str(&path);
        prefix.len() as i64
    }

    fn clause_begin<E: Terminal + Storage>(
        &self,
        _: i64,
        leaf: ClauseLeaf,
        _: ClauseNames,
        _: &mut E,
    ) -> i64 {
        let mut item = self.item(leaf.path);
        let token = |i: i64| &self.tokens[i as usize];
        if leaf.start >= 0 {
            let Some(suffix) = item.specifier.take() else {
                return 1;
            };
            let prefix = self.prefix.borrow();
            let Some(folder) = prefix.get(..leaf.base as usize) else {
                return 1;
            };
            item.path_prefix = Some(folder.to_owned());
            item.specifier = Some(format!("{folder}{suffix}"));
            item.start = token(leaf.start).start;
            item.end = token(leaf.last).end;
        }
        if leaf.list_first >= 0 {
            let left = token(leaf.list_first);
            item.list_span = Some(Span {
                start: if leaf.inside { left.end } else { left.start },
                end: self.at(leaf.list_stop).map_or(item.end, |t| t.start),
            });
        }
        self.entries.borrow_mut().push(item);
        0
    }

    fn clause_name<E: Terminal + Storage>(
        &self,
        _: i64,
        _: i64,
        first: i64,
        alias: i64,
        role: i64,
        _: &mut E,
    ) -> i64 {
        let original = &self.tokens[first as usize];
        let local = &self.tokens[alias as usize];
        self.entries
            .borrow_mut()
            .last_mut()
            .unwrap()
            .bindings
            .push(ImportBinding {
                kind: match role {
                    3 => "namespace",
                    4 => "document",
                    _ => "named",
                }
                .into(),
                imported: (role == 1).then(|| original.text.clone()),
                local: local.text.clone(),
                imported_span: original.span(),
                local_span: local.span(),
            });
        0
    }

    fn clause_end<E: Terminal + Storage>(&self, _: i64, _: &mut E) -> i64 {
        0
    }

    fn clause_reset<E: Terminal + Storage>(&self, _: i64, path: i64, _: &mut E) -> i64 {
        self.entries.replace(vec![self.item(path)]);
        0
    }
}

pub(crate) fn parse_url(text: &str) -> Result<Url, url::ParseError> {
    #[cfg(target_arch = "wasm32")]
    let text = crate::wasm::native_string(text).ok_or(url::ParseError::RelativeUrlWithoutBase)?;
    #[cfg(target_arch = "wasm32")]
    {
        Url::parse(&text)
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        Url::parse(text)
    }
}
// Materialize the Axiom table once, including for the Wasm core. Match
// a path's last suffix without copying or lowercasing the whole URI.
fn endings() -> &'static [ModuleEnding] {
    static TABLE: OnceLock<Vec<ModuleEnding>> = OnceLock::new();
    TABLE.get_or_init(|| {
        (0..)
            .map(module_ending)
            .take_while(|r| !r.suffix.is_empty())
            .collect()
    })
}

fn ending(extension: &str) -> Option<&'static ModuleEnding> {
    endings().iter().find(|r| {
        r.suffix
            .strip_prefix('.')
            .is_some_and(|ext| ext.eq_ignore_ascii_case(extension))
    })
}

pub fn extension_form(extension: &str) -> ModuleForm {
    ending(extension).map_or(ModuleForm::UnrelatedFile, |r| r.form)
}

fn path_form(name: &str) -> ModuleForm {
    name.rsplit_once('.')
        .map_or(ModuleForm::UnrelatedFile, |(_, ext)| extension_form(ext))
}

pub fn source_endings() -> impl Iterator<Item = &'static str> {
    endings()
        .iter()
        .filter(|r| owns_folder(r.form))
        .map(|r| r.suffix.as_str())
}

fn with_path<T>(uri: &str, use_path: impl FnOnce(&str) -> T) -> T {
    match parse_url(uri) {
        Ok(url) => use_path(url.path()),
        Err(_) => use_path(uri),
    }
}

pub(crate) fn document_format(uri: &str) -> Option<&'static str> {
    with_path(uri, |path| {
        let rule = ending(path.rsplit_once('.')?.1)?;
        (module_class(rule.form) == 2).then_some(rule.format.as_str())
    })
}

pub fn is_file_scoped(model: &DocumentModel) -> bool {
    !model.imports.is_empty()
        || with_path(&model.source.uri, |path| {
            source_endings().any(|ext| path.ends_with(ext))
        })
}

pub fn is_renderer(specifier: &str) -> bool {
    renderer_form(path_form(specifier))
}

/// Keep components intact until the host has checked links and the root.
pub fn relative_import(path: &str) -> bool {
    (path.starts_with("./") || path.starts_with("../"))
        && !path.chars().any(|c| c == '\\' || c <= '\u{1f}')
        && path_form(path) != ModuleForm::UnrelatedFile
}
/// The address of the file an import names: a relative path from the
/// importing file, or a name of the standard library (`axiom:ui`).
pub fn import_uri(model: &DocumentModel, item: &ImportDeclaration) -> Option<String> {
    let path = item.specifier.as_ref()?;
    #[cfg(target_arch = "wasm32")]
    crate::wasm::native_string(path)?;
    // A file of the standard library (crates/axiom-core/src/library.rs).
    if path.starts_with("axiom:") {
        return crate::library::uri_of(path);
    }
    if !relative_import(path) {
        return None;
    }
    let encoded = path
        .split('/')
        .map(|part| {
            if part == "." || part == ".." {
                part.to_string()
            } else {
                encode_component(part)
            }
        })
        .collect::<Vec<_>>()
        .join("/");
    parse_url(&model.source.uri)
        .ok()?
        .join(&encoded)
        .ok()
        .map(|u| u.to_string())
}
fn encode_component(s: &str) -> String {
    #[cfg(target_arch = "wasm32")]
    let s = crate::wasm::native_string(s).unwrap_or_else(|| s.to_owned());
    let mut result = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.!~*'()".contains(&b) {
            result.push(b as char);
        } else {
            result.push_str(&format!("%{b:02X}"));
        }
    }
    result
}
/// Lookup identity only: preserve callers' original URIs in public models and findings.
/// URL libraries differ on escaping reserved filename characters such as `+`.
/// Canonicalize within segments so `%2F` never becomes a path separator and `%25`
/// remains distinct from a literal percent-encoded filename.
pub(crate) fn canonical_uri_key(uri: &str) -> String {
    let Ok(mut url) = parse_url(uri) else {
        return uri.to_owned();
    };
    if url.cannot_be_a_base() {
        return url.to_string();
    }
    let path = url
        .path()
        .split('/')
        .map(|part| {
            decode_component(part)
                .map(|decoded| encode_component(&decoded))
                .unwrap_or_else(|| part.to_owned())
        })
        .collect::<Vec<_>>()
        .join("/");
    url.set_path(&path);
    url.to_string()
}
/// A file in a folder that has a file of its own name beside it (`home/` and
/// `home.axiom`) goes on with what that file declares under the folder's
/// name: the files that could be that owner, and the name. The caller checks
/// that the owner is read and declares the name.
pub(crate) fn folder_owners(uri: &str) -> Option<(Vec<String>, String)> {
    let url = parse_url(uri).ok()?;
    if url.cannot_be_a_base() {
        return None;
    }
    let mut parts: Vec<&str> = url.path().split('/').collect();
    parts.pop()?;
    let folder = parts.pop()?;
    if folder.is_empty() || parts.is_empty() {
        return None;
    }
    let name = decode_component(folder)?;
    let owners = source_endings()
        .map(|ext| {
            let mut owner = url.clone();
            owner.set_path(&format!("{}/{folder}{ext}", parts.join("/")));
            owner.set_query(None);
            owner.set_fragment(None);
            owner.to_string()
        })
        .collect();
    Some((owners, name))
}
pub fn relative_file_path(from: &str, to: &str) -> Option<String> {
    let a = parse_url(from).ok()?;
    let b = parse_url(to).ok()?;
    if a.scheme() != b.scheme()
        || a.host_str() != b.host_str()
        || a.port() != b.port()
        || a.scheme() == "untitled"
    {
        return None;
    }
    let mut left: Vec<_> = a.path().split('/').collect();
    left.pop();
    let mut right: Vec<_> = b.path().split('/').collect();
    while !left.is_empty() && !right.is_empty() && left[0] == right[0] {
        left.remove(0);
        right.remove(0);
    }
    let mut parts = vec!["..".to_string(); left.len()];
    for p in right {
        parts.push(decode_component(p)?);
    }
    let relative = parts.join("/");
    Some(if relative.starts_with("../") {
        relative
    } else {
        format!("./{relative}")
    })
}
fn decode_component(s: &str) -> Option<String> {
    let bytes = s.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' {
            let a = (*bytes.get(i + 1)? as char).to_digit(16)?;
            let b = (*bytes.get(i + 2)? as char).to_digit(16)?;
            out.push((a * 16 + b) as u8);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    let text = String::from_utf8(out).ok()?;
    #[cfg(target_arch = "wasm32")]
    let text = crate::wasm::encode_native_string(&text);
    Some(text)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::parser::parse_source;
    #[test]
    fn axiom_files_use_file_scope_and_resolve_mixed_imports() {
        let model = parse_source(Source {
            uri: "file:///workspace/app.axiom".into(),
            text: "import {A} from './a.ax'\nimport {B} from './b.axiom'".into(),
            group: None,
        });
        assert!(is_file_scoped(&model));
        assert_eq!(
            import_uri(&model, &model.imports[0]).as_deref(),
            Some("file:///workspace/a.ax")
        );
        assert_eq!(
            import_uri(&model, &model.imports[1]).as_deref(),
            Some("file:///workspace/b.axiom")
        );
        let legacy = parse_source(Source {
            uri: "file:///workspace/old.pseudo".into(),
            text: "project Old {}".into(),
            group: None,
        });
        assert!(!is_file_scoped(&legacy));
    }
    #[test]
    fn uri_identity_preserves_segments_and_literal_percent_names() {
        assert_eq!(
            canonical_uri_key("file:///a+b.axiom"),
            canonical_uri_key("file:///a%2bb.axiom")
        );
        assert_ne!(
            canonical_uri_key("file:///a%2Fb.axiom"),
            canonical_uri_key("file:///a/b.axiom")
        );
        assert_ne!(
            canonical_uri_key("file:///a%252Bb.axiom"),
            canonical_uri_key("file:///a+b.axiom")
        );
    }
    #[test]
    fn literal_path_encoding_and_relative_round_trip() {
        let m = parse_source(Source {
            uri: "file:///workspace/app.axiom".into(),
            text: "import {A} from './a #?.axiom'".into(),
            group: None,
        });
        let uri = import_uri(&m, &m.imports[0]).unwrap();
        assert_eq!(uri, "file:///workspace/a%20%23%3F.axiom");
        assert_eq!(
            relative_file_path(&m.source.uri, &uri),
            Some("./a #?.axiom".into())
        );
        assert_eq!(relative_file_path("untitled:one", "untitled:two"), None);
    }
}
