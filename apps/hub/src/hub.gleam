//// Composition root of the hub: reads settings, wires adapters, starts the tree.

import argv
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/airflow_setting
import hub/audit_export/sender as audit_sender
import hub/background
import hub/budget_setting
import hub/company
import hub/config.{type Config}
import hub/console
import hub/context
import hub/cookies
import hub/event_server
import hub/kept_objects
import hub/local_administrator
import hub/maintenance
import hub/mattermost/listener
import hub/mattermost/poller
import hub/mcp/gateway as mcp_gateway
import hub/mcp/operator as mcp_operator
import hub/mcp/settings as mcp_settings
import hub/memory_indexer
import hub/memory_setting
import hub/objects_setting
import hub/operator
import hub/operator_port
import hub/operator_words
import hub/public_stream
import hub/replay
import hub/replay/divergence
import hub/reports
import hub/retention_setting
import hub/router
import hub/sandbox_reaper
import hub/serving_memory
import hub/setting_lines
import hub/setup/environment as setup_environment
import hub/skill_curator
import hub/split_parts
import hub/stop_closer
import hub/team_board/goal_loop
import hub/team_board/settle
import hub/traces/exporter
import hub/trigger_loop
import hub/turn_wakes
import hub/wake_loop
import hub/webhook/post
import jobs
import metrics
import mist
import pog
import rights
import storage
import usage
import webhooks
import wisp
import wisp/wisp_mist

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
  ConsoleFailed(console.Failure)
  AirflowNotSet(company.Problem)
  BucketNotSet(company.Problem)
  BucketNotComplete(kept_objects.Failure)
  MemoryEngineNotSet(memory_setting.NotChosen)
  MemoryIndexNotRebuilt(memory_indexer.NotRebuilt)
  ReplayDiffers(divergence.Divergence)
  NotServing(StartFailure)
}

/// Why the hub did not start.
type StartFailure {
  NotConfigured(config.ConfigError)
  BadDatabaseUrl
  ElectionFailed
  BadMetricsPort
  RetentionNotSet(company.Problem)
  BucketRefused(objects_setting.Refusal)
  TreeNotStarted(actor.StartError)
  BudgetNotSet(usage.Refusal)
  AdministratorNotNamed(rights.Refusal)
  ReportNotLoaded(reports.LoadError)
}

