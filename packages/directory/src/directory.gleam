//// Public entry of the module. Other packages import only this file.
////
//// The copy of a company directory: who it names, whether they still work for
//// the company and in which groups they are. The directory sends it (SCIM). This
//// module keeps the copy; it shuts nobody out and gives no role. The caller does
//// that in the same transaction.
////
//// A removed person is kept, so that the same person named again has the same
//// id.

import directory/domain
import directory/save_group/handler as save_group
import directory/save_user/handler as save_user
import directory/store as adapter
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import pog.{type Connection}

/// The copy as seen in the caller's open PostgreSQL transaction.
pub opaque type Store {
  Store(transaction: Connection)
}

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

/// An empty value asks for nothing.
pub type Search {
  Search(id: String, name: String, external_id: String)
}

/// Why nothing was done.
pub type Refusal {
  /// The field is named as in SCIM.
  Invalid(field: String)
  Taken(field: String)
  NotFound
  /// The database gave no answer. The same call may be sent again.
  TryAgain
  Failed(detail: String)
}

pub const everything = Search(id: "", name: "", external_id: "")

/// The copy in the database of the hub, inside the open transaction of the
/// caller. After an `Error` the caller rolls back.
pub fn postgres(transaction: Connection) -> Store {
  Store(transaction:)
}

/// Until the transaction ends nobody else changes the copy. Call it first.
pub fn lock(store: Store) -> Result(Nil, Refusal) {
  adapter.lock(store.transaction) |> result.map_error(database_refused)
}

/// What the directory and the sign-in provider know a new person by.
pub fn lookup(user: NewUser) -> String {
  domain.lookup(to_new_user(user))
}

pub fn users(store: Store, search: Search) -> Result(List(User), Refusal) {
  adapter.users(store.transaction, to_search(search))
  |> result.map(list.map(_, user_of))
  |> result.map_error(database_refused)
}

/// A part of a list: so many after the ones that are skipped.
pub type Page {
  Page(skip: Int, take: Int)
}

/// One page, and how many there are on all pages.
pub fn list_users(
  store: Store,
  search: Search,
  page: Page,
) -> Result(#(List(User), Int), Refusal) {
  let search = to_search(search)
  {
    use found <- result.try(adapter.page_of_users(
      store.transaction,
      search,
      to_page(page),
    ))
    use total <- result.map(adapter.count_users(store.transaction, search))
    #(list.map(found, user_of), total)
  }
  |> result.map_error(database_refused)
}

/// Those of them that the directory has now.
pub fn users_of(
  store: Store,
  ids ids: List(String),
) -> Result(List(User), Refusal) {
  adapter.users_of(store.transaction, ids)
  |> result.map(list.map(_, user_of))
  |> result.map_error(database_refused)
}

/// The one of those that the directory has now who signs in as `subject`.
pub fn signing_in(
  store: Store,
  subject subject: String,
) -> Result(Option(User), Refusal) {
  adapter.by_subject(store.transaction, subject)
  |> result.map(option.map(_, user_of))
  |> result.map_error(database_refused)
}

pub fn user(store: Store, id id: String) -> Result(User, Refusal) {
  use found <- result.try(users(store, Search(..everything, id:)))
  case found {
    [user] if id != "" -> Ok(user)
    _ -> Error(NotFound)
  }
}

/// A person who was removed comes back with their id.
pub fn create_user(
  store: Store,
  user: NewUser,
  subject subject: Option(String),
) -> Result(User, Refusal) {
  save(store, save_user.Create(new_id()), user, subject)
}

pub fn replace_user(
  store: Store,
  id id: String,
  user user: NewUser,
  subject subject: Option(String),
) -> Result(User, Refusal) {
  save(store, save_user.Replace(id), user, subject)
}

/// The person leaves every group. The answer is what they were, no longer
/// active.
pub fn remove_user(store: Store, id id: String) -> Result(User, Refusal) {
  use found <- result.try(user(store, id))
  adapter.remove_user(store.transaction, id)
  |> result.replace(User(..found, active: False))
  |> result.map_error(database_refused)
}

/// Whether the directory is the one that shut this person out.
pub fn set_shut(
  store: Store,
  id id: String,
  shut shut: Bool,
) -> Result(Nil, Refusal) {
  adapter.set_shut(store.transaction, id, shut)
  |> result.map_error(database_refused)
}

/// What a sign-in told the directory that it did not know yet.
pub type Learnt {
  /// `before` is who the directory meant until now, when it meant somebody.
  Learnt(user: User, before: option.Option(String))
}

/// Whether `learn_subject` would learn something. It waits for nobody.
pub fn is_news(
  store: Store,
  lookup lookup: String,
  subject subject: String,
) -> Result(Bool, Refusal) {
  use known <- result.try(
    adapter.by_lookup(store.transaction, lookup)
    |> result.map_error(database_refused),
  )
  case known {
    option.Some(found) -> Ok(found.user.subject != option.Some(subject))
    // The subject leaves whoever had it until now.
    option.None -> signing_in(store, subject:) |> result.map(option.is_some)
  }
}

