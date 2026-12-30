//// PostgreSQL adapter of the role slice.

import gleam/bool
import gleam/option.{Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared
import rights/records
import storage

/// A refused request is recorded after its transaction has rolled back.
pub fn change(
  database: pog.Connection,
  new: ports.NewRole,
) -> Result(domain.Outcome, ports.StoreError) {
  let ports.NewRole(scope:, member:, role:, person:, ..) = new
  let outcome =
    storage.transaction(
      database,
      on_failure: shared.store_error,
      run: change_in(_, new),
    )
  records.refused(
    database,
    outcome,
    records.role_changed,
    by: person,
    scope: domain.scope_to_text(scope),
    member: Some(member),
    role:,
  )
}

/// Runs inside the caller's transaction.
pub fn change_in(
  transaction: pog.Connection,
  new: ports.NewRole,
) -> Result(domain.Outcome, ports.StoreError) {
  let ports.NewRole(scope:, member:, role:, seen:, person:) = new
  use presence <- result.try(shared.lock(transaction, scope))
  use held <- result.try(shared.held(transaction, person))
  use _ <- result.try(
    domain.manages(held, scope, presence:) |> result.map_error(ports.Refused),
  )
  use last <- result.try(shared.last_change(transaction, scope, member))
  use outcome <- result.try(
    domain.change(last, role:, seen:, person:)
    |> result.map_error(ports.Refused),
  )
  use <- bool.guard(when: outcome == domain.Repeated, return: Ok(outcome))
  use administrators <- result.try(shared.administrators(transaction))
  use _ <- result.try(
    domain.keeps_administrator(administrators, scope, member, role)
    |> result.map_error(ports.Refused),
  )
  use outcome <- result.try(shared.add_change(
    transaction,
    scope,
    member:,
    number: seen + 1,
    role:,
    person:,
  ))
  use _ <- result.map(records.changed(
    transaction,
    records.role_changed,
    by: person,
    scope: domain.scope_to_text(scope),
    member: Some(member),
    role:,
  ))
  outcome
}
