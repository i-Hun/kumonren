//// Composition root of the hub: reads the configuration, wires adapters into
//// modules and starts the supervision tree.

import argv
import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/config.{type Config}
import hub/context
import hub/kept_objects
import hub/maintenance
import hub/mattermost/poller
import hub/mcp/gateway as mcp_gateway
import hub/mcp/operator as mcp_operator
import hub/mcp/settings as mcp_settings
import hub/objects_setting
import hub/operator
import hub/public_api
import hub/replay
import hub/replay/run
import hub/reports
import hub/router
import hub/sandbox_reaper
import hub/stop_closer
import hub/team_board/settle
import hub/traces/exporter
import hub/turn_events/watcher
import jobs
import mist
import people
import pog
import rights
import storage
import wisp
import wisp/wisp_mist

pub fn main() -> Nil {
  let outcome = case argv.load().arguments {
    [] -> serve()
    ["replay", turn_id] -> offline(turn_id)
    ["server", ..arguments] ->
      case mcp_operator.parse(arguments) {
        Ok(command) -> {
          use db <- result.try(one_connection())
          let vault = fn() { config.command_setting(mcp_settings.vault) }
          mcp_operator.run(db, vault, command)
          |> result.map(io.println)
        }
        Error(Nil) -> Error("usage: gleam run -- " <> mcp_operator.usage)
      }
    ["bucket"] -> {
      use db <- result.try(one_connection())
      use bucket <- result.try(
        config.command_setting(objects_setting.read)
        |> result.map_error(string.inspect),
      )
      kept_objects.report(db, bucket) |> result.map(io.println)
    }
    arguments ->
      case operator.parse(arguments) {
        Ok(command) -> operate(command)
        Error(Nil) ->
          Error(
            "usage: gleam run -- replay TURN_ID | people | administrator ID | disable ID | enable ID"
            <> " | team ADMIN_ID NAME PERSON_ID | spend [turns] | limits"
            <> " | limit person ID MICRO|none | limit team NAME MICRO|none"
            <> " | server ..."
            <> " | settle REQUEST_ID MODEL INPUT_TOKENS OUTPUT_TOKENS COST_MICRO | audit [AFTER_ID]"
            <> " | sandboxes | objects | bucket | maintenance | rights-now | restored RIGHTS_FILE | restored --without-rights",
          )
      }
  }
  case outcome {
    Ok(Nil) -> Nil
    Error(reason) -> panic as reason
  }
}

fn operate(command: operator.Command) -> Result(Nil, String) {
  use db <- result.try(one_connection())
  operator.run(db, command) |> result.map(io.println)
}

/// The database for a command that does its work and ends.
fn one_connection() -> Result(pog.Connection, String) {
  use url <- result.try(config.command_database())
  let name = process.new_name("command_database")
  use pool <- result.try(
    storage.pool(name, url, 1) |> result.replace_error("invalid DATABASE_URL"),
  )
  pog.start(pool)
  |> result.map(fn(started) { started.data })
  |> result.replace_error("database unavailable")
}

fn offline(turn_id: String) -> Result(Nil, String) {
  use db <- result.try(one_connection())
  use outcome <- result.map(replay.saved(db, turn_id))
  case outcome {
    run.Finished -> io.println("Replay matched: finished")
    run.Interrupted(position) ->
      io.println(
        "Replay matched: interrupted after event " <> int.to_string(position),
      )
  }
}

fn serve() -> Result(Nil, String) {
  wisp.configure_logger()
  let started = case config.load() {
    Error(error) -> Error(config.describe(error))
    Ok(config) -> start(config)
  }
  case started {
    Ok(Nil) -> Ok(process.sleep_forever())
    Error(reason) -> Error("hub did not start: " <> reason)
  }
}

/// Signs the cookie of a sign-in that has begun. The same key in every hub and
/// after a restart, because a person may come back from the provider to another one.
fn cookie_key(config: Config) -> String {
  crypto.hmac(<<"kumoren.hub.cookies":utf8>>, crypto.Sha256, <<
    config.access_token:utf8,
  >>)
  |> bit_array.base16_encode
}

