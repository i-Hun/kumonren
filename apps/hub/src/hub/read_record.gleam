//// Which answers of the API hold private data: conversations and their files,
//// boards, memory, instructions, wiki pages, schedules, skills, waiting
//// approvals, notices of turns and stored sign-ins. The log says who read which
//// address, never what the answer held or what was searched for. A conversation
//// is named there as in the other entries, never by its name, which is the text
//// of a person.

import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/read_scope
import hub/record
import hub/reply
import people.{type Person}
import read_log
import wisp.{type Request, type Response}

/// Answers with `next` and records a read that gave something. One that cannot
/// be recorded is not given. `key` is the id of the key that a program showed.
pub fn of(
  context: Context,
  request: Request,
  person: Person,
  key: Option(String),
  next: fn() -> Response,
) -> Response {
  let #(scope, answer) = read_scope.take(next())
  use path <- private_path(request, answer)
  let scope = case path {
    ["teams", team, ..] -> Some("team/" <> team)
    _ -> scope
  }
  let scope =
    option.map(scope, fn(scope) {
      case scope {
        "team/" <> _ -> #("team", scope)
        _ -> #("scope", scope)
      }
    })
  let facts =
    option.values([scope, option.map(key, fn(key) { #("key_id", key) })])
  keep(context, person, person, target(path), facts, answer)
}

/// Who reads a conversation. The hub finds it for `acting`: the person, or the
/// principal of a key for a lead of its team. `key` is the id of the key that a
/// program showed.
pub type Reader {
  Reader(person: Person, acting: Person, key: Option(String))
}

/// What a request to the API reads of a conversation: the address below it. `None`
/// when the answer holds nothing private.
pub fn below_conversation(request: Request) -> Option(List(String)) {
  use <- bool.guard(!is_private(request), None)
  case wisp.path_segments(request) {
    ["api", "v1", "teams", _, "sessions", _, ..rest]
    | ["api", "v1", "sessions", _, ..rest] -> Some(rest)
    _ -> None
  }
}

/// The same for the conversation `name`, as the handler finds it. `reads` is what
/// `next` gives of it, as an address below the conversation.
pub fn conversation(
  context: Context,
  reads: Option(List(String)),
  reader: Reader,
  team: Option(String),
  name: String,
  next: fn() -> Response,
) -> Response {
  let answer = next()
  use rest <- given(reads, answer)
  let Reader(person:, acting:, key:) = reader
  let found = case team {
    None -> access.existing_conversation(context, acting.id, name)
    Some(team) -> context.conversations.find_team(acting.id, team, name)
  }
  case found {
    Ok(id) -> {
      let id =
        record.session_target(acting.id, id)
        |> string.replace("session/", "")
      let facts =
        [
          option.map(team, fn(team) { #("team", "team/" <> team) }),
          option.map(key, fn(key) { #("key_id", key) }),
        ]
        |> option.values
      let target = target(["sessions", id, ..rest])
      keep(context, person, acting, target, facts, answer)
    }
    Error(_) -> not_recorded()
  }
}

/// The address as the target of an entry. The parts that do not fit into a code
/// are written as a digest of the whole address.
pub fn target(path: List(String)) -> String {
  let whole = string.join(path, "/")
  case audit.is_code(whole) {
    True -> whole
    False -> {
      let digest =
        crypto.hash(crypto.Sha256, bit_array.from_string(whole))
        |> bit_array.base16_encode
        |> string.lowercase
      shortened(list.reverse(path), "sha256:" <> digest)
    }
  }
}

fn shortened(backwards: List(String), digest: String) -> String {
  case backwards {
    [] -> digest
    [_, ..kept] -> {
      let short = string.join(list.reverse([digest, ..kept]), "/")
      case audit.is_code(short) {
        True -> short
        False -> shortened(kept, digest)
      }
    }
  }
}

/// `next` gets the path of an answer that gave private data.
fn private_path(
  request: Request,
  answer: Response,
  next: fn(List(String)) -> Response,
) -> Response {
  let path = case wisp.path_segments(request), is_private(request) {
    ["api", "v1", ..path], True -> Some(path)
    _, _ -> None
  }
  given(path, answer, next)
}

/// `next` gets what was read if the answer gave it.
fn given(
  read: Option(List(String)),
  answer: Response,
  next: fn(List(String)) -> Response,
) -> Response {
  case read {
    Some(path) if answer.status >= 200 && answer.status < 300 -> next(path)
    Some(_) | None -> answer
  }
}

/// Whether an answer to this request holds private data. A test names every
/// route that reads and is not private, with the reason.
pub fn is_private(request: Request) -> Bool {
  case wisp.path_segments(request) {
    // The other reports are numbers; this one has the titles of conversations.
    ["api", "v1", "spend", "report"] ->
      request.method == Get
      && list.key_find(wisp.get_query(request), "by") == Ok("conversation")
    ["api", "v1", ..path] -> private(request.method, path)
    _ -> False
  }
}

fn private(method: http.Method, path: List(String)) -> Bool {
  case method, path {
    Post, ["session-search"] | Post, ["memories", "search"] -> True
    Get, ["board", "model"]
    | Get, ["board", "checks"]
    | Get, ["teams", _, "board", "model"]
    | Get, ["teams", _, "board", "checks"]
    | Get, ["sessions", _, "autonomy"]
    | Get, ["skills", _, "access"]
    -> False
    Get, ["sessions", ..]
    | Get, ["teams", _, "sessions", ..]
    | Get, ["board", ..]
    | Get, ["teams", _, "board", ..]
    | Get, ["memories"]
    | Get, ["teams", _, "memories"]
    | Get, ["instructions"]
    | Get, ["wiki", "pages", ..]
    | Get, ["wiki", "sources"]
    | Get, ["wiki", "sharing"]
    | Get, ["wiki", "settings"]
    | Get, ["notifications"]
    | Get, ["keys", _, "notifications"]
    | Get, ["sign-ins"]
    | Get, ["approvals"]
    | Get, ["triggers", ..]
    | Get, ["skill-proposals", ..]
    | Get, ["skill-curator", "runs", ..]
    | Get, ["skills", _, ..]
    -> True
    _, _ -> False
  }
}

fn keep(
  context: Context,
  person: Person,
  acting: Person,
  target: String,
  facts: List(#(String, String)),
  answer: Response,
) -> Response {
  let kept = {
    use known <- result.try(read_log.recorded(
      context.database,
      person.id,
      target,
      facts,
    ))
    case known {
      True -> Ok(Nil)
      False ->
        context.record(audit.Action(
          actor: audit.Person(person.id),
          on_behalf_of: case acting.id == person.id {
            True -> None
            False -> Some(acting.id)
          },
          name: read_log.name,
          target:,
          outcome: audit.Allowed,
          facts: list.map(facts, pair.map_second(_, audit.Code))
            |> dict.from_list,
        ))
    }
  }
  case kept {
    Ok(Nil) -> answer
    Error(_) -> not_recorded()
  }
}

fn not_recorded() -> Response {
  reply.problem("unavailable", 503)
}
