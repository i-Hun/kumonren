//// What whoever runs the installation does with MCP servers from the command
//// line: `server list`, `server publish`, `server on`, `server off`,
//// `server key` and `server forget-key`. A person is named, who needs the right
//// to publish in the scope, and the action log keeps their id.

import audit
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/record
import mcp_hub
import people
import pog
import rights
import simplifile

pub type Command {
  ListServers
  Change(person: String, scope: String, server: String, change: Change)
}

/// The text of a server and its key come from a file, `/dev/stdin` too: an
/// argument would be in the list of processes.
pub type Change {
  PublishServer(file: String)
  SwitchServer(on: Bool)
  KeepKey(header: String, file: String)
  ForgetKey
}

pub const usage =
  "server list | server publish PERSON_ID SCOPE NAME FILE | server on|off PERSON_ID SCOPE NAME | server key PERSON_ID SCOPE NAME HEADER FILE | server forget-key PERSON_ID SCOPE NAME"

/// The arguments after `server`.
pub fn parse(arguments: List(String)) -> Result(Command, Nil) {
  case arguments {
    ["list"] -> Ok(ListServers)
    ["publish", person, scope, server, file] ->
      Ok(Change(person, scope, server, PublishServer(file:)))
    ["on", person, scope, server] ->
      Ok(Change(person, scope, server, SwitchServer(on: True)))
    ["off", person, scope, server] ->
      Ok(Change(person, scope, server, SwitchServer(on: False)))
    ["key", person, scope, server, header, file] ->
      Ok(Change(person, scope, server, KeepKey(header:, file:)))
    ["forget-key", person, scope, server] ->
      Ok(Change(person, scope, server, ForgetKey))
    _ -> Error(Nil)
  }
}

/// The text to print. After an `Error` nothing has changed. `secret` opens the
/// keys of servers.
pub fn run(
  db: pog.Connection,
  secret: fn() -> Result(String, String),
  command: Command,
) -> Result(String, String) {
  let catalog = mcp_hub.catalog(db)
  case command {
    ListServers -> servers(catalog)
    Change(person:, scope:, server:, change:) -> {
      use _ <- result.try(allowed(db, person, scope))
      case change {
        PublishServer(file:) -> {
          use body <- result.try(read(file))
          mcp_hub.publish_server(catalog, scope:, name: server, body:, person:)
          |> result.map(fn(published) {
            case published {
              mcp_hub.Published(version:) ->
                server <> " has version " <> string.inspect(version) <> "."
              mcp_hub.Unchanged(version:) ->
                server
                <> " has this text already, as version "
                <> string.inspect(version)
                <> "."
            }
          })
          |> result.map_error(refusal)
        }
        SwitchServer(on:) ->
          mcp_hub.switch_server(
            catalog,
            scope:,
            name: server,
            enabled: on,
            person:,
          )
          |> result.replace(case on {
            True -> server <> " is on."
            False -> server <> " is off."
          })
          |> result.map_error(refusal)
        KeepKey(header:, file:) -> {
          use keys <- result.try(keys(db, secret))
          use value <- result.try(read(file))
          mcp_hub.keep_server_key(
            catalog,
            keys,
            scope:,
            server:,
            header:,
            // Editors and `echo` end a file with a line break.
            value: string.trim_end(value),
            person:,
          )
          |> result.map(fn(url) {
            "The key of " <> server <> " is kept for " <> url
          })
          |> result.map_error(refusal)
        }
        ForgetKey -> {
          use keys <- result.try(keys(db, secret))
          mcp_hub.forget_server_key(keys, scope:, server:, person:)
          |> result.map(fn(forgotten) {
            case forgotten {
              True -> server <> " gets no key any more."
              False -> server <> " had no key."
            }
          })
          |> result.map_error(refusal)
        }
      }
    }
  }
}

fn servers(catalog: mcp_hub.Catalog) -> Result(String, String) {
  let problems = process.new_subject()
  mcp_hub.routes(catalog, report: process.send(problems, _))
  |> result.map(fn(servers) {
    list.map(servers, fn(server) { server.0 <> "  " <> server.1 })
    |> list.append(received(problems))
    |> string.join("\n")
  })
  |> result.map_error(refusal)
}

fn received(problems: Subject(String)) -> List(String) {
  case process.receive(problems, 0) {
    Ok(problem) -> [problem, ..received(problems)]
    Error(Nil) -> []
  }
}

/// A refusal is in the action log, like one of a `team` command.
fn allowed(
  db: pog.Connection,
  person: String,
  scope: String,
) -> Result(Nil, String) {
  use active <- result.try(
    people.is_active(people.postgres(db), person_id: person)
    |> result.map_error(string.inspect),
  )
  use <- bool.guard(
    !active,
    Error("this person is unknown, waiting, disabled or has to sign in first"),
  )
  rights.check(rights.postgres(db), person:, action: rights.Publish, scope:)
  |> result.map_error(fn(refusal) {
    case list.contains([rights.NotFound, rights.Denied], refusal) {
      True -> denied(db, person, scope)
      False -> string.inspect(refusal)
    }
  })
}

fn denied(db: pog.Connection, person: String, scope: String) -> String {
  let text = person <> " may not publish in " <> scope
  let entry =
    record.action(
      audit.Person(person),
      None,
      "mcp.server_changed",
      scope,
      audit.Denied,
    )
  case audit.record_action(db, entry) {
    Ok(Nil) -> text
    Error(failure) ->
      text <> ", and this was not recorded: " <> string.inspect(failure)
  }
}

fn keys(
  db: pog.Connection,
  secret: fn() -> Result(String, String),
) -> Result(mcp_hub.Keys, String) {
  use secret <- result.try(secret())
  mcp_hub.keys(db, secret) |> result.replace_error("the secret is too short")
}

fn read(file: String) -> Result(String, String) {
  simplifile.read(file)
  |> result.map_error(fn(error) {
    file <> ": " <> simplifile.describe_error(error)
  })
}

fn refusal(refusal: mcp_hub.CatalogRefusal) -> String {
  case refusal {
    mcp_hub.BadServerName ->
      "a name has up to 63 lowercase letters, digits and inner hyphens"
    mcp_hub.BadServer(problem:) -> problem
    mcp_hub.ServerNameTaken -> "a server of another scope has this name"
    mcp_hub.NoSuchServer | mcp_hub.NoSuchTool ->
      "this scope has no such server, or it is off"
    mcp_hub.BadHeader -> "this header cannot carry a key"
    mcp_hub.BadKey -> "a key has visible ASCII characters, up to 8 KB"
    mcp_hub.NoKeyWithSession ->
      "a server of 2025-11-25 cannot get a key yet (ADR-0006)"
    mcp_hub.CatalogUnavailable -> "the database does not answer"
    mcp_hub.CatalogBroken(detail:) -> detail
  }
}
