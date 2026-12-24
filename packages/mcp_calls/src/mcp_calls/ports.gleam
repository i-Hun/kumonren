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

/// A call to write down.
pub type Start {
  Start(
    turn_id: String,
    call_id: String,
    digest: String,
    /// `None` when its answer must not count as something that the server showed.
    session_id: Option(String),
    /// `server/tool`.
    tool: String,
    /// The one that the call opens.
    address: Option(String),
    /// How many calls of this tool the turn may make.
    limit: Option(Int),
  )
}

/// What a tool answered, and the address that it opened.
pub type Answer {
  Answer(address: Option(String), text: String)
}

/// The records of calls that need no yes. The first texts are the turn and the
/// call.
pub type Records {
  Records(
    /// Whether this is a new call that the limit allows.
    start: fn(Start) -> Result(Bool, StoreError),
    find: fn(String, String) -> Result(Option(Record), StoreError),
    /// Whether the gateway may send this call now. The third text is its digest.
    allow: fn(String, String, String) -> Result(Bool, StoreError),
    /// Stores a result in place of a permission. Whether there was none.
    close: fn(String, String, String) -> Result(Bool, StoreError),
    store_result: fn(String, String, String) -> Result(Nil, StoreError),
    /// Keeps the answer to a call that has its record elsewhere.
    keep_answer: fn(Start, String) -> Result(Nil, StoreError),
    /// The last answers in a session of the tools of a server.
    answers: fn(String, String) -> Result(List(Answer), StoreError),
  )
}
