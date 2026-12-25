//// Slice: one proposal with its files. The owner compares them with the files
//// of the version that it changes.

import gleam/option.{None, Some}
import gleam/result
import skill_hub/check
import skill_hub/domain
import skill_hub/ports

/// The scopes are those of `list_proposals`.
pub type Command {
  Command(scopes: List(String), using: List(String), id: String)
}

/// A proposal that the person may not see is `NotFound`.
pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(#(domain.Proposal, List(domain.File)), domain.Refusal(refusal)) {
  let Command(scopes:, using:, id:) = command
  use _ <- result.try(domain.check_identifier(id, "id"))
  use found <- result.try(
    store.find_proposal(scopes, using, id) |> result.map_error(domain.Refused),
  )
  case found {
    Some(#(proposal, body)) -> Ok(#(proposal, check.files(body)))
    None -> Error(domain.NotFound)
  }
}
