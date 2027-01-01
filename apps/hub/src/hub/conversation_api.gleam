//// What a person does in a conversation, the same with their own agent and with
//// the agent of a team.

import api_keys
import gleam/bool
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/api_caller.{type Caller}
import hub/approval_api
import hub/chat_command
import hub/checkpoint_api
import hub/context.{type Context}
import hub/conversation_branch_api
import hub/conversation_list_api
import hub/conversation_queue
import hub/conversation_settings
import hub/erase_api
import hub/file_api
import hub/keyed_private_view
import hub/question_api
import hub/reply
import hub/session_api
import people.{type Person}
import sessions
import wisp.{type Request, type Response}

/// Whose agent a conversation is with.
pub type Agent {
  Personal
  Team(name: String)
}

/// The values start with the name of the conversation.
pub type Operation =
  fn(Request, Context, Person, Agent, List(String)) -> Response

/// What a program with a key may do with an operation, always in
/// a conversation of its key.
pub type Reach {
  /// The agent waits for a word of a person, and a program has none to give.
  PersonOnly
  /// It works with a conversation that is there.
  InPlace
  /// It may open the conversation.
  Opening
}

/// Only the person whose list it is may change it.
pub fn list_changes() -> List(#(Method, List(String), Operation)) {
  [#(Delete, [], of_session(remove_session)), #(Put, ["title"], rename_session)]
}

/// Each with its path below the conversation. Bind the authenticated caller
/// separately from the principal an operation acts for.
pub fn operations() -> List(
  #(Method, List(String), Reach, fn(Caller) -> Operation),
) {
  let card = ["turns", "{turn_id}", "approvals", "{id}"]
  [
    #(Post, ["messages"], Opening, send_message),
    #(Post, ["branch"], PersonOnly, branch),
    #(Get, card, PersonOnly, approval_card(_, review: True)),
    #(Post, card, PersonOnly, approval_card(_, review: False)),
    ..list.map(other_operations(), fn(operation) {
      #(operation.0, operation.1, operation.2, fn(_) { operation.3 })
    })
  ]
}

fn other_operations() -> List(#(Method, List(String), Reach, Operation)) {
  let question = ["turns", "{turn_id}", "questions", "{id}"]
  let file = ["files", "{id}"]
  let checkpoint = ["checkpoints", "{id}"]
  let restore = ["checkpoints", "{id}", "restore"]
  [
    #(Get, [], InPlace, read_session),
    #(Delete, ["content"], PersonOnly, of_session(erase_content)),
    #(
      Delete,
      ["messages", "{sequence}"],
      InPlace,
      of_session(conversation_queue.cancel),
    ),
    #(Put, ["queue"], InPlace, change(conversation_queue.reorder)),
    #(Put, ["settings"], InPlace, change(conversation_settings.change)),
    #(Post, ["turns", "{turn_id}", "stop"], InPlace, stop_turn),
    #(Post, ["undo"], PersonOnly, undo),
    #(Post, ["retry"], PersonOnly, retry),
    #(Post, ["compact"], PersonOnly, of_session(compact)),
    #(Post, question, PersonOnly, answer_question),
    #(Post, ["files"], Opening, upload_file),
    #(Get, ["files"], InPlace, of_session(file_api.index)),
    #(Get, file, InPlace, of_session(file_api.download)),
    #(Delete, file, InPlace, of_session(file_api.remove)),
    #(Get, ["checkpoints"], PersonOnly, of_session(checkpoint_api.index)),
    #(Get, checkpoint, PersonOnly, of_session(checkpoint_api.read)),
    #(Post, restore, PersonOnly, of_session(checkpoint_api.restore)),
  ]
}

fn change(
  serve: fn(Request, Context, Person, String) -> Response,
) -> Operation {
  fn(request, context, person, agent, values) {
    use name <- only(values)
    use session_id <- found(request, context, person, agent, name)
    serve(request, context, person, session_id)
  }
}

fn send_message(caller: Caller) -> Operation {
  fn(request, context, person, agent, values) {
    use name <- only(values)
    use session_id, sandbox_name <- opened(context, person, agent, name)
    let first_party = case caller {
      api_caller.Browser(visit:, ..) -> visit.person.id == person.id
      api_caller.TokenHolder | api_caller.Program(..) -> False
    }
    let own =
      option.map(own_conversation(person, agent, name), fn(own) {
        #(own.0, own.1, first_party)
      })
    session_api.accept_message(request, context, session_id, sandbox_name, own)
  }
}

fn branch(caller: Caller) -> Operation {
  fn(request, context, person, agent, values) {
    case caller {
      api_caller.Browser(visit:, ..) -> {
        use name <- only(values)
        use session_id <- found(request, context, person, agent, name)
        conversation_branch_api.create(
          request,
          context,
          visit.person.id,
          person.id,
          team(agent),
          name,
          session_id,
        )
      }
      api_caller.TokenHolder -> reply.problem("browser_required", 403)
      api_caller.Program(..) ->
        api_caller.key_denied(context, "api", "not_for_keys")
        |> api_caller.answer
    }
  }
}

