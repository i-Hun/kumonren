//// A new version of a skill that the hub itself writes, for an agent or the
//// curator: saved, checked, published and put to use with the steps of the
//// registry. The label moves only from the version that the caller read.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import hub/skills
import hub/working_scope
import registry
import skill_hub

/// The stores of one connection or one open transaction.
pub type Stores {
  Stores(skills: skill_hub.Store, registry: registry.Store)
}

pub type Failure {
  /// The version in use is no longer the one that was read.
  EditedMeanwhile
  /// A draft or a version in review of somebody stands in the way.
  DraftStands
  Refused(skill_hub.Refusal)
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    EditedMeanwhile -> "edited meanwhile"
    DraftStands -> "a draft or a review of this skill is open"
    Refused(refusal) -> refusal_text(refusal)
  }
}

fn refusal_text(refusal: skill_hub.Refusal) -> String {
  case refusal {
    skill_hub.CheckFailed(findings) ->
      "the check refuses the files: "
      <> list.map(findings, fn(finding) {
        finding.file <> " " <> finding.code <> " " <> finding.detail
      })
      |> string.join("; ")
    skill_hub.NeverChecked
    | skill_hub.AccessChanged
    | skill_hub.ProposalIdReused
    | skill_hub.AlreadyDecided
    | skill_hub.Refused(_) -> string.inspect(refusal)
  }
}

pub fn history(
  stores: Stores,
  scope: String,
  name: String,
) -> Result(registry.History, Failure) {
  registry.read_history(
    stores.registry,
    scopes: [scope],
    record: registry.Record(scope, registry.Skill, name),
  )
  |> result.map_error(in_registry)
}

/// The files of one version.
pub fn files(
  stores: Stores,
  scope: String,
  name: String,
  version: Int,
) -> Result(List(skill_hub.File), Failure) {
  skill_hub.inspect(stores.skills, scopes: [scope], scope:, name:, version:)
  |> result.map(fn(found) { found.files })
  |> result.map_error(refused)
}

/// Saves the files and sends them to review; with `publish` also publishes
/// them and puts them to use. `base` is the version in use that the files were
/// made from, `None` for a new skill. Gives the number of the version.
pub fn write(
  stores: Stores,
  scope scope: String,
  name name: String,
  files new: List(skill_hub.File),
  base base: Option(Int),
  person person: String,
  publish publish: Bool,
) -> Result(Int, Failure) {
  let found = history(stores, scope, name)
  let new_skill =
    base == None
    && found == Error(Refused(skill_hub.Refused(registry.NotFound)))
  use found <- result.try(case new_skill {
    True -> Ok(registry.History([], []))
    False -> found
  })
  use <- bool.guard(skills.current(found) != base, Error(EditedMeanwhile))
  write_from(stores, scope, name, new, found, person, publish)
}

/// Uses the caller's exact history for both the next version and the label CAS.
pub fn write_from(
  stores: Stores,
  scope: String,
  name: String,
  new: List(skill_hub.File),
  found: registry.History,
  person: String,
  publish: Bool,
) -> Result(Int, Failure) {
  use version <- result.try(save(stores, scope, name, new, found, person))
  use Nil <- result.try(step(
    stores,
    scope,
    name,
    version,
    registry.Submit,
    person,
  ))
  use <- bool.guard(!publish, Ok(version))
  use Nil <- result.try(step(
    stores,
    scope,
    name,
    version,
    registry.Publish,
    person,
  ))
  use _ <- result.map(move(
    stores,
    scope,
    name,
    version,
    skills.moves(found),
    person,
  ))
  version
}

/// A draft that holds these files already is taken; another one is left.
fn save(
  stores: Stores,
  scope: String,
  name: String,
  new: List(skill_hub.File),
  found: registry.History,
  person: String,
) -> Result(Int, Failure) {
  let open =
    list.find(found.versions, fn(version) {
      version.state == registry.Draft || version.state == registry.InReview
    })
  case open {
    Ok(version) -> {
      use stored <- result.try(files(stores, scope, name, version.number))
      case sorted(stored) == sorted(new) {
        True -> Ok(version.number)
        False -> Error(DraftStands)
      }
    }
    Error(Nil) -> {
      let number =
        list.fold(found.versions, 0, fn(last, version) {
          case version.number > last {
            True -> version.number
            False -> last
          }
        })
        + 1
      skill_hub.save_draft(
        stores.skills,
        scopes: [scope],
        scope:,
        name:,
        version: number,
        files: new,
        seen: None,
        person:,
      )
      |> result.replace(number)
      |> result.map_error(refused)
    }
  }
}

