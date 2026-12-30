//// The result of an attempt and the evidence for accepting it.

import gleam/option.{type Option}

/// The stored result and, for a team turn, its public answer.
pub type Submission {
  Submission(result: String, reply: Option(Reply))
}

pub type Reply {
  Reply(
    origin: Int,
    session_id: String,
    turn_id: String,
    starter: String,
    text: String,
  )
}

/// The exact submission and automated opening answers checked by the hub.
pub type ReviewProof {
  ReviewProof(
    body: String,
    submission: String,
    verification: Option(String),
    review: Option(String),
  )
}
