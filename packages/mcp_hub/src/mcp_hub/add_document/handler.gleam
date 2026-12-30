//// Slice: add an immutable document. An operator's configuration calls it,
//// never a model: a document is the report product's own file, not output.

import gleam/result
import mcp_hub/add_document/postgres
import mcp_hub/domain
import mcp_hub/ports
import mcp_hub/report
import pog.{type Connection} as _

/// `body` is the JSON of a report as its product wrote it.
pub type Command {
  Command(name: String, body: String)
}

/// Why the document was not stored.
pub type Refusal {
  InvalidName
  InvalidReport
  /// The name already holds another body. A document never changes.
  NameTaken
  TryAgain
  Failed(detail: String)
}

/// The body has to be a report that this module can read. The same body again
/// is no error.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(domain.Receipt, Refusal) {
  use name <- result.try(
    domain.name(command.name) |> result.map_error(fn(_) { InvalidName }),
  )
  use _ <- result.try(
    report.parse(command.body) |> result.replace_error(InvalidReport),
  )
  let sha256 = domain.digest(command.body)
  use stored <- result.try(
    postgres.add(database, domain.name_value(name), sha256, command.body)
    |> result.map_error(store_refusal),
  )
  domain.receipt(sha256, stored) |> result.replace_error(NameTaken)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
