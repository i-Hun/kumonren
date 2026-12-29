//// What a browser tool needs from outside.

import gleam/option.{type Option}

pub type BoxError {
  /// The script may or may not have run, or its answer is not whole.
  OutcomeUnknown
}

pub type LoginError {
  LoginUnavailable
}

pub type Ports {
  Ports(
    /// Runs a shell script in the browser sandbox within these seconds and gives
    /// what it printed.
    box: fn(String, Int) -> Result(String, BoxError),
    /// The username and password that the person stored for an origin.
    login: fn(String) -> Result(Option(#(String, String)), LoginError),
  )
}
