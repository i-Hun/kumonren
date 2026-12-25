//// Slice: the version in use of every record of one kind that the caller may
//// use.

import gleam/list
import gleam/result
import registry/domain
import registry/ports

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
  store: ports.Store,
  command: Command,
) -> Result(List(domain.Listed), ports.StoreError) {
  use _ <- result.try(checked(command) |> result.map_error(ports.Refused))
  let Command(scopes:, kind:, singles:, label:) = command
  store.list_labelled(ports.Wanted(scopes:, kind:, singles:, label:))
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
