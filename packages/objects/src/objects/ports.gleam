//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}

/// Why a step was not done.
pub type Failure {
  /// Not done, or the outcome is unknown. Safe to try again.
  Unavailable
  /// A defect or a wrong setting. Trying again will not help.
  Defect(detail: String)
}

/// Where the objects are.
pub type Bucket {
  Bucket(
    put: fn(String, BitArray) -> Result(Nil, Failure),
    /// `None` when there is no such object.
    get: fn(String) -> Result(Option(BitArray), Failure),
    /// `Ok` also when there was none.
    delete: fn(String) -> Result(Nil, Failure),
    /// Up to a thousand names after this one, in the order of the alphabet. An
    /// empty list only when there are none.
    list: fn(String) -> Result(List(String), Failure),
    /// Whether the key may do all of that. It answers soon.
    check: fn() -> Result(Nil, Failure),
    /// The bucket before this one, while objects may still be only there.
    earlier: Option(Bucket),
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
