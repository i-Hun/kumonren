//// What this module needs from outside. Every write belongs to the transaction
//// of the caller, which also changes what the person may do.

import directory/domain.{type Group, type User}
import gleam/option.{type Option}

pub type StoreError {
  StoreUnavailable
  StoreDefect(detail: String)
}

/// A user that the directory has, or had.
pub type Found {
  Found(user: User, removed: Bool)
}

/// An empty value asks for nothing.
pub type Search {
  Search(id: String, name: String, external_id: String)
}

pub type Store {
  Store(
    /// Until the transaction ends, nobody else changes the copy.
    lock: fn() -> Result(Nil, StoreError),
    users: fn(Search) -> Result(List(User), StoreError),
    by_lookup: fn(String) -> Result(Option(Found), StoreError),
    /// The user and what the directory knows them by.
    save_user: fn(User, String) -> Result(Nil, StoreError),
    /// Marks the user as removed and takes them out of every group.
    remove_user: fn(String) -> Result(Nil, StoreError),
    set_shut: fn(String, Bool) -> Result(Nil, StoreError),
    /// The lookup value and the subject. When this is new, the subject that it
    /// replaces, empty for none.
    learn_subject: fn(String, String) -> Result(Option(String), StoreError),
    groups: fn(Search) -> Result(List(Group), StoreError),
    /// Replaces the group and its members.
    save_group: fn(Group) -> Result(Nil, StoreError),
    remove_group: fn(String) -> Result(Nil, StoreError),
    group_names: fn(String) -> Result(List(String), StoreError),
  )
}
