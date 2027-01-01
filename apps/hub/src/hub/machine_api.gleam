//// The owner manages registrations and selects one for their personal agent.
//// The machine only receives proposals and reports results.

import api_keys
import gleam/dict.{type Dict}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/access
import hub/api_caller
import hub/context.{type Context}
import hub/machine_policy
import hub/person_answers
import hub/reply
import hub/written_agent
import people.{type Person}
import session_machines
import sessions
import storage
import wisp.{type Request, type Response}

pub fn register(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use json <- wisp.require_json(request)
  use name <- given_name(json)
  let registration = {
    use tx <- storage.transaction(context.database, fn(_) {
      session_machines.Unavailable
    })
    // The browser may have been authenticated before a concurrent shut-out.
    // Only a company person can be shut out; a token needs no browser row.
    let active = case access.is_local(person.id) {
      True -> Ok(True)
      False -> people.lock_active(tx, person_id: person.id)
    }
    use allowed <- result.try(
      active
      |> person_answers.logged_people
      |> result.replace_error(session_machines.Unavailable),
    )
    case allowed {
      True -> session_machines.register(tx, person.id, name)
      False -> Error(session_machines.Denied)
    }
  }
  case registration {
    Ok(#(id, credential)) ->
      reply.ok(
        [
          #("id", json.string(id)),
          #("credential", json.string(credential)),
        ],
        201,
      )
    Error(reason) -> failed(reason, unauthorized)
  }
}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case session_machines.list(context.database, person.id) {
    Ok(registered) -> {
      let machines =
        json.array(registered, fn(machine) {
          json.object([
            #("id", json.string(machine.id)),
            #("name", json.string(machine.name)),
            #(
              "seen_at",
              json.nullable(machine.seen_at, fn(time) {
                json.string(timestamp.to_rfc3339(time, calendar.utc_offset))
              }),
            ),
          ])
        })
      reply.ok([#("machines", machines)], 200)
    }
    Error(reason) -> failed(reason, unknown_machine)
  }
}

pub fn revoke(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] ->
      case session_machines.revoke(context.database, person.id, id) {
        Ok(Nil) -> wisp.no_content()
        Error(reason) -> failed(reason, unknown_machine)
      }
    _ -> wisp.not_found()
  }
}

pub fn select(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use body <- fields(request, 1)
  use id <- identifier(body)
  use session_id <- conversation(
    context,
    person,
    values,
    access.require_conversation,
  )
  case session_machines.select(context.database, person.id, session_id, id) {
    Ok(Nil) -> wisp.no_content()
    Error(reason) -> failed(reason, unknown_machine)
  }
}

/// An empty id, as `select` takes it, where none is selected.
pub fn selected(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use session_id <- conversation(context, person, values, reading)
  case session_machines.chosen(context.database, person.id, session_id) {
    Ok(id) -> reply.ok([#("id", json.string(option.unwrap(id, "")))], 200)
    Error(reason) -> failed(reason, unknown_machine)
  }
}

/// Goes on with the session of an own conversation with the personal agent.
fn conversation(
  context: Context,
  person: Person,
  values: List(String),
  reach: fn(Context, Person, String, fn(String) -> Response) -> Response,
  next: fn(String) -> Response,
) -> Response {
  case values {
    [name] -> {
      use session_id <- reach(context, person, name)
      use <- personal_agent(context, session_id)
      next(session_id)
    }
    _ -> wisp.not_found()
  }
}

/// A page that only shows what is chosen asks again and again.
fn reading(
  context: Context,
  person: Person,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  access.read_conversation(context, person, None, name, next)
}

/// Even the owner sees conversations of their keys in their personal list.
/// Check the actual payer rather than guessing from the conversation name.
fn personal_agent(
  context: Context,
  session_id: String,
  next: fn() -> Response,
) -> Response {
  case api_keys.payer(context.database, session_id:) {
    Error(trouble) -> api_caller.answer(api_caller.key_trouble(trouble))
    Ok(Some(_)) -> reply.refuse(sessions.UnknownSession)
    Ok(None) ->
      case written_agent.of_conversation(context, session_id) {
        Ok(None) -> next()
        Ok(Some(_)) | Error(written_agent.NotThere) ->
          reply.refuse(sessions.UnknownSession)
        Error(written_agent.Unknown) -> reply.problem("try_again", 503)
      }
  }
}

pub fn claim(request: Request, context: Context) -> Response {
  use credential <- machine(request)
  use _ <- fields(request, 0)
  case session_machines.claim(context.database, credential) {
    Ok(None) -> wisp.no_content()
    Ok(Some(delivery)) -> {
      let confirm = machine_policy.asks(context, delivery)
      reply.ok(
        [
          #("id", json.string(delivery.id)),
          #("command", json.string(delivery.command)),
          #("confirm", json.bool(confirm)),
        ],
        200,
      )
    }
    Error(reason) -> failed(reason, unauthorized)
  }
}

pub fn complete(request: Request, context: Context) -> Response {
  use credential <- machine(request)
  use body <- fields(request, 2)
  use id <- identifier(body)
  case dict.get(body, "result") {
    Error(Nil) -> invalid_body()
    Ok(answer) ->
      case session_machines.complete(context.database, credential, id, answer) {
        Ok(Nil) -> wisp.no_content()
        Error(reason) -> failed(reason, unauthorized)
      }
  }
}

/// What the person calls the machine. It may be left out.
fn given_name(json: Dynamic, next: fn(String) -> Response) -> Response {
  let body = decode.run(json, decode.dict(decode.string, decode.string))
  case body |> result.map(dict.to_list) {
    Ok([]) -> next("")
    Ok([#("name", name)]) -> next(name)
    Ok(_) | Error(_) -> invalid_body()
  }
}

/// No session cookie, fallback to a person or program, or credential in JSON.
/// The store checks the bearer under the same lock as the operation.
fn machine(request: Request, next: fn(String) -> Response) -> Response {
  case reply.bearer(request) {
    Some(credential) if credential != "" -> next(credential)
    Some(_) | None -> unauthorized()
  }
}

fn fields(
  request: Request,
  count: Int,
  next: fn(Dict(String, String)) -> Response,
) -> Response {
  use json <- wisp.require_json(request)
  case decode.run(json, decode.dict(decode.string, decode.string)) {
    Ok(body) ->
      case dict.size(body) == count {
        True -> next(body)
        False -> invalid_body()
      }
    Error(_) -> invalid_body()
  }
}

fn identifier(
  body: Dict(String, String),
  next: fn(String) -> Response,
) -> Response {
  case dict.get(body, "id") {
    Ok(id) ->
      case string.contains(id, "\u{0000}") {
        True -> invalid_body()
        False -> next(id)
      }
    Error(Nil) -> invalid_body()
  }
}

fn failed(
  reason: session_machines.Failure,
  denied: fn() -> Response,
) -> Response {
  case reason {
    session_machines.Denied -> denied()
    session_machines.Stale -> reply.problem("stale_delivery", 409)
    session_machines.Invalid -> invalid_body()
    session_machines.Unavailable -> reply.problem("try_again", 503)
  }
}

fn unauthorized() -> Response {
  reply.problem("unauthorized", 401)
}

fn unknown_machine() -> Response {
  reply.problem("unknown_machine", 404)
}

fn invalid_body() -> Response {
  reply.problem("invalid_body", 422)
}
