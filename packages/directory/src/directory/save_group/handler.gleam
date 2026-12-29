//// Slice: the directory names a group, or says who is in it now.

import directory/domain.{type Group, type NewGroup}
import directory/ports
import gleam/bool
import gleam/list
import gleam/result

pub type Change {
  Create(new_id: String)
  Replace(id: String)
}

pub type Command {
  Command(change: Change, group: NewGroup)
}

pub type Refusal {
  Refused(domain.Refusal)
  Store(ports.StoreError)
}

/// Every member has to be a user that the directory named before, or nothing is
/// written.
pub fn handle(store: ports.Store, command: Command) -> Result(Group, Refusal) {
  let Command(change:, group:) = command
  use group <- result.try(
    domain.checked_group(group) |> result.map_error(Refused),
  )
  use id <- result.try(case change {
    Create(new_id:) -> Ok(new_id)
    Replace(id:) -> {
      use found <- result.try(groups(store, ports.Search(id, "", "")))
      case found {
        [] -> Error(Refused(domain.NotFound))
        _ -> Ok(id)
      }
    }
  })
  use named <- result.try(groups(store, ports.Search("", group.name, "")))
  use <- bool.guard(
    list.any(named, fn(other) { other.id != id }),
    Error(Refused(domain.Taken("displayName"))),
  )
  use users <- result.try(
    store.users(ports.Search("", "", "")) |> result.map_error(Store),
  )
  let known = list.map(users, fn(user) { user.id })
  use <- bool.guard(
    !list.all(group.members, list.contains(known, _)),
    Error(Refused(domain.Invalid("members"))),
  )
  let saved =
    domain.Group(
      id:,
      name: group.name,
      external_id: group.external_id,
      members: group.members,
    )
  store.save_group(saved)
  |> result.map_error(Store)
  |> result.replace(saved)
}

fn groups(
  store: ports.Store,
  search: ports.Search,
) -> Result(List(Group), Refusal) {
  store.groups(search) |> result.map_error(Store)
}
