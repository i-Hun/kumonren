//// The entries that the hub writes into the action log for its own decisions.
//// No value of a request goes into one: targets are fixed codes or ids that
//// the hub made.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/option.{type Option, None}
import gleam/string
import hub/context.{type Context}
import hub/reply
import people
import read_log
import storage
import wisp.{type Request, type Response}

/// An entry without facts.
pub fn action(
  actor: audit.Actor,
  on_behalf_of: Option(String),
  name: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  audit.Action(
    actor:,
    on_behalf_of:,
    name:,
    target:,
    outcome:,
    facts: dict.new(),
  )
}

/// Writes an entry that must not change what happens: a refusal stands, and
/// what was done is done. A failure goes to the log.
pub fn keep(context: Context, entry: audit.Action) -> Nil {
  case context.record(entry) {
    Ok(Nil) -> Nil
    Error(failure) ->
      wisp.log_error(
        "action not recorded: " <> entry.name <> ": " <> string.inspect(failure),
      )
  }
}

/// The local user names their sessions, so the name is their text and only its
/// digest is kept. The id of a session of anybody else the hub made.
pub fn session_target(owner: String, session_id: String) -> String {
  case owner == people.local_user.id {
    True -> {
      let digest =
        crypto.hash(crypto.Sha256, bit_array.from_string(session_id))
        |> bit_array.base16_encode
      "session/sha256:" <> string.lowercase(digest)
    }
    False -> "session/" <> session_id
  }
}

/// A refusal of whoever showed no working token, key, session or form key.
/// Anybody can send such requests without end, so one entry stands for a name, a
/// target and an hour of this hub: it says that somebody was refused, not how
/// often.
pub fn refused(context: Context, name: String, target: String) -> Nil {
  let facts = [#("hub", context.instance)]
  let entry = action(audit.Anonymous, None, name, target, audit.Denied)
  case read_log.refused(context.database, name, target, facts) {
    Ok(True) -> Nil
    Ok(False)
    | Error(storage.Unavailable)
    | Error(storage.Constraint(..))
    | Error(storage.Defect(..)) ->
      keep(
        context,
        audit.Action(
          ..entry,
          facts: dict.from_list([#("hub", audit.Code(context.instance))]),
        ),
      )
  }
}

/// `reply.has_token`, with the refusal recorded under a fixed target.
pub fn require_token(
  context: Context,
  request: Request,
  token: String,
  target: String,
  next: fn() -> Response,
) -> Response {
  require(context, reply.has_token(request, token), target, next)
}

/// Whoever came without a key that opens `target` is refused.
pub fn require(
  context: Context,
  opens: Bool,
  target: String,
  next: fn() -> Response,
) -> Response {
  case opens {
    True -> next()
    False -> {
      refused(context, "token.refused", target)
      reply.problem("unauthorized", 401)
    }
  }
}
