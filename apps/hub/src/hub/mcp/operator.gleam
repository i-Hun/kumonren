//// What whoever runs the installation does with MCP servers from the command
//// line: `server read` and `server list` change nothing. `server reseal` changes
//// only the secret that keys are sealed with. For `server publish`,
//// `server on`, `server off`, `server key` and `server forget-key` a person is
//// named, who needs the right to publish in the scope, and the action log keeps
//// their id.

import audit
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/gateway
import hub/record
import mcp_calls
import mcp_hub
import mcp_hub/rotation
import people
import pog
import rights
import simplifile

pub type Command {
  ListServers
  /// Seals every stored key with the secret of now.
  ResealKeys
  /// Prints the text for `publish` with all tools that a server has, for a person
  /// to read and to cut. `key` is a header and the file with its value.
  ReadServer(url: String, key: Option(#(String, String)))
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
  "server list | server reseal | server read URL [HEADER FILE] | server publish PERSON_ID SCOPE NAME FILE | server on|off PERSON_ID SCOPE NAME | server key PERSON_ID SCOPE NAME HEADER FILE | server forget-key PERSON_ID SCOPE NAME"

const hidden_text =
  "the text holds invisible or direction-changing characters. Take them out, or write them as \\uXXXX"

/// The arguments after `server`.
pub fn parse(arguments: List(String)) -> Result(Command, Nil) {
  case arguments {
    ["list"] -> Ok(ListServers)
    ["reseal"] -> Ok(ResealKeys)
    ["read", url] -> Ok(ReadServer(url:, key: None))
    ["read", url, header, file] ->
      Ok(ReadServer(url:, key: Some(#(header, file))))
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

/// The text to print. After an `Error` nothing has changed. `vault` opens the
/// keys of servers.
pub fn run(
  db: pog.Connection,
  vault: fn() -> Result(mcp_hub.Vault, String),
  command: Command,
) -> Result(String, String) {
  let catalog = mcp_hub.catalog(db)
  case command {
    ListServers -> servers(catalog)
    ResealKeys -> {
      use vault <- result.try(vault())
      rotation.reseal(db, vault) |> result.map(resealed)
    }
    ReadServer(url:, key:) -> {
      use key <- result.try(
        list.try_map(option.values([key]), fn(key) {
          key_value(key.1) |> result.map(fn(value) { #(key.0, value) })
        }),
      )
      mcp_calls.read_server(url:, key:) |> result.map(visible)
    }
    Change(person:, scope:, server:, change:) -> {
      use _ <- result.try(allowed(db, person, scope))
      case change {
        PublishServer(file:) -> {
          use body <- result.try(read(file))
          use <- bool.guard(gateway.hides(body), Error(hidden_text))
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
          use keys <- result.try(keys(db, vault))
          use value <- result.try(key_value(file))
          mcp_hub.keep_server_key(
            catalog,
            keys,
            scope:,
            server:,
            header:,
            value:,
            person:,
          )
          |> result.map(fn(url) {
            "The key of " <> server <> " is kept for " <> url
          })
          |> result.map_error(refusal)
        }
        ForgetKey -> {
          use keys <- result.try(keys(db, vault))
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

/// What the operator reads before they remove the previous secret.
fn resealed(report: rotation.Report) -> String {
  let done = "Sealed again: " <> int.to_string(report.resealed) <> ". "
  case report.left {
    [] -> done <> "No key needs the previous secret any more."
    left ->
      done
      <> "Left: "
      <> int.to_string(list.length(left))
      <> ".\n"
      <> string.join(list.map(left, left_line), "\n")
  }
}

fn left_line(left: rotation.Left) -> String {
  let key = case left.owner {
    None -> left.server
    Some(person) -> left.server <> " of " <> person
  }
  key
  <> case left.busy {
    True -> ": in use, run again"
    False -> ": neither secret opens it, it has to be given again"
  }
}

/// A server may hide words for the model in a description. Here they show, and in
/// JSON they mean the same.
fn visible(text: String) -> String {
  string.to_utf_codepoints(text)
  |> list.map(fn(point) {
    let letter = string.from_utf_codepoints([point])
    use <- bool.guard(!gateway.hides(letter), letter)
    let code = string.utf_codepoint_to_int(point)
    case code > 0xFFFF {
      False -> escaped(code)
      // JSON has two halves for these.
      True ->
        escaped(0xD800 + { code - 0x10000 } / 0x400)
        <> escaped(0xDC00 + { code - 0x10000 } % 0x400)
    }
  })
  |> string.concat
}

fn escaped(code: Int) -> String {
  "\\u" <> string.pad_start(int.to_base16(code), to: 4, with: "0")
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
    Error("this person is unknown, disabled or has to sign in first"),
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
  vault: fn() -> Result(mcp_hub.Vault, String),
) -> Result(mcp_hub.Keys, String) {
  vault() |> result.map(mcp_hub.keys(db, _, mcp_hub.ask_provider))
}

/// Editors and `echo` end a file with a line break.
fn key_value(file: String) -> Result(String, String) {
  read(file) |> result.map(string.trim_end)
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
    mcp_hub.PersonalKeys | mcp_hub.NotConnected(_) ->
      "each person gives this server a key of their own"
    mcp_hub.CatalogUnavailable -> "the database does not answer"
    mcp_hub.CatalogBroken(detail:) -> detail
  }
}
