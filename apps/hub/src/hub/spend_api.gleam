//// What the person spent, for them alone.

import gleam/json
import hub/context.{type Context}
import hub/key_answers
import hub/reply
import people.{type Person}
import usage
import wisp.{type Request, type Response}

/// What counts for the own limit of the person: every model request of their
/// conversations, also of the agent of a team and of their keys.
pub fn mine(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let account = "person/" <> person.id
  case usage.account_spend(context.db, account, context.period) {
    Ok(#(limit, settled, held)) ->
      reply.ok(
        [
          #("limit_micro", json.nullable(limit, json.int)),
          #("settled_micro", json.int(settled)),
          #("held_micro", json.int(held)),
        ],
        200,
      )
    Error(failure) -> key_answers.not_stored(failure)
  }
}
