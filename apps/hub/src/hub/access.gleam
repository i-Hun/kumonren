//// May a person use a conversation or a turn. The one place that answers it, for
//// the pages, the API and the event stream. Something that a person may not use
//// looks to them as if it did not exist.

import gleam/bool
import hub/context.{type Context}
import hub/reply
import people.{type Person}
import sessions
import wisp.{type Response}

pub type Target {
  /// Also a new conversation, which has no row yet.
  Conversation(session_id: String)
  Turn(turn_id: String)
}

/// Conversations have no owner yet (#56), and all of them belong to the local
/// user. So a person of a company signs in and sees none.
pub fn allows(_context: Context, person: Person, _target: Target) -> Bool {
  person.id == people.local_user.id
}

pub fn require_conversation(
  context: Context,
  person: Person,
  session_id: String,
  next: fn() -> Response,
) -> Response {
  let allows = allows(context, person, Conversation(session_id))
  use <- bool.lazy_guard(!allows, fn() { reply.refuse(sessions.UnknownSession) })
  next()
}
