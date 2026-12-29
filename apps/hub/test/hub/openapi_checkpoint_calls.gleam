//// The calls of the checkpoints: success and each error, for the personal
//// agent and for a team.

import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/checkpoint_test
import hub/company_people
import hub/context.{type Context, Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import rights
import wisp.{type Request}

/// A conversation with a team, one that the person may not use and a name that
/// is none.
pub type Team {
  Team(
    at: String,
    foreign: String,
    invalid: String,
    broken: fn(rights.Refusal) -> Context,
  )
}

pub fn own(of: Operation) -> Nil {
  use box <- checkpoint_test.with_box("running")
  let context = box.context
  let #(session, turn) = checkpoint_test.conversation(box, support.fresh("q"))
  let stranger = company_people.someone(context.database, "Stranger")
  let assert Ok(theirs) =
    context.conversations.open(stranger.id, "theirs", support.fresh("s"))
  let root = "/api/v1/sessions/"
  let at = fn(name) { request(of, root <> name, turn) }
  let bare = Context(..context, sandbox: None, launcher_token: None)
  let change = refused(of, context, at(session))
  statuses(
    of,
    context,
    at(session),
    list.append(change, [
      #(200, context, at(session)),
      #(404, context, at(theirs)),
      #(409, bare, at(session)),
      #(422, context, at("a.b")),
      #(
        500,
        broken.owner_fails(context, rights.Failed("synthetic")),
        at(session),
      ),
      #(503, broken.owner_fails(context, rights.TryAgain), at(session)),
    ]),
  )
}

/// A team has no checkpoints: an empty list, and no one to read or restore.
pub fn team(of: Operation, context: Context, team: Team) -> Nil {
  let at = fn(path) { request(of, path, "unknown") }
  let found = case string.ends_with(of.path, "/checkpoints") {
    True -> 200
    False -> 404
  }
  let answers = [
    #(404, context, at(team.foreign)),
    #(422, context, at(team.invalid)),
    #(500, team.broken(rights.Failed("synthetic")), at(team.at)),
    #(503, team.broken(rights.TryAgain), at(team.at)),
  ]
  let found = #(found, context, at(team.at))
  let change = refused(of, context, at(team.at))
  statuses(of, context, at(team.at), [found, ..list.append(change, answers)])
}

/// The request of this operation about the conversation at `path`.
fn request(of: Operation, path: String, id: String) -> Request {
  let path = path <> "/checkpoints"
  case of.method, string.ends_with(of.path, "/checkpoints") {
    Get, True -> openapi_calls.get(path)
    Get, False -> openapi_calls.get(path <> "/" <> id)
    _, _ -> openapi_calls.post(path <> "/" <> id <> "/restore", "k", [])
  }
}

/// A change is refused without the form key.
fn refused(
  of: Operation,
  context: Context,
  request: Request,
) -> List(#(Int, Context, Request)) {
  case of.method {
    Post -> [
      #(403, context, api_session_support.without_form_key(context, request)),
    ]
    _ -> []
  }
}

fn statuses(
  of: Operation,
  context: Context,
  allowed: Request,
  calls: List(#(Int, Context, Request)),
) -> Nil {
  let unsigned = openapi_calls.without_token(allowed)
  let answers =
    list.map([#(401, context, unsigned), ..calls], fn(call) {
      openapi_calls.expect(call.1, of, call.0, call.2)
    })
  openapi_calls.covered(of, answers)
}
