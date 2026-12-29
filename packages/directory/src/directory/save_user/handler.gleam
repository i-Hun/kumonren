//// Slice: the directory names a person, or says something new about one.

import directory/domain.{type NewUser, type User}
import directory/ports
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

/// `Create` carries the id of a person who was never named before.
pub type Change {
  Create(new_id: String)
  Replace(id: String)
}

/// `subject` is what the sign-in provider calls the person, when the directory
/// knows it.
pub type Command {
  Command(change: Change, user: NewUser, subject: Option(String))
}

pub type Refusal {
  Refused(domain.Refusal)
  Store(ports.StoreError)
}

/// A person who was removed and is named again keeps their id, so that the
/// directory can let in again whom it shut out.
pub fn handle(store: ports.Store, command: Command) -> Result(User, Refusal) {
  let Command(change:, user:, subject:) = command
  use user <- result.try(domain.checked_user(user) |> result.map_error(Refused))
  let lookup = domain.lookup(user)
  use same <- result.try(store.by_lookup(lookup) |> result.map_error(Store))
  use #(id, old) <- result.try(case change {
    Create(new_id:) ->
      case same {
        None -> Ok(#(new_id, None))
        Some(ports.Found(user: old, removed: True)) -> Ok(#(old.id, Some(old)))
        Some(ports.Found(removed: False, ..)) ->
          Error(Refused(domain.Taken("externalId")))
      }
    Replace(id:) -> {
      use old <- result.try(find(store, ports.Search(id, "", "")))
      use old <- result.try(option.to_result(old, Refused(domain.NotFound)))
      case same {
        Some(found) if found.user.id != id ->
          Error(Refused(domain.Taken("externalId")))
        _ -> Ok(#(id, Some(old)))
      }
    }
  })
  use named <- result.try(find(store, ports.Search("", user.user_name, "")))
  use <- bool.guard(
    option.map(named, fn(other) { other.id != id }) == Some(True),
    Error(Refused(domain.Taken("userName"))),
  )
  let saved =
    domain.User(
      id:,
      user_name: user.user_name,
      external_id: user.external_id,
      subject: option.or(subject, option.then(old, fn(old) { old.subject })),
      name: user.name,
      active: user.active,
      shut: option.map(old, fn(old) { old.shut }) |> option.unwrap(False),
    )
  store.save_user(saved, lookup)
  |> result.map_error(Store)
  |> result.replace(saved)
}

fn find(
  store: ports.Store,
  search: ports.Search,
) -> Result(Option(User), Refusal) {
  store.users(search)
  |> result.map(fn(users) { list.first(users) |> option.from_result })
  |> result.map_error(Store)
}
