//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter. An error is the reason
//// that is kept with the job.

import webhooks/domain.{type Notice}

/// A notice for this address. `sent_at` is now, in Unix seconds.
pub type Message {
  Message(notice: Notice, url: String, salt: String, sent_at: Int)
}

pub type Standing {
  Due(Message)
  /// The address is switched off, or has just failed.
  Held
  Delivered
  /// Older than a day.
  Missed
}

/// One notice.
pub type Store {
  Store(
    find: fn() -> Result(Standing, String),
    delivered: fn() -> Result(Nil, String),
    failed: fn(Message) -> Result(Nil, String),
  )
}
