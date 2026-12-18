//! The parts of the `axiom` program that another program reuses: the desktop
//! app (desktop/) answers the editor page with the same file side as
//! `axiom serve`, see [`serve::Folder`].
// No checked-in copy of the argument parser. Cargo builds it from Axiom.
include!(concat!(env!("OUT_DIR"), "/policy.rs"));

pub(crate) fn argument(args: &[String], index: i64) -> Option<&str> {
    args.get(usize::try_from(index).ok()?).map(String::as_str)
}

#[cfg(unix)]
mod activity;
pub mod deltas;
pub mod fmt;
pub mod folder;
pub mod gen;
pub mod guide;
#[cfg(unix)]
pub mod invite;
#[cfg(unix)]
mod local_editor;
#[cfg(unix)]
pub mod mcp;
pub mod paths;
pub mod say;
#[cfg(unix)]
pub mod serve;
#[cfg(unix)]
pub mod setup;
pub mod view;
#[cfg(unix)]
pub mod workspace;
