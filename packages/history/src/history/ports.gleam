//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import history/domain

pub type StoreError {
  /// Not stored, or unknown. Safe to send again with the same request key.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
  /// The transaction refused the event in the state of the turn it saw. A
  /// later try may pass once that state changes.
  StoreRefused(domain.Refusal)
}

pub type Receipt {
  /// The event is new.
  Added(sequence: Int)
  /// The same request came again. Nothing was written.
  AlreadyThere(sequence: Int)
}

pub type HistoryStore {
  HistoryStore(
    record: fn(domain.Entry) -> Result(Receipt, StoreError),
    /// The events of a turn in order. An unknown turn has none.
    read: fn(String) -> Result(List(domain.Recorded), StoreError),
    /// One event of a turn by its number.
    find: fn(String, Int) -> Result(Option(domain.Recorded), StoreError),
    /// The parts of the text of a turn between two numbers, both included.
    text_parts: fn(String, Int, Int) ->
      Result(List(domain.TextPart), StoreError),
  )
}
