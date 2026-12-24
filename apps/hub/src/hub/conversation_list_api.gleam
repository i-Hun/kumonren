//// The conversations of a person in the public API: their list, a title for
//// one and its removal from the list.
////
//// `sessions` knows the order and the titles, `rights` whose a conversation is.
//// The two are joined by the ids of the sessions, which people of a company
//// never see: they know a conversation by its name and its team.

import audit
import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context, type Owned}
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import pog
import rights
import sessions
import storage
import wisp.{type Request, type Response}

const page_size = 50

/// One page. `next` is the time and the session of its last entry, when there
/// are more.
type Page {
  Page(entries: List(Entry), next: Option(#(Int, String)))
}

type Entry {
  Entry(
    session_id: String,
    name: String,
    team: Option(String),
    title: String,
    micros: Int,
  )
}

type Stop {
  Rights(rights.Refusal)
  Storage(storage.Failure)
}

pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let cursor = wisp.get_query(request) |> list.key_find("cursor")
  case option.from_result(cursor) |> option.map(read_cursor) {
    Some(Error(Nil)) -> reply.problem("invalid_cursor", 422)
    Some(Ok(after)) -> page(context, person, Some(after)) |> answer
    None -> page(context, person, None) |> answer
  }
}

/// The cursor only says where the page begins. What it shows is chosen by the
/// person alone, so one made by hand gives nothing more.
fn page(
  context: Context,
  person: Person,
  after: Option(#(Int, String)),
) -> Result(Page, Stop) {
  use scopes <- result.try(
    context.conversations.scopes(person.id) |> result.map_error(Rights),
  )
  case person.id == people.local_user.id {
    True -> page_of_local(context, scopes, after)
    False -> page_of_person(context, person, scopes, after)
  }
}

/// Nobody may read a team conversation after they left the team.
fn may_use(owned: Owned, scopes: List(String)) -> Bool {
  case owned.2 {
    Some(team) -> list.contains(scopes, team)
    None -> True
  }
}

fn page_of_person(
  context: Context,
  person: Person,
  scopes: List(String),
  after: Option(#(Int, String)),
) -> Result(Page, Stop) {
  use rows <- result.try(
    context.conversations.of_person(person.id) |> result.map_error(Storage),
  )
  let mine =
    list.filter(rows, may_use(_, scopes))
    |> list.map(fn(owned) { #(owned.0, owned) })
    |> dict.from_list
  use found <- result.map(
    sessions.conversations.page_of(
      context.db,
      dict.keys(mine),
      after,
      page_size,
    )
    |> result.map_error(Storage),
  )
  let entries =
    list.filter_map(found.entries, fn(entry) {
      use #(id, name, team) <- result.map(dict.get(mine, entry.session_id))
      Entry(id, name, team, entry.title, entry.last_message_micros)
    })
  Page(entries, found.next)
}

/// The local user has every session that `rights` gives to nobody, and calls it
/// by its id. What `rights` gives them are conversations with teams.
///
/// A new session of a colleague may appear after the owners were read. Its
/// owner is written before the session itself, so a second read after the page
/// knows every owner that the page needs.
fn page_of_local(
  context: Context,
  scopes: List(String),
  after: Option(#(Int, String)),
) -> Result(Page, Stop) {
  use before <- result.try(owners(context))
  let hidden =
    list.filter(before, fn(row) { !is_local(row, scopes) })
    |> list.map(fn(row) { row.1.0 })
  use found <- result.try(
    sessions.conversations.page_except(context.db, hidden, after, page_size)
    |> result.map_error(Storage),
  )
  use now <- result.try(owners(context))
  let now = list.map(now, fn(row) { #(row.1.0, row) }) |> dict.from_list
  let entries =
    list.filter_map(found.entries, fn(entry) {
      let id = entry.session_id
      let named = fn(name, team) {
        Ok(Entry(id, name, team, entry.title, entry.last_message_micros))
      }
      case dict.get(now, id) {
        Error(Nil) -> named(id, None)
        Ok(row) ->
          case is_local(row, scopes), row.1 {
            True, #(_, name, Some(team)) -> named(name, Some(team))
            True, #(_, _, None) -> named(id, None)
            False, _ -> Error(Nil)
          }
      }
    })
  case found.next, list.last(entries) {
    None, _ -> Ok(Page(entries, None))
    // The last entry that is shown, so that the cursor names no session of
    // anybody else.
    Some(_), Ok(last) ->
      Ok(Page(entries, Some(#(last.micros, last.session_id))))
    // Every entry got another owner meanwhile. They are known now.
    Some(_), Error(Nil) -> page_of_local(context, scopes, after)
  }
}

fn owners(context: Context) -> Result(List(#(String, Owned)), Stop) {
  context.conversations.of_all() |> result.map_error(Storage)
}

fn is_local(row: #(String, Owned), scopes: List(String)) -> Bool {
  row.0 == people.local_user.id && may_use(row.1, scopes)
}

fn read_cursor(cursor: String) -> Result(#(Int, String), Nil) {
  use bytes <- result.try(bit_array.base64_url_decode(cursor))
  use text <- result.try(bit_array.to_string(bytes))
  use #(micros, session_id) <- result.try(string.split_once(text, "."))
  use micros <- result.try(int.parse(micros))
  sessions.conversations.position(micros, session_id)
}

fn cursor(position: #(Int, String)) -> String {
  let text = int.to_string(position.0) <> "." <> position.1
  bit_array.base64_url_encode(<<text:utf8>>, False)
}

fn answer(found: Result(Page, Stop)) -> Response {
  case found {
    Ok(Page(entries:, next:)) ->
      reply.ok(
        [
          #("sessions", json.array(entries, entry_json)),
          #("next_cursor", json.nullable(option.map(next, cursor), json.string)),
        ],
        200,
      )
    Error(Rights(refusal)) -> {
      person_answers.log_rights(refusal)
      case refusal == rights.TryAgain {
        True -> reply.problem("try_again", 503)
        False -> reply.problem("internal", 500)
      }
    }
    Error(Storage(failure)) -> failed(failure)
  }
}

fn entry_json(entry: Entry) -> Json {
  let team = option.map(entry.team, string.replace(_, "team/", ""))
  let time =
    timestamp.from_unix_seconds_and_nanoseconds(
      seconds: entry.micros / 1_000_000,
      nanoseconds: entry.micros % 1_000_000 * 1000,
    )
  json.object([
    #("name", json.string(entry.name)),
    #("team", json.nullable(team, json.string)),
    #("title", json.string(entry.title)),
    #(
      "last_message_at",
      json.string(timestamp.to_rfc3339(time, calendar.utc_offset)),
    ),
  ])
}

/// The route has checked that the session is the person's own.
pub fn rename(
  request: Request,
  context: Context,
  person: Person,
  session_id: String,
) -> Response {
  use body <- wisp.require_json(request)
  let given =
    decode.run(body, decode.at(["title"], decode.string))
    |> result.map(sessions.conversations.title)
  case given {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(Error(Nil)) -> reply.problem("invalid_title", 422)
    Ok(Ok(title)) -> {
      let write = sessions.conversations.rename(_, session_id, title)
      use <- change(context, person, session_id, "conversation.renamed", write)
      let stored = sessions.conversations.title_text(title)
      reply.ok([#("title", json.string(stored))], 200)
    }
  }
}

/// Only hides the conversation from the list, until its next message.
pub fn remove(
  context: Context,
  person: Person,
  session_id: String,
) -> Response {
  let write = sessions.conversations.remove(_, session_id)
  use <- change(context, person, session_id, "conversation.removed", write)
  wisp.no_content()
}

/// The change and its entry in the action log are stored together or not at
/// all. The entry names no text of the person.
fn change(
  context: Context,
  person: Person,
  session_id: String,
  name: String,
  write: fn(pog.Connection) -> Result(Bool, storage.Failure),
  done: fn() -> Response,
) -> Response {
  let target = record.session_target(person.id, session_id)
  let entry =
    record.action(audit.Person(person.id), None, name, target, audit.Done)
  let stored = {
    use tx <- storage.transaction(context.db, fn(failure) { failure })
    use found <- result.try(write(tx))
    case found {
      True -> context.conversations.record_change(tx, entry)
      False -> Ok(Nil)
    }
    |> result.replace(found)
  }
  case stored {
    Ok(True) -> done()
    // A name whose first message was refused.
    Ok(False) -> reply.refuse(sessions.UnknownSession)
    Error(failure) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("conversations: " <> name)
    storage.Defect(detail:) -> reply.defect("conversations: " <> detail)
  }
}
