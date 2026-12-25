//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import files/domain.{type NewFile}

pub type StoreError {
  /// Not stored, or unknown. Safe to send again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// The files of a person.
pub type Store {
  Store(
    has: fn(NewFile) -> Result(Bool, StoreError),
    /// Bytes of all files of the person.
    used: fn(String) -> Result(Int, StoreError),
    /// With the name of the object that holds the content.
    add: fn(NewFile, String) -> Result(Nil, StoreError),
  )
}
