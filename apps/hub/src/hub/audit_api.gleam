//// The action log in the public API: an administrator and an auditor read all
//// of it, a lead of a team what is of their team. The same answer as lines of JSON is the
//// export to a file. Every reading is written into the log itself, and nothing
//// is answered without that entry.

import api_keys
import audit
import gleam/dict
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import hub/action_log
import hub/context.{type Context}
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

/// Entries of one answer when the request names no `limit`, and the most.
const page = #(50, 200)

/// The same for a file.
const file = #(10_000, 10_000)

type Format {
  Page
  Lines
}

/// The entries of one answer and, when older ones are left, where they start.
type Listing {
  Listing(entries: List(audit.RecordedAction), older: Option(Int))
}

type Asked {
  Asked(
    team: Option(String),
    person: Option(String),
    action: Option(String),
    from: Option(Timestamp),
    until: Option(Timestamp),
    before: Option(Int),
    limit: Int,
    format: Format,
  )
}

/// Why there is no answer.
type Stop {
  Rights(rights.Refusal)
  Keys(api_keys.Trouble)
  Database(storage.Failure)
}

/// The newest entries first. The query takes `team`, `person`, `action`,
/// `from` and `until` in RFC 3339, `before` of the last answer, `limit` and
/// `format=jsonl`.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case asked(wisp.get_query(request)) {
    Error(BadField(name:)) -> reply.problem("invalid_" <> name, 422)
    Ok(asked) ->
      case read(context, person, asked) {
        Ok(listing) -> answer(listing, asked.format)
        Error(stop) -> refuse(stop, context, person, asked.team)
      }
  }
}

fn read(
  context: Context,
  person: Person,
  asked: Asked,
) -> Result(Listing, Stop) {
  use Nil <- result.try(allow(context, person, asked.team))
  use team <- result.try(case asked.team {
    Some(name) -> team_entries(context, name) |> result.map(Some)
    None -> Ok(None)
  })
  use #(entries, older) <- result.try(
    audit.latest_actions(
      context.database,
      audit.Filter(
        person: asked.person,
        name: asked.action,
        from: asked.from,
        until: asked.until,
        team:,
      ),
      below: asked.before,
      limit: asked.limit,
    )
    |> result.map_error(Database),
  )
  let listing = Listing(entries:, older:)
  use Nil <- result.map(
    context.record(reading(person, asked, listing))
    |> result.map_error(Database),
  )
  listing
}

/// An administrator or an auditor may read all, a lead what is of their team.
fn allow(
  context: Context,
  person: Person,
  team: Option(String),
) -> Result(Nil, Stop) {
  let store = rights.postgres(context.database)
  case person_answers.require_reviewer(store, person.id), team {
    Ok(Nil), None -> Ok(Nil)
    Ok(Nil), Some(name) ->
      case rights.scope_exists(store, scope: scope(name)) {
        Ok(True) -> Ok(Nil)
        Ok(False) -> Error(Rights(rights.NotFound))
        Error(refusal) -> Error(Rights(refusal))
      }
    Error(refusal), Some(name) if refusal == rights.Denied ->
      rights.check(
        store,
        person: person.id,
        action: rights.Publish,
        scope: scope(name),
      )
      |> result.map_error(Rights)
    Error(refusal), _ -> Error(Rights(refusal))
  }
}

fn scope(team: String) -> String {
  "team/" <> team
}

/// The entries of the conversations and keys of a team carry no word of it, so
/// their targets are named here.
fn team_entries(
  context: Context,
  name: String,
) -> Result(#(String, List(String), List(String)), Stop) {
  use sessions <- result.try(
    rights.team_sessions(context.database, scope: scope(name))
    |> result.map_error(Rights),
  )
  use keys <- result.map(
    api_keys.ids_of_owner(context.database, owner: api_keys.Team(name:))
    |> result.map_error(Keys),
  )
  let conversations =
    list.map(sessions, fn(session) {
      record.session_target(session.0, session.1)
    })
  #(
    scope(name),
    list.append(conversations, list.map(keys, string.append("key/", _))),
    list.map(sessions, pair.second),
  )
}

