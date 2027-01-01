//// Slice: read the version under one label, with its text, of many records of
//// one kind in one query.

import gleam/list
import gleam/result
import pog.{type Connection} as _
import registry/domain
import registry/read_labelled_many/postgres
import registry/store_error

pub type Command {
  Command(
    scopes: List(String),
    kind: domain.Kind,
    /// Scope and name of the wanted records.
    records: List(#(String, String)),
    label: String,
  )
}

/// A record outside of `scopes`, without the label or with a name that no record
/// can have is not in the list.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(List(#(domain.Listed, String)), store_error.StoreError) {
  let Command(scopes:, kind:, records:, label:) = command
  use _ <- result.try(
    {
      let check = domain.check_identifier
      use _ <- result.try(list.try_each(scopes, check(_, "scopes")))
      check(label, "label")
    }
    |> result.map_error(store_error.Refused),
  )
  // The database refuses some of these, and the whole batch with them.
  let records =
    list.filter(records, fn(record) {
      let #(scope, name) = record
      result.is_ok(domain.check_identifier(scope, "scope"))
      && result.is_ok(domain.check_identifier(name, "name"))
    })
  postgres.read(database, scopes:, kind:, records:, label:)
}
