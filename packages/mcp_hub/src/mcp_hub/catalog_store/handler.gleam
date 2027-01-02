//// Slice: puts a server into use, or its next version.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Audience, type Entry, type Switch}
import mcp_hub/catalog_store/postgres
import mcp_hub/ports
import mcp_hub/server_text
import pog.{type Connection} as _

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
pub fn publish(
  database: Connection,
  command: Command,
) -> Result(ports.Published, Refusal) {
  use Nil <- result.try(validate(command))
  let Command(scope:, name:, body:, audience:, person:) = command
  let entry = catalog.Entry(name:, scope:, audience: catalog.Everybody)
  postgres.publish(database, entry, body, audience, person)
  |> result.map_error(publish_error)
}

pub fn publish_if_empty(
  database: Connection,
  command: Command,
) -> Result(Option(ports.Published), Refusal) {
  use Nil <- result.try(validate(command))
  let Command(scope:, name:, body:, person:, ..) = command
  let entry = catalog.Entry(name:, scope:, audience: catalog.Everybody)
  postgres.publish_if_empty(database, entry, body, person)
  |> result.map_error(publish_error)
}

/// The caller's words for a new version and for the same text again.
pub fn versioned(
  new: fn(Int) -> published,
  same: fn(Int) -> published,
) -> fn(ports.Published) -> published {
  fn(value) {
    case value {
      ports.NewVersion(version) -> new(version)
      ports.SameVersion(version) -> same(version)
    }
  }
}

fn publish_error(error: ports.PublishError) -> Refusal {
  case error {
    ports.ServerNameTaken -> NameTaken
    ports.PublishBlocked(problem:) -> InvalidServer(problem)
    ports.PublishRefused(error) -> Store(error)
  }
}

pub fn switch(
  database: Connection,
  entry: Entry,
  to: Switch,
  person: String,
) -> Result(ports.Switched, ports.StoreError) {
  postgres.switch(database, entry, to, person, None)
}

pub fn validate(command: Command) -> Result(Nil, Refusal) {
  let Command(scope:, name:, body:, audience:, ..) = command
  // No team at all would be a server for nobody, which switching it off says.
  use <- bool.guard(
    audience == Some(catalog.Teams([])),
    Error(InvalidServer("no team is named")),
  )
  use <- bool.guard(!catalog.valid_name(name), Error(InvalidServerName))
  use <- bool.guard(scope == "", Error(InvalidServer("scope is empty")))
  server_text.read(body)
  |> result.replace(Nil)
  |> result.map_error(fn(problem) {
    InvalidServer(server_text.problem_to_string(problem))
  })
}
