//// Slice: an exchange that another platform had, a message and its answer. It
//// gets a turn that is done, so that no engine ever works on it.

import gleam/time/timestamp.{type Timestamp}
import sessions/domain

/// How the request key and the turn id of an imported message begin.
pub const prefix = "import-"

pub type Command {
  Command(
    session_id: String,
    /// Names the message among all of an installation.
    id: String,
    text: String,
    answer: String,
    sandbox_name: String,
    /// When the other platform got the message.
    at: Timestamp,
  )
}

/// The rules of an answer are those of a turn that runs here. The rules of the
/// message are checked where it is accepted.
pub fn validate(command: Command) -> Result(domain.Complete, domain.Invalid) {
  domain.complete(
    turn_id: prefix <> command.id,
    claim_number: 1,
    answer: command.answer,
    private_draft: "",
  )
}
