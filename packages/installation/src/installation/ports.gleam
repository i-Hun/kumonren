//// What this module needs from the outside: the vault and the database.

import installation/domain.{type Row}

/// The vault. `seal` and `open` get the name of the setting, to which a sealed
/// value is bound.
/// The vault refused. Why is not told: it could hold the value.
pub type SealFailure {
  Unsealable
}

pub type Seals {
  Seals(
    seal: fn(String, String) -> Result(String, SealFailure),
    open: fn(String, String) -> Result(String, SealFailure),
  )
}

pub type StoreError {
  Unavailable
  Changed
  Broken(detail: String)
}

/// `write` drops the replaced names that get no row, stores the rows and counts
/// the save, all at once. It gives the new revision.
pub type Store {
  Store(write: fn(List(String), List(Row)) -> Result(Int, StoreError))
}

/// `revision` gives the revision of now and the applied one.
pub type Reader {
  Reader(
    revision: fn() -> Result(#(Int, Int), StoreError),
    rows: fn() -> Result(List(Row), StoreError),
  )
}
