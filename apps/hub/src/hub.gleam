//// Composition root of the hub: reads the configuration, wires adapters into
//// modules and starts the supervision tree.

import argv
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/airflow_setting
import hub/audit_export/sender as audit_sender
import hub/company
import hub/config.{type Config}
import hub/context
import hub/kept_objects
import hub/maintenance
import hub/mattermost/long_poll
import hub/mattermost/poller
import hub/mattermost/settings as mattermost_settings
import hub/mattermost/socket
import hub/mcp/gateway as mcp_gateway
import hub/mcp/operator as mcp_operator
import hub/mcp/settings as mcp_settings
import hub/memory_indexer
import hub/memory_setting
import hub/objects_setting
import hub/operator
import hub/public_api
import hub/replay
import hub/replay/divergence
import hub/replay/run
import hub/reports
import hub/router
import hub/sandbox_reaper
import hub/stop_closer
import hub/team_board/goal_loop
import hub/team_board/settle
import hub/traces/exporter
import hub/trigger_loop
import hub/webhook/post
import jobs
import mist
import people
import pog
import rights
import storage
import usage
import webhooks
import wisp
import wisp/wisp_mist

const pool_size = 10

/// Why a command ended without its work, or the hub without serving.
type Failure {
  UnknownCommand
  UnknownServerCommand
  /// A setting that a command needs.
  SettingMissing(config.ConfigError)
  InvalidDatabaseUrl
  DatabaseNotStarted(actor.StartError)
  CommandFailed(operator.Failure)
  ServerCommandFailed(mcp_operator.Failure)
  /// The settings of the Airflows.
  AirflowNotSet(company.Problem)
  /// The settings of the bucket.
  BucketNotSet(company.Problem)
  /// The earlier bucket may not go.
  BucketNotComplete(kept_objects.Failure)
  /// The settings of the search engine for memory records.
  MemoryEngineNotSet(memory_setting.NotChosen)
  MemoryIndexNotRebuilt(memory_indexer.NotRebuilt)
  ReplayDiffers(divergence.Divergence)
  NotServing(StartFailure)
}

/// Why the hub did not start.
type StartFailure {
  NotConfigured(config.ConfigError)
  BadDatabaseUrl
  BucketRefused(objects_setting.Refusal)
  TreeNotStarted(actor.StartError)
  BudgetNotSet(usage.Refusal)
  AdministratorNotNamed(rights.Refusal)
  ReportNotLoaded(reports.LoadError)
}

/// Without arguments it serves until the process is killed. With a command it
/// does that and returns. It panics when it cannot start or the command fails.
pub fn main() -> Nil {
  let outcome = case argv.load().arguments {
    [] -> serve()
    ["replay", turn_id] -> offline(turn_id)
    ["rebuild-memory-index"] -> {
      use setting <- result.try(
        config.command_setting(memory_setting.required)
        |> result.map_error(MemoryEngineNotSet),
      )
      use db <- result.try(one_connection())
      let others =
        config.command_setting(memory_setting.others(_, setting))
        |> list.map(result.map(_, memory_setting.engine(_, db)))
      memory_indexer.rebuild(
        db,
        memory_setting.engine(setting, db),
        others,
        patience: memory_indexer.patience,
      )
      |> result.map(io.println)
      |> result.map_error(MemoryIndexNotRebuilt)
    }
    ["server", ..arguments] ->
      case mcp_operator.parse(arguments) {
        Ok(command) -> {
          use db <- result.try(one_connection())
          let vault = fn() { config.command_setting(mcp_settings.vault) }
          use servers <- result.try(
            config.command_setting(airflow_setting.read)
            |> result.map_error(AirflowNotSet),
          )
          mcp_operator.run(db, vault, mcp_operator.airflows(servers), command)
          |> result.map(io.println)
          |> result.map_error(ServerCommandFailed)
        }
        Error(_) -> Error(UnknownServerCommand)
      }
    ["bucket"] -> {
      use db <- result.try(one_connection())
      use bucket <- result.try(
        config.command_setting(objects_setting.read)
        |> result.map_error(BucketNotSet),
      )
      kept_objects.report(db, bucket)
      |> result.map(io.println)
      |> result.map_error(BucketNotComplete)
    }
    arguments ->
      case operator.parse(arguments) {
        Ok(command) -> operate(command)
        Error(_) -> Error(UnknownCommand)
      }
  }
  case outcome {
    Ok(Nil) -> Nil
    Error(failure) -> {
      let reason = failure_to_string(failure)
      panic as reason
    }
  }
}

