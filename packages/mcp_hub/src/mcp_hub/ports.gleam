//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import mcp_hub/domain

pub type StoreError {
  /// Not stored, or unknown. Safe to repeat the same request.
  StoreUnavailable
  /// A defect. Repeating will not help.
  StoreDefect(detail: String)
}

/// A document as the store holds it, body included.
pub type Document {
  Document(name: String, sha256: String, body: String)
}

/// The result of a read. The adapter renders the content inside its
/// transaction, so the audit event and the read are one decision.
pub type Read {
  /// No document under this name.
  Unknown
  Read(name: String, sha256: String, content: String)
}

pub type DocumentStore {
  DocumentStore(
    add: fn(String, String, String) -> Result(domain.Stored, StoreError),
    read: fn(String, String) -> Result(Read, StoreError),
    documents_read_by: fn(String) -> Result(List(Document), StoreError),
  )
}

pub type CallError {
  /// The token is not one of ours, or too old.
  NotSignedIn
  /// The turn of the token has ended, or another engine holds it.
  TurnOver
  /// Not in the catalog, or not for this person. The two look the same.
  UnknownTool
  /// Nobody could tell now.
  CallUndecided
  CallDefect(detail: String)
}

/// What a decision about one call asks. `caller` is whatever the application
/// knows about the holder of a token.
pub type Calls(caller) {
  Calls(
    caller: fn(String) -> Result(caller, CallError),
    /// The server, then the tool.
    may_call: fn(caller, String, String) -> Result(Nil, CallError),
  )
}
