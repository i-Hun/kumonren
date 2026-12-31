//// Slice: the directory names a person, or says something new about one.

import directory/domain.{type NewUser, type User}
import directory/store
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _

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
  Database(store.Failure)
}

/// A person who was removed and is named again keeps their id, so that the
/// directory can let in again whom it shut out.
pub fn handle(
  transaction: Connection,
  command: Command,
) -> Result(User, Refusal) {
  let Command(change:, user:, subject:) = command
  use user <- result.try(domain.checked_user(user) |> result.map_error(Refused))
  let lookup = domain.lookup(user)
  use same <- result.try(
    store.by_lookup(transaction, lookup) |> result.map_error(Database),
  )
  use #(id, old) <- result.try(case change {
    Create(new_id:) ->
      case same {
        None -> Ok(#(new_id, None))
        Some(store.Found(user: old, removed: True)) -> Ok(#(old.id, Some(old)))
        Some(store.Found(removed: False, ..)) ->
          Error(Refused(domain.Taken("externalId")))
      }
    Replace(id:) -> {
      use old <- result.try(find(transaction, store.Search(id, "", "")))
      use old <- result.try(option.to_result(old, Refused(domain.NotFound)))
      case same {
        Some(found) if found.user.id != id ->
          Error(Refused(domain.Taken("externalId")))
        _ -> Ok(#(id, Some(old)))
      }
    }
  })
  use named <- result.try(find(
    transaction,
    store.Search("", user.user_name, ""),
  ))
  use <- bool.guard(
    option.map(named, fn(other) { other.id != id }) == Some(True),
    Error(Refused(domain.Taken("userName"))),
  )
  let saved = domain.user_to_save(id, user, subject, old)
  store.save_user(transaction, saved, lookup)
  |> result.map_error(Database)
  |> result.replace(saved)
}

fn find(
  transaction: Connection,
  search: store.Search,
) -> Result(Option(User), Refusal) {
  store.users(transaction, search)
  |> result.map(fn(users) { list.first(users) |> option.from_result })
  |> result.map_error(Database)
}
