//// PostgreSQL adapter of the slice in which an administrator shuts a person
//// out.

import gleam/option.{None, Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared
import rights/records
import rights/removal
import storage

/// A refused request is recorded after its transaction has rolled back.
pub fn shut_out(
  database: pog.Connection,
  member: String,
  by: String,
) -> Result(Nil, ports.StoreError) {
  let outcome =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: shut_out_in(_, member, by),
    )
  records.refused(
    database,
    outcome,
    records.role_changed,
    by:,
    scope: domain.scope_to_text(domain.Company),
    member: Some(member),
    role: None,
  )
}

/// Both the guard and removal run inside the caller's transaction.
pub fn shut_out_in(
  transaction: pog.Connection,
  member: String,
  by: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(permit(transaction, member, by))
  removal.remove(transaction, member, by)
}

/// The lock comes first: of two administrators who shut each other out the
/// second one is none any more.
fn permit(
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
