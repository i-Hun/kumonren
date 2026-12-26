//// The memory tools of a turn: the agent recalls, and the personal one
//// remembers for its person (ADR-0020). Rights and texts are those of
//// `memory`.

import api_keys
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import history
import hub/access
import hub/answer
import hub/context.{type Context}
import hub/gateway
import hub/held_call.{type Allowed, type Call, Asked, NotAsked}
import hub/key_session
import hub/memory_consent
import hub/reply
import hub/send_record
import hub/send_reply
import hub/turn_access
import memory
import sessions
import wisp.{type Response}

/// The most records that the model gets.
const found_limit = 5

const text_shape =
  "not remembered: the arguments must be an object with the string \"text\" alone"

const text_rules =
  "not remembered: the text must have 1 to 4000 characters and not be blank"

const hidden_text =
  "not remembered: the text holds invisible or direction-changing characters, and nobody could see what is kept"

const gone_text = "not remembered: the right to do this is gone"

const deleted_text = "not remembered again: the person deleted it"

/// Whether this module runs the tool.
pub fn is_ours(tool: String) -> Bool {
  tool == memory_consent.recall_tool || tool == memory_consent.remember_tool
}

/// Those that the claim of a turn of this session lists. Only with a search
/// engine, none where reports are compared, and the agent of a team conversation
/// only recalls. A program with a key of a person opens no memory of that person
/// (ADR-0065).
pub fn offered(
  context: Context,
  session_id: String,
) -> Result(List(String), access.Obstacle) {
  case context.memory_engine, context.reports {
    Some(_), [] -> {
      use team <- result.try(access.team(context, session_id))
      case team {
        None -> of_person(context, session_id)
        Some(_) -> Ok([memory_consent.recall_tool])
      }
    }
    _, _ -> Ok([])
  }
}

fn of_person(
  context: Context,
  session_id: String,
) -> Result(List(String), access.Obstacle) {
  case api_keys.payer(context.db, session_id:) {
    Ok(None) -> Ok([memory_consent.recall_tool, memory_consent.remember_tool])
    Ok(Some(_)) -> Ok([])
    Error(trouble) -> {
      key_session.log(trouble)
      Error(access.Unknown)
    }
  }
}

/// Runs a call of one of our tools that the grant of the turn has.
pub fn run(context: Context, engine: memory.Engine, call: Call) -> Response {
  use <- turn_access.require_claim(context, call.grant)
  case access.owner(context, call.grant.session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(person) ->
      case call.tool == memory_consent.recall_tool {
        True -> recall(context, engine, person, call)
        False -> remember(context, person, call)
      }
  }
}

fn recall(
  context: Context,
  engine: memory.Engine,
  person: String,
  call: Call,
) -> Response {
  case query(call.arguments), access.team(context, call.grant.session_id) {
    Error(_), _ -> send_reply.done(memory_consent.query_shape)
    _, Error(_) -> reply.problem("try_again", 503)
    Ok(query), Ok(team) -> {
      let where = case team {
        None -> memory.Everywhere
        Some(scope) -> memory.InTeam(string.replace(scope, "team/", ""))
      }
      let found =
        memory.search(
          context.db,
          engine,
          person:,
          where:,
          query:,
          limit: found_limit,
        )
      send_reply.done(case found {
        Ok([]) -> memory_consent.nothing_found
        Ok(records) -> json.array(records, shown) |> json.to_string
        Error(memory.Invalid(_)) -> memory_consent.query_shape
        // The turn goes on without memory; only the log hears why.
        Error(memory.NotFound as refusal)
        | Error(memory.Denied as refusal)
        | Error(memory.IdReused as refusal)
        | Error(memory.IndexNotReady as refusal)
        | Error(memory.Deleted as refusal)
        | Error(memory.TryAgain(_) as refusal)
        | Error(memory.Failed(_) as refusal) -> {
          wisp.log_warning("recall: " <> string.inspect(refusal))
          memory_consent.unavailable
        }
      })
    }
  }
}

fn query(arguments: String) -> Result(String, json.DecodeError) {
  json.parse(arguments, {
    use query <- decode.field("query", decode.string)
    use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
    case dict.size(fields) == 1 {
      True -> decode.success(query)
      False -> decode.failure(query, "no other fields")
    }
  })
}

fn shown(record: memory.Record) -> json.Json {
  let from = case record.owner {
    memory.Personal(..) -> memory_consent.own
    memory.Team(name:) -> "team/" <> name
  }
  let date =
    timestamp.to_rfc3339(record.updated_at, calendar.utc_offset)
    |> string.slice(at_index: 0, length: 10)
  json.object([
    #("id", json.string(record.record_id)),
    #("from", json.string(from)),
    #("date", json.string(date)),
    #("text", json.string(record.text)),
  ])
}

