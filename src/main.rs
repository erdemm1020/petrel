mod blocker;
mod bookmarks;
mod downloads;
mod ffi;
mod history;
mod history_page;
mod inspector;
mod json;
mod keepass;
mod links;
mod memory;
mod omnibox;
mod recovery;
mod start_page;
mod store;
mod style;
mod update;
mod zoom;

use std::process::ExitCode;

fn main() -> ExitCode {
    ExitCode::from(u8::try_from(ffi::run()).unwrap_or(1))
}