fn sorted(files: List(skill_hub.File)) -> List(skill_hub.File) {
  list.sort(files, fn(a, b) { string.compare(a.path, b.path) })
}

fn step(
  stores: Stores,
  scope: String,
  name: String,
  version: Int,
  step: registry.Step,
  person: String,
) -> Result(Nil, Failure) {
  use inspection <- result.try(
    skill_hub.inspect(stores.skills, scopes: [scope], scope:, name:, version:)
    |> result.map_error(refused),
  )
  let done =
    skill_hub.change_state(
      stores.skills,
      scopes: [scope],
      scope:,
      name:,
      version:,
      sha256: inspection.sha256,
      step:,
      person:,
    )
  case done {
    Ok(_) -> Ok(Nil)
    // Submitted before: a repeat of an interrupted write.
    Error(refusal) -> {
      let submitted =
        step == registry.Submit
        && refusal == skill_hub.Refused(registry.WrongState(registry.InReview))
      case submitted {
        True -> Ok(Nil)
        False -> Error(refused(refusal))
      }
    }
  }
}

/// Moves the label from the place that `seen` names.
pub fn move(
  stores: Stores,
  scope: String,
  name: String,
  version: Int,
  seen: Int,
  person: String,
) -> Result(Nil, Failure) {
  registry.move_label(
    stores.registry,
    scopes: [scope],
    record: registry.Record(scope, registry.Skill, name),
    label: working_scope.in_use,
    version:,
    seen:,
    person:,
  )
  |> result.replace(Nil)
  |> result.map_error(in_registry)
}

fn in_registry(refusal: registry.Refusal) -> Failure {
  refused(skill_hub.Refused(refusal))
}

fn refused(refusal: skill_hub.Refusal) -> Failure {
  case refusal {
    skill_hub.Refused(registry.LabelMoved)
    | skill_hub.Refused(registry.VersionNotNext(_)) -> EditedMeanwhile
    skill_hub.Refused(registry.DraftExists(_))
    | skill_hub.Refused(registry.ReviewBusy(_)) -> DraftStands
    skill_hub.CheckFailed(_)
    | skill_hub.NeverChecked
    | skill_hub.AccessChanged
    | skill_hub.ProposalIdReused
    | skill_hub.AlreadyDecided
    | skill_hub.Refused(registry.Invalid(_))
    | skill_hub.Refused(registry.NotFound)
    | skill_hub.Refused(registry.WrongState(_))
    | skill_hub.Refused(registry.TextChanged)
    | skill_hub.Refused(registry.TryAgain)
    | skill_hub.Refused(registry.Failed(_)) -> Refused(refusal)
  }
}

/// The preceding version on the active undo path, with the latest raw move
/// number for the compare-and-set. Returning to an ancestor discards its
/// descendants; neither another undo nor a new edit can redo them.
pub fn previous(history: registry.History) -> Option(#(Int, Int)) {
  // Registry history is ordered by label and move number.
  let #(path, _, last) =
    list.fold(history.moves, #([], set.new(), 0), fn(active, move) {
      use <- bool.guard(move.label != working_scope.in_use, active)
      let #(path, versions, _) = active
      let #(path, versions) = case set.contains(versions, move.version) {
        True -> rewind(path, versions, move.version)
        False -> #([move.version, ..path], set.insert(versions, move.version))
      }
      #(path, versions, move.number)
    })
  case path {
    [_, previous, ..] -> Some(#(previous, last))
    _ -> None
  }
}

fn rewind(
  path: List(Int),
  versions: Set(Int),
  target: Int,
) -> #(List(Int), Set(Int)) {
  case path {
    [head, ..tail] if head != target ->
      rewind(tail, set.delete(versions, head), target)
    _ -> #(path, versions)
  }
}