/// The entry of a reading. A person or an action is written only when the
/// answer holds entries: then it is a word that the log already has, and no
/// other text of the request.
fn reading(person: Person, asked: Asked, listing: Listing) -> audit.Action {
  let found = listing.entries != []
  let word = fn(name, value: Option(String)) {
    case value {
      Some(value) if found -> Ok(#(name, audit.Code(value)))
      Some(_) | None -> Error(Nil)
    }
  }
  let number = fn(name, value: Option(Int)) {
    case value {
      Some(value) -> Ok(#(name, audit.Number(value)))
      None -> Error(Nil)
    }
  }
  let seconds = fn(time: Option(Timestamp)) {
    option.map(time, fn(time) {
      timestamp.to_unix_seconds_and_nanoseconds(time).0
    })
  }
  let target = case asked.team {
    Some(name) -> scope(name)
    None -> "company"
  }
  audit.Action(
    ..record.action(
      audit.Person(person.id),
      None,
      "audit.read",
      target,
      audit.Allowed,
    ),
    facts: [
        word("person", asked.person),
        word("action", asked.action),
        number("from", seconds(asked.from)),
        number("until", seconds(asked.until)),
        number("before", asked.before),
        Ok(#("entries", audit.Number(list.length(listing.entries)))),
      ]
      |> result.values
      |> dict.from_list,
  )
}

fn refuse(
  stop: Stop,
  context: Context,
  person: Person,
  team: Option(String),
) -> Response {
  // The name of a team that the person does not belong to is their text.
  let denied = fn(target) {
    record.keep(
      context,
      record.action(
        audit.Person(person.id),
        None,
        "audit.read",
        target,
        audit.Denied,
      ),
    )
  }
  case stop {
    Rights(rights.Denied) -> {
      denied(option.map(team, scope) |> option.unwrap("company"))
      reply.problem("forbidden", 403)
    }
    Rights(rights.NotFound) | Rights(rights.Invalid(_)) -> {
      denied("team")
      reply.problem("unknown_team", 404)
    }
    Rights(rights.TryAgain)
    | Keys(api_keys.TryAgain)
    | Database(storage.Unavailable) -> reply.problem("try_again", 503)
    Rights(rights.TeamExists)
    | Rights(rights.RoleChanged)
    | Rights(rights.LastAdministrator)
    | Rights(rights.AdministratorExists)
    | Rights(rights.Failed(_))
    | Keys(api_keys.Failed(_))
    | Database(storage.Constraint(_))
    | Database(storage.Defect(_)) ->
      reply.defect("audit log: " <> string.inspect(stop))
  }
}

fn answer(listing: Listing, format: Format) -> Response {
  case format {
    Page ->
      reply.ok(
        [
          #("entries", json.array(listing.entries, entry)),
          #("next", json.nullable(listing.older, json.int)),
        ],
        200,
      )
    Lines -> {
      let lines =
        list.map(listing.entries, fn(one) { json.to_string(entry(one)) <> "\n" })
        |> string.concat
      let file =
        wisp.response(200)
        |> wisp.string_body(lines)
        |> response.set_header("content-type", "application/x-ndjson")
        |> response.set_header(
          "content-disposition",
          "attachment; filename=\"audit.jsonl\"",
        )
      case listing.older {
        Some(id) ->
          response.set_header(file, "x-next-before", int.to_string(id))
        None -> file
      }
    }
  }
}

fn entry(recorded: audit.RecordedAction) -> Json {
  let audit.RecordedAction(id:, action:, created_at:) = recorded
  json.object([
    #("id", json.int(id)),
    #("at", json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset))),
    #("actor", json.string(action_log.actor(action.actor))),
    #("on_behalf_of", json.nullable(action.on_behalf_of, json.string)),
    #("action", json.string(action.name)),
    #("target", json.string(action.target)),
    #("outcome", json.string(action_log.outcome(action.outcome))),
    #(
      "facts",
      json.dict(action.facts, fn(name) { name }, fn(fact) {
        case fact {
          audit.Number(value) -> json.int(value)
          audit.Code(value) -> json.string(value)
        }
      }),
    ),
  ])
}

/// The field of a query that is no good.
type BadField {
  BadField(name: String)
}

/// What the query asks for, or the name of the field that is no good. An empty
/// field is not asked.
fn asked(query: List(#(String, String))) -> Result(Asked, BadField) {
  let field = fn(name, read: fn(String) -> Option(value)) {
    case list.key_find(query, name) {
      Error(Nil) | Ok("") -> Ok(None)
      Ok(text) ->
        case read(text) {
          Some(value) -> Ok(Some(value))
          None -> Error(BadField(name))
        }
    }
  }
  let code = fn(text) {
    case audit.is_code(text) {
      True -> Some(text)
      False -> None
    }
  }
  let positive = fn(text) {
    case int.parse(text) {
      Ok(number) if number > 0 -> Some(number)
      Ok(_) | Error(Nil) -> None
    }
  }
  let time = fn(text) { timestamp.parse_rfc3339(text) |> option.from_result }
  use format <- result.try(
    field("format", fn(text) {
      case text {
        "json" -> Some(Page)
        "jsonl" -> Some(Lines)
        _ -> None
      }
    }),
  )
  let format = option.unwrap(format, Page)
  let #(usual, most) = case format {
    Page -> page
    Lines -> file
  }
  use team <- result.try(field("team", code))
  use person <- result.try(field("person", code))
  use action <- result.try(field("action", code))
  use from <- result.try(field("from", time))
  use until <- result.try(field("until", time))
  use before <- result.try(field("before", positive))
  use limit <- result.map(field("limit", positive))
  Asked(
    team:,
    person:,
    action:,
    from:,
    until:,
    before:,
    limit: int.min(option.unwrap(limit, usual), most),
    format:,
  )
}
