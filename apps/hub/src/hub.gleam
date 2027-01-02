//// Composition root of the hub: reads settings, wires adapters, starts the tree.

import argv
import ffi
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/airflow_setting
import hub/budget_setting
import hub/company
import hub/config.{type Config}
import hub/console
import hub/context
import hub/cookies
import hub/drain
import hub/event_server
import hub/kept_objects
import hub/leader
import hub/local_administrator
import hub/mcp/certificates as mcp_certificates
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
import hub/schema
import hub/serving_memory
import hub/setting_lines
import hub/setup/environment as setup_environment
import hub/turn_wakes
import jobs
import metrics
import mist
import pog
import rights
import simplifile
import storage
import usage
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
  CertificatesNotWritten(simplifile.FileError)
  NotServing(StartFailure)
}

/// Why the hub did not start.
type StartFailure {
  NotConfigured(config.ConfigError)
  BadDatabaseUrl
  DrainNotSet(company.Problem)
  StopNotTrapped(ffi.SignalFailure)
  BadMetricsPort
  RetentionNotSet(company.Problem)
  BucketRefused(objects_setting.Refusal)
  TreeNotStarted(actor.StartError)
  SchemaUnfit(schema.Misfit)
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
    ["mcp-certificates", host, directory] ->
      mcp_certificates.write(host:, directory:)
      |> result.map_error(CertificatesNotWritten)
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
    CertificatesNotWritten(error) ->
      "certificates not written: " <> simplifile.describe_error(error)
    NotServing(failure) ->
      "hub did not start: " <> start_failure_to_string(failure)
  }
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    NotConfigured(error) -> config.describe(error)
    BadDatabaseUrl -> "DATABASE_URL is not valid"
    DrainNotSet(problem) -> string.inspect(problem)
    StopNotTrapped(failure) -> ffi.signal_failure_to_string(failure)
    BadMetricsPort -> "KUMONREN_METRICS_PORT has an invalid value"
    RetentionNotSet(problem) -> string.inspect(problem)
    BucketRefused(refusal) -> objects_setting.refusal_to_string(refusal)
    TreeNotStarted(error) -> string.inspect(error)
    SchemaUnfit(misfit) -> schema.misfit_to_string(misfit)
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
  let started = {
    use config <- result.try(
      setup_environment.load() |> result.map_error(NotConfigured),
    )
    use _ <- result.try(check_schema(config.database_url))
    start(config)
  }
  use _ <- result.map(started |> result.map_error(NotServing))
  process.sleep_forever()
}

/// Check before either HTTP listener can accept requests.
fn check_schema(url: String) -> Result(Nil, StartFailure) {
  let name = process.new_name("schema_database")
  use pool <- result.try(
    storage.pool(name, url, 1) |> result.replace_error(BadDatabaseUrl),
  )
  use started <- result.try(pog.start(pool) |> result.map_error(TreeNotStarted))
  let checked = schema.check(started.data)
  process.unlink(started.pid)
  process.send_exit(started.pid)
  result.map_error(checked, SchemaUnfit)
}

fn start_events(config: Config) -> Result(Nil, StartFailure) {
  let name = process.new_name("hub_database")
  let pool =
    storage.pool(name, config.database_url, config.database_connections)
  use pool <- result.try(result.replace_error(pool, BadDatabaseUrl))
  let database = pog.named_connection(name)
  event_server.start(config, pool, database)
  |> result.map_error(TreeNotStarted)
}

/// Serves requests at once and stands for election beside that.
fn start(config: Config) -> Result(Nil, StartFailure) {
  use operator <- result.try(
    config.command_setting(operator_port.read)
    |> result.replace_error(BadMetricsPort),
  )
  use retention <- result.try(
    config.command_setting(retention_setting.read)
    |> result.map_error(RetentionNotSet),
  )
  use seconds <- result.try(
    config.command_setting(drain.read) |> result.map_error(DrainNotSet),
  )
  let name = process.new_name("hub_database")
  use _ <- result.try(
    objects_setting.check(config.bucket) |> result.map_error(BucketRefused),
  )
  use probes <- result.try(
    operator_port.probes(operator, config.database_url)
    |> result.replace_error(BadDatabaseUrl),
  )
  use pool <- result.try(
    storage.pool(name, config.database_url, config.database_connections)
    |> result.replace_error(BadDatabaseUrl),
  )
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
  let open = drain.new()
  let wisp =
    wisp_mist.handler(
      router.handle(_, context),
      cookies.signing_key(config.access_token),
    )
  let http =
    public_stream.mist_handler(wisp, context, open)
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  use _ <- result.try(
    supervisor.new(supervisor.RestForOne)
    |> supervisor.add(pog.supervised(pool))
    |> supervisor.add(metrics.supervised(operator.tally))
    |> supervisor.add(drain.supervised(open))
    // Start the gateway before the HTTP server can report the hub ready.
    |> list.fold(gateway, _, supervisor.add)
    |> supervisor.add(mist.supervised(http))
    // Keep serving HTTP when the company provider restarts.
    |> company.add(config.company)
    |> turn_wakes.add(context, config.direct_url)
    |> operator_port.listen(operator, probes, context, config)
    |> supervisor.start
    |> result.map_error(TreeNotStarted),
  )
  use _ <- result.try(
    local_administrator.appoint(database, config)
    |> result.map_error(AdministratorNotNamed),
  )
  use _ <- result.try(
    reports.load(context.documents, config.report_files)
    |> result.map_error(ReportNotLoaded),
  )
  use _ <- result.map(
    drain.on_stop(open, seconds) |> result.map_error(StopNotTrapped),
  )
  process.spawn_unlinked(fn() {
    leader.campaign(
      lead: fn() { jobs.lead(config.direct_url) },
      work: fn() { work(context, config, retention) },
      lost: fn() { ffi.halt(1) },
    )
  })
  Nil
}

/// Only the hub that leads writes the budget: another one that starts again with
/// older settings during an upgrade must not write its own over it.
fn work(
  context: context.Context,
  config: Config,
  retention: retention_setting.Retention,
) -> Result(Nil, StartFailure) {
  {
    use _ <- result.try(
      budget_setting.write_when_connected(context.database, config)
      |> result.map_error(BudgetNotSet),
    )
    leader.start(context, config, retention) |> result.map_error(TreeNotStarted)
  }
  |> result.map_error(fn(failure) {
    // The logger would not write it before the hub halts.
    io.println_error("hub cannot lead: " <> start_failure_to_string(failure))
    failure
  })
}
