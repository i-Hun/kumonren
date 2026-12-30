//// How the sandbox of a person runs or ended: for the person themselves and for
//// an administrator of the company. The launcher tells fixed words, numbers
//// and times; what has another shape is not passed on. Who looked, and at
//// whose, is written down before the answer; what they saw is not.

import audit
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/http.{type Method, Get}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/sandbox_look.{Box}
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

const action = "sandbox.diagnostics"

pub fn routes() -> List(
  #(
    Method,
    List(String),
    fn(Request, Context, Person, List(String)) -> Response,
  ),
) {
  [
    #(Get, ["sandbox"], own),
    #(Get, ["people", "{id}", "sandbox"], of_person),
  ]
}

fn own(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  show(context, person, person.id)
}

/// The right is asked at every read.
fn of_person(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [member] -> {
      let store = rights.postgres(context.database)
      case rights.require_administrator(store, person: person.id) {
        Ok(Nil) ->
          case people.find_person(context.people, person_id: member) {
            Ok(_) -> show(context, person, member)
            Error(people.UnknownPerson) -> reply.problem("unknown_person", 404)
            Error(people.TryAgain(_)) -> reply.problem("try_again", 503)
            Error(people.NotSignedIn as refusal)
            | Error(people.AttemptRefused as refusal)
            | Error(people.ProviderRefused(..) as refusal)
            | Error(people.PersonDisabled as refusal)
            | Error(people.AwaitingApproval as refusal)
            | Error(people.LocalUser as refusal)
            | Error(people.Failed(_) as refusal) ->
              reply.defect("people: " <> string.inspect(refusal))
          }
        Error(rights.Denied) -> {
          record.keep(context, entry(person, member, audit.Denied))
          reply.problem("forbidden", 403)
        }
        Error(rights.TryAgain) -> reply.problem("try_again", 503)
        Error(rights.Invalid(_) as refusal)
        | Error(rights.NotFound as refusal)
        | Error(rights.TeamExists as refusal)
        | Error(rights.RoleChanged as refusal)
        | Error(rights.LastAdministrator as refusal)
        | Error(rights.AdministratorExists as refusal)
        | Error(rights.Failed(_) as refusal) ->
          reply.defect("rights: " <> string.inspect(refusal))
      }
    }
    _ -> wisp.not_found()
  }
}

fn entry(
  person: Person,
  member: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(
    audit.Person(person.id),
    None,
    action,
    "person/" <> member,
    outcome,
  )
}

fn show(context: Context, by: Person, member: String) -> Response {
  case access.sandbox(context), context.launcher_token {
    Some(sandbox), Some(token) ->
      case context.record(entry(by, member, audit.Allowed)) {
        Error(storage.Unavailable) -> reply.problem("try_again", 503)
        Error(storage.Constraint(_) as failure)
        | Error(storage.Defect(_) as failure) ->
          reply.defect("action log: " <> string.inspect(failure))
        Ok(Nil) -> ask(Box(sandbox.url, token, sandbox.name_of(member)))
      }
    None, _ | _, None -> reply.problem("no_sandbox", 409)
  }
}

fn ask(box: sandbox_look.Box) -> Response {
  case sandbox_look.diagnostics(box, report()) {
    Ok(report) -> wisp.json_response(json.to_string(report), 200)
    Error(failure) -> {
      wisp.log_warning("sandbox diagnostics: " <> string.inspect(failure))
      reply.problem("try_again", 503)
    }
  }
}

/// Reads the answer of the launcher and writes it anew, with these fields only.
pub fn report() -> Decoder(Json) {
  use state <- decode.field(
    "state",
    one_of(["absent", "running", "changing", "stopped", "broken"]),
  )
  use recorded <- decode.field("recorded", decode.bool)
  use current <- decode.field("current", decode.optional(instance()))
  use previous <- decode.field("previous", decode.optional(instance()))
  decode.success(
    json.object([
      #("state", json.string(state)),
      #("recorded", json.bool(recorded)),
      #("current", json.nullable(current, fn(one) { one })),
      #("previous", json.nullable(previous, fn(one) { one })),
    ]),
  )
}

fn instance() -> Decoder(Json) {
  use phase <- decode.field("phase", word())
  use reason <- decode.field("reason", decode.optional(word()))
  use restarts <- decode.field("restarts", decode.int)
  use container <- decode.field("container", container())
  use last_end <- decode.field("last_end", decode.optional(end()))
  decode.success(
    json.object([
      #("phase", json.string(phase)),
      #("reason", json.nullable(reason, json.string)),
      #("restarts", json.int(restarts)),
      #("container", container),
      #("last_end", json.nullable(last_end, fn(one) { one })),
    ]),
  )
}

fn container() -> Decoder(Json) {
  use state <- decode.field(
    "state",
    one_of(["unreported", "waiting", "running", "ended"]),
  )
  let tagged = fn(fields) {
    decode.success(json.object([#("state", json.string(state)), ..fields]))
  }
  case state {
    "waiting" -> {
      use reason <- decode.field("reason", decode.optional(word()))
      tagged([#("reason", json.nullable(reason, json.string))])
    }
    "running" -> {
      use started_at <- decode.field("started_at", decode.optional(time()))
      tagged([#("started_at", json.nullable(started_at, json.string))])
    }
    "ended" -> {
      use end <- decode.field("end", end())
      tagged([#("end", end)])
    }
    _ -> tagged([])
  }
}

fn end() -> Decoder(Json) {
  use reason <- decode.field("reason", decode.optional(word()))
  use exit_code <- decode.field("exit_code", decode.int)
  use signal <- decode.field("signal", decode.optional(decode.int))
  use finished_at <- decode.field("finished_at", decode.optional(time()))
  decode.success(
    json.object([
      #("reason", json.nullable(reason, json.string)),
      #("exit_code", json.int(exit_code)),
      #("signal", json.nullable(signal, json.int)),
      #("finished_at", json.nullable(finished_at, json.string)),
    ]),
  )
}

fn one_of(words: List(String)) -> Decoder(String) {
  only(fn(text) { list.contains(words, text) })
}

/// A word of a list that Kubernetes and we share: letters, and not many.
fn word() -> Decoder(String) {
  only(fn(text) {
    string.length(text) <= 40
    && text != ""
    && {
      use letter <- list.all(string.to_graphemes(string.lowercase(text)))
      string.contains("abcdefghijklmnopqrstuvwxyz", letter)
    }
  })
}

fn time() -> Decoder(String) {
  only(fn(text) {
    string.length(text) == 20
    && {
      use letter <- list.all(string.to_graphemes(text))
      string.contains("0123456789-:TZ", letter)
    }
  })
}

fn only(allowed: fn(String) -> Bool) -> Decoder(String) {
  use text <- decode.then(decode.string)
  use <- bool.guard(allowed(text), decode.success(text))
  decode.failure("", "a known word")
}
