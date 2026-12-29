//// One step back over a whole run: the labels move to the versions before it
//// and what it archived comes back.

import gleam/bool
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/skill_version.{Stores}
import hub/skills
import registry
import skill_curation.{Change}
import skill_curator
import storage

pub type Refusal {
  /// The run did nothing that could be undone, or was undone.
  NotDone
  /// A skill was edited after the run.
  Edited(skill: String)
  Unavailable(detail: String)
}

pub fn run(
  context: Context,
  run: skill_curator.Run,
  person: String,
) -> Result(Nil, Refusal) {
  use <- bool.guard(run.state != "done", Error(NotDone))
  let unavailable = fn(failure) { Unavailable(string.inspect(failure)) }
  use transaction <- storage.transaction(context.database, unavailable)
  let stores =
    Stores(
      skill_curator.in_transaction(transaction),
      registry.in_transaction(transaction),
    )
  use Nil <- result.try(
    list.try_fold(run.changes, Nil, fn(_, change) {
      let Change(skill:, before:, after:, archived:) = change
      let failed = fn(failure) {
        case failure == skill_version.EditedMeanwhile {
          True -> Edited(skill)
          False -> Unavailable(skill_version.failure_to_string(failure))
        }
      }
      use history <- result.try(
        skill_version.history(stores, run.scope, skill)
        |> result.map_error(failed),
      )
      let left = option.or(after, before)
      use <- bool.guard(skills.current(history) != left, Error(Edited(skill)))
      use Nil <- result.try(case before, after {
        Some(before), Some(after) if before != after ->
          skill_version.move(
            stores,
            run.scope,
            skill,
            before,
            skills.moves(history),
            person,
          )
          |> result.map_error(failed)
        _, _ -> Ok(Nil)
      })
      use <- bool.guard(!archived, Ok(Nil))
      {
        use _ <- result.try(skill_curator.archive(
          transaction,
          run.scope,
          skill,
          archived: False,
          run: Some(run.id),
          by: person,
        ))
        // A skill that just came back is not old.
        skill_curator.used(transaction, run.scope, skill)
      }
      |> result.map_error(unavailable)
    }),
  )
  use undone <- result.try(
    skill_curator.finish_run(
      transaction,
      run.id,
      from: "done",
      to: "undone",
      report: run.report,
      changes: run.changes,
    )
    |> result.map_error(unavailable),
  )
  use <- bool.guard(!undone, Error(NotDone))
  Ok(Nil)
}
