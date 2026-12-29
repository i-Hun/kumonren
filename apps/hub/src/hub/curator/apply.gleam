//// What a rebuild and a merge share: the inventory, and the write of the new
//// files with the run that records it, in one transaction.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/curator/owner
import hub/skill_version.{type Failure, Stores}
import hub/skills
import pog
import registry
import skill_curation.{type Change, type Report, Change}
import skill_curator
import skill_hub
import storage

/// An id of a run that is safe in a path; equal words give an equal id.
pub fn run_id(kind: String, words: String) -> String {
  kind
  <> "-"
  <> string.lowercase(
    bit_array.base16_encode(crypto.hash(
      crypto.Sha256,
      bit_array.from_string(words),
    )),
  )
}

/// What exists, for the evidence of what a model removes.
pub fn inventory(names: List(String), files: List(skill_hub.File)) -> String {
  "tools of the platform: "
  <> string.join(skill_hub.hub_tools, ", ")
  <> "\nskills of this owner: "
  <> string.join(names, ", ")
  <> "\nfiles of the skill: "
  <> string.join(list.map(files, fn(file) { file.path }), ", ")
}

/// A source of a merge that is not the skill that stays.
pub type Source {
  Source(name: String, version: Int)
}

pub fn unwritten(source: Source) -> Change {
  Change(source.name, Some(source.version), None, False)
}

pub type WriteFailure {
  Version(Failure)
  Stored(storage.Failure)
}

/// Writes `files` over version `base` of `name` and finishes the run. A
/// personal skill is put to use and its `sources` are archived; a shared one
/// goes to review and keeps them until it is published.
pub fn write(
  context: Context,
  run: String,
  scope: String,
  name: String,
  base: Int,
  sources: List(Source),
  files: List(skill_hub.File),
  report: Report,
  person: String,
) -> Result(Nil, WriteFailure) {
  use tx <- storage.transaction(context.database, Stored)
  write_in(tx, run, scope, name, base, sources, files, report, person)
}

pub fn write_in(
  transaction: pog.Connection,
  run: String,
  scope: String,
  name: String,
  base: Int,
  sources: List(Source),
  files: List(skill_hub.File),
  report: Report,
  person: String,
) -> Result(Nil, WriteFailure) {
  let publish = owner.personal(scope)
  use eligible <- result.try(case sources {
    [] -> Ok(True)
    [_, ..] ->
      skill_curator.locked_merge_eligible(transaction, scope, [
        name,
        ..list.map(sources, fn(source) { source.name })
      ])
      |> result.map_error(Stored)
  })
  use <- bool.lazy_guard(!eligible, fn() {
    propose(transaction, run, [
      unwritten(Source(name, base)),
      ..list.map(sources, unwritten)
    ])
    |> result.map_error(Stored)
  })
  let stores =
    Stores(
      skill_curator.in_transaction(transaction),
      registry.in_transaction(transaction),
    )
  use version <- result.try(
    skill_version.write(
      stores,
      scope:,
      name:,
      files:,
      base: Some(base),
      person:,
      publish:,
    )
    |> result.map_error(Version),
  )
  use merged <- result.try(
    list.try_map(sources, fn(source) {
      use history <- result.try(
        skill_version.history(stores, scope, source.name)
        |> result.map_error(Version),
      )
      case skills.current(history) == Some(source.version), publish {
        False, _ -> Error(Version(skill_version.EditedMeanwhile))
        True, False -> Ok(unwritten(source))
        True, True -> {
          use _ <- result.map(
            skill_curator.archive(
              transaction,
              scope,
              source.name,
              archived: True,
              run: Some(run),
              by: person,
            )
            |> result.map_error(Stored),
          )
          Change(source.name, Some(source.version), None, True)
        }
      }
    }),
  )
  let changes: List(Change) = [
    Change(name, Some(base), Some(version), False),
    ..merged
  ]
  use finished <- result.try(
    skill_curator.finish_run(
      transaction,
      run,
      from: "running",
      to: case publish {
        True -> "done"
        False -> "proposed"
      },
      report:,
      changes:,
    )
    |> result.map_error(Stored),
  )
  case finished {
    True -> Ok(Nil)
    False -> Error(Stored(storage.Defect("curator run is no longer running")))
  }
}

/// A proposal in history only: nothing was rewritten, published or archived.
pub fn propose(
  database: pog.Connection,
  run: String,
  changes: List(Change),
) -> Result(Nil, storage.Failure) {
  skill_curator.finish_run(
    database,
    run,
    from: "running",
    to: "proposed",
    report: skill_curation.empty_report,
    changes:,
  )
  |> result.replace(Nil)
}

/// The run that did nothing to a skill, with why.
pub fn failed(
  context: Context,
  run: String,
  changes: List(Change),
  reason: String,
) -> Result(Nil, owner.Failure) {
  record_failure(context.database, run, changes, reason) |> owner.stored
}

pub fn record_failure(
  database: pog.Connection,
  run: String,
  changes: List(Change),
  reason: String,
) -> Result(Nil, storage.Failure) {
  skill_curator.finish_run(
    database,
    run,
    from: "running",
    to: "failed",
    report: skill_curation.Report(
      ..skill_curation.empty_report,
      error: Some(reason),
    ),
    changes:,
  )
  |> result.replace(Nil)
}

/// Starts the run, or goes on with the one that a crash left.
pub fn started(
  context: Context,
  id: String,
  scope: String,
  kind: String,
  skills: List(String),
  changes: List(Change),
  model: String,
) -> Result(Bool, owner.Failure) {
  use new <- result.try(
    skill_curator.start_run(
      context.database,
      id,
      scope,
      kind,
      skills,
      changes,
      model,
    )
    |> owner.stored,
  )
  case new {
    True -> Ok(True)
    False -> {
      use run <- result.map(
        skill_curator.run(context.database, id) |> owner.stored,
      )
      case run {
        Some(run) -> run.state == "running"
        None -> False
      }
    }
  }
}
