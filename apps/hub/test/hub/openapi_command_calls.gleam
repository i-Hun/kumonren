//// The calls of undo, retry and compact: success and each error, for the
//// personal agent and for a team.

import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_calls
import hub/support
import rights
import sessions

/// `root` is the path before the name of a conversation that the person may
/// use, `foreign` of one that they may not. `broken` fails the rights check.
pub fn command_calls(
  of: Operation,
  context: Context,
  root: String,
  foreign: String,
  broken: fn(rights.Refusal) -> Context,
) -> Nil {
  let assert Ok(name) = list.last(string.split(of.path, "/"))
  let request = fn(path) { openapi_calls.post(path <> "/" <> name, "k", []) }
  let try = fn(context, status, path) {
    openapi_calls.expect(context, of, status, request(path))
  }
  let session = support.fresh("s")
  let text = support.fresh("question")
  let assert #(202, _) =
    support.send(
      context,
      openapi_calls.post(root <> session <> "/messages", "r-1", [
        #("text", json.string(text)),
      ]),
    )
  let running = try(context, 409, root <> session)
  let #(_, claimed) = support.claim_until(context, text, 1000)
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(
      context.turns,
      turn_id: support.text_of(claimed, "turn_id"),
      claim_number: 1,
      answer: "{}",
      private_draft: "",
    )
  let done = case name {
    "undo" -> 200
    _ -> 202
  }
  let at = root <> session
  openapi_calls.covered(of, [
    running,
    try(context, done, at),
    openapi_calls.expect(
      context,
      of,
      401,
      openapi_calls.without_token(request(at)),
    ),
    openapi_calls.expect(
      context,
      of,
      403,
      api_session_support.without_form_key(context, request(at)),
    ),
    try(context, 404, foreign),
    try(context, 422, root <> "a.b"),
    try(broken(rights.Failed("synthetic")), 500, at),
    try(broken(rights.TryAgain), 503, at),
  ])
}
