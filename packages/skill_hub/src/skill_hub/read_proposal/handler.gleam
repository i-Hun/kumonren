//// Slice: one proposal with its files. The owner compares them with the files
//// of the version that it changes.

import gleam/option.{None, Some}
import gleam/result
import pog.{type Connection} as _
import skill_hub/check
import skill_hub/domain
import skill_hub/read_proposal/postgres
import skill_hub/store

/// The scopes are those of `list_proposals`.
pub type Command {
  Command(scopes: List(String), using: List(String), id: String)
}

/// A proposal that the person may not see is `NotFound`.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(#(domain.Proposal, List(domain.File)), store.Refusal) {
  let Command(scopes:, using:, id:) = command
  use _ <- result.try(domain.check_identifier(id, "id"))
  use found <- result.try(
    postgres.find(database, scopes, using, id)
    |> result.map_error(domain.Refused),
  )
  case found {
    Some(#(proposal, body)) -> Ok(#(proposal, check.files(body)))
    None -> Error(domain.NotFound)
  }
}
