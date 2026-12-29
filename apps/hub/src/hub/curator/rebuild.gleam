//// The rebuild of one skill whose `SKILL.md` grew past the limit: a short core
//// stays, the detail moves to linked files. The write that crossed the limit
//// was never refused; this runs after it.

import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/curator/apply
import hub/curator/model
import hub/curator/owner
import hub/skill_version
import hub/skills
import pog
import skill_curation.{type Change, Change, Rejection}
import skill_curator
import skill_hub
import storage

/// Failed runs of one version before it is left alone.
pub const attempts = 3

pub type Outcome {
  /// Nothing is left to do for this version.
  Done
  /// The run failed and may be tried again.
  Failed(reason: String)
}

/// The size of `SKILL.md` in bytes.
pub fn size(files: List(skill_hub.File)) -> Int {
  list.find(files, fn(file) { file.path == owner.instructions })
  |> result.map(fn(file) { skill_curator.size(file.text) })
  |> result.unwrap(0)
}

pub fn run(
  context: Context,
  scope: String,
  name: String,
  version: Int,
) -> Result(Outcome, owner.Failure) {
  use #(settings, revision) <- result.try(
    skill_curator.rebuild_policy(context.database, scope) |> owner.stored,
  )
  use <- bool.guard(!settings.curation || !settings.rebuild, Ok(Done))
  use candidates <- result.try(owner.candidates(context, scope))
  let wanted = list.any(candidates, fn(skill) { skill.name == name })
  use <- bool.guard(!wanted, Ok(Done))
  let stores = owner.stores(context)
  use history <- result.try(
    skill_version.history(stores, scope, name) |> owner.versioned,
  )
  // A draft or a review of somebody is left alone, and nothing is paid.
  let busy = owner.open_change(history)
  use <- bool.guard(skills.current(history) != Some(version) || busy, Ok(Done))
  use files <- result.try(
    skill_version.files(stores, scope, name, version) |> owner.versioned,
  )
  use <- bool.guard(size(files) <= settings.limit_bytes, Ok(Done))
  use failed <- result.try(
    skill_curator.failed_rebuilds(context.database, scope, name, version)
    |> owner.stored,
  )
  use <- bool.guard(failed >= attempts, Ok(Done))
  case owner.payer(context, scope, history) {
    None -> Ok(Done)
    Some(person) -> {
      let id =
        apply.run_id(
          "rebuild",
          scope
            <> "/"
            <> name
            <> "@"
            <> int.to_string(version)
            <> "#"
            <> int.to_string(failed + 1),
        )
      let changes = [Change(name, Some(version), None, False)]
      let chosen = model.chosen(context, settings)
      use started <- result.try(apply.started(
        context,
        id,
        scope,
        "rebuild",
        [name],
        changes,
        settings.model,
      ))
      use <- bool.guard(!started, Ok(Done))
      let inventory =
        apply.inventory(list.map(candidates, fn(skill) { skill.name }), files)
      let accepted = {
        use chosen <- result.try(chosen)
        use answer <- result.try(model.ask_rebuild(
          chosen,
          person,
          id,
          json.object([
            #("skill", json.string(name)),
            #("target_bytes", json.int(settings.target_bytes)),
            #("inventory", json.string(inventory)),
            #(
              "files",
              model.files_json(
                list.map(files, fn(file) { #(file.path, file.text) }),
              ),
            ),
          ]),
        ))
        skill_curator.judge(
          name,
          files,
          answer,
          inventory:,
          target: settings.target_bytes,
        )
      }
      let finish = under_policy(context.database, scope, id, revision, _)
      let failed = fn(reason) {
        finish(record_failure(_, id, changes, reason))
        |> result.map_error(write_failure)
      }
      case accepted {
        Error(Rejection(reason)) -> failed(reason)
        Ok(accepted) -> {
          let done =
            finish(fn(tx) {
              apply.write_in(
                tx,
                id,
                scope,
                name,
                version,
                [],
                accepted.files,
                accepted.report,
                person,
              )
              |> result.replace(Done)
            })
          case done {
            Ok(outcome) -> Ok(outcome)
            Error(apply.Version(reason)) ->
              // An unsuccessful write may have started a draft. Record the
              // refusal only after rolling the entire write back.
              failed(skill_version.failure_to_string(reason))
            Error(apply.Stored(reason)) -> Error(owner.Stored(reason))
          }
        }
      }
    }
  }
}

fn under_policy(
  database: pog.Connection,
  scope: String,
  id: String,
  revision: String,
  write: fn(pog.Connection) -> Result(Outcome, apply.WriteFailure),
) -> Result(Outcome, apply.WriteFailure) {
  use tx <- storage.transaction(database, apply.Stored)
  use #(settings, latest) <- result.try(
    skill_curator.locked_rebuild_policy(tx, scope)
    |> result.map_error(apply.Stored),
  )
  case settings.curation && settings.rebuild && latest == revision {
    True -> write(tx)
    False ->
      skill_curator.cancel_rebuild(tx, id)
      |> result.replace(Done)
      |> result.map_error(apply.Stored)
  }
}

fn record_failure(
  transaction: pog.Connection,
  id: String,
  changes: List(Change),
  reason: String,
) -> Result(Outcome, apply.WriteFailure) {
  apply.record_failure(transaction, id, changes, reason)
  |> result.replace(Failed(reason))
  |> result.map_error(apply.Stored)
}

fn write_failure(failure: apply.WriteFailure) -> owner.Failure {
  case failure {
    apply.Stored(reason) -> owner.Stored(reason)
    apply.Version(reason) ->
      owner.Skills(skill_version.failure_to_string(reason))
  }
}
