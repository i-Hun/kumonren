//// The person's own instructions in the public API. Everyone reads
//// and writes their own and nobody else's, and no program may: a key could
//// otherwise tell the person's agent how to work.

import gleam/dynamic/decode
import gleam/json
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import instructions.{type Version}
import people.{type Person}
import storage
import wisp.{type Request, type Response}

/// The text in use and those before it.
pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case instructions.recent(context.database, person: person.id) {
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("instructions: " <> detail)
    Ok(versions) -> {
      let #(number, text, earlier) = case versions {
        [] -> #(0, "", [])
        [current, ..earlier] -> #(current.number, current.text, earlier)
      }
      reply.ok(
        [
          #("version", json.int(number)),
          #("text", json.string(text)),
          #("earlier", json.array(earlier, earlier_json)),
          #("max_characters", json.int(instructions.max_characters)),
        ],
        200,
      )
    }
  }
}

/// `seen` is the version that the person changed: a change that somebody else
/// made meanwhile is not lost.
pub fn write(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use text <- decode.field("text", decode.string)
    use seen <- decode.field("seen", decode.int)
    decode.success(#(text, seen))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(text, seen)) ->
      case
        instructions.write(context.database, person: person.id, text:, seen:)
      {
        Ok(Nil) -> wisp.response(204)
        Error(instructions.TooLong) -> reply.problem("text_too_long", 422)
        Error(instructions.NotText) -> reply.problem("null_character", 422)
        Error(instructions.Changed) -> reply.problem("changed", 409)
        Error(instructions.Unavailable) -> reply.problem("try_again", 503)
        Error(instructions.Failed(detail)) ->
          reply.defect("instructions: " <> detail)
      }
  }
}

fn earlier_json(version: Version) -> json.Json {
  json.object([
    #("version", json.int(version.number)),
    #("text", json.string(version.text)),
    #(
      "written_at",
      json.string(timestamp.to_rfc3339(version.written_at, calendar.utc_offset)),
    ),
  ])
}
