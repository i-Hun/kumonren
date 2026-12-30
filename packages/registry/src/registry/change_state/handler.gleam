//// Slice: send a draft to review, publish it or reject it.

import gleam/result
import registry/change_state/postgres
import registry/domain
import registry/store.{type Store}
import registry/store_error

/// `sha256` is the text that the person saw, `scopes` where they may take this
/// step.
pub type Command {
  Command(
    scopes: List(String),
    scope: String,
    kind: domain.Kind,
    name: String,
    version: Int,
    sha256: String,
    step: domain.Step,
    person: String,
  )
}

/// A repeat by the same person is `Repeated` and writes nothing.
pub fn handle(
  store: Store,
  command: Command,
) -> Result(domain.Outcome, store_error.StoreError) {
  use #(target, change) <- result.try(
    checked(command) |> result.map_error(store_error.Refused),
  )
  postgres.change(store, target, change)
}

fn checked(
  command: Command,
) -> Result(#(domain.Target, domain.Change), domain.Refusal) {
  let Command(scopes:, scope:, kind:, name:, version:, sha256:, step:, person:) =
    command
  use target <- result.try(domain.target(scopes:, scope:, kind:, name:))
  use _ <- result.try(domain.check_number(version, "version"))
  use _ <- result.try(domain.check_identifier(sha256, "sha256"))
  use _ <- result.map(domain.check_identifier(person, "person"))
  #(target, domain.Change(version:, sha256:, step:, person:))
}
