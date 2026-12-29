//// What happens after a review of a change that the curator proposed. The
//// merged skills of a team are archived only once the new version is put to
//// use and while the group is still eligible; a rejected one changes nothing.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import hub/context.{type Context}
import hub/curator/apply
import hub/curator/owner
import hub/curator/review
import hub/skill_version
import hub/skills
import pog
import registry
import skill_curation.{type Change, Change}
import skill_curator
import storage

/// Longer than a job may hold a run.
const abandoned_after = 7200.0

pub fn run(
  context: Context,
  scope: String,
  now: Timestamp,
) -> Result(Nil, owner.Failure) {
  use Nil <- result.try(abandoned(context, scope, now))
  use waiting <- result.try(
    skill_curator.proposed_runs(context.database, scope) |> owner.stored,
  )
  list.try_fold(waiting, Nil, fn(_, run) { decide(context, scope, run) })
}

/// A hub that stopped in the middle leaves a run that would block the next
/// rebuild of its skill.
fn abandoned(
  context: Context,
  scope: String,
  now: Timestamp,
) -> Result(Nil, owner.Failure) {
  use runs <- result.try(
    skill_curator.runs(context.database, [scope], 100) |> owner.stored,
  )
  list.filter(runs, fn(run) {
    run.state == "running"
    && timestamp.to_unix_seconds(now)
    -. timestamp.to_unix_seconds(run.started_at)
    >. abandoned_after
  })
  |> list.try_each(fn(run) {
    apply.failed(context, run.id, run.changes, "interrupted")
  })
}

fn decide(
  context: Context,
  scope: String,
  run: skill_curator.Run,
) -> Result(Nil, owner.Failure) {
  case run.changes {
    [Change(name, _, Some(after), _), ..] -> {
      use history <- result.try(
        skill_version.history(owner.stores(context), scope, name)
        |> owner.versioned,
      )
      let published = has_state(history, after, registry.Published)
      case run.kind == "merge", published {
        True, True -> settle_merge(context.database, run.id)
        _, _ -> {
          let used =
            run.kind != "merge"
            && list.any(history.moves, fn(move) { move.version == after })
          let rejected = has_state(history, after, registry.Rejected)
          case used, rejected {
            True, _ -> close(context.database, run, "done", run.changes, None)
            False, True ->
              close(
                context.database,
                run,
                "failed",
                run.changes,
                Some("rejected"),
              )
            False, False -> Ok(Nil)
          }
          |> owner.stored
        }
      }
    }
    _ -> Ok(Nil)
  }
}

fn settle_merge(
  database: pog.Connection,
  id: String,
) -> Result(Nil, owner.Failure) {
  use transaction <- storage.transaction(database, owner.Stored)
  {
    use check <- skill_curator.with_merge_policy(transaction)
    use latest <- result.try(skill_curator.run(transaction, id))
    case latest {
      Some(run) if run.state == "proposed" && run.kind == "merge" ->
        settle_published(transaction, run, check)
      Some(_) | None -> Ok(Nil)
    }
  }
  |> owner.stored
}

fn settle_published(
  transaction: pog.Connection,
  run: skill_curator.Run,
  check: fn(String, List(String)) -> Result(Bool, storage.Failure),
) -> Result(Nil, storage.Failure) {
  case run.changes {
    [Change(name, _, Some(after), _) as target, source, ..rest] -> {
      let store = registry.in_transaction(transaction)
      use found <- result.try(review.history(store, run.scope, name))
      case found {
        Some(history) -> {
          use <- bool.guard(
            !has_state(history, after, registry.Published),
            Ok(Nil),
          )
          let sources = [source, ..rest]
          let names = list.map(run.changes, fn(change) { change.skill })
          case skills.current(history), review.used(history, after, None) {
            Some(current), _ if current == after ->
              archive_sources(transaction, store, run, target, sources, fn() {
                check(run.scope, names)
              })
            _, True -> close(transaction, run, "done", run.changes, None)
            _, False -> {
              use current <- result.try(review.sources_current(
                store,
                run.scope,
                sources,
              ))
              use eligible <- result.try(
                case current && review.matches_basis(target, history, None) {
                  True ->
                    skill_curator.locked_merge_review_eligible(
                      transaction,
                      run.scope,
                      names,
                    )
                  False -> Ok(False)
                },
              )
              use <- bool.guard(eligible, Ok(Nil))
              close(
                transaction,
                run,
                "failed",
                run.changes,
                Some(skill_curator.stale_merge_basis),
              )
            }
          }
        }
        None -> Ok(Nil)
      }
    }
    _ -> Ok(Nil)
  }
}

/// A source that changed since the merge keeps its place: its new rule is not
/// in the merged skill.
fn archive_sources(
  transaction: pog.Connection,
  store: registry.Store,
  run: skill_curator.Run,
  target: Change,
  sources: List(Change),
  check: fn() -> Result(Bool, storage.Failure),
) -> Result(Nil, storage.Failure) {
  use eligible <- result.try(check())
  use <- bool.lazy_guard(!eligible, fn() {
    close(transaction, run, "done", run.changes, None)
  })
  use archived <- result.try(
    list.try_map(sources, fn(source) {
      use current <- result.try(review.source_current(store, run.scope, source))
      use <- bool.guard(!current, Ok(source))
      use archived <- result.map(skill_curator.archive(
        transaction,
        run.scope,
        source.skill,
        archived: True,
        run: Some(run.id),
        by: run.scope,
      ))
      Change(..source, archived:)
    }),
  )
  close(transaction, run, "done", [target, ..archived], None)
}

fn has_state(
  history: registry.History,
  number: Int,
  state: registry.State,
) -> Bool {
  list.any(history.versions, fn(version) {
    version.number == number && version.state == state
  })
}

fn close(
  database: pog.Connection,
  run: skill_curator.Run,
  state: String,
  changes: List(Change),
  error: Option(String),
) -> Result(Nil, storage.Failure) {
  skill_curator.finish_run(
    database,
    run.id,
    from: "proposed",
    to: state,
    report: skill_curation.Report(..run.report, error:),
    changes:,
  )
  |> result.replace(Nil)
}
