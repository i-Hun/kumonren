//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import api_keys/domain.{type NewKey}
import gleam/option.{type Option}

pub type StoreError {
  /// Not stored, or unknown. Safe to send again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// A key as it was stored: its id and the Unix second when it ends.
pub type Stored {
  Stored(id: String, expires_at: Int)
}

/// The keys of a person for whom no other request makes one now.
pub type Store {
  Store(
    /// The keys of the person that work, without the one of this request.
    others: fn(NewKey) -> Result(Int, StoreError),
    /// `None` when the request key belongs to another key, or to one that a
    /// program has used.
    add: fn(NewKey) -> Result(Option(Stored), StoreError),
  )
}
