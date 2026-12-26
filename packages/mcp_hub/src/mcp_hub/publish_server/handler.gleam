//// Slice: puts a server into use, or its next version.

import gleam/bool
import gleam/option.{type Option, Some}
import gleam/result
import mcp_hub/catalog.{type Audience}
import mcp_hub/ports
import mcp_hub/server_text

/// `body` is the text that `server_text.read` takes. The caller has checked the
/// right of the person.
pub type Command {
  Command(
    scope: String,
    name: String,
    body: String,
    /// `None` leaves who may use the server as it is. A new one is for
    /// everybody in its scope.
    audience: Option(Audience),
    person: String,
  )
}

/// Why the version in use stays as it was.
pub type Refusal {
  InvalidServerName
  InvalidServer(problem: String)
  NameTaken
  Store(ports.StoreError)
}

/// The version in use now. The same text again changes nothing.
pub fn handle(
  store: ports.Catalog,
  command: Command,
) -> Result(ports.Published, Refusal) {
  let Command(scope:, name:, body:, audience:, person:) = command
  // No team at all would be a server for nobody, which switching it off says.
  use <- bool.guard(
    audience == Some(catalog.Teams([])),
    Error(InvalidServer("no team is named")),
  )
  use <- bool.guard(!catalog.valid_name(name), Error(InvalidServerName))
  use <- bool.guard(scope == "", Error(InvalidServer("scope is empty")))
  use _ <- result.try(
    server_text.read(body)
    |> result.map_error(fn(problem) {
      InvalidServer(server_text.problem_to_string(problem))
    }),
  )
  let entry = catalog.Entry(name:, scope:, audience: catalog.Everybody)
  store.publish(entry, body, audience, person)
  |> result.map_error(fn(error) {
    case error {
      ports.ServerNameTaken -> NameTaken
      ports.PublishBlocked(problem:) -> InvalidServer(problem)
      ports.PublishRefused(error) -> Store(error)
    }
  })
}
