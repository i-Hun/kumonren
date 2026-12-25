//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import webhooks/domain.{type Notice}

/// A notice for this address. `sent_at` is now, in Unix seconds.
pub type Message {
  Message(notice: Notice, url: String, salt: String, sent_at: Int)
}

/// What is to be done with a notice.
pub type Standing {
  Due(Message)
  /// The address is switched off, or has just failed.
  Held
  Delivered
  /// Older than a day.
  Missed
}

/// Why the store did not do it.
pub type StoreError {
  NoSuchNotice
  /// Its record holds something that this program does not know.
  UnreadableNotice
  /// The database refused or was away.
  NotStored(detail: String)
}

/// Why a program has not taken a message.
pub type SendError {
  /// The operator has taken the host of its address off the list.
  HostNotListed
  OtherStatus(status: Int)
  NoAnswer
  CertificateRefused
  NoConnection
  ConnectionBroke
}

/// One notice.
pub type Store {
  Store(
    find: fn() -> Result(Standing, StoreError),
    delivered: fn() -> Result(Nil, StoreError),
    failed: fn(Message) -> Result(Nil, StoreError),
  )
}
