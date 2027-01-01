//// Adapter to the registry, which owns versions and labels. It only turns the
//// words of this module into those of the registry and back.

import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import registry
import skill_hub/domain.{type Key, type Listed, type Outcome, type Stored}
import skill_hub/store

/// By the rules of the registry: only the newest version can be a draft.
pub fn save_draft(
  database: store.Database,
  key: Key,
  version version: Int,
  text text: String,
  seen seen: Option(String),
  person person: String,
) -> Result(Outcome, registry.Refusal) {
  registry.save_draft(
    store.versions(database),
    scopes: key.scopes,
    record: record(key),
    version:,
    body: text,
    seen:,
    person:,
  )
  |> result.map(from_registry_outcome)
}

/// By the rules of the registry, for a text that this module has checked.
pub fn change_state(
  database: store.Database,
  key: Key,
  version version: Int,
  sha256 sha256: String,
  step step: domain.Step,
  person person: String,
) -> Result(Outcome, registry.Refusal) {
  registry.change_state(
    store.versions(database),
    scopes: key.scopes,
    record: record(key),
    version:,
    sha256:,
    step: case step {
      domain.Submit -> registry.Submit
      domain.Publish -> registry.Publish
      domain.Reject -> registry.Reject
    },
    person:,
  )
  |> result.map(from_registry_outcome)
}

pub fn read_numbered(
  database: store.Database,
  key: Key,
  version: Int,
) -> Result(Stored, registry.Refusal) {
  read(database, key, registry.Numbered(version))
}

pub fn read_label(
  database: store.Database,
  key: Key,
  label: String,
) -> Result(Stored, registry.Refusal) {
  read(database, key, registry.Labelled(label))
}

fn read(
  database: store.Database,
  key: Key,
  selector: registry.Selector,
) -> Result(Stored, registry.Refusal) {
  use #(version, text) <- result.map(registry.read_version(
    store.versions(database),
    scopes: key.scopes,
    record: record(key),
    selector:,
  ))
  domain.Stored(version: version.number, sha256: version.sha256, text:)
}

/// `read_label` for many skills, given as scope and name, in one query. A skill
/// that it would not find is not in the list.
pub fn read_labels(
  database: store.Database,
  scopes: List(String),
  skills: List(#(String, String)),
  label: String,
) -> Result(List(#(#(String, String), Stored)), registry.Refusal) {
  use found <- result.map(registry.read_labelled_many(
    store.versions(database),
    scopes:,
    kind: registry.Skill,
    records: skills,
    label:,
  ))
  use #(record, version, text) <- list.map(found)
  #(
    #(record.scope, record.name),
    domain.Stored(version: version.number, sha256: version.sha256, text:),
  )
}

/// The registry has no smaller question that tells an owner from a stranger.
pub fn owned(
  database: store.Database,
  key: Key,
) -> Result(Nil, registry.Refusal) {
  registry.read_history(
    store.versions(database),
    scopes: key.scopes,
    record: record(key),
  )
  |> result.replace(Nil)
}

/// The versions under a label of all skills in `scopes` and of the single ones,
/// given as scope and name.
pub fn list_label(
  database: store.Database,
  scopes: List(String),
  singles: List(#(String, String)),
  label: String,
) -> Result(List(Listed), registry.Refusal) {
  use found <- result.map(registry.list_labelled(
    store.versions(database),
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
  database: store.Database,
  key: Key,
  number: Int,
) -> Result(Option(String), registry.Refusal) {
  use history <- result.map(registry.read_history(
    store.versions(database),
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

fn from_registry_outcome(outcome: registry.Outcome) -> Outcome {
  case outcome {
    registry.Done -> domain.Done
    registry.Repeated -> domain.Repeated
  }
}

pub fn to_registry_outcome(outcome: Outcome) -> registry.Outcome {
  case outcome {
    domain.Done -> registry.Done
    domain.Repeated -> registry.Repeated
  }
}
