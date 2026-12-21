//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import sessions/domain.{type Message, type Stored}

pub type StoreError {
  /// Not stored, or unknown. Safe to send again with the same request key.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

pub type MessageStore {
  MessageStore(append: fn(Message) -> Result(Stored, StoreError))
}
