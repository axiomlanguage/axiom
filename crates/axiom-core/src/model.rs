use serde::{Deserialize, Serialize};
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct Span {
    pub start: usize,
    pub end: usize,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Source {
    pub uri: String,
    pub text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub group: Option<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Finding {
    pub start: usize,
    pub end: usize,
    pub code: String,
    pub message: String,
    pub severity: String,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Token {
    pub start: usize,
    pub end: usize,
    pub kind: String,
    pub text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub content_start: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub content_end: Option<usize>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Declaration {
    pub start: usize,
    pub end: usize,
    pub name: String,
    pub path: Vec<String>,
    pub scope: Vec<String>,
    pub kind: String,
    pub uri: String,
    pub group: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub annotation: Option<Vec<Token>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub value: Option<Vec<Token>>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Reference {
    pub start: usize,
    pub end: usize,
    pub path: Vec<String>,
    pub scope: Vec<String>,
    pub uri: String,
    pub group: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub role: Option<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ScopeRegion {
    pub start: usize,
    pub end: usize,
    pub scope: Vec<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DocumentFormat {
    pub format: String,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DocumentModel {
    pub source: Source,
    pub declarations: Vec<Declaration>,
    pub references: Vec<Reference>,
    pub findings: Vec<Finding>,
    pub tokens: Vec<Token>,
    pub comments: Vec<Span>,
    pub regions: Vec<ScopeRegion>,
    pub imports: Vec<ImportDeclaration>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub document: Option<DocumentFormat>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub draft: Option<bool>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportBinding {
    pub kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub imported: Option<String>,
    pub local: String,
    pub imported_span: Span,
    pub local_span: Span,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportDeclaration {
    pub start: usize,
    pub end: usize,
    pub bindings: Vec<ImportBinding>,
    pub scope: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub specifier: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub specifier_span: Option<Span>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path_prefix: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub list_span: Option<Span>,
    pub complete: bool,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Candidate {
    pub name: String,
    pub definitions: Vec<Declaration>,
}
impl Token {
    pub fn span(&self) -> Span {
        Span {
            start: self.start,
            end: self.end,
        }
    }
}