/// Serve or run one command. Panic on startup or command failure.
pub fn main() -> Nil {
  let outcome = case argv.load().arguments {
    [] -> serve(start)
    ["events"] -> serve(start_events)
    ["replay", turn_id] -> offline(turn_id)
    ["rebuild-memory-index"] -> {
      use get <- with_settings
      use setting <- result.try(
        memory_setting.required(get) |> result.map_error(MemoryEngineNotSet),
      )
      use database <- result.try(one_connection())
      let others =
        memory_setting.others(get, setting)
        |> list.map(result.map(_, memory_setting.engine(_, database)))
      memory_indexer.rebuild(
        database,
        memory_setting.engine(setting, database),
        others,
        patience: memory_indexer.patience,
      )
      |> result.map(io.println)
      |> result.map_error(MemoryIndexNotRebuilt)
    }
    ["server", ..arguments] ->
      case mcp_operator.parse(arguments) {
        Ok(command) -> {
          use get <- with_settings
          use database <- result.try(one_connection())
          use servers <- result.try(
            airflow_setting.read(get) |> result.map_error(AirflowNotSet),
          )
          mcp_operator.run(
            database,
            fn() { mcp_settings.vault(get) },
            fn() { mcp_settings.authorities(get) },
            mcp_operator.airflows(servers),
            command,
          )
          |> result.map(io.println)
          |> result.map_error(ServerCommandFailed)
        }
        Error(_) -> Error(UnknownServerCommand)
      }
    [word, ..arguments] if word == "keyed" || word == "preview-hosts" -> {
      use get <- with_settings
      use database <- result.try(one_connection())
      console.run(database, get, word, arguments)
      |> result.map(io.println)
      |> result.map_error(ConsoleFailed)
    }
    ["settings", ..names] ->
      setting_lines.print(names) |> result.map_error(SettingMissing)
    ["bucket"] -> {
      use get <- with_settings
      use database <- result.try(one_connection())
      use bucket <- result.try(
        objects_setting.read(get) |> result.map_error(BucketNotSet),
      )
      kept_objects.report(database, bucket)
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
    UnknownCommand -> operator_words.usage
    UnknownServerCommand -> "usage: gleam run -- " <> mcp_operator.usage
    SettingMissing(error) -> config.describe(error)
    InvalidDatabaseUrl -> "invalid DATABASE_URL"
    DatabaseNotStarted(_) -> "database unavailable"
    CommandFailed(failure) -> operator_words.failure_to_string(failure)
    ServerCommandFailed(failure) -> mcp_operator.failure_to_string(failure)
    ConsoleFailed(failure) -> console.describe(failure)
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
    ElectionFailed -> "direct database leadership unavailable"
    BadMetricsPort -> "KUMONREN_METRICS_PORT has an invalid value"
    RetentionNotSet(problem) -> string.inspect(problem)
    BucketRefused(refusal) -> objects_setting.refusal_to_string(refusal)
    TreeNotStarted(error) -> string.inspect(error)
    BudgetNotSet(refusal) -> "budget: " <> string.inspect(refusal)
    AdministratorNotNamed(refusal) ->
      "administrator: " <> string.inspect(refusal)
    ReportNotLoaded(error) -> reports.load_error_to_string(error)
  }
}

/// For a command that needs more than the database.
fn with_settings(
  next: fn(fn(String) -> Option(String)) -> Result(Nil, Failure),
) -> Result(Nil, Failure) {
  config.settings() |> result.map_error(SettingMissing) |> result.try(next)
}

fn operate(command: operator.Command) -> Result(Nil, Failure) {
  use database <- result.try(one_connection())
  operator.run(database, command)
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
  use database <- result.try(one_connection())
  replay.saved(database, turn_id)
  |> result.map(fn(outcome) { io.println(operator_words.replayed(outcome)) })
  |> result.map_error(ReplayDiffers)
}

fn serve(
  start: fn(Config) -> Result(Nil, StartFailure),
) -> Result(Nil, Failure) {
  wisp.configure_logger()
  let configured = setup_environment.load() |> result.map_error(NotConfigured)
  let started = result.try(configured, start) |> result.map_error(NotServing)
  result.map(started, fn(_) { process.sleep_forever() })
}

fn start_events(config: Config) -> Result(Nil, StartFailure) {
  let name = process.new_name("hub_database")
  let pool =
    storage.pool(name, config.database_url, config.database_connections)
  use pool <- result.try(result.replace_error(pool, BadDatabaseUrl))
  event_server.start(config, pool, pog.named_connection(name))
  |> result.map_error(TreeNotStarted)
}

fn start(config: Config) -> Result(Nil, StartFailure) {
  use operator <- result.try(
    config.command_setting(operator_port.read)
    |> result.replace_error(BadMetricsPort),
  )
  use retention <- result.try(
    config.command_setting(retention_setting.read)
    |> result.map_error(RetentionNotSet),
  )
  use _ <- result.try(
    jobs.lead(config.direct_url) |> result.replace_error(ElectionFailed),
  )
  let name = process.new_name("hub_database")
  use _ <- result.try(
    objects_setting.check(config.bucket) |> result.map_error(BucketRefused),
  )
  use probes <- result.try(
    operator_port.probes(operator, config.database_url)
    |> result.replace_error(BadDatabaseUrl),
  )
  case storage.pool(name, config.database_url, config.database_connections) {
    Error(storage.InvalidDatabaseUrl) -> Error(BadDatabaseUrl)
    Ok(pool) -> {
      let database = pog.named_connection(name)
      let context =
        serving_memory.prepare(
          context.build(database, config, Some(config.provider))
          |> operator_port.counting(operator),
        )
      let gateway = case config.mcp {
        Some(settings) -> mcp_gateway.supervised(context, settings, config.bind)
        None -> []
      }
      let wisp =
        wisp_mist.handler(
          router.handle(_, context),
          cookies.signing_key(config.access_token),
        )
      let http =
        public_stream.mist_handler(wisp, context)
        |> mist.new
        |> mist.bind(config.bind)
        |> mist.port(config.port)
      let sandboxes = fn(tree) {
        case config.launcher {
          Some(launcher) ->
            supervisor.add(
              tree,
              sandbox_reaper.supervised(
                database,
                sandbox_reaper.launcher(launcher.url, launcher.token),
              ),
            )
            |> supervisor.add(wake_loop.supervised(context, launcher))
          None -> tree
        }
      }
      let indexer = fn(tree) {
        case context.memory_engine {
          Some(engine) ->
            supervisor.add(tree, memory_indexer.supervised(database, engine))
          None -> tree
        }
      }
      let traces = fn(tree) {
        case config.traces {
          Some(settings) ->
            supervisor.add(tree, exporter.supervised(database, settings))
          None -> tree
        }
      }
      let action_log_export = fn(tree) {
        case config.audit_url {
          Some(url) ->
            supervisor.add(tree, audit_sender.supervised(database, url))
          None -> tree
        }
      }
      let tasks = maintenance.tasks(retention)
      let notices = case context.webhooks {
        Some(settings) -> [webhooks.worker(database, settings, post.send)]
        None -> []
      }
      let tree =
        supervisor.new(supervisor.RestForOne)
        |> supervisor.add(pog.supervised(pool))
        |> supervisor.add(metrics.supervised(operator.tally))
        |> supervisor.add(stop_closer.supervised(context))
        |> supervisor.add(settle.supervised(context, split_parts.pass))
        |> supervisor.add(goal_loop.supervised(context))
        |> supervisor.add(trigger_loop.supervised(context))
        |> sandboxes
        |> indexer
        // Start the gateway before the HTTP server can report the hub ready.
        |> list.fold(gateway, _, supervisor.add)
        |> supervisor.add(mist.supervised(http))
        |> poller.add(context, config.chats)
        |> listener.add(config.chats, database)
        // Keep serving HTTP when the company provider or background jobs restart.
        |> company.add(config.company)
        |> turn_wakes.add(context, config.direct_url)
        |> supervisor.add(jobs.supervised(
          config.direct_url,
          list.append(
            list.append(notices, skill_curator.workers(context)),
            list.map(tasks, maintenance.worker(_, database, context.bucket)),
          ),
        ))
        |> supervisor.add(maintenance.supervised(database, tasks))
        |> background.add(context)
        |> action_log_export
        |> traces
        |> operator_port.listen(operator, probes, context, config)
        |> supervisor.start
      case tree {
        Ok(_) ->
          budget_setting.write(database, config)
          |> result.map_error(BudgetNotSet)
          |> result.try(fn(_) {
            local_administrator.appoint(database, config)
            |> result.map_error(AdministratorNotNamed)
          })
          |> result.try(fn(_) {
            reports.load(context.documents, config.report_files)
            |> result.map_error(ReportNotLoaded)
          })
        Error(error) -> Error(TreeNotStarted(error))
      }
    }
  }
}
