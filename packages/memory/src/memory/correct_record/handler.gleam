//// Slice: replace the text of a record.

import gleam/result
import memory/correct_record/postgres
import memory/domain
import memory/ports
import pog.{type Connection} as _

/// The old text is not kept.
pub fn handle(
  database: Connection,
  named: ports.Named,
  text: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(
    domain.check_text(text) |> result.map_error(ports.Refused),
  )
  postgres.correct(database, named, text)
}
