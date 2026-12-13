#![forbid(unsafe_code)]

//! Revision-vector deltas for a pair of Folio workspaces. Apply local and
//! received frames through the same conflict resolver.

pub mod conflict;
pub mod scrub;
pub mod transport;
pub mod vector_clock;
