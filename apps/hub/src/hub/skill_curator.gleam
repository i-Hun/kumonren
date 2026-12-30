//// The curator of skills: a periodic pass over each owner, run as
//// jobs, so that two copies of the hub do not do it twice. A pass settles
//// reviewed proposals, asks for rebuilds, merges and archives. There is no
//// hook on a write: the pass finds what is over the limit.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/context.{type Context}
import hub/curator/apply
import hub/curator/merge
import hub/curator/owner
import hub/curator/rebuild
import hub/curator/retire
import hub/curator/settle
import hub/guard
import hub/skill_version
import hub/skills
import hub/web_providers
import jobs
import skill_curation
import skill_curator
import wisp

const pass_queue = "skill_curate"

const rebuild_queue = "skill_rebuild"

/// Longer than the longest answer of a model.
const lease_seconds = 900

const every_ms = 60_000

/// One pass over the skills of a scope. `pass` names it.
pub fn curate(
  context: Context,
  scope: String,
  pass: String,
  now: Timestamp,
) -> Result(Nil, owner.Failure) {
  use Nil <- result.try(settle.run(context, scope, now))
  use Nil <- result.try(oversized(context, scope))
  use Nil <- result.try(retire.run(context, scope, pass, now))
  merge.run(context, scope, pass)
}

/// Asks once per eligible version and settings revision. Disabled jobs do not
/// spend a rebuild attempt, and re-enabling can enqueue the same version again.
fn oversized(context: Context, scope: String) -> Result(Nil, owner.Failure) {
  use #(settings, revision) <- result.try(
    skill_curator.rebuild_policy(context.database, scope) |> owner.stored,
  )
  use <- bool.guard(!settings.curation || !settings.rebuild, Ok(Nil))
  use candidates <- result.try(owner.candidates(context, scope))
  let stores = owner.stores(context)
  list.try_each(candidates, fn(skill) {
    use files <- result.try(
      skill_version.files(stores, scope, skill.name, skill.version)
      |> owner.versioned,
    )
    use <- bool.guard(rebuild.size(files) <= settings.limit_bytes, Ok(Nil))
    use history <- result.try(
      skill_version.history(stores, scope, skill.name) |> owner.versioned,
    )
    use <- bool.guard(
      skills.current(history) != Some(skill.version)
        || owner.open_change(history),
      Ok(Nil),
    )
    // A draft can open before the worker runs. Once it closes, its retained
    // version lets the next pass schedule work even if that old job finished.
    let newest =
      list.fold(history.versions, skill.version, fn(number, version) {
        int.max(number, version.number)
      })
    ask_rebuild(context, scope, skill.name, skill.version, newest, revision)
  })
}

fn ask_rebuild(
  context: Context,
  scope: String,
  name: String,
  version: Int,
  newest: Int,
  revision: String,
) -> Result(Nil, owner.Failure) {
  let payload =
    json.object([
      #("scope", json.string(scope)),
      #("name", json.string(name)),
      #("version", json.int(version)),
    ])
    |> json.to_string
  jobs.enqueue(
    context.database,
    queue: rebuild_queue,
    key: apply.run_id(
      "rebuild-job",
      scope
        <> "/"
        <> name
        <> "@"
        <> int.to_string(version)
        <> "#"
        <> int.to_string(newest)
        <> "/"
        <> revision,
    ),
    payload:,
    attempts: rebuild.attempts,
  )
  |> result.replace(Nil)
  |> result.map_error(fn(refusal) { owner.Skills(string.inspect(refusal)) })
}

/// Asks for a pass now, beside the schedule.
pub fn run_now(
  context: Context,
  scope: String,
) -> Result(Nil, jobs.EnqueueRefusal) {
  let #(seconds, nanos) =
    timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time())
  ask(
    context,
    scope,
    "now-" <> int.to_string(seconds) <> "-" <> int.to_string(nanos),
  )
}