fn failure_to_string(failure: Failure) -> String {
  case failure {
    UnknownCommand ->
      "usage: gleam run -- replay TURN_ID | people | administrator ID | disable ID | enable ID"
      <> " | team ADMIN_ID NAME PERSON_ID | spend [turns] | limits"
      <> " | limit person ID MICRO|none | limit team NAME MICRO|none"
      <> " | server ..."
      <> " | settle REQUEST_ID MODEL INPUT_TOKENS OUTPUT_TOKENS COST_MICRO | audit [AFTER_ID]"
      <> " | sandboxes | objects | bucket | maintenance | rights-now | restored RIGHTS_FILE | restored --without-rights"
      <> " | rebuild-memory-index"
    UnknownServerCommand -> "usage: gleam run -- " <> mcp_operator.usage
    SettingMissing(error) -> config.describe(error)
    InvalidDatabaseUrl -> "invalid DATABASE_URL"
    DatabaseNotStarted(_) -> "database unavailable"
    CommandFailed(failure) -> operator.failure_to_string(failure)
    ServerCommandFailed(failure) -> mcp_operator.failure_to_string(failure)
    AirflowNotSet(problem) | BucketNotSet(problem) -> string.inspect(problem)
    BucketNotComplete(failure) -> kept_objects.failure_to_string(failure)
    MemoryEngineNotSet(reason) -> memory_setting.not_chosen_to_string(reason)
    MemoryIndexNotRebuilt(reason) ->
      memory_indexer.not_rebuilt_to_string(reason)
    ReplayDiffers(difference) -> divergence.to_string(difference)
    NotServing(failure) ->
      "hub did not start: " <> start_failure_to_string(failure)
  }
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    NotConfigured(error) -> config.describe(error)
    BadDatabaseUrl -> "DATABASE_URL is not valid"
    BucketRefused(refusal) -> objects_setting.refusal_to_string(refusal)
    TreeNotStarted(error) -> string.inspect(error)
    BudgetNotSet(refusal) -> "budget: " <> string.inspect(refusal)
    AdministratorNotNamed(refusal) ->
      "administrator: " <> string.inspect(refusal)
    ReportNotLoaded(error) -> reports.load_error_to_string(error)
  }
}

fn operate(command: operator.Command) -> Result(Nil, Failure) {
  use db <- result.try(one_connection())
  operator.run(db, command)
  |> result.map(io.println)
  |> result.map_error(CommandFailed)
}

/// The database for a command that does its work and ends.
fn one_connection() -> Result(pog.Connection, Failure) {
  use url <- result.try(
    config.command_database() |> result.map_error(SettingMissing),
  )
  let name = process.new_name("command_database")
  use pool <- result.try(
    storage.pool(name, url, 1) |> result.replace_error(InvalidDatabaseUrl),
  )
  pog.start(pool)
  |> result.map(fn(started) { started.data })
  |> result.map_error(DatabaseNotStarted)
}

fn offline(turn_id: String) -> Result(Nil, Failure) {
  use db <- result.try(one_connection())
  use outcome <- result.map(
    replay.saved(db, turn_id) |> result.map_error(ReplayDiffers),
  )
  case outcome {
    run.Finished -> io.println("Replay matched: finished")
    run.Interrupted(position) ->
      io.println(
        "Replay matched: interrupted after event " <> int.to_string(position),
      )
  }
}

fn serve() -> Result(Nil, Failure) {
  wisp.configure_logger()
  let started = case config.load() {
    Error(error) -> Error(NotConfigured(error))
    Ok(config) -> start(config)
  }
  case started {
    Ok(Nil) -> Ok(process.sleep_forever())
    Error(failure) -> Error(NotServing(failure))
  }
}

