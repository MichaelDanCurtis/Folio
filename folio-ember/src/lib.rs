#![forbid(unsafe_code)]
//! Blocking Folio bridges for Fuego and OmniVoice. Call network and credential
//! operations off the UI thread.

pub mod client;
pub mod rich_surface;
pub mod secrets;
pub mod voice;