fn ask(
  context: Context,
  scope: String,
  pass: String,
) -> Result(Nil, jobs.EnqueueRefusal) {
  jobs.enqueue(
    context.database,
    queue: pass_queue,
    key: scope <> ":" <> pass,
    payload: json.object([
      #("scope", json.string(scope)),
      #("pass", json.string(pass)),
    ])
      |> json.to_string,
    attempts: 2,
  )
  |> result.replace(Nil)
}

/// Asks for the pass of the current period of every owner.
pub fn schedule(
  context: Context,
  now: Timestamp,
) -> Result(Nil, owner.Failure) {
  use scopes <- result.try(
    skill_curator.scopes(context.database) |> owner.stored,
  )
  use <- bool.guard(scopes == [], Ok(Nil))
  let owners = list.map(scopes, skill_curation.owner_of)
  use intervals <- result.try(
    skill_curator.intervals(context.database, ["installation", ..owners])
    |> owner.stored,
  )
  let interval = fn(owner) { dict.get(intervals, owner) |> option.from_result }
  let installation = interval("installation")
  let #(seconds, _) = timestamp.to_unix_seconds_and_nanoseconds(now)
  list.try_each(scopes, fn(scope) {
    let hours =
      skill_curation.interval(
        installation,
        interval(skill_curation.owner_of(scope)),
      )
    let period = seconds / { hours * 3600 }
    ask(context, scope, int.to_string(period))
    |> result.map_error(fn(refusal) { owner.Skills(string.inspect(refusal)) })
  })
}

pub fn workers(context: Context) -> List(jobs.Worker) {
  [
    jobs.worker(
      queue: pass_queue,
      lease_seconds:,
      idle_ms: 5000,
      run: fn(claim) {
        let wanted = {
          use scope <- decode.field("scope", decode.string)
          use pass <- decode.field("pass", decode.string)
          decode.success(#(scope, pass))
        }
        case json.parse(claim.payload, wanted) {
          Error(_) -> jobs.give_up("unreadable job")
          Ok(#(scope, pass)) ->
            case
              with_models(context, curate(
                _,
                scope,
                pass,
                timestamp.system_time(),
              ))
            {
              Ok(Nil) -> jobs.done
              Error(failure) -> retry(owner.failure_to_string(failure))
            }
        }
      },
    ),
    jobs.worker(
      queue: rebuild_queue,
      lease_seconds:,
      idle_ms: 5000,
      run: fn(claim) {
        let wanted = {
          use scope <- decode.field("scope", decode.string)
          use name <- decode.field("name", decode.string)
          use version <- decode.field("version", decode.int)
          decode.success(#(scope, name, version))
        }
        case json.parse(claim.payload, wanted) {
          Error(_) -> jobs.give_up("unreadable job")
          Ok(#(scope, name, version)) ->
            case with_models(context, rebuild.run(_, scope, name, version)) {
              Ok(rebuild.Done) -> jobs.done
              Ok(rebuild.Failed(reason)) -> retry(reason)
              Error(failure) -> retry(owner.failure_to_string(failure))
            }
        }
      },
    ),
  ]
}

fn with_models(
  context: Context,
  work: fn(Context) -> Result(done, owner.Failure),
) -> Result(done, owner.Failure) {
  web_providers.added(context) |> owner.stored |> result.try(work)
}

fn retry(reason: String) -> jobs.Outcome {
  wisp.log_warning("skill curator: " <> reason)
  jobs.retry(reason)
}

/// The process that asks for the passes. The jobs run in the queue instance of
/// the hub, with `workers`.
pub fn add(tree: supervisor.Builder, context: Context) -> supervisor.Builder {
  tree |> supervisor.add(supervised(context))
}

fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() {
    actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
      process.send_after(tick, every_ms, Nil)
      actor.initialised(tick) |> Ok
    })
    |> actor.on_message(fn(tick, _) {
      guard.run("skill curator not asked for", fn() {
        case schedule(context, timestamp.system_time()) {
          Ok(Nil) -> Nil
          Error(failure) ->
            wisp.log_warning(
              "skill curator not asked for: "
              <> owner.failure_to_string(failure),
            )
        }
      })
      process.send_after(tick, every_ms, Nil)
      actor.continue(tick)
    })
    |> actor.start
  })
}
