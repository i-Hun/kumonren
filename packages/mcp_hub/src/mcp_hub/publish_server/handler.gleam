//// Slice: puts a server into use, or its next version.

import gleam/bool
import gleam/result
import mcp_hub/catalog
import mcp_hub/ports

/// `body` is the text that `catalog.read` takes. The caller has checked the
/// right of the person.
pub type Command {
  Command(scope: String, name: String, body: String, person: String)
}

/// Why the version in use stays as it was.
pub type Refusal {
  InvalidServerName
  InvalidServer(problem: String)
  NameTaken
  Store(ports.StoreError)
}

/// The number of the version in use now, and whether it is a new one: the same
/// text again changes nothing.
pub fn handle(
  store: ports.Catalog,
  command: Command,
) -> Result(#(Int, Bool), Refusal) {
  let Command(scope:, name:, body:, person:) = command
  use <- bool.guard(!catalog.valid_name(name), Error(InvalidServerName))
  use <- bool.guard(scope == "", Error(InvalidServer("scope is empty")))
  use _ <- result.try(
    catalog.read(body)
    |> result.map_error(fn(problem) {
      InvalidServer(catalog.problem_to_string(problem))
    }),
  )
  store.publish(catalog.Entry(name:, scope:), body, person)
  |> result.map_error(fn(error) {
    case error {
      ports.ServerNameTaken -> NameTaken
      ports.PublishBlocked(problem:) -> InvalidServer(problem)
      ports.PublishRefused(error) -> Store(error)
    }
  })
}
