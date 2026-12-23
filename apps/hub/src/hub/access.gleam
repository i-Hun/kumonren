//// May a person use a conversation or a turn. The one place that answers it, for
//// the pages, the API and the event stream. Something that a person may not use
//// looks to them as if it did not exist.
////
//// A person knows a conversation by its name in the address. Everything after
//// the check uses the id that the check gives.

import gleam/bool
import hub/context.{type Context}
import hub/reply
import people.{type Person}
import sessions
import wisp.{type Response}

/// May the person start a conversation at all.
pub fn may_start(_context: Context, person: Person) -> Bool {
  is_local(person)
}

/// For a message: the conversation may be a new one.
pub fn open_conversation(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  require_conversation(context, person, name, next)
}

/// For everything else: the conversation is there already.
pub fn require_conversation(
  _context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use <- bool.lazy_guard(!is_local(person), fn() {
    reply.refuse(sessions.UnknownSession)
  })
  next(name)
}

/// A plain answer, because the event stream has a response type of its own.
pub fn may_read_turn(
  _context: Context,
  person: Person,
  _turn_id: String,
) -> Bool {
  is_local(person)
}

/// Conversations have no owner yet (#56), and all of them belong to the local
/// user. So a person of a company signs in and sees none.
fn is_local(person: Person) -> Bool {
  person.id == people.local_user.id
}
