//// What the pass of Mattermost writes to the log: never the text of a person.

import gleam/result
import gleam/string
import wisp

/// Logs a failure. The caller tries again at a later pass.
pub fn failed(found: Result(a, e), what: String) -> Result(a, Nil) {
  result.map_error(found, fn(error) {
    wisp.log_warning("mattermost: " <> what <> ": " <> string.inspect(error))
  })
}