/// A file may come before the first message.
fn upload_file(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id, _ <- opened(context, person, agent, name)
  file_api.upload(request, context, person, session_id)
}

fn read_session(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name] -> {
      use session_id <- found(request, context, person, agent, name)
      session_api.read_session(context, session_id, name)
    }
    _ -> wisp.not_found()
  }
}

fn rename_session(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  conversation_list_api.rename(request, context, person, found(
    request,
    context,
    person,
    agent,
    name,
    _,
  ))
}

fn remove_session(
  context: Context,
  person: Person,
  session_id: String,
  _values: List(String),
) -> Response {
  conversation_list_api.remove(context, person, session_id)
}

fn erase_content(
  context: Context,
  person: Person,
  session_id: String,
  _values: List(String),
) -> Response {
  erase_api.conversation(context, person, session_id)
}

fn undo(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id <- found(request, context, person, agent, name)
  chat_command.undo_api(request, context, session_id)
}

fn retry(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  use name <- only(values)
  use session_id, sandbox_name <- opened(context, person, agent, name)
  let own = own_conversation(person, agent, name)
  chat_command.retry_api(request, context, session_id, sandbox_name, own)
}

fn compact(
  context: Context,
  _person: Person,
  session_id: String,
  _values: List(String),
) -> Response {
  chat_command.compact_api(context, session_id)
}

/// The key gateway gives every program conversation a reserved prefix. Do not
/// give even a person's replies in that conversation authority.
fn own_conversation(
  person: Person,
  agent: Agent,
  name: String,
) -> Option(#(String, String)) {
  case agent, result.is_ok(api_keys.key_of_conversation(name)) {
    Personal, False -> Some(#(person.id, name))
    Personal, True | Team(_), _ -> None
  }
}

pub fn stop_turn(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id] -> {
      use session_id <- found(request, context, person, agent, name)
      session_api.stop_turn(context, session_id, turn_id)
    }
    _ -> wisp.not_found()
  }
}

fn approval_card(caller: Caller, review review: Bool) -> Operation {
  fn(request, context, person: Person, agent, values) {
    case values {
      [name, turn_id, id] -> {
        let first_party = case caller {
          api_caller.Browser(visit:, ..) -> visit.person.id == person.id
          api_caller.TokenHolder | api_caller.Program(..) -> False
        }
        use <- bool.guard(
          review && !first_party,
          reply.problem("not_an_approver", 403),
        )
        use session_id <- found(request, context, person, agent, name)
        let to = approval_api.Answer(person.id, session_id, turn_id, id)
        case review {
          True -> keyed_private_view.show(context, to)
          False -> approval_api.answer_card(request, context, to, first_party:)
        }
      }
      _ -> wisp.not_found()
    }
  }
}

fn answer_question(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  values: List(String),
) -> Response {
  case values {
    [name, turn_id, id] -> {
      use session_id <- found(request, context, person, agent, name)
      question_api.answer(
        request,
        context,
        question_api.Target(person.id, session_id, turn_id, id),
      )
    }
    _ -> wisp.not_found()
  }
}

/// The conversation, a new one if there was none, and the name of its sandbox.
/// A turn of a team gets a sandbox of its own, so without sandboxes nothing is
/// stored for it.
pub fn opened(
  context: Context,
  person: Person,
  agent: Agent,
  name: String,
  next: fn(String, String) -> Response,
) -> Response {
  case agent {
    Personal ->
      access.open_conversation(context, person, name, next(_, person.id))
    Team(team) -> {
      use <- access.require_member(context, person, team)
      case access.sandbox(context) {
        None -> reply.problem("no_sandbox", 409)
        Some(_) -> {
          let next = next(_, sessions.per_turn_sandbox)
          access.open_team_conversation(context, person, team, name, next)
        }
      }
    }
  }
}

/// The team of the agent.
pub fn team(agent: Agent) -> Option(String) {
  case agent {
    Personal -> None
    Team(name:) -> Some(name)
  }
}

/// The conversation that is there already. The log tells a GET, which only reads
/// it, from a change.
fn found(
  request: Request,
  context: Context,
  person: Person,
  agent: Agent,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  case request.method, team(agent) {
    Get, team -> access.read_conversation(context, person, team, name, next)
    _, None -> access.require_conversation(context, person, name, next)
    _, Some(team) ->
      access.require_team_conversation(context, person, team, name, next)
  }
}

/// `serve` gets the session and the rest of the values.
fn of_session(
  serve: fn(Context, Person, String, List(String)) -> Response,
) -> Operation {
  fn(request, context, person, agent, values) {
    case values {
      [name, ..rest] -> {
        use session_id <- found(request, context, person, agent, name)
        serve(context, person, session_id, rest)
      }
      [] -> wisp.not_found()
    }
  }
}

fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [value] -> next(value)
    _ -> wisp.not_found()
  }
}
