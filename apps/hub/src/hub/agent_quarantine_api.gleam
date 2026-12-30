//// Company administrators inspect, quarantine and release a written agent. An
//// auditor inspects it.

import audit
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/agent_quarantine as quarantine
import hub/context.{type Context}
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

pub fn read(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- permitted(
    context,
    person,
    "agent.quarantine.read",
    person_answers.require_reviewer,
  )
  let query = wisp.get_query(request)
  case list.key_find(query, "scope"), list.key_find(query, "name") {
    Ok(scope), Ok(name) -> {
      use <- target(scope, name)
      answer(quarantine.status(context, scope, name))
    }
    _, _ -> reply.problem("invalid_agent", 422)
  }
}

pub fn stop(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- permitted(context, person, "agent.quarantine", administrator)
  change(request, context, person, True)
}

pub fn release(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- permitted(context, person, "agent.release", administrator)
  change(request, context, person, False)
}

fn administrator(
  store: rights.Store,
  person: String,
) -> Result(Nil, rights.Refusal) {
  rights.require_administrator(store, person:)
}

fn permitted(
  context: Context,
  person: Person,
  action: String,
  require: fn(rights.Store, String) -> Result(Nil, rights.Refusal),
  run: fn() -> Response,
) -> Response {
  let store = rights.postgres(context.database)
  case require(store, person.id) {
    Ok(Nil) -> run()
    Error(rights.Denied) -> {
      record.keep(
        context,
        record.action(
          audit.Person(person.id),
          None,
          action,
          "company",
          audit.Denied,
        ),
      )
      reply.problem("forbidden", 403)
    }
    Error(rights.TryAgain) -> reply.problem("try_again", 503)
    Error(rights.Failed(detail)) -> reply.defect("administrator: " <> detail)
    Error(rights.Invalid(..))
    | Error(rights.NotFound)
    | Error(rights.TeamExists)
    | Error(rights.RoleChanged)
    | Error(rights.LastAdministrator)
    | Error(rights.AdministratorExists) ->
      reply.defect("unexpected administrator refusal")
  }
}

fn target(scope: String, name: String, run: fn() -> Response) -> Response {
  case valid(string.trim(scope)) && valid(string.trim(name)) {
    True -> run()
    False -> reply.problem("invalid_agent", 422)
  }
}

fn valid(value: String) -> Bool {
  value != "" && !string.contains(value, "\u{0000}")
}

// PostgreSQL measures the trimmed reason in code points, not graphemes.
fn valid_reason(reason: String) -> Bool {
  let limit = 500
  let fits =
    string.code_unit_size(reason) <= limit
    || code_points_fit(<<reason:utf8>>, limit)
  fits && valid(reason)
}

fn code_points_fit(text: BitArray, left: Int) -> Bool {
  case text {
    <<>> -> True
    <<_:utf8_codepoint, rest:bytes>> if left > 0 ->
      code_points_fit(rest, left - 1)
    _ -> False
  }
}

fn change(
  request: Request,
  context: Context,
  person: Person,
  stop: Bool,
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use scope <- decode.field("scope", decode.string)
    use name <- decode.field("name", decode.string)
    use reason <- decode.field("reason", decode.string)
    use revision <- decode.field("revision", decode.int)
    decode.success(#(scope, name, string.trim(reason), revision))
  }
  case decode.run(body, decoder) {
    Ok(#(scope, name, reason, revision)) if revision >= 0 -> {
      use <- target(scope, name)
      case valid_reason(reason) {
        True ->
          quarantine.change(
            context,
            scope,
            name,
            person.id,
            reason,
            revision,
            stop,
          )
          |> answer
        False -> reply.problem("invalid_body", 422)
      }
    }
    _ -> reply.problem("invalid_body", 422)
  }
}

fn answer(result: Result(quarantine.Status, quarantine.Failure)) -> Response {
  case result {
    Ok(status) ->
      reply.ok(
        [
          #("quarantined", json.bool(status.quarantined)),
          #("revision", json.int(status.revision)),
          #("actor", json.string(status.actor)),
          #("reason", json.string(status.reason)),
          #("pending_stops", json.int(status.pending_stops)),
          #("cancelled", json.int(status.cancelled)),
          #("dispatched_effects", json.string("not_recalled")),
        ],
        200,
      )
    Error(quarantine.UnknownAgent) -> reply.problem("unknown_agent", 404)
    Error(quarantine.Conflict) -> reply.problem("quarantine_conflict", 409)
    Error(quarantine.Failed(storage.Unavailable)) ->
      reply.problem("try_again", 503)
    Error(quarantine.Failed(storage.Constraint(detail)))
    | Error(quarantine.Failed(storage.Defect(detail))) ->
      reply.defect("agent quarantine: " <> detail)
  }
}
