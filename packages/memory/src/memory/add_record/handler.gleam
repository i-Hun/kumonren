//// Slice: a person adds a record of their own.

import gleam/result
import memory/domain
import memory/ports

/// The same id with the same text is no error, with another text it is
/// `IdReused`.
pub fn handle(
  store: ports.Store,
  person person: String,
  record_id record_id: String,
  text text: String,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    domain.check_id(record_id, "record_id")
    |> result.try(fn(_) { domain.check_text(text) })
    |> result.map_error(ports.Refused),
  )
  store.add(person, record_id, text)
}
