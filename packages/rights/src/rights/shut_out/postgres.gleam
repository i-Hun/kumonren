//// PostgreSQL adapter of the slice in which an administrator shuts a person
//// out. The removal itself is the one of `remove_person`.

import gleam/option.{None}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared

/// Runs in the transaction of the removal. The lock comes first: of two
/// administrators who shut each other out the second one is none any more.
pub fn permit(
  transaction: pog.Connection,
  member: String,
  by: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(shared.lock(transaction, domain.Company))
  use held <- result.try(shared.held(transaction, by))
  use _ <- result.try(
    domain.administers(held) |> result.map_error(ports.Refused),
  )
  use administrators <- result.try(shared.administrators(transaction))
  domain.keeps_administrator(administrators, domain.Company, member, None)
  |> result.map_error(ports.Refused)
}
