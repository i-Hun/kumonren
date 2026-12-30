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

/// Root listings use the last managed name as the next starting point.
/// Scoped listings have a server-supplied cursor even if no managed name fits.
pub type Page {
  RootPage(names: List(String))
  ScopedPage(names: List(String), next: Option(String))
}

/// Where the objects are.
pub type Bucket {
  Bucket(
    put: fn(String, BitArray) -> Result(Nil, Failure),
    /// `None` when there is no such object.
    get: fn(String) -> Result(Option(BitArray), Failure),
    /// `Ok` also when there was none.
    delete: fn(String) -> Result(Nil, Failure),
    /// One physical page. An empty cursor starts the listing.
    list: fn(String) -> Result(Page, Failure),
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
