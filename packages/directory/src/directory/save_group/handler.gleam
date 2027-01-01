//// Slice: the directory names a group, or says who is in it now.

import directory/domain.{type Group, type NewGroup}
import directory/store
import gleam/bool
import gleam/list
import gleam/result
import pog.{type Connection} as _

pub type Change {
  Create(new_id: String)
  Replace(id: String)
}

pub type Command {
  Command(change: Change, group: NewGroup)
}

pub type Refusal {
  Refused(domain.Refusal)
  Database(store.Failure)
}

/// Every member has to be a user that the directory named before, or nothing is
/// written.
pub fn handle(
  transaction: Connection,
  command: Command,
) -> Result(Group, Refusal) {
  let Command(change:, group:) = command
  use group <- result.try(
    domain.checked_group(group) |> result.map_error(Refused),
  )
  use #(id, before) <- result.try(case change {
    Create(new_id:) -> Ok(#(new_id, []))
    Replace(id:) -> {
      use found <- result.try(
        store.groups(transaction, store.Search(id, "", ""))
        |> result.map_error(Database),
      )
      case found {
        [] -> Error(Refused(domain.NotFound))
        [group, ..] -> Ok(#(id, group.members))
      }
    }
  })
  let same_name = store.Search("", group.name, "")
  use named <- result.try(
    store.page_of_groups(
      transaction,
      same_name,
      store.Page(0, 1),
      members: False,
    )
    |> result.map_error(Database),
  )
  use <- bool.guard(
    list.any(named, fn(other) { other.id != id }),
    Error(Refused(domain.Taken("displayName"))),
  )
  let domain.Difference(joined:, left:) =
    domain.difference(before, group.members)
  use known <- result.try(
    store.has_users(transaction, joined) |> result.map_error(Database),
  )
  use <- bool.guard(!known, Error(Refused(domain.Invalid("members"))))
  let saved =
    domain.Group(
      id:,
      name: group.name,
      external_id: group.external_id,
      members: group.members,
    )
  store.save_group(transaction, saved, joined:, left:)
  |> result.map_error(Database)
  |> result.replace(saved)
}
