//// The memory tools of a turn: the agent recalls, and the personal one
//// remembers for its person. Rights and texts are those of
//// `memory`.

import api_keys
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/access
import hub/answer
import hub/context.{type Context, Context}
import hub/gateway
import hub/held_call.{type Allowed, type Call}
import hub/key_session
import hub/memory_consent
import hub/outside
import hub/person_calls
import hub/reply
import hub/send_record
import hub/send_reply
import hub/turn_access
import hub/unasked
import memory
import person_autonomy
import rights
import storage
import wisp.{type Response}

/// The most records that the model gets.
const found_limit = 5

/// Without a search engine: the records that share words with the question, then
/// the newest, no more than this many and only while their texts fit into this
/// many characters.
const by_words_limit = 20

const by_words_characters = 8000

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

/// Those that the claim of a turn of this session lists: none where reports are
/// compared, and the agent of a team conversation only recalls. A program with
/// a key of a person opens no memory of that person.
pub fn offered(
  context: Context,
  session_id: String,
  team: Option(String),
) -> Result(List(String), access.Obstacle) {
  case context.reports, team {
    [], None -> of_person(context, session_id)
    [], Some(_) -> Ok([memory_consent.recall_tool])
    _, _ -> Ok([])
  }
}

fn of_person(
  context: Context,
  session_id: String,
) -> Result(List(String), access.Obstacle) {
  case api_keys.payer(context.database, session_id:) {
    Ok(None) -> Ok([memory_consent.recall_tool, memory_consent.remember_tool])
    Ok(Some(_)) -> Ok([])
    Error(trouble) -> {
      key_session.log(trouble)
      Error(access.Unknown)
    }
  }
}

/// Runs a call of one of our tools that the grant of the turn has.
pub fn run(context: Context, call: Call) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  case call.tool == memory_consent.recall_tool {
    True -> recall(context, right, call)
    False -> remember(context, right.person, call)
  }
}

fn recall(
  context: Context,
  right: rights.SessionRight,
  call: Call,
) -> Response {
  case query(call.arguments) {
    Error(_) -> send_reply.done(memory_consent.query_shape)
    Ok(query) -> {
      let where = case right.team {
        None -> memory.Everywhere
        Some(scope) -> memory.InTeam(string.replace(scope, "team/", ""))
      }
      let found = case context.memory_engine {
        Some(engine) ->
          memory.search(
            context.database,
            engine,
            person: right.person,
            where:,
            query:,
            limit: found_limit,
          )
        // The model picks what answers its question.
        None ->
          memory.search_words(
            context.database,
            person: right.person,
            where:,
            query:,
            newest: True,
            limit: by_words_limit,
          )
          |> result.map(within(_, by_words_characters))
      }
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

/// The first records while their texts fit, and the first one in any case.
fn within(records: List(memory.Record), left: Int) -> List(memory.Record) {
  case records {
    [] -> []
    [record, ..rest] -> {
      let left = left - string.length(record.text)
      case rest {
        [next, ..] ->
          case string.length(next.text) <= left {
            True -> [record, ..within(rest, left)]
            False -> [record]
          }
        [] -> [record]
      }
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

/// At once where the person is not asked, else only when they allow it: in
/// Limited mode also after something from outside reached the conversation. A
/// call that was put to the person stays theirs to decide.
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
      use governed <- person_calls.governed(context, call.grant.session_id)
      let settled =
        asked != None || person_calls.asks_about(governed, person_autonomy.Mem)
      let session_id = call.grant.session_id
      case unasked.way(context, session_id, governed, settled:) {
        Error(unread) -> {
          wisp.log_warning("remember: " <> outside.detail(unread))
          reply.problem("try_again", 503)
        }
        // As `held_call` refuses it where a person is asked.
        Ok(unasked.AtOnce(outside:)) ->
          case gateway.hides(text) {
            True -> send_reply.done(hidden_text)
            False -> at_once(context, governed, person, call, text, outside)
          }
        Ok(unasked.AskFirst) -> {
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

type Stored {
  /// By this call, not by an earlier try of it.
  Remembered(text: String)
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
      memory.postgres(context.database),
      person:,
      record_id:,
      turn_id: call.grant.turn_id,
      text:,
    )
  case stored {
    Ok(memory.Applied) -> Remembered("remembered, id: " <> record_id)
    Ok(memory.Repeated) -> Answered("remembered, id: " <> record_id)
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
  governed: person_calls.Governed,
  person: String,
  call: Call,
  text: String,
  outside: Bool,
) -> Response {
  let done = {
    use tx <- storage.transaction(context.database, fn(failure) {
      NoAnswer(string.inspect(failure))
    })
    case store(Context(..context, database: tx), person, call, text) {
      Remembered(answer) ->
        unasked.record_call(
          tx,
          governed,
          person_autonomy.Mem,
          call,
          person:,
          outside:,
        )
        |> result.replace(answer)
        |> result.replace_error(NoAnswer("not recorded"))
      Answered(answer) -> Ok(answer)
      NoAnswer(_) as failure | Broken(_) as failure -> Error(failure)
    }
  }
  case done {
    Ok(answer) | Error(Remembered(answer)) | Error(Answered(answer)) ->
      send_reply.done(answer)
    Error(NoAnswer(detail:)) -> {
      wisp.log_warning("remember: " <> detail)
      reply.problem("try_again", 503)
    }
    Error(Broken(detail:)) -> reply.defect("remember: " <> detail)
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
          Remembered(answer) | Answered(answer) -> Some(answer)
          NoAnswer(detail:) | Broken(detail:) -> {
            wisp.log_error("remember: " <> detail)
            None
          }
        },
      )
  }
}
