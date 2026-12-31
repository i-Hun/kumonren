//// Which answers of the API hold private data: conversations and their files,
//// boards, memory, instructions, wiki pages and waiting approvals. The log
//// says who read which address, never what the answer held. A conversation is
//// named there by its id, as its name is the person's own text. The id of the
//// local person's conversation is that name, so it is left out.

import audit
import gleam/http.{Get, Post}
import gleam/option.{None}
import gleam/result
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import people.{type Person}
import read_log
import rights
import wisp.{type Request, type Response}

/// Answers with `next` and records a read that gave something. One that cannot
/// be recorded is not given.
pub fn of(
  context: Context,
  request: Request,
  person: Person,
  next: fn() -> Response,
) -> Response {
  let answer = next()
  case wisp.path_segments(request) {
    ["api", "v1", ..path] ->
      case
        answer.status >= 200
        && answer.status < 300
        && private(request.method, path)
      {
        True ->
          keep(context, person.id, target(context, person.id, path), answer)
        False -> answer
      }
    _ -> answer
  }
}

/// What the entry of a read of this person names.
pub fn target(context: Context, person: String, path: List(String)) -> String {
  case path {
    ["sessions", name, ..rest] ->
      access.existing_conversation(context, person, name)
      |> of_conversation(name, rest)
    ["teams", team, "sessions", name, ..rest] ->
      context.conversations.find_team(person, team, name)
      |> of_conversation(name, rest)
    _ -> read_log.target(path)
  }
}

fn of_conversation(
  found: Result(String, rights.Refusal),
  name: String,
  rest: List(String),
) -> String {
  case found {
    Ok(id) if id != name -> read_log.target(["sessions", id, ..rest])
    Ok(_) | Error(_) -> "sessions"
  }
}

fn private(method: http.Method, path: List(String)) -> Bool {
  case method, path {
    Post, ["session-search"] | Post, ["memories", "search"] -> True
    Get, ["board", "model"]
    | Get, ["board", "checks"]
    | Get, ["teams", _, "board", "model"]
    | Get, ["teams", _, "board", "checks"]
    -> False
    Get, ["sessions", ..]
    | Get, ["teams", _, "sessions", ..]
    | Get, ["board", ..]
    | Get, ["teams", _, "board", ..]
    | Get, ["memories"]
    | Get, ["teams", _, "memories"]
    | Get, ["instructions"]
    | Get, ["wiki", "pages", ..]
    | Get, ["approvals"]
    -> True
    _, _ -> False
  }
}

fn keep(
  context: Context,
  person: String,
  target: String,
  answer: Response,
) -> Response {
  let kept = {
    use known <- result.try(
      read_log.recorded(context.database, person, target)
      |> result.replace_error(Nil),
    )
    case known {
      True -> Ok(Nil)
      False ->
        context.record(record.action(
          audit.Person(person),
          None,
          read_log.name,
          target,
          audit.Allowed,
        ))
        |> result.replace_error(Nil)
    }
  }
  case kept {
    Ok(Nil) -> answer
    Error(Nil) -> reply.problem("unavailable", 503)
  }
}