/// The provider says that the person whom the directory knows by `lookup` is
/// `subject`. The answer is that person when this is news, also one who was
/// removed: they are not active.
pub fn learn_subject(
  store: Store,
  lookup lookup: String,
  subject subject: String,
) -> Result(Option(Learnt), Refusal) {
  use learnt <- result.try(
    adapter.learn_subject(store.transaction, lookup, subject)
    |> result.map_error(database_refused),
  )
  case learnt {
    option.Some(before) -> {
      let before = case before {
        "" -> option.None
        subject -> option.Some(subject)
      }
      adapter.by_lookup(store.transaction, lookup)
      |> result.map(
        option.map(_, fn(found) { Learnt(user_of(found.user), before) }),
      )
      |> result.map_error(database_refused)
    }
    option.None -> Ok(option.None)
  }
}

/// For each group that one of these people is in, their id and its name.
pub fn group_names(
  store: Store,
  ids ids: List(String),
) -> Result(List(#(String, String)), Refusal) {
  adapter.group_names(store.transaction, ids)
  |> result.map_error(database_refused)
}

pub fn groups(store: Store, search: Search) -> Result(List(Group), Refusal) {
  adapter.groups(store.transaction, to_search(search))
  |> result.map(list.map(_, group_of))
  |> result.map_error(database_refused)
}

/// As `list_users`. Without `members` every group looks empty.
pub fn list_groups(
  store: Store,
  search: Search,
  page: Page,
  members members: Bool,
) -> Result(#(List(Group), Int), Refusal) {
  let search = to_search(search)
  {
    use found <- result.try(adapter.page_of_groups(
      store.transaction,
      search,
      to_page(page),
      members:,
    ))
    use total <- result.map(adapter.count_groups(store.transaction, search))
    #(list.map(found, group_of), total)
  }
  |> result.map_error(database_refused)
}

/// Who came to the group and who went.
pub const difference = domain.difference

pub fn group(store: Store, id id: String) -> Result(Group, Refusal) {
  use found <- result.try(groups(store, Search(..everything, id:)))
  case found {
    [group] if id != "" -> Ok(group)
    _ -> Error(NotFound)
  }
}

pub fn create_group(store: Store, group: NewGroup) -> Result(Group, Refusal) {
  keep(store, save_group.Create(new_id()), group)
}

pub fn replace_group(
  store: Store,
  id id: String,
  group group: NewGroup,
) -> Result(Group, Refusal) {
  keep(store, save_group.Replace(id), group)
}

/// The answer is the group that is gone.
pub fn remove_group(store: Store, id id: String) -> Result(Group, Refusal) {
  use found <- result.try(group(store, id))
  adapter.remove_group(store.transaction, id)
  |> result.replace(found)
  |> result.map_error(database_refused)
}

fn save(
  store: Store,
  change: save_user.Change,
  user: NewUser,
  subject: Option(String),
) -> Result(User, Refusal) {
  save_user.Command(change:, user: to_new_user(user), subject:)
  |> save_user.handle(store.transaction, _)
  |> result.map(user_of)
  |> result.map_error(fn(error) {
    case error {
      save_user.Refused(refusal) -> refused(refusal)
      save_user.Database(error) -> database_refused(error)
    }
  })
}

fn keep(
  store: Store,
  change: save_group.Change,
  group: NewGroup,
) -> Result(Group, Refusal) {
  let NewGroup(name:, external_id:, members:) = group
  let group = domain.NewGroup(name:, external_id:, members:)
  save_group.handle(store.transaction, save_group.Command(change:, group:))
  |> result.map(group_of)
  |> result.map_error(fn(error) {
    case error {
      save_group.Refused(refusal) -> refused(refusal)
      save_group.Database(error) -> database_refused(error)
    }
  })
}

fn to_new_user(user: NewUser) -> domain.NewUser {
  let NewUser(user_name:, external_id:, name:, active:) = user
  domain.NewUser(user_name:, external_id:, name:, active:)
}

fn user_of(user: domain.User) -> User {
  let domain.User(
    id:,
    user_name:,
    external_id:,
    subject:,
    name:,
    active:,
    shut:,
  ) = user
  User(id:, user_name:, external_id:, subject:, name:, active:, shut:)
}

fn group_of(group: domain.Group) -> Group {
  let domain.Group(id:, name:, external_id:, members:) = group
  Group(id:, name:, external_id:, members:)
}

fn to_page(page: Page) -> adapter.Page {
  let Page(skip:, take:) = page
  adapter.Page(skip:, take:)
}

fn to_search(search: Search) -> adapter.Search {
  let Search(id:, name:, external_id:) = search
  adapter.Search(id:, name:, external_id:)
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.Taken(field:) -> Taken(field:)
    domain.NotFound -> NotFound
  }
}

fn database_refused(error: adapter.Failure) -> Refusal {
  case error {
    adapter.Unavailable -> TryAgain
    adapter.Defect(detail:) -> Failed(detail:)
  }
}

fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}
