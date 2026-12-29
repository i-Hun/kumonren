//// Adapter to the registry, which owns versions and labels. It only turns the
//// words of this module into those of the registry and back.

import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import registry
import skill_hub/domain.{type Key, type Listed, type Outcome, type Stored}
import skill_hub/ports

/// By the rules of the registry: only the newest version can be a draft.
pub fn save_draft(
  versions: registry.Store,
  key: Key,
  draft: ports.Draft,
) -> Result(Outcome, registry.Refusal) {
  registry.save_draft(
    versions,
    scopes: key.scopes,
    record: record(key),
    version: draft.version,
    body: draft.text,
    seen: draft.seen,
    person: draft.person,
  )
  |> result.map(outcome)
}

/// By the rules of the registry, for a text that this module has checked.
pub fn change_state(
  versions: registry.Store,
  key: Key,
  change: ports.Change,
) -> Result(Outcome, registry.Refusal) {
  registry.change_state(
    versions,
    scopes: key.scopes,
    record: record(key),
    version: change.version,
    sha256: change.sha256,
    step: case change.step {
      domain.Submit -> registry.Submit
      domain.Publish -> registry.Publish
      domain.Reject -> registry.Reject
    },
    person: change.person,
  )
  |> result.map(outcome)
}

/// The version by its number in any state, or the published one under a label.
pub fn read(
  versions: registry.Store,
  key: Key,
  selector: registry.Selector,
) -> Result(Stored, registry.Refusal) {
  use #(version, text) <- result.map(registry.read_version(
    versions,
    scopes: key.scopes,
    record: record(key),
    selector:,
  ))
  domain.Stored(version: version.number, sha256: version.sha256, text:)
}

/// The registry has no smaller question that tells an owner from a stranger.
pub fn owned(
  versions: registry.Store,
  key: Key,
) -> Result(Nil, registry.Refusal) {
  registry.read_history(versions, scopes: key.scopes, record: record(key))
  |> result.replace(Nil)
}

/// The versions under a label of all skills in `scopes` and of the single ones,
/// given as scope and name.
pub fn list_label(
  versions: registry.Store,
  scopes: List(String),
  singles: List(#(String, String)),
  label: String,
) -> Result(List(Listed), registry.Refusal) {
  use found <- result.map(registry.list_labelled(
    versions,
    scopes:,
    kind: registry.Skill,
    singles:,
    label:,
  ))
  use #(record, version) <- list.map(found)
  domain.Listed(
    scope: record.scope,
    name: record.name,
    version: version.number,
    sha256: version.sha256,
  )
}

/// The digest of the version if any label has ever shown it. `None` for one
/// that nobody could use.
pub fn shown(
  versions: registry.Store,
  key: Key,
  number: Int,
) -> Result(Option(String), registry.Refusal) {
  use history <- result.map(registry.read_history(
    versions,
    scopes: key.scopes,
    record: record(key),
  ))
  case list.any(history.moves, fn(move) { move.version == number }) {
    True ->
      list.find(history.versions, fn(version) { version.number == number })
      |> result.map(fn(version) { version.sha256 })
      |> option.from_result
    False -> None
  }
}

fn record(key: Key) -> registry.Record {
  registry.Record(scope: key.scope, kind: registry.Skill, name: key.name)
}

fn outcome(outcome: registry.Outcome) -> Outcome {
  case outcome {
    registry.Done -> domain.Done
    registry.Repeated -> domain.Repeated
  }
}
