//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}

pub type Failure {
  /// Not done, or the outcome is unknown. Safe to try again.
  Unavailable
  /// A defect or a wrong setting. Trying again will not help.
  Defect(detail: String)
}

pub type Bucket {
  Bucket(
    put: fn(String, BitArray) -> Result(Nil, Failure),
    /// `None` when there is no such object.
    get: fn(String) -> Result(Option(BitArray), Failure),
    /// `Ok` also when there was none.
    delete: fn(String) -> Result(Nil, Failure),
    /// The names of some objects. An empty list only when there are none.
    list: fn() -> Result(List(String), Failure),
    /// Whether it takes, gives and deletes objects.
    check: fn() -> Result(Nil, Failure),
    /// Work for later that needs no name. Returns how many objects it moved.
    tidy: fn() -> Result(Int, Failure),
  )
}

/// The strays that are due.
pub type Strays {
  Strays(
    /// Names some of them. From now on no record can take these.
    doom: fn() -> Result(List(String), Failure),
    forget: fn(String) -> Result(Nil, Failure),
  )
}
