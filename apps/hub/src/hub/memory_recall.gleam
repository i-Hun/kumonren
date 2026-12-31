//// The facts available to the turn's recall tool, shown to the model.

import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/memory_consent
import hub/send_reply
import memory
import wisp.{type Response}

/// The most records that the model gets.
const found_limit = 5

/// Without a search engine: the records that share words with the question, then
/// the newest, no more than this many and only while their texts fit into this
/// many characters.
const by_words_limit = 20

const by_words_characters = 8000

pub fn run(
  context: Context,
  person: String,
  where: memory.Where,
  arguments: String,
) -> Response {
  case query(arguments) {
    Error(_) -> send_reply.done(memory_consent.query_shape)
    Ok(query) -> {
      let found = case context.memory_engine, where {
        Some(engine), memory.Everywhere | Some(engine), memory.InTeam(_) ->
          memory.search(
            context.database,
            engine,
            person:,
            where:,
            query:,
            limit: found_limit,
          )
        // The model picks what answers its question.
        None, memory.Everywhere
        | None, memory.InTeam(_)
        | _, memory.InAgent(_)
        ->
          memory.search_words(
            context.database,
            person:,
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
