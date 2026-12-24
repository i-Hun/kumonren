//// The memory records in the public API: the own ones of a person and those of
//// their teams. `memory` decides who may do what; what a person may not see
//// looks to them as if it did not exist.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import hub/turn_access
import memory
import people.{type Person}
import wisp.{type Request, type Response}

/// Every own record, which is also the export of the person.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  memory.records(store(context), person: person.id)
  |> listed(missing: "unknown_memory")
}

/// The records of a team, for a member.
pub fn of_team(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    // There is no record to name here.
    [team] ->
      memory.team_records(store(context), person: person.id, team:)
      |> listed(missing: "unknown_team")
    _ -> wisp.not_found()
  }
}

/// The idempotency key and the person give the id, so a repeat adds nothing.
pub fn add(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use key <- turn_access.require_key(request)
  use text <- field(request, "text")
  let digest = crypto.hash(crypto.Sha256, <<person.id:utf8, "\n", key:utf8>>)
  let id = record_id(digest)
  case memory.add(store(context), person: person.id, record_id: id, text:) {
    Ok(outcome) -> written(id, outcome)
    Error(refusal) -> refused(refusal)
  }
}

/// Replaces the text of an own record.
pub fn correct(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] -> set_text(request, context, person, None, id)
    _ -> wisp.not_found()
  }
}

/// Replaces the text of a team record, for whoever shared it or manages the
/// team.
pub fn correct_of_team(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, id] -> set_text(request, context, person, Some(team), id)
    _ -> wisp.not_found()
  }
}

/// Removes an own record for good. Copies in teams stay.
pub fn delete(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] -> remove(context, person, None, id)
    _ -> wisp.not_found()
  }
}

/// Removes the copy of a team. The original stays with its owner.
pub fn delete_of_team(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, id] -> remove(context, person, Some(team), id)
    _ -> wisp.not_found()
  }
}

/// It needs no idempotency key: a team gets one copy of a record.
pub fn share(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] -> {
      use team <- field(request, "team")
      let copy_id = record_id(crypto.strong_random_bytes(32))
      case
        memory.share(
          store(context),
          person: person.id,
          record_id: id,
          team:,
          copy_id:,
        )
      {
        Ok(copy) -> written(copy.record_id, copy.outcome)
        Error(refusal) -> refused(refusal)
      }
    }
    _ -> wisp.not_found()
  }
}

fn store(context: Context) -> memory.Store {
  memory.postgres(context.db)
}

fn record_id(bytes: BitArray) -> String {
  "mem-" <> string.lowercase(bit_array.base16_encode(bytes))
}

fn set_text(
  request: Request,
  context: Context,
  person: Person,
  team: Option(String),
  id: String,
) -> Response {
  use text <- field(request, "text")
  memory.correct(store(context), person.id, team, record_id: id, text:)
  |> done(id)
}

fn remove(
  context: Context,
  person: Person,
  team: Option(String),
  id: String,
) -> Response {
  memory.delete(store(context), person.id, team, record_id: id) |> done(id)
}

/// The one text field that a body holds.
fn field(
  request: Request,
  name: String,
  next: fn(String) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at([name], decode.string)) {
    Ok(value) -> next(value)
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

fn done(result: Result(Nil, memory.Refusal), id: String) -> Response {
  case result {
    Ok(Nil) -> reply.ok([#("id", json.string(id))], 200)
    Error(refusal) -> refused(refusal)
  }
}

fn written(id: String, outcome: memory.Outcome) -> Response {
  reply.ok(
    [
      #("id", json.string(id)),
      #("replayed", json.bool(outcome == memory.Repeated)),
    ],
    200,
  )
}

fn listed(
  found: Result(List(memory.Record), memory.Refusal),
  missing missing: String,
) -> Response {
  case found {
    Ok(records) -> reply.ok([#("memories", json.array(records, view))], 200)
    Error(memory.NotFound) -> reply.problem(missing, 404)
    Error(memory.Invalid(_) as refusal)
    | Error(memory.Denied as refusal)
    | Error(memory.IdReused as refusal)
    | Error(memory.TryAgain as refusal)
    | Error(memory.Failed(_) as refusal) -> refused(refusal)
  }
}

fn view(record: memory.Record) -> Json {
  let origin = case record.origin {
    memory.Written(author:) -> [
      #("author", json.string(author)),
      #("kind", json.string("person")),
    ]
    memory.Shared(author:, source_id:) -> [
      #("author", json.string(author)),
      #("kind", json.string("shared")),
      #("source_id", json.string(source_id)),
    ]
  }
  let time = fn(at) {
    json.string(timestamp.to_rfc3339(at, calendar.utc_offset))
  }
  json.object([
    #("id", json.string(record.record_id)),
    #("text", json.string(record.text)),
    #("origin", json.object(origin)),
    #("created_at", time(record.created_at)),
    #("updated_at", time(record.updated_at)),
  ])
}

fn refused(refusal: memory.Refusal) -> Response {
  case refusal {
    memory.Invalid(field:) -> reply.problem("invalid_" <> field, 422)
    memory.NotFound -> reply.problem("unknown_memory", 404)
    memory.Denied -> reply.problem("forbidden", 403)
    memory.IdReused -> reply.problem("idempotency_key_reused", 409)
    memory.TryAgain -> reply.problem("try_again", 503)
    memory.Failed(detail:) -> reply.defect("memory: " <> detail)
  }
}
