//// Slice: replace the text of a record.

import gleam/result
import memory/domain
import memory/ports

/// The old text is not kept.
pub fn handle(
  store: ports.Store,
  named: ports.Named,
  text: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_text(text) |> result.map_error(ports.Refused),
  )
  store.correct(named, text)
}
