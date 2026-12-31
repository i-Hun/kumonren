//// Takes a granted key from one written agent, and gives it back, while the
//// hub runs. The grant file is not changed.

import agent_fence
import agent_keys.{type Withheld, Withheld}
import audit
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/company
import hub/keyed_get
import hub/record
import hub/skills.{Address}
import hub/written_agent
import pog
import registry
import storage

pub const usage =
  "keyed list | keyed withhold KEY SCOPE/NAME | keyed allow KEY SCOPE/NAME"

/// Why nothing has changed.
pub type Failure {
  Usage
  GrantsNotRead(company.Problem)
  NoSuchKey(String)
  NoSuchAgent(String)
  RegistryNotRead(registry.Refusal)
  NotKept(storage.Failure)
}

pub fn describe(failure: Failure) -> String {
  case failure {
    Usage -> "usage: hub " <> usage
    GrantsNotRead(problem) -> string.inspect(problem)
    NoSuchKey(key) -> "no grant has the key " <> key
    NoSuchAgent(agent) -> "no published agent " <> agent
    RegistryNotRead(_) | NotKept(_) -> "database unavailable"
  }
}

/// The text to print. `get` reads a setting of the hub.
pub fn run(
  database: pog.Connection,
  get: fn(String) -> option.Option(String),
  arguments: List(String),
) -> Result(String, Failure) {
  case arguments {
    ["list"] -> {
      use all <- result.map(
        agent_keys.all(database) |> result.map_error(NotKept),
      )
      list.map(all, line) |> string.join("\n")
    }
    ["withhold", key, agent] -> {
      use client <- result.try(
        keyed_get.read(get) |> result.map_error(GrantsNotRead),
      )
      use <- bool.guard(
        !list.contains(keyed_get.keys(client), key),
        Error(NoSuchKey(key)),
      )
      use withheld <- result.try(named(database, key, agent))
      change(database, "keyed.withheld", withheld, agent_keys.withhold)
    }
    // A key or an agent that is gone can still be given back.
    ["allow", key, agent] -> {
      use address <- result.try(
        written_agent.parse_address(agent)
        |> option.to_result(NoSuchAgent(agent)),
      )
      let Address(scope, name) = address
      let withheld = Withheld(key, scope, name)
      change(database, "keyed.allowed", withheld, agent_keys.allow)
    }
    _ -> Error(Usage)
  }
}

fn line(withheld: Withheld) -> String {
  withheld.key <> " " <> withheld.scope <> "/" <> withheld.name
}

fn named(
  database: pog.Connection,
  key: String,
  agent: String,
) -> Result(Withheld, Failure) {
  let missing = NoSuchAgent(agent)
  use Address(scope, name) <- result.try(
    written_agent.parse_address(agent) |> option.to_result(missing),
  )
  use known <- result.try(
    agent_fence.known(database, scope, name)
    |> result.try_recover(fn(refusal) {
      case refusal == registry.NotFound {
        True -> Ok(False)
        False -> Error(RegistryNotRead(refusal))
      }
    }),
  )
  use <- bool.guard(!known, Error(missing))
  Ok(Withheld(key, scope, name))
}

fn change(
  database: pog.Connection,
  action: String,
  withheld: Withheld,
  store: fn(pog.Connection, Withheld) -> Result(Nil, storage.Failure),
) -> Result(String, Failure) {
  use transaction <- storage.transaction(database, NotKept)
  use _ <- result.try(store(transaction, withheld) |> result.map_error(NotKept))
  let entry =
    record.action(
      audit.Installation,
      None,
      action,
      withheld.scope <> "/" <> withheld.name,
      audit.Done,
    )
  let entry =
    audit.Action(
      ..entry,
      facts: dict.from_list([#("key", audit.Code(withheld.key))]),
    )
  use _ <- result.map(
    audit.record_action(transaction, entry) |> result.map_error(NotKept),
  )
  line(withheld)
}
