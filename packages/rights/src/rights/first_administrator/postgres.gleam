//// PostgreSQL adapter of the slice for the first administrator.

import gleam/bool
import gleam/option.{Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared

/// Who is written as the one that appointed the first administrator.
const installation = "installation"

/// Runs in a transaction.
pub fn appoint(
  tx: pog.Connection,
  person: String,
) -> Result(domain.Outcome, ports.StoreError) {
  use _ <- result.try(shared.lock(tx, domain.Company))
  use administrators <- result.try(shared.administrators(tx))
  use outcome <- result.try(
    domain.first_administrator(administrators, person)
    |> result.map_error(ports.Refused),
  )
  use <- bool.guard(when: outcome == domain.Repeated, return: Ok(outcome))
  use last <- result.try(shared.last_change(tx, domain.Company, person))
  let seen = option.map(last, fn(last) { last.number }) |> option.unwrap(0)
  shared.add_change(
    tx,
    domain.Company,
    member: person,
    number: seen + 1,
    role: Some(domain.Lead),
    person: installation,
  )
}
