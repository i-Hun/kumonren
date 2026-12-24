//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import mcp_hub/catalog.{type Entry, type Mode, type Switch}
import mcp_hub/domain
import mcp_hub/vault.{type Sealed, type Vault}

/// Why the store did not do a step.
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

/// `add` gets name, digest and body, `read` the name and the turn, which is
/// then recorded as a reader.
pub type DocumentStore {
  DocumentStore(
    add: fn(String, String, String) -> Result(domain.Stored, StoreError),
    read: fn(String, String) -> Result(Read, StoreError),
    documents_read_by: fn(String) -> Result(List(Document), StoreError),
  )
}

/// Why nobody can say who makes a call.
pub type CallError {
  /// The token is not one of ours, or too old.
  NotSignedIn
  /// The turn of the token has ended, or another engine holds it.
  TurnOver
  /// Nobody could tell now.
  CallUndecided
  CallDefect(detail: String)
}

/// Whether a call may be sent, as far as people have a say in it.
pub type Approval {
  /// Nobody has to allow the call, or a person did.
  Approved
  NotApproved
}

/// What a decision about one call asks.
pub type Calls {
  Calls(
    /// The scopes whose records the holder of a token may use now.
    scopes: fn(String) -> Result(List(String), CallError),
    catalog: Catalog,
    keys: Keys,
    /// Gets the token, the reference of the tool, the `params` and the mode of
    /// the tool now. It uses up the yes of a person. A person who was asked
    /// decides also when the tool asks no more.
    approve: fn(String, String, String, Mode) -> Result(Approval, CallError),
  )
}

/// Why a text did not become the version in use.
pub type PublishError {
  /// The name belongs to a server of another scope.
  ServerNameTaken
  /// The registry holds something that whoever publishes has to settle.
  PublishBlocked(problem: String)
  PublishRefused(StoreError)
}

/// The number of the version in use.
pub type Published {
  NewVersion(Int)
  SameVersion(Int)
}

/// Whether a server could be switched.
pub type Switched {
  /// It is so now, or was before.
  Switched
  /// This scope has no such server.
  NoServer
}

/// The servers of the installation and their published texts.
pub type Catalog {
  Catalog(
    /// Every server that is switched on, by name.
    entries: fn() -> Result(List(Entry), StoreError),
    /// The text in use, or nothing when none was published.
    body: fn(Entry) -> Result(Option(String), StoreError),
    publish: fn(Entry, String, String) -> Result(Published, PublishError),
    /// Who did it comes last.
    switch: fn(Entry, Switch, String) -> Result(Switched, StoreError),
    /// Whether this tool of a server, named last, is there for whoever asks.
    offers: fn(String, String) -> Bool,
    /// For a restored database: a server may have been switched off since the
    /// backup. How many were on. The installation did it.
    switch_all_off: fn() -> Result(Int, StoreError),
  )
}

/// Whether there was a key to forget.
pub type KeyRemoval {
  KeyForgotten
  NoKey
}

/// The encrypted keys of servers, one for a server.
pub type Keys {
  Keys(
    /// Opens and closes them.
    vault: Vault,
    find: fn(String) -> Result(Option(Sealed), StoreError),
    /// Replaces the last one. Who did it comes last.
    keep: fn(Sealed, Entry, String) -> Result(Nil, StoreError),
    /// Of a server of this scope. Who did it comes last.
    forget: fn(Entry, String) -> Result(KeyRemoval, StoreError),
  )
}
