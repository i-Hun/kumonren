//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import audit/domain
import gleam/option.{type Option}

/// Why the journal could not be read.
pub type ReadError {
  JournalUnavailable
  /// A defect. Reading again will not help.
  JournalDefect(detail: String)
}

/// A piece of the journal of one turn. Every field is from one snapshot.
pub type Tail {
  Tail(
    /// In order, without gaps, starting right after the asked number.
    events: List(domain.Recorded),
    last_sequence: Int,
    /// The number of the event that ended the turn.
    final_sequence: Option(Int),
  )
}

/// What the reader of a turn needs. Writing goes through the adapters.
pub type Journal {
  Journal(
    /// Turn id, a number and a limit: up to that many events after the number,
    /// none after the final one. `None` is a turn without events.
    read_after: fn(String, Int, Int) -> Result(Option(Tail), ReadError),
    /// The event that opened the turn. `None` is a turn without events.
    first: fn(String) -> Result(Option(domain.Recorded), ReadError),
  )
}
