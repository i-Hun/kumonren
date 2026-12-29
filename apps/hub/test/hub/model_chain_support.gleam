//// A claimed turn with a chain of scripted models.

import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/budget_setting
import hub/config
import hub/context.{type Context}
import hub/model_setting
import hub/support.{type Turn}
import model_routes
import models
import objects
import pog
import task_models

const answer = "{\"content\":\"done\",\"reasoning\":\"\",\"tool_calls\":[]}"

pub const board = "person/local"

pub type Says {
  Answers
  Limited(wait_ms: Int)
  Unreachable
  Rejects
  /// The send goes out and no answer comes back.
  Lost
}

pub type World {
  World(
    database: pog.Connection,
    context: Context,
    session: String,
    turn: Turn,
    names: List(String),
    sends: Subject(String),
  )
}

/// A claimed turn whose chat chain is the given models, each on its own quota
/// unless two share one.
pub fn world(
  database: pog.Connection,
  routes: List(#(String, Says)),
  run: fn(World) -> Nil,
) -> Nil {
  let names = list.map(routes, fn(route) { support.fresh(route.0) })
  let sends = process.new_subject()
  let context = hub_with(database, names, routes, sends)
  let assert [first, ..backups] = names
  choose(database, Some(first), backups)
  let session = support.fresh("chain")
  let turn = support.claimed(context, session)
  run(World(database:, context:, session:, turn:, names:, sends:))
  choose(database, None, [])
}

/// What an owner saves: the primary and the backups in their order.
pub fn choose(
  database: pog.Connection,
  first: Option(String),
  backups: List(String),
) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      database,
      board,
      "chat",
      first,
      support.fresh("primary"),
    )
  let assert Ok(_) =
    task_models.configure_backups(
      database,
      board,
      "chat",
      backups,
      support.fresh("backups"),
    )
  Nil
}

/// A new hub over the same database: what a restart keeps.
pub fn hub_with(
  database: pog.Connection,
  names: List(String),
  routes: List(#(String, Says)),
  sends: Subject(String),
) -> Context {
  hub_retrying(database, names, routes, sends, 1, 40)
}

/// `attempts` is how often a route repeats a refused send; the hub uses 3.
/// `requests` is the request limit of a turn on these models.
pub fn hub_retrying(
  database: pog.Connection,
  names: List(String),
  routes: List(#(String, Says)),
  sends: Subject(String),
  attempts: Int,
  requests: Int,
) -> Context {
  let ids = list.take(["A", "B", "C"], list.length(names))
  let settings =
    list.flat_map(list.zip(ids, names), fn(entry) {
      let #(id, name) = entry
      let prefix = "KUMONREN_" <> id <> "_"
      [
        #(prefix <> "MODEL", name),
        #(prefix <> "MODEL_PROFILE", "guided"),
        #(prefix <> "PRICE_VERSION", "test-2"),
        #(prefix <> "INPUT_PRICE", "3000000"),
        #(prefix <> "OUTPUT_PRICE", "4000000"),
        #(prefix <> "MAX_OUTPUT_TOKENS", "2000"),
        #(prefix <> "CONTEXT_TOKENS", "12000"),
        #(prefix <> "MODEL_URL", "http://second.invalid/v1"),
        #(prefix <> "MODEL_KEY", "second-key"),
        #(prefix <> "MODEL_TIMEOUT_SECONDS", "120"),
        #(prefix <> "TURN_LIMIT_MICRO", "900000"),
        #(prefix <> "TURN_REQUEST_LIMIT", int.to_string(requests)),
      ]
    })
  let values =
    dict.from_list(
      list.append(support.settings(), [
        #("KUMONREN_ADDITIONAL_MODELS", string.join(ids, ",")),
        ..settings
      ]),
    )
  let assert Ok(config) = config.read(support.reader(values))
  let assert Ok(retry) = models.retry_policy(attempts, 1, 1000, 620_000)
  let additional =
    list.map(list.zip(config.additional_models, routes), fn(entry) {
      let #(other, #(kind, says)) = entry
      let name = other.model
      // Routes named "shared" spend one credential.
      let quota = case kind {
        "shared" -> "shared" <> string.concat(list.take(names, 1))
        _ -> name
      }
      model_setting.Model(
        ..other,
        quota:,
        retry:,
        provider: provider(name, says, sends),
      )
    })
  let config = config.Config(..config, additional_models: additional)
  let assert Ok(Nil) = budget_setting.write(database, config)
  context.Context(
    ..context.build(database, config, Some(provider("default", Answers, sends))),
    claim_seconds: 900,
    bucket: objects.in_memory(),
    retry:,
  )
}

pub fn provider(
  name: String,
  says: Says,
  sends: Subject(String),
) -> models.Provider {
  models.provider(fn(_) {
    process.send(sends, name)
    case says {
      Answers -> Ok(models.Answer(name, answer, 100, 10, 0, 0))
      Limited(wait) ->
        Error(models.Interrupted(models.Refused(429, models.AskedMs(wait))))
      Unreachable -> Error(models.Interrupted(models.NotConnected))
      Rejects -> Error(models.Interrupted(models.Refused(401, models.NotAsked)))
      Lost -> Error(models.Interrupted(models.Lost("connection_reset")))
    }
  })
}

pub fn ask(world: World, key: String) -> #(Int, String) {
  let assert [first, ..] = world.names
  support.call(
    world.context,
    world.turn,
    world.turn.token,
    "model-calls",
    key,
    support.model_body(first),
  )
}

/// The sends so far, each model once per run of repeats.
pub fn sent(world: World) -> List(String) {
  drain(world.sends, [])
  |> list.reverse
  |> list.chunk(fn(name) { name })
  |> list.filter_map(list.first)
}

pub fn drain(sends: Subject(String), found: List(String)) -> List(String) {
  case process.receive(sends, 0) {
    Ok(name) -> drain(sends, [name, ..found])
    Error(Nil) -> found
  }
}

pub fn reasons(world: World, key: String) -> List(#(String, String)) {
  let assert Ok(skips) =
    model_routes.skips(world.database, [world.turn.id <> "/" <> key])
  list.map(skips, fn(skip) { #(skip.route, skip.reason) })
}
