//// Takes a granted key from one agent, and gives it back, while the hub runs.
//// The grant file is not changed.

import agent_fence
import agent_keys.{type Withheld, Withheld}
import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/agent_scope
import hub/company
import hub/keyed_get
import hub/record
import hub/skills.{Address}
import hub/written_agent
import people
import pog
import registry
import rights
import storage

pub const usage =
  "keyed list | keyed withhold KEY SCOPE/NAME | keyed allow KEY SCOPE/NAME"

/// Why nothing has changed.
pub type Failure {
  Usage
  GrantsNotRead(company.Problem)
  NoSuchKey(String)
  NoSuchAgent(String)
  NotWithheld(String)
  RegistryNotRead(registry.Refusal)
  PeopleNotRead(people.Refusal)
  TeamsNotRead(rights.Refusal)
  NotKept(storage.Failure)
}

pub fn describe(failure: Failure) -> String {
  case failure {
    Usage -> "usage: hub " <> usage
    GrantsNotRead(problem) -> string.inspect(problem)
    NoSuchKey(key) -> "no grant has the key " <> key
    NoSuchAgent(agent) -> "no agent " <> agent
    NotWithheld(line) -> "nothing to give back, not withheld: " <> line
    RegistryNotRead(_) | PeopleNotRead(_) | TeamsNotRead(_) | NotKept(_) ->
      "database unavailable"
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
      use changed <- result.map(change(
        database,
        "keyed.withheld",
        withheld,
        agent_keys.withhold,
      ))
      case changed {
        True -> line(withheld)
        False -> "already withheld: " <> line(withheld)
      }
    }
    // A key or an agent that is gone can still be given back.
    ["allow", key, agent] -> {
      use address <- result.try(
        written_agent.parse_address(agent)
        |> option.to_result(NoSuchAgent(agent)),
      )
      let Address(scope, name) = address
      let withheld = Withheld(key, scope, name)
      use changed <- result.try(change(
        database,
        "keyed.allowed",
        withheld,
        agent_keys.allow,
      ))
      case changed {
        True -> Ok(line(withheld))
        False -> Error(NotWithheld(line(withheld)))
      }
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
  use known <- result.try(known(database, scope, name))
  use <- bool.guard(!known, Error(missing))
  Ok(Withheld(key, scope, name))
}

fn known(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, Failure) {
  use <- bool.lazy_guard(scope == agent_scope.person_scope, fn() {
    people.find_person(people.postgres(database), person_id: name)
    |> result.replace(True)
    |> result.try_recover(fn(refusal) {
      case refusal == people.UnknownPerson {
        True -> Ok(False)
        False -> Error(PeopleNotRead(refusal))
      }
    })
  })
  use <- bool.lazy_guard(scope == agent_scope.team_scope, fn() {
    rights.scope_exists(rights.postgres(database), scope: "team/" <> name)
    |> result.map_error(TeamsNotRead)
  })
  agent_fence.known(database, scope, name)
  |> result.try_recover(fn(refusal) {
    case refusal == registry.NotFound {
      True -> Ok(False)
      False -> Error(RegistryNotRead(refusal))
    }
  })
}

fn change(
  database: pog.Connection,
  action: String,
  withheld: Withheld,
  store: fn(pog.Connection, Withheld) -> Result(Bool, storage.Failure),
) -> Result(Bool, Failure) {
  use transaction <- storage.transaction(database, NotKept)
  use changed <- result.try(
    store(transaction, withheld) |> result.map_error(NotKept),
  )
  use <- bool.guard(!changed, Ok(False))
  let entry =
    record.action(
      audit.Installation,
      None,
      action,
      withheld.scope <> "/" <> withheld.name,
      audit.Done,
    )
  let entry =
    audit.Action(..entry, facts: dict.from_list([key_fact(withheld.key)]))
  use _ <- result.map(
    audit.record_action(transaction, entry) |> result.map_error(NotKept),
  )
  True
}

/// The log takes no `~` and at most 128 characters, a grant takes any key of
/// letters, digits and `-._~`: such a key is told by its digest.
fn key_fact(key: String) -> #(String, audit.Fact) {
  case string.length(key) <= 128 && !string.contains(key, "~") {
    True -> #("key", audit.Code(key))
    False -> {
      let digest = crypto.hash(crypto.Sha256, <<key:utf8>>)
      let text = bit_array.base16_encode(digest) |> string.lowercase
      #("key_sha256", audit.Code(text))
    }
  }
}
