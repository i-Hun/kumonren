//// Shared removal of roles, with or without the administrator guard.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import rights/postgres as shared
import rights/records
import rights/remove_person/sql

/// Runs in a transaction. The last administrator goes too: whoever is shut out
/// must not keep a right, and the installation can name a new one.
pub fn remove(
  transaction: pog.Connection,
  member: String,
  by: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(shared.lock(transaction, domain.Company))
  use ended <- result.try(shared.query(sql.end_roles(transaction, member, by)))
  use _ <- result.map(
    list.try_each(ended.rows, fn(row) {
      records.changed(
        transaction,
        records.role_changed,
        by:,
        scope: row.scope,
        member: Some(member),
        role: None,
      )
    }),
  )
  Nil
}