/// Of every connection to this hub. By default Linux gives 128 kB, and a browser
/// or an event stream that is silent keeps them. Linux doubles this number. A long
/// body comes in more pieces, which costs a hub in the same network little.
const receive_buffer_bytes = 8192

fn start(config: Config) -> Result(Nil, String) {
  let name = process.new_name("hub_database")
  use _ <- result.try(objects_setting.check(config.bucket))
  case storage.pool(name, config.database_url, config.database_connections) {
    Error(storage.InvalidDatabaseUrl) -> Error("DATABASE_URL is not valid")
    Ok(pool) -> {
      let db = pog.named_connection(name)
      ffi.set_receive_buffer(receive_buffer_bytes)
      // Every connection holds the context.
      let context = ffi.share(context.build(db, config, Some(config.provider)))
      let gateway = case config.mcp {
        Some(settings) -> mcp_gateway.supervised(context, settings, config.bind)
        None -> []
      }
      let wisp =
        wisp_mist.handler(router.handle(_, context), cookie_key(config))
      let http =
        public_api.mist_handler(wisp, context)
        |> mist.new
        |> mist.bind(config.bind)
        |> mist.port(config.port)
      let company = fn(tree) {
        case config.company {
          Some(settings) -> supervisor.add(tree, people.supervised(settings))
          None -> tree
        }
      }
      let reaper = fn(tree) {
        case config.launcher {
          Some(launcher) ->
            supervisor.add(
              tree,
              sandbox_reaper.supervised(
                db,
                sandbox_reaper.launcher(launcher.url, launcher.token),
              ),
            )
          None -> tree
        }
      }
      let second_surface = fn(tree) {
        case context.mattermost {
          Some(_) -> supervisor.add(tree, poller.supervised(context))
          None -> tree
        }
      }
      let traces = fn(tree) {
        case config.traces {
          Some(settings) ->
            supervisor.add(tree, exporter.supervised(db, settings))
          None -> tree
        }
      }
      let tasks = maintenance.tasks()
      let tree =
        supervisor.new(supervisor.RestForOne)
        |> supervisor.add(pog.supervised(pool))
        |> supervisor.add(stop_closer.supervised(context.turns))
        |> supervisor.add(settle.supervised(context))
        |> reaper
        // Before the pages: a hub that is ready answers the gateway too.
        |> list.fold(gateway, _, supervisor.add)
        |> supervisor.add(mist.supervised(http))
        |> second_surface
        // The last ones: the pages of the hub do not restart with them.
        |> company
        |> supervisor.add(watcher.supervised(db, context.watcher))
        |> supervisor.add(jobs.supervised(
          config.database_url,
          list.map(tasks, maintenance.worker(_, db, context.bucket)),
        ))
        |> supervisor.add(maintenance.supervised(db, tasks))
        // The last one: nothing restarts with it.
        |> traces
        |> supervisor.start
      case tree {
        Ok(_) ->
          context.set_budget(db, config)
          |> result.map_error(fn(refusal) {
            "budget: " <> string.inspect(refusal)
          })
          |> result.try(fn(_) { name_administrator(db, config) })
          |> result.try(fn(_) {
            reports.load(context.documents, config.report_files)
          })
        Error(error) -> Error(string.inspect(error))
      }
    }
  }
}

/// Without a provider the local user is the only person, so they are the
/// administrator.
fn name_administrator(
  db: pog.Connection,
  config: Config,
) -> Result(Nil, String) {
  use <- bool.guard(config.company != None, Ok(Nil))
  let person = people.local_user.id
  case rights.first_administrator(rights.postgres(db), person:) {
    // Whoever is one already has appointed others or not.
    Ok(_) | Error(rights.AdministratorExists) -> Ok(Nil)
    Error(rights.Invalid(_) as refusal)
    | Error(rights.NotFound as refusal)
    | Error(rights.Denied as refusal)
    | Error(rights.TeamExists as refusal)
    | Error(rights.RoleChanged as refusal)
    | Error(rights.LastAdministrator as refusal)
    | Error(rights.TryAgain as refusal)
    | Error(rights.Failed(_) as refusal) ->
      Error("administrator: " <> string.inspect(refusal))
  }
}
