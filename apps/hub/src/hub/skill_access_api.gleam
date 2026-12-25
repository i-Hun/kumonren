//// Who else may use a skill, in the public API.

import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/result
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/skill_replies
import hub/skills
import people.{type Person}
import skill_hub
import wisp.{type Request, type Response}

/// Every change of the access, for whoever writes the skill.
pub fn list(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  skills.access(context, person.id, skill)
  |> result.map(fn(changes) { [#("changes", json.array(changes, change_json))] })
  |> skill_replies.answer
}

/// Gives a scope the use of the skill or takes it back. `seen` is the number
/// of the last change for this scope in the list, 0 when there is none.
pub fn change(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  let wanted = {
    use with <- decode.field("with", decode.string)
    use given <- decode.field("given", decode.bool)
    use seen <- decode.field("seen", decode.int)
    let grant = case given {
      True -> skill_hub.given
      False -> skill_hub.not_given
    }
    decode.success(#(with, grant, seen))
  }
  use #(with, grant, seen) <- skill_replies.body(request, wanted)
  skills.share(context, person.id, skill, with, grant, seen)
  |> skill_replies.written
}

fn change_json(change: skill_hub.AccessChange) -> Json {
  json.object([
    #("with", json.string(change.with)),
    #("number", json.int(change.number)),
    #("given", json.bool(change.grant == skill_hub.given)),
    #("changed_by", json.string(change.changed_by)),
    #(
      "changed_at",
      json.string(timestamp.to_rfc3339(change.changed_at, calendar.utc_offset)),
    ),
  ])
}
