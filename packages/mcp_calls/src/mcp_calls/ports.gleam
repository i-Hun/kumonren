//// What this module needs from the outside. Tests pass a fake, the application
//// passes an adapter.

import gleam/option.{type Option}

/// Sends headers and a body once: no retry, no redirect. The body of the reply, or
/// an error when none came.
pub type Gateway =
  fn(List(#(String, String)), String) -> Result(String, Nil)

/// The status, the headers with small letters and the body.
pub type Answer =
  #(Int, List(#(String, String)), String)

/// Like `Gateway`, for a server itself. The error says why no answer came.
pub type Ask =
  fn(List(#(String, String)), String) -> Result(Answer, String)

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
    /// Whether the gateway may send this call now. The third text is its digest.
    allow: fn(String, String, String) -> Result(Bool, StoreError),
    /// Stores a result in place of a permission. Whether there was none.
    close: fn(String, String, String) -> Result(Bool, StoreError),
    store_result: fn(String, String, String) -> Result(Nil, StoreError),
  )
}
