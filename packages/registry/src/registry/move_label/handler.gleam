//// Slice: point a label at a published version. A rollback is the same move.

import gleam/bool
import gleam/result
import registry/domain
import registry/move_label/postgres
import registry/store.{type Store}
import registry/store_error

/// `seen` is the number of the last move that the person saw, 0 for a new
/// label.
pub type Command {
  Command(
    scopes: List(String),
    scope: String,
    kind: domain.Kind,
    name: String,
    label: String,
    version: Int,
    seen: Int,
    person: String,
  )
}

/// A repeat by the same person is `Repeated` and writes nothing.
pub fn handle(
  store: Store,
  command: Command,
) -> Result(domain.Outcome, store_error.StoreError) {
  use #(target, move) <- result.try(
    checked(command) |> result.map_error(store_error.Refused),
  )
  postgres.move(store, target, move)
}

fn checked(
  command: Command,
) -> Result(#(domain.Target, domain.LabelMove), domain.Refusal) {
  let Command(scopes:, scope:, kind:, name:, label:, version:, seen:, person:) =
    command
  use target <- result.try(domain.target(scopes:, scope:, kind:, name:))
  use _ <- result.try(domain.check_identifier(label, "label"))
  use _ <- result.try(domain.check_number(version, "version"))
  use <- bool.guard(
    when: seen < 0,
    return: Error(domain.Invalid(field: "seen")),
  )
  use _ <- result.map(domain.check_identifier(person, "person"))
  #(target, domain.LabelMove(label:, version:, seen:, person:))
}
