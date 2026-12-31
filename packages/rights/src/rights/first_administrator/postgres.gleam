//// PostgreSQL adapter of the slice for an administrator whom the installation names.

import gleam/bool
import gleam/option.{Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared
import rights/records
import storage

pub fn appoint(
  database: pog.Connection,
  person: String,
  place: domain.Place,
) -> Result(domain.Outcome, ports.StoreError) {
  storage.transaction(database, on_failure: shared.store_error, run: appoint_in(
    _,
    person,
    place,
  ))
}

/// Runs inside the caller's transaction.
pub fn appoint_in(
  transaction: pog.Connection,
  person: String,
  place: domain.Place,
) -> Result(domain.Outcome, ports.StoreError) {
  use _ <- result.try(shared.lock(transaction, domain.Company))
  use administrators <- result.try(shared.administrators(transaction))
  use outcome <- result.try(
    domain.first_administrator(administrators, person, place)
    |> result.map_error(ports.Refused),
  )
  use <- bool.guard(when: outcome == domain.Repeated, return: Ok(outcome))
  use last <- result.try(shared.last_change(transaction, domain.Company, person))
  let seen = option.map(last, fn(last) { last.number }) |> option.unwrap(0)
  use outcome <- result.try(
    shared.add_change(
      transaction,
      domain.Company,
      member: person,
      number: seen + 1,
      role: Some(domain.Lead),
      person: case place {
        domain.First -> records.installation
        domain.Beside -> records.emergency
      },
    ),
  )
  use _ <- result.map(records.changed(
    transaction,
    records.role_changed,
    by: records.installation,
    scope: domain.scope_to_text(domain.Company),
    member: Some(person),
    role: Some(domain.Lead),
  ))
  outcome
}
