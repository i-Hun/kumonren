//// The conversations of a person in the public API: their list, a title for
//// one and its removal from the list.
////
//// `sessions` knows the order and the titles, `rights` whose a conversation is.
//// The two are joined by the ids of the sessions. People of a company know a
//// conversation by its name and its team; an id of their own is only inside the
//// cursor.

import audit
import gleam/bit_array
import gleam/bool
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
import hub/conversation_activity
import hub/person_answers
import hub/read_scope
import hub/record
import hub/reply
import hub/team_scope
import mattermost_threads
import people.{type Person}
import pog
import rights
import session_activity
import sessions
import storage
import wisp.{type Request, type Response}

const page_size = 50

/// The most conversations with a running turn that the first page adds.
const active_limit = 100

/// How often a page is read again because a colleague came in between.
const page_tries = 5

/// One page. `next` is the time and the session of its last entry, when there
/// are more. The first page also has the conversations with a running turn,
/// wherever they are by time.
type Page {
  Page(entries: List(Entry), active: List(Entry), next: Option(#(Int, String)))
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
  let query = wisp.get_query(request)
  let after = case list.key_find(query, "cursor") {
    Error(Nil) -> Ok(None)
    Ok(cursor) ->
      read_cursor(cursor) |> option.to_result(Nil) |> result.map(Some)
  }
  case after, list.key_find(query, "team") {
    Error(Nil), _ -> reply.problem("invalid_cursor", 422)
    Ok(after), Error(Nil) -> page(context, person, after) |> answer(context)
    Ok(after), Ok(team) -> {
      use scope <- team_scope.require(context, person, team)
      let found = rights.sessions_of_team(context.database, person.id, scope)
      page_of_owned(context, found, after)
      |> answer(context)
      |> read_scope.of(scope)
    }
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
    True -> {
      use known <- result.try(owners(context))
      page_of_local(context, scopes, after, known, page_tries)
    }
    False -> {
      let found =
        context.conversations.of_person(person.id)
        |> result.map(list.filter(_, may_use(_, scopes)))
      page_of_owned(context, found, after)
    }
  }
}

/// Nobody may read a team conversation after they left the team.
fn may_use(owned: Owned, scopes: List(String)) -> Bool {
  case owned.2 {
    Some(team) -> list.contains(scopes, team)
    None -> True
  }
}

fn page_of_owned(
  context: Context,
  found: Result(List(Owned), storage.Failure),
  after: Option(#(Int, String)),
) -> Result(Page, Stop) {
  use rows <- result.try(result.map_error(found, Storage))
  let mine = list.map(rows, fn(owned) { #(owned.0, owned) }) |> dict.from_list
  let ids = dict.keys(mine)
  use found <- result.try(
    session_activity.page_of(context.database, ids, after, page_size)
    |> result.map_error(Storage),
  )
  use active <- result.map(case after {
    Some(_) -> Ok([])
    None ->
      session_activity.running_of(context.database, ids, active_limit)
      |> result.map_error(Storage)
  })
  let named = fn(entries: List(session_activity.Listed)) {
    list.filter_map(entries, fn(entry) {
      use #(id, name, team) <- result.map(dict.get(mine, entry.session_id))
      Entry(id, name, team, entry.title, entry.last_message_micros)
    })
  }
  Page(named(found.entries), named(active), found.next)
}

/// The local user has every session that `rights` gives to nobody, and calls it
/// by its id. What `rights` gives them are conversations with teams.
///
/// A new session of a colleague may appear after the owners were read. Its
/// owner is written before the session itself, so a second read after the page
/// knows every owner that the page needs. A page with a session of somebody
/// else is read again as a whole: a shorter one would tell that it exists.
fn page_of_local(
  context: Context,
  scopes: List(String),
  after: Option(#(Int, String)),
  known: List(#(String, Owned)),
  tries: Int,
) -> Result(Page, Stop) {
  use <- bool.guard(tries == 0, Error(Storage(storage.Unavailable)))
  let hidden =
    list.filter(known, fn(row) { !is_local(row, scopes) })
    |> list.map(fn(row) { row.1.0 })
  use found <- result.try(
    session_activity.page_except(context.database, hidden, after, page_size)
    |> result.map_error(Storage),
  )
  use active <- result.try(case after {
    Some(_) -> Ok([])
    None ->
      session_activity.running_except(context.database, hidden, active_limit)
      |> result.map_error(Storage)
  })
  use now <- result.try(owners(context))
  let by_id = list.map(now, fn(row) { #(row.1.0, row) }) |> dict.from_list
  let shown = fn(entries: List(session_activity.Listed)) {
    list.try_map(entries, fn(entry) {
      let id = entry.session_id
      let named = fn(name, team) {
        Ok(Entry(id, name, team, entry.title, entry.last_message_micros))
      }
      case dict.get(by_id, id) {
        Error(Nil) -> named(id, None)
        Ok(row) ->
          case is_local(row, scopes), row.1 {
            True, #(_, name, Some(team)) -> named(name, Some(team))
            True, #(_, _, None) -> named(id, None)
            False, _ -> Error(Nil)
          }
      }
    })
  }
  case shown(found.entries), shown(active) {
    Ok(entries), Ok(active) -> Ok(Page(entries, active, found.next))
    Error(Nil), _ | _, Error(Nil) ->
      page_of_local(context, scopes, after, now, tries - 1)
  }
}

fn owners(context: Context) -> Result(List(#(String, Owned)), Stop) {
  context.conversations.of_all() |> result.map_error(Storage)
}

fn is_local(row: #(String, Owned), scopes: List(String)) -> Bool {
  row.0 == people.local_user.id && may_use(row.1, scopes)
}

fn read_cursor(cursor: String) -> Option(#(Int, String)) {
  use bytes <- option.then(
    bit_array.base64_url_decode(cursor) |> option.from_result,
  )
  use text <- option.then(bit_array.to_string(bytes) |> option.from_result)
  use #(micros, session_id) <- option.then(
    string.split_once(text, ".") |> option.from_result,
  )
  use micros <- option.then(int.parse(micros) |> option.from_result)
  session_activity.position(micros, session_id)
}

fn cursor(position: #(Int, String)) -> String {
  let text = int.to_string(position.0) <> "." <> position.1
  bit_array.base64_url_encode(<<text:utf8>>, False)
}

fn answer(found: Result(Page, Stop), context: Context) -> Response {
  let described = {
    use page <- result.try(found)
    let ids =
      list.append(page.entries, page.active)
      |> list.map(fn(entry) { entry.session_id })
      |> list.unique
    use activities <- result.try(
      conversation_activity.of(context, ids) |> result.map_error(Storage),
    )
    mattermost_threads.channels(context.database, ids)
    |> result.map(fn(channels) { #(page, activities, channels) })
    |> result.map_error(Storage)
  }
  case described {
    Ok(#(Page(entries:, active:, next:), activities, channels)) -> {
      // Each entry is one of the ids that were asked for.
      let described = fn(entry: Entry) {
        dict.get(activities, entry.session_id)
        |> result.map(fn(activity) {
          let channel = dict.get(channels, entry.session_id)
          entry_json(entry, option.from_result(channel), activity)
        })
        |> option.from_result
      }
      let listed = fn(entries) {
        list.map(entries, described)
        |> option.values
        |> json.preprocessed_array
      }
      reply.ok(
        [
          #("sessions", listed(entries)),
          #("active", listed(active)),
          #("next_cursor", json.nullable(option.map(next, cursor), json.string)),
        ],
        200,
      )
    }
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

fn entry_json(
  entry: Entry,
  channel: Option(String),
  activity: conversation_activity.Activity,
) -> Json {
  let team = option.map(entry.team, string.replace(_, "team/", ""))
  let time =
    timestamp.from_unix_seconds_and_nanoseconds(
      seconds: entry.micros / 1_000_000,
      nanoseconds: entry.micros % 1_000_000 * 1000,
    )
  let fields = [
    #("name", json.string(entry.name)),
    #("team", json.nullable(team, json.string)),
    #("title", json.string(entry.title)),
    #("channel", json.nullable(channel, json.string)),
    #(
      "last_message_at",
      json.string(timestamp.to_rfc3339(time, calendar.utc_offset)),
    ),
  ]
  json.object(list.append(fields, conversation_activity.fields(activity)))
}

/// `find` gives the session of the person. The body is checked before it, so
/// that a wrong one says nothing about whose the conversation is.
pub fn rename(
  request: Request,
  context: Context,
  person: Person,
  find: fn(fn(String) -> Response) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  let given =
    decode.run(body, decode.at(["title"], decode.string))
    |> result.map(session_activity.title)
  case given {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(None) -> reply.problem("invalid_title", 422)
    Ok(Some(title)) -> {
      use session_id <- find
      let write = session_activity.rename(_, session_id, title)
      use <- change(context, person, session_id, "conversation.renamed", write)
      let stored = session_activity.title_text(title)
      reply.ok([#("title", json.string(stored))], 200)
    }
  }
}

/// Only hides the conversation from the list, until its next message. The route
/// has checked that the session is the person's own.
pub fn remove(
  context: Context,
  person: Person,
  session_id: String,
) -> Response {
  let write = session_activity.remove(_, session_id)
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
    use transaction <- storage.transaction(context.database, fn(failure) {
      failure
    })
    use found <- result.try(write(transaction))
    case found {
      True -> context.conversations.record_change(transaction, entry)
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
