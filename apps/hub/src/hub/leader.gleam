//// What one hub of an installation does for all of them: chats, schedules,
//// boards, the job queue and cleaning. Every hub serves requests. One of them
//// wins the election and does this too; another takes over when it is gone.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import hub/audit_export/sender as audit_sender
import hub/background
import hub/config.{type Config}
import hub/context.{type Context}
import hub/directory_settle
import hub/loop_checks
import hub/maintenance
import hub/mattermost/listener
import hub/mattermost/poller
import hub/memory_indexer
import hub/retention_setting.{type Retention}
import hub/sandbox_reaper
import hub/script_keeper
import hub/skill_curator
import hub/split_parts
import hub/stop_closer
import hub/team_board/goal_loop
import hub/team_board/settle
import hub/traces/exporter
import hub/trigger_loop
import hub/wake_loop
import hub/webhook/post
import jobs
import webhooks

const again_ms = 1000

/// Stands for election until this hub wins, however often the database goes
/// away meanwhile, and then does the work. A leader whose work ended calls
/// `lost`: old processes must not run beside those of a successor.
pub fn campaign(
  lead lead: fn() -> Result(Nil, refusal),
  work work: fn() -> Result(Nil, failure),
  lost lost: fn() -> Nil,
) -> Nil {
  let won = process.new_subject()
  // Both the election session and the work are linked to this process.
  let leader =
    process.spawn_unlinked(fn() {
      case lead() {
        Ok(Nil) -> {
          process.send(won, Nil)
          case work() {
            Ok(Nil) -> process.sleep_forever()
            Error(_) -> Nil
          }
        }
        Error(_) -> Nil
      }
      process.kill(process.self())
    })
  let monitor = process.monitor(leader)
  process.new_selector()
  |> process.select_specific_monitor(monitor, fn(_) { Nil })
  |> process.selector_receive_forever
  case process.receive(won, 0) {
    Ok(Nil) -> lost()
    Error(Nil) -> {
      process.sleep(again_ms)
      campaign(lead:, work:, lost:)
    }
  }
}

/// Uses the pool and the services of the hub that serves requests beside it.
pub fn start(
  context: Context,
  config: Config,
  retention: Retention,
) -> Result(Nil, actor.StartError) {
  let database = context.database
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
        |> supervisor.add(script_keeper.supervised(
          database,
          script_keeper.launcher(launcher.url, launcher.token),
        ))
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
      Some(url) -> supervisor.add(tree, audit_sender.supervised(database, url))
      None -> tree
    }
  }
  let tasks = maintenance.tasks(retention)
  let notices = case context.webhooks {
    Some(settings) -> [webhooks.worker(database, settings, post.send)]
    None -> []
  }
  let started =
    supervisor.new(supervisor.RestForOne)
    |> supervisor.add(stop_closer.supervised(context))
    |> supervisor.add(settle.supervised(context, split_parts.pass))
    |> supervisor.add(goal_loop.supervised(context))
    |> supervisor.add(trigger_loop.supervised(context))
    |> supervisor.add(loop_checks.supervised(context))
    |> sandboxes
    |> indexer
    |> poller.add(context, config.chats)
    |> listener.add(config.chats, database)
    |> supervisor.add(jobs.supervised(
      config.direct_url,
      list.append(
        [directory_settle.worker(context), ..notices]
          |> list.append(skill_curator.workers(context)),
        list.map(tasks, maintenance.worker(_, database, context.bucket)),
      ),
    ))
    |> supervisor.add(maintenance.supervised(database, tasks))
    |> background.add(context)
    |> action_log_export
    |> traces
    |> supervisor.start
  case started {
    Ok(_) -> Ok(Nil)
    Error(error) -> Error(error)
  }
}
