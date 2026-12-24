//// What this module needs from the outside. Tests pass a fake, the application
//// passes an adapter.

import gleam/option.{type Option}

/// Sends headers and a body once: no retry, no redirect. The body of a 2xx reply,
/// or an error when nobody knows what became of it.
pub type Gateway =
  fn(List(#(String, String)), String) -> Result(String, Nil)

pub type StoreError {
  /// Not stored, or unknown.
  StoreUnavailable
  StoreDefect(detail: String)
}

/// The record of a call that was started before.
pub type Record {
  Record(digest: String, result: Option(String))
}

/// The records of calls that need no yes. The first texts are the turn and the
/// call.
pub type Records {
  Records(
    /// Whether this is a new call. The third text is its digest.
    start: fn(String, String, String) -> Result(Bool, StoreError),
    find: fn(String, String) -> Result(Option(Record), StoreError),
    store_result: fn(String, String, String) -> Result(Nil, StoreError),
  )
}
