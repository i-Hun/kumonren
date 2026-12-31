//// Shared types for the database of the chat bot.

import gleam/option.{type Option}

/// Why the store did not do a step.
pub type Failure {
  /// Not executed, or the outcome is unknown.
  Unavailable
  Defect(detail: String)
}

/// A post that became a message of a session, and the card shown for it last.
pub type Message {
  Message(
    post_id: String,
    channel_id: String,
    user_id: String,
    person_id: String,
    session_id: String,
    sequence: Int,
    card: Option(Card),
  )
}

/// Why the posts of a channel wait.
pub type Reason {
  /// Their person has to sign in once.
  SignIn
  /// Nobody could say whether their person may start work.
  NoAnswer
}

/// `seen_ms` is the last post of the channel when it was read.
pub type Hold {
  Hold(reason: Reason, seen_ms: Int)
}

/// Whether a channel waited for this reason already.
pub type Wait {
  Begun
  Going
}

/// What became of a call that lets a channel wait.
pub type Held {
  Held(
    wait: Wait,
    /// How long it has waited for it.
    seconds: Int,
  )
}

/// The question that a card shows, and the digest of the action it asks for.
pub type Card {
  Card(approval_id: String, action_digest: String)
}

/// The database, and the chat whose rows are meant: the ids of one mean nothing
/// on another.
pub type Store(connection) {
  Store(database: connection, surface: String)
}
