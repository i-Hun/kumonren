//// What this module needs from the outside. Tests pass a fake, the application
//// passes an adapter.

import gleam/option.{type Option}

/// Sends headers and a body once: no retry, no redirect. The body of the reply, or
/// an error when none came.
pub type Gateway =
  fn(List(#(String, String)), String) -> Result(String, GatewayError)

/// Why there is no reply.
pub type GatewayError {
  /// None came, or not in time. The call may have been sent.
  NoReply
  ReplyNotText
}

/// The status, the headers with small letters and the body.
pub type Answer =
  #(Int, List(#(String, String)), String)

/// Why a server itself gave no answer.
pub type AskFailure {
  TimedOut
  CertificateRefused
  Unreachable
  NotHttp
  AnswerNotText
}

/// Like `Gateway`, for a server itself.
pub type Ask =
  fn(List(#(String, String)), String) -> Result(Answer, AskFailure)

/// Why a record could not be read or written.
pub type StoreError {
  /// Not stored, or unknown.
  StoreUnavailable
  StoreDefect(detail: String)
}

/// The record of a call that was started before.
pub type Record {
  Record(digest: String, result: Option(String))
}

/// Whether a call was written down now.
pub type Started {
  StartedNow
  StartedBefore
}

/// Whether the gateway may send a call.
pub type Passage {
  /// This once.
  LetThrough
  HeldBack
}

/// Whether a call was closed without being sent.
pub type Closing {
  Closed
  /// The call was let through before, has a result or was never started.
  NotClosed
}

/// The records of calls that need no yes. The first texts are the turn and the
/// call.
pub type Records {
  Records(
    /// Writes down a new call. The third text is its digest.
    start: fn(String, String, String) -> Result(Started, StoreError),
    find: fn(String, String) -> Result(Option(Record), StoreError),
    /// Whether the gateway may send this call now. The third text is its digest.
    allow: fn(String, String, String) -> Result(Passage, StoreError),
    /// Stores a result in place of a permission.
    close: fn(String, String, String) -> Result(Closing, StoreError),
    store_result: fn(String, String, String) -> Result(Nil, StoreError),
  )
}
