//// How the sandbox of a person runs or ended: for the person themselves and for
//// an administrator of the company. The launcher tells fixed words, numbers
//// and times; `sandbox_report` reads nothing else of its answer. The right is
//// asked before the launcher and again before the answer leaves. Who looked, at
//// whose, and who was refused is written down; what they saw is not.

import audit
import gleam/bool
import gleam/http.{type Method, Get}
import gleam/int
import gleam/json
import gleam/option.{None, Some}
import hub/access
import hub/api_caller
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/sandbox_look.{Box}
import people.{type Person}
import rights
import sandbox_report
import storage
import wisp.{type Request, type Response}

const action = "sandbox.diagnostics"

/// The log names a person only when there is such a person: what somebody asked
/// with is not written down.
const unresolved = "person/unresolved"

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
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  show(request, context, person, person.id, fn() { Ok(Nil) })
}

fn of_person(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [member] -> {
      let asked = fn() { may_read(context, person, member) }
      case asked() {
        Ok(Nil) -> show(request, context, person, member, asked)
        Error(refused) -> answer(context, person, refused)
      }
    }
    _ -> wisp.not_found()
  }
}

/// Why nothing of another person is answered.
type Refused {
  /// Not an administrator. `target` is for the log only.
  Forbidden(target: String)
  NoSuchPerson
  Unanswered
  Defect(what: String)
}

/// May this person read the sandbox of `member` now?
fn may_read(
  context: Context,
  person: Person,
  member: String,
) -> Result(Nil, Refused) {
  let store = rights.postgres(context.database)
  case rights.require_administrator(store, person: person.id) {
    Ok(Nil) ->
      case people.find_person(context.people, person_id: member) {
        Ok(_) -> Ok(Nil)
        Error(people.UnknownPerson) -> Error(NoSuchPerson)
        Error(people.TryAgain(_)) -> Error(Unanswered)
        Error(people.NotSignedIn)
        | Error(people.AttemptRefused)
        | Error(people.ProviderRefused(..))
        | Error(people.PersonDisabled)
        | Error(people.AwaitingApproval)
        | Error(people.LocalUser)
        | Error(people.Failed(_)) -> Error(Defect("people"))
      }
    Error(rights.Denied) ->
      case people.find_person(context.people, person_id: member) {
        Ok(_) -> Error(Forbidden("person/" <> member))
        Error(_) -> Error(Forbidden(unresolved))
      }
    Error(rights.TryAgain) -> Error(Unanswered)
    Error(rights.Invalid(_))
    | Error(rights.NotFound)
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists)
    | Error(rights.Failed(_)) -> Error(Defect("rights"))
  }
}

/// A refusal is answered only once it is in the log.
fn answer(context: Context, person: Person, refused: Refused) -> Response {
  case refused {
    Forbidden(target) ->
      logged(context, entry(person, target, audit.Denied), fn() {
        reply.problem("forbidden", 403)
      })
    NoSuchPerson ->
      logged(context, entry(person, unresolved, audit.Denied), fn() {
        reply.problem("unknown_person", 404)
      })
    Unanswered -> reply.problem("try_again", 503)
    Defect(what) -> reply.defect("sandbox diagnostics: " <> what)
  }
}

fn logged(
  context: Context,
  entry: audit.Action,
  next: fn() -> Response,
) -> Response {
  case context.record(entry) {
    Ok(Nil) -> next()
    Error(storage.Unavailable) -> {
      wisp.log_warning("sandbox diagnostics: the action log gave no answer")
      reply.problem("try_again", 503)
    }
    Error(storage.Constraint(_)) | Error(storage.Defect(_)) ->
      reply.defect("sandbox diagnostics: the action log refused an entry")
  }
}

fn entry(
  person: Person,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(person.id), None, action, target, outcome)
}

/// `still` asks again whether the reader may read, once the launcher answered:
/// that can take a while.
fn show(
  request: Request,
  context: Context,
  by: Person,
  member: String,
  still: fn() -> Result(Nil, Refused),
) -> Response {
  case access.sandbox(context), context.launcher_token {
    Some(sandbox), Some(token) -> {
      use <- logged(context, entry(by, "person/" <> member, audit.Allowed))
      let box = Box(sandbox.url, token, sandbox.name_of(member))
      let found = sandbox_look.diagnostics(box, sandbox_report.decoder())
      // The session first: whoever is shut out meanwhile learns nothing.
      use caller <- api_caller.require_person(request, context)
      use <- bool.lazy_guard(api_caller.person(caller).id != by.id, fn() {
        answer(context, by, Forbidden("person/" <> member))
      })
      case still(), found {
        Error(refused), _ -> answer(context, by, refused)
        Ok(Nil), Ok(report) ->
          sandbox_report.to_json(report)
          |> json.to_string
          |> wisp.json_response(200)
        Ok(Nil), Error(failure) -> {
          wisp.log_warning("sandbox diagnostics: " <> kind(failure))
          reply.problem("try_again", 503)
        }
      }
    }
    None, _ | _, None -> reply.problem("no_sandbox", 409)
  }
}

/// The kind of a failure and nothing that the launcher said.
fn kind(failure: sandbox_look.Failure) -> String {
  case failure {
    sandbox_look.OtherStatus(status) ->
      "the launcher answered " <> int.to_string(status)
    sandbox_look.NoReply(_) -> "the launcher gave no answer"
    sandbox_look.InvalidReply -> "the launcher gave no report"
  }
}