/// Signs the cookie of a sign-in that has begun. The same key in every hub and
/// after a restart, because a person may come back from the provider to another one.
fn cookie_key(config: Config) -> String {
  crypto.hmac(<<"kumonren.hub.cookies":utf8>>, crypto.Sha256, <<
    config.access_token:utf8,
  >>)
  |> bit_array.base16_encode
}

fn start(config: Config) -> Result(Nil, StartFailure) {
  let name = process.new_name("hub_database")
  use _ <- result.try(
    objects_setting.check(config.bucket) |> result.map_error(BucketRefused),
  )
  case storage.pool(name, config.database_url, pool_size) {
    Error(storage.InvalidDatabaseUrl) -> Error(BadDatabaseUrl)
    Ok(pool) -> {
      let db = pog.named_connection(name)
      let context = context.build(db, config, Some(config.provider))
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
          Some(company) ->
            supervisor.add(tree, people.supervised(company.settings))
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
      let indexer = fn(tree) {
        case context.memory_engine {
          Some(engine) ->
            supervisor.add(tree, memory_indexer.supervised(db, engine))
          None -> tree
        }
      }
      let second_surface = fn(tree) {
        case context.mattermost {
          Some(_) -> supervisor.add(tree, poller.supervised(context))
          None -> tree
        }
      }
      let chat_listener = fn(tree) {
        case config.mattermost {
          Some(mattermost_settings.Slack(app_token:, ..)) ->
            supervisor.add(tree, socket.supervised(db, app_token))
          Some(mattermost_settings.Telegram(token:)) ->
            supervisor.add(tree, long_poll.supervised(db, token))
          Some(mattermost_settings.Mattermost(..)) | None -> tree
        }
      }
      let traces = fn(tree) {
        case config.traces {
          Some(settings) ->
            supervisor.add(tree, exporter.supervised(db, settings))
          None -> tree
        }
      }
      let action_log_export = fn(tree) {
        case config.audit_url {
          Some(url) -> supervisor.add(tree, audit_sender.supervised(db, url))
          None -> tree
        }
      }
      let tasks = maintenance.tasks()
      let notices = case context.webhooks {
        Some(settings) -> [webhooks.worker(db, settings, post.send)]
        None -> []
      }
      let tree =
        supervisor.new(supervisor.RestForOne)
        |> supervisor.add(pog.supervised(pool))
        |> supervisor.add(stop_closer.supervised(context.turns))
        |> supervisor.add(settle.supervised(context))
        |> supervisor.add(goal_loop.supervised(context))
        |> supervisor.add(trigger_loop.supervised(context))
        |> reaper
        |> indexer
        // Start the gateway before the HTTP server can report the hub ready.
        |> list.fold(gateway, _, supervisor.add)
        |> supervisor.add(mist.supervised(http))
        |> second_surface
        |> chat_listener
        // Keep serving HTTP when the company provider or background jobs restart.
        |> company
        |> supervisor.add(jobs.supervised(
          config.database_url,
          list.append(
            notices,
            list.map(tasks, maintenance.worker(_, db, context.bucket)),
          ),
        ))
        |> supervisor.add(maintenance.supervised(db, tasks))
        // The last ones: nothing restarts with them.
        |> action_log_export
        |> traces
        |> supervisor.start
      case tree {
        Ok(_) ->
          context.set_budget(db, config)
          |> result.map_error(BudgetNotSet)
          |> result.try(fn(_) { name_administrator(db, config) })
          |> result.try(fn(_) {
            reports.load(context.documents, config.report_files)
            |> result.map_error(ReportNotLoaded)
          })
        Error(error) -> Error(TreeNotStarted(error))
      }
    }
  }
}

/// Without a provider the local user is the only person, so they are the
/// administrator.
fn name_administrator(
  db: pog.Connection,
  config: Config,
) -> Result(Nil, StartFailure) {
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
      Error(AdministratorNotNamed(refusal))
  }
}
