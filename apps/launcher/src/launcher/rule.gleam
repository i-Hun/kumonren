//// What a gate asks and tells about the ways out of sandboxes.

/// Which way a host is for a sandbox now.
pub type Way {
  Closed
  Public
  /// The operator names the host as one that may have a private address.
  Private
}

/// What became of a request.
pub type Outcome {
  Refused
  /// Its tunnel was opened.
  Passed
  /// Its host is allowed and was not reached.
  Missed
}

/// No sandbox has this address, or nobody can tell which.
pub type Stranger {
  UnknownCaller
}

pub type Rules {
  Rules(
    /// The sandbox that has this address.
    caller: fn(String) -> Result(String, Stranger),
    /// The way of this sandbox to this host.
    way: fn(String, String) -> Way,
    /// Hears the sandbox and the host, or why its request was not read.
    told: fn(Outcome, String, String) -> Nil,
  )
}
