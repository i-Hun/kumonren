//// Rules of the copy of a company directory. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/set
import gleam/string

/// A person as the directory has them.
pub type User {
  User(
    id: String,
    user_name: String,
    external_id: Option(String),
    /// What the sign-in provider calls them, once it is known.
    subject: Option(String),
    name: String,
    active: Bool,
    /// The directory shut them out of the installation.
    shut: Bool,
  )
}

/// What the directory says about a person.
pub type NewUser {
  NewUser(
    user_name: String,
    external_id: Option(String),
    name: String,
    active: Bool,
  )
}

/// `members` are ids of users.
pub type Group {
  Group(
    id: String,
    name: String,
    external_id: Option(String),
    members: List(String),
  )
}

pub type NewGroup {
  NewGroup(name: String, external_id: Option(String), members: List(String))
}

/// Why nothing was written. The field is named as in SCIM.
pub type Refusal {
  Invalid(field: String)
  /// Another one has this value.
  Taken(field: String)
  NotFound
}

const text_limit = 255

/// What the directory and the sign-in provider know the person by.
pub fn lookup(user: NewUser) -> String {
  case user.external_id {
    Some(id) -> id
    None -> user.user_name
  }
}

/// Without a name the screen shows the user name.
pub fn checked_user(new: NewUser) -> Result(NewUser, Refusal) {
  let NewUser(user_name:, external_id:, name:, active:) = new
  let external_id = present(external_id)
  use <- bool.guard(!fits(user_name), Error(Invalid("userName")))
  use <- bool.guard(!optional_fits(external_id), Error(Invalid("externalId")))
  let name = case string.trim(name) {
    "" -> user_name
    name -> string.slice(name, 0, text_limit)
  }
  use <- bool.guard(!clean(name), Error(Invalid("displayName")))
  Ok(NewUser(user_name:, external_id:, name:, active:))
}

/// A directory update preserves what is already known about sign-in unless a
/// new subject is supplied. It does not change who shut the person out.
pub fn user_to_save(
  id: String,
  user: NewUser,
  subject: Option(String),
  previous: Option(User),
) -> User {
  let #(known_subject, shut) = case previous {
    Some(old) -> #(old.subject, old.shut)
    None -> #(None, False)
  }
  User(
    id:,
    user_name: user.user_name,
    external_id: user.external_id,
    subject: option.or(subject, known_subject),
    name: user.name,
    active: user.active,
    shut:,
  )
}

pub fn checked_group(new: NewGroup) -> Result(NewGroup, Refusal) {
  let NewGroup(name:, external_id:, members:) = new
  let external_id = present(external_id)
  use <- bool.guard(!fits(name), Error(Invalid("displayName")))
  use <- bool.guard(!optional_fits(external_id), Error(Invalid("externalId")))
  Ok(NewGroup(name:, external_id:, members: list.unique(members)))
}

/// Who came to a group and who went.
pub type Difference {
  Difference(joined: List(String), left: List(String))
}

pub fn difference(before: List(String), after: List(String)) -> Difference {
  let #(old, new) = #(set.from_list(before), set.from_list(after))
  Difference(
    joined: list.filter(after, fn(id) { !set.contains(old, id) }),
    left: list.filter(before, fn(id) { !set.contains(new, id) }),
  )
}

fn present(value: Option(String)) -> Option(String) {
  case value {
    Some("") -> None
    _ -> value
  }
}

fn optional_fits(value: Option(String)) -> Bool {
  case value {
    Some(value) -> fits(value)
    None -> True
  }
}

fn fits(value: String) -> Bool {
  string.trim(value) != "" && string.length(value) <= text_limit && clean(value)
}

/// PostgreSQL cannot store the zero character.
fn clean(value: String) -> Bool {
  !string.contains(value, "\u{0000}")
}
