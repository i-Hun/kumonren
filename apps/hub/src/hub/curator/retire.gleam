//// Skills that nobody uses: a personal one goes to the archive, a shared one
//// is only shown as stale.

import gleam/bool
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/time/duration
import gleam/time/timestamp.{type Timestamp}
import hub/context.{type Context}
import hub/curator/apply
import hub/curator/owner
import hub/skill_version
import skill_curation.{Change}
import skill_curator
import skill_hub
import storage

pub type Age {
  Fresh
  Stale
  /// Old enough for the archive.
  Old
}

/// The age of each skill of the scope that the curator looks at: since its last
/// use or change.
pub fn ages(
  context: Context,
  scope: String,
  now: Timestamp,
) -> Result(List(#(skill_hub.Found, Age)), owner.Failure) {
  use settings <- result.try(owner.settings(context, scope))
  use candidates <- result.try(owner.candidates(context, scope))
  use uses <- result.try(
    skill_curator.uses(context.database, [scope]) |> owner.stored,
  )
  let stores = owner.stores(context)
  list.try_map(candidates, fn(skill) {
    use history <- result.map(
      skill_version.history(stores, scope, skill.name) |> owner.versioned,
    )
    let times =
      list.flatten([
        list.map(history.moves, fn(move) { move.moved_at }),
        list.map(history.versions, fn(version) { version.changed_at }),
        list.filter_map(uses, fn(use_) {
          case use_.name == skill.name {
            True -> Ok(use_.last_used_at)
            False -> Error(Nil)
          }
        }),
      ])
    let older = fn(days) {
      let since = timestamp.add(now, duration.seconds(0 - days * 86_400))
      list.all(times, fn(at) {
        timestamp.to_unix_seconds(at) <. timestamp.to_unix_seconds(since)
      })
    }
    let age = case older(settings.archive_days), older(settings.stale_days) {
      True, _ -> Old
      False, True -> Stale
      False, False -> Fresh
    }
    #(skill, age)
  })
}

pub fn run(
  context: Context,
  scope: String,
  pass: String,
  now: Timestamp,
) -> Result(Nil, owner.Failure) {
  use settings <- result.try(owner.settings(context, scope))
  use <- bool.guard(!settings.curation || !owner.personal(scope), Ok(Nil))
  use found <- result.try(ages(context, scope, now))
  let old = list.filter(found, fn(one) { one.1 == Old })
  use <- bool.guard(old == [], Ok(Nil))
  let names = fn(found: List(#(skill_hub.Found, Age))) {
    list.map(found, fn(one) { { one.0 }.name })
  }
  let changes =
    list.map(old, fn(one) {
      let version = Some({ one.0 }.version)
      Change({ one.0 }.name, version, version, True)
    })
  let id = apply.run_id("archive", scope <> ":" <> pass)
  let report =
    skill_curation.Report(
      ..skill_curation.empty_report,
      stale: names(list.filter(found, fn(one) { one.1 == Stale })),
    )
  let by = skill_curation.owner_of(scope)
  let written = {
    use transaction <- storage.transaction(context.database, fn(failure) {
      failure
    })
    use new <- result.try(skill_curator.start_run(
      transaction,
      id,
      scope,
      "archive",
      names(old),
      changes,
      "",
    ))
    use <- bool.guard(!new, Ok(Nil))
    use _ <- result.try(
      list.try_map(names(old), fn(name) {
        skill_curator.archive(
          transaction,
          scope,
          name,
          archived: True,
          run: Some(id),
          by:,
        )
      }),
    )
    skill_curator.finish_run(
      transaction,
      id,
      from: "running",
      to: "done",
      report:,
      changes:,
    )
    |> result.replace(Nil)
  }
  owner.stored(written)
}
