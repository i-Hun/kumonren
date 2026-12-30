//// Slice: the version in use of every record of one kind that the caller may
//// use.

import gleam/list
import gleam/result
import pog.{type Connection} as _
import registry/domain
import registry/list_labelled/postgres
import registry/store_error

/// Whoever fills in `singles` answers for them: nobody checks them here.
pub type Command {
  Command(
    scopes: List(String),
    kind: domain.Kind,
    /// Scope and name of single records outside of `scopes`.
    singles: List(#(String, String)),
    label: String,
  )
}

/// Records without the label are not in the list.
pub fn handle(
  database: Connection,
  command: Command,
) -> Result(List(domain.Listed), store_error.StoreError) {
  use _ <- result.try(checked(command) |> result.map_error(store_error.Refused))
  let Command(scopes:, kind:, singles:, label:) = command
  postgres.list(database, scopes:, kind:, singles:, label:)
}

fn checked(command: Command) -> Result(Nil, domain.Refusal) {
  let check = domain.check_identifier
  use _ <- result.try(list.try_each(command.scopes, check(_, "scopes")))
  use _ <- result.try(
    list.try_each(command.singles, fn(single) {
      use _ <- result.try(check(single.0, "scope"))
      check(single.1, "name")
    }),
  )
  check(command.label, "label")
}
