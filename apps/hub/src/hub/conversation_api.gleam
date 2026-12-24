//// The routes of a conversation, the same for the personal agent and for the
//// agent of a team.

import gleam/option.{None, Some}
import hub/access
import hub/approval_api
import hub/context.{type Context}
import hub/conversation_list_api
import hub/reply
import hub/session_api
import people.{type Person}
import sessions
import wisp.{type Request, type Response}

/// Whose agent a conversation is with.
pub opaque type Agent {
  Personal
  Team(name: String)
}

/// A route of a conversation, the same for both agents. `values` start with the
/// name of the conversation.
pub type Conversation =
  fn(Request, Context, Person, Agent, List(String)) -> Response

pub fn personal(
  serve: Conversation,
) -> fn(Request, Context, Person, List(String)) -> Response {
  fn(request, context, person, values) {
    serve(request, context, person, Personal, values)
  }
}

pub fn of_team(
  serve: Conversation,
) -> fn(Request, Context, Person, List(String)) -> Response {
  fn(request, context, person, values) {
    case values {
      [team, ..values] -> serve(request, context, person, Team(team), values)
      [] -> wisp.not_found()
    }
  }
}

/// A turn of a team gets a sandbox of its own, so without sandboxes its
/// message is refused before anything is stored.
pub fn send_message(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  let accept = fn(sandbox_name) {
    session_api.accept_message(request, context, _, sandbox_name)
  }
  use name <- only(values)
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

fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [value] -> next(value)
    _ -> wisp.not_found()
  }
}

/// The conversation that is there already.
fn found(
  context: Context,
  person: Person,
  agent: Agent,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  case agent {
    Personal -> access.require_conversation(context, person, name, next)
    Team(team) ->
      access.require_team_conversation(context, person, team, name, next)
  }
}

pub fn read_session(
  _request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name] -> {
      use session_id <- found(context, person, agent, name)
      session_api.read_session(context, session_id, name)
    }
    _ -> wisp.not_found()
  }
}

pub fn rename_session(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  conversation_list_api.rename(request, context, person, found(
    context,
    person,
    agent,
    name,
    _,
  ))
}

pub fn remove_session(
  _request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id <- found(context, person, agent, name)
  conversation_list_api.remove(context, person, session_id)
}

pub fn stop_turn(
  _request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id] -> {
      use session_id <- found(context, person, agent, name)
      session_api.stop_turn(context, session_id, turn_id)
    }
    _ -> wisp.not_found()
  }
}

pub fn answer_card(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id, id] -> {
      use session_id <- found(context, person, agent, name)
      approval_api.answer(
        request,
        context,
        approval_api.Answer(person.id, session_id, turn_id, id),
      )
    }
    _ -> wisp.not_found()
  }
}
