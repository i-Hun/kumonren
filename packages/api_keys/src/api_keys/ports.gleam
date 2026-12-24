//// What the slices need from the database.

import api_keys/domain.{type Key, type Owner}
import gleam/option.{type Option}

pub type StoreError {
  Refused(domain.Refusal)
  /// The outcome is unknown.
  StoreUnavailable
  StoreDefect(detail: String)
}

pub type New {
  New(
    id: String,
    digest: BitArray,
    owner: Owner,
    name: String,
    access: domain.Access,
    created_by: String,
    days: Int,
  )
}

pub type Store {
  Store(
    insert: fn(New) -> Result(Key, StoreError),
    find_by_digest: fn(BitArray) -> Result(Option(Key), StoreError),
    find: fn(String) -> Result(Option(Key), StoreError),
    /// `None`: the keys of everybody.
    list: fn(Option(Owner)) -> Result(List(Key), StoreError),
    /// Ends a key; the second argument is who does it.
    revoke: fn(String, String) -> Result(Nil, StoreError),
    revoke_all: fn(Option(Owner), String) -> Result(Int, StoreError),
    /// Counts a request of an owner: how many the current minute has now, and
    /// the seconds that it still lasts.
    count: fn(Owner) -> Result(#(Int, Int), StoreError),
  )
}
