//// HTTP surface of the hub: which request goes where.

import gleam/http
import gleam/http/response
import gleam/option.{None, Some}
import hub/access
import hub/approval_api
import hub/context.{type Context}
import hub/engine_api
import hub/history_api
import hub/reply
import hub/sandbox_operations
import hub/send
import hub/session_api
import hub/sign_in
import hub/tasks_api
import hub/turn_end
import hub/ui
import identity
import people.{type Person}
import sessions
import wisp.{type Request, type Response}

/// Bytes of a request of the user.
const body_limit = 200_000

/// Bytes of a request of the engine: messages with documents, or an answer.
const engine_body_limit = 1_000_000

/// Bytes of a list of events: the results of several calls at once.
const events_body_limit = 8_000_000

pub fn handle(request: Request, context: Context) -> Response {
  use <- wisp.log_request(request)
  use <- wisp.rescue_crashes
  let request = wisp.set_max_body_size(request, body_limit)
  case wisp.path_segments(request) {
    []
    | ["login"]
    | ["login", "company"]
    | ["auth", "callback"]
    | ["logout"]
    | ["ask"]
    | ["style.css"]
    | ["mattermost"]
    | ["teams"]
    | ["teams", _]
    | ["session", _]
    | ["session", _, "turns", _, "stop"]
    | ["session", _, "turns", _, "approvals", _] -> ui.handle(request, context)
    ["healthz"] -> wisp.ok()
    // Public keys are no secret: a gateway checks turn tokens with them. It
    // asks again every minute, or a new key would stay unknown for longer.
    [".well-known", "jwks.json"] -> {
      use <- wisp.require_method(request, http.Get)
      wisp.json_response(identity.public_keys(context.turn_key), 200)
      |> response.set_header("cache-control", "max-age=60")
    }
    ["api", "v1", "board"] -> {
      use person <- sign_in.require_token(request, context)
      use <- wisp.require_method(request, http.Get)
      tasks_api.board(context, person.id)
    }
    ["api", "v1", "sessions", name, ..rest] ->
      conversation(request, context, Personal, name, rest)
    ["api", "v1", "teams", team, "sessions", name, ..rest] ->
      conversation(request, context, Team(team), name, rest)
    ["internal", "v1", "sandbox-operations", path]
      if path == "admit" || path == "finish"
    -> sandbox_operations.handle(request, context, path)
    ["internal", "v1", "turns", "claim"] -> {
      use <- reply.require_token(request, context.engine_token)
      use <- wisp.require_method(request, http.Post)
      engine_api.claim(request, context)
    }
    ["internal", "v1", "turns", turn_id, action] -> {
      use <- wisp.require_method(request, http.Post)
      let limit = case action {
        "events" -> events_body_limit
        _ -> engine_body_limit
      }
      let request = wisp.set_max_body_size(request, limit)
      case action {
        "model-calls" -> engine_api.model_call(request, context, turn_id)
        "tool-calls" -> engine_api.tool_call(request, context, turn_id)
        "events" -> history_api.record(request, context, turn_id)
        "tasks" -> tasks_api.call(request, context, turn_id)
        "steering" -> history_api.steering(request, context, turn_id)
        "history" -> history_api.read(request, context, turn_id)
        "context" -> history_api.prepare(request, context, turn_id)
        "list-results" -> history_api.list_results(request, context, turn_id)
        "read-result" -> history_api.read_result(request, context, turn_id)
        "edit-result" -> history_api.edit_result(request, context, turn_id)
        "renew" -> engine_api.renew(request, context, turn_id)
        "release" -> engine_api.release(request, context, turn_id)
        "send" -> send.handle(request, context, turn_id)
        "wait" -> send.wait(request, context, turn_id)
        "finish" -> turn_end.finish(request, context, turn_id)
        "fail" -> turn_end.fail(request, context, turn_id)
        "stopped" -> turn_end.stopped(request, context, turn_id)
        _ -> wisp.not_found()
      }
    }
    _ -> wisp.not_found()
  }
}

/// Whose agent a conversation is with.
type Agent {
  Personal
  Team(name: String)
}

/// The routes of one conversation, the same for both agents.
fn conversation(
  request: Request,
  context: Context,
  agent: Agent,
  name: String,
  rest: List(String),
) -> Response {
  case rest {
    ["messages"] -> {
      use person <- sign_in.require_token(request, context)
      use <- wisp.require_method(request, http.Post)
      message(request, context, agent, person, name)
    }
    [] -> {
      use person <- sign_in.require_token(request, context)
      use <- wisp.require_method(request, http.Get)
      use session_id <- found(context, agent, person, name)
      session_api.read_session(context, session_id, name)
    }
    ["turns", turn_id, "stop"] -> {
      use person <- sign_in.require_token(request, context)
      use <- wisp.require_method(request, http.Post)
      use session_id <- found(context, agent, person, name)
      session_api.stop_turn(context, session_id, turn_id)
    }
    ["turns", turn_id, "approvals", id] -> {
      use person <- sign_in.require_token(request, context)
      use <- wisp.require_method(request, http.Post)
      use session_id <- found(context, agent, person, name)
      approval_api.answer(
        request,
        context,
        approval_api.Answer(person.id, session_id, turn_id, id),
      )
    }
    _ -> wisp.not_found()
  }
}

fn found(
  context: Context,
  agent: Agent,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  case agent {
    Personal -> access.require_conversation(context, person, name, next)
    Team(team) ->
      access.require_team_conversation(context, person, team, name, next)
  }
}

/// A turn of a team gets a sandbox of its own, so without sandboxes its
/// message is refused before anything is stored.
fn message(
  request: Request,
  context: Context,
  agent: Agent,
  person: Person,
  name: String,
) -> Response {
  let accept = fn(sandbox_name) {
    session_api.accept_message(request, context, _, sandbox_name)
  }
  case agent {
    Personal ->
      access.open_conversation(context, person, name, accept(person.id))
    Team(team) -> {
      use <- access.require_member(context, person, team)
      case access.sandbox(context) {
        None -> reply.problem("no_sandbox", 409)
        Some(_) ->
          access.open_team_conversation(
            context,
            person,
            team,
            name,
            accept(sessions.per_turn_sandbox),
          )
      }
    }
  }
}
