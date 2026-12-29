//// Slice: point a label at a published version. A rollback is the same move.

import gleam/bool
import gleam/result
import registry/domain
import registry/ports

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
  store: ports.Store,
  command: Command,
) -> Result(domain.Outcome, ports.StoreError) {
  use #(target, move) <- result.try(
    checked(command) |> result.map_error(ports.Refused),
  )
  store.move_label(target, move)
}

fn checked(
  command: Command,
) -> Result(#(domain.Target, ports.LabelMove), domain.Refusal) {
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
  #(target, ports.LabelMove(label:, version:, seen:, person:))
}
