//// What the pass of Mattermost writes to the log: never the text of a person.

import gleam/result
import gleam/string
import wisp

/// Why something is left for a later pass.
pub type Postponed {
  /// A step failed. The reason is in the log.
  StepFailed(step: String)
  /// The database did not answer whether a decision was stored.
  NoAnswer
  /// It waits for something that is not a failure, so the log says nothing.
  Waiting
}

/// Logs a failure. The caller tries again at a later pass.
pub fn failed(found: Result(a, e), what: String) -> Result(a, Postponed) {
  use error <- result.map_error(found)
  warn(what, string.inspect(error))
  StepFailed(step: what)
}

/// Logs that something is not there. The caller tries again at a later pass.
pub fn missing(what: String) -> Result(a, Postponed) {
  warn(what, "\"missing\"")
  Error(StepFailed(step: what))
}

fn warn(what: String, reason: String) -> Nil {
  wisp.log_warning("mattermost: " <> what <> ": " <> reason)
}
