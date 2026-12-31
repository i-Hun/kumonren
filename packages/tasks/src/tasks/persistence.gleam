//// The connection and transactional effects chosen by the caller.

import audit
import pog
import storage
import tasks/domain

pub type Database {
  Database(connection: pog.Connection, journal: Journal, tell: Tell)
}

/// Whether a change is written to the action log, and as whose.
pub type Journal {
  Unrecorded
  Recorded(actor: audit.Actor)
}

/// A notification can write in the attempt's transaction; its failure rolls
/// back the card change too.
pub type Tell {
  Silent
  Telling(
    send: fn(pog.Connection, String, String, Int, domain.Status) ->
      Result(Nil, storage.Failure),
  )
}
