//// The first publication and activation of a shared merge still need the
//// policy that allowed the curator to write it.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/working_scope
import pog
import registry
import skill_curation.{type Change}
import skill_curator
import storage

/// Runs after a tentative registry write, with the target record still
/// locked. The curator writes its version and proposal in the same transaction,
/// so a version the write found cannot be missing its pending proposal.
/// For activation `seen` excludes the tentative label move from the history.
pub fn eligible(
  transaction: pog.Connection,
  scope: String,
  name: String,
  version: Int,
  seen: Option(Int),
) -> Result(Bool, storage.Failure) {
  use review <- result.try(skill_curator.merge_review(
    transaction,
    scope,
    name,
    version,
  ))
  case review {
    None -> Ok(True)
    Some(skill_curator.StaleMerge) -> Ok(False)
    Some(skill_curator.PendingMerge([target, source, ..rest])) -> {
      let store = registry.in_transaction(transaction)
      use found <- result.try(history(store, scope, name))
      case found {
        None -> Ok(False)
        Some(found) -> {
          use <- bool.guard(used(found, version, seen), Ok(True))
          use <- bool.guard(!matches_basis(target, found, seen), Ok(False))
          let sources = [source, ..rest]
          let names = list.map([target, ..sources], fn(change) { change.skill })
          use eligible <- result.try(skill_curator.locked_merge_review_eligible(
            transaction,
            scope,
            names,
          ))
          use <- bool.guard(!eligible, Ok(False))
          sources_current(store, scope, sources)
        }
      }
    }
    Some(skill_curator.PendingMerge([]))
    | Some(skill_curator.PendingMerge([_])) -> Ok(False)
  }
}

pub fn sources_current(
  store: registry.Store,
  scope: String,
  sources: List(Change),
) -> Result(Bool, storage.Failure) {
  case sources {
    [] -> Ok(True)
    [source, ..rest] -> {
      use current <- result.try(source_current(store, scope, source))
      use <- bool.guard(!current, Ok(False))
      sources_current(store, scope, rest)
    }
  }
}

pub fn source_current(
  store: registry.Store,
  scope: String,
  source: Change,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(history(store, scope, source.skill))
  case found {
    Some(found) -> matches_basis(source, found, None)
    None -> False
  }
}

pub fn matches_basis(
  change: Change,
  history: registry.History,
  seen: Option(Int),
) -> Bool {
  let last =
    list.fold(history.moves, None, fn(last: Option(registry.Move), move) {
      case included(move, seen), last {
        False, _ -> last
        True, Some(old) if old.number >= move.number -> last
        True, _ -> Some(move)
      }
    })
  change.before != None
  && option.map(last, fn(move) { move.version }) == change.before
}

pub fn used(
  history: registry.History,
  version: Int,
  seen: Option(Int),
) -> Bool {
  list.any(history.moves, fn(move) {
    move.version == version && included(move, seen)
  })
}

fn included(move: registry.Move, seen: Option(Int)) -> Bool {
  move.label == working_scope.in_use
  && case seen {
    None -> True
    Some(seen) -> move.number <= seen
  }
}

pub fn history(
  store: registry.Store,
  scope: String,
  name: String,
) -> Result(Option(registry.History), storage.Failure) {
  case
    registry.read_history(
      store,
      scopes: [scope],
      record: registry.Record(scope, registry.Skill, name),
    )
  {
    Ok(found) -> Ok(Some(found))
    Error(registry.NotFound) -> Ok(None)
    Error(registry.TryAgain) -> Error(storage.Unavailable)
    Error(registry.Failed(detail:)) -> Error(storage.Defect(detail))
    Error(registry.Invalid(_))
    | Error(registry.DraftExists(_))
    | Error(registry.ReviewBusy(_))
    | Error(registry.VersionNotNext(_))
    | Error(registry.WrongState(_))
    | Error(registry.TextChanged)
    | Error(registry.LabelMoved) ->
      Error(storage.Defect("could not read merge version history"))
  }
}
