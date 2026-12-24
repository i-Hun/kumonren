//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import mcp_hub/catalog.{type Entry}
import mcp_hub/domain
import mcp_hub/vault.{type Owner, type Sealed, type Vault}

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

/// What a decision about one call asks.
pub type Calls {
  Calls(
    /// For whom the holder of a token works now, and the scopes whose records may
    /// be used. The agent of a team works for the person who asked it.
    caller: fn(String) -> Result(#(String, List(String)), CallError),
    catalog: Catalog,
    keys: Keys,
    /// Whether nobody has to allow the call with these `params` of a tool, by its
    /// reference, or a person did; their yes is used up with that. The last
    /// value says that the tool asks now. A person who was asked decides also
    /// when it asks no more.
    approve: fn(String, String, String, Bool) -> Result(Bool, CallError),
  )
}

pub type PublishError {
  /// The name belongs to a server of another scope.
  ServerNameTaken
  /// The registry holds something that whoever publishes has to settle.
  PublishBlocked(problem: String)
  PublishRefused(StoreError)
}

/// The servers of the installation and their published texts.
pub type Catalog {
  Catalog(
    /// Every server that is switched on, by name.
    entries: fn() -> Result(List(Entry), StoreError),
    /// The text in use, or nothing when none was published.
    body: fn(Entry) -> Result(Option(String), StoreError),
    /// The number of the version, and whether it is a new one.
    publish: fn(Entry, String, String) -> Result(#(Int, Bool), PublishError),
    /// Whether this scope has such a server. Who did it comes last.
    switch: fn(Entry, Bool, String) -> Result(Bool, StoreError),
    /// For a restored database: a server may have been switched off since the
    /// backup. How many were on. The installation did it.
    switch_all_off: fn() -> Result(Int, StoreError),
  )
}

/// The encrypted keys of servers: one for everybody, and one for each person.
pub type Keys {
  Keys(
    /// Opens and closes them.
    vault: Vault,
    /// The key of this server and this owner.
    find: fn(String, Owner) -> Result(Option(Sealed), StoreError),
    /// The servers for which this person has a key, with the address it is for.
    connected: fn(String) -> Result(List(#(String, String)), StoreError),
    /// Replaces the last one of the same owner. Who did it comes last.
    keep: fn(Sealed, Entry, String) -> Result(Nil, StoreError),
    /// Whether there was a shared one for a server of this scope.
    forget: fn(Entry, String) -> Result(Bool, StoreError),
    /// Whether this person had a key for this server.
    disconnect: fn(String, String) -> Result(Bool, StoreError),
  )
}
