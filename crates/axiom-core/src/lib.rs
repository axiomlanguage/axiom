//! Shared native/WebAssembly Axiom analysis. This crate has no filesystem or process access.

/// The version of Axiom this core belongs to (the workspace version).
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
/// Build revision supplied by build.rs. A modified checkout adds `-dirty`.
/// Archive builds without a revision report `unknown`.
pub const COMMIT: &str = env!("AXIOM_COMMIT");

/// `0.6.0 · 1a2b3c4`: the version and the short commit, as every surface shows it.
pub fn version_label() -> String {
    if COMMIT == "unknown" {
        return VERSION.to_string();
    }
    let short: String = COMMIT.chars().take(7).collect();
    let dirty = if COMMIT.ends_with("-dirty") {
        "-dirty"
    } else {
        ""
    };
    format!("{VERSION} · {short}{dirty}")
}
// Axiom generates the records in their original scopes so that
// private fields and paths keep their module visibility.
#[macro_use]
#[rustfmt::skip]
mod records;
// Rendered from src/reserved-names.axiom.
#[rustfmt::skip]
mod reserved_names;
pub mod analysis;
pub mod artifact;
#[rustfmt::skip]
mod artifact_policy;
#[cfg(any(target_arch = "wasm32", test))]
mod bridge;
// Generated from the embedded-language rules in compiler/colour-scanner.ax.
#[allow(clippy::all)]
#[rustfmt::skip]
mod colour_scanner;
pub mod colours;
pub mod combinations;
pub mod configuration;
// Generated from compiler/document-walk.ax and its grammar dependencies.
#[allow(clippy::all)]
#[rustfmt::skip]
mod declaration_shapes;
pub mod deltas;
// Generated from compiler/source-scanner.ax and compiler/doc-scanner.ax for native and WebAssembly clients.
#[allow(clippy::all)]
#[rustfmt::skip]
mod doc_scanner;
#[cfg(test)]
mod doc_scanner_tests;
pub mod docs;
pub mod embed;
pub mod evaluate;
pub mod events;
pub mod flow;
mod foreign;
pub mod format;
// Generated from compiler/layout.ax for the CLI and editor core.
#[allow(clippy::all)]
#[rustfmt::skip]
mod layout;
#[allow(clippy::all)]
#[rustfmt::skip]
mod dependency_plan;
pub mod generate;
pub mod hierarchy;
pub mod icon;
// Both clients use the same declaration and import rules as axiomc.
#[allow(clippy::all)]
#[rustfmt::skip]
mod diagnostic_policy;
// CLI and VS Code use the same implementation links and warnings.
#[allow(clippy::all)]
#[rustfmt::skip]
mod implementation_policy;
// Generated from compiler/import-policy.ax for native and WebAssembly clients.
#[allow(clippy::all)]
#[rustfmt::skip]
mod import_policy;
#[cfg(test)]
mod import_policy_tests;
// Generated from compiler/surface-plan.ax for the three source layouts.
#[allow(clippy::all)]
#[rustfmt::skip]
mod surface_plan;
// Generated from compiler/target-plan.ax for ordering and reporting targets.
#[allow(clippy::all)]
#[rustfmt::skip]
mod target_plan;
// Generated from compiler/number-grid.ax for checking and code generation.
#[allow(clippy::all)]
#[rustfmt::skip]
mod number_grid;
// Generated from compiler/round-access.ax for parallel loop scheduling.
#[allow(clippy::all)]
#[rustfmt::skip]
mod round_access;
// Generated from compiler/combination-plan.ax for finite multiset routes.
#[allow(clippy::all)]
#[rustfmt::skip]
mod combination_plan;
// Generated from compiler/name-policy.ax for all model emitters.
#[allow(clippy::all)]
#[rustfmt::skip]
mod name_policy;
// Generated from compiler/domain-reader.ax for finite sets and membership.
#[allow(clippy::all)]
#[rustfmt::skip]
mod domain_reader;
// Generated from compiler/body-reader.ax for structure and executable views.
#[allow(clippy::all)]
#[rustfmt::skip]
mod body_reader;
// Generated from compiler/import-reader.ax for the workspace and editors.
#[allow(clippy::all)]
#[rustfmt::skip]
mod import_reader;
pub mod imports;
pub mod inline;
pub mod library;
pub mod markdown;
#[allow(clippy::all)]
#[rustfmt::skip]
mod markdown_reader;
#[allow(clippy::all)]
#[rustfmt::skip]
mod nix_writer;
pub mod marks;
pub mod model;
pub mod operations;
pub mod operators;
pub mod parser;
pub mod pattern;
#[allow(clippy::all)]
#[rustfmt::skip]
mod filename_reader;
// Generated from compiler/find-rules.ax. The host supplies the cells and takes the bytes.
#[allow(clippy::all)]
#[rustfmt::skip]
pub mod find_reader;
pub mod preview;
#[allow(clippy::all)]
#[rustfmt::skip]
mod distribution_reader;
mod probability;
#[allow(clippy::all)]
#[rustfmt::skip]
mod reliability_kernel;
pub mod reliability;
pub mod render;
// Generated from compiler/resolution.ax. The host supplies indexed facts.
#[allow(clippy::all)]
#[rustfmt::skip]
mod resolution;
#[cfg(test)]
mod resolution_tests;
pub mod routes;
pub mod settings;
// Generated from compiler/word-reader.ax for settings and the editor.
#[allow(clippy::all)]
#[rustfmt::skip]
mod word_reader;
pub mod solid;
pub mod spelling;
// Generated from compiler/stamp-reader.ax and compiler/digest-core.ax.
#[allow(clippy::all)]
#[rustfmt::skip]
mod digest_core;
pub mod stamp;
pub mod structure;
pub mod surface;
pub mod syntax;
pub mod traceability;
#[cfg(target_arch = "wasm32")]
mod wasm;
