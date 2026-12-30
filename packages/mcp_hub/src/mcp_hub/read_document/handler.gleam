//// Slice: read one document of a turn. The turn id came from a verified token,
//// so it is trusted here. A successful read is recorded in the audit journal.

import gleam/list
import gleam/result
import mcp_hub/domain
import mcp_hub/ports
import mcp_hub/read_document/postgres
import pog.{type Connection} as _

/// `granted_tools` are those of the token of the turn.
pub type Command {
  Command(
    turn_id: String,
    granted_tools: List(String),
    tool: String,
    document: String,
  )
}

/// `content` is JSON with the allowed fields only; `sha256` is of the whole
/// body.
pub type Document {
  Document(name: String, sha256: String, content: String)
}

/// Why the turn did not get the document.
pub type Refusal {
  /// Not the read tool, or the turn was not granted it.
  ToolDenied
  InvalidTurnId
  /// No such document, or the name is not a document name.
  UnknownDocument
  TryAgain
  Failed(detail: String)
}

/// From now on the turn may cite this document.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(Document, Refusal) {
  use _ <- result.try(allowed(command.tool, command.granted_tools))
  use turn <- result.try(
    domain.turn_id(command.turn_id)
    |> result.map_error(fn(_) { InvalidTurnId }),
  )
  use name <- result.try(
    domain.name(command.document)
    |> result.map_error(fn(_) { UnknownDocument }),
  )
  use found <- result.try(
    postgres.read(database, domain.name_value(name), domain.turn_id_value(turn))
    |> result.map_error(store_refusal),
  )
  case found {
    ports.Unknown -> Error(UnknownDocument)
    ports.Read(name:, sha256:, content:) ->
      Ok(Document(name:, sha256:, content:))
  }
}

fn allowed(tool: String, granted_tools: List(String)) -> Result(Nil, Refusal) {
  case tool == domain.read_tool && list.contains(granted_tools, tool) {
    True -> Ok(Nil)
    False -> Error(ToolDenied)
  }
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
