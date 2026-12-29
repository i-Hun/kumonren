//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import images/domain.{type Image}

/// Why the store did not do a step.
pub type StoreError {
  /// Not stored, or unknown. Safe to send again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// The images of a turn.
pub type Store {
  Store(
    names: fn(String) -> Result(List(String), StoreError),
    /// With the name of the object that holds the content.
    add: fn(String, Image, String) -> Result(Nil, StoreError),
  )
}
