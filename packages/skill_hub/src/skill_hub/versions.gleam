//// Adapter to the registry, which owns versions and labels. It only turns the
//// words of this module into those of the registry and back.

import gleam/result
import registry
import skill_hub/domain.{type Key, type Outcome, type Stored}
import skill_hub/ports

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

fn record(key: Key) -> registry.Record {
  registry.Record(scope: key.scope, kind: registry.Skill, name: key.name)
}

fn outcome(outcome: registry.Outcome) -> Outcome {
  case outcome {
    registry.Done -> domain.Done
    registry.Repeated -> domain.Repeated
  }
}