/// At once in a clean conversation, else only when the person allows it. A call
/// that was put to the person stays theirs to decide.
fn remember(context: Context, person: String, call: Call) -> Response {
  case answer.personal(call.arguments) {
    Error(_) -> send_reply.done(text_shape)
    Ok(text) -> {
      // Nobody is asked about a text that cannot be stored.
      use <- bool.guard(
        memory.check_text(text) != Ok(Nil),
        send_reply.done(text_rules),
      )
      use asked <- held_call.asked(context, call)
      let consent = case asked {
        Asked -> Ok(NeedsYes)
        NotAsked -> of_session(context, call.grant.session_id)
      }
      case consent {
        Error(unread) -> {
          log_unread(unread)
          reply.problem("try_again", 503)
        }
        // As `held_call` refuses it where a person is asked.
        Ok(Free) ->
          case gateway.hides(text) {
            True -> send_reply.done(hidden_text)
            False -> at_once(context, person, call, text)
          }
        Ok(NeedsYes) -> {
          use allowed <- held_call.run(
            context,
            call,
            view: held_call.view(text),
          )
          once_allowed(context, person, call, text, allowed)
        }
      }
    }
  }
}

/// Whether the person has to allow what their agent wants to remember.
type Consent {
  Free
  NeedsYes
}

/// The history that says whether a session is clean was not read.
type Unread {
  SessionUnread(sessions.Refusal)
  TurnUnread(history.Refusal)
}

fn log_unread(unread: Unread) -> Nil {
  let detail = case unread {
    SessionUnread(refusal) -> string.inspect(refusal)
    TurnUnread(refusal) -> string.inspect(refusal)
  }
  wisp.log_warning("remember: " <> detail)
}

/// Every turn of the session so far. A history that cannot be read is never
/// clean.
fn of_session(context: Context, session_id: String) -> Result(Consent, Unread) {
  use entries <- result.try(
    sessions.read_session(context.turns, session_id:)
    |> result.map_error(SessionUnread),
  )
  use <- bool.guard(
    list.any(entries, fn(entry) { memory_consent.brings_outside(entry.text) }),
    Ok(NeedsYes),
  )
  list.filter_map(entries, fn(entry) {
    option.to_result(entry.turn, Nil) |> result.map(fn(turn) { turn.turn_id })
  })
  |> of_turns(context, _)
}

fn of_turns(context: Context, turns: List(String)) -> Result(Consent, Unread) {
  case turns {
    [] -> Ok(Free)
    [turn_id, ..rest] -> {
      use events <- result.try(
        history.read_history(context.history, turn_id:)
        |> result.map_error(TurnUnread),
      )
      case memory_consent.outside(list.map(events, fn(one) { one.event })) {
        True -> Ok(NeedsYes)
        False -> of_turns(context, rest)
      }
    }
  }
}

type Stored {
  Answered(text: String)
  /// The outcome may be unknown. The same call may be sent again.
  NoAnswer(detail: String)
  Broken(detail: String)
}

/// The turn and the call give the id, so the same call again adds nothing.
fn store(context: Context, person: String, call: Call, text: String) -> Stored {
  let key = send_record.request_id(call.grant.turn_id, call.id)
  let digest = crypto.hash(crypto.Sha256, <<key:utf8>>)
  let record_id = "mem-" <> string.lowercase(bit_array.base16_encode(digest))
  let stored =
    memory.remember(
      memory.postgres(context.db),
      person:,
      record_id:,
      turn_id: call.grant.turn_id,
      text:,
    )
  case stored {
    Ok(_) -> Answered("remembered, id: " <> record_id)
    Error(memory.Invalid(_)) -> Answered(text_rules)
    Error(memory.IdReused) -> Answered(held_call.reused_text)
    Error(memory.Deleted) -> Answered(deleted_text)
    Error(memory.NotFound) | Error(memory.Denied) -> Answered(gone_text)
    Error(memory.TryAgain(detail:)) -> NoAnswer(detail)
    Error(memory.Failed(detail:)) -> Broken(detail)
    Error(memory.IndexNotReady) -> Broken("a write asked for the index")
  }
}

fn at_once(
  context: Context,
  person: String,
  call: Call,
  text: String,
) -> Response {
  case store(context, person, call, text) {
    Answered(answer) -> send_reply.done(answer)
    NoAnswer(detail:) -> {
      wisp.log_warning("remember: " <> detail)
      reply.problem("try_again", 503)
    }
    Broken(detail:) -> reply.defect("remember: " <> detail)
  }
}

/// The yes is used up first, as for `send`.
fn once_allowed(
  context: Context,
  person: String,
  call: Call,
  text: String,
  allowed: Allowed,
) -> Response {
  case held_call.begin(context, call, allowed) {
    Error(failure) -> held_call.not_begun(context, call, failure)
    Ok(Nil) ->
      held_call.finish(
        context,
        call,
        allowed,
        case store(context, person, call, text) {
          Answered(answer) -> Some(answer)
          NoAnswer(detail:) | Broken(detail:) -> {
            wisp.log_error("remember: " <> detail)
            None
          }
        },
      )
  }
}
