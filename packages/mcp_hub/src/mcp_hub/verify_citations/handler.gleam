//// Slice: check the citations of an answer against the documents that this
//// turn has read.

import gleam/dict.{type Dict}
import gleam/result
import mcp_hub/domain
import mcp_hub/ports
import mcp_hub/report
import mcp_hub/verify_citations/postgres
import pog.{type Connection} as _

/// A number that the answer quotes and where it says it is from.
pub type Citation {
  Citation(document: String, pointer: String, value: Int)
}

/// All citations of one answer.
pub type Command {
  Command(turn_id: String, citations: List(Citation))
}

/// Why the answer cannot be accepted, or not be checked now.
pub type Refusal {
  InvalidTurnId
  /// Zero-based index of the first bad citation. It never holds the text of
  /// the model.
  InvalidCitation(index: Int)
  TryAgain
  Failed(detail: String)
}

/// An empty list is `Ok`: two equal reports have no differences. The caller
/// extracts the citations from the answer and decides whether the answer may
/// have none.
pub fn handle(database: Connection, command: Command) -> Result(Nil, Refusal) {
  use turn <- result.try(
    domain.turn_id(command.turn_id)
    |> result.map_error(fn(_) { InvalidTurnId }),
  )
  case command.citations {
    [] -> Ok(Nil)
    citations -> {
      use approved <- result.try(
        postgres.documents_read_by(database, domain.turn_id_value(turn))
        |> result.map_error(store_refusal)
        |> result.try(values),
      )
      check(citations, approved, 0)
    }
  }
}

type Values =
  Dict(String, Dict(String, Int))

fn values(documents: List(ports.Document)) -> Result(Values, Refusal) {
  case documents {
    [] -> Ok(dict.new())
    [document, ..rest] -> {
      use parsed <- result.try(
        report.parse(document.body)
        |> result.replace_error(Failed(
          "document " <> document.name <> " does not parse",
        )),
      )
      use approved <- result.try(values(rest))
      Ok(dict.insert(approved, document.name, report.values(parsed)))
    }
  }
}

fn check(
  citations: List(Citation),
  approved: Values,
  index: Int,
) -> Result(Nil, Refusal) {
  case citations {
    [] -> Ok(Nil)
    [citation, ..rest] ->
      case is_allowed(citation, approved) {
        True -> check(rest, approved, index + 1)
        False -> Error(InvalidCitation(index))
      }
  }
}

fn is_allowed(citation: Citation, approved: Values) -> Bool {
  case dict.get(approved, citation.document) {
    Ok(values) ->
      case dict.get(values, citation.pointer) {
        Ok(value) -> value == citation.value
        Error(Nil) -> False
      }
    Error(Nil) -> False
  }
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
